import 'package:flutter/material.dart';

import '../../../core/theme/daily_ui.dart';

Widget settingsDialogTitle(
  String title,
  IconData icon, {
  Color color = DailyUi.primary,
}) {
  return Row(
    children: [
      DailySettingsIcon(icon: icon, color: color),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: 0,
          ),
        ),
      ),
    ],
  );
}
