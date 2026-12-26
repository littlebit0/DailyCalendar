import 'dart:convert';
import 'dart:io';

import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/academic/university_directory.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AcademicProfile profile(String university, [String? campus]) =>
      AcademicProfile(
        universityId: university,
        universityName: '대학교',
        schoolKind: 'fourYear',
        campusId: campus,
      );

  test('Korea University opens the campus the profile names', () {
    const institution = 'institution:academyinfo:0000069';
    for (final (saved, campus) in [
      (profile(institution, 'academyinfo:0000069'), 'seoul'),
      (profile(institution, 'academyinfo:0000070'), 'sejong'),
      // Profiles saved before campuses had their own field.
      (profile(institution), 'seoul'),
      (profile('academyinfo:0000069'), 'seoul'),
      (profile('academyinfo:0000070'), 'sejong'),
    ]) {
      expect(saved.timetableUniversity, 'korea');
      expect(saved.timetableCampus, campus);
    }
  });

  test(
    'every school opens a published campus with most of its courses',
    () async {
      final courses = <String, Map<String, int>>{};
      for (final path
          in (jsonDecode(
                    File('assets/timetable/catalog.json').readAsStringSync(),
                  )
                  as List)
              .cast<String>()) {
        final data = jsonDecode(File(path).readAsStringSync()) as Map;
        (courses[data['universityId'] as String? ?? 'smu'] ??=
                {})[data['campus'] as String] =
            (data['courses'] as List).length;
      }
      final directory = await UniversityDirectory.load();
      final checked = <String>{};
      for (final row in directory.universities) {
        for (final saved in [
          profile(row.institutionId),
          profile(row.institutionId, row.id),
          profile(row.id),
        ]) {
          final campuses = courses[saved.timetableUniversity];
          if (campuses == null || !saved.timetableSupported) continue;
          final opened = campuses[saved.timetableCampus];
          final reason = '${saved.toJson()} ${saved.timetableCampus} $campuses';
          expect(opened, isNotNull, reason: reason);
          // A profile naming one campus of several opens that campus, however
          // small. A profile naming only the school must not land on a sliver.
          if (saved.campusId == null &&
              saved.universityId == row.institutionId) {
            final largest = campuses.values.reduce((a, b) => a > b ? a : b);
            expect(opened! * 2, greaterThanOrEqualTo(largest), reason: reason);
            checked.add(saved.timetableUniversity!);
          }
        }
      }
      expect(checked, courses.keys.toSet());
    },
  );
}
