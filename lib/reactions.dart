import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'ui_text.dart';

class ReactionBar extends StatefulWidget {
  const ReactionBar({
    super.key,
    required this.emoji,
    required this.summary,
    required this.onChange,
  });
  final Map emoji;
  final Json summary;
  final Future<Json?> Function(String) onChange;
  @override
  State<ReactionBar> createState() => _ReactionBarState();
}

class _ReactionBarState extends State<ReactionBar> {
  static const labels = {
    'like': 'پسندیدم',
    'funny': 'خنده‌دار',
    'love': 'عالی',
    'surprised': 'عجب',
    'angry': 'عصبانی',
    'sad': 'ناراحت',
  };
  late Json summary = widget.summary;
  bool saving = false;
  @override
  void didUpdateWidget(ReactionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.summary != widget.summary) summary = widget.summary;
  }

  Future<void> choose(String key) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final result = await widget.onChange(
        summary['my_reaction'] == key ? '' : key,
      );
      if (mounted && result != null) setState(() => summary = result);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(ui(context, problem(e)))));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final entry in labels.entries)
          if (widget.emoji.containsKey(entry.key))
            Builder(
              builder: (context) {
                final selected = summary['my_reaction'] == entry.key;
                final count = uiNumber(
                  context,
                  (summary['reactions'] as Map?)?[entry.key] ?? 0,
                );
                final label = ui(context, entry.value);
                return Semantics(
                  button: true,
                  selected: selected,
                  enabled: !saving,
                  label: '$label, $count',
                  onTap: saving ? null : () => choose(entry.key),
                  child: ExcludeSemantics(
                    child: Material(
                      color: selected
                          ? colors.primaryContainer
                          : colors.surfaceContainerHigh,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: selected
                              ? colors.primary
                              : colors.outlineVariant,
                          width: selected ? 2 : 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: ValueKey('reaction-${entry.key}'),
                        onTap: saving ? null : () => choose(entry.key),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: 66,
                            minHeight: 60,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 5,
                              horizontal: 7,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      widget.emoji[entry.key] as String,
                                      style: const TextStyle(fontSize: 19),
                                    ),
                                    if (selected)
                                      Icon(
                                        Icons.check,
                                        size: 14,
                                        color: colors.onPrimaryContainer,
                                      ),
                                  ],
                                ),
                                Text(
                                  '$label · $count',
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: selected
                                            ? colors.onPrimaryContainer
                                            : colors.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
      ],
    );
  }
}
