import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noviman/api.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:noviman/session.dart';
import 'package:noviman/local_store.dart';
import 'package:noviman/comic_session.dart';
import 'package:noviman/cover_cache.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class PositionApi extends Api {
  PositionApi() : super(Uri.parse('https://test.invalid'));
  final sent = <Json>[];
  int reads = 0;
  final started = Completer<void>(), release = Completer<void>();
  @override
  Future<Json> position(int id, Json? mark) async {
    if (mark == null) reads++;
    if (mark != null) {
      sent.add(Map.of(mark));
      if (!started.isCompleted) {
        started.complete();
        await release.future;
      }
    }
    return {
      'base': sent.length,
      'revision': 1,
      'offset': mark?['offset'] ?? 1,
      'furthest': 80,
      'fraction': .45,
      'complete': false,
    };
  }
}

void main() {
  const identity = 'afefa3ec-33b9-4bf1-9ae3-ac1ddd6dabf0';
  test('only a verified device upgrades numeric history, even after an interrupted migration', () async {
    sqfliteFfiInit();
    final db = LocalStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    addTearDown(db.close);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final host = Uri.parse('http://127.0.0.1:${server.port}');
    final key = 'session:${host.origin}',
        old = '${host.origin}/7',
        account = '${host.origin}/account/$identity';
    final legacy = jsonEncode({
      'id': 7,
      'username': 'Reader',
      'token': 'old-token',
    });
    await db.recordOpen(old, 42, 17, 1);
    await db.save(old, 17, const Mark(1, 582, 70, true));
    await db.setBookmark(old, 42, true, 12);
    await db.setPreferences(old, 23, 1.8);
    await db.recordOpen('${host.origin}/guest', 42, 90, 1);
    var code = 503, id = 7, hits = 0;
    server.listen((request) async {
      hits++;
      expect(request.uri.path, '/api/v1/account');
      expect(request.headers.value('authorization'), 'Bearer old-token');
      request.response.statusCode = code;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({'id': id, 'username': 'Reader', 'account_key': identity}),
      );
      await request.response.close();
    });
    final session = Session(host);
    addTearDown(() => session.api.close());
    FlutterSecureStorage.setMockInitialValues({key: legacy});
    await expectLater(session.restore(db), throwsA(isA<DioException>()));
    expect(await session.storage.read(key: key), legacy);
    code = 401;
    await session.restore(db);
    expect(session.expired, isTrue);
    expect(await session.storage.read(key: key), isNull);
    code = 200;
    id = 8;
    FlutterSecureStorage.setMockInitialValues({key: legacy});
    await session.restore(db);
    expect(session.id, isNull);
    expect(await db.last(account, 42), isNull);
    expect(await db.last(old, 42), 17);
    id = 7;
    FlutterSecureStorage.setMockInitialValues({key: legacy});
    await session.restore(db);
    expect(session.owner, account);
    await db.migrateOwner(old, account);
    expect(await db.last(old, 42), isNull);
    expect(await db.last(account, 42), 17);
    expect((await db.read(account, 17))?.offset, 582);
    expect((await db.preferences(account)).font, 23);
    expect((await db.bookmark(account, 42))?['dirty'], 1);
    expect(await db.last('${host.origin}/guest', 42), 90);
    final again = Session(host);
    addTearDown(() => again.api.close());
    await again.restore(db);
    expect(again.owner, session.owner);
    expect(hits, 4); // no extra network on a normal launch
    final reused = Session(host);
    addTearDown(() => reused.api.close());
    FlutterSecureStorage.setMockInitialValues({
      key: jsonEncode({
        'id': 7,
        'username': 'Reader',
        'token': 'new-token',
        'account_key': '47a1212d-b51d-4095-a113-e9e1d54d246a',
      }),
    });
    await reused.restore(db);
    expect(reused.owner, isNot(account));
    expect(await db.last(reused.owner, 42), isNull);
    expect(await db.bookmark(reused.owner, 42), isNull);
  });

  test(
    'chapter positions avoid an extra request and keep unsent edits',
    () async {
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final store = LocalStore(
        factory: databaseFactoryFfi,
        path: '${dir.path}/reader.db',
      );
      final api = PositionApi();
      addTearDown(store.close);
      addTearDown(api.close);
      const owner = 'https://test.invalid/7';
      final position = <String, dynamic>{
        'base': 1,
        'revision': 1,
        'offset': 12,
        'furthest': 20,
        'fraction': .2,
        'complete': false,
      };
      await store.applyPosition(owner, 1, position);
      expect((await store.read(owner, 1))?.offset, 12);
      await store.save(owner, 1, const Mark(1, 58, 88, false, fraction: .88));
      await store.applyPosition(owner, 1, position);
      expect((await store.read(owner, 1))?.offset, 58);
      expect(api.reads, 0);
      await store.applyPosition(owner, 2, null);
      expect(api.reads, 0);
    },
  );

  test('pending changes survive reopening, preserve a newer edit during upload, and automatically sync only the signed-in account', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/marks.db', api = PositionApi();
    addTearDown(api.close);
    const alice = 'https://test.invalid/1', bob = 'https://test.invalid/2';
    var store = LocalStore(factory: databaseFactoryFfi, path: path);
    await store.save(alice, 42, const Mark(1, 57, 80, false, fraction: .8));
    await store.close();
    store = LocalStore(factory: databaseFactoryFfi, path: path);
    addTearDown(store.close);
    await store.flush(bob, api);
    expect(api.sent, isEmpty);
    final first = store.flush(alice, api);
    await api.started.future;
    await store.save(alice, 42, const Mark(1, 32, 45, false, fraction: .45));
    api.release.complete();
    await first;
    expect((await store.read(alice, 42))?.offset, 32);
    await store.flush(alice, api);
    expect(api.sent.last['base'], 1);
    expect(api.sent.last['offset'], 32);
    expect(api.sent.last['furthest'], 80);

    await store.save(alice, 42, const Mark(1, 21, 30, false, fraction: .3));
    await store.flush(alice, api);
    expect(api.sent, hasLength(3));
    const guest = 'https://test.invalid/guest';
    await store.save(guest, 42, const Mark(1, 10, 10, false));
    await store.flush(guest, api);
    await store.applyPosition(guest, 42, null);
    expect(api.sent, hasLength(3));
    expect((await store.read(alice, 42))?.offset, 21);
    final bookApi = Api(api.origin);
    addTearDown(bookApi.close);
    bool desired = false;
    bookApi.client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          desired = o.data['active'] == true;
          h.resolve(
            Response(
              requestOptions: o,
              statusCode: 200,
              data: {'active': desired},
            ),
          );
        },
      ),
    );
    await store.setBookmark(alice, 3, true, 7);
    await store.flush(alice, bookApi);
    expect(desired, true);
    expect((await store.bookmark(alice, 3))?['dirty'], 0);
  });
  test('concurrent cover loads complete, reuse cached bytes and retry a bad download', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    final origin = Uri.parse('http://127.0.0.1:${http.port}');
    var hits = 0;
    var bad = true, oversized = false;
    final svg = utf8.encode(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2 2"><rect width="2" height="2"/></svg>',
    );
    http.listen((r) async {
      hits++;
      expect(r.uri.path, '/assets/covers/8.svg');
      expect(r.headers.value('Authorization'), isNull);
      r.response.add(
        oversized
            ? List.filled(CoverCache.maxCoverBytes + 1, 0)
            : bad
            ? utf8.encode('<html>error</html>')
            : svg,
      );
      await r.response.close();
    });
    Future<List<int>> read() => CoverCache.read(
      origin,
      8,
      temporaryRoot: root,
    ).timeout(const Duration(seconds: 4));
    await expectLater(read(), throwsA(isA<ApiProblem>()));
    bad = false;
    final pair = await Future.wait([read(), read()]);
    expect(pair, [svg, svg]);
    expect(await read(), svg);
    expect(hits, 2);
    final f = root.listSync(recursive: true).whereType<File>().single;
    await f.writeAsString('<html>old cached error</html>');
    expect(await read(), svg);
    expect(hits, 2); // warm memory hit, no file access
    CoverCache.clearMemory();
    expect(await read(), svg);
    expect(hits, 3);
    CoverCache.clearMemory();
    expect(await read(), svg); // cold process, warm disk
    expect(hits, 3);
    CoverCache.clearMemory();
    await f.delete();
    oversized = true;
    await expectLater(read(), throwsA(isA<ApiProblem>()));
    expect(await f.exists(), isFalse);
  });
  test('comic manifests respect Go import limits and stable panel IDs', () {
    const valid = {'id': 42, 'width': 1080, 'height': 1600};
    expect(Panel.manifest([valid]).single.id, 42);
    for (final data in [
      [
        {...valid, 'width': 1081},
      ],
      [
        {...valid, 'height': 1601},
      ],
      [valid, valid],
      [
        for (var i = 1; i <= 2001; i++) {...valid, 'id': i},
      ],
    ]) {
      expect(() => Panel.manifest(data), throwsA(isA<ApiProblem>()));
    }
  });

  test('Parspack panels use isolated HTTPS and renew once on expiry', () async {
    const resource =
        'dl.example.test/comics/abc/1.webp?md5=0123456789012345678901&expires=';
    for (final prefix in ['http://', 'https://user@', 'https://:password@']) {
      expect(
        () => signedPanelUri('$prefix${resource}42'),
        throwsA(isA<ApiProblem>()),
      );
    }
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final api = Api(
      Uri.parse('https://api.example.test'),
      token: 'account-token',
    );
    addTearDown(api.close);
    Json panel(int expiry) => {
      'id': 2,
      'width': 100,
      'height': 100,
      'url': 'https://$resource$expiry',
    };
    final chapter = Chapter(
      Variant.from({
        'id': 16,
        'number': 1,
        'group_id': 1,
        'group': 'ماه',
        'title': 'تصویر',
        'owned': true,
        'price': 10,
      }),
      3,
      '',
      segments: [Panel.from(panel(42))],
    );
    final seen = <String>[];
    api.images.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          expect(
            request.headers.keys.map((k) => k.toLowerCase()),
            isNot(contains('authorization')),
          );
          expect(request.followRedirects, isFalse);
          final expiry = request.uri.queryParameters['expires']!;
          seen.add(expiry);
          if (expiry == '42') {
            handler.reject(
              DioException.badResponse(
                statusCode: 410,
                requestOptions: request,
                response: Response(
                  requestOptions: request,
                  statusCode: 410,
                  data: ResponseBody.fromBytes([], 410),
                ),
              ),
            );
            return;
          }
          final bytes = base64Decode(
            'UklGRkwAAABXRUJQVlA4IEAAAACwBQCdASpkAGQAPm02mUmkIyKhIKgAgA2JaW7hc+AAY2upvcReWAa6m9xF5YBrqb3EXlgGngAA/v+DYAAAAAAA',
          );
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 200,
              data: ResponseBody.fromBytes(bytes, 200),
            ),
          );
        },
      ),
    );
    api.client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          expect(request.headers['Authorization'], 'Bearer account-token');
          expect(request.path, 'translations/16/segments/3/links');
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 200,
              data: {
                'revision': 3,
                'segments': [panel(77)],
              },
            ),
          );
        },
      ),
    );
    final session = await ComicSession.open(
      api,
      chapter,
      0,
      CancelToken(),
      temporaryRoot: root,
    );
    expect(seen, ['42', '77']);
    expect(session.received.length, 1);
    session.dispose();
  });

  test('the open comic retains received bytes, retries missing panels and cleans its private directory', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    final hits = <int>[];
    final bytes = base64Decode(
      'UklGRkwAAABXRUJQVlA4IEAAAACwBQCdASpkAGQAPm02mUmkIyKhIKgAgA2JaW7hc+AAY2upvcReWAa6m9xF5YBrqb3EXlgGngAA/v+DYAAAAAAA',
    );
    bool available = false, oversized = false;
    http.listen((r) async {
      final id = int.parse(r.uri.pathSegments.last);
      hits.add(id);
      if (id == 2 && oversized) {
        r.response.add(List.filled(8 * 1024 * 1024 + 1, 0));
      } else if (id == 2 && !available) {
        r.response.statusCode = 503;
      } else {
        r.response.add(bytes);
      }
      await r.response.close();
    });
    final api = Api(Uri.parse('http://127.0.0.1:${http.port}'));
    addTearDown(api.close);
    final chapter = Chapter(
      Variant.from({
        'id': 16,
        'number': 1,
        'group_id': 1,
        'group': 'ماه',
        'title': 'تصویر',
        'owned': true,
        'price': 10,
      }),
      2,
      '',
      segments: [
        for (var i = 1; i <= 3; i++)
          Panel.from({'id': i, 'width': 100, 'height': 100}),
      ],
    );
    final session = await ComicSession.open(
      api,
      chapter,
      0,
      CancelToken(),
      temporaryRoot: root,
    );
    await session.fill();
    expect(session.error, isNotNull);
    expect(session.received.keys, [0]);
    expect(await session.received[0]!.readAsBytes(), bytes);
    oversized = true;
    await session.fill();
    expect((session.error as ApiProblem).message, contains('حجم'));
    expect(session.received.keys, [0]);
    expect(
      session.directory.listSync().where((f) => f.path.endsWith('.part')),
      isEmpty,
    );
    oversized = false;
    available = true;
    await session.fill();
    expect(hits, [1, 2, 2, 2, 3]);
    expect(session.received, hasLength(3));
    await session.received[0]!.delete();
    await session.retry(0);
    expect(hits.last, 1);
    session.dispose();
    for (var i = 0; i < 50 && await session.directory.exists(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(await session.directory.exists(), false);

    hits.clear();
    final long = Chapter(
      chapter.variant,
      3,
      '',
      segments: [
        for (var i = 1; i <= 2000; i++)
          Panel.from({'id': i, 'width': 100, 'height': 100}),
      ],
    );
    final rolling = await ComicSession.open(
      api,
      long,
      0,
      CancelToken(),
      temporaryRoot: root,
    );
    await Future.wait([rolling.fill(), rolling.fill()]);
    expect(hits, [1, 2, 3, 4, 5]);
    rolling.foreground = false;
    rolling.focus = 99;
    await rolling.fill();
    expect(hits, hasLength(5));
    rolling.foreground = true;
    await rolling.fill();
    expect(hits.skip(5), [100, 101, 102, 103, 104, 99]);
    rolling.focus = 1999;
    await rolling.fill();
    expect(hits.skip(11), [2000, 1999]);
    rolling.focus = 0;
    await rolling.fill();
    expect(hits, hasLength(13));
    expect(await rolling.received[0]!.readAsBytes(), bytes);
    rolling.dispose();
  });
}
