import 'ui_text.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as graphics;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'local_store.dart';
import 'reader_controls.dart';
import 'catalog.dart' show Notice;

class ComicSession extends ChangeNotifier {
  ComicSession._(this.api, this.chapter, this.directory);
  final Api api;
  final Chapter chapter;
  late List<Panel> _panels = chapter.segments;
  final Directory directory;
  final cancel = CancelToken();
  final received = <int, File>{};
  Object? error;
  bool downloading = false, foreground = true;
  int focus = 0;
  static Future<Directory> root() async =>
      Directory('${(await getTemporaryDirectory()).path}/comic-session');
  static Future<void> sweep() async {
    final d = await root();
    if (await d.exists()) await d.delete(recursive: true);
  }

  static Future<ComicSession> open(
    Api api,
    Chapter chapter,
    int first,
    CancelToken admission, {
    Directory? temporaryRoot,
  }) async {
    final parent = temporaryRoot ?? await root();
    await parent.create(recursive: true);
    final session = ComicSession._(
      api,
      chapter,
      await parent.createTemp('read-'),
    )..focus = first;
    try {
      await session.fetch(first, admission);
      await session.validateFirst(first);
      return session;
    } catch (_) {
      session.dispose();
      rethrow;
    }
  }

  Future<void> validateFirst(int index) async {
    final panel = chapter.segments[index];
    final buffer = await graphics.ImmutableBuffer.fromFilePath(
      received[index]!.path,
    );
    try {
      final descriptor = await graphics.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width != panel.width ||
            descriptor.height != panel.height) {
          throw const ApiProblem('ابعاد تصویر با مشخصات فصل هماهنگ نیست.');
        }
        final codec = await descriptor.instantiateCodec(
          targetWidth: min(64, panel.width),
        );
        try {
          final frame = await codec.getNextFrame();
          frame.image.dispose();
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  Future<void> fetch(int index, CancelToken token) async {
    final file = File('${directory.path}/$index.webp');
    if (await file.exists()) {
      received[index] = file;
      return;
    }
    final partial = File('${file.path}.part');
    final panel = _panels[index];
    if (panel.url == null) {
      await api.client.download(
        'translations/${chapter.variant.id}/segments/${chapter.revision}/${panel.id}',
        partial.path,
        cancelToken: token,
        options: Options(headers: {'Accept': 'image/webp'}),
      );
    } else {
      try {
        await api.images.downloadUri(
          panel.url!,
          partial.path,
          cancelToken: token,
        );
      } on DioException catch (e) {
        // IP changes and expired URLs require a new authorization. Refresh
        // the whole batch once, without recording a second chapter visit.
        if (![403, 410].contains(e.response?.statusCode) || token.isCancelled) {
          rethrow;
        }
        _panels = await api.renewPanels(chapter, token);
        await api.images.downloadUri(
          _panels[index].url!,
          partial.path,
          cancelToken: token,
        );
      }
    }
    if (token.isCancelled || cancel.isCancelled) {
      throw const ApiProblem('دریافت متوقف شد.');
    }
    received[index] = await partial.rename(file.path);
  }

  Future<void> fill() async {
    if (downloading || cancel.isCancelled || !foreground) return;
    downloading = true;
    error = null;
    try {
      var cursor = focus;
      var initialFocus = focus;
      while (received.length < chapter.segments.length &&
          foreground &&
          !cancel.isCancelled) {
        if (initialFocus != focus) {
          initialFocus = focus;
          cursor = focus;
        }
        if (!received.containsKey(cursor)) {
          await fetch(cursor, cancel);
          if (!cancel.isCancelled) notifyListeners();
        }
        cursor = (cursor + 1) % chapter.segments.length;
      }
    } catch (e) {
      error = e;
    } finally {
      downloading = false;
      if (!cancel.isCancelled) notifyListeners();
    }
  }

  Future<void> retry(int index) async {
    final old = received.remove(index);
    try {
      if (old != null && await old.exists()) await old.delete();
    } on FileSystemException catch (e) {
      error = e;
      if (!cancel.isCancelled) notifyListeners();
      return;
    }
    focus = index;
    if (!cancel.isCancelled) {
      notifyListeners();
      await fill();
    }
  }

  @override
  void dispose() {
    cancel.cancel();
    received.clear();
    directory.delete(recursive: true).catchError((Object _) => directory);
    super.dispose();
  }
}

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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.session.fill();
  }

  Future<void> save() async {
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
      if (mounted) setState(() => saveError = true);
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
    save();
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
                      retry: () => session.retry(i),
                      label: 'تصویر ${persianNumber(i + 1)}',
                    );
                  },
                ),
              ),
            ),
            Text(
              '${persianNumber(page + 1)} از ${persianNumber(c.segments.length)}',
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
    required this.file,
    required this.width,
    required this.retry,
    required this.label,
  });
  final File file;
  final int width;
  final String label;
  final VoidCallback retry;
  @override
  State<_PrivatePanel> createState() => _PrivatePanelState();
}

class _PrivatePanelState extends State<_PrivatePanel> {
  ImageProvider? current;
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
      fit: BoxFit.contain,
      semanticLabel: widget.label,
      errorBuilder: (_, _, _) => Notice('تصویر در دسترس نیست.', widget.retry),
    );
  }
}

class CoverCache {
  static const budget = 8 * 1024 * 1024;
  static final _pending = <String, Future<Uint8List>>{};
  static Future<void> _writes = Future.value();
  static Future<Directory> _root() async =>
      Directory('${(await getTemporaryDirectory()).path}/public-covers');
  static Future<Uint8List> read(
    Uri origin,
    int id, {
    Directory? temporaryRoot,
  }) {
    final key = '${temporaryRoot?.path ?? ''}/${origin.origin}/$id';
    return _pending.putIfAbsent(
      key,
      () => _load(origin, id, temporaryRoot).whenComplete(() {
        _pending.remove(key);
      }),
    );
  }

  static bool _isCover(Uint8List bytes) {
    final prefix = utf8.decode(
      bytes.sublist(0, min(1024, bytes.length)),
      allowMalformed: true,
    );
    return RegExp(
      r'^\s*(?:<\?xml[^>]*>\s*)?<svg(?:\s|>)',
      caseSensitive: false,
    ).hasMatch(prefix);
  }

  static Future<Uint8List> _load(
    Uri origin,
    int id,
    Directory? temporaryRoot,
  ) async {
    final root = temporaryRoot ?? await _root(),
        dir = Directory('${root.path}/${Uri.encodeComponent(origin.origin)}');
    final f = File('${dir.path}/$id.svg');
    try {
      final bytes = await f.readAsBytes();
      if (_isCover(bytes)) {
        await f.setLastModified(DateTime.now());
        return bytes;
      }
    } on FileSystemException {
      /* Cold or evicted cover. */
    }
    final http = Dio(
      BaseOptions(
        followRedirects: false,
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    try {
      final response = await http.get<List<int>>(
        origin.resolve('/assets/covers/$id.svg').toString(),
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = Uint8List.fromList(response.data!);
      if (!_isCover(bytes)) throw const ApiProblem('تصویر جلد معتبر نیست.');
      if (bytes.length <= budget) {
        _writes = _writes
            .then((_) async {
              await dir.create(recursive: true);
              await f.writeAsBytes(bytes);
              final files = <({File file, FileStat stat})>[];
              var total = 0;
              await for (final entry in root.list(recursive: true)) {
                if (entry is File) {
                  final stat = await entry.stat();
                  total += stat.size;
                  files.add((file: entry, stat: stat));
                }
              }
              files.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
              for (final entry in files) {
                if (total <= budget) break;
                await entry.file.delete();
                total -= entry.stat.size;
              }
            })
            .catchError((Object _) {});
        await _writes;
      }
      return bytes;
    } finally {
      http.close();
    }
  }
}
