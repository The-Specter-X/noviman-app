import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noviman/local_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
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
