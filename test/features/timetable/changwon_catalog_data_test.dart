import 'dart:convert';
import '../../support/source_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/features/timetable/domain/university_course.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/domain/timetable.dart';

void main() {
  test(
    'Changwon campuses share the integrated catalog; other schools stay unavailable',
    () {
      for (final id in [
        'institution:academyinfo:0000028',
        'academyinfo:0000028',
      ]) {
        final profile = AcademicProfile(
          universityId: id,
          universityName: '국립창원대학교',
          schoolKind: 'fourYear',
        );
        expect(profile.timetableUniversity, 'changwon');
        expect(profile.timetableCampus, 'unknown');
        // The integrated catalog also lists Geochang/Namhae-only rows.
        for (final (campus, supported) in [
          ('academyinfo:0003297', true),
          ('academyinfo:0003298', true),
          ('academyinfo:0000117', false),
        ]) {
          expect(
            AcademicProfile(
              universityId: id,
              universityName: '국립창원대학교',
              schoolKind: 'fourYear',
              campusId: campus,
            ).timetableSupported,
            supported,
          );
        }
      }
      expect(courseCategory('균교'), CourseCategory.generalEducation);
      expect(courseCategory('확교'), CourseCategory.generalEducation);
      expect(courseCategory('자선'), CourseCategory.general);
    },
  );
  test(
    'Changwon native identity and official period clocks stay exact',
    () {
      const root = 'work/university-research/catalog-v/';
      final raw =
          jsonDecode(
                fixtureFile(
                  'assets/timetable/changwon-unknown-2026-2.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final dataset = UniversityDataset.fromJson(raw);
      final source =
          jsonDecode(
                fixtureFile(
                  '${root}changwon-current-educational-rows-20261008.json',
                ).readAsStringSync(),
              )
              as List;
      // 2026-10-23 재조회에서 값이 바뀐 행만 덮어쓴다(행 추가·삭제 없음).
      final changed =
          (jsonDecode(
                    fixtureFile(
                      'test/fixtures/changwon_public_rows_changes_20261023.json',
                    ).readAsStringSync(),
                  )
                  as Map)['rows']
              as List;
      String rowKey(dynamic r) =>
          '${r['query']['big']}/${r['query']['detail']}/${r['code']}-${r['section']}';
      final updates = {for (final r in changed) rowKey(r): r};
      expect(
        source.where((r) => updates.containsKey(rowKey(r))),
        hasLength(changed.length),
      );
      final original = <String, List<dynamic>>{};
      for (final r in [for (final r in source) updates[rowKey(r)] ?? r]) {
        original.putIfAbsent('${r['code']}-${r['section']}', () => []).add(r);
      }
      expect(dataset.courses, hasLength(1754));
      for (final r in raw['courses'] as List) {
        expect(
          r['sourceEducation']['originalPublicRows'],
          original['${r['courseCode']}-${r['section']}'],
        );
        expect(r['courseCode'], matches(RegExp(r'^[A-Z]{3}\d{4}$')));
        expect(r['section'], matches(RegExp(r'^\d{2}$')));
      }
      expect(
        dataset.courses.where((c) => c.hasSchedulableMeetings),
        hasLength(1501),
      );
      expect(dataset.courses.expand((c) => c.meetings), hasLength(30269));
      // 15A·15B use the official 학사안내 period table (22:30~23:20).
      final night = dataset.courses.singleWhere((c) => c.code == 'AHA0132');
      expect(night.meetings, hasLength(12));
      for (final m in night.meetings) {
        expect(
          [m.weekday, m.originalStartMinute, m.originalEndMinute],
          [5, 1250, 1400],
        );
      }
      final examNight = dataset.courses.singleWhere((c) => c.code == 'BMA3007');
      expect(
        examNight.meetings.where((m) => m.date == '2026-10-22').single,
        isA<ClassMeeting>()
            .having((m) => m.originalStartMinute, 'start', 1140)
            .having((m) => m.originalEndMinute, 'end', 1200),
      );
      expect(
        raw['courses'].where((c) => c['scheduleStatus'] == 'unrecognized'),
        isEmpty,
      );
      // 운영 방식 보류였던 강좌도 공식 교시로 확정한다(apply_changwon_held_periods.py).
      final remote = dataset.courses.singleWhere(
        (c) => c.sourceId == 'changwon/unknown/2026/2/UGA1009-00',
      );
      expect(remote.meetings, hasLength(13));
      expect(
        [
          remote.meetings.first.weekday,
          remote.meetings.first.originalStartMinute,
          remote.meetings.first.originalEndMinute,
          remote.meetings.first.classroom,
        ],
        [4, 1100, 1250, '99999'],
      );
    },
  );
}
