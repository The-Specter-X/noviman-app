import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';

/// One query owns one ordered catalog. A refresh of that same query keeps
/// the visible shelf until the replacement page actually arrives.
class CatalogController extends ChangeNotifier {
  CatalogController(this.api);
  final Api api;
  final _items = <int, Novel>{};
  List<Novel> items = const [];
  String query = '';
  Json filters = const {};
  bool busy = false, more = false;
  Object? error;
  int _page = 0;
  bool _retryFirst = true;
  CancelToken? _request;

  bool get browsing => filters.isEmpty && query.isEmpty;

  Future<void> search(String text, Json criteria) {
    final trimmed = text.trim();
    if (trimmed != query || !mapEquals(filters, criteria)) {
      query = trimmed;
      filters = Map.unmodifiable(criteria);
      _items.clear();
      items = const [];
      _page = 0;
      more = false;
    }
    return _load(first: true);
  }

  Future<void> refresh() => _load(first: true);
  Future<void> retry() => _load(first: _retryFirst);
  Future<void> next() => _load(first: false);

  Future<void> _load({required bool first}) async {
    if (!first && (busy || !more)) return;
    _request?.cancel();
    final token = _request = CancelToken();
    final number = first ? 1 : _page + 1;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final result = await api.novels(
        query,
        number,
        filters: filters,
        cancel: token,
      );
      if (token.isCancelled) return;
      if (first) _items.clear();
      for (final novel in result.items) {
        _items[novel.id] = novel;
      }
      items = List.unmodifiable(_items.values);
      _page = number;
      more = result.more;
    } catch (e) {
      if (token.isCancelled) return;
      error = e;
      _retryFirst = first;
    } finally {
      if (!token.isCancelled) {
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }
}
