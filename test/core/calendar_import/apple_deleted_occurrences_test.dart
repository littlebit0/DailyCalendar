import 'package:daily/core/calendar_import/calendar_import_models.dart';
import 'package:daily/core/calendar_import/imported_recurrence.dart';
import 'package:daily/core/calendar_import/native_calendar_source.dart';
import 'package:daily/features/events/data/recurrence_expander.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

/// #1420: iOS sends the times a series really has; the rule must not bring
/// back what was deleted or moved.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// The event as the iOS code sends it, read by the real channel code.
  Future<ExternalCalendarEvent> fromIos(
    String rule,
    List<DateTime> starts, {
    bool allDay = false,
    String? timeZone,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    const channel = MethodChannel('daily/calendar_import_test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        {
          'sourceId': 's',
          'calendarId': 'c',
          'title': 's',
          'startMilliseconds': starts.first.millisecondsSinceEpoch,
          'endMilliseconds': starts.first
              .add(const Duration(minutes: 30))
              .millisecondsSinceEpoch,
          'allDay': allDay,
          'recurrenceRule': 'RRULE:$rule',
          'timeZone': timeZone,
          'occurrenceRuns': [
            for (final start in starts) ...[
              start.millisecondsSinceEpoch,
              0,
              1,
            ],
          ],
        },
      ],
    );
    try {
      return (await NativeCalendarSource(channel: channel).loadEvents(const [
        ImportableCalendar(
          id: 'c',
          title: 'c',
          provider: CalendarImportProvider.apple,
        ),
      ])).single;
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    }
  }

  RecurrenceRule stored(ExternalCalendarEvent event) =>
      keepingSourceOccurrences(
        importedRecurrence(
          event.recurrenceRule,
          startAt: event.startAt,
          allDay: event.allDay,
          timeZone: event.timeZone,
        ),
        event,
      );

  List<DateTime> days(ExternalCalendarEvent event, DateTime end) => [
    for (final occurrence in RecurrenceExpander().expand(
      CalendarEvent(
        id: 's',
        title: 's',
        startAt: event.startAt,
        endAt: event.endAt,
        allDay: event.allDay,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        recurrence: stored(event),
        createdAt: event.startAt,
        updatedAt: event.startAt,
      ),
      event.startAt,
      end,
    ))
      occurrence.startAt,
  ];

  List<DateTime> weekly(DateTime start, int count, {Set<int> without = const {}}) =>
      [
        for (var week = 0; week < count; week++)
          if (!without.contains(week))
            DateTime(
              start.year,
              start.month,
              start.day + 7 * week,
              start.hour,
            ),
      ];

  // Mondays, across the autumn change of daylight saving in New York.
  final monday = DateTime(2026, 10, 19, 10);

  test('a deleted occurrence in the middle stays deleted', () async {
    for (final start in [monday, DateTime(2026, 10, 19)]) {
      final allDay = start.hour == 0;
      final starts = weekly(start, 200, without: {2, 7});
      final event = await fromIos(
        'FREQ=WEEKLY;BYDAY=MO',
        starts,
        allDay: allDay,
      );
      expect(stored(event).excludedDates, [
        DateTime(2026, 11, 2),
        DateTime(2026, 12, 7),
      ]);
      // The series itself goes on after the last time that was read.
      expect(stored(event).until, isNull);
      expect(
        days(event, starts[20].add(const Duration(minutes: 1))),
        starts.take(21),
      );
    }
  });

  test('a series with nothing deleted keeps its rule', () async {
    for (final rule in ['FREQ=WEEKLY;COUNT=10', 'FREQ=WEEKLY']) {
      final event = await fromIos(rule, weekly(monday, 10));
      expect(stored(event).excludedDates, isEmpty);
      expect(stored(event).until, isNull);
      expect(stored(event).count, rule.contains('COUNT') ? 10 : null);
    }
  });

  test('a counted series ends at its real last occurrence', () async {
    // Of ten, the first, the fifth and the last were deleted.
    final starts = weekly(monday, 10, without: {0, 4, 9});
    final event = await fromIos('FREQ=WEEKLY;COUNT=10', starts);
    expect(stored(event).count, isNull);
    expect(stored(event).until, DateTime(2026, 12, 14));
    expect(days(event, DateTime(2028)), starts);
  });

  test('a dated series whose last occurrences were deleted ends earlier', () async {
    final starts = weekly(monday, 5, without: {3, 4});
    final event = await fromIos('FREQ=WEEKLY;UNTIL=20261117T000000Z', starts);
    expect(days(event, DateTime(2028)), starts);
  });

  test('times that shift with another zone\'s daylight saving are not '
      'mistaken for deleted ones', () async {
    calendarImportZone('Australia/Sydney');
    // 00:30 in Sydney from before to after both hemispheres change their
    // clocks, so the device date of an occurrence can differ from week to week.
    for (final zoneId in ['Australia/Sydney', 'America/Los_Angeles']) {
      final zone = tz.getLocation(zoneId);
      final starts = [
        for (var week = 0; week < 12; week++)
          DateTime.fromMillisecondsSinceEpoch(
            tz.TZDateTime(
              zone,
              2026,
              9,
              21 + 7 * week,
              0,
              30,
            ).millisecondsSinceEpoch,
          ),
      ];
      final all = await fromIos(
        'FREQ=WEEKLY;BYDAY=MO',
        starts,
        timeZone: zoneId,
      );
      expect(stored(all).excludedDates, isEmpty, reason: zoneId);

      final event = await fromIos('FREQ=WEEKLY;BYDAY=MO', [
        ...starts.take(8),
        ...starts.skip(9),
      ], timeZone: zoneId);
      final first = starts.first;
      expect(stored(event).excludedDates, [
        DateTime(first.year, first.month, first.day + 56),
      ], reason: zoneId);
    }
  });

  test('a rule Daily cannot repeat is still imported once', () async {
    final event = await fromIos('FREQ=YEARLY;BYWEEKNO=5', [
      DateTime(2026, 1, 26, 9),
      DateTime(2027, 2, 1, 9),
    ]);
    expect(stored(event).isRepeating, isFalse);
    expect(stored(event).rawRule, 'FREQ=YEARLY;BYWEEKNO=5');
  });
}
