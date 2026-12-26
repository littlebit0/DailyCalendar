import 'dart:convert';

import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/calendar_import/calendar_import_models.dart';
import 'package:daily/core/calendar_import/google_calendar_source.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Real login, import and sync code against fake Google servers. The person
/// always picks b@example.test on the consent screen (#1428, #1429).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  late SettingsRepository settings;
  late GoogleDriveAuthService auth;
  late GoogleDriveSyncService sync;
  late GoogleCalendarSource source;
  late AppDatabase database;
  late DriftEventRepository repository;
  late List<String?> calendarTokens;
  late List<String?> driveTokens;
  late int consents;

  http.Response json(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );

  GoogleDriveAuthService newAuth() => GoogleDriveAuthService(
    secureStorage: storage,
    useDesktopOAuth: true,
    linkedGoogleEmail: () => settings.dailyAccount()?.googleAccount?.email,
    desktopAuthorizationCode: () async {
      consents++;
      return (code: 'B', redirectUri: 'http://localhost/', codeVerifier: 'v');
    },
    httpClient: MockClient(
      (request) async => json(
        request.url.path == '/token'
            ? {
                'access_token': 'token-B',
                'refresh_token': 'refresh-B',
                'expires_in': 3600,
              }
            : {'email': 'b@example.test'},
      ),
    ),
  );

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    database = AppDatabase.forTesting(NativeDatabase.memory());
    repository = DriftEventRepository(database);
    calendarTokens = [];
    driveTokens = [];
    consents = 0;
    auth = newAuth();
    sync = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      automaticRetryDelays: const [],
      authService: auth,
      eventRepository: repository,
      notificationService: _SilentNotificationService(),
      settingsRepository: settings,
      httpClient: MockClient((request) async {
        driveTokens.add(request.headers['Authorization']);
        return json({'files': <Object>[], 'id': 'created'});
      }),
    );
    source = GoogleCalendarSource(
      authService: auth,
      httpClient: MockClient((request) async {
        final token = request.headers['Authorization'];
        calendarTokens.add(token);
        // The linked Drive login has no calendar permission.
        if (token != 'Bearer token-B') {
          return http.Response(
            '{"error":{"errors":[{"reason":"insufficientPermissions"}]}}',
            403,
          );
        }
        if (request.url.path.endsWith('/calendarList')) {
          return json({
            'items': [
              {'id': 'b-calendar', 'summary': 'B', 'primary': true},
            ],
          });
        }
        return json({'items': <Object>[]});
      }),
    );
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    sync.dispose();
    await database.close();
  });

  Future<void> import() async {
    final calendars = await source.listCalendars();
    expect(calendars.single.accountName, 'b@example.test');
    await source.loadEvents(calendars);
    // Listing and importing share one consent.
    expect(consents, 1);
    expect(calendarTokens.last, 'Bearer token-B');
  }

  test('importing without a linked account never reaches Drive', () async {
    await repository.save(
      CalendarEvent(
        id: 'private',
        title: 'private',
        startAt: DateTime(2026, 9, 14),
        endAt: DateTime(2026, 9, 15),
        allDay: true,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: DateTime(2026, 9, 14),
        updatedAt: DateTime(2026, 9, 14),
        syncStatus: 'pending',
      ),
    );
    await import();
    await expectLater(
      sync.syncPendingChangesNow(),
      throwsA(isA<GoogleDriveAuthException>()),
    );
    await expectLater(
      sync.backupNow(),
      throwsA(isA<GoogleDriveAuthException>()),
    );
    expect(driveTokens, isEmpty);
    expect(await storage.readAll(), isEmpty);
    // A restart finds no login to attach to a Daily account.
    expect(await newAuth().restorePreviousSignIn(), isNull);
    expect(settings.hasStoredDailyAccount, isFalse);
  });

  test(
    'importing from another account keeps backing up to the linked one',
    () async {
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'a@example.test'),
      );
      await storage.write(
        key: 'daily.google_drive.session.v1',
        value: jsonEncode({
          'refreshToken': 'refresh-A',
          'accessToken': 'token-A',
          'expiresAt': DateTime.now()
              .toUtc()
              .add(const Duration(hours: 1))
              .toIso8601String(),
          'email': 'a@example.test',
        }),
      );
      await import();
      await sync.backupNow(includeTimetable: false);
      expect(driveTokens, isNotEmpty);
      expect(driveTokens.toSet(), {'Bearer token-A'});
      expect(auth.currentAccount?.email, 'a@example.test');
      expect(settings.dailyAccount()?.googleAccount?.email, 'a@example.test');
      expect(
        (await newAuth().restorePreviousSignIn())?.email,
        'a@example.test',
      );
    },
  );

  test('ending the import session forgets the other login', () async {
    await import();
    source.endImportSession();
    expect(auth.unsavedLogin, isNull);
    await source.loadEvents(const [
      ImportableCalendar(
        id: 'b-calendar',
        title: 'B',
        provider: CalendarImportProvider.google,
      ),
    ]);
    expect(consents, 2);
  });
}

class _SilentNotificationService implements NotificationService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}
