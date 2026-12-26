import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/presentation/university_course_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

UniversityDataset _dataset({required Map<String, num> credits}) =>
    UniversityDataset.fromJson({
      'schemaVersion': 1,
      'campus': 'main',
      'academicYear': 2026,
      'semester': '2',
      'publishedDate': '2026-10-12',
      'sourceUrl': 'https://school.example/notice',
      'courses': [
        {
          'sourceId': 'course',
          'campus': 'main',
          'academicYear': 2026,
          'semester': '2',
          'courseCode': 'c',
          'courseName': '수업',
          'section': '1',
          'professor': '담당 교수',
          'credits': null,
          'departmentCredits': credits,
          'departments': ['가학과', '나학과'],
          'offeringOrganizations': [
            for (final department in ['가학과', '나학과'])
              {
                'college': '테스트 단과대',
                'department': department,
                'sourceLabel': department,
              },
          ],
          'departmentRemarks': <String, String>{},
          'departmentClassifications': <String, String>{},
          'schedules': [
            {
              'weekday': 1,
              'startMinute': 540,
              'endMinute': 600,
              'classroom': '강의실',
            },
          ],
        },
      ],
    });

Future<void> _open(
  WidgetTester tester,
  List<UniversityDataset> datasets,
) async {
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
          store: store,
          loadCatalog: () async => datasets,
          onAdd: (_, _) async => false,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  const differs = '학과마다 학점이 달라요. 학교 원문을 확인해 주세요.';
  const missing = '학점 정보가 없어요. 학교 원문을 확인해 주세요.';
  for (final (label, credits, shown, hidden) in [
    ('no credits', <String, num>{}, missing, differs),
    ('different credits', {'가학과': 2, '나학과': 3}, differs, missing),
  ]) {
    testWidgets('a course with $label says so (#1384)', (tester) async {
      await _open(tester, [_dataset(credits: credits)]);
      await tester.tap(find.byKey(const ValueKey('course')));
      await tester.pumpAndSettle();
      expect(find.text(shown), findsOneWidget);
      expect(find.text(hidden), findsNothing);
      for (final entry in credits.entries) {
        expect(find.text('${entry.key}: ${entry.value}'), findsOneWidget);
      }
    });
  }

  testWidgets('credits known for one department are listed without a claim '
      'that they differ (#1384)', (tester) async {
    await _open(tester, [
      _dataset(credits: {'가학과': 2}),
    ]);
    await tester.tap(find.byKey(const ValueKey('course')));
    await tester.pumpAndSettle();
    expect(find.text('가학과: 2'), findsOneWidget);
    expect(find.text(differs), findsNothing);
    expect(find.text(missing), findsNothing);
  });
}
