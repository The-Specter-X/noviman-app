import 'ui_text.dart';

import 'package:material_ui/material_ui.dart';

/// A separate label keeps the outline intact at every focus and text scale.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.label, {super.key, required this.child});
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      ExcludeSemantics(
        child: Text(
          ui(context, label),
          style: Theme.of(context).textTheme.labelLarge,
        ),
      ),
      const SizedBox(height: 6),
      Semantics(label: ui(context, label), child: child),
    ],
  );
}
