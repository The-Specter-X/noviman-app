<?php

namespace Noviman\Mobile;

use App\Http\Controllers\CommunityController;
use App\Http\Controllers\TicketController;
use App\Models\Comment;
use App\Models\Follow;
use App\Models\Genre;
use App\Models\Group;
use App\Models\Novel;
use App\Models\Ticket;
use App\Models\Translation;
use App\Models\User;
use App\Services\Discussion;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

final class CommunityApi
{
    public static function page($p, callable $row): array
    {
        return ['data' => $p->getCollection()->map($row)->values(), 'more' => $p->hasMorePages()];
    }

    public function filters()
    {
        return ['genres' => Genre::orderBy('name')->get(['id', 'name']), 'groups' => Group::orderBy('name')->get(['id', 'name']), 'statuses' => config('noviman.statuses')];
    }

    public function groups(Request $r)
    {
        $p = Group::withCount('follows')->orderByDesc('follows_count')->orderBy('id')->simplePaginate(24);

        return self::page($p, fn ($g) => $g->only(['id', 'name', 'bio', 'follows_count']));
    }

    public function group(Request $r, int $id)
    {
        $g = Group::findOrFail($id);

        return CatalogController::page($g->novels()->catalog()->orderBy('novels.id')->simplePaginate(24)) + ['name' => $g->name, 'bio' => $g->bio, 'following' => $r->user() && $g->follows()->where('user_id', $r->user()->id)->exists()];
    }

    public function follow(Request $r, int $id)
    {
        $r->validate(['active' => 'required|boolean']);
        Group::findOrFail($id);
        $key = ['user_id' => $r->user()->id, 'group_id' => $id];
        if ($r->boolean('active')) {
            Follow::firstOrCreate($key);
        } else {
            Follow::where($key)->delete();
        }

        return response()->noContent();
    }

    private function comment($c): array
    {
        return ['id' => $c->id, 'author' => $c->user->username, 'body' => $c->body, 'spoiler' => $c->spoiler, 'image' => $c->image ? '/storage/'.$c->image : null, 'likes' => (int) $c->likes, 'dislikes' => (int) $c->dislikes, 'replies' => (int) $c->replies_count];
    }

    public function discussion(Request $r, int $id, Discussion $service)
    {
        $n = Novel::published()->findOrFail($id);
        $t = $r->filled('translation') ? Translation::published()->whereHas('chapter', fn ($q) => $q->where('novel_id', $id))->findOrFail($r->integer('translation'), ['id', 'chapter_id']) : null;
        $r->query->set('comments_page', max(1, $r->integer('page', 1)));
        $d = $service->data($r, $n, $t);

        return self::page($d['comments'], fn ($c) => $this->comment($c)) + ['reactions' => $d['reactions'], 'emoji' => config('noviman.reactions'), 'target' => $d['target'], 'type' => $d['type']];
    }

    public function replies(Request $r, int $id, CommunityController $web)
    {
        $data = $web->replies(Comment::findOrFail($id))->getData();

        return self::page($data['replies'], fn ($c) => $this->comment($c));
    }

    public function post(Request $r, int $id, CommunityController $web)
    {
        $web->store($r, Novel::published()->findOrFail($id));

        return response()->noContent();
    }

    public function rate(Request $r, int $id, CommunityController $web)
    {
        $web->rating($r, Novel::published()->findOrFail($id));

        return response()->noContent();
    }

    public function react(Request $r, CommunityController $web)
    {
        $web->reaction($r);

        return response()->noContent();
    }

    public function moderate(Request $r, int $id, string $action, CommunityController $web)
    {
        $c = Comment::findOrFail($id);
        if ($action === 'vote') {
            $web->vote($r, $c);
        } else {
            $web->report($r, $c);
        }

        return response()->noContent();
    }

    public function inbox(Request $r, ?string $id = null)
    {
        $q = DB::table('notifications')->where('notifiable_type', User::class)->where('notifiable_id', $r->user()->id)->whereNull('read_at');
        if ($id !== null) {
            if ($id !== 'all') {
                $q->where('id', $id);
            }
            $q->update(['read_at' => now()]);

            return response()->noContent();
        }

        return self::page($q->latest()->simplePaginate(24), fn ($n) => ['id' => $n->id, 'title' => json_decode($n->data, true)['title'], 'created_at' => $n->created_at]);
    }

    public function tickets(Request $r, TicketController $web, ?int $id = null)
    {
        $q = Ticket::where('user_id', $r->user()->id);
        if (! $id && $r->isMethod('get')) {
            return self::page($q->latest('updated_at')->simplePaginate(20), fn ($t) => $t->only(['id', 'reference', 'subject']) + ['status' => config('noviman.ticket_statuses.'.$t->status)]);
        }
        $t = $id ? $q->findOrFail($id) : null;
        if ($r->isMethod('post')) {
            if ($t) {
                $r->request->remove('status');
                $web->reply($r, $t);
            } else {
                $web->create($r);
            }

            return response()->noContent();
        }

        return self::page($t->messages()->with('user:id,username')->orderBy('id')->simplePaginate(30), fn ($m) => ['author' => $m->user->username, 'body' => $m->body]);
    }
}
