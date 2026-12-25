import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noviman/api.dart';
import 'package:noviman/catalog.dart';
import 'package:noviman/catalog_controller.dart';
import 'package:noviman/common_widgets.dart';
import 'package:noviman/design.dart';
import 'package:noviman/local_store.dart';
import 'package:noviman/reader.dart';
import 'package:noviman/reader_controls.dart';
import 'package:noviman/reading_repository.dart';
import 'package:noviman/session.dart';
import 'package:noviman/sync.dart';
import 'package:noviman/ui_text.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final origin = Uri.parse('https://reader.invalid');
const identity = 'afefa3ec-33b9-4bf1-9ae3-ac1ddd6dabf0';
const owner = 'https://reader.invalid/account/$identity';
const credentialKey = 'session:https://reader.invalid';

final translation = Variant.from({
  'id': 5,
  'title': 'باران',
  'number': 1,
  'group_id': 4,
  'group': 'شب',
  'price': 0,
  'owned': false,
});

Json book(int id) => {
  'id': id,
  'cover': id,
  'title': 'داستان بسیار طولانی شماره $id در امتداد شهر ستاره‌ها',
  'author': 'نویسنده',
  'chapters': 45,
  'genres': ['شعر', 'درام'],
  'synopsis': 'معرفی',
};
BookPage<Novel> page(List<int> ids) =>
    BookPage({'data': ids.map(book).toList(), 'more': true}, Novel.from);

class SearchApi extends Api {
  SearchApi() : super(Uri.parse('https://reader.invalid'));
  final requests =
      <({int page, CancelToken token, Completer<BookPage<Novel>> reply})>[];
  @override
  Future<BookPage<Novel>> novels(
    String query,
    int page, {
    Json filters = const {},
    CancelToken? cancel,
  }) {
    final reply = Completer<BookPage<Novel>>();
    requests.add((page: page, token: cancel!, reply: reply));
    return reply.future;
  }
}

class OutageStore implements LocalStore {
  int attempts = 0;
  @override
  final changes = StreamController<String>.broadcast();
  @override
  Future<void> flush(String owner, Api api) async {
    attempts++;
    if (attempts == 1) {
      final request = RequestOptions(path: 'progress');
      throw DioException.badResponse(
        statusCode: 503,
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 503,
          headers: Headers.fromMap({
            'retry-after': ['25'],
          }),
        ),
      );
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FailingStore implements LocalStore {
  @override
  Future<Mark?> read(String owner, int translation) async =>
      throw StateError('storage unavailable');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void reject(RequestOptions r, RequestInterceptorHandler h, int status) {
  h.reject(
    DioException.badResponse(
      statusCode: status,
      requestOptions: r,
      response: Response<dynamic>(requestOptions: r, statusCode: status),
    ),
    true,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('local edits during an outage cannot bypass Retry-After', (
    tester,
  ) async {
    final db = OutageStore(), session = Session(origin)..id = 7;
    addTearDown(session.api.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWithValue(session),
          storeProvider.overrideWithValue(db),
        ],
        child: const ForegroundSync(child: SizedBox()),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      db.changes.add(session.owner);
      await tester.pump(const Duration(seconds: 3));
    }
    expect(db.attempts, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(db.attempts, 2);
    await tester.pumpWidget(const SizedBox());
    await db.changes.close();
  });

  test('Persian, Arabic and ASCII chapter numbers have the same limits', () {
    for (final input in ['۱۲۳', ' ١٢٣ ', '1۲٣', '123']) {
      expect(chapterNumber(input), 123);
    }
    for (final input in ['', '۰', '٠', '-۲', '۱.۵', '+23', '۱۲۳a', '۱۰۰۰۰۱']) {
      expect(chapterNumber(input), isNull);
    }
    expect(chapterNumber('۱۰۰۰۰۰'), 100000);
  });

  test('search ignores out-of-order results, de-duplicates pages and preserves results on failed refresh', () async {
    final api = SearchApi(), catalog = CatalogController(api);
    addTearDown(api.close);
    addTearDown(catalog.dispose);
    final old = catalog.search('old', {}),
        latest = catalog.search('now', {'min': 2});
    expect(api.requests.first.token.isCancelled, isTrue);
    api.requests[1].reply.complete(page([2, 3]));
    await latest;
    api.requests[0].reply.complete(page([1]));
    await old;
    expect(catalog.items.map((n) => n.id), [2, 3]);
    final next = catalog.next();
    await catalog.next();
    expect(api.requests.map((r) => r.page), [1, 1, 2]);
    api.requests.last.reply.complete(page([3, 4]));
    await next;
    final refresh = catalog.refresh();
    api.requests.last.reply.completeError(const ApiProblem('شبکه'));
    await refresh;
    expect(catalog.items.map((n) => n.id), [2, 3, 4]);
    expect(catalog.error, isA<ApiProblem>());
    final retry = catalog.retry();
    expect(api.requests.last.page, 1);
    api.requests.last.reply.complete(page([7]));
    await retry;
    expect(catalog.items.single.id, 7);
    expect(catalog.error, isNull);
  });

  test('an invalid local credential is discarded and only signed 401 ends a session', () async {
    final session = Session(origin);
    sqfliteFfiInit();
    final db = LocalStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    addTearDown(db.close);
    addTearDown(() => session.api.close());
    FlutterSecureStorage.setMockInitialValues({credentialKey: '{'});
    await session.restore(db);
    expect(await session.storage.read(key: credentialKey), isNull);
    expect(session.id, isNull);
    FlutterSecureStorage.setMockInitialValues({
      credentialKey: jsonEncode({
        'id': 7,
        'username': 'Reader',
        'token': 'demo',
        'account_key': identity,
      }),
    });
    await session.restore(db);
    expect(session.owner, owner);
    final ended = Completer<void>();
    session.addListener(() => ended.complete());
    final signed = session.api;
    signed.client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) => reject(o, h, o.path == 'private' ? 403 : 401),
      ),
    );
    await expectLater(signed.get('private'), throwsA(isA<DioException>()));
    expect(session.id, 7);
    await expectLater(signed.account(), throwsA(isA<DioException>()));
    await ended.future.timeout(const Duration(seconds: 3));
    expect(session.expired, isTrue);
    expect(session.id, isNull);
    expect(identical(signed, session.api), isFalse);
    expect(await session.storage.read(key: credentialKey), isNull);
  });

  test('a rejected item cannot strand valid web progress or be retried on every scroll', () async {
    sqfliteFfiInit();
    final db = LocalStore(
          path: inMemoryDatabasePath,
          factory: databaseFactoryFfi,
        ),
        api = Api(origin);
    addTearDown(db.close);
    addTearDown(api.close);
    const web = <String, dynamic>{
      'base': 1,
      'revision': 0,
      'fraction': .5,
      'offset': 0,
      'furthest': 50,
      'complete': true,
    };
    final paths = <String>[], accepted = <Json>[];
    api.client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          paths.add(o.path);
          if (o.path.endsWith('/content')) {
            h.resolve(
              Response(
                requestOptions: o,
                data: <String, dynamic>{
                  'id': 5,
                  'revision': 4,
                  'body': 'abcdefghij',
                  'position': web,
                  'neighbors': {'before': [], 'after': []},
                },
              ),
            );
          } else if (o.path.endsWith('/bookmark') ||
              o.path == 'translations/1/position') {
            reject(o, h, 404);
          } else {
            final data = Map<String, dynamic>.of(
              o.data as Map<String, dynamic>,
            );
            accepted.add(data);
            h.resolve(
              Response(
                requestOptions: o,
                statusCode: 200,
                data: <String, dynamic>{...data, 'base': 2},
              ),
            );
          }
        },
      ),
    );
    final read = await ReadingRepository(
      api,
      db,
      owner,
    ).prepare(translation, CancelToken());
    expect(read!.mark?.offset, 5);
    expect(await db.last(owner, 2), isNull);
    await db.setBookmark(owner, 12, true, null);
    await db.recordOpen(owner, 1, 1, 1);
    await db.recordOpen(owner, 2, 5, 4, resolved: read.mark);
    await db.flush(owner, api);
    expect(accepted.single['revision'], 4);
    expect(accepted.single['offset'], 5);
    expect(accepted.single['base'], 1);
    expect((await db.read(owner, 5))?.fraction, .5);
    expect((await db.bookmark(owner, 12))?['dirty'], 1);
    final sent = paths.length;
    await db.flush(owner, api);
    expect(paths.length, sent);
    await db.setBookmark(owner, 12, false, null);
    await db.flush(owner, api);
    expect(paths.length, sent + 1);
    expect(paths.last, 'novels/12/bookmark');
  });

  test('comic percentages resolve to actual panel identifiers', () {
    final chapter = Chapter(
      translation,
      2,
      '',
      segments: [
        for (final id in [63, 90, 120])
          Panel.from({'id': id, 'width': 100, 'height': 100}),
      ],
    );
    final mark = ReadingRepository.resolvePosition(
      chapter,
      const Mark(0, 0, 50, true, fraction: .5),
    );
    expect(mark?.offset, 90);
    expect(mark?.revision, 2);
  });

  test('local failures allow an admitted chapter, while server failures never open one', () async {
    final api = Api(origin);
    addTearDown(api.close);
    bool locked = false;
    api.client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          if (locked) {
            reject(o, h, 403);
            return;
          }
          h.resolve(
            Response(
              requestOptions: o,
              data: <String, dynamic>{
                'id': 5,
                'revision': 2,
                'body': 'متن',
                'neighbors': {'before': [], 'after': []},
              },
            ),
          );
        },
      ),
    );
    final repo = ReadingRepository(api, FailingStore(), owner);
    final opened = await repo.prepare(translation, CancelToken());
    expect(opened?.font, 20);
    expect(opened?.localError, isTrue);
    locked = true;
    await expectLater(
      repo.prepare(translation, CancelToken()),
      throwsA(isA<DioException>()),
    );
  });

  test(
    'all six palettes have readable text and accents on both main surfaces',
    () {
      expect(ReaderPalette.values.length, 6);
      for (final p in ReaderPalette.values) {
        for (final background in [p.surface, p.card]) {
          for (final foreground in [p.ink, p.muted, p.seed, p.detail]) {
            final a = background.computeLuminance(),
                b = foreground.computeLuminance();
            expect(
              (max(a, b) + .05) / (min(a, b) + .05),
              greaterThanOrEqualTo(4.5),
              reason: p.name,
            );
          }
        }
      }
    },
  );

  testWidgets(
    'a synchronous save failure during disposal never updates a closed reader',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: readerTheme(),
          home: ChapterReader(
            chapter: Chapter(translation, 1, 'متن'),
            owner: owner,
            store: FailingStore(),
            mark: null,
            font: 20,
            spacing: 1.9,
            onExit: () {},
            onComments: () {},
            onNext: null,
            onPrevious: null,
            busy: false,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'large Persian text fits in a 320 pixel catalog and keeps reader actions reachable',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 700);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final session = Session(origin);
      addTearDown(session.api.close);
      session.api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            h.resolve(
              Response(
                requestOptions: o,
                data: <String, dynamic>{
                  'data': [book(1), book(2)],
                  'more': false,
                },
              ),
            );
          },
        ),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWithValue(session),
            coverLoaderProvider.overrideWithValue(
              (_, _) async => throw const ApiProblem('جلد'),
            ),
          ],
          child: MaterialApp(
            theme: readerTheme(),
            locale: const Locale('fa'),
            supportedLocales: const [Locale('fa')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Scaffold(
              body: const CatalogScreen(),
              bottomNavigationBar: ReaderControls(
                next: () {},
                comments: () {},
                previous: () {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text(book(1)['title'] as String), findsOneWidget);
      expect(
        t.getSize(find.byTooltip('فصل بعد')).height,
        greaterThanOrEqualTo(48),
      );
      expect(t.takeException(), isNull);
    },
  );
}
