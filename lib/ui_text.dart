String persianNumber(Object? value) => value.toString().replaceAllMapped(
  RegExp('[0-9-]'),
  (m) => m[0] == '-' ? '−' : '۰۱۲۳۴۵۶۷۸۹'[int.parse(m[0]!)],
);

/// Persian and Arabic keyboards can emit either set of decimal digits.
int? chapterNumber(String value) {
  final normalized = value.trim().replaceAllMapped(RegExp('[۰-۹٠-٩]'), (m) {
    final code = m[0]!.codeUnitAt(0);
    return (code - (code >= 0x6f0 ? 0x6f0 : 0x660)).toString();
  });
  if (!RegExp(r'^[0-9]+$').hasMatch(normalized)) return null;
  final number = int.tryParse(normalized);
  return number != null && number >= 1 && number <= 100000 ? number : null;
}
