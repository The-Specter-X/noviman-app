<?php

namespace Noviman\Mobile;

use App\Models\Novel;
use App\Models\Translation;
use App\Services\Persian;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Storage;

final class CatalogController
{
    public function index(Request $request)
    {
        $data = $request->validate(['q' => 'nullable|string|max:120', 'page' => 'integer|min:1']);
        if ($request->hasAny(['sort', 'group', 'genre', 'min', 'status', 'hide'])) {
            return self::page(app(\App\Http\Controllers\CatalogController::class)->browse($request)->getData()['novels']);
        }
        $query = Novel::catalog();
        if (! empty($data['q'])) {
            $term = strtr(Persian::normalize($data['q']), ['!' => '!!', '%' => '!%', '_' => '!_']);
            $query->whereRaw("search_text like ? escape '!'", ['%'.$term.'%']);
        }
        $page = $query->orderByDesc('last_release_at')->orderBy('id')->simplePaginate(24);

        return self::page($page);
    }

    public static function page($page): array
    {
        return ['data' => $page->getCollection()->map(fn ($n) => self::summary($n)), 'more' => $page->hasMorePages()];
    }

    private static function summary(Novel $n): array
    {
        return ['id' => $n->id, 'title' => $n->title, 'author' => $n->author, 'synopsis' => $n->synopsis, 'cover' => $n->cover, 'chapters' => (int) $n->available_chapters, 'genres' => $n->genres->pluck('name')];
    }

    public function detail(int $id): array
    {
        return self::summary(Novel::catalog()->findOrFail($id));
    }

    public function chapters(Request $request, int $id)
    {
        $request->validate(['page' => 'integer|min:1']);
        $novel = Novel::published()->findOrFail($id);
        $adjacent = null;
        if ($request->hasAny(['after', 'before'])) {
            $forward = $request->has('after');
            $adjacent = $novel->chapters()->whereHas('translations', fn ($q) => $q->published())
                ->where('number', $forward ? '>' : '<', $request->integer($forward ? 'after' : 'before'))
                ->orderBy('number', $forward ? 'asc' : 'desc')->value('id') ?? 0;
        }
        $page = $novel->chapters()->when($adjacent !== null, fn ($q) => $q->whereKey($adjacent))->when($request->filled('number'), fn ($q) => $q->where('number', $request->integer('number')))->when($request->filled('translation'), fn ($q) => $q->whereHas('translations', fn ($q) => $q->published()->whereKey($request->integer('translation'))))->whereHas('translations', fn ($q) => $q->published())
            ->with(['translations' => fn ($q) => $q->published()
                ->select('id', 'chapter_id', 'group_id', 'title', 'coin_price')
                ->with('group:id,name')->orderBy('group_id')])
            ->orderBy('number')->simplePaginate(40);
        $variants = $page->getCollection()->flatMap(function ($chapter) {
            return $chapter->translations->each(fn ($t) => $t->setRelation('chapter', $chapter));
        });
        $owned = $request->user()?->entitlements()->whereIn('translation_id', $variants->pluck('id'))
            ->pluck('translation_id')->flip() ?? collect();

        return ['data' => $variants->map(fn ($t) => [
            'id' => $t->id, 'number' => (int) $t->chapter->number, 'group' => $t->group->name,
            'group_id' => $t->group_id, 'title' => $t->title, 'price' => $t->coin_price,
            'owned' => $owned->has($t->id),
        ])->values(), 'more' => $page->hasMorePages()];
    }

    public function releases(Request $request)
    {
        $q = Translation::published()->whereHas('chapter.novel', fn ($q) => $q->published());
        if ($request->routeIs('mobile.owned')) {
            abort_unless($request->user(), 401);
            $q->whereHas('entitlements', fn ($q) => $q->where('user_id', $request->user()->id));
        }
        $p = $q->with(['chapter.novel' => fn ($q) => $q->catalog(), 'group:id,name'])->orderByDesc('published_at')->orderByDesc('id')->simplePaginate(24, ['id', 'chapter_id', 'group_id', 'coin_price', 'title', 'published_at']);

        return CommunityApi::page($p, fn ($t) => ['translation' => $t->id, 'number' => $t->chapter->number, 'group' => $t->group->name, 'title' => $t->title, 'price' => $t->coin_price, 'novel' => self::summary($t->chapter->novel)]);
    }

    public function content(Request $request, int $id)
    {
        return DB::transaction(function () use ($id, $request) {
            $translation = Translation::published()->with('chapter.novel')->sharedLock()
                ->findOrFail($id, ['id', 'chapter_id', 'group_id', 'title', 'coin_price', 'state', 'published_at', 'version']);
            abort_unless($translation->isPublished(), 404);
            abort_unless($translation->canRead($request->user()), 403);

            $segments = DB::table('mobile_comic_segments')->where('translation_id', $id)->where('revision', $translation->version)->orderBy('position')->get(['id', 'width', 'height']);
            if ($segments->isNotEmpty()) {
                abort_unless($request->query('format') === 'segments', 406);

                return response()->json(['id' => $id, 'revision' => $translation->version, 'segments' => $segments])->header('Cache-Control', 'private, no-store');
            }

            return response()->json(['id' => $translation->id, 'revision' => $translation->version,
                'body' => Translation::whereKey($id)->value('body')])
                ->header('Cache-Control', 'private, no-store');
        });
    }

    public function segment(Request $request, int $id, int $revision, int $segment)
    {
        $t = Translation::published()->with('chapter.novel')->findOrFail($id, ['id', 'chapter_id', 'state', 'published_at', 'coin_price', 'version']);
        abort_unless($t->canRead($request->user()), 403);
        abort_unless($t->version === $revision, 404);
        $file = DB::table('mobile_comic_segments')->where(['id' => $segment, 'translation_id' => $id, 'revision' => $revision])->value('file');
        abort_unless($file && Storage::disk('local')->exists($file), 404);

        return Storage::disk('local')->response($file, 'panel.webp', ['Content-Type' => 'image/webp', 'Cache-Control' => 'private, no-store'], 'inline');
    }
}
