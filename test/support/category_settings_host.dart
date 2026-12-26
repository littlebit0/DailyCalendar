import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => null;
}

class CategoryDrive extends Fake implements GoogleDriveSyncService {
  int backups = 0;

  @override
  final statusNotifier = ValueNotifier(const GoogleDriveSyncStatus());

  @override
  Future<void> queueSettingsBackup() async => backups++;

  @override
  Future<void> syncPendingChangesNow({
    bool promptIfNecessary = false,
    bool restoreAfterBackup = false,
  }) async {}
}

class CategoryWidgets extends Fake implements CalendarWidgetService {
  int refreshes = 0;

  @override
  Future<void> refresh({DateTime? now}) async => refreshes++;
}

class _NoEvents extends Fake implements EventRepository, CategoryEventStore {
  @override
  Future<List<CalendarEvent>> allEventsForSync() async => const [];

  @override
  Future<List<CalendarEvent>> eventsInCategory(
    EventCategory category, {
    bool matchLegacyLabel = true,
  }) async => const [];
}

class _Notifications extends Fake implements NotificationService {
  @override
  Future<String> permissionSummary() async => '';

  @override
  Future<int> pendingNotificationCount() async => 0;
}

/// Opens Settings > 분류 with [custom] categories after the built-in ones and
/// no events, on settings kept in memory.
Future<
  ({
    SettingsRepository settings,
    CategoryDrive drive,
    CategoryWidgets widgets,
    ProviderContainer container,
  })
>
pumpCategorySettings(
  WidgetTester tester, {
  List<EventCategory> custom = const [],
  SettingsRepository Function(SharedPreferences preferences)? repository,
  Locale locale = const Locale('ko'),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(900, 2600);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
  FlutterSecureStorage.setMockInitialValues({});
  PackageInfo.setMockInitialValues(
    appName: 'Daily',
    packageName: 'daily.test',
    version: '4.2.0',
    buildNumber: '420',
    buildSignature: '',
  );
  final preferences = await SharedPreferences.getInstance();
  final settings =
      repository?.call(preferences) ??
      SettingsRepository(preferences: preferences);
  for (final category in custom) {
    await settings.ensureCategory(category);
  }
  final drive = CategoryDrive();
  addTearDown(drive.statusNotifier.dispose);
  final widgets = CategoryWidgets();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        googleDriveAuthServiceProvider.overrideWithValue(_Auth()),
        googleDriveSyncServiceProvider.overrideWithValue(drive),
        notificationServiceProvider.overrideWithValue(_Notifications()),
        eventRepositoryProvider.overrideWithValue(_NoEvents()),
        calendarWidgetServiceProvider.overrideWithValue(widgets),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const SettingsPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('category-settings-navigation')));
  await tester.pumpAndSettle();
  return (
    settings: settings,
    drive: drive,
    widgets: widgets,
    container: ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    ),
  );
}
