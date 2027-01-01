import 'package:daily/core/theme/daily_ui.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The button that opens the page [label] ('빠른 보기', '시간표', '잊모기' or
/// '설정'), in the bottom bar or header of a phone or the side bar of a wide
/// window.
Finder pageButton(String label) => find
    .byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
              widget.properties.button == true &&
              widget.properties.label == label ||
          widget is DailyIconAction && widget.tooltip == label,
      description: 'page button $label',
    )
    .first;

/// Picks the view [label] ('월간', '주간', '일간' or '빠른 보기') in the menu of the
/// calendar button of a phone, or with its own button in a wide window. Like a
/// tap, it leaves the frames after it to the test.
Future<void> openView(WidgetTester tester, String label) async {
  const names = {
    '월간': CalendarLineBarItem.month,
    '주간': CalendarLineBarItem.week,
    '일간': CalendarLineBarItem.day,
    '빠른 보기': CalendarLineBarItem.quickView,
  };
  final item = names[label]!;
  final bar = find.byType(CalendarLineBar);
  if (bar.evaluate().isEmpty) {
    await tester.tap(
      item.isView
          ? find.byKey(ValueKey('design-view-${item.name}'))
          : pageButton(label),
    );
    return;
  }
  // Held, the button opens its menu on every page.
  await tester.longPress(
    find.descendant(
      of: bar,
      matching: find.byIcon(Icons.calendar_month_outlined),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('calendar-view-${item.name}')));
}

/// The view that the calendar button of a phone names.
CalendarLineBarItem barView(WidgetTester tester) =>
    tester.widget<CalendarLineBar>(find.byType(CalendarLineBar)).view;
