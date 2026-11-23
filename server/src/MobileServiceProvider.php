<?php

namespace Noviman\Mobile;

use Illuminate\Support\ServiceProvider;

final class MobileServiceProvider extends ServiceProvider
{
    public function register(): void
    {
        $this->mergeConfigFrom(__DIR__.'/../config/mobile.php', 'noviman-mobile');
    }

    public function boot(): void
    {
        $this->loadMigrationsFrom(__DIR__.'/../database/migrations');
        $this->loadViewsFrom(__DIR__.'/../resources/views', 'noviman-mobile');
        if ($this->app->runningInConsole()) {
            $this->commands([DemoComic::class, ImportComic::class, ReconcilePayment::class]);
        }
        $this->loadRoutesFrom(__DIR__.'/../routes.php');
    }
}
