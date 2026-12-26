import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/university_course.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> source(String campus) =>
    jsonDecode(
          File('assets/timetable/jnu-$campus-2026-2.json').readAsStringSync(),
        )
        as Map<String, dynamic>;

void main() {
  for (final (campus, rows, total, scheduled, unrecognized, unscheduled) in [
    ('gwangju', 16885, 3166, 3163, 0, 3),
    ('yeosu', 3344, 696, 693, 0, 3),
  ]) {
    test('all $campus public courses survive catalog import and round trip', () {
      final raw = source(campus);
      final dataset = UniversityDataset.fromJson(raw);
      expect(dataset.university, 'jnu');
      expect(dataset.campus, campus);
      expect(raw['sourceRowCount'], rows);
      expect(raw['sourceQueryCount'], 575);
      expect(dataset.courses, hasLength(total));
      expect(dataset.courses.map((c) => c.sourceId).toSet(), hasLength(total));
      expect(
        dataset.courses.where((c) => c.hasSchedulableMeetings),
        hasLength(scheduled),
      );
      expect(
        dataset.courses.where((c) => c.scheduleStatus == 'unrecognized'),
        hasLength(unrecognized),
      );
      expect(
        dataset.courses.where((c) => c.scheduleStatus == 'unscheduled'),
        hasLength(unscheduled),
      );

      for (final (index, course) in dataset.courses.indexed) {
        final original = (raw['courses'] as List)[index] as Map;
        expect(
          course.sourceId,
          'jnu-$campus-2026-2-${course.code}-${course.section}',
        );
        expect(course.sourceSchedule, original['sourceSchedule']);
        expect(course.sourceClassroom, original['sourceClassroom']);
        expect(
          course.departmentCredits.keys.toSet(),
          course.departments.toSet(),
        );
        expect(
          course.departmentClassifications.keys.toSet(),
          course.departments.toSet(),
        );
        expect(
          course.departmentRemarks.keys.toSet(),
          course.departments.toSet(),
        );
        expect(
          course.categoriesFor(),
          isNot(contains(CourseCategory.unknown)),
          reason: course.sourceId,
        );
        expect(course.matchesQuery(course.codeAndSection), isTrue);
        if (!course.hasSchedulableMeetings) {
          expect(course.meetings, isEmpty);
          expect(course.scheduleStatus, anyOf('unrecognized', 'unscheduled'));
          if (course.scheduleStatus == 'unrecognized') {
            expect(course.sourceSchedule, isNotEmpty);
          } else {
            // '****' marks a course with no time assigned (2026-11-23).
            expect(course.sourceSchedule, anyOf(isEmpty, '****'));
          }
          // Only courses with verified meetings enter the add/round-trip path.
          continue;
        }
        expect(course.scheduleStatus, 'scheduled');
        for (final (meetingIndex, meeting) in course.meetings.indexed) {
          final originalMeeting =
              (original['schedules'] as List)[meetingIndex] as Map;
          expect(meeting.originalStartMinute, originalMeeting['startMinute']);
          expect(meeting.originalEndMinute, originalMeeting['endMinute']);
          expect(meeting.startMinute % 30, 0);
          expect(meeting.endMinute % 30, 0);
          expect(meeting.isValid, isTrue);
        }
        // 교시 슬롯 = 수업 + 쉬는 시간(월수금·토 50+10=60분, 화목 75+15=90분).
        // 같은 요일의 교시는 쉬는 시간까지 이어 붙어 한 구간이 된다.
        final periods = <String>{
          for (final m in RegExp(
            r'([월화수목금토])(\d+)',
          ).allMatches(course.sourceSchedule))
            '${m[1]}${m[2]}',
        };
        // n교시는 base + n×slot에 시작한다. 구간이 덮는 교시가 원문 교시와
        // 정확히 같아야 한 교시 밀린 시각도 잡힌다.
        final covered = <String>{};
        for (final meeting in course.meetings) {
          final tue =
              meeting.weekday == DateTime.tuesday ||
              meeting.weekday == DateTime.thursday;
          final slot = tue ? 90 : 60;
          final base = tue ? 450 : 480;
          expect(
            (meeting.originalStartMinute - base) % slot,
            0,
            reason: course.sourceId,
          );
          expect(
            (meeting.originalEndMinute - meeting.originalStartMinute) % slot,
            0,
            reason: course.sourceId,
          );
          for (
            var minute = meeting.originalStartMinute;
            minute < meeting.originalEndMinute;
            minute += slot
          ) {
            covered.add(
              '${'월화수목금토일'[meeting.weekday - 1]}${(minute - base) ~/ slot}',
            );
          }
        }
        expect(covered, periods, reason: course.sourceId);
        expect(
          course.meetings.fold<int>(
            0,
            (sum, m) => sum + m.originalEndMinute - m.originalStartMinute,
          ),
          periods.fold<int>(
            0,
            (sum, p) => sum + ('화목'.contains(p[0]) ? 90 : 60),
          ),
          reason: course.sourceId,
        );
        final added = course.toTimetable(
          id: 'course-$index',
          mode: LectureMode.inPerson,
        );
        expect(added.isValid, isTrue, reason: course.sourceId);
        expect(added.note, course.displayRemarks);
        expect(added.sourceId, course.sourceId);
        final reloaded = TimetableClass.fromJson(added.toJson());
        expect(reloaded.isValid, isTrue);
        expect(reloaded.note, course.displayRemarks);
        expect(
          reloaded.meetings.map((m) => m.toJson()),
          added.meetings.map((m) => m.toJson()),
        );
      }
    });
  }

  test(
    'official ambiguous tokens stay searchable while verified Saturday adds',
    () {
      final courses = UniversityDataset.fromJson(source('gwangju')).courses;
      final ambiguous = courses.singleWhere(
        (c) => c.code == 'JAU0002' && c.section == '1',
      );
      expect(ambiguous.sourceSchedule, '****');
      expect(ambiguous.scheduleStatus, 'unscheduled');
      expect(ambiguous.hasSchedulableMeetings, isFalse);
      expect(ambiguous.canAddToTimetable, isTrue);
      expect(ambiguous.matchesQuery('자유과제2'), isTrue);

      final late = courses.singleWhere(
        (c) => c.code == 'BIO3078' && c.section == '1',
      );
      expect(late.sourceSchedule, '수10수11수12수13');
      // Periods past the official table continue the same 60-minute slot
      // (2026-11-23 user decision): 10교시 18:00 to the end of 13교시 22:00.
      expect(late.scheduleStatus, 'scheduled');
      expect(late.meetings.single.originalStartMinute, 18 * 60);
      expect(late.meetings.single.originalEndMinute, 22 * 60);

      final saturday = courses.singleWhere(
        (c) => c.code == 'HRT4038' && c.section == '1',
      );
      expect(saturday.sourceSchedule, '토0토1토2토3');
      expect(saturday.hasSchedulableMeetings, isTrue);
      expect(saturday.meetings.single.weekday, DateTime.saturday);
      expect(saturday.meetings.single.originalStartMinute, 480);
      expect(saturday.meetings.single.originalEndMinute, 720);
      expect(saturday.meetings.single.endMinute, 720);
    },
  );

  test('empty course meetings require explicit source status', () {
    final raw = (source('gwangju')['courses'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere(
          (c) => c['courseCode'] == 'KTM2073' && c['section'] == '5',
        );
    expect(UniversityCourse.fromJson(raw).scheduleStatus, 'unscheduled');
    expect(
      () => UniversityCourse.fromJson({...raw}..remove('scheduleStatus')),
      throwsFormatException,
    );
    expect(
      () => UniversityCourse.fromJson({...raw, 'scheduleStatus': 'scheduled'}),
      throwsFormatException,
    );
  });
}
