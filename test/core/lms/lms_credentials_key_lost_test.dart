import 'package:daily/core/lms/lms_credentials_store.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Android's behaviour without its key: only deletions work, and only
/// [deleteAll] lets values be written again.
class _KeyLostStorage extends FlutterSecureStorage {
  final values = <String, String>{};
  String? failure;

  void _check() {
    if (failure != null) throw PlatformException(code: failure!);
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _check();
    return values[key];
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _check();
    return {...values};
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _check();
    values[key] = value!;
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values.remove(key);

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.clear();
    if (failure == SettingsRepository.secureStorageKeyLostCode) failure = null;
  }
}

void main() {
  const owner = 'student@example.com';
  const login = LmsLocalCredentials('student', 'fixture-password');
  late _KeyLostStorage storage;
  late LmsCredentialsStore store;

  setUp(() async {
    storage = _KeyLostStorage();
    store = LmsCredentialsStore(storage: storage);
    await store.save(owner, 'smu', login);
  });

  test('a login the user saves replaces the unreadable ones', () async {
    storage.failure = SettingsRepository.secureStorageKeyLostCode;
    await store.save(
      owner,
      'smu',
      const LmsLocalCredentials('student', 'new-password'),
      clearUnreadable: true,
    );
    expect((await store.read(owner, 'smu'))!.password, 'new-password');
  });

  test('a save the app makes itself clears nothing', () async {
    storage.failure = SettingsRepository.secureStorageKeyLostCode;
    await expectLater(
      store.save(owner, 'smu', login),
      throwsA(isA<PlatformException>()),
    );
    expect(storage.values, hasLength(1));
  });

  test('deleting every login finishes without the key', () async {
    storage.failure = SettingsRepository.secureStorageKeyLostCode;
    await store.deleteAll();
    expect(storage.values, isEmpty);
    await store.save(owner, 'smu', login);
    expect((await store.read(owner, 'smu'))!.username, 'student');
  });

  test('other storage errors clear nothing', () async {
    storage.failure = 'Exception encountered';
    await expectLater(
      store.save(owner, 'smu', login, clearUnreadable: true),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(store.deleteAll(), throwsA(isA<PlatformException>()));
    expect(storage.values, hasLength(1));
  });
}
