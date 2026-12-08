import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'features.dart' show operationId;
import 'session.dart';
import 'ui_text.dart';

Future<Variant?> unlockTranslation(
  BuildContext context,
  Session session,
  Variant item,
  CancelToken cancel, {
  int? nextFrom,
}) async {
  final api = session.api,
      path = 'translations/${item.id}/unlock',
      operation = operationId();
  bool current() =>
      context.mounted && !cancel.isCancelled && session.api == api;
  final quote = await api.get(path);
  if (!current()) return null;
  if (quote['translation'] != item.id) {
    throw const ApiProblem('ترجمهٔ انتخابی تغییر کرده است.');
  }
  final price = quote['price'] as int;
  var balance = quote['balance'] as int;
  if (quote['owned'] == true || price == 0) return Variant.granted(item, price);
  var automatic =
      nextFrom != null && quote['auto_unlock'] == true && balance >= price;
  while (current()) {
    if (!automatic) {
      if (!context.mounted) return null;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('این فصل پولی است'),
          content: Text(
            'فصل ${persianNumber(item.number)} · ${item.group}\n${item.title}\nهزینه: ${persianNumber(price)} سکه · موجودی: ${persianNumber(balance)} سکه',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('انصراف'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('خرید با سکه'),
            ),
          ],
        ),
      );
      if (!current() || accepted != true) return null;
    }
    final result = (await api.client.post<Json>(
      path,
      cancelToken: cancel,
      data: {
        'operation': operation,
        'price': price,
        'automatic': automatic,
        if (automatic) 'from_translation': nextFrom,
      },
    )).data!;
    if (!current()) return null;
    if (result['translation'] != item.id) {
      throw const ApiProblem('ترجمهٔ انتخابی تغییر کرده است.');
    }
    if (result['state'] == 'completed' || result['state'] == 'owned') {
      return Variant.granted(item, result['price'] as int);
    }
    if (automatic &&
        (result['state'] == 'confirmation_required' ||
            result['state'] == 'insufficient')) {
      automatic = false;
      balance = result['balance'] as int;
      continue;
    }
    if (result['state'] == 'insufficient') {
      throw const ApiProblem('موجودی سکه برای این ترجمه کافی نیست.');
    }
    throw const ApiProblem('خرید انجام نشد. اطلاعات فصل را به‌روزرسانی کنید.');
  }
  return null;
}
