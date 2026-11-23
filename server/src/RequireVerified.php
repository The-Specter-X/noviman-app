<?php

namespace Noviman\Mobile;

use Closure;
use Illuminate\Http\Request;

final class RequireVerified
{
    public function handle(Request $r, Closure $next)
    {
        abort_unless($r->user()?->hasVerifiedEmail(), 403);

        return $next($r);
    }
}
