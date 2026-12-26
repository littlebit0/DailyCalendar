import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/presentation/university_course_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

UniversityDataset _dataset({
  required String campus,
  String published = '',
  String? collected,
  String id = 'course',
}) => UniversityDataset.fromJson({
  'schemaVersion': 1,
  'campus': campus,
  'academicYear': 2026,
  'semester': '2',
  'publishedDate': published,
  'sourceUrl': 'https://school.example/notice',
  'collectedDate': ?collected,
  'courses': [
    {
      'sourceId': id,
      'campus': campus,
      'academicYear': 2026,
      'semester': '2',
      'courseCode': 'c',
      'courseName': '수업',
      'section': '1',
      'professor': '담당 교수',
      'credits': null,
      'departmentCredits': {'가학과': 3},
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
  testWidgets('a school without a published date shows when it was collected '
      '(#1393)', (tester) async {
    await _open(tester, [_dataset(campus: 'a', collected: '2026-10-12')]);
    expect(find.text('자료 기준일: 게시일 없음(수집일 2026-10-12)'), findsOneWidget);
  });

  testWidgets('no date at all hides the line (#1393)', (tester) async {
    await _open(tester, [
      _dataset(campus: 'a'),
      _dataset(campus: 'a', id: 'second'),
    ]);
    expect(find.textContaining('자료 기준일'), findsNothing);
  });

  testWidgets('published dates stay as they were (#1393)', (tester) async {
    await _open(tester, [
      _dataset(campus: 'a', published: '2026-09-23', collected: '2026-10-12'),
      _dataset(campus: 'a', published: '2026-09-18', id: 'second'),
      _dataset(campus: 'a', id: 'third'),
    ]);
    expect(find.text('자료 기준일: 2026-09-23, 2026-09-18'), findsOneWidget);
  });
}
