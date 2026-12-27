import 'dart:async';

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

/// #1412: preparing never asks, and the time a dialog stays open is not limited.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const limit = Duration(milliseconds: 40);

  late List<String> calls;
  late bool allowed;
  late Future<bool> Function() dialog;

  Future<RecoverableNotificationService> service(
    TargetPlatform platform,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    FlutterLocalNotificationsPlatform.instance =
        platform == TargetPlatform.android
        ? AndroidFlutterLocalNotificationsPlugin()
        : IOSFlutterLocalNotificationsPlugin();
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    return RecoverableNotificationService(
      LocalNotificationService(
        settingsRepository: settings,
        eventRepository: MemoryEventRepository(),
      ),
      settings,
      operationTimeout: limit,
    );
  }

  setUp(() {
    calls = [];
    allowed = false;
    dialog = () async => true;
    messenger.setMockMethodCallHandler(_plugin, (call) async {
      calls.add(call.method);
      if (call.method == 'initialize') {
        expect(
          (call.arguments as Map)['requestAlertPermission'],
          isNot(isTrue),
        );
      }
      return switch (call.method) {
        'initialize' => true,
        'areNotificationsEnabled' => allowed,
        'checkPermissions' => {'isEnabled': allowed},
        'requestNotificationsPermission' ||
        'requestPermissions' => await dialog(),
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(_native, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'checkPermissions' => {'isEnabled': allowed},
        // The native name for asking.
        'initialize' => await dialog(),
        _ => null,
      };
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(_plugin, null);
    messenger.setMockMethodCallHandler(_native, null);
  });

  for (final (platform, prepare, ask) in [
    (TargetPlatform.android, ['initialize'], 'requestNotificationsPermission'),
    (TargetPlatform.iOS, ['initialize'], 'requestPermissions'),
    (TargetPlatform.macOS, <String>[], 'initialize'),
  ]) {
    test('${platform.name}: preparing does not ask', () async {
      await (await service(platform)).initialize();
      expect(calls, prepare);
    });

    test('${platform.name}: a slow answer still counts, and one dialog serves '
        'every caller', () async {
      final notifications = await service(platform);
      dialog = () => Future.delayed(limit * 3, () => true);
      expect(
        await Future.wait([
          notifications.requestPermission(),
          notifications.requestPermission(),
        ]),
        [true, true],
      );
      expect(calls.where((call) => call == ask), hasLength(1));
      // Android's exact alarm screen is a separate question.
      expect(calls, isNot(contains('requestExactAlarmsPermission')));
    });

    test('${platform.name}: nothing is asked once it is allowed', () async {
      allowed = true;
      final notifications = await service(platform);
      expect(await notifications.requestPermission(), isFalse);
      expect(calls, isNot(contains(ask)));
    });
  }

  test('a platform that does not answer the check is given up', () async {
    final notifications = await service(TargetPlatform.macOS);
    messenger.setMockMethodCallHandler(
      _native,
      (_) => Completer<Object?>().future,
    );
    await expectLater(
      notifications.requestPermission(),
      throwsA(isA<TimeoutException>()),
    );
  });
}
