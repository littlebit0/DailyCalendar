import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../support/source_clocks.dart';

/// Courses with meetings per school. A course that loses its meetings would
/// otherwise leave the comparison unnoticed.
const _scheduled = {
  'dku': 5105,
  'inha': 2704,
  'inu': 2290,
  'mju': 1498,
  'pcu': 1757,
  'suwon': 1873,
  'yonsei': 4415,
  'eulji': 436,
  'inje': 1605,
  'jeju': 1984,
  'hongik': 3406,
  'smu': 2193,
};

/// The 강의시간 column of the 상명대 PDFs, which the assets do not carry.
final _smuSource =
    jsonDecode(
          File('test/fixtures/smu_source_schedules.json').readAsStringSync(),
        )
        as Map<String, dynamic>;
final _smuSchedules = {
  for (final campus in _smuSource.values)
    ...campus['schedules'] as Map<String, dynamic>,
};

List<Map<String, dynamic>> _courses(String school) => [
  for (final file in Directory('assets/timetable').listSync().whereType<File>())
    if (file.uri.pathSegments.last.startsWith('$school-') &&
        file.path.endsWith('-2026-2.json'))
      for (final course
          in (jsonDecode(file.readAsStringSync()) as Map)['courses'] as List)
        if ((course['schedules'] as List).isNotEmpty)
          {
            ...course as Map<String, dynamic>,
            if (school == 'smu')
              'sourceSchedule': _smuSchedules[course['sourceId']],
          },
];

Map<String, dynamic> _shifted(
  Map<String, dynamic> course, {
  int minutes = 0,
  int days = 0,
}) => {
  ...course,
  'schedules': [
    for (final m in course['schedules'] as List)
      {
        ...m as Map<String, dynamic>,
        'startMinute': (m['startMinute'] as int) + minutes,
        'endMinute': (m['endMinute'] as int) + minutes,
        'weekday': ((m['weekday'] as int) - 1 + days) % 7 + 1,
        if (m['date'] != null)
          'date': DateTime.parse(
            '${m['date']}T12:00',
          ).add(Duration(days: days)).toIso8601String().substring(0, 10),
      },
  ],
};

void main() {
  test('printed notations become the clock of each school', () {
    for (final (school, schedule, classroom, expected) in [
      ('dku', '월2~4(자연1관515)', '', '{1: [(570, 660)]}'),
      ('dku', '월18~20(소프트414)', '', '{1: [(1050, 1185)]}'),
      (
        'inha',
        '월21,22,23(M-301) /토15,16(M-322)',
        '',
        '{1: [(1140, 1230)], 6: [(960, 1020)]}',
      ),
      (
        'inu',
        ' [NC-205:수(09:00~09:50)(10:00~10:50)]',
        '',
        '{3: [(540, 590), (600, 650)]}',
      ),
      ('mju', '화요일 1030 - 1145', '', '{2: [(630, 705)]}'),
      ('pcu', '성혜진 화B,수A A319', '', '{2: [(660, 750)], 3: [(570, 660)]}'),
      ('pcu', '김명관 수6 G111', '', '{3: [(840, 900)]}'),
      ('suwon', '종합305(금4,5,6)', '', '{5: [(750, 930)]}'),
      ('yonsei', '토-1,0,1', '', '{6: [(420, 600)]}'),
      ('yonsei', '화7/목8,9', '공A1/동영상콘텐츠', '{2: [(900, 960)]}'),
      ('eulji', '목 야1~3', '', '{4: [(1080, 1225)]}'),
      ('inje', '월10 F동1104', '', '{1: [(1080, 1125)]}'),
      ('jeju', '[인문2호1219] 화8B 목1.5S', '', '{2: [(990, 1080)]}'),
      ('hongik', '목8910', '', '{4: [(960, 1140)]}'),
      ('hongik', '월12,수34', '', '{1: [(540, 660)], 3: [(660, 780)]}'),
      ('hongik', '화1011,화12', '', '{2: [(1080, 1260)]}'),
      ('smu', '수7,8,9(R107)', '', '{3: [(900, 1070)]}'),
      ('smu', '월0(N204)목B(E106)', '', '{1: [(480, 530)], 4: [(570, 645)]}'),
    ]) {
      expect(
        '${sourceClocks[school]!(schedule, classroom)}',
        expected,
        reason: '$school $schedule',
      );
    }
  });

  final exceptions =
      (jsonDecode(
                File(
                  'test/fixtures/timetable_source_clock_exceptions.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>)
          .map(
            (id, value) => MapEntry(id, {
              for (final MapEntry(:key, value: spans)
                  in (value['spans'] as Map<String, dynamic>).entries)
                int.parse(key): [
                  for (final span in spans as List)
                    (span[0] as int, span[1] as int),
                ],
            }),
          );

  test('smu fixture and assets come from the same official PDFs', () {
    final ids = <String>{};
    for (final MapEntry(key: campus, value: source) in _smuSource.entries) {
      final asset =
          jsonDecode(
                File(
                  'assets/timetable/smu-$campus-2026-2.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      expect(asset['sourceSha256'], source['sourceSha256']);
      ids.addAll([
        for (final course in asset['courses'] as List)
          course['sourceId'] as String,
      ]);
    }
    expect(ids, _smuSchedules.keys.toSet());
  });

  for (final MapEntry(key: school, value: count) in _scheduled.entries) {
    test('$school meetings equal the weekday and clock the school prints', () {
      final courses = _courses(school);
      expect(courses, hasLength(count));
      for (final course in courses) {
        final id = course['sourceId'] as String;
        final confirmed = exceptions[id];
        expect(
          sourceClockMismatch(school, course, confirmed),
          isNull,
          reason: '$id ${course['sourceSchedule']}',
        );
        // One wrong course is enough to fail.
        for (final wrong in [
          _shifted(course, minutes: 60),
          _shifted(course, days: 1),
        ]) {
          expect(
            sourceClockMismatch(school, wrong, confirmed),
            isNotNull,
            reason: id,
          );
        }
      }
      expect(
        exceptions.keys.where((id) => id.startsWith('$school/')),
        everyElement(isIn(courses.map((course) => course['sourceId']))),
      );
    });
  }
}
