import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/auth/apple_sign_in_service.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/settings/settings_repository.dart';
import '../../../core/sync/google_drive_auth_service.dart';
import '../data/friends_api.dart';
import '../domain/sharing.dart';

export '../data/friends_api.dart' show FriendInvite;

/// Where the friend server runs. A build without it has no friend feature.
const _endpoint = String.fromEnvironment('DAILY_FRIENDS_ENDPOINT');

/// Null when this build has no friend server.
final friendsServiceProvider = Provider<FriendsService?>((ref) {
  if (_endpoint.isEmpty) return null;
  final service = FriendsService(
    api: FriendsApi(Uri.parse(_endpoint)),
    settings: ref.watch(settingsRepositoryProvider),
    googleAuth: ref.watch(googleDriveAuthServiceProvider),
    appleSignIn: ref.watch(appleSignInServiceProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

enum FriendSignIn { google, apple }

/// The stored session, and the Daily accounts known to open its profile.
class _Session {
  const _Session(this.token, this.accounts);

  /// Null once the server refused it. The record then still says that this
  /// device used the friend server, which a withdrawal has to know.
  final String? token;
  final Set<String> accounts;
}

/// The friend profile of the accounts linked to Daily.
///
/// The session belongs to the Daily accounts it was opened with. When none of
/// them is linked any more, it is dropped, whatever way they were unlinked.
class FriendsService {
  FriendsService({
    required FriendsApi api,
    required SettingsRepository settings,
    required GoogleDriveAuthService googleAuth,
    required AppleSignInService appleSignIn,
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _api = api,
       _settings = settings,
       _googleAuth = googleAuth,
       _appleSignIn = appleSignIn,
       _storage = storage;

  static const storageKey = 'daily.friends.session.v1';
  static const _usedKey = 'daily.friends.used.v1';
  static const _signOutTimeout = Duration(seconds: 3);

  final FriendsApi _api;
  final SettingsRepository _settings;
  final GoogleDriveAuthService _googleAuth;
  final AppleSignInService _appleSignIn;
  final FlutterSecureStorage _storage;

  /// Called when the session is gone, so that what friends share goes too.
  void Function()? onForgotten;

  /// Called when the user removed or blocked a friend, whose events go too.
  void Function(String uid)? onRemoved;

  /// The linked Daily accounts that can sign in here.
  Set<FriendSignIn> get available => {
    if (_accountKey(FriendSignIn.google) != null) FriendSignIn.google,
    // Apple's own sheet exists only on Apple devices.
    if (_accountKey(FriendSignIn.apple) != null &&
        _appleSignIn.isSupportedPlatform)
      FriendSignIn.apple,
  };

  /// The name friends see, from the linked account. Null when the account has
  /// none, as with Apple when the user did not share it.
  String? get accountName =>
      _nameOf(FriendSignIn.google) ?? _nameOf(FriendSignIn.apple);

  Future<bool> signedIn() async => (await _load())?.token != null;

  /// Null when the user cancelled.
  Future<FriendProfile?> signIn(FriendSignIn provider) async {
    final account = _accountKey(provider);
    final result = await _authenticate(provider, _api.signIn);
    if (account == null || result == null) return null;
    final (token, me) = result;
    // The user may have logged out of Daily while the browser was open.
    if (_accountKey(provider) != account) {
      await _tryRemoteSignOut(token);
      return null;
    }
    await _rememberUse(account);
    await _save(_Session(token, {account}));
    return _withAccountName(token, me);
  }

  /// Lets [provider] open the profile that is signed in now. Null when the
  /// user cancelled.
  Future<FriendProfile?> link(FriendSignIn provider) async {
    final account = _accountKey(provider);
    final me = await _authenticate(
      provider,
      (credential) => _call((token) => _api.linkIdentity(token, credential)),
    );
    if (account == null || me == null) return null;
    await _rememberUse(account);
    final session = await _load();
    if (session != null) {
      await _save(_Session(session.token, {...session.accounts, account}));
    }
    return me;
  }

  Future<(FriendProfile, FriendLists)> load() => _call((token) async {
    final results = await Future.wait<Object>([
      _api.me(token),
      _api.friends(token),
    ]);
    final me = await _withAccountName(token, results[0] as FriendProfile);
    return (me, results[1] as FriendLists);
  });

  Future<FriendProfile> setNickname(String nickname) =>
      _call((token) => _api.setNickname(token, nickname));
  Future<FriendProfile> renewCode() => _call(_api.renewCode);
  Future<(bool accepted, Person person)> request(String code) =>
      _call((token) => _api.request(token, code));
  Future<FriendInvite> createInvite() => _call(_api.createInvite);
  Future<Person> acceptInvite(String invite) =>
      _call((token) => _api.acceptInvite(token, invite));
  Future<void> accept(Person person) =>
      _call((token) => _api.accept(token, person.uid));
  Future<void> removeRequest(Person person) =>
      _call((token) => _api.removeRequest(token, person.uid));
  Future<void> removeFriend(Person person) async {
    await _call((token) => _api.removeFriend(token, person.uid));
    onRemoved?.call(person.uid);
  }

  Future<List<Person>> blocked() => _call(_api.blocked);
  Future<void> block(Person person) async {
    await _call((token) => _api.block(token, person.uid));
    onRemoved?.call(person.uid);
  }

  Future<void> unblock(Person person) =>
      _call((token) => _api.unblock(token, person.uid));

  Future<List<ShareGrant>> grants() => _call(_api.grants);
  Future<ShareGrant> saveGrant(ShareGrant grant, ShareSettings settings) =>
      _call((token) => _api.saveGrant(token, grant, settings));
  Future<UploadedShare> uploadedItems(String uid) =>
      _call((token) => _api.uploadedItems(token, uid));
  Future<int> upload(
    ShareGrant grant, {
    List<Map<String, Object?>> put = const [],
    List<Map<String, Object?>> remove = const [],
  }) => _call((token) => _api.upload(token, grant, put: put, remove: remove));

  Future<List<({Person person, String tag})>> received() =>
      _call(_api.received);
  Future<({String tag, List<Map<String, Object?>> items})> receivedItems(
    String uid,
  ) => _call((token) => _api.receivedItems(token, uid));

  /// Deletes the friend profile only; Daily itself stays.
  Future<void> deleteProfile() async {
    final session = await _load();
    await _call(_api.deleteAccount);
    // Another linked account may have a profile of its own.
    await _forgetUse(session?.accounts ?? const {});
    await _forget();
  }

  /// Ends the session of a logout from Daily. It never fails: the profile
  /// stays on the server, and a session that could not be ended expires.
  Future<void> signOut() async {
    try {
      final token = (await _load())?.token;
      await _forget();
      if (token != null) await _tryRemoteSignOut(token);
    } on Object {
      // The accounts it belongs to are deleted next, which drops it as well.
    }
  }

  /// Deletes the friend profile of the accounts that are being withdrawn.
  ///
  /// A device that has used the friend server must finish this, or what is
  /// there would stay without an owner. One that has not still looks for a
  /// profile made on another device, but a server that is down does not hold
  /// the withdrawal of someone who may never have used it.
  Future<void> deleteForWithdrawal() async {
    final session = await _load();
    final recorded = session?.accounts ?? const <String>{};
    if (session != null && !await _deleteWithSession(session.token)) {
      // Only an account that opened this profile finds it again.
      final owner = available
          .where((provider) => recorded.contains(_accountKey(provider)))
          .firstOrNull;
      // An Apple profile cannot be proved on a device without Apple sign-in;
      // stopping there would make the withdrawal impossible.
      if (owner != null) await _deleteWithSignIn(owner, prompt: true);
    }
    // A logout dropped the session, not the profile that was opened here.
    for (final provider in available) {
      final account = _accountKey(provider)!;
      if (recorded.contains(account)) continue;
      if (await _storage.read(key: '$_usedKey.$account') != null) {
        await _deleteWithSignIn(provider, prompt: true);
      } else if (provider == FriendSignIn.google) {
        // Google can answer without asking the user; Apple always shows a
        // sheet.
        try {
          await _deleteWithSignIn(provider, prompt: false);
        } on Object {
          // This device never used that profile, if there is one.
        }
      }
    }
    await _forgetUse(FriendSignIn.values.map(_accountKey).nonNulls);
    await _forget();
  }

  void dispose() => _api.close();

  Future<bool> _deleteWithSession(String? token) async {
    if (token == null) return false;
    try {
      await _api.deleteAccount(token);
      return true;
    } on FriendsException catch (error) {
      if (error.code == FriendsException.unauthorized) return false;
      rethrow;
    }
  }

  Future<void> _deleteWithSignIn(
    FriendSignIn provider, {
    required bool prompt,
  }) async {
    try {
      final result = await _authenticate(
        provider,
        (credential) => _api.signIn(credential, existingOnly: true),
        prompt: prompt,
      );
      if (result == null) {
        throw const FriendsException(FriendsException.unauthorized);
      }
      await _api.deleteAccount(result.$1);
    } on FriendsException catch (error) {
      if (error.code != FriendsException.accountNotFound) rethrow;
    }
  }

  /// Sends a fresh credential of [provider]. Null when the user cancelled.
  Future<T?> _authenticate<T>(
    FriendSignIn provider,
    Future<T> Function(Map<String, Object?> credential) request, {
    bool prompt = true,
  }) async {
    final credential = await _credential(provider, prompt: prompt);
    if (credential == null) return null;
    try {
      return await request(credential);
    } on FriendsException catch (error) {
      if (error.code == FriendsException.invalidCredential &&
          provider == FriendSignIn.google) {
        // The SDK would hand out the refused token again.
        await _googleAuth.discardRejectedToken({
          'Authorization': 'Bearer ${credential['accessToken']}',
        });
      }
      rethrow;
    }
  }

  Future<T> _call<T>(Future<T> Function(String token) request) async {
    final session = await _load();
    final token = session?.token;
    if (token == null) {
      throw const FriendsException(FriendsException.unauthorized);
    }
    try {
      return await request(token);
    } on FriendsException catch (error) {
      if (error.code == FriendsException.unauthorized) {
        // Only this token: a newer sign-in may have replaced it meanwhile.
        final latest = await _load();
        if (latest?.token == token) {
          await _save(_Session(null, latest!.accounts));
          onForgotten?.call();
        }
      }
      rethrow;
    }
  }

  Future<Map<String, Object?>?> _credential(
    FriendSignIn provider, {
    required bool prompt,
  }) async {
    switch (provider) {
      case FriendSignIn.google:
        final headers = await _googleAuth.linkedAccountHeaders(
          promptIfNecessary: prompt,
        );
        final value = headers?['Authorization'] ?? headers?['authorization'];
        if (value == null || !value.startsWith('Bearer ')) return null;
        return {'provider': 'google', 'accessToken': value.substring(7)};
      case FriendSignIn.apple:
        final random = Random.secure();
        final nonce = base64Url.encode(
          List.generate(32, (_) => random.nextInt(256)),
        );
        // Apple sees only the hash, so a token alone cannot be used again.
        final token = await _appleSignIn.identityToken(
          sha256.convert(utf8.encode(nonce)).toString(),
        );
        if (token == null) return null;
        return {'provider': 'apple', 'identityToken': token, 'nonce': nonce};
    }
  }

  String? _nameOf(FriendSignIn provider) {
    final account = _settings.dailyAccount();
    final name = switch (provider) {
      FriendSignIn.google => account?.googleAccount?.displayName,
      FriendSignIn.apple => account?.appleAccount?.displayName,
    }?.trim().replaceAll(RegExp(' +'), ' '); // As the server stores it.
    return name == null || name.isEmpty ? null : name;
  }

  Future<FriendProfile> _withAccountName(String token, FriendProfile me) async {
    final name = accountName;
    if (name == null || name == me.nickname) return me;
    try {
      return await _api.setNickname(token, name);
    } on FriendsException {
      // The page asks for a name when there is still none.
      return me;
    }
  }

  String? _accountKey(FriendSignIn provider) {
    final account = _settings.dailyAccount();
    final id = switch (provider) {
      FriendSignIn.google => account?.googleAccount?.email.trim().toLowerCase(),
      FriendSignIn.apple => account?.appleAccount?.userIdentifier,
    };
    return id == null || id.isEmpty ? null : '${provider.name}:$id';
  }

  Future<_Session?> _load() async {
    final raw = await _storage.read(key: storageKey);
    if (raw == null) return null;
    _Session? session;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      session = _Session(
        json['token'] as String?,
        (json['accounts']! as List).cast<String>().toSet(),
      );
    } on Object {
      // Nothing in it can be used; signing in again writes a new one.
    }
    final linked = FriendSignIn.values.map(_accountKey);
    if (session != null && linked.any(session.accounts.contains)) {
      return session;
    }
    await _forget();
    return null;
  }

  Future<void> _save(_Session session) => _storage.write(
    key: storageKey,
    value: jsonEncode({
      'token': session.token,
      'accounts': session.accounts.toList(),
    }),
  );

  /// Outlives a logout, so that a withdrawal after it still has to delete the
  /// profile, and shows the Apple sheet only to someone who has one.
  Future<void> _rememberUse(String account) =>
      _storage.write(key: '$_usedKey.$account', value: '1');

  Future<void> _forgetUse(Iterable<String> accounts) async {
    for (final account in accounts) {
      await _storage.delete(key: '$_usedKey.$account');
    }
  }

  Future<void> _forget() async {
    await _storage.delete(key: storageKey);
    onForgotten?.call();
  }

  Future<void> _tryRemoteSignOut(String token) async {
    try {
      await _api.signOut(token).timeout(_signOutTimeout);
    } on Object {
      // The server ends it after 90 unused days.
    }
  }
}
