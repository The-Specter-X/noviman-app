<?php

namespace Noviman\Mobile;

use Illuminate\Support\ServiceProvider;

final class MobileServiceProvider extends ServiceProvider
{
    public function boot(): void
    {
        $this->loadRoutesFrom(__DIR__.'/../routes.php');
    }
}
