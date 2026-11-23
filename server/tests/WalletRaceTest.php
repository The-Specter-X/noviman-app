<?php

namespace Noviman\Mobile\Tests;

use App\Models\Entitlement;
use App\Models\Translation;
use App\Models\User;
use App\Models\WalletEntry;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\DatabaseMigrations;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;
use Symfony\Component\Process\Process;
use Tests\TestCase;

class WalletRaceTest extends TestCase
{
    use DatabaseMigrations {runDatabaseMigrations as private migrateRaceDatabase; }

    public function runDatabaseMigrations(): void
    {
        if (DB::connection()->getDriverName() !== 'sqlite') {
            $this->migrateRaceDatabase();
        }
    }

    public function test_independent_database_connections_cannot_overspend(): void
    {
        if (DB::connection()->getDriverName() === 'sqlite') {
            $this->markTestSkipped('Row locking is tested on MariaDB.');
        }
        $this->seed(DemoSeeder::class);
        $u = User::where('username', 'reader')->firstOrFail();
        $balance = (int) $u->walletEntries()->sum('coins');
        $variants = Translation::published()->where('coin_price', '>', 0)->whereDoesntHave('entitlements', fn ($q) => $q->where('user_id', $u->id))->limit(2)->get();
        $operations = [];
        foreach ($variants as $t) {
            $t->update(['coin_price' => $balance]);
            $id = (string) Str::uuid();
            $operations[] = $id;
            DB::table('mobile_orders')->insert(['id' => $id, 'user_id' => $u->id, 'kind' => 'unlock', 'item' => $t->id, 'mode' => 'simulator', 'coins' => $balance, 'created_at' => now(), 'updated_at' => now()]);
        }
        $barrier = tempnam(sys_get_temp_dir(), 'wallet-race-');
        try {
            foreach ($operations as $id) {
                $p = new Process([PHP_BINARY, __DIR__.'/worker/unlock.php', base_path(), $id, $barrier], base_path(), ['APP_ENV' => 'testing', 'NOVIMAN_MOBILE_COMMERCE' => 'simulator']);
                $p->setTimeout(25);
                $p->start();
                $workers[] = $p;
            }
            $deadline = microtime(true) + 12;
            while ((! file_exists($barrier.$operations[0]) || ! file_exists($barrier.$operations[1])) && microtime(true) < $deadline) {
                usleep(10000);
            }
            unlink($barrier);
            foreach ($workers as $p) {
                $p->wait();
                $this->assertTrue($p->isSuccessful(), $p->getErrorOutput().$p->getOutput());
            }
        } finally {
            foreach ($operations as $id) {
                @unlink($barrier.$id);
            }@unlink($barrier);
        }
        $this->assertEquals(0, $u->walletEntries()->sum('coins'));
        $this->assertEquals(1, WalletEntry::where('source', 'mobile')->count());
        $this->assertEquals(1, Entitlement::where('source', 'mobile')->count());
        $this->assertEqualsCanonicalizing(['completed', 'insufficient'], DB::table('mobile_orders')->whereIn('id', $operations)->pluck('state')->all());
    }
}
