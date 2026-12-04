import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';

enum ReaderPalette {
  dark('تیره', Color(0xFFAD9AE2), Color(0xFF14121B), Brightness.dark),
  light('روشن', Color(0xFF65558F), Color(0xFFFBF9FC), Brightness.light),
  navy('سرمه‌ای', Color(0xFF7DB9EA), Color(0xFF0C1A2B), Brightness.dark),
  purple('بنفش', Color(0xFFD59CF0), Color(0xFF25132F), Brightness.dark);

  const ReaderPalette(this.label, this.seed, this.surface, this.brightness);
  final String label;
  final Color seed, surface;
  final Brightness brightness;
}

final paletteProvider = FutureProvider<ReaderPalette>((ref) async {
  final name = await ref.watch(storeProvider).palette();
  return ReaderPalette.values.where((p) => p.name == name).firstOrNull ??
      ReaderPalette.dark;
});

ThemeData readerTheme([ReaderPalette palette = ReaderPalette.dark]) {
  final surface = palette.surface;
  final colors = ColorScheme.fromSeed(
    seedColor: palette.seed,
    brightness: palette.brightness,
    surface: surface,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    fontFamily: 'Vazirmatn',
    scaffoldBackgroundColor: surface,
    appBarTheme: AppBarTheme(backgroundColor: surface, centerTitle: false),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('تنظیمات')),
    body: SafeArea(child: ListView(children: const [AppearanceTile()])),
  );
}

class AppearanceTile extends ConsumerWidget {
  const AppearanceTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(paletteProvider).value ?? ReaderPalette.dark;
    return ListTile(
      leading: const Icon(Icons.palette_outlined),
      title: const Text('پوستهٔ برنامه'),
      subtitle: Text(current.label),
      onTap: () async {
        final selected = await showModalBottomSheet<ReaderPalette>(
          context: context,
          showDragHandle: true,
          builder: (sheet) => SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final p in ReaderPalette.values)
                    ListTile(
                      leading: CircleAvatar(
                        backgroundColor: p.surface,
                        child: Icon(Icons.palette_outlined, color: p.seed),
                      ),
                      title: Text(p.label),
                      selected: p == current,
                      trailing: p == current ? const Icon(Icons.check) : null,
                      onTap: () => Navigator.pop(sheet, p),
                    ),
                ],
              ),
            ),
          ),
        );
        if (selected == null || selected == current || !context.mounted) return;
        try {
          await ref.read(storeProvider).setPalette(selected.name);
          if (context.mounted) ref.invalidate(paletteProvider);
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('ذخیرهٔ پوسته انجام نشد. دوباره تلاش کنید.'),
              ),
            );
          }
        }
      },
    );
  }
}
