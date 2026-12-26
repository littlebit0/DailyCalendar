import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/organization_gaps.dart';

import '../../support/suspended_assets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Hanyang leaves only user-held labels without an official affiliation',
    () async {
      final catalog = await UniversityCatalog.load(
        bundle: SuspendedAssetBundle(),
        university: 'hanyang',
      );
      final gaps = OrganizationGaps();
      for (final dataset in catalog.where((d) => d.universityId == 'hanyang')) {
        for (final course in dataset.courses) {
          gaps.add(course, campus: dataset.campus);
        }
      }
      // No official page lists this ERICA major, so its college is held for
      // a user decision instead of guessed.
      expect(gaps.raw, {'erica 지속가능건축융합전공'});
      expect(gaps.orphans, isEmpty);
    },
  );
}
