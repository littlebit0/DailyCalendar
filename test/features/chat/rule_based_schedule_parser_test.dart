import 'package:daily/features/chat/application/rule_based_schedule_parser.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RuleBasedScheduleParser', () {
    final parser = RuleBasedScheduleParser();
    final baseDate = DateTime(2026, 5, 11);

    test('parses a simple timed event with the default reminder', () async {
      final result = await parser.parse(
        '내일 오후 3시 병원',
        baseDate: baseDate,
        defaultReminderMinutes: 60,
      );

      final draft = result.draft!;
      expect(draft.title, '병원');
      expect(draft.startAt, DateTime(2026, 5, 12, 15));
      expect(draft.endAt, DateTime(2026, 5, 12, 16));
      expect(draft.reminderMinutesBefore, 60);
      expect(draft.category, EventCategory.health);
    });

    test('applies every selected default reminder', () async {
      final result = await parser.parse(
        '내일 오후 3시 회의',
        baseDate: baseDate,
        defaultReminderMinutes: 10,
        defaultReminderMinutesList: const [10, 30, 60],
      );

      expect(result.draft!.reminderMinutesBeforeList, [10, 30, 60]);
    });

    test('an explicit reminder replaces the selected defaults', () async {
      final result = await parser.parse(
        '내일 오후 3시 20분 전 회의',
        baseDate: baseDate,
        defaultReminderMinutes: 10,
        defaultReminderMinutesList: const [10, 30, 60],
      );

      expect(result.draft!.reminderMinutesBeforeList, [20]);
    });

    test('uses a selected date when no date is typed', () async {
      final result = await parser.parse(
        '오전 9시 회의',
        baseDate: baseDate,
        selectedDate: DateTime(2026, 5, 20),
        defaultReminderMinutes: 60,
      );

      expect(result.draft!.startAt, DateTime(2026, 5, 20, 9));
    });

    test('parses recurring events', () async {
      final result = await parser.parse(
        '매주 월요일 오후 7시 운동',
        baseDate: baseDate,
        defaultReminderMinutes: 60,
      );

      expect(result.draft!.recurrence.frequency, RecurrenceFrequency.weekly);
    });

    test('parses an all-day multi-day event', () async {
      final result = await parser.parse(
        '5월 20일부터 5월 22일까지 부산 여행',
        baseDate: baseDate,
        defaultReminderMinutes: 60,
      );

      final draft = result.draft!;
      expect(draft.title, '부산 여행');
      expect(draft.startAt, DateTime(2026, 5, 20));
      expect(draft.endAt, DateTime(2026, 5, 23));
      expect(draft.allDay, isTrue);
      expect(draft.reminderMinutesBefore, isNull);
    });

    test('parses a timed multi-day event', () async {
      final result = await parser.parse(
        '5월 20일 오후 2시부터 5월 22일 오전 10시까지 출장',
        baseDate: baseDate,
        defaultReminderMinutes: 60,
      );

      final draft = result.draft!;
      expect(draft.title, '출장');
      expect(draft.startAt, DateTime(2026, 5, 20, 14));
      expect(draft.endAt, DateTime(2026, 5, 22, 10));
      expect(draft.allDay, isFalse);
    });

    test('parses a duration-based multi-day event', () async {
      final result = await parser.parse(
        '내일부터 3일간 워크숍',
        baseDate: baseDate,
        defaultReminderMinutes: 60,
      );

      final draft = result.draft!;
      expect(draft.title, '워크숍');
      expect(draft.startAt, DateTime(2026, 5, 12));
      expect(draft.endAt, DateTime(2026, 5, 15));
      expect(draft.allDay, isTrue);
    });

    Future<dynamic> parse(String text, {DateTime? at}) => parser.parse(
      text,
      baseDate: at ?? baseDate,
      defaultReminderMinutes: 60,
    );

    test('a reminder never becomes a start or end time', () async {
      for (final entry in {
        '내일 오전 9시 회의 2시간 전 알림': (DateTime(2026, 5, 12, 9), 120),
        '내일 오전 9시 회의 30분 전 알림': (DateTime(2026, 5, 12, 9), 30),
        '내일 오후 3시 회의 1시간 전 알림': (DateTime(2026, 5, 12, 15), 60),
        '내일 오후 3시 20분 전 회의': (DateTime(2026, 5, 12, 15), 20),
        '1시간 전 알림 내일 오후 3시 회의': (DateTime(2026, 5, 12, 15), 60),
      }.entries) {
        final draft = (await parse(entry.key)).draft!;
        expect(draft.startAt, entry.value.$1, reason: entry.key);
        expect(
          draft.endAt,
          entry.value.$1.add(const Duration(hours: 1)),
          reason: entry.key,
        );
        expect(draft.allDay, isFalse, reason: entry.key);
        expect(draft.reminderMinutesBeforeList, [entry.value.$2]);
        expect(draft.title, '회의', reason: entry.key);
      }
    });

    test('real start and end times and minutes are kept', () async {
      var draft = (await parse('내일 오후 3시 20분 회의')).draft!;
      expect(draft.startAt, DateTime(2026, 5, 12, 15, 20));
      draft = (await parse('내일 오전 9시부터 오전 10시까지 회의 1시간 전 알림')).draft!;
      expect(draft.startAt, DateTime(2026, 5, 12, 9));
      expect(draft.endAt, DateTime(2026, 5, 12, 10));
      expect(draft.reminderMinutesBeforeList, [60]);
    });

    test(
      'dates that do not exist ask instead of moving to another day',
      () async {
        for (final text in ['2월 30일 회의', '4월 31일 회의', '13월 1일 회의']) {
          final result = await parse(text, at: DateTime(2026, 1, 1));
          expect(result.draft, isNull, reason: text);
          expect(result.question, contains('없는 날짜예요'), reason: text);
        }
        final range = await parse(
          '2월 27일부터 2월 30일까지 출장',
          at: DateTime(2026, 1, 1),
        );
        expect(range.draft, isNull);
        expect(range.question, contains('2월 30일'));
      },
    );

    test('real month ends and leap days still parse', () async {
      var draft = (await parse('2월 28일 회의', at: DateTime(2026, 1, 1))).draft!;
      expect(draft.startAt, DateTime(2026, 2, 28));
      draft = (await parse('2월 29일 회의', at: DateTime(2026, 1, 1))).draft!;
      expect(draft.startAt, DateTime(2028, 2, 29));
    });

    test(
      'invalid clock times ask instead of becoming an all-day event',
      () async {
        for (final text in ['내일 25시 회의', '내일 9시 75분 회의']) {
          final result = await parse(text);
          expect(result.draft, isNull, reason: text);
          expect(result.question, contains('입력한 시각이 맞지 않아요'), reason: text);
        }
        final draft = (await parse('내일 회의')).draft!;
        expect(draft.allDay, isTrue);
      },
    );
  });

  // Run under a DST zone (e.g. TZ=America/New_York) to cover clock changes;
  // in zones without DST these still guard the plain calendar-date contract.
  // US DST in 2026 starts on 8 March and ends on 1 November.
  group('RuleBasedScheduleParser everyday Korean phrases (#850)', () {
    final parser = RuleBasedScheduleParser();
    // Monday 11 May 2026.
    final baseDate = DateTime(2026, 5, 11);
    Future<dynamic> parse(String text, {DateTime? selected}) => parser.parse(
      text,
      baseDate: baseDate,
      selectedDate: selected,
      defaultReminderMinutes: 60,
    );

    test('"N시 반" is half past and leaves the title alone', () async {
      final draft = (await parse('내일 오후 3시 반 미팅')).draft!;
      expect(draft.startAt, DateTime(2026, 5, 12, 15, 30));
      expect(draft.title, '미팅');

      final joined = (await parse('내일 3시반에 미팅')).draft!;
      expect(joined.startAt, DateTime(2026, 5, 12, 3, 30));

      // "반" that starts a word is part of the title.
      final word = (await parse('내일 오후 3시 반상회')).draft!;
      expect(word.startAt, DateTime(2026, 5, 12, 15));
      expect(word.title, '반상회');
    });

    test('"밤 12시" is the midnight that ends that day', () async {
      final draft = (await parse('금요일 밤 12시 마감')).draft!;
      expect(draft.startAt, DateTime(2026, 5, 16));
      expect(draft.allDay, isFalse);
      expect(draft.title, '마감');

      expect(
        (await parse('오늘 밤 11시 마감')).draft!.startAt,
        DateTime(2026, 5, 11, 23),
      );
      expect(
        (await parse('오늘 낮 12시 점심')).draft!.startAt,
        DateTime(2026, 5, 11, 12),
      );
      final until = (await parse('오늘 오후 9시부터 밤 12시까지 작업')).draft!;
      expect(until.startAt, DateTime(2026, 5, 11, 21));
      expect(until.endAt, DateTime(2026, 5, 12));

      // Without an end date the midnight still belongs to the typed day.
      final sameDay = (await parse('오늘 오전 12시부터 밤 12시 반까지 작업')).draft!;
      expect(sameDay.startAt, DateTime(2026, 5, 11));
      expect(sameDay.endAt, DateTime(2026, 5, 12, 0, 30));
      // A midnight start is not shifted twice.
      final fromMidnight = (await parse('오늘 밤 12시부터 2시까지 작업')).draft!;
      expect(fromMidnight.startAt, DateTime(2026, 5, 12));
      expect(fromMidnight.endAt, DateTime(2026, 5, 12, 2));

      // The end always lands after a start that midnight moved a day on.
      final wrapped = (await parse('오늘 밤 12시 30분부터 오전 12시 15분까지 작업')).draft!;
      expect(wrapped.startAt, DateTime(2026, 5, 12, 0, 30));
      expect(wrapped.endAt, DateTime(2026, 5, 13, 0, 15));

      // A duration counted from the typed day still ends after the start.
      final lasting = (await parse('오늘 밤 12시 30분부터 1일간 작업')).draft!;
      expect(lasting.startAt, DateTime(2026, 5, 12, 0, 30));
      expect(lasting.endAt, DateTime(2026, 5, 13));

      // An explicit end date ends at its own midnight, a full day later.
      final dated = (await parse('5월 30일 오후 2시부터 5월 31일 밤 12시까지 작업')).draft!;
      expect(dated.startAt, DateTime(2026, 5, 30, 14));
      expect(dated.endAt, DateTime(2026, 6, 1));
    });

    test('"밤 1시" is after midnight and "점심 11시 반" before noon', () async {
      for (final entry in {
        '오늘 밤 1시 마감': (DateTime(2026, 5, 12, 1), DateTime(2026, 5, 12, 2)),
        '오늘 밤 5시 반 출발': (
          DateTime(2026, 5, 12, 5, 30),
          DateTime(2026, 5, 12, 6, 30),
        ),
        '오늘 밤 7시 약속': (DateTime(2026, 5, 11, 19), DateTime(2026, 5, 11, 20)),
        '오늘 밤 10시부터 2시까지 작업': (
          DateTime(2026, 5, 11, 22),
          DateTime(2026, 5, 12, 2),
        ),
        '오늘 밤 1시부터 3시까지 작업': (
          DateTime(2026, 5, 12, 1),
          DateTime(2026, 5, 12, 3),
        ),
        '오늘 점심 11시 반 회의': (
          DateTime(2026, 5, 11, 11, 30),
          DateTime(2026, 5, 11, 12, 30),
        ),
        '오늘 점심 11시부터 1시까지 회의': (
          DateTime(2026, 5, 11, 11),
          DateTime(2026, 5, 11, 13),
        ),
        '오늘 점심 12시 회의': (DateTime(2026, 5, 11, 12), DateTime(2026, 5, 11, 13)),
      }.entries) {
        final draft = (await parse(entry.key)).draft!;
        expect((draft.startAt, draft.endAt), entry.value, reason: entry.key);
      }
    });

    test('"다음 주" without a weekday asks instead of using today', () async {
      final result = await parse('다음 주 회의', selected: DateTime(2026, 5, 20));
      expect(result.draft, isNull);
      expect(result.question, contains('요일'));

      expect(
        (await parse('다음 주 화요일 회의')).draft!.startAt,
        DateTime(2026, 5, 19),
      );

      // Title words that merely start with these syllables are not dates.
      for (final text in ['오후 3시 다음 달리기 코스 검토', '오후 3시 다음 주제 정리']) {
        final draft = (await parse(
          text,
          selected: DateTime(2026, 5, 20),
        )).draft!;
        expect(draft.startAt, DateTime(2026, 5, 20, 15), reason: text);
      }
      expect((await parse('다음 주에 회의')).question, contains('요일'));
    });

    test('"다음달 N일" and "이번 달 N일" resolve to that month', () async {
      final next = (await parse('다음달 15일 회의')).draft!;
      expect(next.startAt, DateTime(2026, 6, 15));
      expect(next.allDay, isTrue);
      expect(next.title, '회의');

      expect(
        (await parse('이번 달 20일 오후 2시 회의')).draft!.startAt,
        DateTime(2026, 5, 20, 14),
      );
      final december = await parser.parse(
        '다음 달 3일 송년회',
        baseDate: DateTime(2026, 12, 10),
        defaultReminderMinutes: 60,
      );
      expect(december.draft!.startAt, DateTime(2027, 1, 3));

      expect((await parse('다음 달 31일 회의')).question, contains('6월 31일'));
      expect((await parse('다음 달 회의')).question, contains('며칠'));
    });
  });

  group('RuleBasedScheduleParser calendar-date arithmetic across DST', () {
    final parser = RuleBasedScheduleParser();

    Future<({DateTime start, DateTime end, bool allDay})> parse(
      String input,
      DateTime baseDate,
    ) async {
      final draft = (await parser.parse(
        input,
        baseDate: baseDate,
        defaultReminderMinutes: 10,
      )).draft!;
      return (start: draft.startAt, end: draft.endAt, allDay: draft.allDay);
    }

    test('오늘/내일/모레 on and around the DST end day', () async {
      final fallBack = DateTime(2026, 11, 1, 12);
      expect(
        (await parse('내일 오전 9시 회의', fallBack)).start,
        DateTime(2026, 11, 2, 9),
      );
      expect(
        (await parse('모레 오전 9시 회의', fallBack)).start,
        DateTime(2026, 11, 3, 9),
      );
      expect(
        (await parse('오늘 오후 3시 회의', fallBack)).start,
        DateTime(2026, 11, 1, 15),
      );
      final dayBefore = DateTime(2026, 10, 31, 12);
      expect(
        (await parse('내일 오전 9시 회의', dayBefore)).start,
        DateTime(2026, 11, 1, 9),
      );
      expect(
        (await parse('모레 오전 9시 회의', dayBefore)).start,
        DateTime(2026, 11, 2, 9),
      );
    });

    test('오늘/내일/모레 on and around the DST start day', () async {
      final dayBefore = DateTime(2026, 3, 7, 12);
      expect(
        (await parse('내일 오전 9시 회의', dayBefore)).start,
        DateTime(2026, 3, 8, 9),
      );
      expect(
        (await parse('모레 오전 9시 회의', dayBefore)).start,
        DateTime(2026, 3, 9, 9),
      );
      expect(
        (await parse('내일 오전 9시 회의', DateTime(2026, 3, 8, 12))).start,
        DateTime(2026, 3, 9, 9),
      );
    });

    test('weekday names resolve across a DST week boundary', () async {
      // Sunday 1 November: the start of its week is before the clock change.
      final fallBack = DateTime(2026, 11, 1, 12);
      expect(
        (await parse('월요일 오전 9시 회의', fallBack)).start,
        DateTime(2026, 11, 2, 9),
      );
      expect(
        (await parse('수요일 오전 9시 회의', fallBack)).start,
        DateTime(2026, 11, 4, 9),
      );
      expect(
        (await parse('다음 주 월요일 오전 9시 회의', fallBack)).start,
        DateTime(2026, 11, 2, 9),
      );
      expect(
        (await parse('일요일 오전 9시 회의', DateTime(2026, 3, 3, 12))).start,
        DateTime(2026, 3, 8, 9),
      );
    });

    test(
      'a month-day of yesterday stays this year after the DST end',
      () async {
        expect(
          (await parse('11월 1일 오전 9시 회의', DateTime(2026, 11, 2, 12))).start,
          DateTime(2026, 11, 1, 9),
        );
      },
    );

    test('all-day drafts end at the next calendar midnight', () async {
      final single = await parse('내일 휴가', DateTime(2026, 10, 31, 12));
      expect(single.allDay, isTrue);
      expect(single.start, DateTime(2026, 11, 1));
      expect(single.end, DateTime(2026, 11, 2));

      final spring = await parse('내일 휴가', DateTime(2026, 3, 7, 12));
      expect(spring.start, DateTime(2026, 3, 8));
      expect(spring.end, DateTime(2026, 3, 9));
    });

    test('date ranges and durations count calendar days', () async {
      final base = DateTime(2026, 10, 31, 12);
      final relative = await parse('내일부터 모레까지 여행', base);
      expect(relative.start, DateTime(2026, 11, 1));
      expect(relative.end, DateTime(2026, 11, 3));

      final days = await parse('내일부터 3일간 워크숍', base);
      expect(days.start, DateTime(2026, 11, 1));
      expect(days.end, DateTime(2026, 11, 4));

      final nights = await parse('내일 2박 3일 여행', base);
      expect(nights.start, DateTime(2026, 11, 1));
      expect(nights.end, DateTime(2026, 11, 4));

      final monthDays = await parse('10월 31일부터 11월 2일까지 출장', base);
      expect(monthDays.start, DateTime(2026, 10, 31));
      expect(monthDays.end, DateTime(2026, 11, 3));
    });

    test('a timed event past midnight ends on the next calendar day', () async {
      final result = await parse(
        '오늘 오후 11시부터 오전 1시까지 야간 작업',
        DateTime(2026, 11, 1, 12),
      );
      expect(result.start, DateTime(2026, 11, 1, 23));
      expect(result.end, DateTime(2026, 11, 2, 1));
    });
  });
}
