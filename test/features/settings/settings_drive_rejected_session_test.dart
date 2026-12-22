import 'dart:convert';
import 'dart:io';

import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _account = GoogleDriveAccount(email: 'student@example.com');

class _Auth extends GoogleDriveAuthService {
  var connects = 0;
  Future<GoogleDriveAccount?> Function() onConnect = () async => _account;

  @override
  Future<void> initialize() async {}

  @override
  GoogleDriveAccount? get currentAccount => _account;

  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async => _account;

  @override
  Future<Map<String, String>?> authorizationHeaders({
    bool promptIfNecessary = false,
  }) async => const {'Authorization': 'Bearer test-token'};

  @override
  Future<GoogleDriveAccount?> connectToDrive() {
    connects++;
    return onConnect();
  }
}

class _Events extends Fake implements EventRepository {
  @override
  Future<List<CalendarEvent>> pendingSyncEvents() async => const [];
}

class _Notifications extends Fake implements NotificationService {}

http.Response _unauthorized() =>
    http.Response('{"error":{"code":401,"status":"UNAUTHENTICATED"}}', 401);

void main() {
  late _Auth auth;
  late Future<http.Response> Function() drive;

  setUp(() {
    auth = _Auth();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily',
      version: '4.3.0',
      buildNumber: '430',
      buildSignature: '',
    );
  });

  /// Opens the account page on a connected account and syncs once, so the real
  /// sync service turns Drive's [drive] answer into what the button shows.
  Future<void> pumpAndSync(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(GoogleAccount(email: _account.email));
    final sync = GoogleDriveSyncService(
      authService: auth,
      eventRepository: _Events(),
      notificationService: _Notifications(),
      settingsRepository: settings,
      httpClient: MockClient((_) => drive()),
      driveRequestDelay: Duration.zero,
      driveRateLimitRetryDelays: const [],
      automaticRetryDelays: const [],
    );
    addTearDown(sync.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          googleDriveAuthServiceProvider.overrideWithValue(auth),
          googleDriveSyncServiceProvider.overrideWithValue(sync),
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
    await tester.pumpAndSettle();
    await tester.tap(find.text('지금 동기화'));
    await tester.pumpAndSettle();
  }

  final platforms = TargetPlatformVariant(const {
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  });

  testWidgets('a rejected connection turns the button into reconnect, and a '
      'successful reconnect turns it back', (tester) async {
    drive = () async => _unauthorized();
    await pumpAndSync(tester);

    expect(find.text('지금 동기화'), findsNothing);
    expect(find.text('Google 다시 연결'), findsOneWidget);

    // Connected again, but offline: the new session is not the rejected one.
    drive = () async => throw const SocketException('offline');
    await tester.tap(find.text('Google 다시 연결'));
    await tester.pumpAndSettle();
    expect(auth.connects, 1);
    expect(find.text('Google 다시 연결'), findsNothing);
    expect(find.text('지금 동기화'), findsOneWidget);
  }, variant: platforms);

  testWidgets(
    'a canceled or failed reconnect can be tried again',
    (tester) async {
      drive = () async => _unauthorized();
      await pumpAndSync(tester);

      auth.onConnect = () async => null;
      await tester.tap(find.text('Google 다시 연결'));
      await tester.pumpAndSettle();
      auth.onConnect = () async =>
          throw const GoogleDriveAuthException('연결하지 못했어요.');
      await tester.tap(find.text('Google 다시 연결'));
      await tester.pumpAndSettle();

      expect(auth.connects, 2);
      expect(find.text('Google 다시 연결'), findsOneWidget);
      expect(find.text(_account.email), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final (label, answer) in <(String, Future<http.Response> Function())>[
    ('offline', () async => throw const SocketException('offline')),
    ('a Drive outage', () async => http.Response('', 503)),
    (
      'rate limiting',
      () async => http.Response(
        jsonEncode({
          'error': {
            'code': 403,
            'errors': [
              {'reason': 'userRateLimitExceeded'},
            ],
          },
        }),
        403,
      ),
    ),
    (
      'a full Drive',
      () async => http.Response(
        jsonEncode({
          'error': {
            'code': 403,
            'errors': [
              {'reason': 'storageQuotaExceeded'},
            ],
          },
        }),
        403,
      ),
    ),
  ]) {
    testWidgets(
      '$label keeps the sync button',
      (tester) async {
        drive = answer;
        await pumpAndSync(tester);
        expect(find.text('지금 동기화'), findsOneWidget);
        expect(find.textContaining('다시 연결'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
}
