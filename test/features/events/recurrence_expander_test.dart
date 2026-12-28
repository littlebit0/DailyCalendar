import 'dart:convert';
import 'dart:io';
import 'package:daily/core/calendar/calendar_event_movement.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:drift/native.dart';
import 'package:daily/features/events/data/recurrence_expander.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime fixtureDate(String value) => DateTime.parse('${value}T09:00:00');

void main() {
  test('daily and weekly repeats of a UTC start stay UTC', () {
    final start = DateTime.utc(2027, 3, 7, 2, 30);
    for (final frequency in [
      RecurrenceFrequency.daily,
      RecurrenceFrequency.weekly,
    ]) {
      final event = CalendarEvent(
        id: 'utc',
        title: '',
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: 1,
        recurrence: RecurrenceRule(frequency: frequency),
        createdAt: start,
        updatedAt: start,
      );
      final starts = [
        for (final occurrence in RecurrenceExpander().expand(
          event,
          DateTime.utc(2027, 3, 14),
          DateTime.utc(2027, 3, 22),
        ))
          occurrence.startAt,
      ];
      expect(
        starts,
        containsAll([
          DateTime.utc(2027, 3, 14, 2, 30),
          DateTime.utc(2027, 3, 21, 2, 30),
        ]),
      );
    }
  });

  final cases =
      jsonDecode(
            File(
              'test/fixtures/recurrence_anchor_cases.json',
            ).readAsStringSync(),
          )
          as List;
  final detailCases =
      jsonDecode(
            File(
              'test/fixtures/recurrence_detail_cases.json',
            ).readAsStringSync(),
          )
          as List;
  for (final item in detailCases) {
    test('shared detail fixture ${item['name']}', () async {
      final start = fixtureDate(item['start']);
      final event = CalendarEvent(
        id: item['name'],
        title: 'detail',
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: 1,
        createdAt: start,
        updatedAt: start,
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.values.byName(item['frequency']),
          interval: item['interval'],
          count: item['count'],
          until: item['until'] == null ? null : fixtureDate(item['until']),
          byDay: List<String>.from(item['byDay'] ?? const []),
          byMonthDay: List<int>.from(item['byMonthDay'] ?? const []),
          byMonth: List<int>.from(item['byMonth'] ?? const []),
          bySetPos: List<int>.from(item['bySetPos'] ?? const []),
          weekStart: item['weekStart'] == null
              ? null
              : RecurrenceRule.weekdayCodes.indexOf(item['weekStart']) + 1,
          excludedDates: [
            for (final d in item['excluded'] ?? []) fixtureDate(d),
          ],
        ),
      );
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repository = DriftEventRepository(db);
      try {
        await repository.save(event);
        final restored = (await repository.findById(event.id))!;
        // The conditions survive the SQLite round trip.
        expect(restored.recurrence.byDay, event.recurrence.byDay);
        expect(restored.recurrence.byMonthDay, event.recurrence.byMonthDay);
        expect(restored.recurrence.byMonth, event.recurrence.byMonth);
        expect(restored.recurrence.bySetPos, event.recurrence.bySetPos);
        expect(restored.recurrence.weekStart, event.recurrence.weekStart);
        final actual = RecurrenceExpander().expand(
          restored,
          fixtureDate(item['rangeStart']).subtract(const Duration(hours: 9)),
          fixtureDate(item['rangeEnd']),
        );
        expect(
          actual.map((e) => e.startAt.toIso8601String().substring(0, 10)),
          item['expected'],
        );
        for (final occurrence in actual) {
          expect(occurrence.startAt.hour, 9);
        }
      } finally {
        await db.close();
      }
    });
  }

  test('lastPlannedEnd follows a rule with conditions', () {
    final start = fixtureDate('2026-10-05');
    CalendarEvent event(RecurrenceRule rule) => CalendarEvent(
      id: 'end',
      title: 'end',
      startAt: start,
      endAt: start.add(const Duration(hours: 1)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: 1,
      createdAt: start,
      updatedAt: start,
      recurrence: rule,
    );
    final expander = RecurrenceExpander();
    expect(
      expander.lastPlannedEnd(
        event(
          const RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
            count: 4,
            byDay: ['MO', 'WE'],
          ),
        ),
      ),
      DateTime(2026, 10, 14, 10),
    );
    expect(
      expander.lastPlannedEnd(
        event(
          RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
            until: DateTime(2026, 10, 13),
            byDay: const ['MO', 'WE'],
          ),
        ),
      ),
      DateTime(2026, 10, 12, 10),
    );
    // Rules whose later periods never match do not walk past the representable
    // date range: an end date gives the start occurrence, an unreached count
    // the last date there is.
    for (final interval in [1, 2]) {
      for (final rule in [
        RecurrenceRule(
          frequency: RecurrenceFrequency.yearly,
          interval: interval,
          until: DateTime(2030, 1, 1),
          byMonth: const [2],
          byMonthDay: const [30],
        ),
        RecurrenceRule(
          frequency: RecurrenceFrequency.yearly,
          interval: interval,
          count: 3,
          byMonth: const [2],
          byMonthDay: const [30],
        ),
      ]) {
        expect(
          expander.lastPlannedEnd(event(rule)),
          rule.count == null
              ? DateTime(2026, 10, 5, 10)
              : DateTime(9999, 12, 31),
          reason: 'interval $interval, count ${rule.count}',
        );
      }
    }
  });

  for (final item in cases) {
    test('shared anchor fixture ${item['name']}', () async {
      final start = fixtureDate(item['start']);
      final event = CalendarEvent(
        id: item['name'],
        title: 'anchor',
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: 1,
        createdAt: start,
        updatedAt: start,
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.values.byName(item['frequency']),
          interval: item['interval'],
          count: item['count'],
          anchorDay: item['anchorDay'],
          until: item['until'] == null ? null : fixtureDate(item['until']),
          excludedDates: [
            for (final d in item['excluded'] ?? []) fixtureDate(d),
          ],
        ),
      );
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repository = DriftEventRepository(db);
      try {
        await repository.save(event);
        final restored = (await repository.findById(event.id))!;
        expect(restored.recurrence.anchorDay, event.recurrence.anchorDay);
        final actual = RecurrenceExpander().expand(
          restored,
          fixtureDate(
            item['rangeStart'] ?? item['start'],
          ).subtract(const Duration(hours: 9)),
          fixtureDate(item['rangeEnd'] ?? '2030-01-01'),
        );
        expect(
          actual.map((e) => e.startAt.toIso8601String().substring(0, 10)),
          item['expected'],
        );
        if (item['rangeStart'] == null) {
          expect(
            RecurrenceExpander().lastPlannedEnd(restored),
            actual.last.endAt,
          );
          if (item['until'] == null) {
            expect(
              RecurrenceExpander().lastCountedEnd(restored),
              actual.last.endAt,
            );
          }
        }
        if (item['name'] == 'jan31') {
          final split = recurrenceRuleForMovedFuture(
            base: restored,
            occurrence: actual[1],
            targetDate: actual[1].startAt,
          );
          expect(split.anchorDay, 31);
          expect(
            RecurrenceExpander()
                .expand(
                  actual[1].copyWith(recurrence: split),
                  fixtureDate('2025-02-01'),
                  fixtureDate('2025-05-01'),
                )
                .map((e) => e.startAt.day),
            [28, 31],
          );
        }
      } finally {
        await db.close();
      }
    });
  }

  test('expands weekly events inside the visible range', () {
    final event = CalendarEvent(
      id: 'event-1',
      title: '운동',
      startAt: DateTime(2026, 5, 4, 19),
      endAt: DateTime(2026, 5, 4, 20),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
      createdAt: DateTime(2026, 5, 1),
      updatedAt: DateTime(2026, 5, 1),
    );

    final occurrences = RecurrenceExpander().expand(
      event,
      DateTime(2026, 5, 1),
      DateTime(2026, 6, 1),
    );

    expect(occurrences.map((event) => event.startAt.day), [4, 11, 18, 25]);
  });

  test('fast-forwards an old daily recurrence to the visible range', () {
    final event = CalendarEvent(
      id: 'old-daily',
      title: '매일 기록',
      startAt: DateTime(2000, 1, 1, 9),
      endAt: DateTime(2000, 1, 1, 10),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
      createdAt: DateTime(2000, 1, 1),
      updatedAt: DateTime(2000, 1, 1),
    );

    final occurrences = RecurrenceExpander().expand(
      event,
      DateTime(2026, 7, 1),
      DateTime(2026, 7, 4),
    );

    expect(occurrences.map((occurrence) => occurrence.startAt), [
      DateTime(2026, 7, 1, 9),
      DateTime(2026, 7, 2, 9),
      DateTime(2026, 7, 3, 9),
    ]);
  });

  test('fast-forward preserves recurrence count semantics', () {
    final event = CalendarEvent(
      id: 'finished-daily',
      title: '완료된 반복',
      startAt: DateTime(2000, 1, 1, 9),
      endAt: DateTime(2000, 1, 1, 10),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      recurrence: const RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        count: 30,
      ),
      createdAt: DateTime(2000, 1, 1),
      updatedAt: DateTime(2000, 1, 1),
    );

    final occurrences = RecurrenceExpander().expand(
      event,
      DateTime(2026, 7, 1),
      DateTime(2026, 8, 1),
    );

    expect(occurrences, isEmpty);
  });

  test('includes the until date for timed daily recurrences', () {
    final occurrences = RecurrenceExpander().expand(
      _recurringEvent(
        startAt: DateTime(2026, 8, 24, 9),
        endAt: DateTime(2026, 8, 24, 10),
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          until: DateTime(2026, 8, 26),
        ),
      ),
      DateTime(2026, 8, 1),
      DateTime(2026, 9, 1),
    );

    expect(occurrences.map((event) => event.startAt.day), [24, 25, 26]);
  });

  test('includes the until date for all-day daily recurrences', () {
    final occurrences = RecurrenceExpander().expand(
      _recurringEvent(
        startAt: DateTime(2026, 8, 24),
        endAt: DateTime(2026, 8, 25),
        allDay: true,
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          until: DateTime(2026, 8, 26),
        ),
      ),
      DateTime(2026, 8, 1),
      DateTime(2026, 9, 1),
    );

    expect(occurrences.map((event) => event.startAt.day), [24, 25, 26]);
  });

  test('includes the until date across a year boundary and stops after it', () {
    final occurrences = RecurrenceExpander().expand(
      _recurringEvent(
        startAt: DateTime(2026, 12, 30, 23, 30),
        endAt: DateTime(2026, 12, 31, 0, 30),
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          until: DateTime(2027, 1, 1),
        ),
      ),
      DateTime(2026, 12, 1),
      DateTime(2027, 2, 1),
    );

    expect(occurrences.map((event) => event.startAt), [
      DateTime(2026, 12, 30, 23, 30),
      DateTime(2026, 12, 31, 23, 30),
      DateTime(2027, 1, 1, 23, 30),
    ]);
  });

  test(
    'includes matching until dates for every supported recurrence period',
    () {
      final cases =
          <
            ({
              RecurrenceFrequency frequency,
              DateTime start,
              DateTime until,
              List<DateTime> expected,
            })
          >[
            (
              frequency: RecurrenceFrequency.weekly,
              start: DateTime(2026, 8, 12, 9),
              until: DateTime(2026, 8, 26),
              expected: [
                DateTime(2026, 8, 12, 9),
                DateTime(2026, 8, 19, 9),
                DateTime(2026, 8, 26, 9),
              ],
            ),
            (
              frequency: RecurrenceFrequency.monthly,
              start: DateTime(2026, 10, 26, 9),
              until: DateTime(2027, 1, 26),
              expected: [
                DateTime(2026, 10, 26, 9),
                DateTime(2026, 11, 26, 9),
                DateTime(2026, 12, 26, 9),
                DateTime(2027, 1, 26, 9),
              ],
            ),
            (
              frequency: RecurrenceFrequency.yearly,
              start: DateTime(2024, 8, 26, 9),
              until: DateTime(2026, 8, 26),
              expected: [
                DateTime(2024, 8, 26, 9),
                DateTime(2025, 8, 26, 9),
                DateTime(2026, 8, 26, 9),
              ],
            ),
          ];

      for (final testCase in cases) {
        final occurrences = RecurrenceExpander().expand(
          _recurringEvent(
            startAt: testCase.start,
            endAt: testCase.start.add(const Duration(hours: 1)),
            recurrence: RecurrenceRule(
              frequency: testCase.frequency,
              until: testCase.until,
            ),
          ),
          DateTime(2024),
          DateTime(2028),
        );

        expect(
          occurrences.map((event) => event.startAt),
          testCase.expected,
          reason: testCase.frequency.name,
        );
      }
    },
  );

  group('daily and weekly repeats keep the local start time', () {
    // Run under a DST zone (e.g. TZ=America/New_York) to cover clock changes;
    // in zones without DST these still guard the plain wall-clock contract.
    for (final frequency in [
      RecurrenceFrequency.daily,
      RecurrenceFrequency.weekly,
    ]) {
      test('${frequency.name} occurrences, fast-forward and count agree', () {
        final start = DateTime(2026, 10, 25, 9, 30);
        final event = _recurringEvent(
          startAt: start,
          endAt: start.add(const Duration(hours: 1)),
          recurrence: RecurrenceRule(frequency: frequency, count: 40),
        );
        final expander = RecurrenceExpander();
        final all = expander.expand(
          event,
          DateTime(2026, 10, 1),
          DateTime(2028, 1, 1),
        );
        expect(all, hasLength(40));
        final step = frequency == RecurrenceFrequency.daily ? 1 : 7;
        for (var i = 0; i < all.length; i++) {
          expect(
            all[i].startAt,
            DateTime(2026, 10, 25 + step * i, 9, 30),
            reason: 'occurrence $i',
          );
        }
        // A far-away range uses the fast-forward path and must match the
        // occurrences generated from the first one.
        final open = event.copyWith(
          recurrence: RecurrenceRule(frequency: frequency),
        );
        final everything = expander.expand(
          open,
          DateTime(2026, 10, 1),
          DateTime(2027, 4, 1),
        );
        final late = expander.expand(
          open,
          DateTime(2027, 3, 1),
          DateTime(2027, 3, 20),
        );
        expect(late, isNotEmpty);
        for (final occurrence in late) {
          expect(occurrence.startAt.hour, 9);
          expect(occurrence.startAt.minute, 30);
          expect(
            everything.map((e) => e.startAt),
            contains(occurrence.startAt),
          );
        }
        expect(
          expander.lastCountedEnd(event).hour,
          10,
          reason: 'count-based last end keeps the local hour',
        );
      });
    }
  });

  group('주간 반복의 주는 시작일 요일부터 센다 (#802)', () {
    List<String> dates(RecurrenceRule rule, DateTime start, DateTime end) {
      final event = _recurringEvent(
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        recurrence: rule,
      );
      return [
        for (final occurrence in RecurrenceExpander().expand(
          event,
          start.subtract(const Duration(days: 1)),
          end,
        ))
          occurrence.startAt.toIso8601String().substring(0, 10),
      ];
    }

    test('격주 목·월은 각 요일이 첫 날짜부터 정확히 14일 간격이다', () {
      final start = DateTime(2026, 1, 8, 9);
      const rule = RecurrenceRule(
        frequency: RecurrenceFrequency.weekly,
        interval: 2,
        count: 6,
        byDay: ['TH', 'MO'],
      );
      final result = dates(rule, start, DateTime(2026, 4, 1));
      expect(result, [
        '2026-01-08',
        '2026-01-12',
        '2026-01-22',
        '2026-01-26',
        '2026-02-05',
        '2026-02-09',
      ]);
      final event = _recurringEvent(
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        recurrence: rule,
      );
      expect(
        RecurrenceExpander().lastPlannedEnd(event),
        DateTime(2026, 2, 9, 10),
      );
    });

    test('횟수가 있는 요일 반복은 끝난 뒤의 달을 조회해도 다시 나오지 않는다', () {
      final start = DateTime(2026, 9, 7, 9);
      final event = _recurringEvent(
        startAt: start,
        endAt: start.add(const Duration(hours: 1)),
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.weekly,
          count: 10,
          byDay: ['MO', 'WE'],
        ),
      );
      expect(
        RecurrenceExpander()
            .expand(event, DateTime(2026, 10), DateTime(2026, 11))
            .map((occurrence) => occurrence.startAt.day),
        [5, 7],
      );
      expect(
        RecurrenceExpander().expand(
          event,
          DateTime(2026, 11),
          DateTime(2026, 12),
        ),
        isEmpty,
      );
    });

    test('주 간격 1, 요일 없는 주간·일·월·연 반복 결과는 그대로다', () {
      final wednesday = DateTime(2026, 10, 7, 9);
      expect(
        dates(
          const RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
            count: 4,
            byDay: ['MO', 'WE'],
          ),
          wednesday,
          DateTime(2027, 1, 1),
        ),
        ['2026-10-07', '2026-10-12', '2026-10-14', '2026-10-19'],
      );
      expect(
        dates(
          const RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
            interval: 2,
            count: 3,
          ),
          wednesday,
          DateTime(2027, 1, 1),
        ),
        ['2026-10-07', '2026-10-21', '2026-11-04'],
      );
      expect(
        dates(
          const RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
            interval: 2,
            count: 3,
            byDay: ['WE'],
          ),
          wednesday,
          DateTime(2027, 1, 1),
        ),
        ['2026-10-07', '2026-10-21', '2026-11-04'],
      );
      expect(
        dates(
          const RecurrenceRule(
            frequency: RecurrenceFrequency.daily,
            interval: 2,
            count: 3,
          ),
          wednesday,
          DateTime(2027, 1, 1),
        ),
        ['2026-10-07', '2026-10-09', '2026-10-11'],
      );
      expect(
        dates(
          const RecurrenceRule(
            frequency: RecurrenceFrequency.monthly,
            count: 3,
          ),
          wednesday,
          DateTime(2027, 1, 1),
        ),
        ['2026-10-07', '2026-11-07', '2026-12-07'],
      );
      expect(
        dates(
          const RecurrenceRule(frequency: RecurrenceFrequency.yearly, count: 2),
          wednesday,
          DateTime(2028, 1, 1),
        ),
        ['2026-10-07', '2027-10-07'],
      );
    });
  });
}

CalendarEvent _recurringEvent({
  required DateTime startAt,
  required DateTime endAt,
  required RecurrenceRule recurrence,
  bool allDay = false,
}) {
  return CalendarEvent(
    id: 'recurrence-${recurrence.frequency.name}-${startAt.toIso8601String()}',
    title: '반복 일정',
    startAt: startAt,
    endAt: endAt,
    allDay: allDay,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    recurrence: recurrence,
    createdAt: startAt,
    updatedAt: startAt,
  );
}
