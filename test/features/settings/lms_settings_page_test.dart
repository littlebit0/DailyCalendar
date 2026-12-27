import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:daily/app/daily_theme.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:daily/core/academic/academic_profile.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_controller.dart';
import 'package:daily/core/lms/lms_credentials_store.dart';
import 'package:daily/core/lms/lms_sync_service.dart';
import 'package:daily/core/lms/lms_web_session.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/core/update/update_required_view.dart';
import 'package:daily/features/settings/presentation/lms_login_page.dart';
import 'package:daily/features/settings/presentation/lms_settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repository extends Fake implements EventRepository {}

class _Commands extends Fake implements EventCommandService {}

class _ConnectedController extends LmsController {
  _ConnectedController({
    required super.settings,
    required super.repository,
    required super.commands,
    required super.createSession,
  });
  @override
  bool get connected => true;
}

class _NoSession extends LmsWebSession {
  _NoSession(String owner, String school)
    : super(ownerId: owner, schoolId: school);
  int checks = 0;
  LmsLocalCredentials? submittedCredentials;
  @override
  Future<bool> loginAutomatically(
    LmsLocalCredentials credentials, {
    String? expectedPrincipal,
  }) async {
    submittedCredentials = credentials;
    return false;
  }

  @override
  Future<bool> hasStoredSession() async {
    checks++;
    return false;
  }

  @override
  Future<void> close() async {}
}

class _PendingLoginSession extends _NoSession {
  _PendingLoginSession(super.owner, super.school);
  final canceled = <bool>[];
  @override
  Future<void> beginLogin() => Completer<void>().future;
  @override
  Future<void> finishLogin({required bool authenticated}) async =>
      canceled.add(!authenticated);
}

class _FailingSettings extends SettingsRepository {
  _FailingSettings({required super.preferences});
  var failing = false;
  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) async {
    if (failing) throw StateError('no space');
    await super.save(
      settings,
      markSyncPending: markSyncPending,
      changedFrom: changedFrom,
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('the re-login button signs in again with the saved login', (
    tester,
  ) async {
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'student@example.com'),
    );
    await settings.saveAcademicProfile(
      const AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
      ),
      expectedGoogleEmail: 'student@example.com',
    );
    await LmsCredentialsStore().save(
      'student@example.com',
      'smu',
      const LmsLocalCredentials('fixture-student', 'synthetic', paused: true),
    );
    final sessions = <_NoSession>[];
    final controller = LmsController(
      settings: settings,
      repository: _Repository(),
      commands: _Commands(),
      createSession: (owner, school) {
        final session = _NoSession(owner, school);
        sessions.add(session);
        return session;
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          lmsControllerProvider.overrideWith((ref) => controller),
        ],
        child: MaterialApp(home: const LmsSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    final retry = find.byKey(const ValueKey('lms-local-login-retry'));
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(sessions.last.submittedCredentials?.username, 'fixture-student');
    expect(sessions.last.submittedCredentials?.paused, isFalse);
  });

  testWidgets('a required update closes an open school login page', (
    tester,
  ) async {
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'student@example.com'),
    );
    await settings.saveAcademicProfile(
      const AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
      ),
      expectedGoogleEmail: 'student@example.com',
    );
    final sessions = <_PendingLoginSession>[];
    final required = ValueNotifier<String?>(null);
    addTearDown(required.dispose);
    final controller = LmsController(
      settings: settings,
      repository: _Repository(),
      commands: _Commands(),
      createSession: (owner, school) {
        final session = _PendingLoginSession(owner, school);
        sessions.add(session);
        return session;
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          lmsControllerProvider.overrideWith((ref) => controller),
          requiredUpdateVersionProvider.overrideWithValue(required),
        ],
        child: MaterialApp(home: const LmsSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    final connect = find.byKey(const ValueKey('lms-connect'));
    await tester.dragUntilVisible(
      connect,
      find.byType(ListView),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(connect);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LmsLoginPage), findsOneWidget);

    required.value = '9.9.9';
    await tester.pump();
    await tester.pump();

    expect(find.byType(LmsLoginPage), findsNothing);
    expect(find.byType(UpdateRequiredView), findsWidgets);
    expect(sessions.last.canceled, [true]);
  });

  testWidgets('the re-login button is hidden while the school is connected', (
    tester,
  ) async {
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'student@example.com'),
    );
    await settings.saveAcademicProfile(
      const AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
      ),
      expectedGoogleEmail: 'student@example.com',
    );
    await LmsCredentialsStore().save(
      'student@example.com',
      'smu',
      const LmsLocalCredentials('fixture-student', 'synthetic', paused: true),
    );
    final controller = _ConnectedController(
      settings: settings,
      repository: _Repository(),
      commands: _Commands(),
      createSession: (owner, school) => _NoSession(owner, school),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          lmsControllerProvider.overrideWith((ref) => controller),
        ],
        child: MaterialApp(home: const LmsSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lms-local-login-retry')), findsNothing);
    // Deleting the saved login stays available.
    expect(
      find.byKey(const ValueKey('lms-local-login-remove')),
      findsOneWidget,
    );
  });

  testWidgets(
    'login fields are labelled ID and offered to the password chooser',
    (tester) async {
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'student@example.com'),
      );
      await settings.saveAcademicProfile(
        const AcademicProfile(
          universityId: 'institution:academyinfo:0000117',
          universityName: '상명대학교',
          schoolKind: 'fourYear',
        ),
        expectedGoogleEmail: 'student@example.com',
      );
      final controller = LmsController(
        settings: settings,
        repository: _Repository(),
        commands: _Commands(),
        createSession: (owner, school) => _NoSession(owner, school),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            lmsControllerProvider.overrideWith((ref) => controller),
          ],
          child: MaterialApp(home: const LmsSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      final configure = find.byKey(const ValueKey('lms-local-login-configure'));
      await tester.ensureVisible(configure);
      await tester.tap(configure);
      await tester.pumpAndSettle();

      final username = tester.widget<TextField>(
        find.byKey(const ValueKey('lms-local-username')),
      );
      final password = tester.widget<TextField>(
        find.byKey(const ValueKey('lms-local-password')),
      );
      expect(username.decoration!.labelText, 'ID');
      expect(username.autofillHints, [AutofillHints.username]);
      expect(password.autofillHints, [AutofillHints.password]);
      // The password stays hidden and unlearned by the keyboard.
      expect(password.obscureText, isTrue);
      expect(password.enableIMEPersonalizedLearning, isFalse);
      // Offering the pair to the chooser must not turn into a save prompt.
      final group = tester.widget<AutofillGroup>(
        find.ancestor(
          of: find.byKey(const ValueKey('lms-local-username')),
          matching: find.byType(AutofillGroup),
        ),
      );
      expect(group.onDisposeAction, AutofillContextAction.cancel);
      // The password can be shown while typing, then hidden again.
      await tester.enterText(
        find.byKey(const ValueKey('lms-local-password')),
        'secret',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('lms-local-password')))
            .obscureText,
        isTrue,
      );
      await tester.tap(
        find.byKey(const ValueKey('lms-local-password-visibility')),
      );
      await tester.pump();
      final shown = tester.widget<TextField>(
        find.byKey(const ValueKey('lms-local-password')),
      );
      expect(shown.obscureText, isFalse);
      expect(shown.controller!.text, 'secret');
      await tester.tap(
        find.byKey(const ValueKey('lms-local-password-visibility')),
      );
      await tester.pump();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('lms-local-password')))
            .obscureText,
        isTrue,
      );
      // Leaving the foreground hides a shown password.
      await tester.tap(
        find.byKey(const ValueKey('lms-local-password-visibility')),
      );
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('lms-local-password')))
            .obscureText,
        isTrue,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      // Typing still enables saving with consent.
      await tester.enterText(
        find.byKey(const ValueKey('lms-local-username')),
        'student',
      );
      await tester.enterText(
        find.byKey(const ValueKey('lms-local-password')),
        'secret',
      );
      await tester.tap(find.byKey(const ValueKey('lms-local-consent')));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('lms-local-save')))
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets('a due reminder that cannot be saved is reported (#1415)', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 3000);
    addTearDown(tester.view.reset);
    final settings = _FailingSettings(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'student@example.com'),
    );
    await settings.saveAcademicProfile(
      const AcademicProfile(
        universityId: 'institution:academyinfo:0000117',
        universityName: '상명대학교',
        schoolKind: 'fourYear',
      ),
      expectedGoogleEmail: 'student@example.com',
    );
    final controller = LmsController(
      settings: settings,
      repository: _Repository(),
      commands: _Commands(),
      createSession: (owner, school) => _NoSession(owner, school),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          lmsControllerProvider.overrideWith((ref) => controller),
        ],
        child: MaterialApp(home: const LmsSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, '과제 마감 알림');
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    final before = settings.load().lmsDueReminder.enabled;
    settings.failing = true;
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('선택을 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(toggle).value, before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'turning due reminders on asks for the notification permission (#1412)',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 3000);
      addTearDown(tester.view.reset);
      var asked = 0;
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'student@example.com'),
      );
      await settings.saveAcademicProfile(
        const AcademicProfile(
          universityId: 'institution:academyinfo:0000117',
          universityName: '상명대학교',
          schoolKind: 'fourYear',
        ),
        expectedGoogleEmail: 'student@example.com',
      );
      final controller = LmsController(
        settings: settings,
        repository: _Repository(),
        commands: _Commands(),
        createSession: (owner, school) => _NoSession(owner, school),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            lmsControllerProvider.overrideWith((ref) => controller),
            askForNotificationPermissionProvider.overrideWithValue(() async {
              asked++;
              throw StateError('refused');
            }),
          ],
          child: MaterialApp(home: const LmsSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(SwitchListTile, '과제 마감 알림');
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      expect(asked, 0);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(asked, 1);
      expect(settings.load().lmsDueReminder.enabled, isTrue);
      expect(tester.takeException(), isNull);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(settings.load().lmsDueReminder.enabled, isFalse);
      expect(asked, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Mac password focus requests English input and restores on blur and dialog close',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('daily/password_input');
      final modes = <bool>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.method, 'setEnglishInput');
        modes.add(call.arguments as bool);
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'student@example.com'),
      );
      await settings.saveAcademicProfile(
        const AcademicProfile(
          universityId: 'institution:academyinfo:0000117',
          universityName: '상명대학교',
          schoolKind: 'fourYear',
        ),
        expectedGoogleEmail: 'student@example.com',
      );
      final controller = LmsController(
        settings: settings,
        repository: _Repository(),
        commands: _Commands(),
        createSession: (owner, school) => _NoSession(owner, school),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            lmsControllerProvider.overrideWith((ref) => controller),
          ],
          child: MaterialApp(home: const LmsSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      final configure = find.byKey(const ValueKey('lms-local-login-configure'));
      await tester.ensureVisible(configure);
      await tester.tap(configure);
      await tester.pumpAndSettle();
      final password = find.byKey(const ValueKey('lms-local-password'));
      final username = find.byKey(const ValueKey('lms-local-username'));
      await tester.ensureVisible(password);
      await tester.showKeyboard(password);
      await tester.pumpAndSettle();
      expect(modes.last, isTrue);
      const fixture = " Ab9!@#'-_ ";
      await tester.enterText(password, fixture);
      expect(tester.widget<TextField>(password).controller!.text, fixture);
      await tester.ensureVisible(username);
      await tester.showKeyboard(username);
      await tester.pumpAndSettle();
      expect(modes.last, isFalse);
      await tester.showKeyboard(password);
      await tester.pumpAndSettle();
      expect(modes.last, isTrue);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(modes.last, isFalse);
      expect(
        await LmsCredentialsStore().read('student@example.com', 'smu'),
        isNull,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets('LMS grouped design $brightness displays saved device username', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(720, 1500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'student@example.com'),
      );
      await settings.saveAcademicProfile(
        const AcademicProfile(
          universityId: 'institution:academyinfo:0000117',
          universityName: '상명대학교',
          schoolKind: 'fourYear',
        ),
        expectedGoogleEmail: 'student@example.com',
      );
      await LmsCredentialsStore().save(
        'student@example.com',
        'smu',
        const LmsLocalCredentials('fixture-student', 'synthetic', paused: true),
      );
      final controller = LmsController(
        settings: settings,
        repository: _Repository(),
        commands: _Commands(),
        createSession: (owner, school) => _NoSession(owner, school),
      );
      final captureDesign = Platform.environment['DAILY_LMS_UI_AUDIT'] == '1';
      if (captureDesign && Platform.isMacOS) {
        await tester.runAsync(() async {
          await (FontLoader('Apple SD Gothic Neo')..addFont(
                File(
                  '/System/Library/Fonts/AppleSDGothicNeo.ttc',
                ).readAsBytes().then(ByteData.sublistView),
              ))
              .load();
          await (FontLoader('MaterialIcons')..addFont(
                File(
                  '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
                ).readAsBytes().then(ByteData.sublistView),
              ))
              .load();
        });
      }
      final capture = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            lmsControllerProvider.overrideWith((ref) => controller),
          ],
          child: MaterialApp(
            theme:
                (brightness == Brightness.dark
                        ? DailyTheme.dark()
                        : DailyTheme.light())
                    .copyWith(
                      textTheme:
                          (brightness == Brightness.dark
                                  ? DailyTheme.dark()
                                  : DailyTheme.light())
                              .textTheme
                              .apply(
                                fontFamily: Platform.isMacOS
                                    ? 'Apple SD Gothic Neo'
                                    : null,
                              ),
                    ),
            home: RepaintBoundary(key: capture, child: const LmsSettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('fixture-student'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('lms-local-login-remove')),
        findsOneWidget,
      );
      expect(find.text('synthetic'), findsNothing);
      expect(tester.takeException(), isNull);
      if (captureDesign) {
        final boundary =
            capture.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          final captureDirectory = await Directory.systemTemp.createTemp(
            'daily-ui-audit-',
          );
          await File(
            '${captureDirectory.path}/settings-${brightness.name}.png',
          ).writeAsBytes(png!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final school in ['smu', 'inje']) {
    testWidgets(
      '$school LMS settings supports narrow large-text layout without opening login',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final settings = SettingsRepository(
          preferences: await SharedPreferences.getInstance(),
        );
        await settings.saveGoogleAccount(
          const GoogleAccount(email: 'student@example.com'),
        );
        await settings.saveAcademicProfile(
          AcademicProfile(
            universityId: school == 'smu'
                ? 'institution:academyinfo:0000117'
                : 'institution:academyinfo:0000164',
            universityName: school == 'smu' ? '상명대학교' : '인제대학교',
            schoolKind: 'fourYear',
          ),
          expectedGoogleEmail: 'student@example.com',
        );
        final sessions = <_NoSession>[];
        final controller = LmsController(
          settings: settings,
          repository: _Repository(),
          commands: _Commands(),
          createSession: (owner, school) {
            final value = _NoSession(owner, school);
            sessions.add(value);
            return value;
          },
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(settings),
              lmsControllerProvider.overrideWith((ref) => controller),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(2)),
                child: child!,
              ),
              home: const LmsSettingsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (school == 'smu') {
          expect(
            find.byKey(const ValueKey('lms-local-login-remove')),
            findsNothing,
          );
          expect(controller.localLoginUsername, isNull);
          final configure = find.byKey(
            const ValueKey('lms-local-login-configure'),
          );
          await tester.scrollUntilVisible(configure, 180);
          await tester.pumpAndSettle();
          await tester.tap(configure);
          await tester.pumpAndSettle();
          expect(find.textContaining('자동 로그인은 이 기기에만 적용돼요.'), findsWidgets);
          expect(find.textContaining('로그아웃될 수 있어요.'), findsWidgets);
          expect(
            tester
                .widget<TextField>(
                  find.byKey(const ValueKey('lms-local-password')),
                )
                .obscureText,
            isTrue,
          );
          expect(
            tester
                .widget<FilledButton>(
                  find.byKey(const ValueKey('lms-local-save')),
                )
                .onPressed,
            isNull,
          );
          // Exercise incremental Mac input through the real dialog, secure
          // store and controller; never use an actual user's password here.
          final passwordField = find.byKey(
            const ValueKey('lms-local-password'),
          );
          await tester.enterText(
            find.byKey(const ValueKey('lms-local-username')),
            ' fixture-user ',
          );
          await tester.ensureVisible(passwordField);
          await tester.showKeyboard(passwordField);
          const fixturePassword = " Ab9!@#\\\"'-_끝 ";
          final originalController = tester
              .widget<TextField>(passwordField)
              .controller;
          for (var i = 1; i <= fixturePassword.length; i++) {
            tester.testTextInput.updateEditingValue(
              TextEditingValue(
                text: fixturePassword.substring(0, i),
                selection: TextSelection.collapsed(offset: i),
              ),
            );
            await tester.pump();
            expect(
              tester.widget<TextField>(passwordField).controller,
              same(originalController),
            );
            expect(originalController!.text, fixturePassword.substring(0, i));
          }
          expect(
            tester.widget<TextField>(passwordField).enableInlinePrediction,
            isFalse,
          );
          await tester.ensureVisible(
            find.byKey(const ValueKey('lms-local-consent')),
          );
          await tester.tap(find.byKey(const ValueKey('lms-local-consent')));
          await tester.pump();
          await tester.ensureVisible(
            find.byKey(const ValueKey('lms-local-save')),
          );
          await tester.tap(find.byKey(const ValueKey('lms-local-save')));
          await tester.pumpAndSettle();
          final stored = await LmsCredentialsStore().read(
            'student@example.com',
            'smu',
          );
          expect(stored!.username, 'fixture-user');
          expect(stored.password, fixturePassword);
          expect(
            sessions.single.submittedCredentials!.password,
            fixturePassword,
          );
          final username = find.byKey(
            const ValueKey('lms-local-login-username'),
          );
          await tester.ensureVisible(username);
          await tester.pumpAndSettle();
          expect(tester.widget<Text>(username).data, 'fixture-user');
          final reason = find.byKey(const ValueKey('lms-login-failure-reason'));
          await tester.ensureVisible(reason);
          await tester.pumpAndSettle();
          expect(
            tester.widget<Text>(reason).data,
            LmsLoginFailure.authenticationUnconfirmed.message,
          );
          expect(find.textContaining(fixturePassword), findsNothing);

          final remove = find.byKey(const ValueKey('lms-local-login-remove'));
          await Scrollable.ensureVisible(
            tester.element(remove),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await tester.tap(remove);
          await tester.pumpAndSettle();
          expect(remove, findsNothing);
          expect(controller.localLoginUsername, isNull);
          expect(
            await LmsCredentialsStore().read('student@example.com', 'smu'),
            isNull,
          );
          expect(tester.takeException(), isNull);
          final connect = find.byKey(const ValueKey('lms-connect'));
          await tester.scrollUntilVisible(connect, 180);
          expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
          expect(sessions.single.checks, greaterThanOrEqualTo(1));
          // A partial learning snapshot remains explicit even after a later
          // connection failure; it must not silently look like full coverage.
          controller.sync.lastResult = const LmsSyncResult(
            courses: 3,
            activities: 8,
            unscheduled: 0,
            added: 5,
            updated: 0,
            deleted: 0,
            unchanged: 3,
            learningActivities: 5,
            unresolvedLearningActivities: 4,
            failedLearningCourses: 2,
          );
          controller.sync.markRestoreFailed();
          await tester.pumpAndSettle();
          final notice = find.byKey(
            const ValueKey('lms-learning-coverage-notice'),
          );
          await tester.scrollUntilVisible(notice, -180);
          expect(
            find.text('학습 정보가 부족한 항목 4개는 추가하지 않았어요.'),
            findsOneWidget,
          );
          expect(
            find.text('강좌 2개의 학습 정보를 확인하지 못했어요. 기존 학습 일정은 그대로 둬요.'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          // A subsequently complete report removes the previous warning.
          controller.sync.lastResult = const LmsSyncResult(
            courses: 3,
            activities: 12,
            unscheduled: 0,
            added: 4,
            updated: 0,
            deleted: 0,
            unchanged: 8,
            learningActivities: 9,
          );
          controller.sync.markRestoreFailed();
          await tester.pumpAndSettle();
          expect(notice, findsNothing);
        } else {
          expect(find.byKey(const ValueKey('lms-connect')), findsNothing);
          expect(sessions, isEmpty);
          expect(find.text('이 대학의 LMS 연결은 아직 지원하지 않아요.'), findsOneWidget);
          expect(find.textContaining('현재 상명대학교 LMS'), findsNothing);
        }
        // Closing the page without connecting changes neither Google nor profile.
        expect(
          settings.dailyAccount()!.googleAccount!.email,
          'student@example.com',
        );
        expect(settings.load().academicProfile!.timetableUniversity, school);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
