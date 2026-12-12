import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'group_preferences.dart';
import 'api.dart';

import 'design.dart';
export 'design.dart' show ReaderPalette, readerTheme;

final paletteProvider = FutureProvider<ReaderPalette>((ref) async {
  final name = await ref.watch(storeProvider).palette();
  return ReaderPalette.values.where((p) => p.name == name).firstOrNull ??
      ReaderPalette.dark;
});

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text('تنظیمات')),
    body: SafeArea(
      child: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Card(child: AppearanceTile()),
          ),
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
      leading: Icon(Icons.palette_outlined, color: current.seed),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final color in [current.seed, current.detail, current.ink])
            Padding(
              padding: const EdgeInsets.all(2),
              child: CircleAvatar(radius: 7, backgroundColor: color),
            ),
          const Icon(Icons.chevron_right),
        ],
      ),
      title: Text('پوستهٔ برنامه'),
      subtitle: Text(current.label),
      onTap: () async {
        final selected = await showModalBottomSheet<ReaderPalette>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (sheet) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SectionTitle('انتخاب پوسته'),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, bounds) {
                      final columns = bounds.maxWidth >= 630
                          ? 3
                          : bounds.maxWidth >= 284
                          ? 2
                          : 1;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final p in ReaderPalette.values)
                            SizedBox(
                              width:
                                  (bounds.maxWidth - (columns - 1) * 12) /
                                  columns,
                              child: Semantics(
                                selected: p == current,
                                button: true,
                                child: Material(
                                  color: p.surface,
                                  clipBehavior: Clip.antiAlias,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    side: BorderSide(
                                      color: p == current ? p.seed : p.line,
                                      width: p == current ? 2 : 1,
                                    ),
                                  ),
                                  child: InkWell(
                                    onTap: () => Navigator.pop(sheet, p),
                                    child: Padding(
                                      padding: const EdgeInsets.all(13),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Row(
                                            children: [
                                              Icon(
                                                Icons.auto_stories_outlined,
                                                color: p.seed,
                                              ),
                                              const Spacer(),
                                              if (p == current)
                                                Icon(
                                                  Icons.check_circle,
                                                  color: p.seed,
                                                )
                                              else
                                                Icon(
                                                  p.lightMode
                                                      ? Icons.wb_sunny_outlined
                                                      : Icons
                                                            .nightlight_outlined,
                                                  color: p.detail,
                                                  size: 18,
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            p.label,
                                            style: TextStyle(
                                              color: p.ink,
                                              fontWeight: FontWeight.w700,
                                              fontSize: 16,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Row(
                                            children: [
                                              for (final color in [
                                                p.seed,
                                                p.detail,
                                                p.muted,
                                                p.line,
                                              ])
                                                Expanded(
                                                  child: Container(
                                                    height: 6,
                                                    color: color,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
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
