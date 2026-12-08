import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'group_preferences.dart';
import 'api.dart';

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

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text('تنظیمات')),
    body: SafeArea(
      child: ListView(
        children: [
          const AppearanceTile(),
          if (ref.watch(sessionProvider).id != null) ...[
            ListTile(
              leading: const Icon(Icons.groups_outlined),
              title: const Text('اولویت گروه‌های ترجمه'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      RankedGroupsScreen(api: ref.read(sessionProvider).api),
                ),
              ),
            ),
            ReaderSettings(key: ValueKey(ref.watch(sessionProvider).owner)),
          ],
        ],
      ),
    ),
  );
}

class AppearanceTile extends ConsumerWidget {
  const AppearanceTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(paletteProvider).value ?? ReaderPalette.dark;
    return ListTile(
      leading: const Icon(Icons.palette_outlined),
      title: Text('پوستهٔ برنامه'),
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
              SnackBar(
                content: Text('ذخیرهٔ پوسته انجام نشد. دوباره تلاش کنید.'),
              ),
            );
          }
        }
      },
    );
  }
}

class ReaderSettings extends ConsumerStatefulWidget {
  const ReaderSettings({super.key});
  @override
  ConsumerState<ReaderSettings> createState() => _ReaderSettingsState();
}

class _ReaderSettingsState extends ConsumerState<ReaderSettings> {
  Json? settings;
  bool busy = true;
  String? error;
  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh([String? key, bool? value]) async {
    final api = ref.read(sessionProvider).api;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      const path = 'account/reader-settings';
      final result = key == null
          ? await api.get(path)
          : (await api.client.put<Json>(
              path,
              data: {'key': key, 'value': value},
            )).data!;
      if (mounted) setState(() => settings = result);
    } catch (e) {
      if (mounted) setState(() => error = problem(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget toggle(String key, String title, [String? subtitle]) => SwitchListTile(
    key: ValueKey(key),
    value: settings![key] == true,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    onChanged: busy ? null : (v) => refresh(key, v),
  );
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(),
      if (busy && settings == null)
        const Center(child: CircularProgressIndicator()),
      if (error != null)
        ListTile(
          title: Text(error!),
          trailing: TextButton(
            onPressed: busy ? null : refresh,
            child: Text('تلاش دوباره'),
          ),
        ),
      if (settings != null) ...[
        toggle(
          'auto_unlock',
          'خرید خودکار فصل بعد',
          'با زدن «بعدی»، هزینهٔ ترجمه از سکه‌های کیف پول کم می‌شود.',
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(
            'اعلان‌های صندوق پیام',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        toggle('chapter_alerts', 'فصل جدید آثار نشان‌شده'),
        toggle('status_alerts', 'تغییر وضعیت آثار نشان‌شده'),
        toggle('group_alerts', 'اطلاعیه‌های گروه‌های دنبال‌شده'),
      ],
    ],
  );
}
