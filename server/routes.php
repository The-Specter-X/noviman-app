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

use Illuminate\Http\Request;
use Noviman\Mobile\CheckoutController;
use Noviman\Mobile\CommunityApi;
use Noviman\Mobile\LibraryController;
use Noviman\Mobile\RequireAccount;
use Noviman\Mobile\RequireVerified;

Route::prefix('api/v1')->middleware(['api', DeviceSession::class, 'throttle:120,1,mobile-api'])->group(function () {
    Route::get('filters', [CommunityApi::class, 'filters']);
    Route::get('groups', [CommunityApi::class, 'groups']);
    Route::get('groups/{id}', [CommunityApi::class, 'group'])->whereNumber('id');
    Route::get('rankings', fn (Request $r) => CatalogController::page(app(App\Http\Controllers\CatalogController::class)->rankings($r->merge(['type' => 'novels']))->getData()['novels']));
    Route::get('novels/{id}/discussion', [CommunityApi::class, 'discussion'])->whereNumber('id');
    Route::get('comments/{id}/replies', [CommunityApi::class, 'replies'])->whereNumber('id');
    Route::get('translations/{id}/segments/{revision}/{segment}', [CatalogController::class, 'segment'])->whereNumber(['id', 'revision', 'segment']);
    Route::middleware(RequireAccount::class)->group(function () {
        Route::get('library', [LibraryController::class, 'library']);
        Route::match(['get', 'put'], 'novels/{id}/bookmark', [LibraryController::class, 'bookmark'])->whereNumber('id');
        Route::match(['get', 'put'], 'translations/{id}/position', [LibraryController::class, 'position'])->whereNumber('id');
        Route::get('wallet', [CheckoutController::class, 'wallet']);
        Route::get('orders/{id}', [CheckoutController::class, 'status'])->whereUuid('id');
        Route::post('orders', [CheckoutController::class, 'create'])->middleware('throttle:15,1,mobile-orders');
        Route::put('groups/{id}/follow', [CommunityApi::class, 'follow'])->whereNumber('id');
        Route::get('inbox', [CommunityApi::class, 'inbox']);
        Route::post('inbox/{id}', [CommunityApi::class, 'inbox']);
        Route::match(['get', 'post'], 'tickets/{id?}', [CommunityApi::class, 'tickets'])->whereNumber('id')->middleware('throttle:40,1,mobile-support');
        Route::middleware(RequireVerified::class)->group(function () {
            Route::post('novels/{id}/discussion', [CommunityApi::class, 'post'])->whereNumber('id')->middleware('throttle:12,1,mobile-post');
            Route::post('novels/{id}/rating', [CommunityApi::class, 'rate'])->whereNumber('id');
            Route::post('reactions', [CommunityApi::class, 'react']);
            Route::post('comments/{id}/{action}', [CommunityApi::class, 'moderate'])->whereNumber('id')->whereIn('action', ['vote', 'report']);
        });
    });
});
Route::prefix('mobile/checkout')->middleware(['web', 'throttle:60,1,mobile-hosted'])->group(function () {
    Route::get('{id}', [CheckoutController::class, 'open'])->whereUuid('id')->middleware('signed:relative')->name('mobile.checkout.open');
    Route::post('{id}/confirm', [CheckoutController::class, 'confirm'])->whereUuid('id')->name('mobile.checkout.confirm');
    Route::post('{id}/simulate', [CheckoutController::class, 'simulate'])->whereUuid('id')->name('mobile.checkout.simulate');
    Route::get('{id}/return',[CheckoutController::class, 'returned'])->whereUuid('id')->name('mobile.checkout.return');
});
