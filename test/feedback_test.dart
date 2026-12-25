import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noviman/api.dart';
import 'package:noviman/catalog.dart';
import 'package:noviman/account_form.dart';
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
  test('ASCII usernames and new password composition agree with Go', () {
    for (final s in ['Abc_123', 'User', 'a1b']) {
      expect(validUsername(s), isTrue);
    }
    for (final s in ['aa', 'no space', 'نام', 'aKb', 'abc۱', 'a' * 31]) {
      expect(validUsername(s), isFalse);
    }
    for (final s in ['Aa1234567!', 'Bb#'.padRight(128, '0'), 'Password@9']) {
      expect(validNewPassword(s), isTrue);
    }
    for (final s in [
      'onlylower1!',
      'ONLYUPPER1!',
      'NoDigitsHere@',
      'MissingSymbol1',
      'Aa123456!',
      'Aa1234567!ی',
      'A1234b! 6789',
      'Aa123456!۱',
      'A!a'.padRight(129, '0'),
    ]) {
      expect(validNewPassword(s), isFalse);
    }
  });

  testWidgets(
    'the report composer addresses only the chosen series or comment',
    (tester) async {
      final session = Session(Uri.parse('https://test.invalid'))..id = 43;
      addTearDown(session.api.close);
      final requests = <String>[];
      session.api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options.path);
            expect(options.data, {'reason': 'بررسی محتوا'});
            handler.resolve(
              Response<void>(requestOptions: options, statusCode: 204),
            );
          },
        ),
      );
      await tester.pumpWidget(
        app(
          Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  for (final series in [true, false])
                    TextButton(
                      onPressed: () =>
                          reportContent(context, session, 15, series: series),
                      child: Text(series ? 'series' : 'comment'),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      for (final target in ['series', 'comment']) {
        await tester.tap(find.text(target));
        await tester.pumpAndSettle();
        expect(find.text('دلیل گزارش'), findsOneWidget);
        expect(find.text('انتخاب تصویر'), findsNothing);
        await tester.enterText(find.byType(TextField), 'بررسی محتوا');
        await tester.tap(find.text('ارسال'));
        await tester.pumpAndSettle();
        expect(find.byType(ComposeDialog), findsNothing);
      }
      expect(requests, ['novels/15/report', 'comments/15/report']);
    },
  );

  testWidgets(
    'a confirmed ticket opens its thread, survives a stale list, and reopens from the server',
    (tester) async {
      final session = Session(Uri.parse('https://test.invalid'))..id = 7;
      addTearDown(session.api.close);
      var created = false, stale = false, listReads = 0;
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
              expect(request.data['subject'], 'پیگیری');
              expect(request.data['body'], 'متن تیکت');
              expect(request.data['operation'], isNotEmpty);
              created = true;
              stale = true;
              data = row;
            } else if (request.path == 'tickets/42') {
              data = {
                'data': [
                  {'author': 'reader', 'body': 'متن تیکت'},
                ],
                'more': false,
              };
            } else {
              listReads++;
              data = {
                'data': [if (created && !stale) row],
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
      expect(find.text('متن تیکت'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(listReads, greaterThan(1));
      expect(find.text('NV-42 · باز'), findsOneWidget);
      stale = false;
      await tester.tap(find.byTooltip('به‌روزرسانی'));
      await tester.pumpAndSettle();
      expect(find.text('پیگیری'), findsOneWidget);
      await tester.tap(find.text('پیگیری'));
      await tester.pumpAndSettle();
      expect(find.text('متن تیکت'), findsOneWidget);
    },
  );

  testWidgets(
    'credentials errors stay beside the password, settings stays out of sign-in',
    (tester) async {
      final session = Session(Uri.parse('https://test.invalid'));
      addTearDown(session.api.close);
      session.api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            h.reject(
              DioException.badResponse(
                statusCode: 401,
                requestOptions: r,
                response: Response(requestOptions: r, statusCode: 401),
              ),
            );
          },
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionProvider.overrideWithValue(session)],
          child: app(const AccountScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('پوستهٔ برنامه'), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'reader');
      await tester.enterText(find.byType(TextField).last, 'incorrect');
      expect(
        tester.widget<TextField>(find.byType(TextField).last).obscureText,
        isTrue,
      );
      await tester.tap(find.byTooltip('نمایش رمز عبور'));
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField).last).obscureText,
        isFalse,
      );
      await tester.tap(find.byTooltip('پنهان کردن رمز عبور'));
      await tester.pump();
      await tester.showKeyboard(find.byType(TextField).last);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final error = find.text(
        'نام کاربری یا رمز عبور اشتباه است. دوباره تلاش کنید.',
      );
      expect(error, findsOneWidget);
      expect(
        tester.getBottomLeft(error).dy,
        lessThan(
          tester.getTopLeft(find.widgetWithText(FilledButton, 'ورود')).dy,
        ),
      );
    },
  );

  testWidgets(
    'email change requires the account password and sends one update',
    (tester) async {
      final session = Session(Uri.parse('https://test.invalid'))..id = 7;
      addTearDown(session.api.close);
      var updates = 0;
      session.api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            expect(request.method, 'PUT');
            expect(request.path, 'account');
            expect(request.data, {
              'action': 'email',
              'email': 'new@example.test',
              'current_password': 'UserPass!1',
            });
            updates++;
            handler.resolve(
              Response<void>(requestOptions: request, statusCode: 204),
            );
          },
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionProvider.overrideWithValue(session)],
          child: app(const AccountForm(AccountAction.email)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ایمیل جدید'), findsOneWidget);
      expect(find.text('رمز عبور فعلی'), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField).first,
        'new@example.test',
      );
      await tester.enterText(find.byType(TextFormField).last, 'UserPass!1');
      await tester.tap(find.text('ثبت'));
      await tester.pumpAndSettle();
      expect(updates, 1);
    },
  );

  testWidgets(
    'sign out elsewhere confirms password and keeps the local account',
    (tester) async {
      final session = Session(Uri.parse('https://test.invalid'))..id = 7;
      addTearDown(session.api.close);
      var requests = 0;
      session.api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests++;
            expect(request.method, 'PUT');
            expect(request.path, 'account');
            expect(request.data, {
              'action': 'revoke_others',
              'current_password': 'UserPass!1',
            });
            handler.resolve(
              Response<void>(requestOptions: request, statusCode: 204),
            );
          },
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionProvider.overrideWithValue(session)],
          child: app(const AccountForm(AccountAction.revokeOthers)),
        ),
      );
      await tester.pumpAndSettle();
      final submit = find.widgetWithText(FilledButton, signOutOthers);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(requests, 0);
      expect(find.text('این فیلد الزامی است.'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), 'UserPass!1');
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(session.id, 7);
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
              locale: const Locale('fa'),
              supportedLocales: const [Locale('fa')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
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
        (w) =>
            w is InkWell &&
            [
              'filter-sort',
              'filter-group',
              'filter-status',
            ].any((k) => w.key == ValueKey(k)),
      );
      expect(fields, findsNWidgets(3));
      for (var i = 1; i < 3; i++) {
        expect(
          tester.getTopLeft(fields.at(i)).dy -
              tester.getBottomLeft(fields.at(i - 1)).dy,
          greaterThanOrEqualTo(16),
        );
      }
      for (final pair in ['ترتیب', 'وضعیت', 'گروه مترجم'].indexed) {
        expect(
          tester.getBottomLeft(find.text(pair.$2)).dy,
          lessThan(tester.getTopLeft(fields.at(pair.$1)).dy),
        );
      }
      await tester.tap(fields.first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('sort-option-rating')),
      );
      await tester.tap(find.byKey(const ValueKey('sort-option-rating')));
      await tester.pumpAndSettle();
      await tester.tap(fields.first);
      await tester.pumpAndSettle();
      final all = find.byKey(const ValueKey('sort-option-'));
      expect(
        tester.getTopLeft(all).dy,
        closeTo(tester.getBottomLeft(fields.first).dy + 4, 1),
      );
      await tester.tap(all);
      await tester.pumpAndSettle();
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
