import 'package:material_ui/material_ui.dart';

/// Colores de estado, aparte del color de marca para que no se confundan.
class StatusColors extends ThemeExtension<StatusColors> {
  const StatusColors({required this.ok, required this.warn, required this.bad});
  final Color ok, warn, bad;

  /// Verde hasta 75 %, ámbar hasta 90 %, rojo por encima.
  Color forPercent(double p) => p >= 90
      ? bad
      : p >= 75
      ? warn
      : ok;

  static StatusColors of(BuildContext c) =>
      Theme.of(c).extension<StatusColors>()!;

  @override
  StatusColors copyWith() => this;
  @override
  StatusColors lerp(StatusColors? other, double t) => other ?? this;
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF0E7C66),
        brightness: brightness,
      ).copyWith(
        surface: dark ? const Color(0xFF0F1513) : const Color(0xFFF5F7F6),
        surfaceContainerLow: dark ? const Color(0xFF18201D) : Colors.white,
      );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      helperMaxLines: 4,
      errorMaxLines: 3,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    extensions: [
      dark
          ? const StatusColors(
              ok: Color(0xFF4CC38A),
              warn: Color(0xFFF0B429),
              bad: Color(0xFFFF7A6B),
            )
          : const StatusColors(
              ok: Color(0xFF1A7F52),
              warn: Color(0xFFA86400),
              bad: Color(0xFFC4321F),
            ),
    ],
  );
}
