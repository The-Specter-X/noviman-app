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
  String? _accountKey;
  String get owner => _accountKey == null
      ? '${origin.origin}/guest'
      : '${origin.origin}/account/$_accountKey';
  static final _uuid = RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$');
  static String _identity(Json data) {
    final key = data['account_key'];
    if (key is! String || !_uuid.hasMatch(key)) {
      throw const ApiProblem('برای ورود، سرور نویمَن باید به‌روزرسانی شود.');
    }
    return key;
  }

  Future<void> restore(LocalStore store) async {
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
    if (!saved.containsKey('account_key')) {
      // Only a token saved by the old reader can bind old numeric rows.
      // A fresh login with the same id after a database reset proves nothing.
      final signed = Api(origin, token: saved['token'] as String);
      try {
        final user = await signed.account();
        if (user['id'] != saved['id'] ||
            user['username'] != saved['username']) {
          await storage.delete(key: _key);
          expired = true;
          return;
        }
        final key = _identity(user);
        await store.migrateOwner(
          '${origin.origin}/${saved['id']}',
          '${origin.origin}/account/$key',
        );
        saved['account_key'] = key;
        await storage.write(key: _key, value: jsonEncode(saved));
      } on DioException catch (e) {
        if (e.response?.statusCode != 401) rethrow;
        await storage.delete(key: _key);
        expired = true;
        return;
      } finally {
        signed.close();
      }
    } else if (saved['account_key'] is! String ||
        !_uuid.hasMatch(saved['account_key'] as String)) {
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
    _accountKey = _identity(data);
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
    _identity(result);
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
    _accountKey = null;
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
