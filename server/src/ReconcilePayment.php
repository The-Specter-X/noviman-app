<?php

namespace Noviman\Mobile;

use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;

final class ReconcilePayment extends Command
{
    protected $signature = 'noviman:reconcile-payment {order}';

    protected $description = 'Verify a mobile top-up against its original provider and recover missing wallet credit';

    public function handle(CheckoutController $controller, Gateway $gateway): int
    {
        $o = DB::table('mobile_orders')->find($this->argument('order'));
        if (! $o || $o->mode !== Gateway::mode() || ! $o->authority) {
            return self::FAILURE;
        }
        $controller->reconcile($o, $gateway);
        $state = DB::table('mobile_orders')->where('id', $o->id)->value('state');
        $this->line($state);

        return $state === 'completed' ? self::SUCCESS : self::FAILURE;
    }
}
