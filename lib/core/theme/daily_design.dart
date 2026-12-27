import 'package:flutter/material.dart';

import '../settings/app_settings.dart';

/// Colors of a redesigned appearance (docs/design/redesign). The classic
/// appearance has no tokens, so every reader falls back to its old value.
class DailyDesignTokens extends ThemeExtension<DailyDesignTokens> {
  const DailyDesignTokens({
    required this.design,
    required this.accent,
    required this.onAccent,
    required this.soft,
    required this.field,
    required this.hero,
    required this.background,
    required this.group,
    required this.surface,
    required this.ink,
    required this.sub,
    required this.dim,
    required this.line,
    this.markRadius = 16,
    Color? mark,
    Color? onMark,
    this.highlight,
    Color? accentText,
  }) : accentText = accentText ?? accent,
       mark = mark ?? accent,
       onMark = onMark ?? onAccent;

  static DailyDesignTokens? of(BuildContext context) =>
      Theme.of(context).extension<DailyDesignTokens>();

  static DailyDesignTokens? forDesign(
    DailyDesign design,
    Brightness brightness,
  ) => switch ((design, brightness)) {
    (DailyDesign.classic, _) => null,
    (DailyDesign.line, Brightness.light) => _lineLight,
    (DailyDesign.line, Brightness.dark) => _lineDark,
    (DailyDesign.twoPane, Brightness.light) => _twoPaneLight,
    (DailyDesign.twoPane, Brightness.dark) => _twoPaneDark,
    (DailyDesign.scroll, Brightness.light) => _scrollLight,
    (DailyDesign.scroll, Brightness.dark) => _scrollDark,
    (DailyDesign.rail, Brightness.light) => _railLight,
    (DailyDesign.rail, Brightness.dark) => _railDark,
  };

  static const _lineLight = DailyDesignTokens(
    design: DailyDesign.line,
    accent: Color(0xff14161a),
    onAccent: Colors.white,
    soft: Color(0xffeceef2),
    field: Color(0xfff2f3f7),
    hero: Color(0xff14161a),
    background: Colors.white,
    group: Color(0xfff2f3f7),
    surface: Colors.white,
    ink: Color(0xff14161a),
    sub: Color(0xff5b5f69),
    dim: Color(0xff6b6f7a),
    line: Color(0xffe3e4ea),
  );

  static const _lineDark = DailyDesignTokens(
    design: DailyDesign.line,
    accent: Color(0xfff5f5f7),
    onAccent: Color(0xff14161a),
    soft: Color(0xff34343a),
    field: Color(0xff2a2a2e),
    hero: Color(0xff1c1c1e),
    background: Colors.black,
    group: Colors.black,
    surface: Color(0xff1c1c1e),
    ink: Color(0xfff5f5f7),
    sub: Color(0xffb4b6c0),
    dim: Color(0xff8e919c),
    line: Color(0xff2f2f34),
  );

  static const _twoPaneLight = DailyDesignTokens(
    design: DailyDesign.twoPane,
    accent: Color(0xff14161a),
    onAccent: Colors.white,
    soft: Color(0xffeceef2),
    field: Color(0xfff2f3f7),
    hero: Color(0xff14161a),
    background: Colors.white,
    group: Color(0xfff2f3f7),
    surface: Colors.white,
    ink: Color(0xff14161a),
    sub: Color(0xff5b5f69),
    dim: Color(0xff6b6f7a),
    line: Color(0xffe3e4ea),
    markRadius: 8,
  );

  static const _twoPaneDark = DailyDesignTokens(
    design: DailyDesign.twoPane,
    accent: Color(0xfff5f5f7),
    onAccent: Color(0xff14161a),
    soft: Color(0xff3a3a40),
    field: Color(0xff3a3a40),
    hero: Color(0xff1c1c1e),
    background: Colors.black,
    group: Color(0xff1c1c1e),
    surface: Color(0xff2a2a2e),
    ink: Color(0xfff5f5f7),
    sub: Color(0xffb4b6c0),
    dim: Color(0xff9a9da8),
    line: Color(0xff3c3c42),
    markRadius: 8,
  );

  static const _scrollLight = DailyDesignTokens(
    design: DailyDesign.scroll,
    accent: Color(0xff14161a),
    onAccent: Colors.white,
    soft: Color(0xffeceef2),
    field: Color(0xfff2f3f7),
    hero: Color(0xff14161a),
    background: Colors.white,
    group: Color(0xfff2f3f7),
    surface: Colors.white,
    ink: Color(0xff14161a),
    sub: Color(0xff5b5f69),
    dim: Color(0xff6b6f7a),
    line: Color(0xffe3e4ea),
    markRadius: 4,
    mark: Color(0xffffd84d),
    onMark: Color(0xff14161a),
    highlight: Color(0xffffd84d),
  );

  static const _scrollDark = DailyDesignTokens(
    design: DailyDesign.scroll,
    accent: Color(0xffffd84d),
    onAccent: Color(0xff14161a),
    soft: Color(0xff34343a),
    field: Color(0xff2a2a2e),
    hero: Color(0xff1c1c1e),
    background: Colors.black,
    group: Color(0xff2a2a2e),
    surface: Color(0xff1c1c1e),
    ink: Color(0xfff5f5f7),
    sub: Color(0xffb4b6c0),
    dim: Color(0xff9a9da8),
    line: Color(0xff3c3c42),
    markRadius: 4,
    mark: Color(0xffffd84d),
    onMark: Color(0xff14161a),
    highlight: Color(0xff7a6414),
  );

  static const _railLight = DailyDesignTokens(
    design: DailyDesign.rail,
    accent: Color(0xff0b6558),
    onAccent: Colors.white,
    soft: Color(0xffe0f1ee),
    field: Color(0xfff2f3f7),
    hero: Color(0xff14161a),
    background: Colors.white,
    group: Color(0xfff2f3f7),
    surface: Colors.white,
    ink: Color(0xff14161a),
    sub: Color(0xff5b5f69),
    dim: Color(0xff6b6f7a),
    line: Color(0xffe3e4ea),
  );

  static const _railDark = DailyDesignTokens(
    design: DailyDesign.rail,
    accent: Color(0xff127a6b),
    accentText: Color(0xff6fdccb),
    onAccent: Colors.white,
    soft: Color(0xff0e332e),
    field: Color(0xff2a2a2e),
    hero: Color(0xff1c1c1e),
    background: Colors.black,
    group: Color(0xff141416),
    surface: Color(0xff1c1c1e),
    ink: Color(0xfff5f5f7),
    sub: Color(0xffb4b6c0),
    dim: Color(0xff9a9da8),
    line: Color(0xff2f2f34),
  );

  final DailyDesign design;
  final Color accent;

  /// The accent as text or a thin line on the background.
  final Color accentText;
  final Color onAccent;
  final Color soft;
  final Color field;
  final Color hero;
  final Color background;
  final Color group;
  final Color surface;
  final Color ink;
  final Color sub;
  final Color dim;
  final Color line;

  /// Corner radius of the mark on today's date.
  final double markRadius;
  final Color mark;
  final Color onMark;

  /// Marker drawn under the title of a day.
  final Color? highlight;

  @override
  DailyDesignTokens copyWith() => this;

  // Switching the design or the brightness is not a gradual change.
  @override
  DailyDesignTokens lerp(DailyDesignTokens? other, double t) =>
      t < 0.5 ? this : other ?? this;
}
