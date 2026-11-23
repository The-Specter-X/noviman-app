<?php

namespace Noviman\Mobile;

use Closure;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Auth;
use Symfony\Component\HttpFoundation\Response;

final class DeviceSession
{
    public function handle(Request $request, Closure $next): Response
    {
        $user = null;
        if ($request->hasHeader('Authorization')) {
            $guard = Auth::guard('sanctum');
            $guard->forgetUser();
            $user = $guard->user();
            abort_unless($request->bearerToken() && $user instanceof MobileAccount
                && $user->tokenCan('mobile') && $user->tokenCan($user->passwordStamp()), 401);
        }

        $request->setUserResolver(fn () => $user);

        $response = $next($request);
        $response->headers->set('Cache-Control', 'private, no-store');

        return $response;
    }
}
