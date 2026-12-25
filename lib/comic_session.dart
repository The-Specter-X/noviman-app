import 'dart:io';
import 'dart:math';
import 'dart:ui' as graphics;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';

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
  static const ahead = 4;
  static const _softLimit = 4 * 1024 * 1024;
  final _sizes = <int, int>{};

  // Keep the open chapter's received files. Never wrap around and
  // download the entire chapter when resuming near its end.
  int? _nextPanel() {
    if (!received.containsKey(focus)) return focus;
    var bytes = 0;
    for (var i = focus + 1; i < _panels.length && i <= focus + ahead; i++) {
      if (bytes >= _softLimit) break;
      if (!received.containsKey(i)) return i;
      bytes += _sizes[i] ?? 0;
    }
    if (focus > 0 && bytes < _softLimit && !received.containsKey(focus - 1)) {
      return focus - 1;
    }
    return null;
  }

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
      await session.fetch(first, admission, initial: true);
      return session;
    } catch (_) {
      session.dispose();
      rethrow;
    }
  }

  Future<void> _validatePanel(File file, Panel panel, bool initial) async {
    final buffer = await graphics.ImmutableBuffer.fromFilePath(file.path);
    try {
      final descriptor = await graphics.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width != panel.width ||
            descriptor.height != panel.height) {
          throw const ApiProblem('ابعاد تصویر با مشخصات فصل هماهنگ نیست.');
        }
        // A switch keeps its previous chapter until the first frame decodes.
        // Subsequent frames decode on display, after checking the header.
        if (!initial) return;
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

  Future<void> _download(Panel panel, File partial, CancelToken token) async {
    const maxBytes = 8 * 1024 * 1024;
    final remote = panel.url;
    // Signed external URLs always use the unauthenticated image client.
    final client = remote == null ? api.client : api.images;
    final path =
        remote?.toString() ??
        'translations/${chapter.variant.id}/segments/${chapter.revision}/${panel.id}';
    final response = await client.get<ResponseBody>(
      path,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Accept': 'image/webp'},
      ),
    );
    final stream = response.data!.stream.timeout(const Duration(seconds: 20));
    var total = 0;
    final out = await partial.open(mode: FileMode.write);
    try {
      await for (final chunk in stream) {
        total += chunk.length;
        if (total > maxBytes) {
          throw const ApiProblem('حجم تصویر بیش از حد مجاز است.');
        }
        await out.writeFrom(chunk);
      }
    } finally {
      await out.close();
    }
  }

  Future<void> fetch(
    int index,
    CancelToken token, {
    bool initial = false,
  }) async {
    final file = File('${directory.path}/$index.webp');
    if (await file.exists()) {
      _sizes[index] = await file.length();
      received[index] = file;
      return;
    }
    final partial = File('${file.path}.part');
    final panel = _panels[index];
    try {
      try {
        await _download(panel, partial, token);
      } on DioException catch (e) {
        // Renew the whole batch once on an expired URL or a change of IP.
        if (panel.url == null ||
            ![403, 410].contains(e.response?.statusCode) ||
            token.isCancelled) {
          rethrow;
        }
        _panels = await api.renewPanels(chapter, token);
        await _download(_panels[index], partial, token);
      }
      await _validatePanel(partial, panel, initial);
      if (token.isCancelled || cancel.isCancelled) {
        throw const ApiProblem('دریافت متوقف شد.');
      }
      _sizes[index] = await partial.length();
      received[index] = await partial.rename(file.path);
    } catch (_) {
      try {
        if (await partial.exists()) await partial.delete();
      } on FileSystemException {
        // A cancelled session may already have removed the private directory.
      }
      rethrow;
    }
  }

  Future<void> fill() async {
    if (downloading || cancel.isCancelled || !foreground) return;
    downloading = true;
    try {
      while (foreground && !cancel.isCancelled) {
        final index = _nextPanel();
        if (index == null) break;
        final target = focus;
        error = null;
        try {
          await fetch(index, cancel);
        } catch (e) {
          if (focus != target) continue;
          error = e;
          break;
        }
        if (!cancel.isCancelled && index == focus) notifyListeners();
      }
    } finally {
      downloading = false;
      if (!cancel.isCancelled) notifyListeners();
    }
  }

  Future<void> retry(int index) async {
    _sizes.remove(index);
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
    _sizes.clear();
    directory.delete(recursive: true).catchError((Object _) => directory);
    super.dispose();
  }
}
