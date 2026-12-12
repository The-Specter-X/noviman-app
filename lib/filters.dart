import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'ui_text.dart';
import 'field_label.dart';
import 'common_widgets.dart';

class Filters extends StatefulWidget {
  const Filters(this.api, this.current, {super.key});
  final Api api;
  final Json current;
  @override
  State<Filters> createState() => _FiltersState();
}

class _FiltersState extends State<Filters> {
  late final Json values = Map.of(widget.current);
  late Future<Json> options = widget.api.get('filters');
  String? minError;
  late final min = TextEditingController(text: values['min']?.toString() ?? '');
  @override
  void dispose() {
    min.dispose();
    super.dispose();
  }

  Widget choice(String key, String name, Map<dynamic, dynamic> options) {
    final selected = values[key]?.toString() ?? '';
    final entries = {
      '': 'همه',
      for (final entry in options.entries)
        entry.key.toString(): entry.value.toString(),
    };

    return FieldLabel(
      name,
      child: Builder(
        builder: (anchor) => InkWell(
          key: ValueKey('filter-$key'),
          borderRadius: BorderRadius.circular(16),
          onTap: () async {
            FocusManager.instance.primaryFocus?.unfocus();
            final view = MediaQuery.of(anchor);
            Rect bounds() {
              final box = anchor.findRenderObject()! as RenderBox;
              return box.localToGlobal(Offset.zero) & box.size;
            }

            if (view.size.height - view.padding.bottom - bounds().bottom <
                    220 ||
                view.viewInsets.bottom > 0) {
              await Scrollable.ensureVisible(
                anchor,
                alignment: 0.14,
                duration: const Duration(milliseconds: 180),
              );
              if (!anchor.mounted || !mounted) return;
            }
            final field = bounds();
            final chosen = await showGeneralDialog<String>(
              context: anchor,
              barrierDismissible: true,
              barrierLabel: MaterialLocalizations.of(anchor)
                  .modalBarrierDismissLabel,
              barrierColor: Colors.transparent,
              transitionDuration: const Duration(milliseconds: 100),
              pageBuilder: (overlay, _, _) {
                final media = MediaQuery.of(overlay);
                // Keep the first option under the field whenever it fits.
                // With a landscape keyboard, slide the menu into the safe
                // area instead of rendering a zero-height list.
                final bottom =
                    media.size.height -
                    media.padding.bottom -
                    media.viewInsets.bottom -
                    4;
                final minTop = media.padding.top + 4;
                final top = (field.bottom + 4).clamp(
                  minTop,
                  (bottom - 144).clamp(minTop, double.infinity),
                );
                final height = (bottom - top).clamp(0.0, 288.0);
                return Stack(
                  children: [
                    Positioned(
                      top: top,
                      left: field.left,
                      width: field.width,
                      child: Material(
                        elevation: 6,
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: height),
                          child: ListView(
                            padding: EdgeInsets.zero,
                            primary: false,
                            shrinkWrap: true,
                            children: [
                              for (final entry in entries.entries)
                                ListTile(
                                  key: ValueKey('$key-option-${entry.key}'),
                                  selected: entry.key == selected,
                                  title: Text(entry.value),
                                  trailing: entry.key == selected
                                      ? const Icon(Icons.check)
                                      : null,
                                  onTap: () =>
                                      Navigator.pop(overlay, entry.key),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
            if (chosen == null || !mounted) return;
            setState(() {
              if (chosen.isEmpty) {
                values.remove(key);
              } else {
                values[key] = chosen;
              }
            });
          },
          child: InputDecorator(
            decoration: const InputDecoration(),
            child: Row(
              children: [
                Expanded(child: Text(entries[selected] ?? entries['']!)),
                const Icon(Icons.arrow_drop_down),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('فیلتر و ترتیب')),
    body: SafeArea(
      child: FutureBuilder(
        future: options,
        builder: (context, snap) {
          if (snap.hasError) {
            return Notice(
              problem(snap.error),
              () => setState(() {
                options = widget.api.get('filters');
              }),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snap.requireData;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              choice('sort', 'ترتیب', {
                'updated': 'به‌روزشده',
                'newest': 'تازه‌ترین',
                'popular': 'محبوب',
                'rating': 'امتیاز',
                'alphabet': 'الفبا',
              }),
              const SizedBox(height: 20),
              choice('status', 'وضعیت', data['statuses']),
              const SizedBox(height: 20),
              choice('group', 'گروه مترجم', {
                for (final e in data['groups']) e['id']: e['name'],
              }),
              const SizedBox(height: 24),
              Text('ژانر', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in data['genres'])
                    FilterChip(
                      label: Text(g['name']),
                      selected: ((values['genre[]'] as List?) ?? []).contains(
                        g['id'],
                      ),
                      onSelected: (v) => setState(() {
                        final list = List<int>.of(
                          (values['genre[]'] as List?)?.cast<int>() ?? [],
                        );
                        if (v) {
                          list.add(g['id']);
                        } else {
                          list.remove(g['id']);
                        }
                        if (list.isEmpty) {
                          values.remove('genre[]');
                        } else {
                          values['genre[]'] = list;
                        }
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              FieldLabel(
                'حداقل تعداد فصل',
                child: TextField(
                  controller: min,
                  decoration: InputDecoration(errorText: minError),
                  onChanged: (_) {
                    if (minError != null) setState(() => minError = null);
                  },
                  keyboardType: TextInputType.number,
                ),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                title: Text('پنهان کردن نشان‌شده‌ها'),
                value: values['hide'] == '1',
                onChanged: (v) => setState(() {
                  if (v == true) {
                    values['hide'] = '1';
                  } else {
                    values.remove('hide');
                  }
                }),
              ),
              FilledButton(
                onPressed: () {
                  final n = chapterNumber(min.text);
                  if (n == null && min.text.trim().isNotEmpty) {
                    setState(
                      () => minError = 'عددی از ۱ تا ۱۰۰٬۰۰۰ وارد کنید.',
                    );
                    return;
                  }
                  if (n == null) {
                    values.remove('min');
                  } else {
                    values['min'] = n;
                  }
                  Navigator.pop(context, values);
                },
                child: Text('اعمال فیلتر'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, <String, dynamic>{}),
                child: Text('پاک کردن فیلترها'),
              ),
            ],
          );
        },
      ),
    ),
  );
}
