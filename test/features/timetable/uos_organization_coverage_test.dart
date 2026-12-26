import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('UOS opening labels all belong to an official organization', () async {
    final catalog = await UniversityCatalog.load(university: 'uos');
    final gaps = OrganizationGaps();
    final colleges = <String>{};
    for (final dataset in catalog.where((d) => d.universityId == 'uos')) {
      for (final course in dataset.courses) {
        gaps.add(course);
        for (final o in course.offeringOrganizations) {
          if (o.college != null) colleges.add(o.college!);
        }
      }
    }
    // Labels that name a college join that college's own chip on screen.
    expect(gaps.raw, {
      '경영대학',
      '공과대학',
      '도시과학대학',
      '예술체육대학',
      '인공지능융합대학',
      '인문대학',
      '자연과학대학',
      '정경대학',
    });
    expect(colleges, containsAll(gaps.raw));
    expect(gaps.orphans, isEmpty);
  });
}
