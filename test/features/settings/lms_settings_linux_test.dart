import 'dart:io';

import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_controller.dart';
import 'package:daily/core/lms/lms_credentials_store.dart';
import 'package:daily/core/lms/lms_web_session.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/settings/presentation/lms_login_page.dart';
import 'package:daily/features/settings/presentation/lms_settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// #1540: Linux has no web view for the school's login page.
void main() {
  const owner = 'student@example.com';
  late SettingsRepository settings;
  late List<_Session> sessions;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(const GoogleAccount(email: owner));
    await settings.saveAcademicProfile(
      const AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
      ),
      expectedGoogleEmail: owner,
    );
    sessions = [];
  });

  LmsController controller() => LmsController(
    settings: settings,
    repository: _Repository(),
    commands: _Commands(),
    createSession: (owner, school) {
      final session = _Session(owner, school);
      sessions.add(session);
      return session;
    },
  );

  Future<void> open(
    WidgetTester tester,
    LmsController lms,
    Locale locale,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          lmsControllerProvider.overrideWith((ref) => lms),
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
          home: const LmsSettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder key(String value) => find.byKey(ValueKey(value), skipOffstage: false);

  testWidgets('Linux explains how to connect and offers no login', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await LmsCredentialsStore().save(
      owner,
      'smu',
      const LmsLocalCredentials('fixture-student', 'synthetic'),
    );
    final lms = controller();
    final texts = <String>{};
    for (final locale in AppLocalizations.supportedLocales) {
      await open(tester, lms, locale);
      texts.add(tester.widget<Text>(key('lms-login-unavailable')).data!);
    }
    expect(texts, hasLength(AppLocalizations.supportedLocales.length));

    for (final hidden in [
      'lms-connect',
      'lms-local-login-configure',
      'lms-local-login-retry',
      'lms-sync-status',
    ]) {
      expect(key(hidden), findsNothing, reason: hidden);
    }
    expect(lms.needsLogin, isFalse);
    await lms.retryAutomaticLogin();
    await lms.saveAutomaticLogin('other', 'synthetic');
    expect(sessions.map((session) => session.logins).toSet(), {0});
    expect(lms.localLoginUsername, 'fixture-student');

    // The login saved earlier can still be deleted.
    await tester.tap(key('lms-local-login-remove'));
    await tester.pumpAndSettle();
    expect(await LmsCredentialsStore().read(owner, 'smu'), isNull);
    expect(key('lms-local-login-remove'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('other platforms keep the login controls', (tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await open(tester, controller(), const Locale('ko'));
    expect(key('lms-login-unavailable'), findsNothing);
    expect(key('lms-connect'), findsOneWidget);
    expect(key('lms-local-login-configure'), findsOneWidget);
    expect(key('lms-sync-status'), findsOneWidget);
  });

  // The real session on real Linux: clearing the school cookies fails there.
  testWidgets(
    'trying again after a failed preparation prepares again and can be left',
    (tester) async {
      final session = LmsWebSession(ownerId: owner, schoolId: 'smu');
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => LmsLoginPage(session: session),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      for (var attempt = 0; attempt < 2; attempt++) {
        await tester.tap(find.text('다시 시도'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('다시 시도'), findsOneWidget);
      }
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
    },
    skip: !Platform.isLinux,
  );
}

class _Repository extends Fake implements EventRepository {}

class _Commands extends Fake implements EventCommandService {}

class _Session extends LmsWebSession {
  _Session(String owner, String school)
    : super(ownerId: owner, schoolId: school);

  int logins = 0;

  @override
  Future<bool> loginAutomatically(
    LmsLocalCredentials credentials, {
    String? expectedPrincipal,
  }) async {
    logins += 1;
    return false;
  }

  @override
  Future<bool> hasStoredSession() async => false;

  @override
  Future<void> close() async {}
}
