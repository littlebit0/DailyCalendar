import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'INU leaves only user-held labels without an official affiliation',
    () async {
      final catalog = await UniversityCatalog.load(university: 'inu');
      final gaps = OrganizationGaps();
      for (final dataset in catalog.where((d) => d.universityId == 'inu')) {
        for (final course in dataset.courses) {
          gaps.add(course, campus: dataset.campus);
        }
      }
      // Other-university HUSS consortium courses: whether they belong under
      // the HUSS virtual faculty is a user decision, not a published fact.
      expect(gaps.raw, {'unknown HUSS(타대학)'});
      expect(gaps.orphans, isEmpty);
    },
  );
}
