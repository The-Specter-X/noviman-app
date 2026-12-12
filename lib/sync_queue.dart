import 'package:dio/dio.dart';
import 'package:sqflite/sqflite.dart';

import 'api.dart';

/// Only nonfinancial changes enter this queue. A deleted series, locked
/// translation or invalid preference should not starve unrelated uploads.
class SyncQueue {
  final _deferred = <(String, String, int), (int, DateTime)>{};

  Future<void> send(
    String owner,
    Api api,
    Database db,
    Future<void> Function(int, Json, int) accept,
  ) async {
    final now = DateTime.now();
    _deferred.removeWhere((_, hold) => !hold.$2.isAfter(now));
    Future<void> submit(
      String kind,
      int id,
      int seq,
      Future<void> Function() sendItem,
    ) async {
      final key = (owner, kind, id);
      if (_deferred[key]?.$1 == seq) return;
      try {
        await sendItem();
        _deferred.remove(key);
      } on DioException catch (e) {
        if (!const [403, 404, 410, 422].contains(e.response?.statusCode)) {
          rethrow;
        }
        // Keep the edit in SQLite. Retry on the next change, app launch,
        // or a later sync after the cooldown. Network failures use backoff.
        _deferred[key] = (seq, now.add(const Duration(minutes: 15)));
      }
    }

    final bookmarks = await db.query(
      'bookmarks',
      where: 'owner=? AND dirty=1',
      whereArgs: [owner],
    );
    for (final b in bookmarks) {
      final id = b['novel'] as int, seq = b['seq'] as int;
      await submit('bookmark', id, seq, () async {
        await api.client.put<void>(
          'novels/$id/bookmark',
          data: {'active': b['active'] == 1, 'group_id': b['group_id']},
        );
        await db.rawUpdate(
          'UPDATE bookmarks SET dirty=0 WHERE owner=? AND novel=? AND seq=?',
          [owner, id, seq],
        );
      });
    }
    final marks = await db.query(
      'marks',
      where: 'owner=? AND dirty=1 AND revision>0',
      whereArgs: [owner],
    );
    for (final m in marks) {
      final id = m['translation'] as int, seq = m['seq'] as int;
      await submit('position', id, seq, () async {
        final result = await api.position(id, {
          'base': m['base'],
          if ((m['opened_ms'] as int) > 0) 'opened_ms': m['opened_ms'],
          'paragraph': m['paragraph'],
          'column': m['text_column'],
          'offset': m['offset'],
          'revision': m['revision'],
          'fraction': m['fraction'],
          'complete': m['complete'] == 1,
          'furthest': m['furthest'],
        });
        await accept(id, result, seq);
      });
    }
  }
}
