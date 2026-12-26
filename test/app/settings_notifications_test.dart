import 'package:daily/app/daily_app.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/notification_app_harness.dart';

void main() {
  late NotificationAppHarness app;

  /// Opens one settings screen the way the app does and forgets the calls made
  /// at start.
  Future<ProviderContainer> open(
    WidgetTester tester,
    String destination,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    app = NotificationAppHarness([harnessEvent('a')]);
    final container = await app.pump(tester);
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsPage()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(destination));
    await tester.tap(find.text(destination));
    await tester.pumpAndSettle();
    app.calls.clear();
    return container;
  }

  Future<void> close(WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  }

  testWidgets('a new all-day reminder time reschedules the events once '
      '(#1411)', (tester) async {
    await open(tester, '알림');
    await tester.tap(find.byTooltip('시간 선택').first);
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(find.byType(TimePickerDialog)),
    ).pop(const TimeOfDay(hour: 7, minute: 0));
    await tester.pumpAndSettle();

    expect(app.settings.load().allDayReminderHour, 7);
    expect(app.calls, ['cancel a', 'schedule a']);
    await close(tester);
  });

  testWidgets('turning off a D-day offset reschedules the events once '
      '(#1411)', (tester) async {
    await open(tester, '알림');
    final chip = find.widgetWithText(FilterChip, 'D-7');
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();

    expect(app.settings.load().dDayReminderOffsets, isNot(contains(-7)));
    expect(app.calls, ['cancel a', 'schedule a']);
    await close(tester);
  });

  for (final briefingFails in [false, true]) {
    testWidgets('a new language reschedules the briefing and the events once'
        '${briefingFails ? ', also when the briefing fails' : ''} (#1411)', (tester) async {
      await open(tester, '화면 및 달력');
      app.notifications.fails = (call) =>
          briefingFails && call.startsWith('briefing');
      await tester.tap(find.byType(DropdownButton<AppLanguage>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('English').last);
      await tester.pumpAndSettle();

      expect(app.settings.load().language, AppLanguage.english);
      expect(app.calls, ['briefing 8:0', 'cancel a', 'schedule a']);
      await close(tester);
    });
  }

  testWidgets('a setting without notifications reschedules nothing (#1411)', (
    tester,
  ) async {
    final container = await open(tester, '알림');
    final before = container.read(appSettingsProvider).use24HourTime;
    await tester.tap(find.text(before ? '12h' : '24h'));
    await tester.pumpAndSettle();

    expect(container.read(appSettingsProvider).use24HourTime, !before);
    // Only the briefing text has times in it (#1371).
    expect(app.calls, ['briefing 8:0']);
    app.calls.clear();
    final settings = container.read(appSettingsProvider);
    container.read(appSettingsProvider.notifier).state = settings.copyWith(
      weekStartsOnMonday: !settings.weekStartsOnMonday,
    );
    await tester.pumpAndSettle();
    expect(app.calls, isEmpty);
    await close(tester);
  });

  testWidgets('settings received from Drive reschedule once (#1411)', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    app = NotificationAppHarness([harnessEvent('a')], signedIn: true);
    final container = await app.pump(tester);
    expect(find.byType(DailyApp), findsOneWidget);
    app.calls.clear();
    await app.settings.save(
      app.settings.load().copyWith(
        allDayReminderHour: 6,
        morningBriefingHour: 6,
        lmsDueReminder: const LmsDueReminder(enabled: true),
      ),
    );
    container
            .read(googleDriveSyncServiceProvider)
            .settingsRevisionNotifier
            .value +=
        1;
    await tester.pumpAndSettle();

    expect(app.calls, ['briefing 6:0', 'cancel a', 'schedule a']);
    await close(tester);
  });
}
