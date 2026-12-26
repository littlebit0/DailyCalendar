import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/auth/apple_account.dart';
import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _notBackedUp = 'Google Drive에 연결돼 있지 않아 지금 일정은 백업되지 않아요.';
const _backupKept = 'Google Drive AppData의 백업은 삭제하지 않아요.';

class _Auth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
  @override
  Future<void> signOut() async {}
}

/// Drive is unreachable: every upload before the logout fails.
class _OfflineDrive extends Fake implements GoogleDriveSyncService {
  @override
  final statusNotifier = ValueNotifier(const GoogleDriveSyncStatus());
  @override
  Future<void> syncPendingChangesNow({
    bool promptIfNecessary = false,
    bool restoreAfterBackup = false,
  }) async => throw const GoogleDriveSyncException('offline');
  @override
  Future<void> stop() async {}
}

/// Drive took everything the linked account had to upload.
class _BackedUpDrive extends _OfflineDrive {
  @override
  Future<void> syncPendingChangesNow({
    bool promptIfNecessary = false,
    bool restoreAfterBackup = false,
  }) async {}
  @override
  Future<bool> hasPendingChanges() async => false;
}

class _Notifications implements NotificationService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  late SettingsRepository settings;
  late AppDatabase database;
  late DriftEventRepository events;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily',
      version: '4.3.1',
      buildNumber: '431',
      buildSignature: '',
    );
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    database = AppDatabase.forTesting(NativeDatabase.memory());
    events = DriftEventRepository(database);
    await settings.saveAppleAccount(
      const AppleAccount(userIdentifier: 'apple-user'),
    );
  });
  tearDown(() => database.close());

  Future<void> seed() async {
    final at = DateTime(2026, 9, 17, 9);
    await events.save(
      CalendarEvent(
        id: 'event',
        title: '일정',
        startAt: at,
        endAt: at.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: at,
        updatedAt: at,
        syncStatus: 'pending',
      ),
    );
    await settings.timetableStore.createTerm(
      2026,
      '2',
      period: TimetablePeriod(
        start: DateTime(2026, 9, 1),
        end: DateTime(2026, 12, 21),
      ),
    );
    await settings.imogiStore.add('우산');
    await settings.eventTemplates.save(
      EventTemplate(
        id: 'workout',
        name: '저녁 운동',
        title: '운동',
        startMinutes: 19 * 60,
        endMinutes: 20 * 60,
        categoryId: EventCategory.basic.id,
        reminderMinutesBeforeList: const [10],
      ),
    );
    await settings.save(settings.load().copyWith(themeMode: AppThemeMode.dark));
  }

  Future<void> expectLeft({required bool data}) async {
    expect(await events.allEventsForSync(), hasLength(data ? 1 : 0));
    expect(settings.imogiStore.items, hasLength(data ? 1 : 0));
    expect(settings.timetableStore.syncDocument().isEmpty, !data);
    expect(settings.eventTemplates.templates, hasLength(data ? 1 : 0));
    expect(settings.load().themeMode == AppThemeMode.dark, data);
  }

  // The database answers outside the fake clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> openLogout(
    WidgetTester tester, {
    _OfflineDrive? connectedDrive,
  }) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final drive = connectedDrive ?? _OfflineDrive();
    addTearDown(drive.statusNotifier.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          eventRepositoryProvider.overrideWithValue(events),
          notificationServiceProvider.overrideWithValue(_Notifications()),
          alarmServiceProvider.overrideWithValue(
            const UnsupportedAlarmService(),
          ),
          googleDriveAuthServiceProvider.overrideWithValue(_Auth()),
          googleDriveSyncServiceProvider.overrideWithValue(drive),
          appleSignInServiceProvider.overrideWithValue(
            AppleSignInService(
              settingsRepository: settings,
              targetPlatform: TargetPlatform.android,
            ),
          ),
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
          home: SettingsPage.account(),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('로그아웃'));
    await settle(tester);
  }

  const googleOnly = GoogleAccount(email: 'linked@example.com');
  final withoutGoogle = <String, Future<void> Function()>{
    'only Apple was ever linked': () async {},
    'Google was unlinked and Apple is left': () async {
      await settings.saveGoogleAccount(googleOnly);
      await settings.deleteGoogleAccount();
    },
  };
  for (final entry in withoutGoogle.entries) {
    testWidgets('logout warns that nothing is backed up when ${entry.key} '
        '(#1552)', (tester) async {
      await tester.runAsync(entry.value);
      await tester.runAsync(seed);
      await openLogout(tester);
      expect(find.textContaining(_notBackedUp), findsOneWidget);
      expect(find.textContaining("'Apple 연동 해지'"), findsOneWidget);
      expect(find.textContaining(_backupKept), findsNothing);

      await tester.tap(find.text('취소'));
      await settle(tester);
      await tester.runAsync(() => expectLeft(data: true));
      expect(settings.appleAccount(), isNotNull);

      await tester.tap(find.text('로그아웃'));
      await settle(tester);
      await tester.tap(find.text('백업 없이 로그아웃'));
      await settle(tester);
      await tester.runAsync(() => expectLeft(data: false));
      expect(settings.appleAccount(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('logout still warns when nothing is pending but Google is not '
      'linked (#1552, #1318)', (tester) async {
    expect(settings.hasPendingSettingsSync, isFalse);
    expect(await tester.runAsync(events.pendingSyncEvents), isEmpty);
    await openLogout(tester);
    expect(find.textContaining(_notBackedUp), findsOneWidget);
    expect(find.textContaining(_backupKept), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a linked Google account keeps the old dialog and the failed '
      'backup confirmation (#1552)', (tester) async {
    await tester.runAsync(() => settings.saveGoogleAccount(googleOnly));
    await tester.runAsync(seed);
    await openLogout(tester);
    expect(find.textContaining(_backupKept), findsOneWidget);
    expect(find.textContaining(_notBackedUp), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, '로그아웃'));
    await settle(tester);
    expect(find.text('백업하지 못했어요'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await settle(tester);
    await tester.runAsync(() => expectLeft(data: true));
    expect(settings.dailyAccount()?.googleAccount, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('logout warns when another account still has templates that '
      'were never uploaded (#1538)', (tester) async {
    await tester.runAsync(() async {
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'other@example.com'),
      );
      await seed();
      await settings.saveGoogleAccount(googleOnly);
    });
    await openLogout(tester, connectedDrive: _BackedUpDrive());
    await tester.tap(find.widgetWithText(FilledButton, '로그아웃'));
    await settle(tester);
    expect(find.text('백업하지 못했어요'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await settle(tester);
    expect(settings.dailyAccount()?.googleAccount, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
