import 'ui_text.dart';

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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    child: Row(
      textDirection: TextDirection.ltr,
      children: [
        Flexible(
          flex: 3,
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: comments,
              icon: const Icon(Icons.chat_bubble_outline, size: 18),
              label: Text(ui(context, 'کامنت ها')),
            ),
          ),
        ),
        Expanded(
          flex: 6,
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Tooltip(
                message: ui(context, 'فصل قبل'),
                child: TextButton.icon(
                  onPressed: previous,
                  icon: const Icon(Icons.chevron_left),
                  label: Text(ui(context, 'قبلی')),
                ),
              ),
              Tooltip(
                message: ui(context, nextLocked ? 'فصل بعد · قفل' : 'فصل بعد'),
                child: TextButton.icon(
                  onPressed: next,
                  icon: Icon(
                    nextLocked ? Icons.lock_outline : Icons.chevron_right,
                    size: 20,
                  ),
                  label: Text(ui(context, 'بعدی')),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
