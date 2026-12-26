import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Inje leaves only native administrative targets without an affiliation',
    () async {
      final catalog = await UniversityCatalog.load(university: 'inje');
      final gaps = OrganizationGaps();
      for (final dataset in catalog.where((d) => d.universityId == 'inje')) {
        for (final course in dataset.courses) {
          gaps.add(course, campus: dataset.campus);
        }
      }
      // 대체교과목·현장실습학기제 are native target labels, not departments;
      // whether they get their own chip is a user decision.
      expect(gaps.raw, {
        'unknown 대체교과목',
        'unknown 대체교과목(3)',
        'unknown 현장실습학기제',
      });
      expect(gaps.orphans, isEmpty);
    },
  );
}
