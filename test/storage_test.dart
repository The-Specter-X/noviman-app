import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noviman/local_store.dart';
import 'package:noviman/reader.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('upgrading a device previously set to English preserves history and removes the locale setting', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/locale.db';
    var store = LocalStore(factory: databaseFactoryFfi, path: path);
    await store.recordOpen('account', 8, 3, 1);
    await store.close();
    final db = await databaseFactoryFfi.openDatabase(path);
    await db.execute(
      'CREATE TABLE app_locale(id INTEGER PRIMARY KEY,language TEXT)',
    );
    await db.execute("INSERT INTO app_locale VALUES(1,'en')");
    await db.execute('DROP INDEX pending_bookmarks');
    await db.execute('DROP INDEX pending_positions');
    await db.setVersion(7);
    await db.close();
    store = LocalStore(factory: databaseFactoryFfi, path: path);
    expect(await store.last('account', 8), 3);
    await store.close();
    final check = await databaseFactoryFfi.openDatabase(path);
    expect(await check.getVersion(), 9);
    for (final entry in {
      'marks': 'dirty=1 AND revision>0',
      'bookmarks': 'dirty=1',
    }.entries) {
      final plan = await check.rawQuery(
        'EXPLAIN QUERY PLAN SELECT * FROM ${entry.key} WHERE owner=? AND ${entry.value}',
        ['account'],
      );
      expect(plan.single['detail'], contains('pending_'));
    }
    expect(
      await check.rawQuery(
        "SELECT name FROM sqlite_master WHERE name='app_locale'",
      ),
      isEmpty,
    );
    await check.close();
  });

  test('schema three keeps populated pending edits and settings through the paragraph migration', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/v3.db';
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE marks(owner TEXT,translation INTEGER,revision INTEGER,offset INTEGER,furthest INTEGER,complete INTEGER,fraction REAL,PRIMARY KEY(owner,translation))',
          );
          await db.execute(
            'CREATE TABLE preferences(owner TEXT PRIMARY KEY,font REAL,spacing REAL)',
          );
          await LocalStore.createSync(db);
          await db.rawInsert(
            "INSERT INTO marks VALUES('acct',4,2,12,80,0,0.45,7,3,1)",
          );
          await db.rawInsert("INSERT INTO bookmarks VALUES('acct',2,1,11,6,1)");
          await db.rawInsert("INSERT INTO preferences VALUES('acct',24,1.9)");
        },
      ),
    );
    await old.close();
    final store = LocalStore(factory: databaseFactoryFfi, path: path);
    expect((await store.read('acct', 4))?.offset, 12);
    expect((await store.bookmark('acct', 2))?['dirty'], 1);
    expect((await store.preferences('acct')).font, 24);
    expect(await store.palette(), isNull);
    await store.setPalette('navy');
    await store.close();
    final reopened = LocalStore(factory: databaseFactoryFfi, path: path);
    expect(await reopened.palette(), 'navy');
    expect((await reopened.preferences('acct')).font, 24);
    await reopened.close();
    final db = await databaseFactoryFfi.openDatabase(path);
    final row = (await db.query('marks')).single;
    expect(
      [row['base'], row['seq'], row['dirty'], row['paragraph']],
      [7, 3, 1, null],
    );
    await db.close();
  });
  test('opening nonconsecutive translations keeps only those marks and restores the last actual visit', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/visits.db';
    var store = LocalStore(factory: databaseFactoryFfi, path: path);
    await store.recordOpen('alice', 1, 5, 1);
    await store.save('alice', 5, const Mark(1, 38, 46, true, fraction: .46));
    await store.recordOpen('alice', 1, 10, 1);
    expect(await store.last('alice', 1), 10);
    await store.recordOpen('alice', 1, 5, 1);
    await store.close();
    store = LocalStore(factory: databaseFactoryFfi, path: path);
    expect(await store.last('alice', 1), 5);
    expect(await store.openedOnDevice('alice', [5, 6, 7, 8, 9, 10]), {5, 10});
    expect(await store.openedOnDevice('bob', [5, 10]), isEmpty);
    expect((await store.read('alice', 5))?.offset, 38);
    await store.close();
  });

  test('Persian half spaces, blank paragraphs and supplementary Unicode round trip', () {
    const novel = 'فصل ۱۲ 🌓\n\nماه‌نویس A9!';
    final index = ParagraphIndex(novel);
    for (var i = 0; i <= novel.length; i++) {
      final (p, c) = index.locate(i);
      expect(index.restore(p, c), i);
    }
    expect(index.locate(novel.indexOf('ماه')), (2, 0));
  });
  test('old reading positions survive upgrade and preserve high-water and completion', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('noviman-migration');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/reader.db';
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE marks(owner TEXT,translation INTEGER,revision INTEGER,offset INTEGER,furthest INTEGER,complete INTEGER,PRIMARY KEY(owner,translation))',
          );
          await db.execute(
            'CREATE TABLE preferences(owner TEXT PRIMARY KEY,font REAL,spacing REAL)',
          );
          await db.rawInsert('INSERT INTO marks VALUES(?,?,?,?,?,?)', [
            'reader',
            4,
            2,
            190,
            80,
            1,
          ]);
          await db.rawInsert('INSERT INTO preferences VALUES(?,?,?)', [
            'reader',
            24,
            2.1,
          ]);
        },
      ),
    );
    await old.close();
    final store = LocalStore(factory: databaseFactoryFfi, path: path);
    addTearDown(store.close);
    final restored = await store.read('reader', 4);
    expect(restored?.offset, 190);
    expect(restored?.fraction, .8);
    expect((await store.preferences('reader')).font, 24);
    await store.save('reader', 4, const Mark(2, 72, 45, false, fraction: .45));
    final rewound = await store.read('reader', 4);
    expect(rewound?.offset, 72);
    expect(rewound?.furthest, 80);
    expect(rewound?.complete, true);
    expect(rewound?.fraction, .45);
    expect(await store.read('guest', 4), isNull);
    await store.save('guest', 4, const Mark(2, 10, 5, false, fraction: .05));
    expect((await store.read('guest', 4))?.complete, false);
  });
}
