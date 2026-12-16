import 'package:daily/core/calendar/calendar_event_ordering.dart';
import 'package:daily/core/calendar/korean_holiday_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const work = EventCategory(id: 'work', label: '업무', colorValue: 0xff2563eb);
  const personal = EventCategory(
    id: 'personal',
    label: '개인',
    colorValue: 0xff10b981,
  );
  final earlyPersonal = _event(
    id: 'personal-early',
    title: '개인 일정',
    hour: 9,
    category: personal,
  );
  final lateWork = _event(
    id: 'work-late',
    title: '업무 일정',
    hour: 18,
    category: work,
  );

  test('category priority follows the saved category order before time', () {
    final sorted = sortedCalendarEvents(
      [earlyPersonal, lateWork],
      priority: CalendarEventSortPriority.category,
      categoryOrder: const ['work', 'personal'],
    );

    expect(sorted.map((event) => event.id), ['work-late', 'personal-early']);
  });

  test('time priority follows start time before category order', () {
    final sorted = sortedCalendarEvents(
      [lateWork, earlyPersonal],
      priority: CalendarEventSortPriority.time,
      categoryOrder: const ['work', 'personal'],
    );

    expect(sorted.map((event) => event.id), ['personal-early', 'work-late']);
  });

  test(
    'identical time and category use title and id as stable tie breakers',
    () {
      final first = _event(id: 'b', title: '가 일정', hour: 9, category: work);
      final second = _event(id: 'a', title: '나 일정', hour: 9, category: work);
      final sorted = sortedCalendarEvents(
        [second, first],
        priority: CalendarEventSortPriority.time,
        categoryOrder: const ['work'],
      );

      expect(sorted.map((event) => event.id), ['b', 'a']);
    },
  );

  test('date-specific manual order overrides the global priority', () {
    final sorted = sortedCalendarEvents(
      [earlyPersonal, lateWork],
      priority: CalendarEventSortPriority.time,
      categoryOrder: const ['work', 'personal'],
      manualOrder: const ['work-late', 'personal-early'],
    );

    expect(sorted.map((event) => event.id), ['work-late', 'personal-early']);
  });

  test('recurring occurrences use their occurrence id for manual order', () {
    final first = earlyPersonal.copyWith(
      occurrenceId: 'personal-early@2026-08-21T09:00:00.000',
    );
    final second = lateWork.copyWith(
      occurrenceId: 'work-late@2026-08-21T18:00:00.000',
    );
    final sorted = sortedCalendarEvents(
      [first, second],
      priority: CalendarEventSortPriority.time,
      categoryOrder: const ['work', 'personal'],
      manualOrder: [
        calendarEventOrderKey(second),
        calendarEventOrderKey(first),
      ],
    );

    expect(sorted.map(calendarEventOrderKey), [
      calendarEventOrderKey(second),
      calendarEventOrderKey(first),
    ]);
  });

  group('completed events go last (#1270)', () {
    final noon = _event(id: 'work-noon', title: '점심', hour: 12, category: work);
    List<String> ids(
      List<CalendarEvent> events,
      CalendarEventSortPriority priority, {
      List<String> manualOrder = const [],
      bool completedLast = true,
    }) => sortedCalendarEvents(
      events,
      priority: priority,
      categoryOrder: const ['work', 'personal'],
      manualOrder: manualOrder,
      completedLast: completedLast,
    ).map(calendarEventOrderKey).toList();

    test('time priority keeps time order inside each group', () {
      final events = [earlyPersonal.copyWith(completed: true), lateWork, noon];
      expect(ids(events, CalendarEventSortPriority.time), [
        'work-noon',
        'work-late',
        'personal-early',
      ]);
    });

    test('category priority keeps category order inside each group', () {
      final events = [
        earlyPersonal,
        lateWork.copyWith(completed: true),
        noon.copyWith(completed: true),
      ];
      expect(ids(events, CalendarEventSortPriority.category), [
        'personal-early',
        'work-noon',
        'work-late',
      ]);
    });

    test('manual order still applies inside each group', () {
      final events = [earlyPersonal, lateWork.copyWith(completed: true), noon];
      expect(
        ids(
          events,
          CalendarEventSortPriority.time,
          manualOrder: const ['work-late', 'work-noon', 'personal-early'],
        ),
        ['work-noon', 'personal-early', 'work-late'],
      );
    });

    test('reopening returns the event to its place', () {
      final events = [earlyPersonal, lateWork, noon];
      expect(ids(events, CalendarEventSortPriority.time), [
        'personal-early',
        'work-noon',
        'work-late',
      ]);
    });

    test('all completed keeps the normal order', () {
      final events = [
        lateWork.copyWith(completed: true),
        noon.copyWith(completed: true),
        earlyPersonal.copyWith(completed: true),
      ];
      expect(ids(events, CalendarEventSortPriority.time), [
        'personal-early',
        'work-noon',
        'work-late',
      ]);
    });

    test('recurring occurrences use their own completion', () {
      final done = earlyPersonal.copyWith(
        occurrenceId: 'personal-early@2026-08-21T09:00:00.000',
        completed: true,
      );
      final open = earlyPersonal.copyWith(
        occurrenceId: 'personal-early@2026-08-22T09:00:00.000',
        startAt: DateTime(2026, 8, 22, 9),
        endAt: DateTime(2026, 8, 22, 10),
      );
      expect(ids([done, open], CalendarEventSortPriority.time), [
        'personal-early@2026-08-22T09:00:00.000',
        'personal-early@2026-08-21T09:00:00.000',
      ]);
    });

    test('schedule mode can keep time order', () {
      final events = [earlyPersonal.copyWith(completed: true), lateWork];
      expect(
        ids(events, CalendarEventSortPriority.time, completedLast: false),
        ['personal-early', 'work-late'],
      );
    });
  });

  test('manual order saved with the legacy Christmas id still applies', () {
    final christmas = KoreanHolidayService()
        .holidayEventsInRange(DateTime(2026, 12, 25), DateTime(2026, 12, 26))
        .single;
    final morning = _event(
      id: 'morning',
      title: '아침 일정',
      hour: 9,
      category: work,
    );
    const legacyOrder = ['morning', 'kr-holiday-2026-12-25-기독탄신일'];

    final sorted = sortedCalendarEvents(
      [christmas, morning],
      priority: CalendarEventSortPriority.category,
      categoryOrder: const ['holiday', 'work'],
      manualOrder: legacyOrder,
    );
    expect(sorted.map((event) => event.id), [
      'morning',
      'kr-holiday-2026-12-25-성탄절',
    ]);

    // A current id stored alongside the legacy one keeps its own position.
    final reordered = sortedCalendarEvents(
      [morning, christmas],
      priority: CalendarEventSortPriority.category,
      categoryOrder: const ['holiday', 'work'],
      manualOrder: const [
        'kr-holiday-2026-12-25-기독탄신일',
        'morning',
        'kr-holiday-2026-12-25-성탄절',
      ],
    );
    expect(reordered.map((event) => event.id), [
      'morning',
      'kr-holiday-2026-12-25-성탄절',
    ]);
  });
}

CalendarEvent _event({
  required String id,
  required String title,
  required int hour,
  required EventCategory category,
}) {
  final start = DateTime(2026, 8, 21, hour);
  return CalendarEvent(
    id: id,
    title: title,
    startAt: start,
    endAt: start.add(const Duration(hours: 1)),
    allDay: false,
    category: category,
    colorValue: category.colorValue,
    createdAt: start,
    updatedAt: start,
  );
}
