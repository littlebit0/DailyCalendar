import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:daily/features/calendar/widgets/edge_pull.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

/// #1490: a block near midnight is drawn whole, above the end of the day.
void main() {
  final day = DateTime(2026, 9, 16);
  DateTime at(int hour, int minute) => DateTime(2026, 9, 16, hour, minute);
  CalendarEvent due(int hour, int minute, {String id = 'due'}) =>
      pageEvent(id, at(hour, minute), length: Duration.zero);

  Finder block(String id) => find.byWidgetPredicate(
    (widget) => widget is CalendarEventDraggable && widget.event.id == id,
  );
  final grid = find.byKey(const ValueKey('schedule-time-scroll'));

  Future<CalendarPageHarness> pump(
    WidgetTester tester,
    List<CalendarEvent> events, {
    CalendarViewMode view = CalendarViewMode.day,
  }) async {
    final page = await CalendarPageHarness.pump(
      tester,
      size: const Size(390, 844),
      view: view,
      date: day,
      events: events,
      configure: (settings) =>
          settings.copyWith(weekDayLayoutMode: WeekDayLayoutMode.schedule),
    );
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)).first,
        )
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    return page;
  }

  // The end of the day, above the line that closes it.
  double midnight(WidgetTester tester) {
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: grid, matching: find.byType(Scrollable)).first,
    );
    expect(
      scroll.position.pixels,
      closeTo(scroll.position.maxScrollExtent, 0.01),
    );
    final inset = CalendarLineBar.insetOf(
      tester.element(find.byType(CalendarLineBar)),
    );
    return tester.getRect(grid).bottom - inset - edgeLineHeight;
  }

  for (final view in [CalendarViewMode.day, CalendarViewMode.week]) {
    for (final minute in [37, 50, 55, 59]) {
      testWidgets('${view.name}: 23:$minute is whole and can be tapped', (
        tester,
      ) async {
        await pump(tester, [due(23, minute)], view: view);
        final rect = tester.getRect(block('due'));
        expect(rect.height, 24);
        expect(rect.bottom, lessThanOrEqualTo(midnight(tester) + 0.01));
        // Near its lower edge, which used to be cut off.
        await tester.tapAt(rect.bottomCenter - const Offset(0, 3));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        if (view == CalendarViewMode.week) {
          expect(find.byType(EventDetailsPanel), findsOneWidget);
        }
        await CalendarPageHarness.dispose(tester);
      });
    }

    testWidgets('${view.name}: 23:20 and 23:59 do not overlap', (tester) async {
      await pump(tester, [due(23, 20, id: 'early'), due(23, 59)], view: view);
      expect(
        tester.getRect(block('early')).overlaps(tester.getRect(block('due'))),
        isFalse,
      );
      await CalendarPageHarness.dispose(tester);
    });
  }

  testWidgets('earlier blocks stay at their time', (tester) async {
    await pump(tester, [due(23, 30), due(22, 0, id: 'ten')]);
    final end = midnight(tester);
    expect(tester.getRect(block('due')).top, closeTo(end - 32 + 1, 0.01));
    expect(tester.getRect(block('ten')).top, closeTo(end - 128 + 1, 0.01));
    await CalendarPageHarness.dispose(tester);
  });

  Future<void> drag(WidgetTester tester, double dy) async {
    final gesture = await liftEvent(tester, tester.getCenter(block('due')));
    await gesture.moveBy(Offset(0, dy / 2));
    await tester.pump();
    await gesture.moveBy(Offset(0, dy / 2));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('a dragged 23:59 block takes the time it is put on', (
    tester,
  ) async {
    final page = await pump(tester, [due(23, 59)]);
    // From the top of the pulled-up block to the 20:00 line.
    final target = midnight(tester) - 4 * 64 + 1;
    await drag(tester, target - tester.getRect(block('due')).top);
    expect(page.events['due'].startAt, at(20, 0));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a 23:59 block put back keeps its time', (tester) async {
    final page = await pump(tester, [due(23, 59)]);
    await drag(tester, -4);
    expect(page.events['due'].startAt, at(23, 59));
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a 23:59 block can still move to 23:30', (tester) async {
    final page = await pump(tester, [due(23, 59)]);
    await drag(
      tester,
      // Aimed a little above the line; closer to the bottom keeps 23:59.
      midnight(tester) - 36 - tester.getRect(block('due')).top,
    );
    expect(page.events['due'].startAt, at(23, 30));
    await CalendarPageHarness.dispose(tester);
  });
}
