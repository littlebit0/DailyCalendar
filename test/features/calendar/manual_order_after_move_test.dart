import 'package:daily/core/calendar/calendar_event_ordering.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/presentation/calendar_drop_handler.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/calendar/widgets/calendar_event_drag_layer.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

/// #1364, #1452: moving an event changes only orders the user made.
void main() {
  const hobby = EventCategory(id: 'hobby', label: '취미', colorValue: 0xff336699);
  final day = DateTime(2026, 7, 20);
  final next = DateTime(2026, 7, 21);
  DateTime at(int hour, [DateTime? date]) =>
      DateTime(2026, 7, (date ?? day).day, hour);

  Future<CalendarPageHarness> pump(
    WidgetTester tester,
    List<CalendarEvent> events, {
    List<String>? order,
    List<String> hiddenCategories = const [],
    WeekDayLayoutMode layout = WeekDayLayoutMode.list,
  }) => CalendarPageHarness.pump(
    tester,
    size: const Size(1440, 900),
    platform: TargetPlatform.macOS,
    view: CalendarViewMode.day,
    date: day,
    events: events,
    configure: (settings) => settings.copyWith(
      weekDayLayoutMode: layout,
      categories: [...settings.categories, hobby],
      hiddenCategoryIds: hiddenCategories,
      calendarManualEventOrders: {
        if (order != null)
          calendarDateKey(day): CalendarManualEventOrder(
            eventKeys: order,
            updatedAt: DateTime(2026, 7, 1),
            deviceId: 'test',
          ),
      },
    ),
  );

  /// The page's element is its own ref.
  (BuildContext, WidgetRef) scope(WidgetTester tester) {
    final element = tester.element(find.byType(MonthCalendarPage));
    return (element, element as WidgetRef);
  }

  /// Not awaited alone: the save waits for answers from outside fake time.
  Future<void> finish(WidgetTester tester, Future<void> drop) async {
    var done = false;
    final finished = drop.whenComplete(() => done = true);
    for (var i = 0; i < 20 && !done; i++) {
      await CalendarPageHarness.finishSaves(tester);
    }
    expect(done, isTrue);
    await finished;
    await tester.pumpAndSettle();
  }

  Future<void> dropOnDate(
    WidgetTester tester,
    CalendarEvent event,
    DateTime target, {
    int index = 0,
  }) async {
    final (context, ref) = scope(tester);
    await finish(
      tester,
      debugDropCalendarEventOnDate(
        context,
        ref,
        event,
        target,
        targetIndex: index,
      ),
    );
  }

  Future<void> dropAtTime(
    WidgetTester tester,
    CalendarEvent event,
    DateTime target,
  ) async {
    final (context, ref) = scope(tester);
    await finish(
      tester,
      debugDropCalendarEventAtTime(context, ref, event, target),
    );
  }

  final events = [
    pageEvent('A', at(9)),
    pageEvent('B', at(10)),
    pageEvent('C', at(11)),
    pageEvent('X', at(12)),
  ];

  testWidgets('the day an event leaves keeps its order', (tester) async {
    final page = await pump(tester, events, order: ['C', 'B', 'X', 'A']);
    await dropOnDate(tester, page.events['X'], next);
    expect(page.order(day), ['C', 'B', 'A']);
    expect(page.order(next), ['X']);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a day without an order gets none when an event leaves', (
    tester,
  ) async {
    final page = await pump(tester, events);
    await dropOnDate(tester, page.events['X'], next);
    expect(page.events['X'].startAt, at(12, next));
    expect(page.order(day), isNull);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('moving in the schedule to another day follows the same rules', (
    tester,
  ) async {
    final page = await pump(tester, events, order: ['C', 'B', 'X', 'A']);
    await dropAtTime(tester, page.events['X'], at(8, next));
    expect(page.events['X'].startAt, at(8, next));
    expect(page.order(day), ['C', 'B', 'A']);
    expect(page.order(next), isNull);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('hidden events keep their place on both days', (tester) async {
    final page = await pump(
      tester,
      [
        for (final event in events)
          event.id == 'B' ? event.copyWith(category: hobby) : event,
      ],
      order: ['C', 'B', 'X', 'A'],
      hiddenCategories: [hobby.id],
    );
    // Reordering the visible C, X, A to A, C, X.
    await dropOnDate(tester, page.events['A'], day);
    expect(page.order(day), ['A', 'C', 'B', 'X']);
    await dropOnDate(tester, page.events['X'], next);
    expect(page.order(day), ['A', 'C', 'B']);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('changing a time by dragging does not fix the day order', (
    tester,
  ) async {
    final page = await pump(tester, [
      pageEvent('A', at(9)),
      pageEvent('B', at(11)),
      pageEvent('C', at(13)),
    ], layout: WeekDayLayoutMode.schedule);
    final block = find
        .ancestor(
          of: find.textContaining('B', findRichText: true),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is CalendarEventDraggable && widget.event.id == 'B',
          ),
        )
        .first;
    final gesture = await liftEvent(tester, tester.getCenter(block));
    // One hour is 64px high.
    await gesture.moveBy(const Offset(0, -64));
    await tester.pump();
    await gesture.up();
    await CalendarPageHarness.finishSaves(tester);
    await tester.pumpAndSettle();
    expect(page.events['B'].startAt, at(10));
    expect(page.order(day), isNull);

    // Put down where it already is.
    await dropAtTime(tester, page.events['B'], at(10));
    expect(page.order(day), isNull);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('changing a time keeps the others of an ordered day', (
    tester,
  ) async {
    final page = await pump(tester, events, order: ['C', 'B', 'X', 'A']);
    await dropAtTime(tester, page.events['X'], at(8));
    expect(page.events['X'].startAt, at(8));
    expect(page.order(day)!.where((id) => id != 'X'), ['C', 'B', 'A']);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('reordering a list still stores the order', (tester) async {
    final page = await pump(tester, events);
    await dropOnDate(tester, page.events['X'], day, index: 1);
    expect(page.order(day), ['A', 'X', 'B', 'C']);
    await CalendarPageHarness.dispose(tester);
  });

  test('hidden keys follow the row they followed before', () {
    List<String> keep(List<String> shown, List<String> previous) =>
        calendarOrderKeepingHidden(shown, previous: previous);
    expect(keep(['b', 'a'], const []), ['b', 'a']);
    expect(keep(['b', 'a'], ['h', 'a', 'i', 'b']), ['h', 'b', 'a', 'i']);
    expect(keep(['m'], ['h', 'i']), ['h', 'i', 'm']);
  });
}
