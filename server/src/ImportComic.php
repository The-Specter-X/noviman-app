<?php

namespace Noviman\Mobile;

use App\Models\Translation;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

final class ImportComic extends Command
{
    protected $signature = 'noviman:import-comic {translation : Existing translation ID} {directory : Local ordered PNG, JPEG or WebP page files}';

    protected $description = 'Prepare private WebP segments and atomically publish a new revision of a translation';

    public function handle(): int
    {
        $t = Translation::findOrFail($this->argument('translation'), ['id', 'version']);
        $source = realpath($this->argument('directory'));
        if (! $source || ! is_dir($source)) {
            return self::FAILURE;
        }
        $files = array_filter(iterator_to_array(new \FilesystemIterator($source)), fn ($f) => $f->isFile() && ! $f->isLink() && in_array(strtolower($f->getExtension()), ['jpg', 'jpeg', 'png', 'webp'], true));
        uksort($files, 'strnatcasecmp');
        if (! $files) {
            $this->error('No source pages found.');

            return self::FAILURE;
        }
        $disk = Storage::disk('local');
        $prefix = 'mobile-comics/'.$t->id.'/'.Str::uuid();
        $revision = $t->version + 1;
        $rows = [];
        try {
            foreach ($files as $file) {
                $path = $file->getPathname();
                $size = getimagesize($path);
                if (! $size || $size[0] * $size[1] > 16000000 || $file->getSize() > 32 * 1024 * 1024) {
                    throw new \RuntimeException('Source page exceeds the decode budget.');
                }
                $im = imagecreatefromstring(file_get_contents($path));
                if (! $im) {
                    throw new \RuntimeException('Unreadable source page.');
                }
                $w = min(1080, imagesx($im));
                $h = max(1, (int) round(imagesy($im) * $w / imagesx($im)));
                $im = imagescale($im, $w, $h);
                for ($top = 0; $top < $h;) {
                    $height = min(1600, $h - $top);
                    if ($top + $height < $h) {
                        // Favor a quiet horizontal gutter near the end of the panel.
                        $best = PHP_INT_MAX;
                        for ($y = $top + $height - 160; $y < $top + $height; $y += 4) {
                            $score = 0;
                            $last = null;
                            for ($x = 0; $x < $w; $x += 12) {
                                $color = imagecolorat($im, $x, $y);
                                $gray = (($color >> 16) & 255) + (($color >> 8) & 255) + ($color & 255);
                                if ($last !== null) {
                                    $score += abs($gray - $last);
                                }
                                $last = $gray;
                            }
                            if ($score <= $best) {
                                $cut = $y;
                                $best = $score;
                            }
                        }
                        $height = $cut - $top;
                    }
                    $panel = imagecrop($im, ['x' => 0, 'y' => $top, 'width' => $w, 'height' => $height]);
                    $position = count($rows);
                    $dest = "$prefix/$position.webp";
                    ob_start();
                    try {
                        $ok = imagewebp($panel, null, 83);
                        $bytes = ob_get_contents();
                    } finally {
                        ob_end_clean();
                    }
                    if (! $ok || ! $bytes || ! $disk->put($dest, $bytes)) {
                        throw new \RuntimeException('Unable to store prepared segment.');
                    }
                    $rows[] = ['translation_id' => $t->id, 'revision' => $revision, 'position' => $position, 'width' => $w, 'height' => $height, 'file' => $dest];
                    $top += $height;
                    unset($panel,$bytes);
                }
                unset($im);
            }
            DB::transaction(function () use ($t, $revision, $rows) {
                $current = Translation::whereKey($t->id)->lockForUpdate()->firstOrFail(['id', 'version']);
                if ($current->version !== $t->version) {
                    throw new \RuntimeException('Translation changed during import. Rerun with the current revision.');
                }
                foreach (array_chunk($rows, 100) as $chunk) {
                    DB::table('mobile_comic_segments')->insert($chunk);
                }
                $current->update(['version' => $revision]);
            }, 3);
        } catch (\Throwable $e) {
            $disk->deleteDirectory($prefix);
            throw $e;
        }
        $this->info(count($rows)." segments published in revision $revision.");

        return self::SUCCESS;
    }
}
