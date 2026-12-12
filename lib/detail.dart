import 'ui_text.dart';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'field_label.dart';
import 'group_preferences.dart';
import 'comic_session.dart';
import 'design.dart';
import 'media.dart';
import 'reading_repository.dart';
import 'features.dart';
import 'wallet_unlock.dart';

import 'package:go_router/go_router.dart';

import 'common_widgets.dart';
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
  bool bookmarked = false, bookmarkReady = false, savingBookmark = false;
  int? preferred, last;
  final variants = <Variant>[];
  final opened = <int>{};
  int openedGeneration = 0, preferenceEdits = 0, jumpRequest = 0;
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
    final owner = s.owner, api = s.api;
    try {
      final saved = await store.last(owner, n);
      if (mounted && api == s.api && generation == openedGeneration) {
        setState(() => last = saved);
      }
    } catch (_) {}
    try {
      var row = await store.bookmark(owner, n);
      if (s.id != null && row?['dirty'] != 1) {
        try {
          final j = await api.get('novels/$n/bookmark');
          if (!mounted || api != s.api) return;
          if (j['last_translation'] is int) {
            final localTime = last == null
                ? 0
                : await store.lastOpenedMillis(owner, last!);
            if (mounted &&
                generation == openedGeneration &&
                (last == null ||
                    (j['last_opened_ms'] as int? ?? 0) > localTime)) {
              setState(() => last = j['last_translation'] as int);
            }
          }
          await store.setBookmark(
            owner,
            n,
            j['active'] == true,
            j['group_id'],
            local: false,
          );
          row = await store.bookmark(owner, n);
        } catch (_) {
          if (row == null) rethrow;
        }
      }
      if (mounted && api == s.api) {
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
      if (!mounted || !bookmarkReady || s.id == null) return;
    }
    if (savingBookmark) return;
    setState(() => savingBookmark = true);
    final active = !bookmarked, g = preferred;
    try {
      await ref
          .read(storeProvider)
          .setBookmark(s.owner, widget.novel.id, active, g);
      if (mounted) {
        setState(() {
          bookmarked = active;
          preferenceEdits++;
        });
      }
    } catch (e) {
      if (mounted) message(context, problem(e));
    } finally {
      if (mounted) setState(() => savingBookmark = false);
    }
  }

  Future<void> chooseSeriesGroup() async {
    if (savingBookmark) return;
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
    if (busy) return;
    final request = ++jumpRequest;
    final number = translation == null
        ? await showDialog<int>(
            context: context,
            builder: (_) => const _JumpPrompt(),
          )
        : null;
    if (!mounted || (number == null && translation == null)) return;
    try {
      final start = openedGeneration;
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
      if (!mounted ||
          request != jumpRequest ||
          busy ||
          active != null ||
          start != openedGeneration) {
        return;
      }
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
      if (translation != null && exact == null) {
        message(context, 'این ترجمه دیگر در دسترس نیست.');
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
      if (chosen != null && mounted && request == jumpRequest) {
        await open(chosen);
      }
    } catch (e) {
      if (mounted && request == jumpRequest) message(context, problem(e));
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
      final known = <int>{
        if (session.id != null)
          ...result.items.where((v) => v.opened).map((v) => v.id),
      };
      try {
        known.addAll(await store.openedOnDevice(session.owner, ids));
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
    if (busy) return;
    ++jumpRequest;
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
      final result = await ReadingRepository(
        api,
        store,
        owner,
      ).prepare(v, token);
      if (result == null) return;
      if (!mounted || token.isCancelled || s.api != api) {
        result.comic?.dispose();
        return;
      }
      final chapter = result.chapter;
      comic?.dispose();
      comic = result.comic;
      setState(() {
        openedGeneration++;
        opened.add(v.id);
        last = v.id;
        restoredTranslation.value = v.id;
        active = chapter;
        mark = result.mark;
        font = result.font;
        spacing = result.spacing;
      });
      try {
        await store.recordOpen(
          owner,
          widget.novel.id,
          v.id,
          chapter.revision,
          resolved: result.mark,
        );
        if (result.localError && mounted && !token.isCancelled) {
          message(context, 'بخشی از تنظیمات یا سابقهٔ مطالعه بازیابی نشد.');
        }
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

  bool nextLocked(Chapter chapter) {
    final choices = chapter.after;
    final same = choices
        .where((v) => v.groupId == chapter.variant.groupId)
        .firstOrNull;
    return same?.locked ??
        (choices.isNotEmpty && choices.every((v) => v.locked));
  }

  Future<void> neighbor(bool forward) async {
    final current = active;
    if (current == null || busy) return;
    final choices = forward ? current.after : current.before;
    if (choices.isEmpty) return;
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

  Widget variantTile(Variant v, VoidCallback tap, {bool discussion = false}) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final read = opened.contains(v.id);
    final price = v.owned
        ? 'خریداری‌شده'
        : v.price == 0
        ? 'رایگان'
        : '${persianNumber(v.price)} سکه';
    final tint = v.locked ? colors.secondary : colors.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Material(
        color: read
            ? Color.alphaBlend(
                colors.primary.withValues(alpha: .07),
                colors.surfaceContainer,
              )
            : colors.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: tap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Icon(
                      v.locked
                          ? Icons.lock_outline
                          : read
                          ? Icons.check_circle_outline
                          : Icons.menu_book_outlined,
                      semanticLabel: v.locked
                          ? 'قفل'
                          : read
                          ? 'خوانده شده'
                          : null,
                      color: read || v.locked ? tint : colors.onSurfaceVariant,
                      size: 21,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(v.group, style: theme.textTheme.titleMedium),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: tint.withValues(alpha: .09),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  child: Text(
                                    price,
                                    style: theme.textTheme.labelMedium!
                                        .copyWith(color: tint),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            v.title,
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      color: colors.onSurfaceVariant,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
            if (discussion && !v.locked)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: () => comments(v),
                  icon: const Icon(Icons.chat_bubble_outline, size: 17),
                  label: const Text('کامنت ها'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final displayed = seriesOrder(variants);
    final n = widget.novel, c = active;
    final previous = c != null && c.before.isNotEmpty;
    final next = c != null && c.after.isNotEmpty;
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
                    busy: busy,
                  )
          : Scaffold(
              appBar: AppBar(
                title: Text(
                  '${n.comic ? 'کمیک' : 'رمان'} · ${persianNumber(n.chapters)} فصل',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                actions: [
                  IconButton(
                    tooltip: 'گزارش اثر',
                    icon: const Icon(Icons.flag_outlined),
                    onPressed: () => reportContent(
                      context,
                      ref.read(sessionProvider),
                      n.id,
                      series: true,
                    ),
                  ),
                  IconButton(
                    tooltip: 'به‌روزرسانی ترجمه‌ها',
                    onPressed: refreshEntitlements,
                    icon: const Icon(Icons.refresh),
                  ),
                  IconButton(
                    tooltip: 'نشان',
                    onPressed: savingBookmark ? null : bookmark,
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
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                if (last != null)
                                  FilledButton.icon(
                                    onPressed: () => jump(translation: last),
                                    icon: const Icon(Icons.play_arrow),
                                    label: Text('ادامهٔ خواندن'),
                                  ),
                                OutlinedButton(
                                  onPressed: jump,
                                  child: const Text('رفتن به فصل'),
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
                            const SizedBox(height: 18),
                            const SectionTitle('فصل‌ها و ترجمه‌ها'),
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
                            variantTile(v, () => open(v), discussion: true),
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

class _JumpPrompt extends StatefulWidget {
  const _JumpPrompt();
  @override
  State<_JumpPrompt> createState() => _JumpPromptState();
}

class _JumpPromptState extends State<_JumpPrompt> {
  String input = '';
  bool invalid = false;
  void submit() {
    final number = chapterNumber(input);
    if (number == null) {
      setState(() => invalid = true);
    } else {
      Navigator.pop(context, number);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('رفتن به فصل'),
    content: FieldLabel(
      'شماره فصل',
      child: TextField(
        autofocus: true,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.go,
        decoration: InputDecoration(
          errorText: invalid ? 'عددی از ۱ تا ۱۰۰٬۰۰۰ وارد کنید.' : null,
        ),
        onChanged: (v) {
          input = v;
          if (invalid) setState(() => invalid = false);
        },
        onSubmitted: (v) {
          input = v;
          submit();
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('انصراف'),
      ),
      FilledButton(onPressed: submit, child: const Text('برو')),
    ],
  );
}
