import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

typedef Json = Map<String, dynamic>;

class ApiProblem implements Exception {
  const ApiProblem(this.message);
  final String message;
}

Uri apiOrigin(String value, {required bool debug}) {
  final uri = Uri.tryParse(value);
  final local =
      uri != null && ['localhost', '127.0.0.1', '10.0.2.2'].contains(uri.host);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.scheme != 'https' && !(debug && local && uri.scheme == 'http'))) {
    throw const ApiProblem('نشانی امن سرور برای این نسخه تنظیم نشده است.');
  }
  return Uri.parse(uri.origin);
}

class Novel {
  Novel.from(Json data)
    : comic = data['format'] == 'comic',
      id = data['id'] as int,
      title = data['title'] as String,
      author = data['author'] as String,
      synopsis = data['synopsis'] as String,
      genres = List<String>.from(data['genres'] as List),
      cover = data['cover'] as int,
      chapters = data['chapters'] as int;
  final int id, cover, chapters;
  final bool comic;
  final String title, author, synopsis;
  final List<String> genres;
}

class Variant {
  Variant.from(Json data)
    : id = data['id'] as int,
      number = data['number'] as int,
      groupId = data['group_id'] as int,
      group = data['group'] as String,
      title = data['title'] as String,
      price = data['price'] as int,
      owned = data['owned'] as bool,
      opened = data['read'] == true;
  Variant.granted(Variant other, this.price)
    : id = other.id,
      number = other.number,
      groupId = other.groupId,
      group = other.group,
      title = other.title,
      opened = other.opened,
      owned = true;
  final int id, number, groupId, price;
  final String group, title;
  final bool owned, opened;
  bool get locked => price > 0 && !owned;
}

// Only the authenticated Noviman API supplies signed panel URLs. Never
// resolve them against the API origin or use the account client for them.
Uri signedPanelUri(String value) {
  final u = Uri.tryParse(value);
  if (u == null ||
      u.scheme != 'https' ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty ||
      u.hasFragment ||
      u.port != 443 ||
      !RegExp(r'^/[a-zA-Z0-9_/-]+\.webp$').hasMatch(u.path) ||
      !RegExp(r'^[A-Za-z0-9_-]{22}$')
          .hasMatch(u.queryParameters['md5'] ?? '') ||
      int.tryParse(u.queryParameters['expires'] ?? '') == null) {
    throw const ApiProblem('نشانی تصویر معتبر نیست.');
  }
  return u;
}

class Panel {
  Panel.from(Json j)
    : url = j['url'] == null ? null : signedPanelUri(j['url'] as String),
      id = j['id'] as int,
      width = j['width'] as int,
      height = j['height'] as int {
    if (id <= 0 || width < 1 || width > 1080 || height < 1 || height > 1600) {
      throw const ApiProblem('ابعاد تصویر معتبر نیست.');
    }
  }
  final int id, width, height;
  final Uri? url;

  // Match the Go importer. A panel ID is the saved position for comics.
  static List<Panel> manifest(List<dynamic> entries) {
    if (entries.length > 2000) {
      throw const ApiProblem('تعداد تصویرهای فصل معتبر نیست.');
    }
    final panels = entries.cast<Json>().map(Panel.from).toList(growable: false);
    if (panels.isNotEmpty &&
        (panels.map((p) => p.id).toSet().length != panels.length ||
            panels.any((p) => p.url?.origin != panels.first.url?.origin))) {
      throw const ApiProblem('فهرست تصویرهای فصل معتبر نیست.');
    }
    return panels;
  }
}

class Chapter {
  Chapter(
    this.variant,
    this.revision,
    this.body, {
    this.segments = const [],
    this.position,
    this.before = const [],
    this.after = const [],
  });
  final Json? position;
  final List<Variant> before, after;
  final List<Panel> segments;
  final Variant variant;
  final int revision;
  final String body;
}

class BookPage<T> {
  BookPage(Json json, T Function(Json) convert)
    : items = (json['data'] as List).cast<Json>().map(convert).toList(),
      more = json['more'] as bool;
  final List<T> items;
  final bool more;
}

class Api {
  Api(this.origin, {String? token})
    : client = Dio(
        BaseOptions(
          baseUrl: '${origin.origin}/api/v1/',
          followRedirects: false,
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 20),
          headers: {
            'Accept': 'application/json',
            if (token != null) 'Authorization': 'Bearer $token',
          },
        ),
      );
  final Uri origin;
  final Dio client;
  final Dio images = Dio(
    BaseOptions(
      followRedirects: false,
      receiveDataWhenStatusError: false,
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
      headers: {'Accept': 'image/webp'},
    ),
  );

  Future<List<Panel>> renewPanels(Chapter chapter, CancelToken token) async {
    final data = await _json(
      'translations/${chapter.variant.id}/segments/${chapter.revision}/links',
      cancel: token,
    );
    final renewed = Panel.manifest(data['segments'] as List);
    if (data['revision'] != chapter.revision ||
        renewed.length != chapter.segments.length) {
      throw const ApiProblem('نسخهٔ فصل تغییر کرده است.');
    }
    for (var i = 0; i < renewed.length; i++) {
      final a = renewed[i], b = chapter.segments[i];
      if (a.id != b.id ||
          a.width != b.width ||
          a.height != b.height ||
          a.url == null ||
          a.url?.origin != b.url?.origin) {
        throw const ApiProblem('مشخصات تصویر تغییر کرده است.');
      }
    }
    return renewed;
  }

  Future<Json> _json(
    String path, {
    Map<String, Object>? query,
    Map<String, Object>? data,
    CancelToken? cancel,
  }) async {
    final response = await client.request<Object?>(
      path,
      queryParameters: query,
      data: data,
      cancelToken: cancel,
      options: Options(method: data == null ? 'GET' : 'POST'),
    );
    if (response.data case final Json json) return json;
    throw const ApiProblem(
      'پاسخ سرور قابل خواندن نیست. نسخهٔ سرور را بررسی کنید.',
    );
  }

  Future<BookPage<Novel>> novels(
    String query,
    int page, {
    Json filters = const {},
    CancelToken? cancel,
  }) async => BookPage(
    await _json(
      'novels',
      query: {...filters, 'q': query, 'page': page},
      cancel: cancel,
    ),
    Novel.from,
  );
  Future<BookPage<Variant>> chapters(int novel, int page) async => BookPage(
    await _json('novels/$novel/chapters', query: {'page': page}),
    Variant.from,
  );
  Future<Chapter> read(Variant variant, CancelToken cancel) async {
    final json = await _json(
      'translations/${variant.id}/content',
      cancel: cancel,
      query: {'format': 'segments', 'navigation': '1'},
    );
    if (json['id'] != variant.id) {
      throw const ApiProblem('نسخهٔ فصل تغییر کرده است.');
    }
    final segments = Panel.manifest((json['segments'] as List?) ?? const []);
    return Chapter(
      variant,
      json['revision'] as int,
      segments.isEmpty ? json['body'] as String : '',
      segments: segments,
      position: json['position'] as Json?,
      before: (json['neighbors']['before'] as List)
          .cast<Json>()
          .map(Variant.from)
          .toList(),
      after: (json['neighbors']['after'] as List)
          .cast<Json>()
          .map(Variant.from)
          .toList(),
    );
  }

  Future<Json> get(String path, {Map<String, dynamic>? query}) async =>
      (await client.get<Json>(path, queryParameters: query)).data!;
  Future<Json> createTicket(
    String subject,
    String body,
    String operation,
  ) async {
    final response = await client.post<Object?>(
      'tickets',
      data: {'subject': subject, 'body': body, 'operation': operation},
    );
    final row = response.data;
    if (row is Json &&
        row['id'] is int &&
        row['reference'] is String &&
        (row['reference'] as String).isNotEmpty &&
        row['subject'] == subject &&
        row['status'] is String) {
      return row;
    }
    throw const ApiProblem('سرور شمارهٔ پیگیری معتبری برنگرداند.');
  }

  Future<Json> position(int id, Json? mark) async {
    if (mark == null) return get('translations/$id/position');
    return (await client.put<Json>(
      'translations/$id/position',
      data: mark,
      options: Options(validateStatus: (s) => s == 200 || s == 409),
    )).data!;
  }

  Future<Json> login(String name, String pass) =>
      _json('session', data: {'login': name, 'password': pass});
  Future<Json> account() => _json('account');
  Future<void> logout() async {
    await client.delete<void>('session');
  }

  void close() {
    client.close(force: true);
    images.close(force: true);
  }
}

String problem(Object? error) {
  if (error is ApiProblem) return error.message;
  if (error is DioException) {
    if (error.response?.statusCode == 403 &&
        error.requestOptions.path == 'session') {
      return 'برای ورود به حساب کارکنان از وب‌سایت استفاده کنید.';
    }
    return switch (error.response?.statusCode) {
      401 =>
        'ورود معتبر نیست. نام کاربری و رمز را بررسی کنید یا دوباره وارد شوید.',
      403 => 'دسترسی به این ترجمه ندارید.',
      409 => 'اطلاعات تغییر کرده است. دوباره به‌روزرسانی کنید.',
      410 => 'مهلت این پیوند به پایان رسیده است.',
      503 => 'این خدمت موقتاً در دسترس نیست.',
      404 => 'این مورد دیگر در دسترس نیست.',
      422 => 'اطلاعات واردشده را بررسی کنید.',
      429 => 'تعداد درخواست‌ها زیاد است. کمی بعد دوباره تلاش کنید.',
      _ => 'ارتباط با سرور برقرار نشد. اتصال اینترنت را بررسی کنید.',
    };
  }
  return 'بارگذاری انجام نشد. دوباره تلاش کنید.';
}

const configuredOrigin = String.fromEnvironment(
  'NOVIMAN_ORIGIN',
  defaultValue: kDebugMode ? 'http://10.0.2.2:8000' : 'https://medisonjan.ir',
);
