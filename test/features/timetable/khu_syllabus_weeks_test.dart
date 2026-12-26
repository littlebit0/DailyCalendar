import 'dart:convert';

import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/source_fixture.dart';

void main() {
  final courses = {
    for (final campus in ['seoul', 'global'])
      for (final c in UniversityDataset.fromJson(
        jsonDecode(
              fixtureFile(
                'assets/timetable/khu-$campus-2026-2.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>,
      ).courses)
        c.codeAndSection: c,
  };

  test('courses whose weeks were missing show every week of the syllabus', () {
    const counts = {
      'ESP204-00': 27,
      'CHE234-03': 27,
      'IE321-00': 12,
      'MEC101-00': 12,
      'TC201-00': 14,
      'EDU3154-S00': 16,
      'KMS1217-00': 12,
      'KMS1217-01': 14,
      'DENT3020-01': 15,
      'DENT4025-00': 14,
      'BIOL1102-00': 38,
      'BIOL1102-01': 39,
      'BIOL1102-02': 39,
      'GEC1105-S27': 25,
      'SWCON401-03': 12,
      'MEDIC3022-00': 12,
      'MEDIC2015-00': 13,
      'GEE11039-S00': 12,
      'EE497-04': 12,
      'EE497-20': 12,
      'NE411-00': 11,
      'DENT4019-00': 8,
      'KMP0001-00': 13,
      'MGMT2001-01': 8,
      'GEC0103-S24': 10,
      'MEC364-00': 13,
    };
    const holidays = {'2026-09-24', '2026-09-25', '2026-10-05', '2026-10-09'};
    final clock = RegExp(r'([월화수목금토일])\s*(\d\d):(\d\d)-(\d\d):(\d\d)');
    for (final MapEntry(key: id, value: count) in counts.entries) {
      final course = courses[id]!;
      final published = {
        for (final m in clock.allMatches(course.sourceSchedule))
          (
            '월화수목금토일'.indexOf(m[1]!) + 1,
            int.parse(m[2]!) * 60 + int.parse(m[3]!),
            int.parse(m[4]!) * 60 + int.parse(m[5]!),
          ),
      };
      expect(course.meetings, hasLength(count), reason: id);
      // No date holds the same clock twice, even when the source repeats it.
      expect(
        course.meetings.map((m) => (m.date, m.originalStartMinute)).toSet(),
        hasLength(count),
        reason: id,
      );
      for (final m in course.meetings) {
        expect(
          published,
          contains((m.weekday, m.originalStartMinute, m.originalEndMinute)),
          reason: '$id ${m.date}',
        );
        expect(holidays, isNot(contains(m.date)), reason: id);
      }
      expect(course.remarks, isNot(contains('부분만 예약합니다')), reason: id);
    }
  });

  test('class days the syllabus prints inside exam weeks are kept', () {
    for (final (id, date) in [
      ('DENT3020-01', '2026-10-22'),
      ('DENT3020-01', '2026-12-17'),
      ('DENT4025-00', '2026-10-26'),
      ('DENT4019-00', '2026-10-23'),
      ('EDU3154-S00', '2026-10-20'),
      ('MGMT2001-01', '2026-12-02'),
    ]) {
      expect(courses[id]!.meetings.map((m) => m.date), contains(date));
    }
    final november = courses['DENT3020-01']!.toTimetable(
      id: 'dent',
      mode: LectureMode.inPerson,
    );
    expect(classOccurrences([november], [DateTime(2026, 11, 5)]), hasLength(1));
  });

  test('recorded weeks stay out and undecided courses are untouched', () {
    // Weeks 4 and later of these two are recorded lectures.
    for (final (id, count) in [
      ('PHS1212-00', 3),
      ('PHRM1007-00', 3),
      ('GEC0103-S25', 2),
      ('ELC411-00', 5),
      ('FT4061-00', 1),
      ('JP378-00', 2),
    ]) {
      expect(courses[id]!.meetings, hasLength(count), reason: id);
    }
    final dates = courses['GEC0103-S24']!.meetings.map((m) => m.date);
    expect(dates, containsAll(['2026-10-27', '2026-11-10', '2026-11-19']));
    expect(dates, isNot(contains('2026-10-29')));
  });
}
