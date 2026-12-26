import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'JNU leaves only user-held labels without an official affiliation',
    () async {
      final catalog = await UniversityCatalog.load(university: 'jnu');
      final gaps = OrganizationGaps();
      for (final dataset in catalog.where((d) => d.universityId == 'jnu')) {
        for (final course in dataset.courses) {
          gaps.add(course, campus: dataset.campus);
        }
      }
      // Needs a user decision: an official general-education area whose
      // courses carry major classifications, with no single owning college.
      expect(gaps.raw, {'gwangju 교양·기타 / 일반교양 / 수의예과/의예과 전문교양'});
      expect(gaps.orphans, isEmpty);
    },
  );
}
