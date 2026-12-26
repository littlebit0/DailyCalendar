import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../settings/settings_repository.dart';
import 'lms_school.dart';

/// Never serialized into settings, events, diagnostics or Drive payloads.
class LmsLocalCredentials {
  const LmsLocalCredentials(
    this.username,
    this.password, {
    this.paused = false,
  });
  final String username;
  final String password;
  final bool paused;
  @override
  String toString() => 'LmsLocalCredentials(redacted)';
}

class LmsCredentialsStore {
  LmsCredentialsStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(storageNamespace: 'daily_lms_credentials'),
            iOptions: IOSOptions(
              synchronizable: false,
              accessibility: KeychainAccessibility.unlocked_this_device,
            ),
            mOptions: MacOsOptions(
              synchronizable: false,
              accessibility: KeychainAccessibility.unlocked_this_device,
            ),
          );
  final FlutterSecureStorage _storage;
  String _key(String owner, String school) =>
      'daily.lms.credentials.v1.${sha256.convert(utf8.encode('${owner.trim().toLowerCase()}\n$school'))}';
  Future<LmsLocalCredentials?> read(String owner, String school) async {
    final raw = await _storage.read(key: _key(owner, school));
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw);
      if (data is! Map ||
          data['username'] is! String ||
          data['password'] is! String ||
          (data['username'] as String).isEmpty ||
          (data['password'] as String).isEmpty) {
        return null;
      }
      return LmsLocalCredentials(
        data['username'],
        data['password'],
        paused: data['paused'] == true,
      );
    } on FormatException {
      return null;
    }
  }

  /// [clearUnreadable] is for a login the user asked to save: when Android lost
  /// the key under this store, its values can never be read again and would
  /// block every save, so they are cleared and the login is saved once more.
  /// Other failures clear nothing.
  Future<void> save(
    String owner,
    String school,
    LmsLocalCredentials value, {
    bool clearUnreadable = false,
  }) async {
    if (owner.trim().isEmpty ||
        LmsSchool.of(school) == null ||
        value.username.trim().isEmpty ||
        value.password.isEmpty) {
      throw ArgumentError('Invalid local LMS credential configuration');
    }
    Future<void> write() => _storage.write(
      key: _key(owner, school),
      value: jsonEncode({
        'username': value.username.trim(),
        'password': value.password,
        'paused': value.paused,
      }),
    );
    try {
      await write();
    } on Object catch (error) {
      if (!clearUnreadable ||
          !SettingsRepository.isSecureStorageKeyLost(error)) {
        rethrow;
      }
      await _storage.deleteAll();
      await write();
    }
  }

  Future<void> delete(String owner, String school) =>
      _storage.delete(key: _key(owner, school));

  /// Deletes the saved login of every account and school on this device.
  Future<void> deleteAll() async {
    final Map<String, String> stored;
    try {
      stored = await _storage.readAll();
    } on Object catch (error) {
      if (!SettingsRepository.isSecureStorageKeyLost(error)) rethrow;
      // Nothing can be read, but this store holds only these logins.
      await _storage.deleteAll();
      return;
    }
    for (final key in stored.keys.toList()) {
      if (key.startsWith('daily.lms.credentials.v1.')) {
        await _storage.delete(key: key);
      }
    }
  }
}
