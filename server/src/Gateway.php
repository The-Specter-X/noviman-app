<?php

namespace Noviman\Mobile;

use Illuminate\Support\Facades\Http;
use Illuminate\Support\Str;

final class Gateway
{
    public static function mode(): string
    {
        $mode = config('noviman-mobile.mode');
        if ($mode === 'simulator' && app()->environment('local', 'testing')) {
            return $mode;
        }
        if ($mode === 'sandbox' && app()->environment('production')) {
            return 'disabled';
        }
        $origin = config('noviman-mobile.public_origin');
        if (in_array($mode, ['sandbox', 'live'], true) && Str::isUuid(config('noviman-mobile.merchant') ?? '') &&
           is_string($origin) && preg_match('~^https://[a-z0-9.-]+(:[0-9]+)?$~i', $origin)) {
            return $mode;
        }

        return 'disabled';
    }

    public static function origin(string $mode): string
    {
        return $mode === 'sandbox' ? 'https://sandbox.zarinpal.com' : 'https://payment.zarinpal.com';
    }

    public function request(object $order, string $callback): string
    {
        if ($order->mode === 'simulator') {
            return 'S'.Str::random(35);
        }
        $data = $this->call($order, 'request', ['amount' => (int) $order->rials, 'currency' => 'IRR', 'description' => 'خرید سکه نویمَن', 'callback_url' => $callback, 'metadata' => ['order_id' => $order->id]]);
        abort_unless(($data['code'] ?? 0) === 100 && preg_match($order->mode === 'sandbox' ? '/^S[A-Za-z0-9]{35}$/D' : '/^A[A-Za-z0-9]{35}$/D', $data['authority'] ?? ''), 502);

        return $data['authority'];
    }

    public function verify(object $order): ?string
    {
        if ($order->mode === 'simulator') {
            return $order->simulated_paid ? 'demo-'.$order->id : null;
        }
        $data = $this->call($order, 'verify', ['amount' => (int) $order->rials, 'authority' => $order->authority]);

        return in_array($data['code'] ?? null, [100, 101], true) && ! empty($data['ref_id']) ? (string) $data['ref_id'] : null;
    }

    private function call(object $o, string $method, array $fields): array
    {
        $merchant = config('noviman-mobile.merchant');
        abort_unless($o->mode === self::mode() && hash_equals($o->merchant_stamp, hash('sha256', (string) $merchant)), 503);
        $response = Http::asJson()->acceptJson()->withoutRedirecting()->connectTimeout(5)->timeout(15)
            ->post(self::origin($o->mode).'/pg/v4/payment/'.$method.'.json', $fields + ['merchant_id' => $merchant]);
        if ($method === 'verify' && $response->json('errors.code') === -51) {
            throw new PaymentDeclined;
        }

        return $response->throw()->json('data') ?? [];
    }
}
