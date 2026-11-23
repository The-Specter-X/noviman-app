<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('reading_progress', function (Blueprint $t) {
            $t->unsignedInteger('mobile_version')->default(0);
            $t->json('mobile_anchor')->nullable();
        });
        Schema::create('mobile_orders', function (Blueprint $t) {
            $t->uuid('id')->primary();
            $t->foreignId('user_id')->constrained()->restrictOnDelete();
            $t->string('kind', 12);
            $t->unsignedBigInteger('item');
            $t->string('mode', 12);
            $t->unsignedInteger('coins');
            $t->unsignedBigInteger('rials')->default(0);
            $t->string('state', 20)->default('created');
            $t->string('authority')->nullable()->unique();
            $t->string('reference')->nullable();
            $t->string('merchant_stamp')->nullable();
            $t->boolean('simulated_paid')->default(false);
            $t->timestamp('claimed_at')->nullable();
            $t->timestamps();
            $t->index(['user_id', 'created_at']);
        });
        Schema::create('mobile_comic_segments', function (Blueprint $t) {
            $t->id();
            $t->foreignId('translation_id')->constrained()->cascadeOnDelete();
            $t->unsignedInteger('revision');
            $t->unsignedInteger('position');
            $t->unsignedInteger('width');
            $t->unsignedInteger('height');
            $t->string('file');
            $t->unique(['translation_id', 'revision', 'position'], 'comic_revision_order');
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('mobile_comic_segments');
        Schema::dropIfExists('mobile_orders');
        Schema::table('reading_progress', fn (Blueprint $t) => $t->dropColumn(['mobile_version', 'mobile_anchor']));
    }
};
