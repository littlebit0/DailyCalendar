import 'package:daily/features/imogi/data/imogi_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// A disk whose writes fail while [fail] is set.
class _Disk extends InMemorySharedPreferencesStore {
  _Disk() : super.empty();
  Future<bool> Function()? fail;

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      fail?.call() ?? super.setValue(valueType, key, value);

  @override
  Future<bool> remove(String key) => fail?.call() ?? super.remove(key);
}

void main() {
  for (final (label, fail) in <(String, Future<bool> Function())>[
    ('false', () async => false),
    ('an error', () async => throw StateError('disk full')),
  ]) {
    test('a save that ends with $label leaves no unsaved item', () async {
      SharedPreferences.setMockInitialValues({});
      final disk = _Disk();
      SharedPreferencesStorePlatform.instance = disk;
      final preferences = await SharedPreferences.getInstance();
      final store = ImogiStore(preferences, deviceId: 'device-a');

      disk.fail = fail;
      await expectLater(store.add('첫 항목'), throwsStateError);
      expect(ImogiStore(preferences).items, isEmpty);

      disk.fail = null;
      await store.add('저장된 항목');
      disk.fail = fail;
      await expectLater(store.add('저장되지 않은 항목'), throwsStateError);
      await expectLater(store.clearLocal(), throwsStateError);

      expect(store.items.map((item) => item.title), ['저장된 항목']);
      final reopened = ImogiStore(preferences);
      expect(reopened.loadError, isNull);
      expect(reopened.items.map((item) => item.title), ['저장된 항목']);
    });
  }
}
