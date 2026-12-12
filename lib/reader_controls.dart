import 'package:material_ui/material_ui.dart';

class ReaderControls extends StatelessWidget {
  const ReaderControls({
    super.key,
    this.previous,
    this.next,
    this.comments,
    this.nextLocked = false,
  });
  final VoidCallback? previous, next, comments;
  final bool nextLocked;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainer,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stacked =
                  constraints.maxWidth < 345 ||
                  MediaQuery.textScalerOf(context).scale(14) > 16;
              Widget action(
                String label,
                IconData icon,
                VoidCallback? press, {
                bool highlight = false,
              }) {
                final active = highlight && press != null;
                final color = press == null
                    ? colors.onSurface.withValues(alpha: .42)
                    : active
                    ? colors.onPrimary
                    : colors.primary;
                final symbol = Icon(icon, size: 20, color: color);
                final text = Text(
                  label,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelLarge!
                      .copyWith(color: color),
                );
                final radius = BorderRadius.circular(14);
                return Semantics(
                  button: true,
                  enabled: press != null,
                  child: Material(
                    color: active ? colors.primary : Colors.transparent,
                    borderRadius: radius,
                    child: InkWell(
                      onTap: press,
                      borderRadius: radius,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Center(
                          heightFactor: 1,
                          child: stacked
                              ? Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [symbol, text],
                                )
                              : Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    symbol,
                                    const SizedBox(width: 6),
                                    Flexible(child: text),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                );
              }

              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Row(
                  textDirection: TextDirection.ltr,
                  children: [
                    Expanded(
                      flex: 4,
                      child: action(
                        'کامنت ها',
                        Icons.chat_bubble_outline,
                        comments,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: Tooltip(
                        message: nextLocked ? 'فصل بعد · قفل' : 'فصل بعد',
                        child: action(
                          'بعدی',
                          nextLocked ? Icons.lock_outline : Icons.chevron_right,
                          next,
                          highlight: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: Tooltip(
                        message: 'فصل قبل',
                        child: action('قبلی', Icons.chevron_left, previous),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
