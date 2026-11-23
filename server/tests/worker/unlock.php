<?php

// Separate Laravel boot and PDO connection for the MariaDB race test.
use Illuminate\Contracts\Console\Kernel;
use Illuminate\Support\Facades\DB;
use Noviman\Mobile\CheckoutController;

[, $root,$id,$barrier] = $argv;
require $root.'/vendor/autoload.php';
$app = require $root.'/bootstrap/app.php';
$app->make(Kernel::class)->bootstrap();
if (! $app->environment('testing')) {
    exit(2);
}
$order = DB::table('mobile_orders')->where('mode', 'simulator')->where('kind', 'unlock')->find($id);
if (! $order) {
    exit(3);
}
touch($barrier.$id);
$deadline = microtime(true) + 15;
while (is_file($barrier) && microtime(true) < $deadline) {
    clearstatcache();
    usleep(2000);
}
if (is_file($barrier)) {
    exit(4);
}
app(CheckoutController::class)->unlock($order);
