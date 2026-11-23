<?php

namespace Noviman\Mobile;

use App\Models\Group;
use App\Models\Novel;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Storage;

final class DemoComic extends Command
{
    protected $signature = 'noviman:demo-comic';

    protected $description = 'Install a private three-panel comic into a disposable local demo';

    public function handle(): int
    {
        if (! app()->environment('local', 'testing') || ! function_exists('imagewebp')) {
            return self::FAILURE;
        }
        DB::transaction(function () {
            $n = Novel::firstOrCreate(['slug' => 'mobile-demo-comic'], ['title' => 'آخرین نور · کمیک', 'author' => 'نویمَن', 'synopsis' => 'سه تصویر از سفر شبانه در کوهستان.', 'search_text' => 'آخرین نور کمیک', 'published_at' => now(), 'last_release_at' => now()]);
            $g = Group::firstOrCreate(['slug' => 'mobile-demo-studio'], ['name' => 'استودیوی کمیک', 'bio' => 'نمونهٔ آزمایشی']);
            $n->groups()->syncWithoutDetaching([$g->id => ['status' => 'ongoing']]);
            $c = $n->chapters()->firstOrCreate(['number' => 1]);
            $t = $c->translations()->firstOrCreate(['group_id' => $g->id], ['version' => 1, 'title' => 'سفر شبانه', 'body' => '', 'state' => 'published', 'published_at' => now()]);
            for ($i = 0; $i < 3; $i++) {
                $im = imagecreatetruecolor(600, 800);
                imagefill($im, 0, 0, imagecolorallocate($im, 28 + $i * 16, 24, 58 + $i * 15));
                imagefilledellipse($im, 170 + $i * 80, 180, 96, 96, imagecolorallocate($im, 250, 216, 161));
                foreach ([0, 1, 2] as $j) {
                    $bottom = 600 + $j * 80;
                    imagefilledpolygon($im, [-100, 800, 0, $bottom - 80, 160, $bottom - 240 + $i * 20, 330, $bottom - 110, 510, $bottom - 300, 700, $bottom - 100, 700, 800], imagecolorallocate($im, 88 - $j * 25, 70 - $j * 20, 116 - $j * 30));
                }
                ob_start();
                imagewebp($im, null, 82);
                $bytes = ob_get_clean();
                $file = "mobile-demo/$t->id/$t->version/$i.webp";
                if (! Storage::disk('local')->put($file, $bytes)) {
                    throw new \RuntimeException('Private storage unavailable');
                }
                DB::table('mobile_comic_segments')->updateOrInsert(['translation_id' => $t->id, 'revision' => $t->version, 'position' => $i], ['file' => $file, 'width' => 600, 'height' => 800]);
            }
        });

        return self::SUCCESS;
    }
}
