import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'comic_session.dart';
import 'common_widgets.dart';
import 'local_store.dart';
import 'reader_controls.dart';
import 'ui_text.dart';

class ComicReader extends StatefulWidget {
  const ComicReader({
    super.key,
    required this.session,
    required this.mark,
    required this.store,
    required this.owner,
    this.nextLocked = false,
    required this.exit,
    this.next,
    this.previous,
    this.onComments,
  });
  final ComicSession session;
  final Mark? mark;
  final LocalStore store;
  final String owner;
  final VoidCallback exit;
  final bool nextLocked;
  final VoidCallback? next, previous, onComments;
  @override
  State<ComicReader> createState() => _ComicReaderState();
}

class _ComicReaderState extends State<ComicReader> with WidgetsBindingObserver {
  late int page = widget.session.focus, furthest = widget.mark?.furthest ?? 0;
  late final pages = PageController(initialPage: page);
  bool saveError = false;
  int? lastSaved;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.session.fill();
  }

  // Wait for a decoded frame. A loading placeholder or failed download
  // should never advance the saved position, even on pause or exit.
  final decoded = <int>{};
  Future<void> save({bool exiting = false}) async {
    if (!mounted || lastSaved == page || !decoded.contains(page)) return;
    final saving = page;
    lastSaved = saving;
    final c = widget.session.chapter;
    final fraction = page / max(1, c.segments.length - 1);
    furthest = max(furthest, (fraction * 100).round());
    try {
      await widget.store.save(
        widget.owner,
        c.variant.id,
        Mark(
          c.revision,
          c.segments[page].id,
          furthest,
          true,
          fraction: fraction,
        ),
      );
    } catch (_) {
      if (lastSaved != saving) return;
      lastSaved = null;
      if (!exiting && mounted && !saveError) setState(() => saveError = true);
      return;
    }
    if (mounted && saveError && lastSaved == saving) {
      setState(() => saveError = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.session.foreground = state == AppLifecycleState.resumed;
    if (widget.session.foreground) {
      widget.session.fill();
    } else {
      save();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    save(exiting: true);
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session, c = session.chapter;
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: widget.exit),
        title: Text(c.variant.title),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (saveError) Text('ذخیرهٔ موقعیت انجام نشد.'),
            Expanded(
              child: ListenableBuilder(
                listenable: session,
                builder: (context, _) => PageView.builder(
                  controller: pages,
                  scrollDirection: Axis.vertical,
                  itemCount: c.segments.length,
                  onPageChanged: (i) {
                    setState(() => page = i);
                    session.focus = i;
                    session.fill();
                    save();
                  },
                  itemBuilder: (context, i) {
                    final file = session.received[i];
                    if (file == null) {
                      return Center(
                        child: session.error == null
                            ? const CircularProgressIndicator()
                            : Notice(
                                'دریافت تصویر انجام نشد. اینترنت و فضای دستگاه را بررسی کنید.',
                                () => session.retry(i),
                              ),
                      );
                    }
                    return _PrivatePanel(
                      file: file,
                      width: min(
                        c.segments[i].width,
                        (MediaQuery.sizeOf(context).width *
                                MediaQuery.devicePixelRatioOf(context))
                            .ceil(),
                      ),
                      key: ValueKey(i),
                      shown: () {
                        if (!mounted) return;
                        decoded.add(i);
                        if (i == page) save();
                      },
                      retry: () {
                        decoded.remove(i);
                        session.retry(i);
                      },
                      label: 'تصویر ${persianNumber(i + 1)}',
                    );
                  },
                ),
              ),
            ),
            Text(
              '${persianNumber(page + 1)} از ${persianNumber(c.segments.length)}',
            ),
            const SizedBox(height: 4),
            LinearProgressIndicator(
              value: (page + 1) / c.segments.length,
              minHeight: 3,
              semanticsLabel: 'پیشرفت مطالعه',
            ),
            ReaderControls(
              nextLocked: widget.nextLocked,
              previous: widget.previous,
              next: widget.next,
              comments: widget.onComments,
            ),
          ],
        ),
      ),
    );
  }
}

class _PrivatePanel extends StatefulWidget {
  const _PrivatePanel({
    super.key,
    required this.shown,
    required this.file,
    required this.width,
    required this.retry,
    required this.label,
  });
  final File file;
  final int width;
  final String label;
  final VoidCallback retry, shown;
  @override
  State<_PrivatePanel> createState() => _PrivatePanelState();
}

class _PrivatePanelState extends State<_PrivatePanel> {
  ImageProvider? current;
  bool reported = false;
  @override
  void dispose() {
    current?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = ResizeImage.resizeIfNeeded(
      widget.width,
      null,
      FileImage(widget.file),
    );
    if (current != provider) {
      current?.evict();
      current = provider;
    }
    return Image(
      image: provider,
      frameBuilder: (context, child, frame, _) {
        if (frame != null && !reported) {
          reported = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.shown();
          });
        }
        return child;
      },
      fit: BoxFit.contain,
      semanticLabel: widget.label,
      errorBuilder: (_, _, _) => Notice('تصویر در دسترس نیست.', widget.retry),
    );
  }
}
