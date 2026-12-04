import 'package:material_ui/material_ui.dart';

class ReaderControls extends StatelessWidget {
  const ReaderControls({super.key, this.previous, this.next, this.comments});
  final VoidCallback? previous, next, comments;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Row(
      children: [
        IconButton(
          tooltip: 'فصل قبل',
          onPressed: previous,
          icon: const Icon(Icons.chevron_left),
        ),
        IconButton(
          tooltip: 'فصل بعد',
          onPressed: next,
          icon: const Icon(Icons.chevron_right),
        ),
        const Spacer(),
        Flexible(
          flex: 3,
          child: TextButton.icon(
            onPressed: comments,
            icon: const Icon(Icons.chat_bubble_outline),
            label: const Text('کامنت ها'),
          ),
        ),
      ],
    ),
  );
}
