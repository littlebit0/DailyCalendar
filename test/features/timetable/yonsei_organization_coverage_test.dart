import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Yonsei leaves only user-held labels without an official affiliation',
    () async {
      final catalog = await UniversityCatalog.load(university: 'yonsei');
      final gaps = OrganizationGaps();
      for (final dataset in catalog.where((d) => d.universityId == 'yonsei')) {
        for (final course in dataset.courses) {
          gaps.add(course, campus: dataset.campus);
        }
      }
      // These need a user decision: pre-2010 curriculum areas, a graduate
      // label, the first-year medical tree node, and transitional
      // affiliations whose official college differs by entering cohort.
      expect(gaps.raw, {
        for (final campus in ['sinchon', 'international']) ...{
          for (final area in [
            '건강과스포츠',
            '문학과예술',
            '사회와가치',
            '외국어와세계이해',
            '인간이해와역사',
            if (campus == 'sinchon') '과학과기술',
          ])
            '$campus 학부선택(~2009학번) $area',
          for (final area in ['문화의이해', '사회의이해', '세계의이해', '인간의이해', '자연의이해'])
            '$campus 학부필수(~2009학번) $area',
        },
        'international 의·치·간(1학년) 간호(1학년)',
        'international 의·치·간(1학년) 의예과(1학년)',
        'international 의·치·간(1학년) 치의예과(1학년)',
        'mirae 동아시아국제학부 EAST ASIAN ECONOMY AND BUSINESS',
        'mirae 동아시아국제학부 EAST ASIAN POLITICS AND CULTURE',
        'mirae 동아시아국제학부 공통',
        'mirae 보건과학부(야간) 보건과학부(야간)(2022학년도 편입생~)',
        // Restored closed course (2026-11-23): no college prefix in the label.
        'mirae 치위생학과(~2020학번) 치위생전공',
        'sinchon Study Abroad Course Graduate',
        'sinchon 공통 창업,현장실습',
      });
      expect(gaps.orphans, isEmpty);
    },
  );
}
