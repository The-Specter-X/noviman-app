import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'api.dart';
import 'appearance.dart';

import 'catalog.dart';
import 'common_widgets.dart';
import 'detail.dart';
import 'comic_session.dart';
import 'cover_cache.dart';
import 'sync.dart';
import 'session.dart';
import 'local_store.dart';

export 'appearance.dart' show readerTheme;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Bootstrap());
}

class Bootstrap extends StatefulWidget {
  const Bootstrap({super.key});
  @override
  State<Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<Bootstrap> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didHaveMemoryPressure() => CoverCache.clearMemory();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  final store = LocalStore();
  late Future<Session> loading = load();
  Future<Session> load() async {
    final session = Session(apiOrigin(configuredOrigin, debug: kDebugMode));
    await ComicSession.sweep();
    await session.restore(store);
    return session;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Session>(
    future: loading,
    builder: (context, snapshot) {
      if (snapshot.hasData) {
        final session = snapshot.requireData;
        return ProviderScope(
          overrides: [
            sessionProvider.overrideWithValue(session),
            storeProvider.overrideWithValue(store),
          ],
          child: ListenableBuilder(
            listenable: session,
            builder: (context, _) =>
                ReaderApp(key: ValueKey(session.owner), owner: session.owner),
          ),
        );
      }
      return MaterialApp(
        theme: readerTheme(),
        locale: const Locale('fa'),
        supportedLocales: const [Locale('fa')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: Center(
            child: snapshot.hasError
                ? Notice(
                    problem(snapshot.error),
                    () => setState(() {
                      loading = load();
                    }),
                  )
                : const CircularProgressIndicator(),
          ),
        ),
      );
    },
  );
}

class ReaderApp extends ConsumerStatefulWidget {
  const ReaderApp({super.key, this.owner = 'guest'});
  final String owner;
  @override
  ConsumerState<ReaderApp> createState() => _ReaderAppState();
}

class _ReaderAppState extends ConsumerState<ReaderApp> {
  late final routes = GoRouter(
    restorationScopeId: 'navigation-${widget.owner}',
    routes: [
      GoRoute(path: '/', builder: (_, _) => const CatalogScreen()),
      GoRoute(path: '/account', builder: (_, _) => const AccountScreen()),
      GoRoute(
        path: '/novels/:id',
        builder: (_, s) {
          final novel = s.extra;
          if (novel is Novel) return DetailScreen(novel: novel);
          final id = int.tryParse(s.pathParameters['id'] ?? '');
          if (id == null) return const CatalogScreen();
          return RestoredDetail(id: id);
        },
      ),
    ],
  );
  @override
  void dispose() {
    routes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'نویمَن',
    routerConfig: routes,
    builder: (_, child) => ForegroundSync(child: child!),
    restorationScopeId: 'noviman-${widget.owner}',
    debugShowCheckedModeBanner: false,
    theme: readerTheme(ref.watch(paletteProvider).value ?? ReaderPalette.dark),
    locale: const Locale('fa'),
    supportedLocales: const [Locale('fa')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
  );
}
