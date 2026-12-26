import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Jeju leaves only the user-held label without an official affiliation',
    () async {
      final catalog = await UniversityCatalog.load(university: 'jeju');
      final gaps = OrganizationGaps();
      for (final dataset in catalog.where((d) => d.universityId == 'jeju')) {
        for (final course in dataset.courses) {
          gaps.add(course, campus: dataset.campus);
        }
      }
      // Held for a user decision: nine 교양 rows carry the 이수구분
      // 글로벌자율전공, which the course guide calls 교양교과목 but whose name
      // reads as a major classification.
      expect(gaps.raw, {'unknown 제주대학교 교양'});
      expect(gaps.orphans, isEmpty);
    },
  );
}
