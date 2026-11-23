import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';
import 'local_store.dart';

final sessionProvider = Provider<Session>(
  (ref) => throw StateError('Session not initialized'),
);
final storeProvider = Provider<LocalStore>((_) => LocalStore());

class Session extends ChangeNotifier {
  Session(this.origin) : api = Api(origin);
  final Uri origin;
  final storage = const FlutterSecureStorage();
  String get _key => 'session:${origin.origin}';
  Api api;
  int? id;
  ({int novel, DateTime expires})? guestBookmark;
  String? name, lastOrder;
  String get owner => '${origin.origin}/${id ?? 'guest'}';

  Future<void> restore() async {
    final raw = await storage.read(key: _key);
    if (raw == null) return;
    final saved = jsonDecode(raw) as Json;
    _replace(saved);
  }

  void _replace(Json data) {
    final userId = data['id'] as int;
    final username = data['username'] as String;
    final token = data['token'] as String;
    api.close();
    api = Api(origin, token: token);
    id = userId;
    name = username;
    notifyListeners();
  }

  Future<void> login(String login, String pass) async {
    final result = await api.login(login.trim(), pass);
    await storage.write(key: _key, value: jsonEncode(result));
    _replace(result);
  }

  Future<void> logout() async {
    final old = api;
    await storage.delete(key: _key);
    api = Api(origin);
    id = null;
    name = null;
    lastOrder = null;
    guestBookmark = null;
    notifyListeners();
    try {
      await old.logout();
    } catch (_) {
      // Offline logout drops local credentials. The server token expires.
    } finally {
      old.close();
    }
  }
}
