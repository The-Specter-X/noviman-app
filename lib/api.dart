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
    : id = data['id'] as int,
      title = data['title'] as String,
      author = data['author'] as String,
      synopsis = data['synopsis'] as String,
      genres = List<String>.from(data['genres'] as List),
      cover = data['cover'] as int,
      chapters = data['chapters'] as int;
  final int id, cover, chapters;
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

class Panel {
  Panel.from(Json j)
    : id = j['id'] as int,
      width = j['width'] as int,
      height = j['height'] as int {
    if (width < 1 || height < 1 || width * height > 16000000) {
      throw const ApiProblem('ابعاد تصویر معتبر نیست.');
    }
  }
  final int id, width, height;
}

class Chapter {
  Chapter(
    this.variant,
    this.revision,
    this.body, {
    this.segments = const [],
    this.position,
    this.before,
    this.after,
  });
  final Json? position;
  final List<Variant>? before, after;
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

  Future<BookPage<Novel>> novels(String query, int page) async => BookPage(
    await _json('novels', query: {'q': query, 'page': page}),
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
    final segments =
        (json['segments'] as List?)?.cast<Json>().map(Panel.from).toList() ??
        <Panel>[];
    return Chapter(
      variant,
      json['revision'] as int,
      segments.isEmpty ? json['body'] as String : '',
      segments: segments,
      position: json['position'] as Json?,
      before: (json['neighbors']?['before'] as List?)
          ?.cast<Json>()
          .map(Variant.from)
          .toList(),
      after: (json['neighbors']?['after'] as List?)
          ?.cast<Json>()
          .map(Variant.from)
          .toList(),
    );
  }

  Future<Json> get(String path, {Map<String, dynamic>? query}) async =>
      (await client.get<Json>(path, queryParameters: query)).data!;
  Future<Json?> createTicket(
    String subject,
    String body,
    String operation,
  ) async {
    final response = await client.post<Object?>(
      'tickets',
      data: {'subject': subject, 'body': body, 'operation': operation},
      options: Options(headers: {'Prefer': 'return=representation'}),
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
    // A previous Go release acknowledged writes with 204 and no receipt.
    if (response.statusCode == 204) return null;
    throw const ApiProblem('سرور شمارهٔ پیگیری معتبری برنگرداند.');
  }

  Future<Json> findSubmittedTicket(
    String subject,
    String body,
    Set<int> previous,
  ) async {
    final list = await get('tickets');
    final matches = (list['data'] as List)
        .cast<Json>()
        .where((r) => !previous.contains(r['id']) && r['subject'] == subject)
        .toList();
    if (matches.length == 1) {
      final row = matches.single,
          thread = await get('tickets/${matches.single['id']}');
      if ((thread['data'] as List).cast<Json>().firstOrNull?['body'] == body) {
        return row;
      }
    }
    throw const ApiProblem(
      'سرور درخواست را پذیرفت اما شمارهٔ پیگیری هنوز در فهرست نیست. برای بررسی دوباره، ارسال را بزنید.',
    );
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

  void close() => client.close(force: true);
}

String problem(Object? error) {
  if (error is ApiProblem) return error.message;
  if (error is DioException) {
    final payload = error.response?.data;
    if (error.response?.statusCode == 403 &&
        error.requestOptions.path == 'session') {
      return 'برای ورود به حساب کارکنان از وب‌سایت استفاده کنید.';
    }
    if (error.response?.statusCode == 403 &&
        payload is Map &&
        payload['message'] == 'ایمیل را تأیید کنید') {
      return 'برای انجام این کار ایمیل خود را تأیید کنید.';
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
