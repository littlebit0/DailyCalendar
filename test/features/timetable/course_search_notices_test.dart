import 'dart:convert';
import 'dart:io';

import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/data/university_catalog.dart';
import 'package:daily/features/timetable/presentation/university_course_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _partial = '일부 강좌만 있어요.';
const _reference = '학생 참고용 자료예요.';
const _noTimes = '수업 시각이 공개되지 않았어요.';
const _latest = '최신 변경은 학교에서 확인해 주세요.';

void main() {
  test('schools use only the short shared notices', () {
    final notices = <String, List<Object?>>{};
    for (final path
        in (jsonDecode(File('assets/timetable/catalog.json').readAsStringSync())
                as List)
            .cast<String>()) {
      final raw = jsonDecode(File(path).readAsStringSync()) as Map;
      final values = raw['notices'] as List? ?? const [];
      if (values.isNotEmpty) {
        notices[path.split('/').last.split('-2026').first] = values;
      }
      // The collection record stays in the repository, away from the app.
      if (raw['sourceNotice'] case final Object record) {
        expect(record, isA<String>().having((v) => v, 'text', isNotEmpty));
      }
    }

    expect(notices, {
      'deu-main': [_partial],
      'dju-main': [_latest],
      'inje-unknown': [_noTimes],
      'konyang-glocal': [_partial],
      'konyang-medical': [_partial],
      'konyang-unknown': [_partial],
      'kyonggi-seoul': [_partial],
      'mju-humanities': [_reference],
      'mju-natural': [_reference],
    });
  });

  test('every shared notice is translated', () {
    for (final locale in AppLocalizations.supportedLocales) {
      if (locale.languageCode == 'ko') continue;
      for (final notice in [_partial, _reference, _noTimes, _latest]) {
        expect(AppLocalizations(locale).text(notice), isNot(notice));
      }
    }
  });

  testWidgets('course search shows the notice instead of the record', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = TimetableStore(await SharedPreferences.getInstance());
    await store.selectTerm(2026, '2');
    final dataset = UniversityDataset.fromJson({
      'schemaVersion': 1,
      'campus': 'seoul',
      'academicYear': 2026,
      'semester': '2',
      'publishedDate': '2026-08-13',
      'sourceUrl': 'https://example.edu',
      'sourceNotice': '사용자 결정에 따라 직접 조회. 3255행',
      'notices': [_partial],
      'courses': [
        {
          'sourceId': 'a',
          'academicYear': 2026,
          'semester': '2',
          'campus': 'seoul',
          'courseCode': 'A1',
          'courseName': '알고리즘',
          'section': '1',
          'professor': '',
          'credits': 3,
          'departments': ['컴퓨터과학과'],
          'departmentCredits': {'컴퓨터과학과': 3},
          'departmentClassifications': {'컴퓨터과학과': '1전선'},
          'departmentRemarks': <String, String>{},
          'schedules': <Object>[],
          'scheduleStatus': 'unscheduled',
        },
      ],
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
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
            loadCatalog: () async => [dataset],
            onAdd: (_, _) async => true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('3255행'), findsNothing);
    expect(find.text('Only some courses are listed.'), findsOneWidget);
  });
}
