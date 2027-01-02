import 'package:material_ui/material_ui.dart';

import 'icons.dart';

/// Colores que no caben en [ColorScheme].
class StatusColors extends ThemeExtension<StatusColors> {
  const StatusColors({
    required this.ok,
    required this.warn,
    required this.bad,
    required this.accent,
    required this.raised,
  });

  /// De estado, aparte del ámbar de la marca para que no se confundan.
  final Color ok, warn, bad;

  /// El ámbar para letras e íconos: en claro es más oscuro, para que se lea.
  final Color accent;

  /// Lo que flota encima: botones redondos, barra de abajo, diálogos.
  final Color raised;

  /// Verde hasta 75 %, ámbar hasta 90 %, rojo por encima.
  Color forPercent(double p) => levelOf(p) ?? ok;

  /// Nulo mientras no haya nada que atender.
  Color? levelOf(double p) => p >= 90
      ? bad
      : p >= 75
      ? warn
      : null;

  static StatusColors of(BuildContext c) =>
      Theme.of(c).extension<StatusColors>()!;

  @override
  StatusColors copyWith() => this;
  @override
  StatusColors lerp(StatusColors? other, double t) => other ?? this;
}

/// Fondos de los íconos de las listas.
abstract final class Tint {
  static const blue = Color(0xFF3F68D8);
  static const violet = Color(0xFF7A56CF);
  static const teal = Color(0xFF14838F);
  static const green = Color(0xFF2A8556);
  static const red = Color(0xFFC43F5C);
  static const orange = Color(0xFFC2611B);
  static const slate = Color(0xFF5C6470);
}

const obsidian = Color(0xFF0D0F12);
const amber = Color(0xFFF5B62E);

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors = dark
      ? const StatusColors(
          ok: Color(0xFF46C07A),
          warn: Color(0xFFF0954A),
          bad: Color(0xFFFF7B72),
          accent: amber,
          raised: Color(0xFF1F2228),
        )
      : const StatusColors(
          ok: Color(0xFF187A42),
          warn: Color(0xFFA44C05),
          bad: Color(0xFFC12F2A),
          accent: Color(0xFF855700),
          raised: Colors.white,
        );
  final ink = dark ? const Color(0xFFF3F4F6) : const Color(0xFF14161A);
  final muted = dark ? const Color(0xFF9BA1AB) : const Color(0xFF5F6670);
  final track = dark ? const Color(0xFF2C3037) : const Color(0xFFE4E6EA);
  final group = dark ? const Color(0xFF181A1F) : Colors.white;
  final page = dark ? obsidian : const Color(0xFFF2F3F5);
  final tint = dark ? const Color(0xFF3A2E16) : const Color(0xFFFDEDCB);
  final scheme = ColorScheme.fromSeed(seedColor: amber, brightness: brightness)
      .copyWith(
        primary: amber,
        onPrimary: const Color(0xFF14161A),
        secondaryContainer: tint,
        onSecondaryContainer: colors.accent,
        surface: page,
        onSurface: ink,
        onSurfaceVariant: muted,
        surfaceContainerLowest: page,
        surfaceContainerLow: group,
        surfaceContainer: colors.raised,
        surfaceContainerHigh: colors.raised,
        surfaceContainerHighest: track,
        outline: muted,
        outlineVariant: dark
            ? const Color(0xFF2A2D33)
            : const Color(0xFFE6E8EB),
        error: colors.bad,
        onError: dark ? obsidian : Colors.white,
        surfaceTint: Colors.transparent,
      );
  // Con la letra del teléfono: los botones y las filas no la ponen solos.
  final text = ThemeData(brightness: brightness).textTheme.merge(
    TextTheme(
      headlineLarge: TextStyle(
        fontSize: 32,
        height: 38 / 32,
        fontWeight: FontWeight.w700,
        letterSpacing: -.7,
        color: ink,
      ),
      titleLarge: TextStyle(
        fontSize: 22,
        height: 28 / 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -.3,
        color: ink,
      ),
      titleMedium: TextStyle(
        fontSize: 17,
        height: 22 / 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -.2,
        color: ink,
      ),
      titleSmall: TextStyle(
        fontSize: 16,
        height: 21 / 16,
        fontWeight: FontWeight.w600,
        letterSpacing: -.1,
        color: ink,
      ),
      bodyLarge: TextStyle(
        fontSize: 16,
        height: 21 / 16,
        letterSpacing: 0,
        color: ink,
      ),
      bodyMedium: TextStyle(
        fontSize: 15,
        height: 20 / 15,
        letterSpacing: 0,
        color: ink,
      ),
      bodySmall: TextStyle(
        fontSize: 13,
        height: 18 / 13,
        letterSpacing: 0,
        color: muted,
      ),
      labelLarge: const TextStyle(
        fontSize: 15,
        height: 20 / 15,
        fontWeight: FontWeight.w600,
        letterSpacing: 0,
      ),
      labelSmall: const TextStyle(
        fontSize: 11,
        height: 14 / 11,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
      ),
    ),
  );
  const pill = StadiumBorder();
  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(14),
  );
  // Con línea abajo y no alrededor, la etiqueta se queda dentro del campo.
  UnderlineInputBorder field([Color? c]) => UnderlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: c == null ? BorderSide.none : BorderSide(color: c, width: 1.5),
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: page,
    textTheme: text,
    extensions: [colors],
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => const Icon(Ic.arrowLeft, size: 20),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: page,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: group,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: rounded,
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      space: 1,
      thickness: 1,
    ),
    listTileTheme: ListTileThemeData(
      titleTextStyle: text.bodyLarge,
      subtitleTextStyle: text.bodySmall,
      iconColor: muted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: pill,
        textStyle: text.labelLarge,
        minimumSize: const Size(64, 40),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: pill,
        side: BorderSide.none,
        backgroundColor: track,
        foregroundColor: ink,
        textStyle: text.labelLarge,
        minimumSize: const Size(64, 40),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: colors.accent,
        textStyle: text.labelLarge,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        side: const WidgetStatePropertyAll(BorderSide.none),
        shape: const WidgetStatePropertyAll(pill),
        textStyle: WidgetStatePropertyAll(text.labelLarge),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? tint : group,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? colors.accent : muted,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      side: BorderSide.none,
      shape: pill,
      labelStyle: text.labelLarge?.copyWith(
        color: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.selected) ? colors.accent : muted,
        ),
      ),
      color: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? tint : group,
      ),
    ),
    switchTheme: SwitchThemeData(
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? const Color(0xFF14161A)
            : Colors.white,
      ),
      trackColor: WidgetStateProperty.resolveWith((s) {
        final c = s.contains(WidgetState.selected)
            ? amber
            : dark
            ? const Color(0xFF4A505A)
            : const Color(0xFFA9AFB8);
        return s.contains(WidgetState.disabled) ? c.withValues(alpha: .4) : c;
      }),
    ),
    checkboxTheme: const CheckboxThemeData(
      checkColor: WidgetStatePropertyAll(Color(0xFF14161A)),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: colors.accent,
      thumbColor: colors.accent,
      inactiveTrackColor: track,
      activeTickMarkColor: Colors.transparent,
      inactiveTickMarkColor: Colors.transparent,
      trackHeight: 4,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: colors.accent,
      linearTrackColor: track,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: group,
      border: field(),
      enabledBorder: field(),
      focusedBorder: field(colors.accent),
      errorBorder: field(colors.bad),
      focusedErrorBorder: field(colors.bad),
      floatingLabelStyle: WidgetStateTextStyle.resolveWith(
        (s) => TextStyle(
          color: s.contains(WidgetState.error)
              ? colors.bad
              : s.contains(WidgetState.focused)
              ? colors.accent
              : muted,
        ),
      ),
      hintStyle: TextStyle(color: muted),
      helperMaxLines: 4,
      errorMaxLines: 3,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.accent,
      selectionHandleColor: colors.accent,
      selectionColor: amber.withValues(alpha: .3),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: colors.raised,
      shape: rounded,
      textStyle: text.bodyLarge,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.raised,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      titleTextStyle: text.titleLarge?.copyWith(fontSize: 20),
      contentTextStyle: text.bodyMedium,
    ),
    bannerTheme: MaterialBannerThemeData(
      backgroundColor: group,
      dividerColor: Colors.transparent,
      contentTextStyle: text.bodyMedium,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: rounded,
    ),
  );
}
