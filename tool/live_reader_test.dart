// Run only against the locally seeded noviman-go server. It issues a demo device token.
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noviman/api.dart';
import 'package:noviman/features.dart' show operationId;

void main() {
  test('Dart reads the seeded Go catalog and exactly the owned translation', () async {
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
    expect((await guest.read(free, CancelToken())).position, isNull);
    final credentials = await guest.login('reader', 'Noviman-demo-2026!');
    final signed = Api(origin, token: credentials['token'] as String);
    addTearDown(() async {
      try {
        await signed.logout();
      } finally {
        signed.close();
      }
    });
    expect(credentials['account_key'], isA<String>());
    expect((await signed.account())['account_key'], credentials['account_key']);
    final operation =
        '896a04d8-1234-4c67-bc25-${(DateTime.now().microsecondsSinceEpoch & 0xffffffffffff).toRadixString(16).padLeft(12, '0')}';
    final subject = 'پیگیری ${DateTime.now().microsecondsSinceEpoch}';
    const body = 'درخواست تازه از برنامه';
    final receipt = await signed.createTicket(subject, body, operation);
    final id = receipt['id'], reference = receipt['reference'];
    expect(receipt['status'], 'باز');
    expect((await signed.createTicket(subject, body, operation))['id'], id);
    final otherLogin = await guest.login('reader', 'Noviman-demo-2026!');
    final reopened = Api(origin, token: otherLogin['token'] as String);
    addTearDown(() async {
      try {
        await reopened.logout();
      } finally {
        reopened.close();
      }
    });
    final loaded = await reopened.read(free, CancelToken());
    expect(loaded.position, isNotNull);
    expect(loaded.position, await reopened.position(free.id, null));
    await signed.client.post<void>(
      'novels/${novel.id}/report',
      data: {'reason': 'درخواست بررسی اثر'},
    );
    final inbox = await reopened.get('tickets');
    expect((inbox['data'] as List).first['reference'], reference);
    final conversation = await reopened.get('tickets/$id');
    expect(conversation['ticket']['status'], 'باز');
    expect((conversation['data'] as List).single['body'], body);
    await reopened.client.post<void>(
      'tickets/$id',
      data: {'body': 'پیگیری دوم'},
    );
    expect(
      (await signed.get('tickets/$id'))['ticket']['status'],
      'در حال بررسی',
    );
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

    final previous = await signed.read(owned, CancelToken());
    expect(previous.before, isNotEmpty);
    final next = previous.after.singleWhere((v) => v.groupId == owned.groupId);
    expect(next.locked, isTrue);
    final path = 'translations/${next.id}/unlock';
    final quote = await signed.get(path);
    expect(quote['balance'] as int, greaterThanOrEqualTo(next.price));
    final draft = {
      'operation': operationId(),
      'price': next.price,
      'automatic': true,
      'from_translation': owned.id,
    };
    Future<Json> unlock() async =>
        (await signed.client.post<Json>(path, data: draft)).data!;
    expect((await unlock())['state'], 'confirmation_required');
    await signed.client.put<Json>(
      'account/reader-settings',
      data: {'key': 'auto_unlock', 'value': true},
    );
    expect((await unlock())['state'], 'completed');
    expect((await unlock())['state'], 'owned');
    expect(
      (await reopened.get(path))['balance'],
      (quote['balance'] as int) - next.price,
    );
    expect((await reopened.read(next, CancelToken())).body, isNotEmpty);
    final discussion = 'novels/${novel.id}/discussion';
    final target = await signed.get(discussion);
    final pick = {
      'type': target['type'],
      'target': target['target'],
      'emoji': 'love',
    };
    await signed.client.put<Json>('reactions', data: pick);
    expect((await reopened.get(discussion))['my_reaction'], 'love');
    expect((await guest.get(discussion))['my_reaction'], isNull);
    await reopened.client.put<Json>('reactions', data: {...pick, 'emoji': ''});
    expect((await signed.get(discussion))['my_reaction'], isNull);

    final directory = await guest.get('novels/${novel.id}/groups');
    final groups = (directory['data'] as List).cast<Json>();
    final choice = groups.last;
    await signed.client.put<Json>(
      'account/group-preferences',
      data: {
        'previous': [],
        'ids': [choice['id']],
      },
    );
    expect(
      (await reopened.get('account/group-preferences'))['data'][0]['id'],
      choice['id'],
    );
    expect(
      (await reopened.chapters(novel.id, 1)).items.first.groupId,
      choice['id'],
    );
    final hits = await guest.get('groups', query: {'q': choice['name']});
    expect(hits['data'][0]['id'], choice['id']);
  });
}
