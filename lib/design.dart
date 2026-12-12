import 'package:material_ui/material_ui.dart';

/// The stored IDs of the original four palettes preserve the reader's
/// light/dark choice across updates. All surfaces are derived from these inks.
enum ReaderPalette {
  dark('شبِ اطلس', 0xFF0D1522, 0xFF172435, 0xFF77E3C6, 0xFFFFCE83),
  light(
    'کاغذ و جوهر',
    0xFFFAF5EA,
    0xFFFFFCF5,
    0xFF85432C,
    0xFF176058,
    lightMode: true,
  ),
  navy('ساحل نیلی', 0xFF071A34, 0xFF102C4B, 0xFF8AD6FF, 0xFFFFC39F),
  purple('ارغوان', 0xFF21152D, 0xFF34213F, 0xFFF9B2DA, 0xFFCAB6FF),
  moss(
    'باغِ باران',
    0xFFEDF4ED,
    0xFFFBFFFA,
    0xFF17644C,
    0xFF84501C,
    lightMode: true,
  ),
  eclipse('کسوف', 0xFF000000, 0xFF131314, 0xFFFFBC61, 0xFFF1DEB7);

  const ReaderPalette(
    this.label,
    this._base,
    this._card,
    this._accent,
    this._detail, {
    this.lightMode = false,
  });
  final String label;
  final int _base, _card, _accent, _detail;
  final bool lightMode;
  Color get surface => Color(_base);
  Color get card => Color(_card);
  Color get seed => Color(_accent);
  Color get detail => Color(_detail);
  Brightness get brightness => lightMode ? Brightness.light : Brightness.dark;
  Color get ink => Color.lerp(
    lightMode ? const Color(0xFF16181B) : Colors.white,
    seed,
    .06,
  )!;
  Color get muted => Color.lerp(ink, card, .26)!;
  Color get line => Color.lerp(card, ink, .14)!;
}

final _themes = <ReaderPalette, ThemeData>{};
ThemeData readerTheme([ReaderPalette palette = ReaderPalette.dark]) =>
    _themes.putIfAbsent(palette, () => _createTheme(palette));

ThemeData _createTheme(ReaderPalette p) {
  final c = ColorScheme.fromSeed(
    seedColor: p.seed,
    brightness: p.brightness,
    primary: p.seed,
    onPrimary: p.surface,
    secondary: p.detail,
    onSecondary: p.surface,
    surface: p.surface,
    onSurface: p.ink,
    onSurfaceVariant: p.muted,
    surfaceContainerLowest: p.surface,
    surfaceContainerLow: p.card,
    surfaceContainer: p.card,
    surfaceContainerHigh: Color.lerp(p.card, p.ink, .055),
    surfaceContainerHighest: Color.lerp(p.card, p.ink, .10),
    outlineVariant: p.line,
    outline: Color.lerp(p.card, p.ink, .58),
    surfaceTint: Colors.transparent,
  );
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: 'Vazirmatn',
    colorScheme: c,
  );
  final radius = BorderRadius.circular(16);
  final border = OutlineInputBorder(
    borderRadius: radius,
    borderSide: BorderSide(color: p.line),
  );
  return base.copyWith(
    scaffoldBackgroundColor: p.surface,
    appBarTheme: AppBarThemeData(
      backgroundColor: p.surface,
      foregroundColor: p.ink,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: base.textTheme.titleLarge!.copyWith(
        fontWeight: FontWeight.w700,
        fontSize: 19,
        color: p.ink,
      ),
    ),
    cardTheme: CardThemeData(
      color: p.card,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: p.line),
      ),
    ),
    dividerTheme: DividerThemeData(color: p.line, thickness: 1),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.card,
      dragHandleColor: p.muted,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: p.card,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: p.seed, width: 1.6),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    textTheme: base.textTheme.copyWith(
      titleLarge: base.textTheme.titleLarge!.copyWith(
        fontWeight: FontWeight.w700,
      ),
      titleMedium: base.textTheme.titleMedium!.copyWith(
        fontWeight: FontWeight.w700,
      ),
      headlineSmall: base.textTheme.headlineSmall!.copyWith(
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

class Wordmark extends StatelessWidget {
  const Wordmark({super.key});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: const Size.square(34),
          painter: _Seal(theme.colorScheme),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            'نویمَن',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineSmall,
          ),
        ),
      ],
    );
  }
}

class _Seal extends CustomPainter {
  const _Seal(this.colors);
  final ColorScheme colors;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 42);
    final leaf = Path()
      ..moveTo(2, 12)
      ..quadraticBezierTo(12, 11, 19, 18)
      ..lineTo(19, 36)
      ..quadraticBezierTo(11, 29, 2, 30)
      ..close();
    final stroke = Path()
      ..moveTo(5, 18)
      ..quadraticBezierTo(12, 18, 17, 23);
    canvas.save();
    for (var i = 0; i < 2; i++) {
      canvas.drawPath(leaf, Paint()..color = colors.primary);
      canvas.drawPath(
        stroke,
        Paint()
          ..color = colors.surface
          ..strokeWidth = 1.7
          ..style = PaintingStyle.stroke,
      );
      canvas.translate(42, 0);
      canvas.scale(-1, 1);
    }
    canvas.restore();
    final star = Path()
      ..moveTo(21, 0)
      ..quadraticBezierTo(22, 9, 29, 10)
      ..quadraticBezierTo(22, 11, 21, 19)
      ..quadraticBezierTo(20, 11, 13, 10)
      ..quadraticBezierTo(20, 9, 21, 0);
    canvas.drawPath(star, Paint()..color = colors.secondary);
  }

  @override
  bool shouldRepaint(_Seal old) => old.colors != colors;
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 4,
        height: 20,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(3),
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Text(text, style: Theme.of(context).textTheme.titleLarge),
      ),
    ],
  );
}
