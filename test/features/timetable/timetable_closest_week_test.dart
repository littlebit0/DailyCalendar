import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:daily/features/timetable/presentation/timetable_page.dart';
import 'package:daily/features/timetable/presentation/weekly_timetable_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// #1457: dated classes force the week view, so a closed term must not open an
/// empty week.
void main() {
  final now = DateTime.now();
  DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);
  DateTime monday(DateTime date) =>
      DateTime(date.year, date.month, date.day - date.weekday + 1);

  TimetableClass weekly({String note = ''}) => TimetableClass(
    id: 'weekly',
    title: '매주 수업',
    note: note,
    academicYear: 2026,
    semester: '2',
    meetings: const [
      ClassMeeting(id: 'w', weekday: 3, startMinute: 540, endMinute: 600),
    ],
  );
  TimetableClass dated(List<DateTime> dates) => TimetableClass(
    id: 'dated',
    title: '날짜별 수업',
    academicYear: 2026,
    semester: '2',
    meetings: [
      for (final (i, date) in dates.indexed)
        ClassMeeting(
          id: 'd$i',
          weekday: date.weekday,
          startMinute: 660,
          endMinute: 720,
          date: timetableDateKey(date),
        ),
    ],
  );

  Future<SettingsRepository> repository() async {
    SharedPreferences.setMockInitialValues({});
    final repo = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await repo.timetableStore.selectTerm(2026, '2');
    return repo;
  }

  Future<void> pump(WidgetTester tester, SettingsRepository repo) async {
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repo),
          appSettingsProvider.overrideWith((_) => repo.load()),
        ],
        child: const MaterialApp(
          locale: Locale('ko'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Scaffold(body: TimetablePage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  WeeklyTimetableGrid grid(WidgetTester tester) =>
      tester.widget(find.byType(WeeklyTimetableGrid));
  List<String> shown(WidgetTester tester) => [
    for (final occurrence in grid(tester).occurrences) occurrence.course.title,
  ]..sort();

  // Full Monday–Sunday weeks, so both classes meet in the first and last one.
  final cases = <String, (DateTime, DateTime, DateTime)>{
    'before the term the first week': (
      monday(day(60)),
      monday(day(60 + 98)),
      monday(day(60)),
    ),
    'during the term this week': (
      monday(day(-28)),
      monday(day(28)),
      monday(day(0)),
    ),
    'after the term the last week': (
      monday(day(-160)),
      monday(day(-60)),
      monday(day(-60)),
    ),
  };
  for (final MapEntry(key: name, value: (first, last, expected))
      in cases.entries) {
    testWidgets('opens $name', (tester) async {
      final repo = await repository();
      final store = repo.timetableStore;
      await store.setTermPeriod(
        2026,
        '2',
        TimetablePeriod(
          start: first,
          end: DateTime(last.year, last.month, last.day + 6),
        ),
      );
      await store.save(weekly());
      await store.save(
        dated([
          for (
            var date = first;
            !date.isAfter(last);
            date = DateTime(date.year, date.month, date.day + 7)
          )
            date,
        ]),
      );
      await pump(tester, repo);
      expect(grid(tester).days.first, expected);
      expect(shown(tester), ['날짜별 수업', '매주 수업']);

      // A week the user moves to stays, even when it has no class.
      final away = expected == first ? '이전 주' : '다음 주';
      for (var i = 0; i < 12; i++) {
        await tester.tap(find.byTooltip(away));
        await tester.pumpAndSettle();
      }
      expect(shown(tester), isEmpty);
      await store.save(weekly(note: '동기화된 메모'));
      await tester.pumpAndSettle();
      expect(shown(tester), isEmpty);
    });
  }

  testWidgets('without a term period the closest class date opens', (
    tester,
  ) async {
    final repo = await repository();
    final store = repo.timetableStore;
    await store.save(dated([day(-90), day(-40), day(55)]));
    expect(store.activePeriod, isNull);
    await pump(tester, repo);
    expect(grid(tester).days.first, monday(day(-40)));
    expect(shown(tester), ['날짜별 수업']);
  });

  testWidgets('without a term period an exam opens on its own date', (
    tester,
  ) async {
    final repo = await repository();
    final store = repo.timetableStore;
    final course = dated([day(-90), day(-40)]);
    await store.save(course);
    await store.setExam(
      course.id,
      course.overrideKey(course.meetings.last, day(-40)),
      ClassExam(
        date: timetableDateKey(day(0)),
        startMinute: 600,
        endMinute: 660,
      ),
    );
    expect(store.activePeriod, isNull);
    await pump(tester, repo);
    expect(grid(tester).days.first, monday(day(0)));
    expect(shown(tester), ['날짜별 수업']);
  });

  testWidgets('without a term period an exam of a weekly class counts too', (
    tester,
  ) async {
    final repo = await repository();
    final store = repo.timetableStore;
    await store.save(dated([day(-40)]));
    final course = weekly();
    await store.save(course);
    var classDay = day(-40);
    while (classDay.weekday != 3) {
      classDay = DateTime(classDay.year, classDay.month, classDay.day + 1);
    }
    await store.setExam(
      course.id,
      course.overrideKey(course.meetings.single, classDay),
      ClassExam(
        date: timetableDateKey(day(0)),
        startMinute: 600,
        endMinute: 660,
      ),
    );
    await pump(tester, repo);
    expect(grid(tester).days.first, monday(day(0)));
    expect(shown(tester), contains('매주 수업'));
  });

  testWidgets('after the term a week with an exam stays open', (tester) async {
    final repo = await repository();
    final store = repo.timetableStore;
    await store.setTermPeriod(
      2026,
      '2',
      TimetablePeriod(start: monday(day(-160)), end: day(-30)),
    );
    final course = dated([day(-40)]);
    await store.save(course);
    await store.setExam(
      course.id,
      course.overrideKey(course.meetings.single, day(-40)),
      ClassExam(
        date: timetableDateKey(day(0)),
        startMinute: 600,
        endMinute: 660,
      ),
    );
    await pump(tester, repo);
    expect(grid(tester).days.first, monday(day(0)));
    expect(shown(tester), ['날짜별 수업']);
  });

  testWidgets('adding a class returns from an empty week to the term', (
    tester,
  ) async {
    final repo = await repository();
    final store = repo.timetableStore;
    final first = monday(day(60));
    await store.setTermPeriod(
      2026,
      '2',
      TimetablePeriod(start: first, end: day(160)),
    );
    await store.save(dated([first]));
    await pump(tester, repo);
    await tester.tap(find.text('이번 주'));
    await tester.pumpAndSettle();
    expect(shown(tester), isEmpty);

    // The add button of the calendar beside or below the page calls this.
    tester.state<TimetablePageState>(find.byType(TimetablePage)).addClass();
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('class-title')), '새 수업');
    await tester.ensureVisible(find.byKey(const ValueKey('class-save')));
    await tester.tap(find.byKey(const ValueKey('class-save')));
    await tester.pumpAndSettle();
    expect(grid(tester).days.first, first);
    expect(shown(tester), ['날짜별 수업', '새 수업']);
  });
}
