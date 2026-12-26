import 'dart:convert';

import 'package:daily/core/calendar_import/calendar_import_models.dart';
import 'package:daily/core/calendar_import/google_calendar_source.dart';
import 'package:daily/core/calendar_import/imported_recurrence.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/events/data/recurrence_expander.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

// 01:00 on the device is still the day before in Los Angeles, and 23:00 is
// already the day after in Auckland, wherever these tests run between the two.
const _west = 'America/Los_Angeles';
const _east = 'Pacific/Auckland';

/// #1346
void main() {
  RecurrenceRule read(
    String rule,
    DateTime start, {
    String? zone,
    bool allDay = false,
  }) =>
      importedRecurrence(rule, startAt: start, allDay: allDay, timeZone: zone);

  test('older zone names are known and the notification zone stays', () {
    // Runs first: the zones are loaded once.
    tz_data.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Seoul'));
    for (final id in ['UTC', 'GMT', 'Asia/Calcutta', 'US/Pacific', _west]) {
      expect(calendarImportZone(id), isNotNull, reason: id);
    }
    expect(calendarImportZone('Nowhere/Unknown'), isNull);
    expect(tz.local.name, 'Asia/Seoul');
  });

  test('the weekday moves with the date of the start', () {
    final tuesday = DateTime(2026, 11, 3, 1);
    final west = read('RRULE:FREQ=WEEKLY;BYDAY=MO', tuesday, zone: _west);
    expect(west.byDay, ['TU']);
    expect(_days(tuesday, west, 3), ['11-03', '11-10', '11-17']);

    final monday = DateTime(2026, 11, 2, 23);
    final east = read('FREQ=WEEKLY;BYDAY=TU,SU', monday, zone: _east);
    expect(east.byDay, ['MO', 'SA']);
    expect(_days(monday, east, 4), ['11-02', '11-07', '11-09', '11-14']);
  });

  test('every other week keeps the weeks of the source', () {
    // Los Angeles: Monday 11-02 and Sunday 11-08, then 11-16 and 11-22.
    final start = DateTime(2026, 11, 3, 1);
    final rule = read('FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,SU', start, zone: _west);
    expect(_days(start, rule, 4), ['11-03', '11-09', '11-17', '11-23']);
  });

  test('the same date in both zones leaves the rule as it is', () {
    final start = DateTime(2026, 11, 3, 9);
    for (final text in [
      'FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,TH',
      'FREQ=MONTHLY;BYDAY=1TU',
      'FREQ=YEARLY;BYMONTH=11;BYMONTHDAY=3',
    ]) {
      final rule = read(text, start);
      expect(rule.rawRule, isNull);
      expect(rule.detailsJson, read(text, start, allDay: true).detailsJson);
    }
    expect(read('FREQ=MONTHLY;BYDAY=1TU', start).byDay, ['1TU']);
  });

  test('month days move when every month has both days', () {
    final start = DateTime(2026, 11, 16, 1);
    final explicit = read('FREQ=MONTHLY;BYMONTHDAY=15', start, zone: _west);
    expect(explicit.byMonthDay, [16]);
    final implied = read('FREQ=MONTHLY', start, zone: _west);
    expect(implied.isRepeating, isTrue);
    expect(implied.hasDetails, isFalse);
    expect(_days(start, implied, 3), ['11-16', '12-16', '01-16']);

    // The 1st in Auckland is the last day of the month here.
    final last = DateTime(2026, 11, 30, 23);
    final first = read('FREQ=MONTHLY', last, zone: _east);
    expect(_days(last, first, 4), ['11-30', '12-31', '01-31', '02-28']);

    // October 31 in Los Angeles is November 1 here, every year.
    final yearly = DateTime(2026, 11, 1, 0, 30);
    final date = read('FREQ=YEARLY', yearly, zone: _west);
    expect(date.isRepeating, isTrue);
    expect(_days(yearly, date, 2), ['11-01', '11-01']);
  });

  test('a rule that cannot move is kept as unsupported text', () {
    for (final (text, start) in [
      ('FREQ=MONTHLY;BYDAY=1MO', DateTime(2026, 11, 3, 1)),
      ('FREQ=MONTHLY;BYDAY=MO;BYSETPOS=1', DateTime(2026, 11, 3, 1)),
      ('FREQ=WEEKLY;BYDAY=MO;BYMONTH=11', DateTime(2026, 11, 3, 1)),
      ('FREQ=DAILY;BYMONTH=11', DateTime(2026, 11, 3, 1)),
      // The day after the 30th is not one date.
      ('FREQ=MONTHLY', DateTime(2027, 1, 31, 1)),
      ('FREQ=MONTHLY;INTERVAL=2;BYMONTHDAY=-1', DateTime(2026, 12, 1, 1)),
      // February 28 is followed by the 29th only in leap years.
      ('FREQ=YEARLY', DateTime(2027, 3, 1, 1)),
    ]) {
      final rule = read('RRULE:$text', start, zone: _west);
      expect(rule.isRepeating, isFalse, reason: text);
      expect(rule.rawRule, text);
    }
  });

  group('UNTIL', () {
    test('ends with the last occurrence that is not past it', () {
      final start = DateTime(2026, 11, 3, 1);
      // Half an hour before the fourth occurrence, on its device date.
      final until = _utc(DateTime(2026, 11, 6, 0, 30));
      for (final zone in [null, _west]) {
        final rule = read('FREQ=DAILY;UNTIL=$until', start, zone: zone);
        expect(rule.until, DateTime(2026, 11, 5), reason: '$zone');
        expect(_days(start, rule, 9), ['11-03', '11-04', '11-05']);
      }
      final exact = _utc(DateTime(2026, 11, 6, 1));
      expect(
        read('FREQ=DAILY;UNTIL=$exact', start, zone: _west).until,
        DateTime(2026, 11, 6),
      );
    });

    test('without Z is a wall clock of the source zone', () {
      final start = DateTime(2026, 10, 24, 9);
      final local = read('FREQ=DAILY;UNTIL=20261026T235959', start);
      expect(local.until, DateTime(2026, 10, 26));

      // Los Angeles 11-04 evening is the occurrence of 11-05 here.
      final early = DateTime(2026, 11, 3, 1);
      final west = read('FREQ=DAILY;UNTIL=20261104T235959', early, zone: _west);
      expect(_days(early, west, 9), ['11-03', '11-04', '11-05']);
      final date = read('FREQ=DAILY;UNTIL=20261104', early, zone: _west);
      expect(_days(early, date, 9), ['11-03', '11-04', '11-05']);
    });

    test('never removes the start itself', () {
      final start = DateTime(2026, 11, 3, 9);
      final rule = read('FREQ=DAILY;UNTIL=20261101T000000', start);
      expect(_days(start, rule, 9), ['11-03']);
    });

    test('of an all-day series is a date', () {
      final start = DateTime(2026, 11, 3);
      for (final (text, zone) in [
        ('20261105', null),
        // The Android provider stores all-day series in UTC.
        ('20261105T000000Z', 'UTC'),
      ]) {
        final rule = read(
          'FREQ=DAILY;UNTIL=$text',
          start,
          allDay: true,
          zone: zone,
        );
        expect(rule.until, DateTime(2026, 11, 5), reason: text);
      }
    });
  });

  test('a cancelled Google occurrence is excluded on its moved day', () async {
    Map<String, Object?> at(DateTime device) => {
      'dateTime': device.toUtc().toIso8601String(),
      'timeZone': _west,
    };
    final start = DateTime(2026, 11, 3, 1);
    final items = [
      {
        'id': 'weekly',
        'summary': 'weekly',
        'start': at(start),
        'end': at(DateTime(2026, 11, 3, 2)),
        'recurrence': ['RRULE:FREQ=WEEKLY;BYDAY=MO'],
      },
      {
        'id': 'weekly_2',
        'status': 'cancelled',
        'recurringEventId': 'weekly',
        'originalStartTime': at(DateTime(2026, 11, 10, 1)),
      },
    ];
    final events =
        await GoogleCalendarSource(
          authService: _FakeAuth(),
          httpClient: MockClient(
            (_) async => http.Response(jsonEncode({'items': items}), 200),
          ),
        ).loadEvents(const [
          ImportableCalendar(
            id: 'c',
            title: 'c',
            provider: CalendarImportProvider.google,
          ),
        ]);
    final series = events.single;
    expect(series.excludedDates, [DateTime(2026, 11, 10)]);
    final rule = importedRecurrence(
      series.recurrenceRule,
      startAt: series.startAt,
      allDay: series.allDay,
      timeZone: series.timeZone,
    ).copyWith(excludedDates: series.excludedDates);
    expect(_days(start, rule, 2), ['11-03', '11-17']);
  });
}

String _utc(DateTime device) =>
    '${device.toUtc().toIso8601String().substring(0, 19).replaceAll(RegExp('[-:]'), '')}Z';

/// Month-day of the first [take] occurrences, all at the start's time.
List<String> _days(DateTime start, RecurrenceRule rule, int take) {
  final event = CalendarEvent(
    id: 'series',
    title: 'series',
    startAt: start,
    endAt: start.add(const Duration(minutes: 30)),
    allDay: false,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    recurrence: rule,
    createdAt: start,
    updatedAt: start,
  );
  final found = RecurrenceExpander()
      .expand(event, start, DateTime(start.year + 2))
      .take(take);
  return [
    for (final occurrence in found)
      () {
        final at = occurrence.startAt;
        expect((at.hour, at.minute), (start.hour, start.minute));
        final month = '${at.month}'.padLeft(2, '0');
        return '$month-${'${at.day}'.padLeft(2, '0')}';
      }(),
  ];
}

class _FakeAuth extends GoogleDriveAuthService {
  _FakeAuth() : super(useDesktopOAuth: false);

  @override
  Future<Map<String, String>?> authorizationHeadersForScopes(
    Iterable<String> requestedScopes, {
    bool promptIfNecessary = false,
  }) async => const {'Authorization': 'Bearer test-token'};
}
