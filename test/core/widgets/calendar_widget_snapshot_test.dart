import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ko'));

  test('builds month, today, and D-day widget data', () {
    final now = DateTime(2026, 7, 28, 10);
    final events = [
      _event(
        id: 'meeting',
        title: '회의',
        startAt: DateTime(2026, 7, 28, 11),
        completed: true,
      ),
      _event(
        id: 'private',
        title: '노출되면 안 되는 일정',
        startAt: DateTime(2026, 7, 28, 13),
      ),
      _event(
        id: 'dday',
        title: '출시',
        startAt: DateTime(2026, 8, 2),
        showDday: true,
      ),
    ];

    final snapshot = CalendarWidgetSnapshotBuilder.build(
      now: now,
      settings: AppSettings(language: AppLanguage.korean),
      gridStart: DateTime(2026, 6, 28),
      monthEvents: events,
      allEvents: events,
    );

    expect(snapshot['localeTag'], 'ko');
    expect(snapshot['themeMode'], AppThemeMode.system.name);
    expect(snapshot['design'], containsPair('markLight', 0xff14161a));
    final designed = CalendarWidgetSnapshotBuilder.build(
      now: now,
      settings: AppSettings(design: DailyDesign.rail),
      gridStart: DateTime(2026, 6, 28),
      monthEvents: events,
      allEvents: events,
    );
    expect(designed['design'], containsPair('markLight', 0xff0b6558));
    expect(snapshot['weekTitle'], '7월 26일 - 8월 1일');

    final todayEvents = (snapshot['todayEvents']! as List)
        .cast<Map<String, Object?>>();
    // A completed event goes last, as in the app's lists (#1270).
    expect(todayEvents.map((event) => event['title']), ['노출되면 안 되는 일정', '회의']);
    expect(todayEvents.last['eventId'], 'meeting');
    expect(todayEvents.last['completed'], isTrue);
    final scheduleEvents = (snapshot['scheduleEvents']! as List)
        .cast<Map<String, Object?>>();
    expect(scheduleEvents, hasLength(3));
    expect(scheduleEvents.first['startAt'], isA<int>());
    expect(scheduleEvents.first['endAt'], isA<int>());
    expect(scheduleEvents.first['allDay'], isFalse);

    final ddays = (snapshot['ddays']! as List).cast<Map<String, Object?>>();
    expect(ddays.single['title'], '출시');
    expect(ddays.single['daysRemaining'], 5);

    final days = (snapshot['monthDays']! as List).cast<Map<String, Object?>>();
    final today = days.singleWhere((day) => day['date'] == '2026-07-28');
    expect(today['isToday'], isTrue);
    expect(today['eventCount'], 2);
    final monthEvents = (today['events']! as List).cast<Map<String, Object?>>();
    expect(monthEvents.map((event) => event['title']), ['회의', '노출되면 안 되는 일정']);
    expect(monthEvents.first['eventId'], 'meeting');
    expect(monthEvents.first['completed'], isTrue);
  });

  test('excludes hidden categories, deleted events, and disabled holidays', () {
    const hidden = EventCategory(
      id: 'hidden',
      label: '숨김',
      colorValue: 0xff000000,
    );
    final now = DateTime(2026, 7, 28);
    final events = [
      _event(id: 'hidden', title: '숨김 일정', startAt: now, category: hidden),
      _event(
        id: 'holiday',
        title: '공휴일',
        startAt: now,
        category: EventCategory.holiday,
        holiday: true,
      ),
      _event(id: 'deleted', title: '삭제 일정', startAt: now, deletedAt: now),
    ];

    final snapshot = CalendarWidgetSnapshotBuilder.build(
      now: now,
      settings: AppSettings(
        language: AppLanguage.korean,
        hiddenCategoryIds: const ['hidden'],
        calendarShowHolidays: false,
      ),
      gridStart: DateTime(2026, 6, 28),
      monthEvents: events,
      allEvents: events,
    );

    expect(snapshot['todayEvents'], isEmpty);
    expect(snapshot['ddays'], isEmpty);
  });

  test('marks only events that have a system alarm (#1351)', () {
    final now = DateTime(2026, 7, 28);
    final event = _event(id: 'plain', title: '일정', startAt: now);
    final events = [
      event,
      event.copyWith(id: 'alarm', alarmEnabled: true),
      event.copyWith(
        id: 'series',
        alarmEnabled: true,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      ),
    ];

    final snapshot = CalendarWidgetSnapshotBuilder.build(
      now: now,
      settings: AppSettings(language: AppLanguage.korean),
      gridStart: DateTime(2026, 6, 28),
      monthEvents: events,
      allEvents: events,
    );

    final today = (snapshot['todayEvents']! as List)
        .cast<Map<String, Object?>>();
    expect(
      {for (final row in today) row['eventId']: row['alarm']},
      {'plain': null, 'alarm': true, 'series': null},
    );
  });

  test('lists holidays first in day lists (#1300)', () {
    final now = DateTime(2026, 7, 28);
    final early = _event(
      id: 'early',
      title: '이른 일정',
      startAt: DateTime(2026, 7, 27),
      endAt: DateTime(2026, 7, 30),
    ).copyWith(allDay: true);
    final events = [
      early,
      _event(
        id: 'holiday',
        title: '공휴일',
        startAt: now,
        endAt: DateTime(2026, 7, 29),
        category: EventCategory.holiday,
        holiday: true,
      ).copyWith(allDay: true),
    ];

    final snapshot = CalendarWidgetSnapshotBuilder.build(
      now: now,
      settings: AppSettings(language: AppLanguage.korean),
      gridStart: DateTime(2026, 6, 28),
      monthEvents: events,
      allEvents: events,
    );

    final todayEvents = (snapshot['todayEvents']! as List)
        .cast<Map<String, Object?>>();
    expect(todayEvents.map((event) => event['eventId']), ['holiday', 'early']);
    expect(todayEvents.first['holiday'], isTrue);
    final days = (snapshot['monthDays']! as List).cast<Map<String, Object?>>();
    final today = days.singleWhere((day) => day['date'] == '2026-07-28');
    expect(
      (today['events']! as List).cast<Map<String, Object?>>().map(
        (event) => event['eventId'],
      ),
      ['holiday', 'early'],
    );
  });

  test('keeps one occurrence id across a continuous multi-day event', () {
    final event = _event(
      id: 'trip',
      title: '여행',
      startAt: DateTime(2026, 7, 27),
      endAt: DateTime(2026, 7, 30),
    );

    final snapshot = CalendarWidgetSnapshotBuilder.build(
      now: DateTime(2026, 7, 28),
      settings: AppSettings(language: AppLanguage.korean),
      gridStart: DateTime(2026, 6, 28),
      monthEvents: [event],
      allEvents: [event],
    );
    final days = (snapshot['monthDays']! as List).cast<Map<String, Object?>>();
    final occurrenceIds = days
        .expand((day) => (day['events']! as List).cast<Map<String, Object?>>())
        .map((event) => event['id'])
        .toList();

    expect(occurrenceIds, ['trip', 'trip', 'trip']);
  });

  test('parses a pending widget Todo action', () {
    final action = CalendarWidgetTodoAction.fromMap({
      'token': 'widget-action-1',
      'eventId': 'meeting',
      'completed': true,
    });

    expect(action, isNotNull);
    expect(action!.token, 'widget-action-1');
    expect(action.eventId, 'meeting');
    expect(action.completed, isTrue);
  });
}

CalendarEvent _event({
  required String id,
  required String title,
  required DateTime startAt,
  DateTime? endAt,
  String? occurrenceId,
  EventCategory category = EventCategory.basic,
  bool showDday = false,
  bool holiday = false,
  bool completed = false,
  DateTime? deletedAt,
}) {
  return CalendarEvent(
    id: id,
    occurrenceId: occurrenceId,
    title: title,
    startAt: startAt,
    endAt: endAt ?? startAt.add(const Duration(hours: 1)),
    allDay: false,
    category: category,
    colorValue: category.colorValue,
    createdAt: startAt,
    updatedAt: startAt,
    showDday: showDday,
    holiday: holiday,
    completed: completed,
    deletedAt: deletedAt,
  );
}
