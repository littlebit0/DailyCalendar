import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/auth/account_removal.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/settings/application/account_removal_service.dart';
import 'package:daily/features/settings/presentation/academic_profile_page.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _account = GoogleAccount(email: 'student@example.com');
const _hidden =
    '학교 LMS에서 가져온 일정, 대학 설정, 시간표 화면, 일정 템플릿은 같은 계정을 다시 연결할 때까지 보이지 않아요. 지워지지는 않아요.';
const _kept = '이 기기에 보관 중인 시간표가 있어요. 전에 연결한 Google 계정을 다시 연결하면 보여요.';
const _profile = AcademicProfile(
  universityId: 'academyinfo:0000117',
  universityName: '상명대학교',
  schoolKind: 'fourYear',
);

class _Auth extends GoogleDriveAuthService {
  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async =>
      GoogleDriveAccount(email: _account.email);
}

class _Drive extends Fake implements GoogleDriveSyncService {
  @override
  final statusNotifier = ValueNotifier(const GoogleDriveSyncStatus());

  @override
  Future<void> startListeningOnly({bool flushPendingChanges = true}) async {}
}

class _Removal extends Fake implements AccountRemovalService {
  _Removal(this.settings);
  final SettingsRepository settings;

  @override
  final interrupted = ValueNotifier<AccountRemoval?>(null);

  @override
  Future<void> disconnectGoogle({required bool deleteBackup}) =>
      settings.deleteGoogleAccount();
}

/// #1553
void main() {
  late SettingsRepository settings;

  // Under the fake clock, futures made in setUp never complete.
  Future<void> start() async {
    SharedPreferences.setMockInitialValues({});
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
    await settings.saveGoogleAccount(_account);
  }

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    Locale locale = const Locale('ko'),
  }) async {
    final drive = _Drive();
    final removal = _Removal(settings);
    addTearDown(drive.statusNotifier.dispose);
    addTearDown(removal.interrupted.dispose);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          googleDriveAuthServiceProvider.overrideWithValue(_Auth()),
          googleDriveSyncServiceProvider.overrideWithValue(drive),
          accountRemovalServiceProvider.overrideWithValue(removal),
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
          home: child,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('unlinking says what is hidden until the account returns', (
    tester,
  ) async {
    await start();
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(tester, const SettingsPage.account());
    await tester.tap(find.text('Google 연동 해지'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining(_hidden),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('이 기기의 일정과 설정은 그대로예요'), findsNothing);
    await tester.tap(find.text('연동만 해제'));
    await tester.pumpAndSettle();
    expect(settings.dailyAccount()?.googleAccount, isNull);
    expect(
      find.text('Google 연동을 해지했어요. Drive 백업은 그대로 있어요. $_hidden'),
      findsOneWidget,
    );
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('the notice is translated and scrolls on a small screen with '
        'large text ($locale)', (tester) async {
      await start();
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await show(tester, const SettingsPage.account(), locale: locale);
      final l10n = AppLocalizations(locale);
      if (locale.languageCode != 'ko') {
        expect(l10n.text(_hidden), isNot(_hidden));
        expect(l10n.text(_kept), isNot(_kept));
      }
      await tester.tap(find.text(l10n.text('Google 연동 해지')));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      final notice = find.descendant(
        of: dialog,
        matching: find.textContaining(l10n.text(_hidden)),
      );
      expect(notice, findsOneWidget);
      expect(
        find.ancestor(of: notice, matching: find.byType(SingleChildScrollView)),
        findsWidgets,
      );
    });
  }

  const gate = Scaffold(
    body: AcademicFeatureGate(child: Text('supported-feature')),
  );

  Future<void> addClass() async {
    final store = settings.timetableStore;
    await store.save(
      TimetableClass(
        id: 'course',
        title: '자료구조',
        academicYear: store.activeYear,
        semester: store.activeSemester,
        meetings: const [
          ClassMeeting(id: 'm', weekday: 1, startMinute: 540, endMinute: 600),
        ],
      ),
    );
  }

  testWidgets('the timetable screen tells that a kept timetable returns with '
      'the account', (tester) async {
    await start();
    await settings.saveAcademicProfile(
      _profile,
      expectedGoogleEmail: _account.email,
    );
    await addClass();
    await settings.deleteGoogleAccount();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await show(tester, gate);
    expect(find.text(_kept), findsOneWidget);
    expect(find.text('학사 정보 설정'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await settings.saveGoogleAccount(_account);
    await show(tester, gate);
    expect(find.text('supported-feature'), findsOneWidget);
    expect(settings.timetableStore.classes.single.title, '자료구조');
  });

  testWidgets('without a kept timetable the guide stays as it was', (
    tester,
  ) async {
    await start();
    await show(tester, gate);
    expect(find.textContaining('학사 정보를 설정하면'), findsOneWidget);
    expect(find.text(_kept), findsNothing);

    await settings.saveAcademicProfile(
      _profile,
      expectedGoogleEmail: _account.email,
    );
    await settings.deleteGoogleAccount();
    await show(tester, gate);
    expect(find.textContaining('학사 정보를 설정하면'), findsOneWidget);
    expect(find.text(_kept), findsNothing);
  });
}
