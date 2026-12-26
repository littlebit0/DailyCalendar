import 'package:daily/features/calendar/widgets/calendar_month_grid.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
    for (final shown in [false, true]) {
      testWidgets('a ${kind.name} drag from an adjacent-month cell, '
          'dates shown=$shown', (tester) async {
        final ranges = <(DateTime, DateTime)>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 700,
                height: 420,
                child: CalendarMonthGrid(
                  month: DateTime(2026, 10),
                  selectedDate: DateTime(2026, 10, 1),
                  events: const [],
                  weekStartsOnMonday: false,
                  showLunarDates: false,
                  showAdjacentMonthDates: shown,
                  onDateSelected: (_) {},
                  onDateRangeSelected: (start, end) async =>
                      ranges.add((start, end)),
                ),
              ),
            ),
          ),
        );
        Offset cell(String day) =>
            tester.getCenter(find.byKey(ValueKey('day-cell-$day')));

        final drag = await tester.startGesture(cell('2026-9-28'), kind: kind);
        if (kind == PointerDeviceKind.touch) {
          await tester.pump(const Duration(seconds: 1));
        }
        await drag.moveTo(cell('2026-10-1'));
        await tester.pump();
        await drag.moveTo(cell('2026-10-2'));
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();

        expect(
          ranges,
          shown ? [(DateTime(2026, 9, 28), DateTime(2026, 10, 2))] : isEmpty,
        );
      });
    }
  }
}
