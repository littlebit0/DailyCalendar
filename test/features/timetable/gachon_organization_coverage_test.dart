import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Gachon has no label without an official affiliation', () async {
    final catalog = await UniversityCatalog.load(university: 'gachon');
    final gaps = OrganizationGaps();
    for (final dataset in catalog.where((d) => d.universityId == 'gachon')) {
      for (final course in dataset.courses) {
        gaps.add(course, campus: dataset.campus);
      }
    }
    // 관경3·4 sit under both the timetable tree's 사회과학대학 and the current
    // 경영대학 page (transitional), 국문3 under AI인문대학, and former
    // department names marked (폐기) in the timetable tree have no chip.
    expect(gaps.raw, isEmpty);
    expect(gaps.orphans, isEmpty);
  });
}
