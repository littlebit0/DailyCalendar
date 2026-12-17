import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:flutter_test/flutter_test.dart';

ClassMeeting _meeting(String id, int weekday, int start, {String? date}) =>
    ClassMeeting(
      id: id,
      weekday: weekday,
      startMinute: start,
      endMinute: start + 75,
      date: date,
    );

TimetableClass _course(
  List<ClassMeeting> meetings, {
  Map<String, LectureMode> overrides = const {},
}) => TimetableClass(
  id: 'c',
  title: '자료구조',
  academicYear: 2026,
  semester: '1',
  meetings: meetings,
  overrides: overrides,
);

/// Labels of every occurrence of [course] on [days], cancelled ones included.
List<String?> _labels(
  TimetableClass course,
  TimetablePeriod period,
  List<DateTime> days,
) => [
  for (final o in classOccurrences(
    [course],
    days,
    includeUnscheduled: true,
    periodFor: (_) => period,
  ))
    classWeekLabel(o, period),
];

List<DateTime> _range(DateTime first, int count) => [
  for (var i = 0; i < count; i++)
    DateTime(first.year, first.month, first.day + i),
];

void main() {
  // 2026-03-02 is a Monday.
  final spring = TimetablePeriod(
    start: DateTime(2026, 3, 2),
    end: DateTime(2026, 6, 19),
  );
  final tueThu = _course([_meeting('tue', 2, 540), _meeting('thu', 4, 540)]);

  test('Monday start: week 3 Tuesday/Thursday read 3-1 and 3-2', () {
    expect(_labels(tueThu, spring, _range(DateTime(2026, 3, 16), 7)), [
      '3-1',
      '3-2',
    ]);
  });

  test('an exam keeps the session of the day it replaces, else the week', () {
    // 2026-03-17 Tue, 2026-03-19 Thu, 2026-03-20 Fri of week 3.
    final exams = tueThu
        .withExam(
          'thu/2026-03-19',
          const ClassExam(date: '2026-03-19', startMinute: 540, endMinute: 600),
        )
        .withExam(
          'tue/2026-03-17',
          const ClassExam(date: '2026-03-20', startMinute: 540, endMinute: 600),
        )
        .withExam(
          '/added',
          const ClassExam(date: '2026-03-17', startMinute: 800, endMinute: 860),
        );
    final labels = {
      for (final o in classOccurrences(
        [exams],
        _range(DateTime(2026, 3, 16), 7),
        periodFor: (_) => spring,
      ))
        o.examKey ?? o.meeting.id: classWeekLabel(o, spring),
    };
    expect(labels, {
      'thu/2026-03-19': '3-2',
      'tue/2026-03-17': '3',
      '/added': '3',
    });
  });

  test('a once-a-week class reads its week alone', () {
    final weekly = _course([_meeting('wed', 3, 600)]);
    expect(_labels(weekly, spring, _range(DateTime(2026, 3, 2), 21)), [
      '1',
      '2',
      '3',
    ]);
  });

  test('mid-week start keeps the meeting order of the full week', () {
    // Wednesday start: Thursday is the second meeting of week 1.
    final period = TimetablePeriod(
      start: DateTime(2026, 3, 4),
      end: DateTime(2026, 6, 19),
    );
    expect(_labels(tueThu, period, _range(DateTime(2026, 3, 2), 14)), [
      '1-2',
      '2-1',
      '2-2',
    ]);
  });

  test('no class or label before the start or after the end', () {
    final period = TimetablePeriod(
      start: DateTime(2026, 3, 4),
      end: DateTime(2026, 3, 17),
    );
    final days = _range(DateTime(2026, 2, 23), 35);
    expect(_labels(tueThu, period, days), ['1-2', '2-1', '2-2', '3-1']);
    expect(timetableWeekNumber(period, DateTime(2026, 3, 3)), isNull);
    expect(timetableWeekNumber(period, DateTime(2026, 3, 18)), isNull);
    expect(timetableWeekNumber(period, DateTime(2026, 3, 17)), 3);
  });

  test('cancelled meetings keep their week and order', () {
    final cancelled = _course(
      [_meeting('tue', 2, 540), _meeting('thu', 4, 540)],
      overrides: {'tue/2026-03-17': LectureMode.cancelled},
    );
    expect(_labels(cancelled, spring, _range(DateTime(2026, 3, 16), 7)), [
      '3-1',
      '3-2',
    ]);
  });

  test('two blocks on one day share that class day\'s number', () {
    final course = _course([
      _meeting('fri', 5, 540),
      _meeting('mon-late', 1, 780),
      _meeting('mon', 1, 540),
    ]);
    expect(
      {
        for (final o in classOccurrences(
          [course],
          _range(DateTime(2026, 3, 9), 7),
          periodFor: (_) => spring,
        ))
          o.meeting.id: classWeekLabel(o, spring),
      },
      {'mon': '2-1', 'mon-late': '2-1', 'fri': '2-2'},
    );
  });

  test('dated meetings count only in their own week', () {
    final course = _course([
      _meeting('a', 2, 540, date: '2026-03-10'),
      _meeting('b', 4, 540, date: '2026-03-12'),
      _meeting('c', 2, 540, date: '2026-03-17'),
    ]);
    expect(_labels(course, spring, _range(DateTime(2026, 3, 9), 14)), [
      '2-1',
      '2-2',
      '3',
    ]);
  });

  test('a winter term across the new year counts on', () {
    // 2026-12-21 is a Monday.
    final winter = TimetablePeriod(
      start: DateTime(2026, 12, 21),
      end: DateTime(2027, 2, 12),
    );
    expect(timetableWeekNumber(winter, DateTime(2026, 12, 27)), 1);
    expect(timetableWeekNumber(winter, DateTime(2026, 12, 28)), 2);
    expect(timetableWeekNumber(winter, DateTime(2027, 1, 4)), 3);
    expect(timetableWeekNumber(winter, DateTime(2027, 2, 12)), 8);
  });

  test('daylight-saving change weeks count whole weeks', () {
    // US and EU clocks change on 2026-03-08 / 03-29 and 11-01 / 10-25.
    final fall = TimetablePeriod(
      start: DateTime(2026, 9, 1),
      end: DateTime(2026, 12, 18),
    );
    expect(timetableWeekNumber(spring, DateTime(2026, 3, 9)), 2);
    expect(timetableWeekNumber(spring, DateTime(2026, 3, 29)), 4);
    expect(timetableWeekNumber(spring, DateTime(2026, 3, 30)), 5);
    expect(timetableWeekNumber(fall, DateTime(2026, 10, 26)), 9);
    expect(timetableWeekNumber(fall, DateTime(2026, 11, 2)), 10);
  });

  test('no saved term means no label', () {
    final o = ClassOccurrence(
      tueThu,
      tueThu.meetings.first,
      DateTime(2026, 3, 17),
      LectureMode.inPerson,
    );
    expect(classWeekLabel(o, null), isNull);
  });
}
