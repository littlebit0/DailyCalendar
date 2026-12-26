import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('HUFS places every major label under an official affiliation', () async {
    final catalog = await UniversityCatalog.load(university: 'hufs');
    final gaps = OrganizationGaps();
    var courses = 0;
    for (final dataset in catalog.where((d) => d.universityId == 'hufs')) {
      for (final course in dataset.courses) {
        courses++;
        gaps.add(course, campus: dataset.campus);
      }
    }
    expect(courses, 3372);
    expect(gaps.raw, isEmpty);
    expect(gaps.orphans, isEmpty);
  });
}
