import 'dart:convert';
import 'dart:io';

import 'package:daily/features/timetable/data/timetable_period_defaults.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/file_asset_bundle.dart';

void main() {
  test('every school with a timetable has a default 2026-2 period', () async {
    final defaults = await TimetablePeriodDefaults.load(
      bundle: FileAssetBundle(),
    );
    final missing = <String>{};
    for (final path
        in (jsonDecode(File('assets/timetable/catalog.json').readAsStringSync())
                as List)
            .cast<String>()) {
      final school =
          (jsonDecode(File(path).readAsStringSync()) as Map)['universityId']
              as String? ??
          'smu';
      if (defaults.periodFor(2026, '2', university: school) == null) {
        missing.add(school);
      }
    }

    expect(missing, isEmpty);
  });

  for (final (school, file) in [
    ('chosun', 'chosun-unknown'),
    ('jbnu', 'jbnu-jeonju'),
  ]) {
    test('weekly $school courses appear on days of the term', () async {
      SharedPreferences.setMockInitialValues({});
      final store = TimetableStore(await SharedPreferences.getInstance());
      final defaults = await TimetablePeriodDefaults.load(
        bundle: FileAssetBundle(),
      );
      await store.seedTermPeriods(defaults.periodsFor(school));
      final course =
          UniversityDataset.fromJson(
            jsonDecode(
                  File('assets/timetable/$file-2026-2.json').readAsStringSync(),
                )
                as Map<String, dynamic>,
          ).courses.firstWhere(
            (course) =>
                course.meetings.isNotEmpty &&
                course.meetings.every((meeting) => meeting.date == null),
          );
      final added = course.toTimetable(id: 'a', mode: LectureMode.inPerson);
      await store.save(added);

      final shown = classOccurrences(
        [added],
        [for (var day = 2; day <= 8; day++) DateTime(2026, 11, day)],
        periodFor: (c) => store.periodFor(c.academicYear, c.semester),
      );

      expect(
        shown.map((occurrence) => occurrence.date.weekday).toSet(),
        course.meetings.map((meeting) => meeting.weekday).toSet(),
      );
    });
  }

  test('a period the user set is not replaced by the new default', () async {
    SharedPreferences.setMockInitialValues({});
    final store = TimetableStore(await SharedPreferences.getInstance());
    final own = TimetablePeriod(
      start: DateTime(2026, 9, 7),
      end: DateTime(2026, 12, 11),
    );
    await store.setTermPeriod(2026, '2', own);
    final defaults = await TimetablePeriodDefaults.load(
      bundle: FileAssetBundle(),
    );
    await store.seedTermPeriods(defaults.periodsFor('chosun'));

    expect(store.periodFor(2026, '2')!.start, own.start);
    expect(store.periodFor(2026, '2')!.end, own.end);
  });
}
