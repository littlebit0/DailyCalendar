import 'dart:async';

import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/settings_sync_document.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// #1506: the app is closed after any one of the writes of a settings save.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SettingsRepository> open(Map<String, Object> disk, {int? stop}) async {
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = _Store(disk, stop);
    return SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
  }

  AppSettings decode(Map<String, Object?> values, AppSettings base) =>
      base.copyWith(
        weekStartsOnMonday: values['weekStartsOnMonday'] as bool,
        use24HourTime: values['use24HourTime'] as bool,
        themeMode: AppThemeMode.values.byName(values['themeMode'] as String),
      );

  for (final changedBefore in [true, false]) {
    test('what is shown after the restart stays and is sent '
        '(changed before: $changedBefore)', () async {
      final start = <String, Object>{'flutter.deviceId': 'this'};
      final first = await open(start);
      // The value the other device still has for both settings.
      final old = first.load();
      if (changedBefore) {
        await first.save(
          old.copyWith(
            weekStartsOnMonday: !old.weekStartsOnMonday,
            use24HourTime: !old.use24HourTime,
          ),
        );
        await first.save(old);
      }
      await first.acknowledgeSettingsSyncDocument(first.settingsSyncDocument());

      var finished = false;
      for (var stop = 0; !finished; stop++) {
        final disk = Map.of(start);
        final running = await open(disk, stop: stop);
        final before = running.load();
        final save = running.save(
          before.copyWith(
            weekStartsOnMonday: !before.weekStartsOnMonday,
            use24HourTime: !before.use24HourTime,
          ),
        );
        finished = await Future.any([
          save.then((_) => true),
          Future.delayed(const Duration(milliseconds: 50), () => false),
        ]);

        final restarted = await open(disk);
        await restarted.recoverInterruptedSettingsChange();
        final shown = restarted.load();
        final document = restarted.settingsSyncDocument();
        final changed =
            shown.weekStartsOnMonday != before.weekStartsOnMonday ||
            shown.use24HourTime != before.use24HourTime;
        expect(
          restarted.hasPendingSettingsSync || !changed,
          isTrue,
          reason: 'stopped after write $stop',
        );
        // The theme was not touched here: another device's value must win.
        expect(document.fields.keys, isNot(contains('themeMode')));

        final remote = const SettingsSyncDocument().recordChanges(
          before: {
            for (final key in syncSettingsValues(before).keys) key: null,
          },
          after: syncSettingsValues(before.copyWith(themeMode: _other(before))),
          changedAt: DateTime.now().subtract(const Duration(days: 1)),
          deviceId: 'other',
        );
        await restarted.mergeSettingsSyncDocument(remote, decode);
        final merged = restarted.load();
        final reason = 'stopped after write $stop';
        expect(
          (merged.weekStartsOnMonday, merged.use24HourTime),
          (shown.weekStartsOnMonday, shown.use24HourTime),
          reason: reason,
        );
        expect(merged.themeMode, _other(before), reason: reason);
        final sent = restarted.settingsSyncDocument().values(const {});
        if (changed) {
          expect(
            (sent['weekStartsOnMonday'], sent['use24HourTime']),
            (shown.weekStartsOnMonday, shown.use24HourTime),
            reason: reason,
          );
        }
        expect(stop, lessThan(30));
      }
    });
  }

  test('a recovery whose write failed is done in full the next time', () async {
    final disk = <String, Object>{'flutter.deviceId': 'this'};
    final running = await open(disk);
    final before = running.load();
    await running.acknowledgeSettingsSyncDocument(
      running.settingsSyncDocument(),
    );
    final base = Map.of(disk);
    var recovered = 0;
    for (var stop = 1; stop < 30; stop++) {
      final left = Map.of(base);
      unawaited(
        (await open(
          left,
          stop: stop,
        )).save(before.copyWith(use24HourTime: !before.use24HourTime)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      if (!left.containsKey('flutter.settingsChangeInProgress.v1')) continue;

      final restarted = await open(left);
      if (restarted.load().use24HourTime == before.use24HourTime) continue;
      final store = SharedPreferencesStorePlatform.instance as _Store;
      store.failing = 'flutter.settingsSyncPending';
      try {
        await restarted.recoverInterruptedSettingsChange();
        continue; // This stop had stored the flag already.
      } on StateError {
        recovered++;
      }
      store.failing = null;
      await restarted.recoverInterruptedSettingsChange();
      expect((await open(left)).hasPendingSettingsSync, isTrue);
    }
    expect(recovered, greaterThan(0));
  });

  test('a damaged record is dropped and settings can still be saved', () async {
    final disk = <String, Object>{
      'flutter.settingsChangeInProgress.v1': '{"before":',
    };
    final repository = await open(disk);
    await repository.recoverInterruptedSettingsChange();
    expect(repository.hasPendingSettingsSync, isFalse);
    expect(disk, isNot(contains('flutter.settingsChangeInProgress.v1')));
    await repository.save(
      repository.load().copyWith(themeMode: AppThemeMode.dark),
    );
    expect(repository.load().themeMode, AppThemeMode.dark);
    expect(disk, isNot(contains('flutter.settingsChangeInProgress.v1')));
  });
}

AppThemeMode _other(AppSettings settings) =>
    settings.themeMode == AppThemeMode.dark
    ? AppThemeMode.light
    : AppThemeMode.dark;

/// Stops for good, like a closed app, once [stop] writes are on disk.
class _Store extends SharedPreferencesStorePlatform {
  _Store(this.disk, this.stop);
  final Map<String, Object> disk;
  final int? stop;
  int _writes = 0;

  /// A key whose writes report failure.
  String? failing;

  Future<bool> _write(void Function() write) {
    if (stop != null && _writes >= stop!) return Completer<bool>().future;
    _writes++;
    write();
    return Future.value(true);
  }

  @override
  Future<Map<String, Object>> getAll() async => Map.of(disk);
  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      key == failing ? Future.value(false) : _write(() => disk[key] = value);
  @override
  Future<bool> remove(String key) => _write(() => disk.remove(key));
  @override
  Future<bool> clear() => _write(disk.clear);
}
