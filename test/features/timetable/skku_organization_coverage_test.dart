import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

import '../../support/suspended_assets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'SKKU leaves only user-held labels without an official affiliation',
    () async {
      final catalog = await UniversityCatalog.load(
        bundle: SuspendedAssetBundle(),
        university: 'skku',
      );
      final gaps = OrganizationGaps();
      for (final dataset in catalog.where((d) => d.universityId == 'skku')) {
        for (final course in dataset.courses) {
          gaps.add(course, campus: dataset.campus);
        }
      }
      // These need a user decision: '공통교양' is the collector's label for the
      // official '학사-교양/기타/DS과목' query, not an official unit name; the
      // other labels sit under more than one official timetable college tree
      // or are a former program name.
      expect(gaps.raw, {
        'humanities 공통교양',
        'humanities 융합소프트웨어연계전공-SCSC',
        'humanities 융합소프트웨어연계전공-SW융합',
        'humanities 인포매틱스융합전공',
        'icampus 인포매틱스융합전공',
        'naturalScience 공통교양',
        'naturalScience 융합소프트웨어연계전공-SCSC',
        'naturalScience 융합소프트웨어연계전공-SW융합',
        'naturalScience 인포매틱스융합전공',
      });
      expect(gaps.orphans, isEmpty);
    },
  );
}
