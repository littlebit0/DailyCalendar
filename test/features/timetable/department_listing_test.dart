import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/data/course_organization_directory.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/domain/university_course.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(String path) =>
    Map<String, dynamic>.from(jsonDecode(File(path).readAsStringSync()) as Map);

UniversityDataset _dataset(String path) {
  final raw = _json(path);
  final school = raw['universityId'] as String? ?? 'smu';
  return UniversityDataset.fromJson(
    raw,
    organizationDirectory: CourseOrganizationDirectory.fromJson(
      _json('assets/timetable/organizations/$school.json'),
    ),
  );
}

/// Courses of [department] as the course search lists them.
List<UniversityCourse> _listed(UniversityDataset data, String department) => [
  for (final course in data.courses)
    if (course.offeringOrganizations.any(
          (unit) =>
              unit.department == department &&
              course.isListedForOrganization(unit),
        ) ||
        course.departments.contains(department) &&
            course.isListedForSourceDepartment(department))
      course,
];

bool _has(UniversityCourse course, String classification) =>
    course.departmentClassifications.containsValue(classification);

void main() {
  test('Hanbat required in-depth majors and special courses are listed', () {
    final data = _dataset('assets/timetable/hanbat-daejeon-2026-2.json');
    final listed = _listed(data, '설비공학과');
    final evaluation = listed.singleWhere(
      (course) => course.codeAndSection == 'BNPE3202-01',
    );
    expect(evaluation.title, contains('건물에너지성능평가'));
    expect(evaluation.isMajorForSourceDepartment('설비공학과'), isTrue);

    final capstone = _listed(
      data,
      '기계공학과',
    ).where((course) => _has(course, '특필')).toList();
    expect(capstone, hasLength(24));
    for (final course in capstone) {
      expect(course.isMajorForSourceDepartment('기계공학과'), isFalse);
      expect(course.listedClassificationLabelsForSourceDepartment('기계공학과'), [
        '특필',
      ]);
    }
  });

  test('SKKU laboratory courses are majors of every linked department', () {
    var count = 0;
    for (final campus in ['humanities', 'naturalScience', 'icampus']) {
      final data = _dataset('assets/timetable/skku-$campus-2026-2.json');
      for (final course in data.courses.where((c) => _has(c, '실험실습'))) {
        count++;
        for (final MapEntry(:key, :value)
            in course.departmentClassifications.entries) {
          if (value != '실험실습') continue;
          expect(
            course.isMajorForSourceDepartment(key),
            isTrue,
            reason: '${course.sourceId} $key',
          );
        }
      }
    }
    expect(count, 110);
  });

  test('Suwon career seminars are listed under their own label', () {
    final data = _dataset('assets/timetable/suwon-unknown-2026-2.json');
    final seminars = data.courses.where((c) => _has(c, '전취')).toList();
    expect(seminars, isNotEmpty);
    for (final course in seminars) {
      final department = course.departments.single;
      expect(course.isListedForSourceDepartment(department), isTrue);
      expect(course.isMajorForSourceDepartment(department), isFalse);
    }
  });

  test('Kyonggi department abbreviations are majors of that department', () {
    final data = _dataset('assets/timetable/kyonggi-suwon-2026-2.json');
    final marked = data.courses
        .where((course) => course.sourceClassificationGroup == '전공')
        .toList();
    expect(marked, hasLength(654));
    expect(
      marked.every((c) => c.isMajorForSourceDepartment(c.departments.single)),
      isTrue,
    );
    for (final department in ['미술경영전공', '나노ㆍ반도체전공']) {
      expect(_listed(data, department), isNotEmpty, reason: department);
    }
    for (final course in data.courses.where(
      (c) => _has(c, '직필') || _has(c, '직선') || _has(c, '직자'),
    )) {
      expect(course.departments.any(course.isListedForSourceDepartment), false);
    }
  });

  // An unmapped label hides its courses from department search. Decide whether
  // it is a major before adding it to the fixture.
  test('every classification the app does not list is a reviewed one', () {
    final reviewed = _json(
      'test/fixtures/timetable_labels_outside_departments.json',
    );
    final unknown = <String>{};
    for (final path
        in (jsonDecode(File('assets/timetable/catalog.json').readAsStringSync())
                as List)
            .cast<String>()) {
      final raw = _json(path);
      final school = raw['universityId'] as String? ?? 'smu';
      final known = (reviewed[school] as Map?)?.keys.toSet() ?? const {};
      for (final course in raw['courses'] as List) {
        final row = Map<String, dynamic>.from(course as Map);
        final labels = {
          ...?(row['departmentClassifications'] as Map?)?.values,
          row['classification'],
        }.whereType<String>().where((label) => label.trim().isNotEmpty);
        for (final label in labels) {
          if (known.contains(label) || unknown.contains('$school $label')) {
            continue;
          }
          final only = UniversityCourse.fromJson({
            ...row,
            'departments': ['학과'],
            'departmentClassifications': {'학과': label},
            'departmentRemarks': <String, String>{},
          });
          if (only.categoriesFor().single == CourseCategory.unknown &&
              !only.isListedForSourceDepartment('학과')) {
            unknown.add('$school $label');
          }
        }
      }
    }
    expect(unknown, isEmpty);
  });
}
