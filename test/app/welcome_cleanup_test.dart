import 'package:daily/app/daily_app.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/notifications/recoverable_notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/onboarding/presentation/welcome_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/notification_app_harness.dart';

/// #1573: the app was closed in the middle of a sign-out cleanup.
void main() {
  testWidgets('the welcome screen finishes a cleanup left by a sign-out', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': false});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    final calls = <String>[];
    final closed = RecordingNotifications(calls)..fails = (_) => true;
    expect(
      await RecoverableNotificationService(
        closed,
        settings,
      ).prepareForReset([harnessEvent('old')]),
      isFalse,
    );
    calls.clear();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          notificationServiceProvider.overrideWithValue(
            RecoverableNotificationService(
              RecordingNotifications(calls),
              settings,
            ),
          ),
          alarmServiceProvider.overrideWithValue(RecordingAlarms(calls)),
          eventRepositoryProvider.overrideWithValue(MemoryEventRepository()),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(WelcomePage), findsOneWidget);
    expect(calls, containsAllInOrder(['cancel old', 'briefing off']));
    expect(settings.notificationCleanupJournal, isNull);
  });
}
