import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/settings_sync_document.dart';
import 'package:daily/features/timetable/data/timetable_store.dart';
import 'package:daily/features/timetable/domain/timetable.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reset removes every persisted appearance setting', () async {
    SharedPreferences.setMockInitialValues({
      'themeMode': AppThemeMode.dark.name,
      'monthNavigationMode': MonthNavigationMode.vertical.name,
      'language': AppLanguage.korean.name,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = SettingsRepository(preferences: preferences);

    await repository.resetAll();

    final restored = repository.load();
    expect(restored.themeMode, AppThemeMode.system);
    expect(restored.monthNavigationMode, MonthNavigationMode.horizontal);
    expect(restored.language, AppLanguage.system);
    expect(preferences.getString('themeMode'), isNull);
    expect(preferences.getString('monthNavigationMode'), isNull);
    expect(preferences.getString('language'), isNull);
  });

  test('a queued local save wins over an older downloaded change', () async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    final preferences = await SharedPreferences.getInstance();
    final repository = SettingsRepository(preferences: preferences);
    final baseline = repository.load();

    final localSave = repository.save(
      baseline.copyWith(themeMode: AppThemeMode.dark),
      changedFrom: baseline,
    );
    final merge = repository.mergeSettingsSyncDocument(
      _remote({'themeMode': 'light', 'weekStartsOnMonday': true}),
      _decode,
    );

    await localSave;
    expect(await merge, isTrue);
    expect(repository.load().themeMode, AppThemeMode.dark);
    // Only the setting this device changed later is kept.
    expect(repository.load().weekStartsOnMonday, isTrue);
    expect(repository.settingsSyncRevision, 1);
    expect(repository.hasPendingSettingsSync, isTrue);
  });

  test(
    'account reset clears timetable cache without a cloud deletion',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = SettingsRepository(preferences: preferences);
      final store = repository.timetableStore;
      await store.save(
        TimetableClass(
          id: 'account-course',
          title: '자료구조',
          academicYear: store.activeYear,
          semester: store.activeSemester,
          meetings: const [
            ClassMeeting(id: 'm', weekday: 1, startMinute: 540, endMinute: 600),
          ],
        ),
      );
      await store.renameTerm(store.activeYear, store.activeSemester, '이번 학기');
      await store.acknowledgeSyncDocument(store.syncDocument());
      var localChanges = 0;
      store.localRevisionNotifier.addListener(() => localChanges++);

      await repository.resetAll();

      expect(store.classes, isEmpty);
      expect(store.activeName, isNull);
      expect(store.hasPendingSync, isFalse);
      expect(store.syncDocument().isEmpty, isTrue);
      expect(preferences.getString(TimetableStore.storageKey), isNull);
      expect(localChanges, 0);
    },
  );

  test('a download of an ended session is not applied after a reset', () async {
    SharedPreferences.setMockInitialValues({'themeMode': 'dark'});
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = SettingsRepository(preferences: preferences);
    final generation = repository.settingsMutationGeneration;

    final reset = repository.resetAll();
    final merge = expectLater(
      repository.mergeSettingsSyncDocument(
        _remote({'themeMode': 'dark'}),
        _decode,
        validateSession: () {
          if (repository.settingsMutationGeneration != generation) {
            throw StateError('session ended');
          }
        },
      ),
      throwsStateError,
    );

    await reset;
    await merge;
    expect(repository.load().themeMode, AppThemeMode.system);
  });

  test('a downloaded change keeps sync metadata unchanged', () async {
    SharedPreferences.setMockInitialValues({
      'settingsSyncRevision': 7,
      'language': AppLanguage.korean.name,
    });
    final preferences = await SharedPreferences.getInstance();
    final repository = SettingsRepository(preferences: preferences);

    final changed = await repository.mergeSettingsSyncDocument(
      _remote({'weekStartsOnMonday': true}),
      _decode,
    );

    expect(changed, isTrue);
    expect(repository.load().weekStartsOnMonday, isTrue);
    expect(repository.load().language, AppLanguage.korean);
    expect(repository.settingsSyncRevision, 7);
    expect(repository.hasPendingSettingsSync, isFalse);
  });
}

/// Settings another device changed long ago.
SettingsSyncDocument _remote(Map<String, Object?> values) =>
    const SettingsSyncDocument().recordChanges(
      before: const {},
      after: values,
      changedAt: DateTime.utc(2026),
      deviceId: 'other',
    );

AppSettings _decode(Map<String, Object?> values, AppSettings current) =>
    current.copyWith(
      themeMode: AppThemeMode.values.byName(values['themeMode']! as String),
      weekStartsOnMonday: values['weekStartsOnMonday']! as bool,
    );
