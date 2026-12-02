import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noviman/api.dart';
import 'package:noviman/appearance.dart';
import 'package:noviman/features.dart';
import 'package:noviman/filters.dart';
import 'package:noviman/local_store.dart';
import 'package:noviman/session.dart';

Widget app(Widget body) => MaterialApp(
  theme: readerTheme(),
  locale: const Locale('fa'),
  supportedLocales: const [Locale('fa')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: body,
);

class PaletteStore implements LocalStore {
  String? saved;
  @override
  Future<String?> palette() async => saved;
  @override
  Future<void> setPalette(String name) async {
    saved = name;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'a submitted ticket is visible even if refreshing fails, and reopens from the server',
    (tester) async {
      final session = Session(Uri.parse('https://test.invalid'))..id = 7;
      addTearDown(session.api.close);
      var created = false, failRefresh = false;
      final row = {
        'id': 42,
        'subject': 'پیگیری',
        'reference': 'NV-42',
        'status': 'باز',
      };
      session.api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            Object data;
            if (request.method == 'POST') {
              expect(request.headers['Prefer'], 'return=representation');
              expect(request.data, {'subject': 'پیگیری', 'body': 'متن تیکت'});
              created = true;
              failRefresh = true;
              data = row;
            } else if (failRefresh) {
              failRefresh = false;
              handler.reject(DioException(requestOptions: request));
              return;
            } else if (request.path == 'tickets/42') {
              data = {
                'data': [
                  {'author': 'reader', 'body': 'متن تیکت'},
                ],
                'more': false,
              };
            } else {
              data = {
                'data': [if (created) row],
                'more': false,
              };
            }
            handler.resolve(
              Response(
                requestOptions: request,
                data: data,
                statusCode: request.method == 'POST' ? 201 : 200,
              ),
            );
          },
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionProvider.overrideWithValue(session)],
          child: app(const FeaturePage('پشتیبانی', 'tickets')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('درخواست جدید'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'پیگیری');
      await tester.enterText(find.byType(TextField).last, 'متن تیکت');
      await tester.tap(find.text('ارسال'));
      await tester.pumpAndSettle();
      expect(find.text('پیگیری'), findsOneWidget);
      expect(find.text('NV-42 · باز'), findsOneWidget);
      await tester.tap(find.byTooltip('به‌روزرسانی'));
      await tester.pumpAndSettle();
      expect(find.text('پیگیری'), findsOneWidget);
      await tester.tap(find.text('پیگیری'));
      await tester.pumpAndSettle();
      expect(find.text('متن تیکت'), findsOneWidget);
    },
  );

  testWidgets('palette picker changes the global palette without an account', (
    tester,
  ) async {
    final store = PaletteStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [storeProvider.overrideWithValue(store)],
        child: Consumer(
          builder: (context, ref, _) {
            final palette =
                ref.watch(paletteProvider).value ?? ReaderPalette.dark;
            return MaterialApp(
              theme: readerTheme(palette),
              home: const Scaffold(body: AppearanceTile()),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final p in [
      ReaderPalette.light,
      ReaderPalette.navy,
      ReaderPalette.purple,
      ReaderPalette.dark,
    ]) {
      await tester.tap(find.text('پوستهٔ برنامه'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(p.label).last);
      await tester.pumpAndSettle();
      expect(store.saved, p.name);
      final theme = Theme.of(tester.element(find.byType(AppearanceTile)));
      expect(theme.brightness, p.brightness);
      expect(theme.scaffoldBackgroundColor, p.surface);
    }
  });

  testWidgets(
    'RTL filter labels and wrapped genres retain a gap while typing',
    (tester) async {
      tester.view.physicalSize = const Size(340, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = Api(Uri.parse('https://test.invalid'));
      addTearDown(api.close);
      api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) => h.resolve(
            Response(
              requestOptions: r,
              data: {
                'statuses': {'ongoing': 'در حال انتشار'},
                'groups': [
                  {'id': 1, 'name': 'ماه'},
                ],
                'genres': [
                  for (var i = 1; i <= 9; i++)
                    {'id': i, 'name': 'ژانر شماره $i'},
                ],
              },
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(Filters(api, {})));
      await tester.pumpAndSettle();
      final fields = find.byWidgetPredicate(
        (w) => w is DropdownButtonFormField<String>,
      );
      expect(fields, findsNWidgets(3));
      for (var i = 1; i < 3; i++) {
        expect(
          tester.getTopLeft(fields.at(i)).dy -
              tester.getBottomLeft(fields.at(i - 1)).dy,
          greaterThanOrEqualTo(16),
        );
      }
      final min = find.byType(TextField);
      final list = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(min, 160, scrollable: list);
      await tester.showKeyboard(min);
      await tester.enterText(min, '12');
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(min).dy -
            tester.getBottomLeft(find.byType(FilterChip).last).dy,
        greaterThanOrEqualTo(16),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
