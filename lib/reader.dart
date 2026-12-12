import 'ui_text.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import 'api.dart';
import 'local_store.dart';
import 'reader_controls.dart';

// Paragraphs start after LF. Columns use Dart/Flutter UTF-16 code units.
class ParagraphIndex {
  ParagraphIndex(String body)
    : length = body.length,
      starts = [0, ...RegExp('\n').allMatches(body).map((m) => m.end)];
  final int length;
  final List<int> starts;
  (int, int) locate(int offset) {
    final at = offset.clamp(0, length);
    var lo = 0, hi = starts.length;
    while (lo + 1 < hi) {
      final mid = (lo + hi) ~/ 2;
      if (starts[mid] <= at) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return (lo, at - starts[lo]);
  }

  int restore(int paragraph, int column) {
    final p = paragraph.clamp(0, starts.length - 1),
        end = p + 1 < starts.length ? starts[p + 1] - 1 : length;
    return (starts[p] + column).clamp(starts[p], end);
  }
}

class ChapterReader extends StatefulWidget {
  const ChapterReader({
    super.key,
    required this.chapter,
    required this.mark,
    required this.owner,
    required this.store,
    required this.font,
    required this.spacing,
    this.nextLocked = false,
    required this.onExit,
    required this.onComments,
    required this.onNext,
    required this.onPrevious,
    required this.busy,
  });
  final Chapter chapter;
  final Mark? mark;
  final String owner;
  final LocalStore store;
  final double font, spacing;
  final VoidCallback onExit, onComments;
  final bool nextLocked;
  final VoidCallback? onNext, onPrevious;
  final bool busy;
  @override
  State<ChapterReader> createState() => _ChapterReaderState();
}

class _ChapterReaderState extends State<ChapterReader>
    with WidgetsBindingObserver {
  final scroll = ScrollController(keepScrollOffset: false),
      textKey = GlobalKey(),
      viewport = GlobalKey();
  final progress = ValueNotifier<double>(0);
  late double font, spacing;
  late int offset, furthest;
  late final index = ParagraphIndex(widget.chapter.body);
  bool controls = true, restoring = true, storageError = false;
  Timer? checkpoint;
  (int, int)? lastWrite;
  Size? previousSize;
  double? previousScale;
  RenderParagraph? get paragraph {
    final object = textKey.currentContext?.findRenderObject();
    return object is RenderParagraph && object.hasSize ? object : null;
  }

  @override
  void initState() {
    super.initState();
    final mark = widget.mark;
    font = widget.font;
    spacing = widget.spacing;
    furthest = mark?.furthest ?? 0;
    offset = mark == null
        ? 0
        : mark.revision == widget.chapter.revision
        ? (mark.paragraph != null && mark.column != null
              ? index.restore(mark.paragraph!, mark.column!)
              : mark.offset)
        : (mark.fraction * widget.chapter.body.length).round();
    scroll.addListener(moved);
    WidgetsBinding.instance.addObserver(this);
    afterLayout(offset);
  }

  void afterLayout(int anchor) {
    restoring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      final p = paragraph;
      if (p != null && anchor > 0 && widget.chapter.body.isNotEmpty) {
        final index = anchor.clamp(0, widget.chapter.body.length - 1);
        // Whole glyph boxes can be empty for part of a surrogate pair,
        // a ligature or a paragraph break. Use the caret in that case.
        final boxes = p.getBoxesForSelection(
          TextSelection(baseOffset: index, extentOffset: index + 1),
        );
        final lineTop = boxes.isNotEmpty
            ? boxes.first.top
            : p.getOffsetForCaret(TextPosition(offset: index), Rect.zero).dy;
        final box = viewport.currentContext?.findRenderObject() as RenderBox?;
        if (box != null && box.hasSize) {
          final top = box.globalToLocal(p.localToGlobal(Offset(0, lineTop))).dy;
          scroll.jumpTo(
            (scroll.offset + top).clamp(0.0, scroll.position.maxScrollExtent),
          );
        }
      }
      restoring = false;
      updateProgress();
    });
  }

  void updateProgress() {
    final extent = scroll.position.maxScrollExtent;
    progress.value = extent <= 0 ? 1 : (scroll.offset / extent).clamp(0, 1);
  }

  void moved() {
    if (restoring || !scroll.hasClients) return;
    final p = paragraph,
        box = viewport.currentContext?.findRenderObject() as RenderBox?;
    if (p == null || box == null || !box.hasSize) return;
    final local = p.globalToLocal(
      box.localToGlobal(Offset(box.size.width - 25, 1)),
    );
    offset = scroll.offset <= 0 ? 0 : p.getPositionForOffset(local).offset;
    updateProgress();
    final percent = (100 * progress.value).round();
    if (percent > furthest) furthest = percent;
    checkpoint ??= Timer(const Duration(milliseconds: 500), () {
      checkpoint = null;
      save();
    });
  }

  Future<void> save({bool exiting = false}) async {
    final state = (offset, furthest);
    if (state == lastWrite) return;
    lastWrite = state;
    try {
      final location = index.locate(offset);
      await widget.store.save(
        widget.owner,
        widget.chapter.variant.id,
        Mark(
          widget.chapter.revision,
          offset,
          furthest,
          true,
          paragraph: location.$1,
          column: location.$2,
          fraction: widget.chapter.body.isEmpty
              ? 0
              : offset / widget.chapter.body.length,
        ),
      );
    } catch (_) {
      if (lastWrite == state) lastWrite = null;
      if (!exiting && mounted && !storageError) {
        setState(() => storageError = true);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) save();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context),
        scale = MediaQuery.textScalerOf(context).scale(20);
    if (previousSize != null &&
        (previousSize != size || previousScale != scale)) {
      afterLayout(offset);
    }
    previousSize = size;
    previousScale = scale;
  }

  @override
  void dispose() {
    checkpoint?.cancel();
    save(exiting: true);
    progress.dispose();
    WidgetsBinding.instance.removeObserver(this);
    scroll.dispose();
    super.dispose();
  }

  Future<void> preferences() async {
    var f = font, s = spacing;
    final accepted = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, change) => SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 12),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('اندازهٔ نوشته · ${persianNumber(f.round())}'),
                Slider(
                  value: f,
                  min: 16,
                  max: 32,
                  divisions: 8,
                  onChanged: (v) => change(() => f = v),
                ),
                Text('فاصلهٔ خط‌ها'),
                Slider(
                  value: s,
                  min: 1.3,
                  max: 2.5,
                  divisions: 6,
                  onChanged: (v) => change(() => s = v),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text('ذخیره'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || accepted != true) return;
    final anchor = offset;
    setState(() {
      font = f;
      spacing = s;
    });
    afterLayout(anchor);
    try {
      await widget.store.setPreferences(widget.owner, f, s);
    } catch (_) {
      if (mounted) setState(() => storageError = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chapter = widget.chapter;
    return Scaffold(
      appBar: controls
          ? AppBar(
              leading: BackButton(onPressed: widget.onExit),
              title: Text(
                'فصل ${persianNumber(chapter.variant.number)} · ${chapter.variant.group}',
              ),
              actions: [
                IconButton(
                  tooltip: 'تنظیمات خواندن',
                  onPressed: preferences,
                  icon: const Icon(Icons.text_fields),
                ),
              ],
            )
          : null,
      body: SafeArea(
        child: Column(
          children: [
            if (widget.busy) const LinearProgressIndicator(),
            if (storageError) Text('ذخیرهٔ موقعیت روی دستگاه انجام نشد.'),
            Expanded(
              child: GestureDetector(
                onTap: () {
                  final anchor = offset;
                  setState(() => controls = !controls);
                  afterLayout(anchor);
                },
                behavior: HitTestBehavior.opaque,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 700),
                    child: SizedBox.expand(
                      key: viewport,
                      child: SingleChildScrollView(
                        controller: scroll,
                        padding: const EdgeInsets.fromLTRB(24, 18, 24, 28),
                        child: Text(
                          chapter.body,
                          key: textKey,
                          textDirection: TextDirection.rtl,
                          style: TextStyle(fontSize: font, height: spacing),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (controls)
              ValueListenableBuilder<double>(
                valueListenable: progress,
                builder: (_, value, _) => LinearProgressIndicator(
                  value: value,
                  minHeight: 3,
                  semanticsLabel: 'پیشرفت مطالعه',
                  backgroundColor: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            if (controls)
              ReaderControls(
                nextLocked: widget.nextLocked,
                previous: widget.busy ? null : widget.onPrevious,
                next: widget.busy ? null : widget.onNext,
                comments: widget.busy ? null : widget.onComments,
              ),
          ],
        ),
      ),
    );
  }
}
