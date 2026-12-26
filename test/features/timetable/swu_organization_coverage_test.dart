import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'SWU leaves only user-held labels without an official affiliation',
    () async {
      final catalog = await UniversityCatalog.load(university: 'swu');
      final gaps = OrganizationGaps();
      for (final dataset in catalog.where((d) => d.universityId == 'swu')) {
        for (final course in dataset.courses) {
          gaps.add(course, campus: dataset.campus);
        }
      }
      expect(gaps.raw, isEmpty);
      // Needs a user decision: the public course search lists 교환학과 as a
      // department, but no official page places it under a college or
      // program system.
      expect(gaps.orphans, {'main 교환학과'});
    },
  );
}
