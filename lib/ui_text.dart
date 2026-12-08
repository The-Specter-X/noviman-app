String persianNumber(Object? value) => value.toString().replaceAllMapped(
  RegExp('[0-9-]'),
  (m) => m[0] == '-' ? '−' : '۰۱۲۳۴۵۶۷۸۹'[int.parse(m[0]!)],
);
