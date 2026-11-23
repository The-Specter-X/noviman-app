<?php

namespace Noviman\Mobile;

use App\Models\Bookmark;
use App\Models\Novel;
use App\Models\ReadingProgress;
use App\Models\Translation;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

final class LibraryController
{
    public function library(Request $r)
    {
        $user = $r->user();
        abort_unless($user, 401);
        $page = Novel::catalog()->whereHas('bookmarks', fn ($q) => $q->where('user_id', $user->id))
            ->orderBy('title')->orderBy('id')->simplePaginate(24);

        return CatalogController::page($page);
    }

    public function bookmark(Request $r, int $id)
    {
        $u = $r->user();
        abort_unless($u, 401);
        $novel = Novel::published()->findOrFail($id);
        if ($r->isMethod('get')) {
            $b = $u->bookmarks()->where('novel_id', $id)->first();
            $last = $u->progress()->whereHas('translation', fn ($q) => $q->published()->whereHas('chapter', fn ($q) => $q->where('novel_id', $id)))->orderByDesc('opened_at')->value('translation_id');

            return ['active' => (bool) $b?->active, 'group_id' => $b?->group_id, 'last_translation' => $last];
        }
        $data = $r->validate(['active' => 'sometimes|required|boolean', 'group_id' => 'sometimes|nullable|integer']);
        if (isset($data['group_id'])) {
            abort_unless($novel->groups()->whereKey($data['group_id'])->exists(), 422);
        }

        return DB::transaction(function () use ($u, $id, $data) {
            DB::table('users')->where('id', $u->id)->lockForUpdate()->first();
            $b = Bookmark::firstOrNew(['user_id' => $u->id, 'novel_id' => $id], ['active' => false]);
            $b->fill($data)->save();

            return ['active' => (bool) $b->active, 'group_id' => $b->group_id];
        }, 3);
    }

    public function position(Request $r, int $id)
    {
        $u = $r->user();
        abort_unless($u, 401);
        $t = Translation::with('chapter.novel')->findOrFail($id, ['id', 'chapter_id', 'state', 'published_at', 'coin_price', 'version']);
        abort_unless($t->canRead($u), 403);
        $key = ['user_id' => $u->id, 'translation_id' => $id];
        if ($r->isMethod('get')) {
            return $this->snapshot(ReadingProgress::where($key)->first(), $t);
        }
        $v = $r->validate(['base' => 'required|integer|min:0', 'paragraph' => 'nullable|required_with:column|integer|min:0|max:2147483647', 'column' => 'nullable|required_with:paragraph|integer|min:0|max:2147483647', 'revision' => 'required|integer|min:1', 'offset' => 'required|integer|min:0|max:2147483647', 'fraction' => 'required|numeric|between:0,1', 'furthest' => 'required|integer|between:0,100', 'complete' => 'present|boolean']);

        return DB::transaction(function () use ($key, $v, $t) {
            DB::table('users')->where('id', $key['user_id'])->lockForUpdate()->first();
            $row = ReadingProgress::firstOrCreate($key);
            $row = ReadingProgress::whereKey($row->id)->lockForUpdate()->firstOrFail();
            // High-water and explicit completion commute even when two devices disagree about the anchor.
            $row->percent = max((int) $row->percent, $v['furthest']);
            if ($v['complete']) {
                $row->completed_at ??= now();
            }
            $conflict = (int) $row->mobile_version !== (int) $v['base'];
            if (! $conflict) {
                $row->mobile_anchor = json_encode(array_intersect_key($v, array_flip(['revision', 'paragraph', 'column', 'offset', 'fraction'])), JSON_THROW_ON_ERROR);
                $row->mobile_version++;
                $row->opened_at = now();
            }
            $row->save();

            return response()->json($this->snapshot($row, $t), $conflict ? 409 : 200);
        }, 3);
    }

    private function snapshot(?ReadingProgress $row, Translation $t): array
    {
        $anchor = $row?->mobile_anchor ? json_decode($row->mobile_anchor, true) : null;

        return ['base' => (int) $row?->mobile_version, 'revision' => $anchor['revision'] ?? 0,
            'paragraph' => $anchor['paragraph'] ?? null, 'column' => $anchor['column'] ?? null, 'offset' => $anchor['offset'] ?? 0, 'fraction' => $anchor['fraction'] ?? ((int) $row?->percent / 100),
            'furthest' => (int) $row?->percent, 'complete' => (bool) $row?->completed_at];
    }
}
