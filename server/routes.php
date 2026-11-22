<?php

use Illuminate\Support\Facades\Route;
use Noviman\Mobile\AccountController;
use Noviman\Mobile\CatalogController;
use Noviman\Mobile\DeviceSession;

Route::prefix('api/v1')->middleware(['api', DeviceSession::class])->group(function () {
    Route::post('session', [AccountController::class, 'login'])->middleware('throttle:login');
    Route::delete('session', [AccountController::class, 'logout']);
    Route::get('account', [AccountController::class, 'account']);
    Route::get('novels', [CatalogController::class, 'index']);
    Route::get('novels/{id}/chapters', [CatalogController::class, 'chapters'])->whereNumber('id');
    Route::get('translations/{id}/content', [CatalogController::class, 'content'])->whereNumber('id');
});
