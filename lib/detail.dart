import 'ui_text.dart';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'field_label.dart';
import 'group_preferences.dart';
import 'media.dart';
import 'features.dart';
import 'wallet_unlock.dart';

import 'package:go_router/go_router.dart';

import 'catalog.dart';
import 'reader.dart';
import 'local_store.dart';
import 'session.dart';

class RestoredDetail extends ConsumerStatefulWidget {
  const RestoredDetail({super.key, required this.id});
  final int id;
  @override
  ConsumerState<RestoredDetail> createState() => _RestoredDetailState();
}

class _RestoredDetailState extends ConsumerState<RestoredDetail> {
  late Future<Novel> novel = load();

  Future<Novel> load() async {
    final api = ref.read(sessionProvider).api;
    return Novel.from(await api.get('novels/${widget.id}'));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: novel,
    builder: (context, snap) {
      if (snap.hasData) return DetailScreen(novel: snap.requireData);
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: snap.hasError
              ? Notice(
                  problem(snap.error),
                  () => setState(() {
                    novel = load();
                  }),
                )
              : const CircularProgressIndicator(),
        ),
      );
    },
  );
}

class DetailScreen extends ConsumerStatefulWidget {
  const DetailScreen({super.key, required this.novel});
  final Novel novel;
  @override
  ConsumerState<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends ConsumerState<DetailScreen>
    with RestorationMixin {
  final restoredTranslation = RestorableIntN(null);

  @override
  String get restorationId => 'novel-${widget.novel.id}';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(restoredTranslation, 'current');
    final id = restoredTranslation.value;
    if (id != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) jump(translation: id, restore: true);
      });
    }
  }

  ComicSession? comic;
  bool bookmarked = false, bookmarkReady = false;
  int? preferred, last;
  final variants = <Variant>[];
  final opened = <int>{};
  int openedGeneration = 0, preferenceEdits = 0;
  Chapter? active;
  Mark? mark;
  double font = 20, spacing = 1.9;
  bool loading = false, more = true, busy = false;
  Object? error;
  int page = 0;
  CancelToken? transfer;
  @override
  void initState() {
    super.initState();
    nextPage();
    loadLibrary();
  }

  Future<void> loadLibrary() async {
    final s = ref.read(sessionProvider),
        store = ref.read(storeProvider),
        n = widget.novel.id;
    final generation = openedGeneration, edit = preferenceEdits;
    try {
      final saved = await store.last(s.owner, n);
      if (mounted && generation == openedGeneration) {
        setState(() => last = saved);
      }
    } catch (_) {}
    try {
      var row = await store.bookmark(s.owner, n);
      if (s.id != null && row?['dirty'] != 1) {
        try {
          final j = await s.api.get('novels/$n/bookmark');
          if (!mounted) return;
          if (j['last_translation'] is int) {
            final localTime = last == null
                ? 0
                : await store.lastOpenedMillis(s.owner, last!);
            if (mounted &&
                generation == openedGeneration &&
                (last == null ||
                    (j['last_opened_ms'] as int? ?? 0) > localTime &&
                        localTime > 0)) {
              setState(() => last = j['last_translation'] as int);
            }
          }
          await store.setBookmark(
            s.owner,
            n,
            j['active'] == true,
            j['group_id'],
            local: false,
          );
          row = await store.bookmark(s.owner, n);
        } catch (_) {
          if (row == null) rethrow;
        }
      }
      if (mounted) {
        setState(() {
          bookmarked = row?['active'] == 1;
          if (edit == preferenceEdits) preferred = row?['group_id'] as int?;
          bookmarkReady = true;
        });
      }
    } catch (e) {
      if (mounted && s.id != null) message(context, problem(e));
    }
  }

  Future<void> bookmark() async {
    final s = ref.read(sessionProvider);
    if (s.id == null) {
      s.guestBookmark = (
        novel: widget.novel.id,
        expires: DateTime.now().add(const Duration(minutes: 15)),
      );
      await context.push('/account');
      if (s.id == null) s.guestBookmark = null;
      return;
    }
    if (!bookmarkReady) {
      await loadLibrary();
      return;
    }
    final active = !bookmarked, g = preferred;
    try {
      await ref
          .read(storeProvider)
          .setBookmark(s.owner, widget.novel.id, active, g);
      if (mounted) {
        setState(() {
          bookmarked = active;
          preferred = g;
        });
      }
    } catch (e) {
      if (mounted) message(context, problem(e));
    }
  }

  Future<void> chooseSeriesGroup() async {
    final session = ref.read(sessionProvider), owner = session.owner;
    final choice = await pickGroup(
      context,
      session.api,
      series: widget.novel.id,
      selected: preferred,
    );
    if (choice == null || !mounted || session.owner != owner) return;
    if (session.id != null && !bookmarkReady) {
      await loadLibrary();
      if (!mounted || !bookmarkReady || session.owner != owner) return;
    }
    final selected = choice.id == 0 ? null : choice.id;
    ++preferenceEdits;
    try {
      await ref
          .read(storeProvider)
          .setBookmark(
            owner,
            widget.novel.id,
            bookmarked,
            selected,
            local: session.id != null,
          );
      if (mounted && session.owner == owner) {
        setState(() => preferred = selected);
      }
    } catch (e) {
      if (mounted) {
        if (session.id == null) setState(() => preferred = selected);
        message(context, problem(e));
      }
    }
  }

  List<Variant> seriesOrder(List<Variant> source) {
    if (preferred == null) return source;
    final ordered = <Variant>[];
    var start = 0;
    while (start < source.length) {
      var end = start + 1;
      while (end < source.length &&
          source[end].number == source[start].number) {
        end++;
      }
      final group = source.getRange(start, end);
      ordered
        ..addAll(group.where((v) => v.groupId == preferred))
        ..addAll(group.where((v) => v.groupId != preferred));
      start = end;
    }
    return ordered;
  }

  Future<Variant?> chooseTranslation(List<Variant> choices) {
    var query = '';
    String normalized(String name) => name
        .replaceAll('ي', 'ی')
        .replaceAll('ك', 'ک')
        .replaceAll('‌', ' ')
        .toLowerCase()
        .trim();
    final ordered = seriesOrder(choices);
    return showModalBottomSheet<Variant>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (ctx, change) {
          final found = ordered
              .where((v) => normalized(v.group).contains(query))
              .toList();
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: FractionallySizedBox(
              heightFactor: .70,
              child: Column(
                children: [
                  Text(
                    'انتخاب مترجم فصل ${persianNumber(choices.first.number)}',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      onChanged: (v) => change(() => query = normalized(v)),
                      decoration: const InputDecoration(
                        hintText: 'جست‌وجوی نام گروه',
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final v in found)
                          variantTile(v, () => Navigator.pop(sheet, v)),
                        if (found.isEmpty)
                          const ListTile(title: Text('گروهی پیدا نشد.')),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> refreshEntitlements() async {
    if (!mounted || loading) return;
    final count = page;
    setState(() {
      variants.clear();
      page = 0;
      more = true;
    });
    for (var i = 0; i < (count == 0 ? 1 : count) && more && mounted; i++) {
      await nextPage();
      if (error != null) break;
    }
  }

  Future<void> jump({int? translation, bool restore = false}) async {
    final number = translation == null
        ? await showDialog<int>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('رفتن به فصل'),
              content: FieldLabel(
                'شماره فصل',
                child: TextField(
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  onSubmitted: (v) => Navigator.pop(ctx, int.tryParse(v)),
                ),
              ),
            ),
          )
        : null;
    if (!mounted || (number == null && translation == null)) return;
    try {
      final data = await ref
          .read(sessionProvider)
          .api
          .get(
            'novels/${widget.novel.id}/chapters',
            query: translation != null
                ? {'translation': translation}
                : {'number': number},
          );
      final vs = BookPage(data, Variant.from).items;
      if (!mounted) return;
      final exact = vs
          .where(
            (v) => translation == null
                ? v.groupId == preferred
                : v.id == translation,
          )
          .firstOrNull;
      if (restore) {
        if (exact != null && !exact.locked) {
          await open(exact);
        } else {
          restoredTranslation.value = null;
        }
        return;
      }
      if (exact != null || vs.length == 1) {
        await open(exact ?? vs.first);
        return;
      }
      if (vs.isEmpty) {
        message(context, 'فصل پیدا نشد.');
        return;
      }
      final chosen = await chooseTranslation(vs);
      if (chosen != null && mounted) await open(chosen);
    } catch (e) {
      if (mounted) message(context, problem(e));
    }
  }

  @override
  void dispose() {
    restoredTranslation.dispose();
    transfer?.cancel();
    comic?.dispose();
    super.dispose();
  }

  Future<void> nextPage() async {
    if (loading || !more) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final session = ref.read(sessionProvider),
          store = ref.read(storeProvider);
      final result = await session.api.chapters(widget.novel.id, page + 1);
      final ids = result.items.map((v) => v.id).toList();
      final known = <int>{};
      try {
        known.addAll(await store.openedOnDevice(session.owner, ids));
        if (session.id != null) {
          known.addAll(result.items.where((v) => v.opened).map((v) => v.id));
        }
      } catch (_) {
        // A local history error must not prevent browsing an online catalog.
      }
      if (mounted) {
        setState(() {
          variants.addAll(result.items);
          opened.addAll(known);
          more = result.more;
          page++;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void leave() {
    transfer?.cancel();
    comic?.dispose();
    comic = null;
    restoredTranslation.value = null;
    setState(() {
      active = null;
      busy = false;
    });
  }

  Future<void> open(Variant v, {int? nextFrom}) async {
    if (busy && v.locked) return;
    transfer?.cancel();
    final token = CancelToken();
    transfer = token;
    setState(() => busy = true);
    final s = ref.read(sessionProvider), store = ref.read(storeProvider);
    final owner = s.owner, api = s.api, signed = s.id != null;
    try {
      if (v.locked) {
        if (!signed) {
          message(context, 'برای خرید ابتدا وارد حساب شوید.');
          return;
        }
        final granted = await unlockTranslation(
          context,
          s,
          v,
          token,
          nextFrom: nextFrom,
        );
        if (!mounted || token.isCancelled || granted == null || s.api != api) {
          return;
        }
        v = granted;
        final index = variants.indexWhere((old) => old.id == v.id);
        if (index >= 0) {
          setState(() {
            variants[index] = granted;
          });
        }
      }
      final chapter = await api.read(v, token);
      if (!mounted || token.isCancelled || s.owner != owner) return;
      if (signed) {
        try {
          await store.pull(owner, v.id, api, position: chapter.position);
        } catch (_) {}
      }
      final saved = await store.read(owner, v.id);
      final prefs = await store.preferences(owner);
      if (!mounted || token.isCancelled) return;
      ComicSession? next;
      if (chapter.segments.isNotEmpty) {
        final exact = chapter.revision == saved?.revision
            ? chapter.segments.indexWhere((p) => p.id == saved?.offset)
            : -1;
        final first = exact >= 0
            ? exact
            : ((saved?.fraction ?? 0) * (chapter.segments.length - 1))
                  .round()
                  .clamp(0, chapter.segments.length - 1);
        next = await ComicSession.open(api, chapter, first, token);
      }
      if (!mounted || token.isCancelled) {
        next?.dispose();
        return;
      }
      comic?.dispose();
      comic = next;
      setState(() {
        openedGeneration++;
        opened.add(v.id);
        last = v.id;
        restoredTranslation.value = v.id;
        active = chapter;
        mark = saved;
        font = prefs.font;
        spacing = prefs.spacing;
      });
      try {
        await store.recordOpen(owner, widget.novel.id, v.id, chapter.revision);
      } catch (_) {
        if (mounted && !token.isCancelled) {
          message(context, 'ذخیرهٔ سابقهٔ خواندن روی دستگاه انجام نشد.');
        }
      }
    } catch (e) {
      if (mounted && !token.isCancelled) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem(e))));
      }
    } finally {
      if (mounted && identical(transfer, token) && !token.isCancelled) {
        setState(() => busy = false);
      }
    }
  }

  List<Variant> neighbors(Chapter chapter, bool forward) {
    final provided = forward ? chapter.after : chapter.before;
    if (provided != null) return provided;
    final numbers = variants.where(
      (v) => forward
          ? v.number > chapter.variant.number
          : v.number < chapter.variant.number,
    );
    if (numbers.isEmpty) return [];
    final nearest = forward ? numbers.first.number : numbers.last.number;
    return numbers.where((v) => v.number == nearest).toList();
  }

  bool nextLocked(Chapter chapter) {
    final choices = neighbors(chapter, true);
    final same = choices
        .where((v) => v.groupId == chapter.variant.groupId)
        .firstOrNull;
    return same?.locked ??
        (choices.isNotEmpty && choices.every((v) => v.locked));
  }

  Future<void> neighbor(bool forward) async {
    final current = active;
    if (current == null || busy || loading) return;
    var candidates = neighbors(current, forward);
    final provided = forward ? current.after : current.before;
    if (provided == null && !variants.any((v) => v.id == current.variant.id)) {
      try {
        final json = await ref
            .read(sessionProvider)
            .api
            .get(
              'novels/${widget.novel.id}/chapters',
              query: {(forward ? 'after' : 'before'): current.variant.number},
            );
        if (!mounted || active != current) return;
        candidates = BookPage(json, Variant.from).items;
      } catch (e) {
        if (mounted) message(context, problem(e));
        return;
      }
    } else if (provided == null && candidates.isEmpty && forward && more) {
      await nextPage();
      if (!mounted || active != current) return;
      if (error != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem(error))));
        return;
      }
      candidates = neighbors(current, forward);
    }
    if (candidates.isEmpty) return;
    final number = (forward ? candidates.first : candidates.last).number;
    final choices = candidates.where((v) => v.number == number).toList();
    final same = choices
        .where((v) => v.groupId == current.variant.groupId)
        .firstOrNull;
    if (same != null) {
      await open(same, nextFrom: forward ? current.variant.id : null);
      return;
    }
    final chosen = await chooseTranslation(choices);
    if (mounted && chosen != null && active == current) await open(chosen);
  }

  void comments(Variant v) {
    if (v.locked) return;
    final novel = widget.novel.id;
    pushScreen(
      context,
      FeaturePage(
        'کامنت ها',
        'novels/$novel/discussion',
        novel: novel,
        translation: v.id,
        query: {'translation': v.id},
      ),
    );
  }

  Widget variantTile(Variant v, VoidCallback tap) => Material(
    color: opened.contains(v.id)
        ? Theme.of(context).colorScheme.primary.withValues(alpha: .07)
        : Colors.transparent,
    child: ListTile(
      leading: v.locked
          ? const Icon(Icons.lock_outline)
          : opened.contains(v.id)
          ? Icon(Icons.check_circle_outline, semanticLabel: 'خوانده شده')
          : const Icon(Icons.menu_book_outlined),
      title: Text(v.group),
      subtitle: Text(v.title),
      onTap: tap,
      trailing: Text(
        v.owned
            ? 'خریداری‌شده'
            : v.price == 0
            ? 'رایگان'
            : '${persianNumber(v.price)} سکه',
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final displayed = seriesOrder(variants);
    final n = widget.novel, c = active;
    final previous =
        c != null &&
        (neighbors(c, false).isNotEmpty ||
            c.before == null &&
                !variants.any((v) => v.id == c.variant.id) &&
                c.variant.number > 1);
    final next =
        c != null && (neighbors(c, true).isNotEmpty || c.after == null && more);
    return PopScope(
      canPop: c == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && active != null) leave();
      },
      child: c != null
          ? comic != null
                ? ComicReader(
                    key: ValueKey(c.variant.id),
                    session: comic!,
                    mark: mark,
                    store: ref.read(storeProvider),
                    owner: ref.read(sessionProvider).owner,
                    exit: leave,
                    onComments: busy ? null : () => comments(c.variant),
                    previous: busy || !previous ? null : () => neighbor(false),
                    next: busy || !next ? null : () => neighbor(true),
                    nextLocked: nextLocked(c),
                  )
                : ChapterReader(
                    key: ValueKey(c.variant.id),
                    chapter: c,
                    mark: mark,
                    owner: ref.read(sessionProvider).owner,
                    font: font,
                    spacing: spacing,
                    store: ref.read(storeProvider),
                    onExit: leave,
                    onComments: () => comments(c.variant),
                    onPrevious: previous ? () => neighbor(false) : null,
                    onNext: next ? () => neighbor(true) : null,
                    nextLocked: nextLocked(c),
                    busy: busy || loading,
                  )
          : Scaffold(
              appBar: AppBar(
                title: Text(n.title),
                actions: [
                  IconButton(
                    tooltip: 'به‌روزرسانی ترجمه‌ها',
                    onPressed: refreshEntitlements,
                    icon: const Icon(Icons.refresh),
                  ),
                  IconButton(
                    tooltip: 'نشان',
                    onPressed: bookmark,
                    icon: Icon(
                      bookmarked ? Icons.bookmark : Icons.bookmark_outline,
                    ),
                  ),
                ],
              ),
              body: SafeArea(
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.all(20),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                SizedBox(
                                  height: 150,
                                  width: 105,
                                  child: Cover(n.cover),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        n.title,
                                        style: Theme.of(context)
                                            .textTheme
                                            .headlineSmall,
                                      ),
                                      Text(n.author),
                                      const SizedBox(height: 12),
                                      Text(n.genres.join(' · ')),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            Text(
                              n.synopsis,
                              style: const TextStyle(height: 1.7),
                            ),
                            Wrap(
                              children: [
                                if (last != null)
                                  TextButton.icon(
                                    onPressed: () => jump(translation: last),
                                    icon: const Icon(Icons.play_arrow),
                                    label: Text('ادامهٔ خواندن'),
                                  ),
                                TextButton(
                                  onPressed: jump,
                                  child: Text('رفتن به فصل'),
                                ),
                                TextButton.icon(
                                  onPressed: () => reportContent(
                                    context,
                                    ref.read(sessionProvider),
                                    n.id,
                                    series: true,
                                  ),
                                  icon: const Icon(Icons.flag_outlined),
                                  label: const Text('گزارش اثر'),
                                ),
                                TextButton(
                                  onPressed: () => pushScreen(
                                    context,
                                    FeaturePage(
                                      'دیدگاه‌ها و نقدها',
                                      'novels/${n.id}/discussion',
                                      novel: n.id,
                                    ),
                                  ),
                                  child: Text('دیدگاه‌ها و نقدها'),
                                ),
                                if (variants.isNotEmpty)
                                  TextButton.icon(
                                    onPressed: chooseSeriesGroup,
                                    icon: const Icon(Icons.groups_outlined),
                                    label: const Text('مترجم'),
                                  ),
                              ],
                            ),
                            const Divider(height: 36),
                            Text(
                              'فصل‌ها و ترجمه‌ها',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (busy)
                      const SliverToBoxAdapter(
                        child: LinearProgressIndicator(),
                      ),
                    SliverList.builder(
                      itemCount: displayed.length,
                      itemBuilder: (context, i) {
                        final v = displayed[i];
                        return Column(
                          key: ValueKey(v.id),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (i == 0 || displayed[i - 1].number != v.number)
                              Padding(
                                padding: const EdgeInsetsDirectional.fromSTEB(
                                  20,
                                  16,
                                  20,
                                  0,
                                ),
                                child: Text(
                                  'فصل ${persianNumber(v.number)}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                              ),
                            variantTile(v, () => open(v)),
                            if (!v.locked)
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: TextButton(
                                  onPressed: () => comments(v),
                                  child: Text('کامنت ها'),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    SliverToBoxAdapter(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: loading
                              ? const CircularProgressIndicator()
                              : error != null
                              ? Notice(problem(error), nextPage)
                              : more
                              ? OutlinedButton(
                                  onPressed: nextPage,
                                  child: Text('فصل‌های بیشتر'),
                                )
                              : variants.isEmpty
                              ? Text('هنوز فصلی منتشر نشده است.')
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
