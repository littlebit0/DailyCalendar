import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

void main() {
  Future<CalendarPageHarness> open(
    WidgetTester tester, {
    AcademicProfile? profile = const AcademicProfile(
      universityId: 'academyinfo:0000117',
      universityName: '상명대학교',
      schoolKind: 'fourYear',
      campus: '서울캠퍼스',
    ),
    bool withClass = true,
    double textScale = 1,
    Size size = const Size(402, 874),
  }) async {
    final page = await CalendarPageHarness.pump(
      tester,
      events: const [],
      size: size,
      textScale: textScale,
      configure: (settings) =>
          settings.copyWith(design: DailyDesign.line, academicProfile: profile),
    );
    final store = page.container.read(timetableStoreProvider);
    if (withClass) {
      final today = DateTime.now();
      await store.setTermPeriod(
        store.activeYear,
        store.activeSemester,
        TimetablePeriod(
          start: DateTime(today.year, today.month, today.day - 7),
          end: DateTime(today.year, today.month, today.day + 60),
        ),
      );
      await store.save(
        TimetableClass(
          id: 'db',
          title: '데이터베이스',
          academicYear: store.activeYear,
          semester: store.activeSemester,
          meetings: const [
            ClassMeeting(id: 'm', weekday: 2, startMinute: 600, endMinute: 690),
          ],
        ),
      );
    }
    await tester.tap(find.bySemanticsLabel('시간표'));
    await tester.pumpAndSettle();
    return page;
  }

  testWidgets('the timetable names its term and shows a week of it', (
    tester,
  ) async {
    await open(tester);
    expect(find.byKey(const ValueKey('timetable-primary-title')), findsNothing);
    expect(find.byKey(const ValueKey('timetable-term-picker')), findsOneWidget);
    expect(find.textContaining('2주차'), findsOneWidget);
    expect(find.text('데이터베이스'), findsOneWidget);

    await tester.tap(find.byTooltip('다음 주'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3주차'), findsOneWidget);
    await tester.tap(find.text('이번 주'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2주차'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('the add button of the bar adds a class', (tester) async {
    final page = await open(tester, withClass: false);
    expect(find.text('아직 수업이 없어요.'), findsOneWidget);

    await tester.tap(find.byTooltip('수업 추가'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('class-title')), '운영체제');
    await tester.tap(find.byKey(const ValueKey('class-save')));
    await tester.pumpAndSettle();
    expect(
      page.container.read(timetableStoreProvider).activeClasses.single.title,
      '운영체제',
    );
    expect(find.text('운영체제'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('a class added outside the term shows its week', (tester) async {
    final page = await open(tester, withClass: false);
    final store = page.container.read(timetableStoreProvider);
    final today = DateTime.now();
    await store.setTermPeriod(
      store.activeYear,
      store.activeSemester,
      TimetablePeriod(
        // A Monday, so that the first week has every class.
        start: DateTime(
          today.year,
          today.month,
          today.day + 36 - today.weekday,
        ),
        end: DateTime(today.year, today.month, today.day + 90),
      ),
    );
    await store.save(
      TimetableClass(
        id: 'db',
        title: '데이터베이스',
        academicYear: store.activeYear,
        semester: store.activeSemester,
        meetings: const [
          ClassMeeting(id: 'm', weekday: 2, startMinute: 600, endMinute: 690),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('이번 주'));
    await tester.pumpAndSettle();
    expect(find.text('데이터베이스'), findsNothing);

    await tester.tap(find.byTooltip('수업 추가'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('class-title')), '운영체제');
    await tester.tap(find.byKey(const ValueKey('class-save')));
    await tester.pumpAndSettle();
    expect(find.text('데이터베이스'), findsOneWidget);
    await CalendarPageHarness.dispose(tester);
  });

  testWidgets('without a school the page keeps its title and settings', (
    tester,
  ) async {
    await open(tester, profile: null, withClass: false);
    expect(
      find.byKey(const ValueKey('timetable-primary-title')),
      findsOneWidget,
    );
    expect(find.byTooltip('설정'), findsOneWidget);
    expect(find.byTooltip('수업 추가'), findsNothing);
    await CalendarPageHarness.dispose(tester);
  });

  for (final withClass in [true, false]) {
    testWidgets('large text fits, classes $withClass', (tester) async {
      await open(
        tester,
        withClass: withClass,
        textScale: 2,
        size: const Size(320, 640),
      );
      expect(tester.takeException(), isNull);
      await CalendarPageHarness.dispose(tester);
    });
  }
}
