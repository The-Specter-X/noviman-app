import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'api.dart';
import 'catalog.dart';
import 'detail.dart';
import 'media.dart';
import 'sync.dart';
import 'session.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Bootstrap());
}

class Bootstrap extends StatefulWidget {
  const Bootstrap({super.key});
  @override
  State<Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<Bootstrap> {
  late Future<Session> loading = load();
  Future<Session> load() async {
    final session = Session(apiOrigin(configuredOrigin, debug: kDebugMode));
    await ComicSession.sweep();
    await session.restore();
    return session;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Session>(
    future: loading,
    builder: (context, snapshot) {
      if (snapshot.hasData) {
        final session = snapshot.requireData;
        return ProviderScope(
          overrides: [sessionProvider.overrideWithValue(session)],
          child: ListenableBuilder(
            listenable: session,
            builder: (context, _) => ForegroundSync(
              key: ValueKey(session.owner),
              child: ReaderApp(owner: session.owner),
            ),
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
                    () => setState(() => loading = load()),
                  )
                : const CircularProgressIndicator(),
          ),
        ),
      );
    },
  );
}

ThemeData readerTheme() {
  const surface = Color(0xFF14121B);
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xFFAD9AE2),
    brightness: Brightness.dark,
    surface: surface,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    fontFamily: 'Vazirmatn',
    scaffoldBackgroundColor: surface,
    appBarTheme: const AppBarTheme(
      backgroundColor: surface,
      centerTitle: false,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

class ReaderApp extends StatefulWidget {
  const ReaderApp({super.key, this.owner = 'guest'});
  final String owner;
  @override
  State<ReaderApp> createState() => _ReaderAppState();
}

class _ReaderAppState extends State<ReaderApp> {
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
    restorationScopeId: 'noviman-${widget.owner}',
    debugShowCheckedModeBanner: false,
    theme: readerTheme(),
    locale: const Locale('fa'),
    supportedLocales: const [Locale('fa')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
  );
}
