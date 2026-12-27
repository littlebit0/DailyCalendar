import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/time/calendar_clock.dart';

/// The redesigned month picker: one year of months below the calendar title.
Future<DateTime?> showDesignMonthPicker(
  BuildContext context,
  DateTime month, {
  double left = 0,
}) => showDialog<DateTime>(
  // The seasonal picture turns the colors around the title white.
  context: Navigator.of(context, rootNavigator: true).context,
  builder: (_) => _DesignMonthPicker(month: month, left: left),
);

class _DesignMonthPicker extends StatefulWidget {
  const _DesignMonthPicker({required this.month, required this.left});

  final DateTime month;

  /// Width of the side bar beside the calendar title.
  final double left;

  @override
  State<_DesignMonthPicker> createState() => _DesignMonthPickerState();
}

class _DesignMonthPickerState extends State<_DesignMonthPicker> {
  late int _year = widget.month.year;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context)!;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final today = CalendarClock.todayOf(context);
    return Dialog(
      alignment: AlignmentDirectional.topStart,
      insetPadding: EdgeInsets.fromLTRB(12 + widget.left, 48, 12, 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: context.tr('이전 해'),
                    onPressed: () => setState(() => _year--),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Semantics(
                      header: true,
                      liveRegion: true,
                      child: Text(
                        context.tr('{year}년', args: {'year': _year}),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: context.tr('다음 해'),
                    onPressed: () => setState(() => _year++),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (var row = 0; row < 3; row++)
                Row(
                  children: [
                    for (var column = 1; column <= 4; column++)
                      Expanded(
                        child: _month(
                          context,
                          tokens,
                          locale,
                          today,
                          DateTime(_year, row * 4 + column),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _month(
    BuildContext context,
    DailyDesignTokens tokens,
    String locale,
    DateTime today,
    DateTime month,
  ) {
    bool isMonth(DateTime day) =>
        day.year == month.year && day.month == month.month;
    final selected = isMonth(widget.month);
    return Semantics(
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: TextButton(
          key: ValueKey('month-picker-${month.year}-${month.month}'),
          onPressed: () => Navigator.of(context).pop(month),
          style: TextButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            padding: EdgeInsets.zero,
            backgroundColor: selected ? tokens.accent : null,
            foregroundColor: selected ? tokens.onAccent : tokens.ink,
            shape: StadiumBorder(
              side: isMonth(today) && !selected
                  ? BorderSide(color: tokens.accent)
                  : BorderSide.none,
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              DateFormat.MMM(locale).format(month),
              style: TextStyle(
                fontSize: 17,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
