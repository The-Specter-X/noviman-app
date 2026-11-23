<?php

namespace Noviman\Mobile;

use App\Models\CoinPackage;
use App\Models\Entitlement;
use App\Models\Translation;
use App\Models\WalletEntry;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\URL;

final class CheckoutController
{
    public function wallet(Request $r)
    {
        $u = $r->user();
        abort_unless($u, 401);
        $page = $u->walletEntries()->latest('id')->simplePaginate(24);
        $mode = Gateway::mode();

        return ['balance' => (int) $u->walletEntries()->sum('coins'), 'mode' => $mode,
            'packages' => CoinPackage::orderBy('coins')->get()->map(fn ($p) => ['id' => $p->id, 'name' => $p->name, 'coins' => $p->coins, 'rials' => $this->price($p, $mode)]),
            'data' => $page->getCollection()->map->only(['id', 'coins', 'description', 'created_at']), 'more' => $page->hasMorePages(),
            'orders' => DB::table('mobile_orders')->where('user_id', $u->id)->orderByDesc('created_at')->limit(20)->get(['id', 'kind', 'state', 'coins', 'created_at'])];
    }

    private function price($p, string $mode): int
    {
        if ($mode === 'simulator') {
            return $p->coins * 1000;
        }
        $rials = config('noviman-mobile.prices')[$p->id] ?? null;

        return is_int($rials) && $rials > 0 ? $rials : 0;
    }

    public function create(Request $r)
    {
        $u = $r->user();
        abort_unless($u, 401);
        $mode = Gateway::mode();
        abort_if($mode === 'disabled', 503);
        $v = $r->validate(['operation' => 'required|uuid', 'kind' => 'required|in:topup,unlock', 'item' => 'required|integer|min:1']);
        $order = DB::transaction(function () use ($u, $v, $mode) {
            DB::table('users')->where('id', $u->id)->lockForUpdate()->first();
            $q = DB::table('mobile_orders')->where('id', $v['operation']);
            if ($old = $q->first()) {
                abort_unless($old->user_id == $u->id && $old->kind === $v['kind'] && $old->item == $v['item'] && $old->mode === $mode, 409);

                return $old;
            }
            if ($v['kind'] === 'topup') {
                $p = CoinPackage::findOrFail($v['item']);
                $coins = $p->coins;
                $rials = $this->price($p, $mode);
                abort_unless($rials > 0, 422);
            } else {
                $t = Translation::published()->with('chapter.novel')->findOrFail($v['item'], ['id', 'state', 'published_at', 'chapter_id', 'coin_price']);
                abort_unless($t->isPublished(), 404);
                abort_if($t->canRead($u), 409);
                $coins = $t->coin_price;
                $rials = 0;
            }
            DB::table('mobile_orders')->insert(['id' => $v['operation'], 'user_id' => $u->id, 'kind' => $v['kind'], 'item' => $v['item'], 'mode' => $mode, 'coins' => $coins, 'rials' => $rials, 'merchant_stamp' => hash('sha256', (string) config('noviman-mobile.merchant')), 'created_at' => now(), 'updated_at' => now()]);

            return $q->first();
        }, 3);

        // Relative signed URL works with an emulator alias, USB forwarding, and HTTPS hosting.
        return ['id' => $order->id, 'state' => $order->state, 'path' => URL::temporarySignedRoute('mobile.checkout.open', now()->addMinutes(10), ['id' => $order->id], absolute: false)];
    }

    public function status(Request $r, string $id)
    {
        abort_unless($r->user(), 401);
        $o = DB::table('mobile_orders')->where('user_id', $r->user()->id)->where('id', $id)->first();
        abort_unless($o, 404);

        return ['id' => $id, 'state' => $o->state, 'coins' => $o->coins, 'kind' => $o->kind];
    }

    public function open(Request $r, string $id)
    {
        $o = $this->order($id);
        abort_if($r->user() && $r->user()->id != $o->user_id, 403);
        abort_unless($o->state === 'created', 410);
        // GET never consumes the handoff, issues an authority or debits a wallet.
        $r->session()->put('mobile.confirm.'.$id, min((int) $r->query('expires'), now()->addMinutes(10)->timestamp));

        return $this->screen($o);
    }

    private function order(string $id)
    {
        $o = DB::table('mobile_orders')->find($id);
        abort_unless($o, 404);
        abort_unless($o->mode === Gateway::mode() && $o->mode !== 'disabled', 503);

        return $o;
    }

    public function screen(object $o, string $form = 'confirm')
    {
        $translation = $o->kind === 'unlock' ? Translation::with('group:id,name')->find($o->item, ['id', 'group_id', 'title']) : null;

        return response()->view('noviman-mobile::checkout', ['o' => $o, 'form' => $form, 'translation' => $translation,
            'username' => DB::table('users')->where('id', $o->user_id)->value('username')])->header('Cache-Control', 'no-store')->header('Referrer-Policy', 'no-referrer');
    }

    public function confirm(Request $r, string $id, Gateway $gateway)
    {
        $o = $this->order($id);
        abort_if($r->user() && $r->user()->id != $o->user_id, 403);
        abort_unless($r->session()->pull('mobile.confirm.'.$id, 0) >= time(), 403);
        if ($o->kind === 'unlock') {
            $this->unlock($o);

            return $this->screen($this->order($id), 'result');
        }
        abort_unless($o->state === 'created', 409);
        $p = CoinPackage::find($o->item);
        if (! $p || $p->coins != $o->coins || $this->price($p, $o->mode) != $o->rials) {
            DB::table('mobile_orders')->where('id', $id)->where('state', 'created')->update(['state' => 'price_changed']);

            return $this->screen($this->order($id), 'result');
        }
        $claimed = DB::table('mobile_orders')->where('id', $id)->where('state', 'created')->update(['state' => 'requesting', 'claimed_at' => now(), 'updated_at' => now()]);
        if (! $claimed) {
            return $this->screen($this->order($id), 'result');
        }
        $origin = $o->mode === 'simulator' ? $r->getSchemeAndHttpHost() : config('noviman-mobile.public_origin');
        $callback = $origin.route('mobile.checkout.return', ['id' => $id], false);
        try {
            $authority = $gateway->request($o, $callback);
        } catch (\Throwable $e) {
            $this->state($id, 'unknown');

            return $this->screen($this->order($id), 'result');
        }
        $this->state($id, 'pending', ['authority' => $authority]);
        if ($o->mode === 'simulator') {
            $r->session()->put('mobile.sim.'.$id, true);

            return $this->screen($this->order($id), 'simulate');
        }

        return redirect()->away(Gateway::origin($o->mode).'/pg/StartPay/'.$authority);
    }

    public function unlock(object $o): void
    {
        $id = $o->id;
        DB::transaction(function () use ($id, $o) {
            DB::table('users')->where('id', $o->user_id)->lockForUpdate()->first();
            $o = DB::table('mobile_orders')->where('id', $id)->lockForUpdate()->first();
            if ($o->state !== 'created') {
                return;
            }
            $t = Translation::published()->with('chapter.novel')->lockForUpdate()->findOrFail($o->item, ['id', 'group_id', 'chapter_id', 'state', 'published_at', 'coin_price']);
            abort_unless($t->isPublished(), 404);
            $key = ['user_id' => $o->user_id, 'translation_id' => $o->item];
            if (Entitlement::where($key)->exists()) {
                $this->state($id, 'owned');

                return;
            }
            if ($t->coin_price != $o->coins) {
                $this->state($id, 'price_changed');

                return;
            }
            if (WalletEntry::where('user_id', $o->user_id)->sum('coins') < $o->coins) {
                $this->state($id, 'insufficient');

                return;
            }
            $this->ledger($o, -$o->coins, 'خرید ترجمه');
            Entitlement::create($key + ['source' => 'mobile']);
            $this->state($id, 'completed');
        }, 3);
    }

    public function simulate(Request $r, string $id)
    {
        $o = $this->order($id);
        abort_unless($o->mode === 'simulator' && $r->session()->pull('mobile.sim.'.$id), 403);
        $v = $r->validate(['outcome' => 'required|in:paid,cancel,delay']);
        if ($v['outcome'] !== 'cancel') {
            DB::table('mobile_orders')->where('id', $id)->update(['simulated_paid' => true]);
        }
        if ($v['outcome'] === 'delay') {
            return $this->screen($o, 'result');
        }

        return redirect()->route('mobile.checkout.return', ['id' => $id, 'Authority' => $o->authority, 'Status' => $v['outcome'] === 'paid' ? 'OK' : 'NOK']);
    }

    public function returned(Request $r, string $id, Gateway $gateway)
    {
        $o = $this->order($id);
        abort_unless(is_string($o->authority) && hash_equals($o->authority, (string) $r->query('Authority')), 400);
        abort_unless(in_array($r->query('Status'), ['OK', 'NOK'], true), 400);
        if ($r->query('Status') === 'OK') {
            $this->reconcile($o, $gateway);
        } else {
            DB::table('mobile_orders')->where('id', $id)->where('state', 'pending')->update(['state' => 'cancelled', 'updated_at' => now()]);
        }

        return response()->view('noviman-mobile::returned')->header('Cache-Control', 'no-store');
    }

    public function reconcile(object $o, Gateway $gateway): void
    {
        if (! $o->authority || $o->kind !== 'topup' || $o->state === 'completed' || $o->mode !== Gateway::mode()) {
            return;
        }
        try {
            $ref = $gateway->verify($o);
        } catch (PaymentDeclined $e) {
            DB::table('mobile_orders')->where('id', $o->id)->whereIn('state', ['pending', 'unknown'])->update(['state' => 'failed', 'updated_at' => now()]);

            return;
        } catch (\Throwable $e) {
            return;
        }
        if (! $ref) {
            return;
        }
        DB::transaction(function () use ($o, $ref) {
            DB::table('users')->where('id', $o->user_id)->lockForUpdate()->first();
            $current = DB::table('mobile_orders')->where('id', $o->id)->lockForUpdate()->first();
            if ($current->state === 'completed') {
                return;
            }
            $this->ledger($current, $current->coins, 'افزایش موجودی');
            $this->state($o->id, 'completed', ['reference' => $ref]);
        }, 3);
    }

    private function ledger(object $o, int $coins, string $text): void
    {
        WalletEntry::create(['user_id' => $o->user_id, 'coins' => $coins, 'description' => $text.' · '.$o->id, 'source' => 'mobile']);
    }

    private function state(string $id,string $state,array $extra = []): void
    {
        DB::table('mobile_orders')->where('id',$id)->update($extra + ['state' => $state, 'updated_at' => now()]);
    }
}
