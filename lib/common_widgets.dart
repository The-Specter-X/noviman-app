import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'cover_cache.dart';
import 'session.dart';

class Notice extends StatelessWidget {
  const Notice(this.message, this.retry, {super.key});
  final String message;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: retry,
          icon: const Icon(Icons.refresh),
          label: Text('تلاش دوباره'),
        ),
      ],
    ),
  );
}

final coverLoaderProvider = Provider<Future<Uint8List> Function(Uri, int)>(
  (_) => CoverCache.read,
);

class Cover extends ConsumerStatefulWidget {
  const Cover(this.number, {super.key});
  final int number;
  @override
  ConsumerState<Cover> createState() => _CoverState();
}

class _CoverState extends ConsumerState<Cover> {
  late Future<Uint8List> bytes = load();
  Future<Uint8List> load() => ref.read(coverLoaderProvider)(
    ref.read(sessionProvider).origin,
    widget.number,
  );
  @override
  void didUpdateWidget(Cover old) {
    super.didUpdateWidget(old);
    if (old.number != widget.number) bytes = load();
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: FutureBuilder(
        key: ValueKey(widget.number),
        future: bytes,
        builder: (context, snap) => snap.hasData
            ? SvgPicture.memory(
                snap.requireData,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
              )
            : const Center(child: Icon(Icons.menu_book)),
      ),
    ),
  );
}
