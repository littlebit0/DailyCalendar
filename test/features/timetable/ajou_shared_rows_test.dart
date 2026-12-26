import 'dart:convert';

import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/university_course.dart';
import 'package:daily/features/timetable/presentation/university_course_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/file_asset_bundle.dart';

void main() {
  late List<UniversityDataset> catalog;
  late List<UniversityCourse> courses;
  setUpAll(() async {
    catalog = await UniversityCatalog.load(
      bundle: FileAssetBundle(),
      university: 'ajou',
    );
    courses = catalog.expand((dataset) => dataset.courses).toList();
  });

  test('departments sharing one class share one row (#1394)', () {
    final merged = courses.where((c) => c.sourceIdAliases.isNotEmpty);
    expect(merged, hasLength(290));
    expect(merged.fold<int>(0, (n, c) => n + c.sourceIdAliases.length), 432);
    // Rows that still share code and section differ in professor or time.
    final seen = <String>{};
    for (final course in courses) {
      expect(
        seen.add(
          jsonEncode([
            course.code,
            course.section,
            course.professor,
            for (final meeting in course.meetings) meeting.toJson(),
          ]),
        ),
        isTrue,
        reason: course.sourceId,
      );
    }
    final shared = courses.singleWhere(
      (c) => c.code == 'PBA111' && c.section == '1',
    );
    expect(shared.departments, hasLength(6));
    expect(shared.departmentClassifications['심리학과 / 심리학전공(과)'], '전공과목');
    expect(shared.departmentClassifications['경제학과'], '기초과목');
    expect(shared.departmentCredits, hasLength(6));
    for (final unit in shared.offeringOrganizations) {
      expect(shared.matchesOrganization(unit), isTrue);
    }
    expect({
      for (final unit in shared.offeringOrganizations) unit.sourceLabel,
    }, shared.departments.toSet());
  });

  testWidgets('a class added from an old row stays added (#1394)', (
    tester,
  ) async {
    final shared = courses.singleWhere(
      (c) => c.code == 'PBA111' && c.section == '1',
    );
    SharedPreferences.setMockInitialValues({});
    final store = TimetableStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    await store.selectTerm(2026, '2');
    final saved = TimetableClass.fromJson({
      ...shared.toTimetable(id: 'old', mode: LectureMode.inPerson).toJson(),
      'sourceId': shared.sourceIdAliases.last,
      'note': '내 메모',
    });
    await store.save(saved);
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
            store: store,
            university: 'ajou',
            initialCampus: 'main',
            loadCatalog: () async => catalog,
            onAdd: (_, _) async => true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'PBA111-1');
    await tester.pumpAndSettle();
    final card = find.byKey(ValueKey('course-card-${shared.sourceId}'));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.textContaining('추가됨')),
      findsOneWidget,
    );
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.textContaining('겹'), findsNothing);
    expect(store.activeClasses.single.toJson(), saved.toJson());
  });
}
