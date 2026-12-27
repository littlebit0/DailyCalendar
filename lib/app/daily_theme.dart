import 'package:flutter/material.dart';
import '../core/settings/app_settings.dart';
import '../core/theme/daily_design.dart';
import '../core/theme/daily_ui.dart';

class DailyTheme {
  const DailyTheme._();

  static ThemeData light([DailyDesign design = DailyDesign.classic]) =>
      _withDesign(_classicLight(), design);

  static ThemeData dark([DailyDesign design = DailyDesign.classic]) =>
      _withDesign(_classicDark(), design);

  /// [base] in the colors and shapes of a redesigned appearance.
  static ThemeData _withDesign(ThemeData base, DailyDesign design) {
    final tokens = DailyDesignTokens.forDesign(design, base.brightness);
    if (tokens == null) return base;
    // A text accent is lighter than the filled one on a dark background.
    final onAccentText = tokens.accentText == tokens.accent
        ? tokens.onAccent
        : tokens.background;
    final scheme = base.colorScheme.copyWith(
      primary: tokens.accentText,
      onPrimary: onAccentText,
      primaryContainer: tokens.soft,
      onPrimaryContainer: tokens.accentText,
      secondary: tokens.accentText,
      onSecondary: onAccentText,
      secondaryContainer: tokens.soft,
      onSecondaryContainer: tokens.accentText,
      tertiary: tokens.accentText,
      onTertiary: onAccentText,
      tertiaryContainer: tokens.soft,
      onTertiaryContainer: tokens.accentText,
      surface: tokens.background,
      onSurface: tokens.ink,
      onSurfaceVariant: tokens.sub,
      outline: tokens.dim,
      outlineVariant: tokens.line,
      surfaceTint: Colors.transparent,
      surfaceContainerLowest: tokens.background,
      surfaceContainerLow: tokens.surface,
      surfaceContainer: tokens.surface,
      surfaceContainerHigh: tokens.surface,
      surfaceContainerHighest: tokens.soft,
    );
    final popupShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(28),
    );
    OutlineInputBorder field(BorderSide side) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: side,
    );
    final buttonStyle = ButtonStyle(
      shape: WidgetStateProperty.all(const StadiumBorder()),
    );
    return base.copyWith(
      extensions: [tokens],
      colorScheme: scheme,
      scaffoldBackgroundColor: tokens.background,
      canvasColor: tokens.surface,
      cardColor: tokens.surface,
      dividerColor: tokens.line,
      dividerTheme: DividerThemeData(color: tokens.line),
      textTheme: base.textTheme.apply(
        bodyColor: tokens.ink,
        displayColor: tokens.ink,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.surface,
        shape: popupShape,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.surface,
        modalBackgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: tokens.ink,
        contentTextStyle: TextStyle(color: tokens.background),
        actionTextColor: tokens.background,
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        shape: popupShape,
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: tokens.surface,
        shape: popupShape,
      ),
      appBarTheme: base.appBarTheme.copyWith(
        titleTextStyle: base.textTheme.titleMedium?.copyWith(
          color: tokens.ink,
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
      ),
      listTileTheme: ListTileThemeData(
        textColor: tokens.ink,
        iconColor: tokens.sub,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.field,
        border: field(BorderSide.none),
        enabledBorder: field(BorderSide.none),
        focusedBorder: field(BorderSide(color: tokens.accentText, width: 1.5)),
      ),
      filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
      outlinedButtonTheme: OutlinedButtonThemeData(style: buttonStyle),
    );
  }

  static ThemeData _classicLight() {
    const background = Color(0xfffbfbfd);
    const text = Color(0xff1f2328);
    const border = Color(0xffd8dce3);
    const primary = Color(0xff2f6fed);

    final colorScheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: Brightness.light,
      surface: background,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      fontFamily: 'Apple SD Gothic Neo',
      textTheme: const TextTheme(
        headlineMedium: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          color: text,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: text,
        ),
        bodyMedium: TextStyle(fontSize: 14, color: text),
        labelMedium: TextStyle(fontSize: 12, color: Color(0xff626a73)),
      ),
      dividerColor: border,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: primary, width: 1.4),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size.square(40),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }

  static ThemeData _classicDark() {
    const background = Color(0xff000000);
    const surfaceLowest = Color(0xff000000);
    const surfaceLow = Color(0xff050608);
    const surface = Color(0xff0a0b0d);
    const surfaceHigh = Color(0xff11141a);
    const surfaceHighest = Color(0xff1b2029);
    const text = Color(0xfff3f4f6);
    const border = Color(0xff232832);
    const primary = Color(0xff78a7ff);
    const popupShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(20)),
      side: DailyUi.darkPopupBorder,
    );

    final colorScheme =
        ColorScheme.fromSeed(
          seedColor: primary,
          brightness: Brightness.dark,
          surface: surface,
        ).copyWith(
          surfaceDim: surfaceLowest,
          surfaceBright: surfaceHighest,
          surfaceContainerLowest: surfaceLowest,
          surfaceContainerLow: surfaceLow,
          surfaceContainer: surface,
          surfaceContainerHigh: surfaceHigh,
          surfaceContainerHighest: surfaceHighest,
          outlineVariant: border,
        );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      canvasColor: surface,
      cardColor: surface,
      appBarTheme: const AppBarTheme(
        backgroundColor: surface,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: const CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: surface,
        shape: popupShape,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surface,
        modalBackgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          side: DailyUi.darkPopupBorder,
        ),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        shape: popupShape,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceHigh,
        contentTextStyle: const TextStyle(color: text),
        actionTextColor: primary,
      ),
      datePickerTheme: const DatePickerThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: popupShape,
      ),
      timePickerTheme: const TimePickerThemeData(
        backgroundColor: surface,
        shape: popupShape,
      ),
      listTileTheme: const ListTileThemeData(
        textColor: text,
        iconColor: Color(0xffc7ccd5),
      ),
      dividerTheme: const DividerThemeData(color: border),
      fontFamily: 'Apple SD Gothic Neo',
      textTheme: const TextTheme(
        headlineMedium: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          color: text,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: text,
        ),
        bodyMedium: TextStyle(fontSize: 14, color: text),
        labelMedium: TextStyle(fontSize: 12, color: Color(0xffb3bac5)),
      ),
      dividerColor: border,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: primary, width: 1.4),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size.square(40),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }
}
