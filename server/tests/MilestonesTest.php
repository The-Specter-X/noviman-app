<?php

namespace Noviman\Mobile\Tests;

use App\Models\CoinPackage;
use App\Models\Entitlement;
use App\Models\Novel;
use App\Models\Translation;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Str;
use Noviman\Mobile\Gateway;
use Tests\TestCase;

class MilestonesTest extends TestCase
{
    use RefreshDatabase;

    private $user;

    protected function setUp(): void
    {
        parent::setUp();
        $this->seed(DemoSeeder::class);
        $this->user = User::where('username', 'reader')->firstOrFail();
    }

    private function login(string $name = 'reader'): void
    {
        Auth::forgetGuards();
        $token = $this->postJson('/api/v1/session', ['login' => $name, 'password' => 'Noviman-demo-2026!'])->assertOk()->json('token');
        $this->withToken($token);
    }

    private function order(string $kind, int $item): array
    {
        $payload = ['operation' => (string) Str::uuid(), 'kind' => $kind, 'item' => $item];
        $a = $this->postJson('/api/v1/orders', $payload)->assertOk()->json();
        $this->postJson('/api/v1/orders', $payload)->assertOk()->assertJsonPath('id', $a['id']);

        return $a;
    }

    private function confirm(array $o)
    {
        $this->get($o['path'])->assertOk();

        return $this->post('/mobile/checkout/'.$o['id'].'/confirm');
    }

    public function test_off_mode_guest_and_libraries(): void
    {
        $this->getJson('/api/v1/wallet')->assertUnauthorized();
        $this->login();
        $this->getJson('/api/v1/wallet')->assertOk()->assertJsonPath('mode', 'disabled');
        $this->postJson('/api/v1/orders', [])->assertServiceUnavailable();
        $this->assertDatabaseCount('mobile_orders', 0);
        $id = Novel::published()->firstOrFail()->id;
        $this->putJson("/api/v1/novels/$id/bookmark", ['active' => true])->assertOk()->assertJsonPath('active', true);
        $this->getJson('/api/v1/library')->assertOk()->assertJsonFragment(['id' => $id]);
        $this->putJson("/api/v1/novels/$id/bookmark", ['active' => false])->assertOk()->assertJsonPath('active', false);
        $t = Translation::published()->where('coin_price', 0)->firstOrFail();
        $url = "/api/v1/translations/$t->id/position";
        $p = ['base' => 0, 'revision' => 1, 'offset' => 32, 'fraction' => 0.45, 'furthest' => 80, 'complete' => false];
        $this->putJson($url, $p)->assertOk()->assertJsonPath('base', 1);
        $this->putJson($url, array_merge($p, ['offset' => 19, 'furthest' => 90, 'complete' => true]))->assertConflict()->assertJsonPath('offset', 32)->assertJsonPath('complete', true);
        $this->getJson($url)->assertOk()->assertJsonPath('furthest', 90);
    }

    public function test_external_topup_verified_once_and_cannot_unlock_anything(): void
    {
        config(['noviman-mobile.mode' => 'simulator']);
        $this->login();
        $p = CoinPackage::firstOrFail();
        $initial = $this->user->walletEntries()->sum('coins');
        $owned = Entitlement::count();
        $o = $this->order('topup', $p->id);
        $base = '/mobile/checkout/'.$o['id'];
        $this->get($base)->assertForbidden();
        $this->post("$base/confirm")->assertForbidden();
        $this->confirm($o)->assertOk();
        $this->post("$base/confirm")->assertForbidden();
        $authority = DB::table('mobile_orders')->find($o['id'])->authority;
        $this->get("$base/return?Status=OK&Authority=wrong")->assertBadRequest();
        $this->get("$base/return?Status=OK&Authority=$authority")->assertOk();
        $this->assertEquals($initial, $this->user->walletEntries()->sum('coins'));
        $this->post("$base/simulate", ['outcome' => 'delay'])->assertOk();
        $this->artisan('noviman:reconcile-payment', ['order' => $o['id']])->assertSuccessful();
        foreach (['OK', 'OK', 'NOK'] as $status) {
            $this->get("$base/return?Status=$status&Authority=$authority")->assertOk();
        }
        $this->getJson('/api/v1/orders/'.$o['id'])->assertOk()->assertJsonPath('state', 'completed');
        $this->assertEquals($initial + $p->coins, $this->user->walletEntries()->sum('coins'));
        $this->assertEquals($owned, Entitlement::count());
        $this->login('translator');
        $this->getJson('/api/v1/orders/'.$o['id'])->assertNotFound();
    }

    public function test_cancel_price_change_insufficient_and_one_translation_purchase(): void
    {
        config(['noviman-mobile.mode' => 'simulator']);
        $this->login();
        $p = CoinPackage::firstOrFail();
        $o = $this->order('topup', $p->id);
        $this->confirm($o)->assertOk();
        $result = $this->post('/mobile/checkout/'.$o['id'].'/simulate', ['outcome' => 'cancel'])->assertRedirect();
        $this->get($result->headers->get('Location'))->assertOk();
        $this->assertDatabaseHas('mobile_orders', ['id' => $o['id'], 'state' => 'cancelled']);
        $t = Translation::published()->where('coin_price', '>', 0)->whereDoesntHave('entitlements', fn ($q) => $q->where('user_id', $this->user->id))->firstOrFail();
        $initial = $this->user->walletEntries()->sum('coins');
        $old = $this->order('unlock', $t->id);
        $t->update(['coin_price' => 20000]);
        $this->confirm($old)->assertOk();
        $this->assertDatabaseHas('mobile_orders', ['id' => $old['id'], 'state' => 'price_changed']);
        $poor = $this->order('unlock', $t->id);
        $this->confirm($poor)->assertOk();
        $this->assertDatabaseHas('mobile_orders', ['id' => $poor['id'], 'state' => 'insufficient']);
        $t->update(['coin_price' => 10]);
        $a = $this->order('unlock', $t->id);
        $b = $this->order('unlock', $t->id);
        $this->confirm($a)->assertOk();
        $this->confirm($b)->assertOk();
        $this->assertDatabaseHas('mobile_orders', ['id' => $a['id'], 'state' => 'completed']);
        $this->assertDatabaseHas('mobile_orders', ['id' => $b['id'], 'state' => 'owned']);
        $this->assertEquals($initial - 10, $this->user->walletEntries()->sum('coins'));
        $this->assertSame(1, Entitlement::where('translation_id', $t->id)->where('user_id', $this->user->id)->count());
        $this->getJson("/api/v1/translations/$t->id/content")->assertOk();
    }

    public function test_private_revisioned_comic_and_format_negotiation(): void
    {
        $this->artisan('noviman:demo-comic')->assertSuccessful();
        $n = Novel::where('slug', 'mobile-demo-comic')->firstOrFail();
        $t = $n->translations()->firstOrFail();
        $base = "/api/v1/translations/$t->id";
        $this->getJson("$base/content")->assertStatus(406);
        $manifest = $this->getJson("$base/content?format=segments")->assertOk()->assertJsonMissingPath('body')->json();
        $this->assertCount(3, $manifest['segments']);
        $id = $manifest['segments'][0]['id'];
        $this->get("$base/segments/1/$id")->assertOk()->assertHeader('Content-Type', 'image/webp');
        $this->get("$base/segments/2/$id")->assertNotFound();
        $t->update(['coin_price' => 10]);
        $this->getJson("$base/content?format=segments")->assertForbidden();
        $this->getJson("$base/segments/1/$id")->assertForbidden();
    }

    public function test_scoped_community_tickets_and_catalog(): void
    {
        $id = Novel::published()->firstOrFail()->id;
        foreach (['/filters', '/rankings', '/groups', '/novels?sort=popular', "/novels/$id/discussion"] as $url) {
            $this->getJson('/api/v1'.$url)->assertOk();
        }
        $this->postJson("/api/v1/novels/$id/discussion", [])->assertUnauthorized();
        $this->login();
        $this->postJson("/api/v1/novels/$id/discussion", ['kind' => 'comment', 'body' => 'نیم‌فاصله ۱۲۳ / A9'])->assertNoContent();
        $this->getJson("/api/v1/novels/$id/discussion")->assertOk()->assertJsonFragment(['body' => 'نیم‌فاصله ۱۲۳ / A9']);
        $this->postJson('/api/v1/tickets', ['subject' => 'آزمون', 'body' => 'پیام خصوصی'])->assertNoContent();
        $ticket = $this->getJson('/api/v1/tickets')->assertOk()->json('data.0.id');
        $this->getJson("/api/v1/tickets/$ticket")->assertOk();
        $this->login('translator');
        $this->getJson("/api/v1/tickets/$ticket")->assertNotFound();
        $this->postJson("/api/v1/tickets/$ticket", ['body' => 'x'])->assertNotFound();
    }

    public function test_gateway_sandbox_exact_rials_and_recovery_contract(): void
    {
        Http::preventStrayRequests();
        $merchant = (string) Str::uuid();
        config(['noviman-mobile.mode' => 'sandbox', 'noviman-mobile.merchant' => $merchant, 'noviman-mobile.public_origin' => 'https://sandbox.example.test']);
        $authority = 'S'.str_repeat('0', 35);
        Http::fake(['https://sandbox.zarinpal.com/pg/v4/payment/request.json' => Http::response(['data' => ['code' => 100, 'authority' => $authority]]), 'https://sandbox.zarinpal.com/pg/v4/payment/verify.json' => Http::response(['data' => ['code' => 101, 'ref_id' => 556677]])]);
        $o = (object) ['id' => (string) Str::uuid(), 'mode' => 'sandbox', 'merchant_stamp' => hash('sha256', $merchant), 'rials' => 135000, 'authority' => $authority];
        $gateway = new Gateway;
        $this->assertSame($authority, $gateway->request($o, 'https://sandbox.example.test/return'));
        $this->assertSame('556677', $gateway->verify($o));
        Http::assertSent(fn ($r) => $r['amount'] === 135000 && ($r['currency'] ?? null) === 'IRR' && $r['merchant_id'] === $merchant);
        Http::assertSent(fn ($r) => $r['amount'] === 135000 && ($r['authority'] ?? null) === $authority);
    }

    public function test_profile_and_owned_purchases_are_account_scoped(): void
    {
        $this->postJson('/api/v1/register', ['username' => 'new_reader', 'email' => 'new@example.test', 'password' => 'demo-secret-456', 'password_confirmation' => 'demo-secret-456'])->assertCreated();
        $this->postJson('/api/v1/recovery', ['email' => 'missing@example.test'])->assertNoContent();
        $this->login();
        $this->putJson('/api/v1/account', ['action' => 'phone', 'current_password' => 'wrong', 'phone' => null])->assertForbidden();
        $this->putJson('/api/v1/account', ['action' => 'phone', 'current_password' => 'Noviman-demo-2026!', 'phone' => '+989111111111'])->assertNoContent();
        $this->getJson('/api/v1/account')->assertJsonPath('phone', '+989111111111');
        $this->getJson('/api/v1/owned')->assertOk()->assertJsonFragment(['group' => 'ماه‌نویس']);
        $this->getJson('/api/v1/releases')->assertOk()->assertJsonStructure(['data' => [['translation', 'group', 'novel' => ['id', 'title']]]]);
    }

    public function test_import_cuts_a_tall_page_and_keeps_ownership_on_revision_change(): void
    {
        $this->login();
        $t = Translation::published()->where('coin_price', '>', 0)->whereHas('entitlements', fn ($q) => $q->where('user_id', $this->user->id))->firstOrFail();
        $dir = sys_get_temp_dir().'/comic-'.Str::uuid();
        mkdir($dir);
        try {
            $im = imagecreatetruecolor(180, 4100);
            imagepng($im, $dir.'/01.png');
            $rev = $t->version + 1;
            $this->artisan('noviman:import-comic', ['translation' => $t->id, 'directory' => $dir])->assertSuccessful();
            $response = $this->getJson("/api/v1/translations/$t->id/content?format=segments")->assertOk()->assertJsonPath('revision', $rev)->json();
            $this->assertCount(3, $response['segments']);
            $this->assertSame(4100, array_sum(array_column($response['segments'], 'height')));
            foreach ($response['segments'] as $panel) {
                $this->assertLessThanOrEqual(1600, $panel['height']);
            }
        } finally {
            unlink($dir.'/01.png');
            rmdir($dir);
        }
    }
}
