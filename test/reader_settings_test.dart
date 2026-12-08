import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noviman/api.dart';
import 'package:noviman/appearance.dart';
import 'package:noviman/group_preferences.dart';
import 'package:noviman/local_store.dart';
import 'package:noviman/reactions.dart';
import 'package:noviman/reader_controls.dart';
import 'package:noviman/session.dart';
import 'package:noviman/wallet_unlock.dart';

Widget app(Widget home) => MaterialApp(
  theme: readerTheme(),
  locale: const Locale('fa'),
  supportedLocales: const [Locale('fa')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: Scaffold(body: home),
);

class ThemeStore implements LocalStore {
  @override
  Future<String?> palette() async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'Persian settings provide ranked groups and retain account switches',
    (t) async {
      final store = ThemeStore(),
          session = Session(Uri.parse('https://test.invalid'))..id = 7;
      addTearDown(session.api.close);
      final settings = <String, bool>{
        'auto_unlock': false,
        'chapter_alerts': true,
        'status_alerts': true,
        'group_alerts': true,
      };
      session.api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            if (r.method == 'PUT') {
              settings[r.data['key']] = r.data['value'];
            }
            h.resolve(
              Response(
                requestOptions: r,
                data: Map<String, dynamic>.of(settings),
              ),
            );
          },
        ),
      );
      Widget home() => ProviderScope(
        overrides: [
          storeProvider.overrideWithValue(store),
          sessionProvider.overrideWithValue(session),
        ],
        child: app(const SettingsPage()),
      );
      await t.pumpWidget(home());
      await t.pumpAndSettle();
      expect(find.text('زبان'), findsNothing);
      expect(find.text('اولویت گروه‌های ترجمه'), findsOneWidget);
      expect(
        Directionality.of(t.element(find.text('تنظیمات'))),
        TextDirection.rtl,
      );
      await t.tap(find.byKey(const ValueKey('auto_unlock')));
      await t.pumpAndSettle();
      expect(settings['auto_unlock'], isTrue);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(home());
      await t.pumpAndSettle();
      expect(find.text('تنظیمات'), findsOneWidget);
      expect(
        t
            .widget<SwitchListTile>(find.byKey(const ValueKey('auto_unlock')))
            .value,
        isTrue,
      );
    },
  );

  testWidgets(
    'reader footer keeps comments physically left and exposes the next lock in Persian',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(
        app(
          ReaderControls(
            comments: () {},
            previous: () {},
            next: () {},
            nextLocked: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      final left = t.getCenter(find.text('کامنت ها')).dx;
      expect(left, lessThan(t.getCenter(find.text('بعدی')).dx));
      expect(left, lessThan(t.getCenter(find.text('قبلی')).dx));
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    },
  );

  testWidgets('reactions restore the viewer selection, switch and clear', (
    t,
  ) async {
    String? mine = 'like';
    const emoji = {'like': '👍', 'love': '❤️'};
    Json summary() => {
      'my_reaction': mine,
      'reactions': {if (mine != null) mine!: 1},
    };
    Widget widget() => app(
      ReactionBar(
        emoji: emoji,
        summary: summary(),
        onChange: (key) async {
          mine = key.isEmpty ? null : key;
          return summary();
        },
      ),
    );
    await t.pumpWidget(widget());
    await t.pumpAndSettle();
    expect(find.text('پسندیدم · ۱'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('reaction-love')));
    await t.pumpAndSettle();
    expect(mine, 'love');
    expect(find.text('عالی · ۱'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(widget());
    expect(find.byIcon(Icons.check), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('reaction-love')));
    await t.pumpAndSettle();
    expect(mine, isNull);
    expect(find.byIcon(Icons.check), findsNothing);
  });

  testWidgets(
    'paid confirmation precedes insufficient funds even for automatic Next',
    (t) async {
      final session = Session(Uri.parse('https://test.invalid'))..id = 7;
      addTearDown(session.api.close);
      final item = Variant.from({
        'id': 15,
        'number': 5,
        'group_id': 2,
        'group': 'Test group',
        'title': 'Test chapter',
        'price': 4,
        'owned': false,
      });
      bool auto = false;
      int funds = 0;
      final requests = <Json>[];
      session.api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            final result = <String, dynamic>{
              'translation': 15,
              'price': 4,
              'balance': funds,
              'owned': false,
              'auto_unlock': auto,
            };
            if (r.method == 'POST') {
              requests.add(Map<String, dynamic>.from(r.data as Map));
              result['state'] = funds < 4 ? 'insufficient' : 'completed';
            }
            h.resolve(Response(requestOptions: r, data: result));
          },
        ),
      );
      String? error;
      Variant? got;
      Future<void> show(int? source) async {
        await t.pumpWidget(
          app(
            Builder(
              builder: (ctx) => TextButton(
                onPressed: () async {
                  try {
                    got = await unlockTranslation(
                      ctx,
                      session,
                      item,
                      CancelToken(),
                      nextFrom: source,
                    );
                  } on ApiProblem catch (e) {
                    error = e.message;
                  }
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await t.tap(find.text('Open'));
        await t.pumpAndSettle();
      }

      await show(14);
      expect(find.textContaining('موجودی: ۰ سکه'), findsOneWidget);
      expect(error, isNull);
      expect(requests, isEmpty);
      await t.tap(find.text('انصراف'));
      await t.pumpAndSettle();
      expect(requests, isEmpty);
      auto = true;
      await show(14);
      expect(find.text('این فصل پولی است'), findsOneWidget);
      await t.tap(find.text('خرید با سکه'));
      await t.pumpAndSettle();
      expect(requests.single['automatic'], false);
      expect(error, contains('کافی نیست'));
      funds = 20;
      await show(null);
      await t.tap(find.text('انصراف'));
      await t.pumpAndSettle();
      expect(requests, hasLength(1));
      await show(14);
      expect(requests.last['automatic'], true);
      expect(requests.last['from_translation'], 14);
      expect(got?.owned, true);
    },
  );
  testWidgets(
    'groups can be searched, added, moved and saved as a ranked account list',
    (t) async {
      final api = Api(Uri.parse('https://test.invalid'));
      addTearDown(api.close);
      final calls = <Json>[];
      String? query;
      api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            Object result;
            if (r.path == 'groups') {
              query = r.queryParameters['q'] as String?;
              result = {
                'data': [
                  {'id': 2, 'name': 'باران', 'follows_count': 8},
                ],
                'more': false,
              };
            } else if (r.method == 'PUT') {
              calls.add(Map<String, dynamic>.from(r.data as Map));
              result = {'data': []};
            } else {
              result = {
                'data': [
                  {'id': 1, 'name': 'ماه'},
                ],
              };
            }
            h.resolve(Response(requestOptions: r, data: result));
          },
        ),
      );
      await t.pumpWidget(app(RankedGroupsScreen(api: api)));
      await t.pumpAndSettle();
      await t.tap(find.text('افزودن گروه'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'بار');
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(query, 'بار');
      await t.tap(find.text('باران'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('اولویت بالاتر').last);
      await t.pumpAndSettle();
      expect(find.text('۱ · باران'), findsOneWidget);
      await t.tap(find.text('ذخیره'));
      await t.pumpAndSettle();
      expect(calls.single['ids'], [2, 1]);
      expect(calls.single['previous'], [1]);
    },
  );
}
