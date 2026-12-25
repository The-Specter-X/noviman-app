import 'dart:async';

import 'api.dart';
import 'sync_queue.dart';

import 'package:sqflite/sqflite.dart';

class Mark {
  const Mark(
    this.revision,
    this.offset,
    this.furthest,
    this.complete, {
    this.fraction = 0,
    this.paragraph,
    this.column,
  });
  final int revision, offset, furthest;
  final int? paragraph, column;
  final bool complete;
  final double fraction;
}

class LocalStore {
  LocalStore({DatabaseFactory? factory, this.path})
    : factory = factory ?? databaseFactory;
  final DatabaseFactory factory;
  final String? path;
  late final Future<Database> _database = _open();

  Future<Database> _open() async => factory.openDatabase(
    path ?? '${await factory.getDatabasesPath()}/noviman.db',
    options: OpenDatabaseOptions(
      version: 9,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE marks (owner TEXT NOT NULL, translation INTEGER NOT NULL, revision INTEGER NOT NULL, offset INTEGER NOT NULL, furthest INTEGER NOT NULL, complete INTEGER NOT NULL, fraction REAL NOT NULL DEFAULT 0, PRIMARY KEY(owner, translation))',
        );
        await db.execute(
          'CREATE TABLE preferences (owner TEXT PRIMARY KEY, font REAL NOT NULL, spacing REAL NOT NULL)',
        );
        await createSync(db);
        await addParagraphs(db);
        await createAppearance(db);
        await addOpenTime(db);
        await indexPending(db);
      },
      onUpgrade: (db, oldVersion, _) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE marks ADD COLUMN fraction REAL NOT NULL DEFAULT 0',
          );
          await db.execute('UPDATE marks SET fraction = furthest / 100.0');
        }
        if (oldVersion < 3) await createSync(db);
        if (oldVersion < 4) await addParagraphs(db);
        if (oldVersion < 5) await createAppearance(db);
        if (oldVersion < 6) await addOpenTime(db);
        if (oldVersion < 7) {
          await db.execute('DROP TABLE IF EXISTS sync_options');
        }
        if (oldVersion == 7) {
          await db.execute('DROP TABLE IF EXISTS app_locale');
        }
        if (oldVersion < 9) await indexPending(db);
      },
    ),
  );
  // Most rows are already synced. Keep the two hot queue lookups
  // proportional to the number of pending edits instead of reading history.
  static Future<void> indexPending(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS pending_positions ON marks(owner,translation) WHERE dirty=1 AND revision>0',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS pending_bookmarks ON bookmarks(owner,novel) WHERE dirty=1',
    );
  }

  /// Called only after the server verifies an existing device token.
  /// A crash before secure storage is updated can safely replay this.
  Future<void> migrateOwner(String previous, String current) async {
    await (await _database).transaction((tx) async {
      for (final table in const [
        'marks',
        'bookmarks',
        'recent',
        'preferences',
      ]) {
        await tx.update(
          table,
          {'owner': current},
          where: 'owner=?',
          whereArgs: [previous],
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  final changes = StreamController<String>.broadcast();
  static Future<void> createAppearance(Database db) => db.execute(
    'CREATE TABLE appearance (id INTEGER PRIMARY KEY CHECK(id=1), palette TEXT NOT NULL)',
  );

  Future<String?> palette() async =>
      (await (await _database).query('appearance')).firstOrNull?['palette']
          as String?;

  Future<void> setPalette(String name) async {
    await (await _database).insert('appearance', {
      'id': 1,
      'palette': name,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> addOpenTime(Database db) => db.execute(
    'ALTER TABLE marks ADD COLUMN opened_ms INTEGER NOT NULL DEFAULT 0',
  );

  Future<Set<int>> openedOnDevice(String owner, List<int> ids) async {
    final db = await _database, result = <int>{};
    for (var start = 0; start < ids.length; start += 500) {
      final batch = ids.skip(start).take(500).toList();
      final placeholders = List.filled(batch.length, '?').join(',');
      final rows = await db.rawQuery(
        'SELECT translation FROM marks WHERE owner=? AND translation IN ($placeholders)',
        [owner, ...batch],
      );
      result.addAll(rows.map((row) => row['translation'] as int));
    }
    return result;
  }

  Future<int> lastOpenedMillis(String owner, int translation) async =>
      (await (await _database).query(
            'marks',
            columns: ['opened_ms'],
            where: 'owner=? AND translation=?',
            whereArgs: [owner, translation],
          )).firstOrNull?['opened_ms']
          as int? ??
      0;

  static Future<void> addParagraphs(Database db) async {
    await db.execute('ALTER TABLE marks ADD COLUMN paragraph INTEGER');
    await db.execute('ALTER TABLE marks ADD COLUMN text_column INTEGER');
  }

  static Future<void> createSync(Database db) async {
    await db.execute(
      'ALTER TABLE marks ADD COLUMN base INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute(
      'ALTER TABLE marks ADD COLUMN seq INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute(
      'ALTER TABLE marks ADD COLUMN dirty INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute(
      'CREATE TABLE recent (owner TEXT NOT NULL,novel INTEGER NOT NULL, translation INTEGER NOT NULL,PRIMARY KEY(owner,novel))',
    );
    await db.execute(
      'CREATE TABLE bookmarks (owner TEXT NOT NULL, novel INTEGER NOT NULL, active INTEGER NOT NULL, group_id INTEGER, seq INTEGER NOT NULL, dirty INTEGER NOT NULL, PRIMARY KEY(owner,novel))',
    );
  }

  Future<void> close() async {
    await changes.close();
    await (await _database).close();
  }

  Future<Mark?> read(String owner, int translation) async {
    final rows = await (await _database).query(
      'marks',
      where: 'owner=? AND translation=?',
      whereArgs: [owner, translation],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return Mark(
      r['revision'] as int,
      r['offset'] as int,
      r['furthest'] as int,
      r['complete'] == 1,
      fraction: r['fraction'] as double,
      paragraph: r['paragraph'] as int?,
      column: r['text_column'] as int?,
    );
  }

  Future<void> save(String owner, int translation, Mark mark) async {
    final db = await _database;
    await db.transaction((txn) async {
      final values = [
        mark.revision,
        mark.offset,
        mark.furthest,
        mark.complete ? 1 : 0,
        mark.fraction,
        mark.paragraph,
        mark.column,
        owner,
        translation,
      ];
      final count = await txn.rawUpdate(
        'UPDATE marks SET revision=?, offset=?, furthest=max(furthest,?), complete=max(complete,?), fraction=?,paragraph=?,text_column=? WHERE owner=? AND translation=?',
        values,
      );
      if (count == 0) {
        await txn.rawInsert(
          'INSERT INTO marks(revision,offset,furthest,complete,fraction,paragraph,text_column,owner,translation) VALUES(?,?,?,?,?,?,?,?,?)',
          values,
        );
      }
      if (!owner.endsWith('/guest')) {
        await txn.rawUpdate(
          'UPDATE marks SET dirty=1, seq=seq+1 WHERE owner=? AND translation=?',
          [owner, translation],
        );
      }
    });
    changes.add(owner);
  }

  Future<void> recordOpen(
    String owner,
    int novel,
    int translation,
    int revision, {
    Mark? resolved,
  }) async {
    final db = await _database;
    await db.transaction((txn) async {
      final ms = DateTime.now().millisecondsSinceEpoch;
      await txn.rawInsert(
        'INSERT OR IGNORE INTO marks(owner,translation,revision,offset,furthest,complete) VALUES(?,?,?,0,0,1)',
        [owner, translation, revision],
      );
      // Commit the translated percentage/old revision in the same
      // transaction as the open, before the sync queue can read it.
      if (resolved != null && resolved.revision == revision) {
        await txn.rawUpdate(
          'UPDATE marks SET revision=?, offset=?, fraction=?, paragraph=NULL, text_column=NULL '
          'WHERE owner=? AND translation=? AND revision<>?',
          [
            revision,
            resolved.offset,
            resolved.fraction,
            owner,
            translation,
            revision,
          ],
        );
      }
      final sync = !owner.endsWith('/guest');
      await txn.rawUpdate(
        // The web can supply a percentage without an Android revision. Never
        // send revision zero or reinterpret a stale text offset as a panel ID.
        'UPDATE marks SET complete=1, opened_ms=?, dirty=max(dirty,?), seq=seq+1, '
        'revision=CASE WHEN revision=0 THEN ? ELSE revision END WHERE owner=? AND translation=?',
        [ms, sync ? 1 : 0, revision, owner, translation],
      );
      await txn.insert('recent', {
        'owner': owner,
        'novel': novel,
        'translation': translation,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    changes.add(owner);
  }

  Future<int?> last(String owner, int novel) async =>
      (await (await _database).query(
            'recent',
            where: 'owner=? AND novel=?',
            whereArgs: [owner, novel],
          )).firstOrNull?['translation']
          as int?;
  Future<Map<String, Object?>?> bookmark(String owner, int novel) async =>
      (await (await _database).query(
        'bookmarks',
        where: 'owner=? AND novel=?',
        whereArgs: [owner, novel],
      )).firstOrNull;
  Future<void> setBookmark(
    String owner,
    int novel,
    bool active,
    int? group, {
    bool local = true,
  }) async {
    await (await _database).transaction((txn) async {
      final old = (await txn.query(
        'bookmarks',
        where: 'owner=? AND novel=?',
        whereArgs: [owner, novel],
      )).firstOrNull;
      if (!local && old?['dirty'] == 1) return;
      await txn.insert('bookmarks', {
        'owner': owner,
        'novel': novel,
        'active': active ? 1 : 0,
        'group_id': group,
        'seq': ((old?['seq'] as int?) ?? 0) + 1,
        'dirty': local ? 1 : 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    if (local) changes.add(owner);
  }

  final _queue = SyncQueue();

  Future<void> flush(String owner, Api api) async {
    if (owner.endsWith('/guest')) return;
    await _queue.send(
      owner,
      api,
      await _database,
      (id, result, seq) => _accept(owner, id, result, expected: seq),
    );
  }

  Future<void> applyPosition(String owner, int id, Json? position) async {
    if (!owner.endsWith('/guest') && position != null) {
      await _accept(owner, id, position);
    }
  }

  Future<void> _accept(String owner, int id, Json r, {int? expected}) async {
    final db = await _database;
    await db.transaction((t) async {
      final old = (await t.query(
        'marks',
        where: 'owner=? AND translation=?',
        whereArgs: [owner, id],
      )).firstOrNull;
      if (old != null && (r['base'] as int) < (old['base'] as int)) return;
      if (old?['dirty'] == 1 && (expected == null || old?['seq'] != expected)) {
        if (expected != null) {
          await t.rawUpdate(
            'UPDATE marks SET base=? WHERE owner=? AND translation=?',
            [r['base'], owner, id],
          );
        }
        return;
      }
      if (r['revision'] == 0 && r['furthest'] == 0 && r['complete'] != true) {
        return;
      }
      // A web progress update can contain only a percentage. Keep the device anchor.
      final preserveAnchor =
          old != null && old['revision'] != 0 && r['revision'] == 0;
      await t.insert('marks', {
        'owner': owner,
        'translation': id,
        'base': r['base'],
        'seq': old?['seq'] ?? 0,
        'opened_ms': (old?['opened_ms'] as int? ?? 0).clamp(
          r['opened_ms'] as int? ?? 0,
          1 << 53,
        ),
        'dirty': 0,
        'revision': preserveAnchor ? old['revision'] : r['revision'],
        'offset': preserveAnchor ? old['offset'] : r['offset'],
        'fraction': preserveAnchor ? old['fraction'] : r['fraction'],
        'paragraph': preserveAnchor ? old['paragraph'] : r['paragraph'],
        'text_column': preserveAnchor ? old['text_column'] : r['column'],
        'furthest': ((old?['furthest'] as int?) ?? 0).clamp(
          r['furthest'] as int,
          100,
        ),
        'complete': old?['complete'] == 1 || r['complete'] == true ? 1 : 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<({double font, double spacing})> preferences(String owner) async {
    final rows = await (await _database).query(
      'preferences',
      where: 'owner=?',
      whereArgs: [owner],
    );
    return rows.isEmpty
        ? (font: 20.0, spacing: 1.9)
        : (
            font: rows.first['font'] as double,
            spacing: rows.first['spacing'] as double,
          );
  }

  Future<void> setPreferences(String owner, double font, double spacing) async {
    await (await _database).insert('preferences', {
      'owner': owner,
      'font': font,
      'spacing': spacing,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
