import 'package:daily/core/auth/account_removal.dart';
import 'package:daily/core/auth/apple_account.dart';
import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/calendar_import/calendar_import_models.dart';
import 'package:daily/core/calendar_import/calendar_import_service.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/settings/application/account_removal_service.dart';
import 'package:daily/features/settings/presentation/calendar_import_page.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _notice = '처리하지 못했어요. 잠시 후 다시 시도해 주세요.';
const _email = 'linked@example.com';

class _Auth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async =>
      const GoogleDriveAccount(email: _email);
}

class _Drive extends Fake implements GoogleDriveSyncService {
  @override
  final statusNotifier = ValueNotifier(const GoogleDriveSyncStatus());
}

class _Settings extends SettingsRepository {
  _Settings({required super.preferences});
  @override
  Future<void> deleteAppleAccount() async => throw StateError('secret detail');
}

class _Apple extends AppleSignInService {
  _Apple(SettingsRepository settings)
    : super(settingsRepository: settings, targetPlatform: TargetPlatform.iOS);
  @override
  Future<AppleAccount?> signIn() async =>
      throw PlatformException(code: 'odd', message: 'secret detail');
}

class _Removal extends Fake implements AccountRemovalService {
  @override
  final interrupted = ValueNotifier<AccountRemoval?>(null);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      Future<void>.error(StateError('secret detail'));
}

class _Import extends Fake implements CalendarImportService {
  _Import(this.error);
  final Object error;
  @override
  Future<List<ImportableCalendar>> listNativeCalendars() async => throw error;

  @override
  void endGoogleImportSession() {}
}

/// #1416
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily',
      version: '4.1.0',
      buildNumber: '410',
      buildSignature: '',
    );
  });

  Widget app(Widget home, List<Override> overrides) => ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      locale: const Locale('ko'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: home,
    ),
  );

  void expectNotice() {
    expect(find.textContaining(_notice), findsOneWidget);
    for (final raw in ['secret detail', 'PlatformException', 'Bad state']) {
      expect(find.textContaining(raw), findsNothing);
    }
  }

  Future<void> pumpAccount(WidgetTester tester, {bool apple = false}) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = _Settings(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(const GoogleAccount(email: _email));
    if (apple) {
      await settings.saveAppleAccount(const AppleAccount(userIdentifier: 'a'));
    }
    final drive = _Drive();
    addTearDown(drive.statusNotifier.dispose);
    await tester.pumpWidget(
      app(const SettingsPage.account(), [
        settingsRepositoryProvider.overrideWithValue(settings),
        googleDriveAuthServiceProvider.overrideWithValue(_Auth()),
        googleDriveSyncServiceProvider.overrideWithValue(drive),
        appleSignInServiceProvider.overrideWithValue(_Apple(settings)),
        accountRemovalServiceProvider.overrideWithValue(_Removal()),
      ]),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an Apple sign-in failure', (tester) async {
    await pumpAccount(tester);
    await tester.tap(find.text('Apple로 계속'));
    await tester.pumpAndSettle();
    expectNotice();
  });

  testWidgets('an Apple unlink failure', (tester) async {
    await pumpAccount(tester, apple: true);
    await tester.tap(find.text('Apple 연동 해지'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '연동 해지'));
    await tester.pumpAndSettle();
    expectNotice();
  });

  testWidgets('a withdrawal failure', (tester) async {
    await pumpAccount(tester);
    await tester.tap(find.text('Daily 계정 탈퇴'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Daily 계정 탈퇴').last);
    await tester.pumpAndSettle();
    expectNotice();
  });

  for (final (error, notice) in [
    (StateError('secret detail'), _notice),
    (PlatformException(code: 'odd', message: 'secret detail'), _notice),
    (
      PlatformException(code: 'calendar_permission_denied'),
      '설정에서 Daily의 캘린더 전체 접근을 허용해 주세요.',
    ),
    (
      PlatformException(code: 'calendar_permission_failed', message: 'secret'),
      '캘린더 권한이나 연결 상태를 확인해 주세요.',
    ),
  ]) {
    testWidgets('a calendar import failure: $error', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.pumpWidget(
        app(const CalendarImportPage(), [
          calendarImportServiceProvider.overrideWithValue(_Import(error)),
        ]),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Samsung 캘린더 불러오기'));
      await tester.pumpAndSettle();
      expect(find.text(notice), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
