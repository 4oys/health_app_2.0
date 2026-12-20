import 'package:flutter/material.dart';

@immutable
class AppColors {
  const AppColors({
    required this.background,
    required this.card,
    required this.cardOutline,
    required this.field,
    required this.green,
    required this.onGreen,
    required this.mint,
    required this.pale,
    required this.ink,
    required this.muted,
    required this.orange,
  });

  final Color background;
  final Color card;
  final Color cardOutline;
  final Color field;
  final Color green;
  final Color onGreen;
  final Color mint;
  final Color pale;
  final Color ink;
  final Color muted;
  final Color orange;

  static const light = AppColors(
    background: Color(0xFFF4F9F4),
    card: Color(0xFFEBFAF1),
    cardOutline: Color(0xFFC5DCD1),
    field: Color(0xFFFAFCF9),
    green: Color(0xFF006F51),
    onGreen: Colors.white,
    mint: Color(0xFFDCF8EB),
    pale: Color(0xFFD4ECE0),
    ink: Color(0xFF142033),
    muted: Color(0xFF52685C),
    orange: Color(0xFF9B4818),
  );

  static const dark = AppColors(
    background: Color(0xFF101714),
    card: Color(0xFF192520),
    cardOutline: Color(0xFF364A41),
    field: Color(0xFF1E2C26),
    green: Color(0xFF91C9AE),
    onGreen: Color(0xFF142C23),
    mint: Color(0xFF294538),
    pale: Color(0xFF30423A),
    ink: Color(0xFFE0ECE5),
    muted: Color(0xFFACC0B4),
    orange: Color(0xFFEDB18A),
  );
}

extension AppColorsContext on BuildContext {
  AppColors get colors => Theme.of(this).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;
}

enum NutrientStyle {
  protein(
    'Белки',
    Color(0xFFE7F0FD),
    Color(0xFF214F89),
    Color(0xFF293A50),
    Color(0xFFACC8EF),
  ),
  fat(
    'Жиры',
    Color(0xFFFFEFE3),
    Color(0xFF8A421C),
    Color(0xFF463329),
    Color(0xFFEDB18A),
  ),
  carbs(
    'Углеводы',
    Color(0xFFDCF8EB),
    Color(0xFF006F51),
    Color(0xFF294538),
    Color(0xFF91C9AE),
  );

  const NutrientStyle(
    this.label,
    this._lightBackground,
    this._lightForeground,
    this._darkBackground,
    this._darkForeground,
  );

  final String label;
  final Color _lightBackground;
  final Color _lightForeground;
  final Color _darkBackground;
  final Color _darkForeground;

  Color background(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? _darkBackground
      : _lightBackground;

  Color foreground(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? _darkForeground
      : _lightForeground;
}

ThemeData buildTheme([Brightness brightness = Brightness.light]) {
  final dark = brightness == Brightness.dark;
  final colors = dark ? AppColors.dark : AppColors.light;
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(13),
    borderSide: BorderSide(
      color: dark ? const Color(0xFF5C7568) : colors.cardOutline,
    ),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: colors.background,
    colorScheme: ColorScheme.fromSeed(
      seedColor: colors.green,
      brightness: brightness,
      primary: colors.green,
      onPrimary: colors.onGreen,
      surface: colors.field,
      onSurface: colors.ink,
      onSurfaceVariant: colors.muted,
      outline: dark ? const Color(0xFF6D8578) : null,
      outlineVariant: colors.cardOutline,
      surfaceContainerHigh: dark ? const Color(0xFF26362E) : null,
      secondaryContainer: dark ? colors.mint : null,
      onSecondaryContainer: dark ? colors.ink : null,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: colors.background,
      foregroundColor: colors.ink,
      surfaceTintColor: Colors.transparent,
    ),
    fontFamily: 'Roboto',
    textTheme: TextTheme(
      headlineMedium: TextStyle(
        fontSize: 25,
        fontWeight: FontWeight.w800,
        color: colors.ink,
      ),
      titleLarge: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w800,
        color: colors.ink,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: colors.ink,
      ),
      bodyMedium: TextStyle(fontSize: 14, color: colors.ink),
    ),
    cardTheme: CardThemeData(
      color: colors.card,
      elevation: 0,
      shape: AppCard.shape(colors),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.field,
      border: inputBorder,
      enabledBorder: inputBorder,
    ),
  );
}

class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.outline,
  });
  static const radius = BorderRadius.all(Radius.circular(16));
  static RoundedRectangleBorder shape(AppColors colors) =>
      RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: colors.cardOutline),
      );

  final Widget child;
  final EdgeInsets padding;
  final BorderSide? outline;
  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.card,
    shape: shape(context.colors).copyWith(side: outline),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: padding,
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}

class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.text,
    required this.onPressed,
    this.icon,
  });
  final String text;
  final VoidCallback? onPressed;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: 52,
    child: FilledButton.icon(
      onPressed: onPressed,
      icon: Icon(icon ?? Icons.arrow_forward, size: 20),
      label: Text(
        text,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
      style: FilledButton.styleFrom(
        backgroundColor: context.colors.green,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
    ),
  );
}
