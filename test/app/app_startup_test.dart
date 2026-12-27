import 'dart:async';

import 'package:daily/app/daily_app.dart';
import 'package:daily/core/analytics/product_analytics.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/diagnostics/startup_timing.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/daily_app_harness.dart';
import '../support/university_regions_override.dart';

/// App start and resume.
void main() {
  setUpDailyApp();

  test(
    'every desktop uses desktop text scales instead of phone scales (#1541)',
    () {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        expect(
          [
            for (final size in AppTextSize.values)
              appTextScaleForPlatform(size, platform),
          ],
          [1.0, 1.15, 1.3],
        );
      }
      expect(
        appTextScaleForPlatform(AppTextSize.basic, TargetPlatform.iOS),
        0.8,
      );
      expect(
        appTextScaleForPlatform(AppTextSize.extraLarge, TargetPlatform.iOS),
        1.15,
      );
    },
  );

  test('device text size multiplies the app text size up to 1.3', () {
    double scale(AppTextSize size, double system, TargetPlatform platform) =>
        effectiveAppTextScale(
          appScale: appTextScaleForPlatform(size, platform),
          systemScale: system,
          platform: platform,
        );

    // System default keeps today's scales.
    expect(scale(AppTextSize.basic, 1.0, TargetPlatform.iOS), 0.8);
    expect(scale(AppTextSize.large, 1.0, TargetPlatform.android), 1.0);
    expect(scale(AppTextSize.extraLarge, 1.0, TargetPlatform.iOS), 1.15);
    expect(scale(AppTextSize.basic, 1.0, TargetPlatform.macOS), 1.0);
    expect(scale(AppTextSize.extraLarge, 1.0, TargetPlatform.windows), 1.3);
    // Device size is multiplied in.
    expect(
      scale(AppTextSize.basic, 1.35, TargetPlatform.iOS),
      closeTo(1.08, 1e-9),
    );
    // Large device sizes stop at 1.3.
    for (final system in [1.35, 2.0, 3.1]) {
      for (final size in AppTextSize.values) {
        expect(
          scale(size, system, TargetPlatform.iOS),
          lessThanOrEqualTo(maxEffectiveAppTextScale),
        );
      }
      expect(scale(AppTextSize.large, system, TargetPlatform.android), 1.3);
      expect(scale(AppTextSize.extraLarge, system, TargetPlatform.macOS), 1.3);
    }
    // Small device sizes never go below the app's basic scale.
    expect(scale(AppTextSize.basic, 0.85, TargetPlatform.android), 0.8);
    expect(scale(AppTextSize.basic, 0.85, TargetPlatform.windows), 1.0);
  });

  for (final (platform, expectsSiriCalls) in [
    (TargetPlatform.iOS, true),
    (TargetPlatform.macOS, true),
    (TargetPlatform.android, false),
    (TargetPlatform.windows, false),
    (TargetPlatform.linux, false),
  ]) {
    testWidgets(
      '${platform.name} ${expectsSiriCalls ? 'reads' : 'never calls'} the '
      'Siri event channel on start and resume',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const siriChannel = MethodChannel('daily/siri_event_changes');
        final siriCalls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(siriChannel, (call) async {
              siriCalls.add(call.method);
              return const <Object?>[];
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(siriChannel, null),
        );
        SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
        final preferences = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(
                SettingsRepository(preferences: preferences),
              ),
              notificationServiceProvider.overrideWithValue(FakeNotification()),
              syncServiceProvider.overrideWithValue(FakeSync()),
              eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pumpAndSettle();
        final callsBeforeResume = siriCalls.length;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();

        if (expectsSiriCalls) {
          expect(siriCalls.length, greaterThan(callsBeforeResume));
          expect(siriCalls.toSet(), {'pendingChanges'});
        } else {
          expect(siriCalls, isEmpty);
        }
        debugDefaultTargetPlatformOverride = null;
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('a Siri change whose reminder fails still replaces the alarm and '
      'is not acknowledged (#924)', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const siriChannel = MethodChannel('daily/siri_event_changes');
    final siriCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(siriChannel, (call) async {
          siriCalls.add(call.method);
          return call.method == 'pendingChanges'
              ? <Object?>[
                  <Object?, Object?>{
                    'token': 'token-1',
                    'eventId': 'siri-edit',
                  },
                ]
              : null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(siriChannel, null),
    );
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final preferences = await SharedPreferences.getInstance();
    final start = DateTime.now().add(const Duration(days: 1));
    // Siri turned the alarm off: scheduleEventAlarm is what removes it.
    final edited = CalendarEvent(
      id: 'siri-edit',
      title: 'Siri edit',
      startAt: start,
      endAt: start.add(const Duration(hours: 1)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: 1,
      createdAt: start,
      updatedAt: start,
    );
    final alarms = RecordingAlarms();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(preferences: preferences),
          ),
          notificationServiceProvider.overrideWithValue(
            FakeNotification(failScheduleEventReminder: true),
          ),
          alarmServiceProvider.overrideWithValue(alarms),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            _FindableEventRepository([edited]),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(siriCalls, contains('pendingChanges'));
    expect(alarms.scheduled, contains('siri-edit'));
    expect(siriCalls, isNot(contains('acknowledgeChanges')));
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a local-only user still reports both startup milestones once', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    StartupTiming.resetClaims();
    addTearDown(StartupTiming.resetClaims);
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final preferences = await SharedPreferences.getInstance();
    final records = <AnalyticsRecord>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(preferences: preferences),
          ),
          productAnalyticsProvider.overrideWithValue(
            RecordingAnalytics(records),
          ),
          notificationServiceProvider.overrideWithValue(FakeNotification()),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    final milestones = [
      for (final record in records)
        if (record.name == AnalyticsEventName.startupMilestone)
          record.attributes['milestone'],
    ];
    expect(
      milestones,
      containsAll(['firstCalendarFrame', 'localCalendarReady']),
    );
    expect(milestones.toSet().length, milestones.length, reason: 'once each');
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Daily restores saved Google Drive session and starts sync without prompt',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final authService = FakeGoogleDriveAuthService(
        account: null,
        restoredAccount: const GoogleDriveAccount(
          email: 'restored@example.com',
        ),
      );
      final syncService = FakeSync();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(syncService),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(authService.restorePreviousSignInCalls, 1);
      expect(authService.authorizationHeadersCalls, 1);
      expect(authService.signInCalls, 0);
      expect(syncService.startCalls, 1);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'local-first startup retries failed auth only explicitly without prompting',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      await settingsRepository.saveGoogleAccount(
        const GoogleAccount(email: 'restored@example.com'),
      );
      final authService = FakeGoogleDriveAuthService(
        account: null,
        restoredAccount: const GoogleDriveAccount(
          email: 'restored@example.com',
        ),
        restoreFailuresRemaining: 1,
      );
      final syncService = FakeSync();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(syncService),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(authService.restorePreviousSignInCalls, 1);
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      expect(find.text('다시 시도'), findsOneWidget);
      await tester.tap(find.text('다시 시도'));
      await tester.pumpAndSettle();

      expect(authService.restorePreviousSignInCalls, 2);
      expect(authService.authorizationHeadersCalls, 1);
      expect(authService.signInCalls, 0);
      expect(syncService.startCalls, 1);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'resume during a pending sync restore retry reschedules the retries',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final settingsRepository = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settingsRepository.saveGoogleAccount(
        const GoogleAccount(email: 'restored@example.com'),
      );
      final authService = _TimedOutRestoreAuthService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settingsRepository),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(authService),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(authService.restorePreviousSignInCalls, 1);

      // The 1s retry is pending; background and return before it fires.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(authService.restorePreviousSignInCalls, 2);

      // The resume attempt failed too, so 1s/3s/8s retries run again.
      await tester.pump(const Duration(seconds: 1));
      expect(authService.restorePreviousSignInCalls, 3);
      await tester.pump(const Duration(seconds: 3));
      expect(authService.restorePreviousSignInCalls, 4);
      await tester.pump(const Duration(seconds: 8));
      expect(authService.restorePreviousSignInCalls, 5);
      await tester.pump(const Duration(seconds: 30));
      expect(authService.restorePreviousSignInCalls, 5);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'local-first startup keeps calendar visible and resume does not duplicate sync',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'tester@example.com'),
      );
      final completion = Completer<void>();
      final sync = FakeSync(startupCompletion: completion.future);
      final auth = FakeGoogleDriveAuthService();
      final repository = _DelayedStartupEventRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(sync),
            eventRepositoryProvider.overrideWithValue(repository),
            googleDriveAuthServiceProvider.overrideWithValue(auth),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pump();
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      expect(sync.startCalls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(sync.startCalls, 1);
      expect(auth.signInCalls, 0);
      completion.complete();
      await tester.pump();
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      repository.ready.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (resumeBeforeFailure, startupError) in <(bool, Object)>[
    (false, TimeoutException('Drive request timed out')),
    (true, TimeoutException('Drive request timed out')),
    (
      false,
      const GoogleDriveAuthException(
        'Google Drive 권한 승인이 끝나지 않았어요. 승인 창을 닫았다면 다시 연결해 주세요.',
        timedOut: true,
      ),
    ),
  ]) {
    testWidgets(
      'startup Drive timeout during inactive retries once in the foreground '
      '(#828, resumeBeforeFailure: $resumeBeforeFailure, '
      '${startupError.runtimeType})',
      (tester) async {
        SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
        final settings = SettingsRepository(
          preferences: await SharedPreferences.getInstance(),
        );
        await settings.saveGoogleAccount(
          const GoogleAccount(email: 'tester@example.com'),
        );
        final completion = Completer<void>();
        final sync = FakeSync(
          startupCompletion: completion.future,
          startErrors: [startupError],
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              universityRegionsFromAsset(),
              settingsRepositoryProvider.overrideWithValue(settings),
              notificationServiceProvider.overrideWithValue(FakeNotification()),
              syncServiceProvider.overrideWithValue(sync),
              eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
              googleDriveAuthServiceProvider.overrideWithValue(
                FakeGoogleDriveAuthService(),
              ),
            ],
            child: const DailyApp(),
          ),
        );
        await tester.pump();
        expect(sync.startCalls, 1);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        if (resumeBeforeFailure) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
        completion.complete();
        await tester.pump();
        await tester.pump();
        expect(find.text('다시 시도'), findsNothing);
        expect(sync.startCalls, resumeBeforeFailure ? 2 : 1);
        if (!resumeBeforeFailure) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
        await tester.pumpAndSettle();
        expect(sync.startCalls, 2);
        expect(find.byKey(const ValueKey('startup-sync-banner')), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'startup auth failure during inactive still shows the failure (#828)',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'tester@example.com'),
      );
      final completion = Completer<void>();
      final sync = FakeSync(
        startupCompletion: completion.future,
        startErrors: [
          const GoogleDriveAuthException(
            'Google Drive 연결 시간이 지났어요. 다시 연결해 주세요.',
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(sync),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              FakeGoogleDriveAuthService(),
            ),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      completion.complete();
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Google Drive 연결 시간이 지났어요. 다시 연결해 주세요.'),
        findsOneWidget,
      );
      expect(find.text('다시 시도'), findsOneWidget);
      expect(sync.startCalls, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'local-first startup failure preserves calendar and linked account',
    (tester) async {
      SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'tester@example.com'),
      );
      final auth = FakeGoogleDriveAuthService(authorizationAvailable: false);
      final sync = FakeSync();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(sync),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(auth),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      expect(
        settings.dailyAccount()?.googleAccount?.email,
        'tester@example.com',
      );
      expect(auth.signOutCalls, 0);
      expect(auth.signInCalls, 0);
      expect(sync.startCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Daily reschedules saved event notifications on app start', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final event = CalendarEvent(
      id: 'event-notify',
      title: '알림 테스트',
      startAt: DateTime.now().add(const Duration(hours: 1)),
      endAt: DateTime.now().add(const Duration(hours: 2)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      reminderMinutesBefore: 0,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    final notificationService = FakeNotification();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          universityRegionsFromAsset(),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          notificationServiceProvider.overrideWithValue(notificationService),
          syncServiceProvider.overrideWithValue(FakeSync()),
          eventRepositoryProvider.overrideWithValue(
            FakeEventRepository(events: [event]),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(
            FakeGoogleDriveAuthService(account: null),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(notificationService.initializeCalls, 1);
    expect(notificationService.scheduledEventIds, ['event-notify']);
    expect(notificationService.scheduledImmediateFlags, [false]);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _TimedOutRestoreAuthService extends FakeGoogleDriveAuthService {
  _TimedOutRestoreAuthService() : super(account: null);

  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async {
    restorePreviousSignInCalls += 1;
    throw TimeoutException('offline');
  }
}

class _FindableEventRepository extends FakeEventRepository {
  _FindableEventRepository(List<CalendarEvent> events) : super(events: events);

  @override
  Future<CalendarEvent?> findById(String id) async =>
      storedEvents.where((event) => event.id == id).firstOrNull;
}

class _DelayedStartupEventRepository extends FakeEventRepository {
  final ready = Completer<void>();

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime start,
    DateTime end,
  ) async* {
    await ready.future;
    yield* super.watchEventsInRange(start, end);
  }
}
