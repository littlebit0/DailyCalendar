import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Yonsei courses held only on video can be added without a time', () {
    final video = RegExp(r'^동영상(콘텐츠)?(\([^)]*\))?(/동영상(콘텐츠)?(\([^)]*\))?)*$');
    final printed = <String>[];
    for (final campus in ['sinchon', 'international', 'mirae', 'unknown']) {
      final data = UniversityDataset.fromJson(
        jsonDecode(
              File(
                'assets/timetable/yonsei-$campus-2026-2.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>,
      );
      for (final c in data.courses) {
        if (!video.hasMatch(c.sourceClassroom)) continue;
        expect(c.scheduleStatus, 'unscheduled', reason: c.sourceId);
        expect(c.meetings, isEmpty);
        expect(c.canAddToTimetable, isTrue, reason: c.sourceId);
        expect(c.remarks, isNot(contains('일정 보류')));
        if (c.sourceSchedule.isNotEmpty) printed.add(c.codeAndSection);
      }
    }
    expect(printed, hasLength(35));
    expect(printed, containsAll(['PSY3111-01', 'YCA1004-02', 'YHA1001-99']));
  });
}
