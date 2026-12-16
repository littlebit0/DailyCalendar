import 'package:daily/core/calendar/event_display_filter.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final defaults = AppSettings();

  test('inactive only when no display condition applies', () {
    expect(calendarDisplayFilterActive(defaults, ''), isFalse);
    expect(calendarDisplayFilterActive(defaults, '   '), isFalse);
  });

  test('search alone stays active', () {
    expect(calendarDisplayFilterActive(defaults, '회의'), isTrue);
  });

  test('each non-search filter is active without a search query', () {
    expect(
      calendarDisplayFilterActive(
        defaults.copyWith(hiddenCategoryIds: ['basic']),
        '',
      ),
      isTrue,
    );
    expect(
      calendarDisplayFilterActive(
        defaults.copyWith(calendarDdayOnly: true),
        '',
      ),
      isTrue,
    );
    expect(
      calendarDisplayFilterActive(
        defaults.copyWith(calendarShowHolidays: false),
        '',
      ),
      isTrue,
    );
  });

  test('clearing search keeps other filters active', () {
    final settings = defaults.copyWith(
      hiddenCategoryIds: ['basic'],
      calendarDdayOnly: true,
    );
    expect(calendarDisplayFilterActive(settings, '회의'), isTrue);
    expect(calendarDisplayFilterActive(settings, ''), isTrue);
  });

  test('hidden ids of missing categories do not count', () {
    expect(
      calendarDisplayFilterActive(
        defaults.copyWith(hiddenCategoryIds: ['deleted-category']),
        '',
      ),
      isFalse,
    );
  });

  test('search also matches the full LMS course name (#1276)', () {
    const course = '[천안] 회로망론Ⅰ (HBJN2149 (1)) [2학기]';
    final event = CalendarEvent(
      id: 'lms:1',
      title: lmsEventTitle(course, '직렬회로 해석'),
      startAt: DateTime(2026, 9, 3),
      endAt: DateTime(2026, 9, 3),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime(2026, 9, 1),
      updatedAt: DateTime(2026, 9, 1),
      lms: LmsEventMetadata(
        schoolId: 'smu',
        ownerId: 'student@example.com',
        lmsUserId: '42',
        courseId: '123',
        courseTitle: course,
        activityType: 'assignment',
        activityId: '456',
        sourceUrl: 'https://ecampus.smu.ac.kr/mod/assign/view.php?id=456',
      ),
    );
    expect(event.title, '회로망론Ⅰ 직렬회로 해석');
    expect(filterVisibleCalendarEvents([event], defaults, 'hbjn2149'), [event]);
    expect(filterVisibleCalendarEvents([event], defaults, '2학기'), [event]);
    expect(filterVisibleCalendarEvents([event], defaults, '없는과목'), isEmpty);
  });
}
