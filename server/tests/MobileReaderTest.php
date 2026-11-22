<?php

namespace Noviman\Mobile\Tests;

use App\Models\Novel;
use App\Models\Translation;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Noviman\Mobile\MobileAccount;
use Tests\TestCase;

class MobileReaderTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();
        $this->seed(DemoSeeder::class);
    }

    private function token(): string
    {
        return $this->postJson('/api/v1/session', ['login' => 'reader', 'password' => 'Noviman-demo-2026!'])
            ->assertOk()->json('token');
    }

    public function test_catalog_lists_public_metadata_and_free_text_only_after_admission(): void
    {
        $novel = Novel::where('slug', 'city-of-last-stars')->firstOrFail();
        $this->getJson('/api/v1/novels?q='.rawurlencode($novel->title))->assertOk()->assertJsonPath('data.0.id', $novel->id);
        $this->getJson('/api/v1/novels?page=0')->assertUnprocessable();
        $variants = $this->getJson("/api/v1/novels/$novel->id/chapters")->assertOk()->json('data');
        foreach ($variants as $v) {
            $this->assertArrayNotHasKey('body', $v);
            $this->assertLessThanOrEqual(12, $v['number']);
            $this->assertFalse($v['owned']);
        }
        $free = collect($variants)->firstWhere('price', 0);
        $this->getJson('/api/v1/translations/'.$free['id'].'/content')->assertOk()
            ->assertJsonPath('body', Translation::findOrFail($free['id'])->body);
        $draft = Translation::where('state', 'draft')->firstOrFail();
        $this->getJson("/api/v1/translations/$draft->id/content")->assertNotFound();
    }

    public function test_paid_translation_access_and_revocation(): void
    {
        $token = $this->token();
        $novel = Novel::where('slug', 'city-of-last-stars')->firstOrFail();
        $this->withToken($token);
        $this->getJson('/api/v1/account')->assertOk()->assertJsonPath('username', 'reader');
        $variants = collect($this->getJson("/api/v1/novels/$novel->id/chapters")->assertOk()->json('data'))->where('number', 4);
        $owned = $variants->firstWhere('owned', true);
        $locked = $variants->firstWhere('owned', false);
        $this->assertSame('ماه‌نویس', $owned['group']);
        $this->getJson('/api/v1/translations/'.$owned['id'].'/content')->assertOk()->assertJsonPath('id', $owned['id']);
        DB::enableQueryLog();
        $this->getJson('/api/v1/translations/'.$locked['id'].'/content')->assertForbidden()->assertJsonMissingPath('body');
        foreach (DB::getQueryLog() as $query) {
            $this->assertDoesNotMatchRegularExpression('/select\s+(\*|.*["`]?body["`]?).*from\s+["`]translations["`]/i', $query['query']);
        }
        $this->deleteJson('/api/v1/session')->assertNoContent();
        Auth::forgetGuards();
        $this->getJson('/api/v1/account')->assertUnauthorized();
    }

    public function test_token_expires_and_password_changes_invalidate_existing_credentials(): void
    {
        $this->postJson('/api/v1/session', ['login' => 'reader', 'password' => 'wrong'])->assertUnauthorized();
        $token = $this->token();
        $this->withToken($token);
        MobileAccount::where('username', 'reader')->firstOrFail()->update(['password' => 'new-demo-secret']);
        $this->getJson('/api/v1/account')->assertUnauthorized();
        $this->withToken('unknown')->getJson('/api/v1/novels')->assertUnauthorized();
    }

    public function test_expired_device_token_cannot_read_account(): void
    {
        $token = $this->token();
        $this->travel(31)->days();
        $this->withToken($token)->getJson('/api/v1/account')->assertUnauthorized();
    }
}
