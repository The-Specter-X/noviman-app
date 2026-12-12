import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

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
  bool expired = false;
  bool _signingOut = false;
  ({int novel, DateTime expires})? guestBookmark;
  String? name, lastOrder;
  String get owner => '${origin.origin}/${id ?? 'guest'}';

  Future<void> restore() async {
    final raw = await storage.read(key: _key);
    if (raw == null) return;
    Json? saved;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Json && _valid(decoded)) saved = decoded;
    } on FormatException {
      // Treat malformed local session data as signed out.
    }
    if (saved == null) {
      await storage.delete(key: _key);
      return;
    }
    _replace(saved);
  }

  bool _valid(Json data) =>
      data['id'] is int &&
      (data['id'] as int) > 0 &&
      data['username'] is String &&
      (data['username'] as String).isNotEmpty &&
      data['token'] is String &&
      (data['token'] as String).isNotEmpty;

  void _replace(Json data) {
    final signed = Api(origin, token: data['token'] as String);
    signed.client.interceptors.add(
      InterceptorsWrapper(
        onError: (error, handler) {
          // A 401 on a signed API request invalidates just this session.
          // Login failures and third-party media errors use different clients.
          if (error.response?.statusCode == 401 && identical(signed, api)) {
            unawaited(_end(signed, revoked: true));
          }
          handler.next(error);
        },
      ),
    );
    api.close();
    api = signed;
    id = data['id'] as int;
    name = data['username'] as String;
    expired = false;
    notifyListeners();
  }

  Future<void> login(String login, String pass) async {
    final guest = api;
    final result = await guest.login(login.trim(), pass);
    if (!identical(guest, api) || _signingOut) return;
    if (!_valid(result)) throw const ApiProblem('پاسخ ورود معتبر نیست.');
    await storage.write(key: _key, value: jsonEncode(result));
    _replace(result);
  }

  Future<void> logout() => _end(api, revoked: false);

  Future<void> _end(Api old, {required bool revoked}) async {
    if (_signingOut || !identical(old, api)) return;
    _signingOut = true;
    try {
      await storage.delete(key: _key);
    } catch (_) {
      if (!revoked) rethrow;
      // The server already revoked this token. Discard it in memory too.
    } finally {
      _signingOut = false;
    }
    api = Api(origin);
    id = null;
    name = null;
    lastOrder = null;
    guestBookmark = null;
    expired = revoked;
    notifyListeners();
    if (revoked) {
      old.close();
      return;
    }
    try {
      await old.logout();
    } catch (_) {
      // Offline logout drops local credentials. The server token expires.
    } finally {
      old.close();
    }
  }
}
