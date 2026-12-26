import 'dart:async';

import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_controller.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// #1554: a login waits for every deletion that still runs, also for the one a
/// cancelled login or the app start left behind. A later end of that deletion
/// would take the new account's school login with it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SettingsRepository settings;
  late _Lms lms;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'deviceSecretCleanupPending.v1': true,
    });
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    lms = _Lms();
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        lmsControllerProvider.overrideWith((_) => lms),
        databaseProvider.overrideWithValue(database),
      ],
    );
    addTearDown(container.dispose);
  });

  for (final startedBy in ['a cancelled login', 'the app start']) {
    test('a login waits for the deletion $startedBy left running', () async {
      final first = startedBy == 'the app start'
          ? clearDeviceSecretsAndLogs(
              settings,
              lms,
              container.read(databaseProvider).databaseFile,
            )
          : clearLeftoverDeviceSecrets(container);
      await pumpEventQueue();
      expect(lms.running, hasLength(1));

      var ready = false;
      final second = clearLeftoverDeviceSecrets(container)
        ..then((_) => ready = true);
      await pumpEventQueue();
      expect(lms.running, hasLength(1), reason: 'no second deletion beside it');
      expect(ready, isFalse);

      lms.running.first.complete();
      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(lms.running, hasLength(1), reason: 'nothing was left to delete');
    });
  }

  test('a deletion that failed is tried again by the waiting login', () async {
    final first = clearLeftoverDeviceSecrets(container);
    final second = clearLeftoverDeviceSecrets(container);
    await pumpEventQueue();
    lms.running.single.completeError(StateError('keystore unavailable'));
    expect(await first, isFalse);
    await pumpEventQueue();
    expect(lms.running, hasLength(2));
    lms.running.last.complete();
    expect(await second, isTrue);
    expect(settings.deviceSecretCleanupPending, isFalse);
  });
}

class _Lms extends Fake implements LmsController {
  final running = <Completer<void>>[];

  @override
  Future<void> forgetLocalSecrets() =>
      (running..add(Completer<void>())).last.future;

  @override
  void addListener(void Function() listener) {}

  @override
  void removeListener(void Function() listener) {}

  @override
  void dispose() {}
}
