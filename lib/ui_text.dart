String formatPersian(String text, List<Object?> values) =>
    text.replaceAllMapped(
      RegExp(r'\{(\d+)\}'),
      (m) => values[int.parse(m[1]!)].toString(),
    );

String persianNumber(Object? value) => value.toString().replaceAllMapped(
  RegExp('[0-9-]'),
  (m) => m[0] == '-' ? '−' : '۰۱۲۳۴۵۶۷۸۹'[int.parse(m[0]!)],
);
