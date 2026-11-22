<?php

namespace Noviman\Mobile;

use App\Models\User;
use Laravel\Sanctum\HasApiTokens;

final class MobileAccount extends User
{
    use HasApiTokens;

    protected $table = 'users';

    // Reuse the website model’s relationships, all keyed by user_id.
    public function getForeignKey(): string
    {
        return 'user_id';
    }

    public function passwordStamp(): string
    {
        return 'credential:'.hash_hmac('sha256', $this->getAuthPassword(), config('app.key'));
    }
}
