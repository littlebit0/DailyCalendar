import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'CBNU places every major offering label under an official unit',
    () async {
      final catalog = await UniversityCatalog.load(university: 'cbnu');
      var checked = 0;
      final gaps = OrganizationGaps();
      for (final dataset in catalog.where((d) => d.universityId == 'cbnu')) {
        for (final course in dataset.courses) {
          checked++;
          gaps.add(course, campus: dataset.campus);
        }
      }
      expect(checked, greaterThan(0));
      expect(gaps.raw, isEmpty);
      expect(gaps.orphans, isEmpty);
    },
  );
}
