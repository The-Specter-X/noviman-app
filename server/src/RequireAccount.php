<?php

namespace Noviman\Mobile;

use Closure;
use Illuminate\Http\Request;

final class RequireAccount
{
    public function handle(Request $r, Closure $next)
    {
        abort_unless($r->user(), 401);

        return $next($r);
    }
}
