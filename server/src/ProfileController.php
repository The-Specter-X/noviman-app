<?php

namespace Noviman\Mobile;

use App\Models\User;
use Illuminate\Auth\Events\Registered;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Password;
use Illuminate\Support\Str;
use Illuminate\Validation\Rules\Password as PasswordRule;

final class ProfileController
{
    public function register(Request $r)
    {
        $r->merge(['email' => mb_strtolower(trim((string) $r->input('email'))), 'username' => mb_strtolower(trim((string) $r->input('username')))]);
        $values = $r->validate(['username' => 'required|regex:/^[a-z0-9_]{3,30}$/|unique:users,username', 'email' => 'required|email|max:254|unique:users,email', 'password' => ['required', 'confirmed', 'max:128', PasswordRule::min(10)]]);
        $u = User::create($values + ['name' => $values['username']]);
        event(new Registered($u));

        return response()->json(['created' => true], 201);
    }

    public function recover(Request $r)
    {
        $r->validate(['email' => 'required|email|max:254']);
        Password::sendResetLink(['email' => mb_strtolower(trim($r->string('email')))]);

        return response()->noContent();
    }

    public function verification(Request $r)
    {
        $u = User::findOrFail($r->user()->id);
        if (! $u->hasVerifiedEmail()) {
            $u->sendEmailVerificationNotification();
        }

        return response()->noContent();
    }

    public function update(Request $r)
    {
        $input = $r->validate(['action' => 'required|in:password,phone', 'current_password' => 'required|string|max:128']);
        $r->validate($input['action'] === 'password' ? ['password' => 'required|confirmed|string|min:10|max:128'] : ['phone' => 'present|nullable|regex:/^\+98[0-9]{10}$/']);
        DB::transaction(function () use ($r, $input) {
            $u = MobileAccount::whereKey($r->user()->id)->lockForUpdate()->firstOrFail();
            abort_unless(Hash::check($input['current_password'], $u->password), 403);
            if ($input['action'] === 'password') {
                $u->forceFill(['password' => $r->input('password'), 'remember_token' => Str::random(60)])->save();
                DB::table('sessions')->where('user_id', $u->id)->delete();
                $u->tokens()->delete();
            } else {
                $u->update(['phone' => $r->input('phone')]);
            }
        });

        return response()->noContent();
    }
}
