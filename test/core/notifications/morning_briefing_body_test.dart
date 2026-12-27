import 'package:daily/core/calendar/calendar_period_label.dart';
import 'package:daily/core/notifications/morning_briefing_body.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

CalendarEvent _event(
  String id,
  DateTime start,
  DateTime end, {
  bool allDay = false,
  bool completed = false,
  DateTime? deletedAt,
}) => CalendarEvent(
  id: id,
  title: id,
  startAt: start,
  endAt: end,
  allDay: allDay,
  category: EventCategory.values.first,
  colorValue: 0,
  createdAt: start,
  updatedAt: start,
  completed: completed,
  deletedAt: deletedAt,
);

String _clock24(DateTime value) =>
    calendarTimeLabel(value, locale: 'ko', use24HourTime: true);

void main() {
  setUpAll(() => initializeDateFormatting('ko'));

  final day = DateTime(2026, 12, 16);
  final briefingAt = DateTime(2026, 12, 16, 8);
  DateTime at(int hour, [int minute = 0, int dayOffset = 0]) =>
      DateTime(2026, 12, 16 + dayOffset, hour, minute);

  List<String> ids(List<CalendarEvent> events) =>
      remainingBriefingEvents(events, briefingAt).map((e) => e.id).toList();

  test('end 07:59 and 08:00 are excluded, 08:01 is kept', () {
    expect(
      ids([
        _event('0759', at(7), at(7, 59)),
        _event('0800', at(7), at(8)),
        _event('0801', at(7), at(8, 1)),
      ]),
      ['0801'],
    );
  });

  test('ongoing, later, all-day kept; all-day sorted first', () {
    expect(
      ids([
        _event('later', at(10), at(11)),
        _event('ongoing', at(7), at(9)),
        _event('allday', day, day.add(const Duration(days: 1)), allDay: true),
      ]),
      ['allday', 'ongoing', 'later'],
    );
  });

  test('completed and deleted stay excluded', () {
    expect(
      ids([
        _event('done', at(9), at(10), completed: true),
        _event('gone', at(9), at(10), deletedAt: at(6)),
      ]),
      isEmpty,
    );
  });

  test('zero-length events are dropped only before the briefing', () {
    expect(
      ids([
        _event('before', at(7, 59), at(7, 59)),
        _event('exact', at(8), at(8)),
        _event('after', at(23, 59), at(23, 59)),
      ]),
      ['exact', 'after'],
    );
  });

  test('overnight events keep the dates outside the briefing day', () {
    final fromYesterday = _event('a', at(23, 0, -1), at(9));
    final intoTomorrow = _event('b', at(23), at(1, 0, 1));
    final endedOvernight = _event('c', at(23, 0, -1), at(7));
    expect(ids([fromYesterday, intoTomorrow, endedOvernight]), ['a', 'b']);
    expect(
      briefingTimeRange(fromYesterday, day, clock: _clock24),
      '12/15 23:00~09:00',
    );
    expect(
      briefingTimeRange(intoTomorrow, day, clock: _clock24),
      '23:00~12/17 01:00',
    );
  });

  test('time label shows start and end, or one time when equal', () {
    expect(
      briefingTimeRange(_event('x', at(7), at(9)), day, clock: _clock24),
      '07:00~09:00',
    );
    expect(
      briefingTimeRange(
        _event('x', at(23, 59), at(23, 59)),
        day,
        clock: _clock24,
      ),
      '23:59',
    );
  });

  test('times follow the 12-hour setting', () {
    String clock12(DateTime value) =>
        calendarTimeLabel(value, locale: 'ko', use24HourTime: false);
    expect(
      briefingTimeRange(_event('x', at(9), at(15)), day, clock: clock12),
      '오전 9:00~오후 3:00',
    );
    expect(
      briefingTimeRange(_event('x', at(23), at(1, 0, 1)), day, clock: clock12),
      '오후 11:00~12/17 오전 1:00',
    );
  });
}
