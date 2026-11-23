<?php

namespace Noviman\Mobile;

use Illuminate\Http\Request;
use Illuminate\Support\Facades\Hash;

final class AccountController
{
    public function login(Request $request)
    {
        $data = $request->validate(['login' => 'required|string|max:254', 'password' => 'required|string|max:128']);
        $name = mb_strtolower(trim($data['login']));
        $user = MobileAccount::where(str_contains($name, '@') ? 'email' : 'username', $name)->first();
        abort_unless($user && Hash::check($data['password'], $user->password), 401);
        $token = $user->createToken('Noviman Android', ['mobile', $user->passwordStamp()], now()->addDays(30));

        return ['id' => $user->id, 'username' => $user->username, 'token' => $token->plainTextToken];
    }

    public function account(Request $request)
    {
        $user = $request->user();
        abort_unless($user, 401);

        return ['id' => $user->id, 'username' => $user->username,
            'email' => $user->email, 'phone' => $user->phone, 'verified' => $user->hasVerifiedEmail(), 'balance' => (int) $user->walletEntries()->sum('coins')];
    }

    public function logout(Request $request)
    {
        abort_unless($request->user(), 401);
        $request->user()->currentAccessToken()->delete();

        return response()->noContent();
    }
}
