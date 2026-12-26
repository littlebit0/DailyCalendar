import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/notifications/recoverable_notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/notification_app_harness.dart';

const _plugin = MethodChannel('dexterous.com/flutter/local_notifications');
const _native = MethodChannel('daily/native_notifications');

/// #1573: signing out cancels the app's reminders at once, and a cleanup the
/// app was closed in goes on without a permission dialog.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late SettingsRepository settings;
  late List<MethodCall> calls;
  late bool Function(MethodCall call) fails;

  RecoverableNotificationService service() => RecoverableNotificationService(
    LocalNotificationService(
      settingsRepository: settings,
      eventRepository: MemoryEventRepository(),
    ),
    settings,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({'morningBriefingEnabled': false});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    calls = [];
    fails = (_) => false;
    Future<Object?> answer(MethodCall call) async {
      calls.add(call);
      if (fails(call)) throw PlatformException(code: 'unavailable');
      return switch (call.method) {
        'initialize' || 'requestPermissions' => true,
        'getActiveNotifications' => [
          {'id': 11, 'channelId': 'daily_reminders'},
          // A missed alarm and a wallpaper result.
          {'id': 0xDA12, 'channelId': 'daily_event_alarms', 'tag': 'a#1'},
          {'id': 7, 'channelId': 'daily_wallpaper'},
        ],
        'pendingNotificationRequests' => const <Object?>[],
        _ => null,
      };
    }

    messenger.setMockMethodCallHandler(_plugin, answer);
    messenger.setMockMethodCallHandler(_native, answer);
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(_plugin, null);
    messenger.setMockMethodCallHandler(_native, null);
  });

  void use(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    FlutterLocalNotificationsPlatform.instance =
        platform == TargetPlatform.android
        ? AndroidFlutterLocalNotificationsPlugin()
        : IOSFlutterLocalNotificationsPlugin();
  }

  List<String> methods() => [
    for (final call in calls)
      if (call.method != 'initialize') call.method,
  ];

  for (final (platform, expected) in [
    (TargetPlatform.iOS, ['cancelReminders']),
    (TargetPlatform.macOS, ['cancelReminders']),
    (
      TargetPlatform.android,
      ['cancelAllPendingNotifications', 'getActiveNotifications', 'cancel'],
    ),
  ]) {
    test('${platform.name} cancels with the same calls for 1 and 600 events, '
        'and asks for no permission', () async {
      use(platform);
      for (final count in [1, 600]) {
        calls.clear();
        expect(
          await service().prepareForReset([
            for (var i = 0; i < count; i++) harnessEvent('event-$i'),
          ]),
          isTrue,
        );
        expect(methods(), expected);
        expect(settings.notificationCleanupJournal, isNull);
      }
      if (platform == TargetPlatform.android) {
        // Neither the missed alarm nor the wallpaper result.
        expect((calls.last.arguments as Map)['id'], 11);
      }
      // The plugin must not ask on its own either; macOS does it natively.
      for (final call in calls.where((call) => call.method == 'initialize')) {
        expect(platform, isNot(TargetPlatform.macOS));
        if (platform == TargetPlatform.iOS) {
          expect((call.arguments as Map)['requestAlertPermission'], isFalse);
        }
      }
    });
  }

  test('a failed call falls back to each event and keeps what is left; the '
      'next start finishes it without a permission dialog', () async {
    use(TargetPlatform.macOS);
    final id = await settings.notificationId('b:reminder:10');
    fails = (call) =>
        call.method == 'cancelReminders' ||
        call.method == 'cancel' && (call.arguments as Map)['id'] == id;
    expect(
      await service().prepareForReset([harnessEvent('a'), harnessEvent('b')]),
      isFalse,
    );
    expect(settings.notificationCleanupJournal, contains('"b"'));
    expect(settings.notificationCleanupJournal, isNot(contains('"a"')));

    fails = (_) => false;
    calls.clear();
    await service().resumeCleanup();
    expect([for (final call in calls) call.method], ['cancelReminders']);
    expect(settings.notificationCleanupJournal, isNull);
  });

  test('nothing is cancelled again once the cleanup is over', () async {
    use(TargetPlatform.macOS);
    final notifications = service();
    await notifications.prepareForReset([harnessEvent('old')]);
    calls.clear();
    await notifications.scheduleEventReminder(harnessEvent('new'));
    await notifications.resumeCleanup();
    await service().resumeCleanup();
    expect(methods(), contains('schedule'));
    expect(methods(), isNot(contains('cancelReminders')));
  });

  test('a schedule of the next account waits for the cleanup', () async {
    use(TargetPlatform.macOS);
    fails = (_) => true;
    expect(await service().prepareForReset([harnessEvent('old')]), isFalse);
    fails = (_) => false;
    calls.clear();
    await service().scheduleEventReminder(harnessEvent('new'));
    final order = methods();
    expect(order.first, 'cancelReminders');
    expect(order.where((method) => method == 'cancelReminders'), hasLength(1));
    expect(order, contains('schedule'));
  });
}
