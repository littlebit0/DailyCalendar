import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/data/course_organization_directory.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/university_course.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/timetable/pack_release_assets.dart';

typedef Json = Map<String, dynamic>;

/// 읽힌 칸 이름을 모으는 강좌 자료.
class _RecordingCourse extends MapBase<String, dynamic> {
  _RecordingCourse(this._source);
  final Json _source;
  final read = <String>{};

  @override
  dynamic operator [](Object? key) {
    read.add(key as String);
    return _source[key];
  }

  @override
  Iterable<String> get keys => throw UnsupportedError('모든 칸을 읽으면 안 된다');
  @override
  void operator []=(String key, dynamic value) => throw UnsupportedError('');
  @override
  void clear() => throw UnsupportedError('');
  @override
  dynamic remove(Object? key) => throw UnsupportedError('');
}

String _courseText(UniversityCourse course) => jsonEncode([
  course.toTimetable(id: 'x', mode: LectureMode.inPerson).toJson(),
  course.titleAliases,
  course.sourceClassification,
  course.sourceClassificationGroup,
  course.sourceSchedule,
  course.sourceClassroom,
  course.scheduleStatus,
  course.remarks,
  course.credits,
  course.departments,
  course.departmentCredits,
  course.departmentClassifications,
  course.departmentRemarks,
  [
    for (final unit in course.offeringOrganizations)
      [unit.key, unit.displayGroup],
  ],
]);

void main() {
  test('every release build packs the assets right before building', () {
    var builds = 0;
    for (final name in ['apple', 'installers', 'linux']) {
      final lines = File(
        '.github/workflows/release-$name.yml',
      ).readAsLinesSync();
      var packed = false;
      for (final line in lines) {
        if (line.contains('flutter pub get')) packed = false;
        if (line.contains('dart tool/timetable/pack_release_assets.dart')) {
          packed = true;
        }
        if (line.contains(RegExp('flutter build .*--release'))) {
          builds++;
          expect(packed, isTrue, reason: '$name: $line');
        }
      }
    }
    expect(builds, 7);
  });

  final files = [
    for (final file in Directory('assets/timetable').listSync())
      if (file is File) file,
  ]..sort((a, b) => a.path.compareTo(b.path));

  test('every course field the app reads is packaged', () {
    final data =
        jsonDecode(
              File('assets/timetable/smu-seoul-2026-2.json').readAsStringSync(),
            )
            as Json;
    final course = _RecordingCourse((data['courses'] as List).first as Json);
    UniversityCourse.fromJson(course);
    // appRemarks는 강좌 밖의 목록에서 앱이 넣어 주는 값이다.
    expect(course.read.difference({'appRemarks'}), packagedCourseFields);
  });

  test(
    'packaged assets build the same courses for every school',
    () {
      var evidence = 0;
      var courses = 0;
      for (final file in files) {
        final source = file.readAsStringSync();
        final packed = packTimetableAsset(source);
        final original = jsonDecode(source);
        if (original is! Json || original['courses'] is! List) {
          expect(packed, source, reason: file.path);
          continue;
        }
        final json = jsonDecode(packed) as Json;
        expect(
          jsonEncode({...json, 'courses': null}),
          jsonEncode({...original, 'courses': null}),
          reason: file.path,
        );
        for (final course in original['courses'] as List) {
          if ((course as Json).containsKey('metadata')) evidence++;
        }
        final school = original['universityId'] as String? ?? 'smu';
        final directory = CourseOrganizationDirectory.fromJson(
          jsonDecode(
                File(
                  'assets/timetable/organizations/$school.json',
                ).readAsStringSync(),
              )
              as Json,
        );
        final before = UniversityDataset.fromJson(
          original,
          organizationDirectory: directory,
        );
        final after = UniversityDataset.fromJson(
          json,
          organizationDirectory: directory,
        );
        expect(after.courses, hasLength(before.courses.length));
        for (var i = 0; i < before.courses.length; i++) {
          if (_courseText(after.courses[i]) != _courseText(before.courses[i])) {
            fail('${file.path} ${before.courses[i].sourceId}');
          }
        }
        courses += before.courses.length;
      }
      expect(files, hasLength(147));
      expect(courses, greaterThan(170000));
      // 저장소의 원본에는 근거 칸이 그대로 있다.
      expect(evidence, greaterThan(10000));
    },
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
