import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Seoultech places every major offering label under an official unit',
    () async {
      final catalog = await UniversityCatalog.load(university: 'seoultech');
      final gaps = OrganizationGaps();
      for (final dataset in catalog.where(
        (d) => d.universityId == 'seoultech',
      )) {
        for (final course in dataset.courses) {
          gaps.add(course, campus: dataset.campus);
        }
      }
      expect(gaps.raw, isEmpty);
      expect(gaps.orphans, isEmpty);
    },
  );
}
