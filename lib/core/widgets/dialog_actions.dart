import 'package:flutter/material.dart';

import '../theme/daily_design.dart';

/// [actions] of a question, the way out of it first. The designs of the app
/// stack them as wide buttons with the way out below the answers.
List<Widget> dialogActions(BuildContext context, List<Widget> actions) {
  final tokens = DailyDesignTokens.of(context);
  if (tokens == null) return actions;
  const size = Size.fromHeight(50);
  Widget themed(Widget button, {Color? fill}) => Theme(
    data: Theme.of(context).copyWith(
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: size,
          backgroundColor: fill,
          foregroundColor: tokens.ink,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: size),
      ),
    ),
    child: button,
  );
  return [
    SizedBox(
      width: 320,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          for (final action in actions.skip(1))
            themed(action, fill: tokens.field),
          themed(
            actions.first,
            fill: actions.length == 1 ? tokens.field : null,
          ),
        ],
      ),
    ),
  ];
}
