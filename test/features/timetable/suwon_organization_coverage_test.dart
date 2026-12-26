import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Suwon places every opening label under an official unit', () async {
    final catalog = await UniversityCatalog.load(university: 'suwon');
    final gaps = OrganizationGaps();
    final direct = <String>{};
    for (final dataset in catalog.where((d) => d.universityId == 'suwon')) {
      for (final course in dataset.courses) {
        gaps.add(course);
        for (final o in course.offeringOrganizations) {
          if (o.department == null) direct.add('${o.college}/${o.sourceLabel}');
        }
      }
    }
    expect(gaps.raw, isEmpty);
    expect(gaps.orphans, isEmpty);
    expect(direct, {
      '경영공학대학/경영공학대학>>경영공학대학',
      '인문사회융합대학/인문사회융합대학>>인문사회융합대학',
      '자유전공학부/자유전공학부>>자유전공학부',
    });
  });
}
