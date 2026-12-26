import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/presentation/university_course_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/file_asset_bundle.dart';

void main() {
  final catalogs = <String, List<UniversityDataset>>{};
  const schools = [
    'hansung', 'cnu', 'swu', 'yonsei', 'skku', 'sku', 'inje', //
    'inu', 'sunmoon', 'jnu', 'jeju', 'sookmyung', 'daegu', 'hanyang',
  ];
  setUpAll(() async {
    for (final school in schools) {
      catalogs[school] = await UniversityCatalog.load(
        bundle: FileAssetBundle(),
        university: school,
      );
    }
  });

  final bundle = find.byKey(const ValueKey('course-other-departments'));

  Future<void> open(WidgetTester tester, String school, String campus) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 6000);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = TimetableStore(await SharedPreferences.getInstance());
    await store.selectTerm(2026, '2');
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ko'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: UniversityCoursePanel(
            key: ValueKey('$school-$campus'),
            store: store,
            university: school,
            initialCampus: campus,
            loadCatalog: () async => catalogs[school]!,
            onAdd: (_, _) async => true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('course-filters-toggle')));
    await tester.pumpAndSettle();
  }

  Iterable<String> chips(WidgetTester tester, String prefix) => tester
      .widgetList<ChoiceChip>(find.byType(ChoiceChip))
      .map((chip) => chip.key)
      .whereType<ValueKey<String>>()
      .map((key) => key.value)
      .where((key) => key.startsWith(prefix));

  testWidgets('every school keeps items without a college in one bundle '
      '(#1395)', (tester) async {
    final bundled = <String>{};
    for (final school in schools) {
      for (final campus in {for (final d in catalogs[school]!) d.campus}) {
        await open(tester, school, campus);
        if (bundle.evaluate().isEmpty) continue;
        bundled.add(school);
        // Nothing without a college is left outside the closed bundle.
        expect(chips(tester, 'course-source-'), isEmpty, reason: school);
        expect(
          chips(tester, 'course-department-\u0000'),
          isEmpty,
          reason: school,
        );
        await tester.tap(bundle);
        await tester.pumpAndSettle();
        expect(
          chips(tester, 'course-source-').length +
              chips(tester, 'course-department-\u0000').length,
          greaterThan(0),
          reason: school,
        );
        expect(tester.takeException(), isNull);
      }
    }
    expect(bundled, schools.toSet());
  });

  testWidgets('a bundled item keeps its published name and its courses '
      '(#1395)', (tester) async {
    await open(tester, 'hansung', 'main');
    await tester.tap(bundle);
    await tester.pumpAndSettle();
    for (final label in ['경영학부', '회화과', 'IPP', '학점인정']) {
      expect(find.widgetWithText(ChoiceChip, label), findsOneWidget);
    }
    await tester.tap(find.widgetWithText(ChoiceChip, '회화과'));
    await tester.pumpAndSettle();
    final expected = catalogs['hansung']!
        .where((dataset) => dataset.campus == 'main')
        .expand((dataset) => dataset.courses)
        .where(
          (course) =>
              course.departments.contains('회화과') &&
              course.isMajorForSourceDepartment('회화과'),
        );
    expect(expected, isNotEmpty);
    for (final course in expected) {
      expect(
        find.byKey(ValueKey('course-card-${course.sourceId}')),
        findsOneWidget,
      );
    }
    // The bundle stays open around the chosen item.
    expect(find.widgetWithText(ChoiceChip, '회화과'), findsOneWidget);
  });
}
