import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noviman/api.dart';
import 'package:noviman/appearance.dart';
import 'package:noviman/local_store.dart';
import 'package:noviman/reactions.dart';
import 'package:noviman/reader_controls.dart';
import 'package:noviman/session.dart';
import 'package:noviman/wallet_unlock.dart';

Widget app(Widget home, [String lang = 'en']) => MaterialApp(
  theme: readerTheme(),
  locale: Locale(lang),
  supportedLocales: const [Locale('en'), Locale('fa')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  home: Scaffold(body: home),
);

class LanguageStore implements LocalStore {
  String value = 'fa';
  @override
  Future<String> language() async => value;
  @override
  Future<void> setLanguage(String language) async {
    value = language;
  }

  @override
  Future<String?> palette() async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'a language choice persists and changes direction and account settings',
    (t) async {
      final store = LanguageStore(),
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
        child: Consumer(
          builder: (context, ref, _) => app(
            const SettingsPage(),
            ref.watch(languageProvider).value?.languageCode ?? 'fa',
          ),
        ),
      );
      await t.pumpWidget(home());
      await t.pumpAndSettle();
      await t.tap(find.text('زبان'));
      await t.pumpAndSettle();
      await t.tap(find.text('English'));
      await t.pumpAndSettle();
      expect(store.value, 'en');
      expect(find.text('Settings'), findsOneWidget);
      expect(
        Directionality.of(t.element(find.text('Language'))),
        TextDirection.ltr,
      );
      await t.tap(find.byKey(const ValueKey('auto_unlock')));
      await t.pumpAndSettle();
      expect(settings['auto_unlock'], isTrue);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(home());
      await t.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(
        t
            .widget<SwitchListTile>(find.byKey(const ValueKey('auto_unlock')))
            .value,
        isTrue,
      );
    },
  );

  testWidgets(
    'reader footer keeps comments physically left and exposes the next lock in both languages',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      for (final pair in [
        ('fa', 'کامنت ها', 'بعدی', 'قبلی'),
        ('en', 'Comments', 'Next', 'Previous'),
      ]) {
        await t.pumpWidget(
          app(
            ReaderControls(
              comments: () {},
              previous: () {},
              next: () {},
              nextLocked: true,
            ),
            pair.$1,
          ),
        );
        await t.pumpAndSettle();
        expect(
          t.getCenter(find.text(pair.$2)).dx,
          lessThan(t.getCenter(find.text(pair.$3)).dx),
        );
        expect(
          t.getCenter(find.text(pair.$2)).dx,
          lessThan(t.getCenter(find.text(pair.$4)).dx),
        );
        expect(find.byIcon(Icons.lock_outline), findsOneWidget);
        expect(t.takeException(), isNull);
      }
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
    expect(find.text('Like · 1'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('reaction-love')));
    await t.pumpAndSettle();
    expect(mine, 'love');
    expect(find.text('Love · 1'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(widget());
    expect(find.byIcon(Icons.check), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('reaction-love')));
    await t.pumpAndSettle();
    expect(mine, isNull);
    expect(find.byIcon(Icons.check), findsNothing);
  });

  testWidgets(
    'spending requires a tap, handles cancellation, price changes and explicit Next',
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
      bool auto = false, reprice = false;
      final requests = <Json>[];
      session.api.client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            Json data = {
              'translation': 15,
              'price': 4,
              'balance': 20,
              'owned': false,
              'auto_unlock': auto,
            };
            if (r.method == 'POST') {
              requests.add(Map<String, dynamic>.from(r.data as Map));
              data = {
                ...data,
                'price': reprice || r.data['price'] == 6 ? 6 : 4,
                'state': reprice ? 'price_changed' : 'completed',
              };
              reprice = false;
            }
            h.resolve(Response(requestOptions: r, data: data));
          },
        ),
      );
      Variant? got;
      Future<void> show(int? source) async {
        await t.pumpWidget(
          app(
            Builder(
              builder: (ctx) => TextButton(
                onPressed: () async {
                  got = await unlockTranslation(
                    ctx,
                    session,
                    item,
                    CancelToken(),
                    nextFrom: source,
                  );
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
      expect(find.text('Spend coins'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(requests, isEmpty);
      auto = true;
      await show(null);
      expect(find.text('Spend coins'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(requests, isEmpty);
      reprice = true;
      await show(14);
      expect(requests.single['automatic'], true);
      expect(requests.single['from_translation'], 14);
      expect(find.textContaining('Price: 6 coins'), findsOneWidget);
      await t.tap(find.text('Spend coins'));
      await t.pumpAndSettle();
      expect(requests.last['automatic'], false);
      expect(requests.last['price'], 6);
      expect(requests.first['operation'], requests.last['operation']);
      expect(got?.owned, true);
    },
  );
}
