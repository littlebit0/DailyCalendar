import 'package:daily/core/theme/daily_design.dart';
import 'package:daily/core/time/calendar_clock.dart';
import 'package:daily/features/calendar/widgets/calendar_month_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('today in an adjacent month cell stays readable, $brightness', (
      tester,
    ) async {
      final theme = ThemeData(brightness: brightness);
      await tester.pumpWidget(
        CalendarClockScope(
          now: () => DateTime(2027, 1, 1, 9),
          child: MaterialApp(
            theme: theme,
            home: Scaffold(
              body: CalendarMonthGrid(
                month: DateTime(2026, 12),
                selectedDate: DateTime(2026, 12, 31),
                events: const [],
                weekStartsOnMonday: true,
                showLunarDates: false,
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );

      Color? numberColor(String day) => tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(ValueKey('day-number-$day')),
              matching: find.byType(Text),
            ),
          )
          .style
          ?.color;
      final tokens = DailyDesignTokens.of(
        tester.element(find.byType(CalendarMonthGrid)),
      );
      expect(numberColor('2027-1-1'), tokens.onMark);
      expect(tokens.onMark, isNot(theme.colorScheme.outline));
      // Other adjacent-month dates stay dimmed.
      expect(numberColor('2027-1-2'), theme.colorScheme.outline);
    });
  }
}
