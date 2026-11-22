import 'package:sqflite/sqflite.dart';

class Mark {
  const Mark(
    this.revision,
    this.offset,
    this.furthest,
    this.complete, {
    this.fraction = 0,
  });
  final int revision, offset, furthest;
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
      version: 2,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE marks (owner TEXT NOT NULL, translation INTEGER NOT NULL, revision INTEGER NOT NULL, offset INTEGER NOT NULL, furthest INTEGER NOT NULL, complete INTEGER NOT NULL, fraction REAL NOT NULL DEFAULT 0, PRIMARY KEY(owner, translation))',
        );
        await db.execute(
          'CREATE TABLE preferences (owner TEXT PRIMARY KEY, font REAL NOT NULL, spacing REAL NOT NULL)',
        );
      },
      onUpgrade: (db, oldVersion, _) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE marks ADD COLUMN fraction REAL NOT NULL DEFAULT 0',
          );
          await db.execute('UPDATE marks SET fraction = furthest / 100.0');
        }
      },
    ),
  );
  Future<void> close() async => (await _database).close();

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
        owner,
        translation,
      ];
      final count = await txn.rawUpdate(
        'UPDATE marks SET revision=?, offset=?, furthest=max(furthest,?), complete=max(complete,?), fraction=? WHERE owner=? AND translation=?',
        values,
      );
      if (count == 0) {
        await txn.rawInsert(
          'INSERT INTO marks(revision,offset,furthest,complete,fraction,owner,translation) VALUES(?,?,?,?,?,?,?)',
          values,
        );
      }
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
