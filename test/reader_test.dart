import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noviman/api.dart';
import 'package:noviman/detail.dart';
import 'package:noviman/local_store.dart';
import 'package:noviman/main.dart';
import 'package:noviman/session.dart';

final demoNovel = Novel.from({
  'id': 1,
  'title': 'آزمون',
  'author': 'الف',
  'synopsis': 'معرفی',
  'cover': 1,
  'chapters': 2,
  'genres': [],
});
Json variant(int n) => {
  'id': n,
  'number': n,
  'group_id': 1,
  'group': 'گروه اول',
  'title': 'ترجمه $n',
  'price': 0,
  'owned': false,
};

class PreviewApi extends Api {
  PreviewApi() : super(Uri.parse('https://noviman.invalid'));
  bool online = true;
  List<Json> variants = [variant(1), variant(2)];
  final attempts = <int>[];
  @override
  Future<BookPage<Variant>> chapters(int novel, int page) async =>
      BookPage({'data': variants, 'more': false}, Variant.from);
  @override
  Future<Chapter> read(Variant variant, CancelToken cancel) async {
    attempts.add(variant.id);
    if (!online) throw const ApiProblem('ارتباط قطع شده است.');
    final choices = variants.map(Variant.from);
    return Chapter(
      variant,
      1,
      'متن فصل ${variant.id}',
      before: choices.where((v) => v.number == variant.number - 1).toList(),
      after: choices.where((v) => v.number == variant.number + 1).toList(),
    );
  }
}

class MemoryStore implements LocalStore {
  final bookmarks = <String, Map<String, Object?>>{};
  @override
  Future<Map<String, Object?>?> bookmark(String owner, int novel) async =>
      bookmarks['$owner/$novel'];
  @override
  Future<void> setBookmark(
    String owner,
    int novel,
    bool active,
    int? group, {
    bool local = true,
  }) async {
    bookmarks['$owner/$novel'] = {
      'active': active ? 1 : 0,
      'group_id': group,
      'dirty': local ? 1 : 0,
    };
  }

  final positions = <int, Mark>{};
  int? latest;
  @override
  Future<int?> last(String owner, int novel) async => latest;
  @override
  Future<Set<int>> openedOnDevice(String owner, List<int> ids) async =>
      positions.keys.where(ids.contains).toSet();
  @override
  Future<void> recordOpen(
    String owner,
    int novel,
    int translation,
    int revision, {
    Mark? resolved,
  }) async {
    latest = translation;
    positions[translation] = Mark(revision, 0, 0, true);
  }

  @override
  Future<Mark?> read(String owner, int translation) async =>
      positions[translation];
  @override
  Future<void> save(String owner, int translation, Mark mark) async {
    positions[translation] = mark;
  }

  @override
  Future<void> setPreferences(
    String owner,
    double font,
    double spacing,
  ) async {}
  @override
  Future<({double font, double spacing})> preferences(String owner) async =>
      (font: 20.0, spacing: 1.9);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('cleartext access is limited to local debug endpoints', () {
    for (final value in [
      '',
      'http://example.com',
      'https://reader:secret@example.com',
      'https://example.com/?q=1',
    ]) {
      expect(() => apiOrigin(value, debug: true), throwsA(isA<ApiProblem>()));
    }
    expect(apiOrigin('http://10.0.2.2:8000', debug: true).port, 8000);
    expect(
      () => apiOrigin('http://127.0.0.1:8000', debug: false),
      throwsA(isA<ApiProblem>()),
    );
    expect(apiOrigin('https://example.com', debug: false).scheme, 'https');
  });

  testWidgets(
    'a guest can search and keep a per-series translator without signing in or bookmarking',
    (t) async {
      final api = PreviewApi()
        ..variants = [
          variant(1),
          {
            ...variant(1),
            'id': 7,
            'group_id': 2,
            'group': 'باران',
            'title': 'گزینه دوم',
          },
        ];
      addTearDown(api.close);
      api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            expect(r.path, 'novels/1/groups');
            h.resolve(
              Response(
                requestOptions: r,
                data: {
                  'data': [
                    {'id': 2, 'name': 'باران', 'follows_count': 2},
                  ],
                  'more': false,
                },
              ),
            );
          },
        ),
      );
      final store = MemoryStore(), session = Session(api.origin)..api = api;
      Widget home() => ProviderScope(
        overrides: [
          sessionProvider.overrideWithValue(session),
          storeProvider.overrideWithValue(store),
        ],
        child: MaterialApp(
          theme: readerTheme(),
          locale: const Locale('fa'),
          supportedLocales: const [Locale('fa')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: DetailScreen(novel: demoNovel),
        ),
      );
      t.view.physicalSize = const Size(800, 1500);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(home());
      await t.pumpAndSettle();
      await t.tap(find.text('مترجم'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'بار');
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey(2)));
      await t.pumpAndSettle();
      expect(session.id, isNull);
      expect(store.bookmarks.values.single, {
        'active': 0,
        'group_id': 2,
        'dirty': 0,
      });
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(home());
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(find.text('گزینه دوم')).dy,
        lessThan(t.getTopLeft(find.text('ترجمه 1')).dy),
      );
    },
  );

  testWidgets('only free and owned translations offer comments', (
    tester,
  ) async {
    final api = PreviewApi()
      ..variants = [
        variant(1),
        {...variant(2), 'price': 5},
        {...variant(3), 'price': 5, 'owned': true},
      ];
    addTearDown(api.close);
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWithValue(Session(api.origin)..api = api),
          storeProvider.overrideWithValue(MemoryStore()),
        ],
        child: MaterialApp(
          theme: readerTheme(),
          locale: const Locale('fa'),
          supportedLocales: const [Locale('fa')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: DetailScreen(novel: demoNovel),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final (label, allowed) in [
      ('ترجمه 1', true),
      ('ترجمه 2', false),
      ('ترجمه 3', true),
    ]) {
      await tester.scrollUntilVisible(find.text(label), 180);
      final row = find.byKey(ValueKey(int.parse(label.split(' ').last)));
      expect(
        find.descendant(of: row, matching: find.text('کامنت ها')),
        allowed ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets(
    'a failed switch preserves the active chapter, and reopening requires a fresh fetch',
    (tester) async {
      final api = PreviewApi(), store = MemoryStore();
      final session = Session(api.origin)..api = api;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWithValue(session),
            storeProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            theme: readerTheme(),
            locale: const Locale('fa'),
            supportedLocales: const [Locale('fa')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: DetailScreen(novel: demoNovel),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ترجمه 1'));
      await tester.pumpAndSettle();
      expect(find.text('متن فصل 1'), findsOneWidget);
      expect(store.latest, 1);
      expect(store.positions[1]?.complete, true);
      expect(find.text('این فصل را خواندم'), findsNothing);
      expect(find.text('کامنت ها'), findsOneWidget);
      tester.view.viewPadding = const FakeViewPadding(bottom: 48);
      tester.view.padding = const FakeViewPadding(bottom: 48);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      await tester.tap(find.byTooltip('تنظیمات خواندن'));
      await tester.pumpAndSettle();
      final logicalHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(
        tester.getBottomLeft(find.widgetWithText(FilledButton, 'ذخیره')).dy,
        lessThanOrEqualTo(logicalHeight - 48 / tester.view.devicePixelRatio),
      );
      await tester.tap(find.text('ذخیره'));
      await tester.pumpAndSettle();
      api.online = false;
      await tester.tap(find.byTooltip('فصل بعد'));
      await tester.pumpAndSettle();
      expect(find.text('متن فصل 1'), findsOneWidget);
      expect(api.attempts, [1, 2]);
      expect(store.latest, 1);
      expect(store.positions.containsKey(2), false);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      api.online = true;
      await tester.tap(find.byTooltip('فصل بعد'));
      await tester.pumpAndSettle();
      expect(find.text('متن فصل 2'), findsOneWidget);
      expect(find.text('متن فصل 1'), findsNothing);
      expect(store.latest, 2);
      expect(store.positions[2]?.furthest, 0);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(store.positions[2]?.complete, true);
      api.online = false;
      await tester.scrollUntilVisible(
        find.text('ترجمه 2'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ترجمه 2'));
      await tester.pumpAndSettle();
      expect(find.text('متن فصل 2'), findsNothing);
      expect(api.attempts, [1, 2, 2, 2]);
    },
  );
}
