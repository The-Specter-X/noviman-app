import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'catalog.dart';
import 'reader.dart';
import 'local_store.dart';
import 'session.dart';

class DetailScreen extends ConsumerStatefulWidget {
  const DetailScreen({super.key, required this.novel});
  final Novel novel;
  @override
  ConsumerState<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends ConsumerState<DetailScreen> {
  final variants = <Variant>[];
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
  }

  @override
  void dispose() {
    transfer?.cancel();
    super.dispose();
  }

  Future<void> nextPage() async {
    if (loading || !more) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await ref
          .read(sessionProvider)
          .api
          .chapters(widget.novel.id, page + 1);
      if (mounted) {
        setState(() {
          variants.addAll(result.items);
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
    setState(() {
      active = null;
      busy = false;
    });
  }

  Future<void> open(Variant v) async {
    if (v.locked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'این ترجمه قفل است. خرید در نسخهٔ پیش‌نمایش فعال نیست.',
          ),
        ),
      );
      return;
    }
    transfer?.cancel();
    final token = CancelToken();
    transfer = token;
    setState(() => busy = true);
    final s = ref.read(sessionProvider), store = ref.read(storeProvider);
    try {
      final chapter = await s.api.read(v, token);
      final saved = await store.read(s.owner, v.id);
      final prefs = await store.preferences(s.owner);
      if (!mounted || token.isCancelled) return;
      setState(() {
        active = chapter;
        mark = saved;
        font = prefs.font;
        spacing = prefs.spacing;
      });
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

  Future<void> neighbor(bool forward) async {
    final current = active;
    if (current == null || busy || loading) return;
    List<Variant> nearby() => variants
        .where(
          (v) => forward
              ? v.number > current.variant.number
              : v.number < current.variant.number,
        )
        .toList();
    var candidates = nearby();
    if (candidates.isEmpty && forward && more) {
      await nextPage();
      if (!mounted || active != current) return;
      if (error != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem(error))));
        return;
      }
      candidates = nearby();
    }
    if (candidates.isEmpty) return;
    final number = (forward ? candidates.first : candidates.last).number;
    final choices = candidates.where((v) => v.number == number).toList();
    final same = choices
        .where((v) => v.groupId == current.variant.groupId)
        .firstOrNull;
    if (same != null) {
      await open(same);
      return;
    }
    choices.sort((a, b) => (a.locked ? 1 : 0).compareTo(b.locked ? 1 : 0));
    final chosen = await showModalBottomSheet<Variant>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          ListTile(title: Text('انتخاب گروه برای فصل ${fa(number)}')),
          for (final v in choices) variantTile(v, () => Navigator.pop(ctx, v)),
        ],
      ),
    );
    if (mounted && chosen != null && active == current) await open(chosen);
  }

  Widget variantTile(Variant v, VoidCallback tap) => ListTile(
    leading: Icon(v.locked ? Icons.lock_outline : Icons.menu_book_outlined),
    title: Text(v.group),
    subtitle: Text(v.title),
    onTap: tap,
    trailing: Text(
      v.owned
          ? 'خریداری‌شده'
          : v.price == 0
          ? 'رایگان'
          : '${fa(v.price)} سکه',
    ),
  );

  @override
  Widget build(BuildContext context) {
    final n = widget.novel, c = active;
    return PopScope(
      canPop: c == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && active != null) leave();
      },
      child: c != null
          ? ChapterReader(
              key: ValueKey(c.variant.id),
              chapter: c,
              mark: mark,
              owner: ref.read(sessionProvider).owner,
              font: font,
              spacing: spacing,
              store: ref.read(storeProvider),
              onExit: leave,
              onPrevious: variants.any((v) => v.number < c.variant.number)
                  ? () => neighbor(false)
                  : null,
              onNext: more || variants.any((v) => v.number > c.variant.number)
                  ? () => neighbor(true)
                  : null,
              busy: busy || loading,
            )
          : Scaffold(
              appBar: AppBar(title: Text(n.title)),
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
                      itemCount: variants.length,
                      itemBuilder: (context, i) {
                        final v = variants[i];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (i == 0 || variants[i - 1].number != v.number)
                              Padding(
                                padding: const EdgeInsetsDirectional.fromSTEB(
                                  20,
                                  16,
                                  20,
                                  0,
                                ),
                                child: Text(
                                  'فصل ${fa(v.number)}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                              ),
                            variantTile(v, () => open(v)),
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
                                  child: const Text('فصل‌های بیشتر'),
                                )
                              : variants.isEmpty
                              ? const Text('هنوز فصلی منتشر نشده است.')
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
