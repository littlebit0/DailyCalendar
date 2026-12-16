import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_controller.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/lms/lms_web_session.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/presentation/lms_event_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repository extends Fake implements EventRepository {}

class _Commands extends Fake implements EventCommandService {}

class _NoSession extends LmsWebSession {
  _NoSession(String owner, String school)
    : super(ownerId: owner, schoolId: school);
}

LmsEventMetadata _lecture() => LmsEventMetadata(
  schoolId: 'smu',
  ownerId: 'student@example.com',
  lmsUserId: '70001',
  courseId: '1',
  courseTitle: '강좌',
  activityType: 'lecture',
  activityId: '10',
  sourceUrl: 'https://example.com/mod/vod/view.php?id=10',
  dueAt: DateTime.utc(2026, 10, 20),
);

void main() {
  setUpAll(initializeDateFormatting);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  const locales = <Locale>[
    Locale('ko'),
    Locale('en'),
    Locale('ja'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  ];
  const reasons = <LmsLoginFailure?>[
    LmsLoginFailure.readRedirect,
    LmsLoginFailure.readPrincipalMismatch,
    LmsLoginFailure.network,
    null,
  ];

  for (final locale in locales) {
    testWidgets(
      're-login and connection notices stay off the event in ${locale.toLanguageTag()}',
      (tester) async {
        final settings = SettingsRepository(
          preferences: await SharedPreferences.getInstance(),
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
            child: MaterialApp(
              locale: locale,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: Scaffold(body: LmsEventStatus(metadata: _lecture())),
            ),
          ),
        );
        final l10n = AppLocalizations(locale);
        for (final reason in reasons) {
          controller.sync.needsLoginFailure = reason;
          controller.sync.markRestoreFailed(authenticationRequired: true);
          await tester.pump();
          final expected = l10n.text(
            reason?.message ?? LmsLoginFailure.needsLoginDefaultMessage,
          );
          // Shown once on the LMS settings page, not on every event.
          expect(find.textContaining(expected), findsNothing);
          expect(
            find.bySemanticsLabel(RegExp(RegExp.escape(expected))),
            findsNothing,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
