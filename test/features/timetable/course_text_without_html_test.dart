import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tag names that never appear in a published title such as `<STUDIO>`.
final _tag = RegExp(
  r'</?(?:br|p|div|span|font|b|i|u|strong|em|a|ul|ol|li|table|tr|td|th|img)'
  r'(?:\s[^<>]*)?/?>',
  caseSensitive: false,
);

void main() {
  test('no school shows HTML tags in its course text (#1392)', () {
    final files = Directory('assets/timetable')
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('-2.json'))
        .toList();
    expect(files, isNotEmpty);
    final found = <String>[];
    for (final file in files) {
      final dataset = UniversityDataset.fromJson(
        jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
      );
      for (final course in dataset.courses) {
        final shown = [
          course.title,
          ...course.titleAliases,
          course.professor,
          course.section,
          course.sourceSchedule,
          course.sourceClassroom,
          course.sourceClassification,
          course.sourceRemarks,
          ...course.departments,
          ...course.departmentClassifications.values,
          ...course.departmentRemarks.values,
          for (final meeting in course.meetings) meeting.classroom,
        ];
        if (shown.any(_tag.hasMatch)) found.add(course.sourceId);
      }
    }
    expect(found, isEmpty);
  });

  test(
    'Korea University remarks keep the text around a line break (#1392)',
    () {
      final dataset =
          jsonDecode(
                File(
                  'assets/timetable/korea-seoul-2026-2.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final course = (dataset['courses'] as List).singleWhere(
        (course) => course['sourceId'] == 'korea/seoul/2026-2/BUSS207-07',
      );
      expect(
        course['remarks'],
        endsWith('원문 비고: *재무관리 공대분반\n*요시 변경: 월수4->화목4'),
      );
    },
  );
}
