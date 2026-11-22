<?php

namespace Noviman\Mobile;

use App\Models\Novel;
use App\Models\Translation;
use App\Services\Persian;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

final class CatalogController
{
    public function index(Request $request)
    {
        $data = $request->validate(['q' => 'nullable|string|max:120', 'page' => 'integer|min:1']);
        $query = Novel::catalog();
        if (! empty($data['q'])) {
            $term = strtr(Persian::normalize($data['q']), ['!' => '!!', '%' => '!%', '_' => '!_']);
            $query->whereRaw("search_text like ? escape '!'", ['%'.$term.'%']);
        }
        $page = $query->orderByDesc('last_release_at')->orderBy('id')->simplePaginate(24);

        return ['data' => $page->getCollection()->map(fn ($n) => [
            'id' => $n->id, 'title' => $n->title, 'author' => $n->author, 'synopsis' => $n->synopsis,
            'cover' => $n->cover, 'chapters' => (int) $n->available_chapters,
            'genres' => $n->genres->pluck('name'),
        ]), 'more' => $page->hasMorePages()];
    }

    public function chapters(Request $request, int $id)
    {
        $request->validate(['page' => 'integer|min:1']);
        $novel = Novel::published()->findOrFail($id);
        $page = $novel->chapters()->whereHas('translations', fn ($q) => $q->published())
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

    public function content(Request $request, int $id)
    {
        return DB::transaction(function () use ($id, $request) {
            $translation = Translation::published()->with('chapter.novel')->sharedLock()
                ->findOrFail($id, ['id', 'chapter_id', 'group_id', 'title', 'coin_price', 'state', 'published_at', 'version']);
            abort_unless($translation->isPublished(), 404);
            abort_unless($translation->canRead($request->user()), 403);

            return response()->json(['id' => $translation->id, 'revision' => $translation->version,
                'body' => Translation::whereKey($id)->value('body')])
                ->header('Cache-Control', 'private, no-store');
        });
    }
}
