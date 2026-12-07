import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

import 'local_store.dart';
import 'session.dart';

class ForegroundSync extends ConsumerStatefulWidget {
  const ForegroundSync({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<ForegroundSync> createState() => _ForegroundSyncState();
}

class _ForegroundSyncState extends ConsumerState<ForegroundSync>
    with WidgetsBindingObserver {
  StreamSubscription<String>? updates;
  Timer? timer, retry;
  bool active = true, running = false, again = false;
  int retrySeconds = 8;
  late final Session session;
  late final LocalStore store;
  late final String owner;
  @override
  void initState() {
    super.initState();
    session = ref.read(sessionProvider);
    store = ref.read(storeProvider);
    owner = session.owner;
    if (session.id == null) return;
    WidgetsBinding.instance.addObserver(this);
    updates = store.changes.stream.where((o) => o == owner).listen((_) {
      timer ??= Timer(const Duration(seconds: 2), () {
        timer = null;
        flush();
      });
    });
    final intent = session.guestBookmark;
    session.guestBookmark = null;
    if (intent != null && intent.expires.isAfter(DateTime.now())) {
      store.setBookmark(owner, intent.novel, true, null).then((_) => flush());
    } else {
      flush();
    }
  }

  Future<void> flush() async {
    if (!mounted || !active || session.owner != owner) return;
    if (running) {
      again = true;
      return;
    }
    running = true;
    try {
      do {
        again = false;
        await store.flush(owner, session.api);
      } while (again && mounted && active && session.owner == owner);
      retry?.cancel();
      retry = null;
      retrySeconds = 8;
    } catch (_) {
      if (mounted && active && session.owner == owner) {
        retry ??= Timer(Duration(seconds: retrySeconds), () {
          retry = null;
          retrySeconds = (retrySeconds * 2).clamp(8, 120);
          flush();
        });
      }
    } finally {
      running = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    active = s == AppLifecycleState.resumed;
    if (active) flush();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    updates?.cancel();
    timer?.cancel();
    retry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
