// Run only against the locally seeded noviman-go server. It issues a demo device token.
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noviman/api.dart';

void main() {
  test(
    'Dart reads the seeded Go catalog and exactly the owned translation',
    () async {
      const address = String.fromEnvironment(
        'NOVIMAN_TEST_ORIGIN',
        defaultValue: 'http://127.0.0.1:8000',
      );
      final origin = apiOrigin(address, debug: true);
      expect(['127.0.0.1', 'localhost'], contains(origin.host));
      final guest = Api(origin);
      addTearDown(guest.close);
      await expectLater(
        guest.client.get<Object?>('account'),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'status',
            401,
          ),
        ),
      );
      final results = await guest.novels('شهر آخرین ستاره‌ها', 1);
      final novel = results.items.single;
      final free = (await guest.chapters(
        novel.id,
        1,
      )).items.firstWhere((c) => c.price == 0);
      expect((await guest.read(free, CancelToken())).body, isNotEmpty);
      final credentials = await guest.login('reader', 'Noviman-demo-2026!');
      final signed = Api(origin, token: credentials['token'] as String);
      addTearDown(() async {
        try {
          await signed.logout();
        } finally {
          signed.close();
        }
      });
      final options = (await signed.chapters(
        novel.id,
        1,
      )).items.where((v) => v.number == 4);
      final owned = options.singleWhere((v) => v.owned);
      expect(owned.group, 'ماه‌نویس');
      expect((await signed.read(owned, CancelToken())).body, isNotEmpty);
      await expectLater(
        signed.read(options.firstWhere((v) => !v.owned), CancelToken()),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'status',
            403,
          ),
        ),
      );
    },
  );
}
