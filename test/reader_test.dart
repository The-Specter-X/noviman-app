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
  final attempts = <int>[];
  @override
  Future<BookPage<Variant>> chapters(int novel, int page) async => BookPage({
    'data': [variant(1), variant(2)],
    'more': false,
  }, Variant.from);
  @override
  Future<Chapter> read(Variant variant, CancelToken cancel) async {
    attempts.add(variant.id);
    if (!online) throw const ApiProblem('ارتباط قطع شده است.');
    return Chapter(variant, 1, 'متن فصل ${variant.id}');
  }
}

class MemoryStore implements LocalStore {
  final positions = <int, Mark>{};
  @override
  Future<Mark?> read(String owner, int translation) async =>
      positions[translation];
  @override
  Future<void> save(String owner, int translation, Mark mark) async {
    positions[translation] = mark;
  }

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
      api.online = false;
      await tester.tap(find.byTooltip('فصل بعد'));
      await tester.pumpAndSettle();
      expect(find.text('متن فصل 1'), findsOneWidget);
      expect(api.attempts, [1, 2]);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      api.online = true;
      await tester.tap(find.byTooltip('فصل بعد'));
      await tester.pumpAndSettle();
      expect(find.text('متن فصل 2'), findsOneWidget);
      expect(find.text('متن فصل 1'), findsNothing);
      await tester.tap(find.text('این فصل را خواندم'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(store.positions[2]?.complete, true);
      api.online = false;
      await tester.ensureVisible(find.text('ترجمه 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ترجمه 2'));
      await tester.pumpAndSettle();
      expect(find.text('متن فصل 2'), findsNothing);
      expect(api.attempts, [1, 2, 2, 2]);
    },
  );
}
