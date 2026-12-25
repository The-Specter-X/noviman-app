import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';

class CoverCache {
  static const budget = 8 * 1024 * 1024;
  static const maxCoverBytes = 512 * 1024;
  static const _memoryBudget = 512 * 1024;
  // Only public covers. The pool is separate from bearer and panel clients.
  static final _http = Dio(
    BaseOptions(
      followRedirects: false,
      receiveDataWhenStatusError: false,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 10),
    ),
  );
  static final _recent = <String, Uint8List>{};
  static int _bytes = 0;
  static String? _countedRoot;
  static int _free = 0;

  static void clearMemory() {
    _recent.clear();
    _bytes = 0;
  }

  static Uint8List _keep(String key, Uint8List data) {
    final bytes = data.asUnmodifiableView();
    _bytes += bytes.length;
    _recent[key] = bytes;
    while (_recent.length > 48 || _bytes > _memoryBudget) {
      _bytes -= _recent.remove(_recent.keys.first)!.length;
    }
    return bytes;
  }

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
    final cached = _recent.remove(key);
    if (cached != null) {
      _recent[key] = cached;
      return Future.value(cached);
    }
    return _pending.putIfAbsent(
      key,
      () => _load(origin, id, temporaryRoot)
          .then((data) => _keep(key, data))
          .whenComplete(() {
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
      final bytes = (await f.length()) <= maxCoverBytes
          ? await f.readAsBytes()
          : Uint8List(0);
      if (_isCover(bytes)) {
        await f.setLastModified(DateTime.now());
        return bytes;
      }
    } on FileSystemException {
      /* Cold or evicted cover. */
    }
    final response = await _http.get<ResponseBody>(
      origin.resolve('/assets/covers/$id.svg').toString(),
      options: Options(responseType: ResponseType.stream),
    );
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in response.data!.stream.timeout(
      const Duration(seconds: 10),
    )) {
      if (buffer.length + chunk.length > maxCoverBytes) {
        throw const ApiProblem('حجم تصویر جلد بیش از حد مجاز است.');
      }
      buffer.add(chunk);
    }
    final bytes = buffer.takeBytes();
    if (!_isCover(bytes)) throw const ApiProblem('تصویر جلد معتبر نیست.');
    _writes = _writes
        .then((_) async {
          await dir.create(recursive: true);
          // Recount on first write and when nearing the limit. Replacing a
          // corrupt file or external eviction can only underestimate free space.
          if (_countedRoot != root.path || _free < bytes.length) {
            _countedRoot = null;
            await _reserve(root);
          }
          _free -= bytes.length;
          await f.writeAsBytes(bytes);
        })
        .catchError((Object _) {
          _countedRoot = null;
        });
    await _writes;
    return bytes;
  }

  static Future<void> _reserve(Directory root) async {
    final files = <({File file, FileStat stat})>[];
    var free = budget;
    await for (final entry in root.list(recursive: true, followLinks: false)) {
      if (entry is File) {
        final stat = await entry.stat();
        free -= stat.size;
        files.add((file: entry, stat: stat));
      }
    }
    if (free < maxCoverBytes) {
      files.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
      for (final entry in files) {
        if (free >= budget ~/ 4) break;
        await entry.file.delete();
        free += entry.stat.size;
      }
    }
    _free = free;
    _countedRoot = root.path;
  }
}
