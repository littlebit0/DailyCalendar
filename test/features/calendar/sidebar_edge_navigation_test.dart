import 'package:daily/core/calendar/calendar_event_ordering.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

/// #1454: only the calendar's own edges turn the month during a drag.
void main() {
  final day = DateTime(2026, 9, 16);
  DateTime at(int hour) => DateTime(2026, 9, 16, hour);
  final sidebar = find.byKey(const ValueKey('calendar-event-sidebar'));
  Finder card(String id) => find.descendant(
    of: sidebar,
    matching: find.byWidgetPredicate(
      (widget) => widget is CalendarEventDraggable && widget.event.id == id,
    ),
  );

  for (final (name, size, platform) in [
    ('macOS', const Size(1440, 900), TargetPlatform.macOS),
    ('Android tablet', const Size(1280, 800), TargetPlatform.android),
  ]) {
    Future<CalendarPageHarness> pump(
      WidgetTester tester, {
      MonthNavigationMode mode = MonthNavigationMode.horizontal,
    }) => CalendarPageHarness.pump(
      tester,
      size: size,
      platform: platform,
      date: day,
      events: [
        pageEvent('A', at(9)),
        pageEvent('B', at(10)),
        pageEvent('M', at(11)),
      ],
      configure: (settings) => settings.copyWith(monthNavigationMode: mode),
    );
    DateTime month(CalendarPageHarness page) =>
        page.container.read(visibleMonthProvider);

    Future<void> dwell(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (final mode in MonthNavigationMode.values) {
      for (final grab in [40.0, 60.0, 70.0, 180.0]) {
        testWidgets('$name sidebar reorder held ${grab}px from the right '
            '(${mode.name})', (tester) async {
          final page = await pump(tester, mode: mode);
          final x = size.width - grab;
          final gesture = await liftEvent(
            tester,
            Offset(x, tester.getCenter(card('M')).dy),
          );
          await gesture.moveTo(Offset(x, tester.getRect(card('A')).top + 3));
          await dwell(tester);
          expect(month(page), DateTime(2026, 9));
          await gesture.up();
          await tester.pumpAndSettle();
          expect(page.events['M'].startAt, at(11));
          expect(page.order(day), ['M', 'A', 'B']);
          expect(page.settings.load().calendarManualEventOrders.keys, [
            calendarDateKey(day),
          ]);
          await CalendarPageHarness.dispose(tester);
        });
      }
    }

    testWidgets('$name sidebar bottom does not turn a vertical month', (
      tester,
    ) async {
      final page = await pump(tester, mode: MonthNavigationMode.vertical);
      final gesture = await liftEvent(tester, tester.getCenter(card('M')));
      await gesture.moveTo(
        Offset(size.width - 180, tester.getRect(sidebar).bottom - 5),
      );
      await dwell(tester);
      expect(month(page), DateTime(2026, 9));
      await gesture.cancel();
      await tester.pumpAndSettle();
      await CalendarPageHarness.dispose(tester);
    });

    for (final next in [true, false]) {
      testWidgets('$name calendar ${next ? 'right' : 'left'} edge still turns '
          'the month', (tester) async {
        final page = await pump(tester);
        final gesture = await liftEvent(tester, tester.getCenter(card('M')));
        await gesture.moveTo(
          Offset(
            next ? tester.getRect(sidebar).left - 20 : 20,
            size.height / 2,
          ),
        );
        await dwell(tester);
        expect(month(page).isAfter(DateTime(2026, 9)), next);
        expect(month(page).isBefore(DateTime(2026, 9)), !next);
        // Moving into the sidebar stops it.
        await gesture.moveTo(Offset(size.width - 20, size.height / 2));
        await tester.pump(const Duration(milliseconds: 300));
        final reached = month(page);
        await dwell(tester);
        expect(month(page), reached);
        await gesture.cancel();
        await tester.pumpAndSettle();
        await CalendarPageHarness.dispose(tester);
      });
    }
  }
}
