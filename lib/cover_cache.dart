import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';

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
