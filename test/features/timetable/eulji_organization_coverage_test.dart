import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Eulji restores the partial catalog with every label affiliated',
    () async {
      final catalog = await UniversityCatalog.load(university: 'eulji');
      final datasets = catalog.where((d) => d.universityId == 'eulji').toList();
      expect(
        {for (final d in datasets) d.campus: d.courses.length},
        {'seongnam': 397, 'uijeongbu': 39, 'daejeon': 2},
      );

      final gaps = OrganizationGaps();
      for (final dataset in datasets) {
        for (final course in dataset.courses) {
          // Daejeon's two official online electives publish no period.
          expect(
            dataset.campus == 'daejeon'
                ? course.scheduleStatus == 'unscheduled' &&
                      !course.hasSchedulableMeetings
                : course.hasSchedulableMeetings,
            isTrue,
            reason: course.sourceId,
          );
          gaps.add(course, campus: dataset.campus);
        }
      }
      expect(gaps.raw, isEmpty);
      expect(gaps.orphans, isEmpty);
    },
  );

  test('Eulji course names never carry the section column', () async {
    final catalog = await UniversityCatalog.load(university: 'eulji');
    var checked = 0;
    for (final dataset in catalog.where((d) => d.universityId == 'eulji')) {
      for (final course in dataset.courses) {
        checked++;
        expect(course.title.trim(), course.title, reason: course.sourceId);
        expect(
          course.title,
          isNot(matches(RegExp(r'\s{2,}'))),
          reason: course.sourceId,
        );
        if (course.section.isNotEmpty) {
          expect(
            course.title.endsWith(' ${course.section}'),
            isFalse,
            reason: course.sourceId,
          );
        }
      }
    }
    expect(checked, 438);
  });

  // #1914: 학과 시간표 칸의 학점과 이수구분을 과목명에서 떼어 제자리에 둔다.
  test('Eulji keeps credits and classification out of course names', () async {
    final seongnam = (await UniversityCatalog.load(
      university: 'eulji',
    )).singleWhere((d) => d.universityId == 'eulji' && d.campus == 'seongnam');
    final mixed = RegExp(r'전공|교양|[전교][필선]|학년');
    for (final course in seongnam.courses) {
      expect(course.title, isNot(matches(mixed)), reason: course.sourceId);
    }

    const lab = '임상병리학과';
    final labCourses = seongnam.courses
        .where((c) => c.departments.contains(lab))
        .toList();
    expect(labCourses, hasLength(49));
    for (final course in labCourses) {
      expect(course.credits, isNotNull, reason: course.sourceId);
      expect(course.departmentCredits[lab], course.credits);
    }
    Set<num?> credits(String title) => {
      for (final c in labCourses.where((c) => c.title == title)) c.credits,
    };
    expect(credits('화학Ⅱ'), {3});
    expect(credits('수혈학및실험'), {2});
    expect(credits('졸업종합시험'), {0});
    // 시간표 칸에 학점이 없어 2026 교육과정표에서 가져온 과목.
    expect(credits('글로벌커뮤니케이션2'), {2});
    expect(credits('진균학'), {2});

    final ending = seongnam.courses.singleWhere(
      (c) => c.codeAndSection == '401009-001',
    );
    expect(ending.title, '웰엔딩산업론');
    expect(ending.departmentClassifications, {'장례지도학과': '전공선택'});
    final science = seongnam.courses.singleWhere(
      (c) => c.departments.contains('방사선학과') && c.title == '과학과창의',
    );
    expect(science.departmentClassifications, {'방사선학과': '핵심교양'});
  });

  test('Eulji period slots include the following break', () {
    var checked = 0;
    for (final campus in ['seongnam', 'uijeongbu']) {
      final data =
          jsonDecode(
                File(
                  'assets/timetable/eulji-$campus-2026-2.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      for (final c in data['courses'] as List) {
        final src = c['sourceSchedule'] as String;
        for (final s in c['schedules'] as List) {
          final start = s['startMinute'] as int;
          final end = s['endMinute'] as int;
          if (src.contains('야')) {
            if (src.endsWith('야4~5')) {
              // 공식 표의 4교시 20:25~21:10·5교시 21:00~21:55가 겹쳐 4교시 시작~5교시 끝.
              expect([start, end], [1225, 1315], reason: src);
              checked++;
              continue;
            }
            expect(start, 1080, reason: src);
            // 야1~3 = 18:00~20:25(3교시 뒤 10분 휴식 포함), 야1~2 = 18:00~19:30.
            final last = RegExp(r'야1~(\d)$').firstMatch(src)?[1];
            expect(end, {'2': 1170, '3': 1225}[last], reason: src);
          } else {
            expect(start % 60, 0, reason: src);
            expect(end % 60, 0, reason: src);
          }
          checked++;
        }
      }
    }
    expect(checked, 436);
  });
}
