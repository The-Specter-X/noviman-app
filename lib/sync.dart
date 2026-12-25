import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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
      if (!active || retry != null) return;
      timer ??= Timer(const Duration(seconds: 2), () {
        timer = null;
        flush();
      });
    });
    final intent = session.guestBookmark;
    session.guestBookmark = null;
    if (intent != null && intent.expires.isAfter(DateTime.now())) {
      saveIntent(intent.novel);
    } else {
      flush();
    }
  }

  Future<void> saveIntent(int novel) async {
    try {
      final row = await store.bookmark(owner, novel);
      // Selecting a bookmark as a guest must not reset an account's translator.
      if (session.owner != owner || !mounted) return;
      final data = row?['dirty'] == 1
          ? row!
          : await session.api.get('novels/$novel/bookmark');
      if (session.owner != owner || !mounted) return;
      await store.setBookmark(owner, novel, true, data['group_id'] as int?);
    } catch (_) {
      if (mounted && session.owner == owner) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ذخیرهٔ نشان انجام نشد. دوباره تلاش کنید.'),
          ),
        );
      }
    }
    await flush();
  }

  Future<void> flush() async {
    if (!mounted || !active || session.owner != owner) return;
    if (running) {
      again = true;
      return;
    }
    timer?.cancel();
    timer = null;
    running = true;
    try {
      do {
        again = false;
        await store.flush(owner, session.api);
      } while (again && mounted && active && session.owner == owner);
      retry?.cancel();
      retry = null;
      retrySeconds = 8;
    } catch (e) {
      if (mounted && active && session.owner == owner) {
        // Scrolling can keep producing SQLite changes during an outage.
        // Coalesce them once and respect the server's backoff window.
        timer?.cancel();
        timer = null;
        if (e is DioException) {
          final wait = int.tryParse(
            e.response?.headers.value('retry-after') ?? '',
          );
          if (wait != null && wait > retrySeconds) {
            retrySeconds = wait.clamp(8, 300);
          }
        }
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
    if (active && retry == null) flush();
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
