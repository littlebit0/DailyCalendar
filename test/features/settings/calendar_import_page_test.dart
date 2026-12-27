import 'package:daily/core/calendar_import/calendar_import_models.dart';
import 'package:daily/core/calendar_import/calendar_import_service.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/theme/daily_ui.dart';
import 'package:daily/features/settings/presentation/calendar_import_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final (platform, native) in [
    (TargetPlatform.iOS, 'Apple 캘린더 불러오기'),
    (TargetPlatform.android, 'Samsung 캘린더 불러오기'),
  ]) {
    for (final (label, size, textScale) in [
      ('phone', const Size(390, 844), 1.0),
      ('small phone', const Size(320, 568), 1.0),
      ('landscape', const Size(844, 390), 1.0),
      ('large text', const Size(390, 844), 2.0),
    ]) {
      testWidgets(
        '${platform.name} $label: calendars load, are selected and the '
        'button stays at the bottom (#1430)',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = textScale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final service = _FakeImportService();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                calendarImportServiceProvider.overrideWithValue(service),
              ],
              child: MaterialApp(
                home: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const CalendarImportPage(),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();

          final title = find.descendant(
            of: find.byType(DailyNavigationBar),
            matching: find.text('캘린더 데이터 옮기기'),
          );
          expect(title.hitTestable(), findsOneWidget);
          DailyPrimaryButton button() =>
              tester.widget(find.byType(DailyPrimaryButton));
          expect(button().onPressed, isNull);
          expect(
            tester.getRect(find.byType(DailyPrimaryButton)).bottom,
            closeTo(size.height - 12, 1),
          );

          for (final row in [native, 'Google 캘린더 불러오기']) {
            await tester.scrollUntilVisible(
              find.text(row).hitTestable(),
              80,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.tap(find.text(row));
            await tester.pumpAndSettle();
          }
          expect(service.loaded, ['native', 'google']);

          await tester.scrollUntilVisible(
            find.text('Work').hitTestable(),
            80,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.tap(find.text('Work'));
          await tester.pump();
          expect(find.text('1개 캘린더 가져오기').hitTestable(), findsOneWidget);
          expect(button().onPressed, isNotNull);

          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          expect(find.byType(CalendarImportPage), findsNothing);
          expect(tester.takeException(), isNull);
          debugDefaultTargetPlatformOverride = null;
        },
      );
    }
  }

  testWidgets('the result names the calendars that could not be read (#1357)', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          calendarImportServiceProvider.overrideWithValue(_FakeImportService()),
          googleDriveSyncServiceProvider.overrideWithValue(_FakeDriveSync()),
        ],
        child: const MaterialApp(home: CalendarImportPage()),
      ),
    );
    await tester.tap(find.text('Google 캘린더 불러오기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work'));
    await tester.pump();
    await tester.tap(find.text('1개 캘린더 가져오기'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('읽지 못한 캘린더: Team, Family.', skipOffstage: false),
      findsOneWidget,
    );
  });
}

class _FakeDriveSync implements GoogleDriveSyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _FakeImportService implements CalendarImportService {
  final loaded = <String>[];

  @override
  Future<CalendarImportResult> importCalendars(
    Iterable<ImportableCalendar> calendars,
  ) async => const CalendarImportResult(
    imported: 2,
    skipped: 0,
    failed: 0,
    failedCalendars: ['Team', 'Family'],
  );

  @override
  Future<List<ImportableCalendar>> listNativeCalendars() async {
    loaded.add('native');
    return const [];
  }

  @override
  Future<List<ImportableCalendar>> listGoogleCalendars() async {
    loaded.add('google');
    return const [
      ImportableCalendar(
        id: 'work',
        title: 'Work',
        provider: CalendarImportProvider.google,
      ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
