import 'ui_text.dart';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'features.dart' show operationId;
import 'session.dart';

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
  var price = quote['price'] as int, balance = quote['balance'] as int;
  if (quote['owned'] == true || price == 0) return Variant.granted(item, price);
  var automatic =
      nextFrom != null && quote['auto_unlock'] == true && price == item.price;
  while (current()) {
    if (balance < price) {
      throw const ApiProblem('موجودی سکه برای این ترجمه کافی نیست.');
    }
    if (!automatic) {
      if (!context.mounted) return null;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ui(context, 'باز کردن فصل')),
          content: Text(
            ui(
              context,
              'فصل {0} · {1}\n{2}\nهزینه: {3} سکه · موجودی: {4} سکه',
              [
                uiNumber(context, item.number),
                item.group,
                item.title,
                uiNumber(context, price),
                uiNumber(context, balance),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ui(context, 'انصراف')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ui(context, 'خرید با سکه')),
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
    switch (result['state']) {
      case 'owned':
      case 'completed':
        return Variant.granted(item, result['price'] as int);
      case 'confirmation_required':
      case 'price_changed':
        price = result['price'] as int;
        balance = result['balance'] as int;
        automatic = false;
      case 'insufficient':
        throw const ApiProblem('موجودی سکه برای این ترجمه کافی نیست.');
      default:
        throw const ApiProblem('وضعیت خرید قابل بررسی نیست.');
    }
  }
  return null;
}
