import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

class GoogleDriveAccount {
  const GoogleDriveAccount({required this.email, this.displayName});

  final String email;
  final String? displayName;
}

/// The browser login address, the same rule on iPhone and desktop. iPhone
/// shares the browser's Google login, so a caller that lets the user choose
/// an account must ask Google for the account list (#1432).
@visibleForTesting
Uri googleAuthorizationUri({
  required String clientId,
  required String redirectUri,
  required List<String> scopes,
  required String challenge,
  required String state,
  required bool forceAccountSelection,
}) => Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
  'client_id': clientId,
  'redirect_uri': redirectUri,
  'response_type': 'code',
  'scope': scopes.join(' '),
  'access_type': 'offline',
  'include_granted_scopes': 'true',
  'prompt': forceAccountSelection ? 'select_account consent' : 'consent',
  'code_challenge': challenge,
  'code_challenge_method': 'S256',
  'state': state,
});

class GoogleDriveAuthService {
  GoogleDriveAuthService({
    FlutterSecureStorage? secureStorage,
    http.Client? httpClient,
    String? Function()? linkedGoogleEmail,
    @visibleForTesting bool? useDesktopOAuth,
    @visibleForTesting
    Future<({String code, String redirectUri, String codeVerifier})> Function()?
    desktopAuthorizationCode,
    @visibleForTesting Future<void> Function(Uri)? openBrowser,
    @visibleForTesting bool? useAndroidAuthorizationRecovery,
    @visibleForTesting Duration? mobileUserApprovalTimeout,
    @visibleForTesting Duration? mobileBackgroundSettleTimeout,
  }) : _secureStorage = secureStorage ?? const FlutterSecureStorage(),
       _httpClient = httpClient ?? http.Client(),
       _linkedGoogleEmail = linkedGoogleEmail,
       _desktopOAuthOverride = useDesktopOAuth,
       _desktopAuthorizationCode = desktopAuthorizationCode,
       _openBrowserOverride = openBrowser,
       _androidAuthorizationRecoveryOverride = useAndroidAuthorizationRecovery,
       _mobileUserApprovalTimeoutOverride = mobileUserApprovalTimeout,
       _mobileBackgroundSettleTimeout =
           mobileBackgroundSettleTimeout ?? const Duration(seconds: 10);

  static const driveAppDataScope =
      'https://www.googleapis.com/auth/drive.appdata';
  static const calendarReadonlyScope =
      'https://www.googleapis.com/auth/calendar.readonly';
  static const scopes = <String>[driveAppDataScope];
  static const _desktopScopes = <String>[
    'openid',
    'email',
    'profile',
    driveAppDataScope,
  ];
  static const _serverClientId = String.fromEnvironment(
    'GOOGLE_SIGN_IN_SERVER_CLIENT_ID',
    defaultValue:
        '234127810480-uvesp3703ktqon6oj90abhjc62k9g6me.apps.googleusercontent.com',
  );
  static const _iosServerClientId = String.fromEnvironment(
    'GOOGLE_IOS_SERVER_CLIENT_ID',
  );
  static const _appleClientId = String.fromEnvironment(
    'GOOGLE_APPLE_CLIENT_ID',
  );
  static const _iosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
    defaultValue:
        '234127810480-l6i9pnoq4hpg6as12n7g1q5h0cak39oa.apps.googleusercontent.com',
  );
  static const _macosClientId = String.fromEnvironment(
    'GOOGLE_MACOS_CLIENT_ID',
    defaultValue:
        '424765276744-rjfs830agtj0i0mrrlc1pci4sbh1ifpq.apps.googleusercontent.com',
  );
  static const _macosAuthMode = String.fromEnvironment(
    'GOOGLE_MACOS_AUTH_MODE',
  );
  static const _desktopClientId = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_ID',
  );
  static const _defaultDesktopClientId =
      '234127810480-caigb6e78fj43lv268t78sam64c3aivb.apps.googleusercontent.com';
  // Not a confidential value: Google treats desktop apps as public clients and
  // the shipped binary exposes it. The Desktop client still rejects token
  // requests without it (#870), so builds inject it; PKCE (S256) and the
  // loopback redirect check protect the flow, not this value.
  static const _desktopClientSecret = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_SECRET',
  );
  static const _storagePrefix = 'daily.google_drive.';
  static const _sessionKey = '${_storagePrefix}session.v1';
  static const _accessTokenKey = '${_storagePrefix}access_token';
  static const _refreshTokenKey = '${_storagePrefix}refresh_token';
  static const _expiresAtKey = '${_storagePrefix}expires_at';
  static const _emailKey = '${_storagePrefix}email';
  static const _displayNameKey = '${_storagePrefix}display_name';
  static const _mobileUserApprovalTimeout = Duration(minutes: 2);
  static const _mobileSilentAuthorizationTimeout = Duration(seconds: 10);
  static const _mobileLightweightAuthTimeout = Duration(seconds: 10);
  static const _mobileAccountClearTimeout = Duration(seconds: 2);
  static const _mobileSignOutTimeout = Duration(seconds: 3);
  static const _desktopUserApprovalTimeout = Duration(minutes: 2);
  static const _desktopNetworkTimeout = Duration(seconds: 10);
  static const _revokeTimeout = Duration(seconds: 10);
  static const _iosOAuthChannel = MethodChannel('daily/google_oauth');

  final FlutterSecureStorage _secureStorage;
  final http.Client _httpClient;
  final String? Function()? _linkedGoogleEmail;
  final bool? _desktopOAuthOverride;
  final bool? _androidAuthorizationRecoveryOverride;
  final Duration? _mobileUserApprovalTimeoutOverride;

  /// How long account selection waits for background Credential Manager work
  /// (credential clear, silent authorization) before opening the chooser.
  final Duration _mobileBackgroundSettleTimeout;
  String? _defaultAuthorizationAccountId;
  final _accountController = StreamController<GoogleDriveAccount?>.broadcast();
  Future<void>? _initializeFuture;
  GoogleSignInAccount? _currentUser;
  GoogleDriveAccount? _restoredAndroidAccount;
  String? _restoredAndroidSubject;
  var _mobileSessionGeneration = 0;
  var _mobileSignOutGeneration = 0;
  var _androidAuthenticationEventsPending = 0;
  var _androidCredentialClearEventsPending = 0;
  final _pendingAndroidNativeOperations = <Future<void>>{};

  /// The subset of [_pendingAndroidNativeOperations] that can show Google UI
  /// (account chooser or consent). Only these make a new login wait for the user.
  final _pendingAndroidInteractiveOperations = <Future<void>>{};
  var _androidRestorationBlocked = false;
  var _reconnectRequired = false;

  /// Whether the latest authorization request failed because Google no longer
  /// accepts the saved connection, as opposed to a network problem, an outage
  /// or a login that is still open.
  bool get reconnectRequired => _reconnectRequired;
  final Future<({String code, String redirectUri, String codeVerifier})>
  Function()?
  _desktopAuthorizationCode;
  final Future<void> Function(Uri)? _openBrowserOverride;
  var _desktopGeneration = 0;
  int? _desktopSignInGeneration;
  var _desktopRestoreBlocked = false;
  Future<void> _desktopStorageTail = Future<void>.value();
  Future<void>? _desktopRefresh;
  int? _desktopRefreshGeneration;
  GoogleDriveAccount? _desktopAccount;
  _DesktopTokens? _desktopTokens;
  ({String email, Map<String, String> headers})? _unsavedLogin;
  Completer<void>? _desktopSignInCancelCompleter;
  Future<void>? _mobileSignInOperation;
  var _isAvailable = true;
  var _usesDesktopOAuth = false;

  Stream<GoogleDriveAccount?> get accountChanges => _accountController.stream;

  GoogleDriveAccount? get currentAccount => _usesDesktopOAuth
      ? _desktopAccount
      : _toDriveAccount(_currentUser) ?? _restoredAndroidAccount;

  /// A calendar login with an account other than the linked one (#1428,
  /// #1429). It stays in memory for the current import, is never saved and
  /// never becomes the Drive session.
  ({String email, Map<String, String> headers})? get unsavedLogin =>
      _unsavedLogin;

  void clearUnsavedLogin() => _unsavedLogin = null;

  bool get _usesAndroidAuthorization =>
      _androidAuthorizationRecoveryOverride ?? Platform.isAndroid;

  bool get isAvailable => _isAvailable;

  bool get canCancelPendingSignInOnResume =>
      _usesDesktopOAuth && !Platform.isIOS;

  String get _configuredOAuthClientId =>
      Platform.isIOS ? _configuredAppleClientId : _configuredDesktopClientId;

  String get _configuredOAuthClientSecret =>
      Platform.isIOS ? '' : _configuredDesktopClientSecret;

  String get _configuredIosRedirectScheme {
    final clientId = _configuredAppleClientId;
    const suffix = '.apps.googleusercontent.com';
    if (clientId.endsWith(suffix)) {
      return 'com.googleusercontent.apps.${clientId.substring(0, clientId.length - suffix.length)}';
    }
    return '';
  }

  String get _configuredDesktopClientId {
    final fromBuild = _desktopClientId.trim();
    if (fromBuild.isNotEmpty) {
      return fromBuild;
    }
    final fromEnvironment =
        Platform.environment['GOOGLE_DESKTOP_CLIENT_ID']?.trim() ?? '';
    if (fromEnvironment.isNotEmpty) {
      return fromEnvironment;
    }
    final fromConfig = _desktopOAuthConfigValue('client_id');
    if (fromConfig.isNotEmpty) {
      return fromConfig;
    }
    return _defaultDesktopClientId;
  }

  String get _configuredDesktopClientSecret {
    final fromBuild = _desktopClientSecret.trim();
    if (fromBuild.isNotEmpty) {
      return fromBuild;
    }
    final fromEnvironment =
        Platform.environment['GOOGLE_DESKTOP_CLIENT_SECRET']?.trim() ?? '';
    if (fromEnvironment.isNotEmpty) {
      return fromEnvironment;
    }
    return _desktopOAuthConfigValue('client_secret');
  }

  String get _configuredDesktopRedirectHost {
    for (final uri in _desktopOAuthConfigUriListValue('redirect_uris')) {
      final parsed = Uri.tryParse(uri);
      if (parsed == null || parsed.scheme != 'http') {
        continue;
      }
      final host = parsed.host.toLowerCase();
      if (host == 'localhost' ||
          host == '127.0.0.1' ||
          host == '[::1]' ||
          host == '::1') {
        return host == '[::1]' ? '::1' : host;
      }
    }
    return '127.0.0.1';
  }

  String _desktopOAuthConfigValue(String key) {
    for (final file in _desktopOAuthConfigFiles()) {
      try {
        if (!file.existsSync()) {
          continue;
        }
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is! Map<String, dynamic>) {
          continue;
        }
        final value = _oauthJsonValue(decoded, key);
        if (value.isNotEmpty) {
          return value;
        }
      } on FormatException {
        continue;
      } on FileSystemException {
        continue;
      }
    }
    return '';
  }

  Iterable<File> _desktopOAuthConfigFiles() sync* {
    final override = Platform.environment['GOOGLE_DESKTOP_OAUTH_CONFIG']
        ?.trim();
    if (override != null && override.isNotEmpty) {
      yield File(override);
    }

    if (Platform.isMacOS) {
      final home = Platform.environment['HOME']?.trim();
      if (home != null && home.isNotEmpty) {
        yield File(
          '$home${Platform.pathSeparator}Library'
          '${Platform.pathSeparator}Application Support'
          '${Platform.pathSeparator}Daily'
          '${Platform.pathSeparator}google_desktop_oauth.json',
        );
        yield File(
          '$home${Platform.pathSeparator}Library'
          '${Platform.pathSeparator}Application Support'
          '${Platform.pathSeparator}com.littlebit0.daily'
          '${Platform.pathSeparator}google_desktop_oauth.json',
        );
      }
      return;
    }

    if (Platform.isWindows) {
      for (final root in <String?>[
        Platform.environment['APPDATA'],
        Platform.environment['LOCALAPPDATA'],
      ]) {
        final normalizedRoot = root?.trim();
        if (normalizedRoot == null || normalizedRoot.isEmpty) {
          continue;
        }
        yield File(
          '$normalizedRoot${Platform.pathSeparator}Daily'
          '${Platform.pathSeparator}google_desktop_oauth.json',
        );
      }
    }
    if (Platform.isLinux) {
      final configHome = Platform.environment['XDG_CONFIG_HOME']?.trim();
      final home = Platform.environment['HOME']?.trim();
      final root = configHome != null && configHome.startsWith('/')
          ? configHome
          : home == null
          ? null
          : '$home/.config';
      if (root != null) {
        yield File('$root/Daily/google_desktop_oauth.json');
      }
    }
  }

  Iterable<String> _desktopOAuthConfigUriListValue(String key) sync* {
    for (final file in _desktopOAuthConfigFiles()) {
      try {
        if (!file.existsSync()) {
          continue;
        }
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is! Map<String, dynamic>) {
          continue;
        }
        yield* _oauthJsonStringListValue(decoded, key);
      } on FormatException {
        continue;
      } on FileSystemException {
        continue;
      }
    }
  }

  String _oauthJsonValue(Map<String, dynamic> json, String key) {
    final direct = json[key];
    if (direct is String && direct.trim().isNotEmpty) {
      return direct.trim();
    }
    for (final sectionName in const ['installed', 'web']) {
      final section = json[sectionName];
      if (section is! Map<String, dynamic>) {
        continue;
      }
      final nested = section[key];
      if (nested is String && nested.trim().isNotEmpty) {
        return nested.trim();
      }
    }
    return '';
  }

  Iterable<String> _oauthJsonStringListValue(
    Map<String, dynamic> json,
    String key,
  ) sync* {
    final direct = json[key];
    if (direct is List) {
      for (final item in direct) {
        if (item is String && item.trim().isNotEmpty) {
          yield item.trim();
        }
      }
    }
    for (final sectionName in const ['installed', 'web']) {
      final section = json[sectionName];
      if (section is! Map<String, dynamic>) {
        continue;
      }
      final nested = section[key];
      if (nested is List) {
        for (final item in nested) {
          if (item is String && item.trim().isNotEmpty) {
            yield item.trim();
          }
        }
      }
    }
  }

  String get _configuredAppleClientId {
    final platformSpecific = Platform.isIOS
        ? _iosClientId.trim()
        : Platform.isMacOS
        ? _macosClientId.trim()
        : '';
    if (platformSpecific.isNotEmpty) {
      return platformSpecific;
    }
    final environmentSpecific =
        Platform
            .environment[Platform.isIOS
                ? 'GOOGLE_IOS_CLIENT_ID'
                : 'GOOGLE_MACOS_CLIENT_ID']
            ?.trim() ??
        '';
    if (environmentSpecific.isNotEmpty) {
      return environmentSpecific;
    }
    final shared = _appleClientId.trim();
    if (shared.isNotEmpty) {
      return shared;
    }
    return Platform.environment['GOOGLE_APPLE_CLIENT_ID']?.trim() ?? '';
  }

  String get _configuredGoogleSignInServerClientId {
    if (Platform.isIOS) {
      final iosSpecific = _iosServerClientId.trim();
      if (iosSpecific.isNotEmpty) {
        return iosSpecific;
      }
      return Platform.environment['GOOGLE_IOS_SERVER_CLIENT_ID']?.trim() ?? '';
    }
    return _serverClientId.trim();
  }

  bool get _shouldUseMacosDesktopOAuth {
    if (!Platform.isMacOS) {
      return false;
    }
    final mode = _macosAuthMode.trim().toLowerCase();
    final environmentMode =
        Platform.environment['GOOGLE_MACOS_AUTH_MODE']?.trim().toLowerCase() ??
        '';
    if (mode == 'native' || environmentMode == 'native') {
      return false;
    }
    return true;
  }

  Future<void> initialize() {
    return _initializeFuture ??= _initialize();
  }

  Future<GoogleDriveAccount?> signIn({
    bool forceAccountSelection = false,
  }) async {
    final initialization = initialize();
    if (_usesDesktopOAuth) {
      try {
        return await _signInWithDesktopOAuth(
          forceAccountSelection: forceAccountSelection,
        );
      } on PlatformException catch (error) {
        if (error.code == 'canceled') return null;
        throw GoogleDriveAuthException(_platformAuthMessage(error));
      } on TimeoutException {
        throw const GoogleDriveAuthException(
          'Google Drive 연결이 너무 오래 걸렸어요. 브라우저 창을 닫고 다시 시도해 주세요.',
        );
      }
    }
    await initialization;
    if (!_isAvailable) {
      throw UnsupportedError('이 기기에서는 Google Drive 연결을 지원하지 않아요.');
    }
    if (!GoogleSignIn.instance.supportsAuthenticate()) {
      throw UnsupportedError('이 기기에서는 Google Drive 연결을 지원하지 않아요.');
    }

    if (_usesAndroidAuthorization) {
      return _signInAndroid(forceAccountSelection: forceAccountSelection);
    }

    return _runSerializedMobileSignIn(() async {
      _mobileSessionGeneration++;
      _restoredAndroidAccount = null;
      _restoredAndroidSubject = null;
      try {
        if (forceAccountSelection &&
            (_currentUser != null || _usesAndroidAuthorization)) {
          _androidRestorationBlocked = true;
          await _clearMobileAccountForSelection();
          _setCurrentUser(null);
        }

        final existing = _currentUser;
        if (existing != null) {
          return _toDriveAccount(existing);
        }

        final user = await GoogleSignIn.instance
            .authenticate(scopeHint: scopes)
            .timeout(_mobileUserApprovalTimeout);
        _setCurrentUser(user);
        _androidRestorationBlocked = false;
        return _toDriveAccount(user);
      } on GoogleSignInException catch (error) {
        _setCurrentUser(null);
        throw GoogleDriveAuthException(_googleSignInMessage(error));
      } on PlatformException catch (error) {
        _setCurrentUser(null);
        throw GoogleDriveAuthException(_platformAuthMessage(error));
      } on TimeoutException {
        _setCurrentUser(null);
        throw const GoogleDriveAuthException(
          'Google Drive 연결이 끝나지 않았어요. 연결 창을 닫았다면 연결 버튼을 다시 눌러 주세요.',
        );
      }
    });
  }

  /// Asks the user to sign in again only to prove who they are (#968): the
  /// app lock compares the result with the linked account. On desktop the
  /// saved Drive session is neither cleared nor replaced, so cancelling or
  /// choosing another account keeps the existing connection. Mobile Google
  /// sign-in has one SDK session, so it uses the normal account selection.
  Future<GoogleDriveAccount?> verifyAccount() async {
    await initialize();
    if (!_usesDesktopOAuth) return signIn(forceAccountSelection: true);
    if (_configuredOAuthClientId.isEmpty) {
      throw UnsupportedError(
        'Google Drive 연결 설정이 아직 준비되지 않았어요. 앱을 업데이트한 뒤 다시 시도해 주세요.',
      );
    }
    try {
      final codeResponse = await _requestDesktopAuthorizationCode(const [
        'openid',
        'email',
      ], forceAccountSelection: true);
      final tokens = await _exchangeAuthorizationCode(codeResponse);
      return await _fetchDesktopAccount(tokens.accessToken);
    } on PlatformException catch (error) {
      if (error.code == 'canceled') return null;
      throw GoogleDriveAuthException(_platformAuthMessage(error));
    } on TimeoutException {
      throw const GoogleDriveAuthException(
        'Google 계정 확인이 너무 오래 걸렸어요. 다시 시도해 주세요.',
      );
    }
  }

  /// Connects a chosen account only after its Drive consent has succeeded.
  /// On Android, cancellation returns null without replacing the prior account.
  Future<GoogleDriveAccount?> connectToDrive() async {
    await initialize();
    if (_usesAndroidAuthorization && !_usesDesktopOAuth) {
      return _signInAndroid(forceAccountSelection: true, authorizeDrive: true);
    }
    final account = await signIn(forceAccountSelection: true);
    if (account == null) return null;
    if (await authorizationHeaders(promptIfNecessary: true) == null) {
      throw const GoogleDriveAuthException(
        'Google Drive 권한 승인이 끝나지 않았어요. 다시 연결해 주세요.',
      );
    }
    return account;
  }

  Future<GoogleDriveAccount?> _signInAndroid({
    required bool forceAccountSelection,
    bool authorizeDrive = false,
  }) {
    final signOutGeneration = _mobileSignOutGeneration;
    return _runSerializedMobileSignIn(() async {
      // Requests queued before an explicit logout must not reopen login later.
      if (signOutGeneration != _mobileSignOutGeneration) return null;
      var generation = _mobileSessionGeneration;
      bool isCurrent() => generation == _mobileSessionGeneration;
      try {
        if (!_isAvailable || !GoogleSignIn.instance.supportsAuthenticate()) {
          throw UnsupportedError('이 기기에서는 Google Drive 연결을 지원하지 않아요.');
        }
        if (_pendingAndroidInteractiveOperations.isNotEmpty) {
          throw const GoogleDriveAuthException(
            'Google 로그인 창이 아직 열려 있어요. 창을 닫고 다시 시도해 주세요.',
          );
        }
        await _settleAndroidBackgroundOperations();
        // A logout during that wait invalidates this request; re-owning the
        // generation below would otherwise make it look current again.
        if (!isCurrent()) return null;
        if (!forceAccountSelection && _currentUser != null) {
          return currentAccount;
        }
        generation = ++_mobileSessionGeneration;
        // clearCredentialState resets Credential Manager selection, not Drive
        // grants. Keep the app's previous identity until this transaction commits;
        // API requests still have to obtain and verify authorization separately.
        if (currentAccount == null) _androidRestorationBlocked = true;
        if (forceAccountSelection) {
          await _clearMobileAccountForSelection();
          if (!isCurrent()) return null;
          // Clearing Credential Manager state often outlasts the clear timeout
          // while Play services starts. It shows no UI, so let it finish rather
          // than refusing to open the account chooser.
          await _settleAndroidBackgroundOperations();
          if (!isCurrent()) return null;
        }
        final user = await _awaitAndroidNativeOperation(
          () => GoogleSignIn.instance.authenticate(scopeHint: scopes),
          authentication: true,
        );
        if (!isCurrent()) return null;
        if (authorizeDrive) {
          final headers = await _awaitAndroidNativeOperation(
            () => _mobileAuthorizationHeaders(
              user,
              {...scopes, 'openid', 'email'}.toList(),
              promptIfNecessary: true,
              connectionGeneration: generation,
            ),
            interactive: true,
          );
          if (!isCurrent()) return null;
          // A null token without an explicit SDK cancellation is a real failure.
          if (headers == null) {
            throw const GoogleDriveAuthException(
              'Google Drive 권한 승인이 끝나지 않았어요. 다시 연결해 주세요.',
            );
          }
        }
        _setCurrentUser(user);
        _androidRestorationBlocked = false;
        debugPrint('GoogleAuthResult.SUCCESS');
        return _toDriveAccount(user);
      } on GoogleSignInException catch (error) {
        if (!isCurrent()) return null;
        // Credential Manager reports an unregistered package/SHA-1 as a
        // cancellation after account selection; that is not a user cancel.
        if (_isAndroidAccountReauthFailure(error)) {
          debugPrint('GoogleAuthResult.FAILURE');
          throw GoogleDriveAuthException(_androidClientConfigurationMessage);
        }
        if (error.code == GoogleSignInExceptionCode.canceled) {
          debugPrint('GoogleAuthResult.CANCELLED');
          return null;
        }
        debugPrint('GoogleAuthResult.FAILURE');
        throw GoogleDriveAuthException(_googleSignInMessage(error));
      } on PlatformException catch (error) {
        if (!isCurrent()) return null;
        debugPrint('GoogleAuthResult.FAILURE');
        throw GoogleDriveAuthException(_platformAuthMessage(error));
      } on TimeoutException {
        if (!isCurrent()) return null;
        debugPrint('GoogleAuthResult.FAILURE');
        throw const GoogleDriveAuthException(
          'Google Drive 연결이 끝나지 않았어요. 연결 창을 닫았다면 연결 버튼을 다시 눌러 주세요.',
        );
      } on Object {
        if (!isCurrent()) return null;
        debugPrint('GoogleAuthResult.FAILURE');
        rethrow;
      }
    });
  }

  Future<T> _awaitAndroidNativeOperation<T>(
    Future<T> Function() operation, {
    bool authentication = false,
    bool interactive = false,
  }) => _trackAndroidNativeOperation(
    operation,
    authentication: authentication,
    interactive: interactive,
  ).timeout(_mobileUserApprovalTimeoutOverride ?? _mobileUserApprovalTimeout);

  Future<T> _trackAndroidNativeOperation<T>(
    Future<T> Function() operation, {
    bool authentication = false,
    bool credentialClear = false,
    bool interactive = false,
  }) {
    final complete = Completer<void>();
    _pendingAndroidNativeOperations.add(complete.future);
    if (authentication || interactive) {
      _pendingAndroidInteractiveOperations.add(complete.future);
    }
    if (authentication) _androidAuthenticationEventsPending++;
    if (credentialClear) _androidCredentialClearEventsPending++;
    final pending = Future<T>.sync(operation)
        .onError((Object error, StackTrace stack) {
          // The SDK synthesizes an event for success and GoogleSignInException,
          // but not for an unexpected platform/network exception.
          if (authentication && error is! GoogleSignInException) {
            _androidAuthenticationEventsPending--;
          }
          Error.throwWithStackTrace(error, stack);
        })
        .whenComplete(() {
          complete.complete();
          _pendingAndroidNativeOperations.remove(complete.future);
          _pendingAndroidInteractiveOperations.remove(complete.future);
        });
    // timeout does not cancel a native Activity. Keep ownership until its real
    // result arrives so neither a late stream event nor a retry can overlap it.
    return pending;
  }

  /// Waits for background native work that shows no UI. Each pending future
  /// only completes, never fails. If one never answers, the chooser still
  /// opens; its late SDK event is consumed by the pending-event counters.
  Future<void> _settleAndroidBackgroundOperations() async {
    if (_pendingAndroidNativeOperations.isEmpty) return;
    try {
      await Future.wait(
        _pendingAndroidNativeOperations.toList(),
      ).timeout(_mobileBackgroundSettleTimeout);
    } on TimeoutException {
      debugPrint(
        'GoogleAuth: background Credential Manager work still running',
      );
    }
  }

  Future<GoogleDriveAccount?> _runSerializedMobileSignIn(
    Future<GoogleDriveAccount?> Function() operation,
  ) async {
    final previous = _mobileSignInOperation;
    final completer = Completer<void>();
    // Reserve the queue position before waiting; otherwise several waiters can
    // all resume behind the same operation and launch simultaneous Activities.
    _mobileSignInOperation = completer.future;
    if (previous != null) {
      try {
        await previous;
      } on Object {
        // A previous failed sign-in should not block a new user-initiated try.
      }
    }

    try {
      return await operation();
    } finally {
      if (!completer.isCompleted) {
        completer.complete();
      }
      if (identical(_mobileSignInOperation, completer.future)) {
        _mobileSignInOperation = null;
      }
    }
  }

  Future<GoogleDriveAccount?> restorePreviousSignIn() async {
    await initialize();
    if (_usesDesktopOAuth) {
      await _restoreDesktopSession();
      return _desktopAccount;
    }
    if (!_isAvailable) {
      return null;
    }

    try {
      if (_usesAndroidAuthorization) {
        if (_currentUser != null) return currentAccount;
        final headers = await _restoredAndroidAuthorizationHeaders(
          scopes,
        ).timeout(_mobileSilentAuthorizationTimeout);
        return headers == null ? null : currentAccount;
      }
      final user = _currentUser ?? await _attemptLightweightAuthentication();
      _setCurrentUser(user);
      return _toDriveAccount(user);
    } on Object {
      if (_usesAndroidAuthorization) return null;
      _setCurrentUser(null);
      return null;
    }
  }

  void cancelPendingSignIn() {
    if (_desktopSignInGeneration != null) _invalidateDesktopSession();
  }

  void _invalidateDesktopSession() {
    _desktopGeneration++;
    _desktopSignInGeneration = null;
    final completer = _desktopSignInCancelCompleter;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  Future<void> signOut() async {
    final initialization = initialize();
    if (_usesDesktopOAuth) {
      await _clearDesktopSession();
      return;
    }
    await initialization;
    _mobileSessionGeneration++;
    _mobileSignOutGeneration++;
    final generation = _mobileSessionGeneration;
    _androidRestorationBlocked = true;
    _setCurrentUser(null);
    if (!_isAvailable) {
      _setCurrentUser(null);
      return;
    }
    try {
      await _signOutMobileSdk().timeout(
        _mobileSignOutTimeout,
        onTimeout: () {},
      );
    } on PlatformException catch (error) {
      if (!_isCredentialClearFailure(error)) {
        rethrow;
      }
    } on TimeoutException {
      // Local account state is still cleared below.
    }
    if (generation == _mobileSessionGeneration) _setCurrentUser(null);
  }

  /// Asks Google to remove every permission this account gave Daily, on all of
  /// its devices. Only a withdrawal may call it. Returns whether Google did.
  Future<bool> revokeAccess(Map<String, String> authorization) async {
    final token = authorization['Authorization']?.replaceFirst('Bearer ', '');
    if (token == null || token.isEmpty) return false;
    try {
      final response = await _httpClient
          .post(
            Uri.https('oauth2.googleapis.com', '/revoke'),
            body: {'token': token},
          )
          .timeout(_revokeTimeout);
      return response.statusCode == 200;
    } on Object {
      return false;
    }
  }

  Future<Map<String, String>?> authorizationHeaders({
    bool promptIfNecessary = false,
  }) => authorizationHeadersForScopes(
    scopes,
    promptIfNecessary: promptIfNecessary,
  );

  /// A token of the linked Google account and never of another one, for a
  /// server that stores what the token proves. A login with another account is
  /// refused and does not replace the Drive session. Null when the user
  /// cancelled, or when it would take a prompt that is not allowed.
  Future<Map<String, String>?> linkedAccountHeaders({
    bool promptIfNecessary = false,
  }) async {
    final linked = _linkedEmail;
    if (linked.isEmpty) return null;
    bool isLinked() => currentAccount?.email.trim().toLowerCase() == linked;
    final saved = await authorizationHeaders();
    if (saved != null && isLinked()) return saved;
    if (!promptIfNecessary) return null;
    Map<String, String>? headers;
    try {
      if (_usesDesktopOAuth) {
        await _signInWithDesktopOAuth(saveOnlyLinkedAccount: true);
        final other = _unsavedLogin != null;
        clearUnsavedLogin();
        if (!other) headers = await authorizationHeaders();
      } else {
        headers = await authorizationHeaders(promptIfNecessary: true);
      }
    } on PlatformException catch (error) {
      if (error.code == 'canceled') return null;
      throw GoogleDriveAuthException(_platformAuthMessage(error));
    } on TimeoutException {
      throw const GoogleDriveAuthException(
        'Google 계정 확인이 너무 오래 걸렸어요. 다시 시도해 주세요.',
      );
    }
    if (headers != null && isLinked()) return headers;
    // The native macOS login keeps whichever account the user chose.
    if (!_usesDesktopOAuth && !isLinked()) _setCurrentUser(null);
    throw const GoogleDriveAuthException(
      '로그인한 Google 계정과 Drive 권한을 허용한 계정이 달라요. 같은 계정으로 다시 연결해 주세요.',
    );
  }

  Future<Map<String, String>?> authorizationHeadersForScopes(
    Iterable<String> requestedScopes, {
    bool promptIfNecessary = false,
  }) async {
    _reconnectRequired = false;
    await initialize();
    final normalizedScopes = requestedScopes
        .map((scope) => scope.trim())
        .where((scope) => scope.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (normalizedScopes.isEmpty) {
      return null;
    }
    if (_usesDesktopOAuth) {
      try {
        if (promptIfNecessary &&
            normalizedScopes.any((scope) => !scopes.contains(scope))) {
          final consent = _signInWithDesktopOAuth(
            requestedScopes: {
              // Without a linked account the login is never used for Drive.
              ..._desktopScopes.where(
                (scope) =>
                    scope != driveAppDataScope || _linkedEmail.isNotEmpty,
              ),
              ...normalizedScopes,
            }.toList(growable: false),
            saveOnlyLinkedAccount: true,
          );
          final consentGeneration = _desktopGeneration;
          await consent;
          if (consentGeneration != _desktopGeneration) return null;
          final unsaved = _unsavedLogin;
          if (unsaved != null) return unsaved.headers;
        }
        return await _desktopAuthorizationHeaders(
          promptIfNecessary: promptIfNecessary,
        );
      } on TimeoutException {
        throw const GoogleDriveAuthException(
          'Google Drive 연결이 너무 오래 걸렸어요. 네트워크를 확인한 뒤 다시 시도해 주세요.',
          timedOut: true,
        );
      }
    }
    if (!_isAvailable) {
      return null;
    }
    var user = _currentUser;
    final generation = _mobileSessionGeneration;
    if (_usesAndroidAuthorization &&
        (_mobileSignInOperation != null ||
            _pendingAndroidNativeOperations.isNotEmpty)) {
      // A candidate account is private until both authentication and consent
      // finish. Resume/sync must not request consent against the previous user.
      return null;
    }
    if (user == null && _usesAndroidAuthorization) {
      try {
        // A scope request is not a login request. Only signIn may authenticate.
        // New permissions may be requested by an explicit Calendar import, but
        // only after the existing Drive session has been verified without UI.
        if (promptIfNecessary && await restorePreviousSignIn() == null) {
          return null;
        }
        return await _restoredAndroidAuthorizationHeaders(
          normalizedScopes,
          promptIfNecessary: promptIfNecessary,
        ).timeout(
          promptIfNecessary
              ? _mobileUserApprovalTimeout
              : _mobileSilentAuthorizationTimeout,
        );
      } on GoogleSignInException catch (error) {
        throw GoogleDriveAuthException(_googleSignInMessage(error));
      } on PlatformException catch (error) {
        throw GoogleDriveAuthException(_platformAuthMessage(error));
      } on TimeoutException {
        throw const GoogleDriveAuthException(
          'Google Drive 연결이 너무 오래 걸렸어요. 네트워크를 확인한 뒤 다시 시도해 주세요.',
          timedOut: true,
        );
      }
    }
    if (user == null) {
      try {
        user = await _attemptLightweightAuthentication();
        _setCurrentUser(user);
        if (user == null && promptIfNecessary) {
          await signIn();
          user = _currentUser;
        }
      } on Object {
        _setCurrentUser(null);
        if (promptIfNecessary) {
          await signIn();
          user = _currentUser;
        }
      }
    }
    try {
      final timeout = promptIfNecessary
          ? _mobileUserApprovalTimeout
          : _mobileSilentAuthorizationTimeout;
      final headers = user == null
          ? null
          : await _mobileAuthorizationHeaders(
              user,
              _usesAndroidAuthorization
                  ? {...normalizedScopes, 'openid', 'email'}.toList()
                  : normalizedScopes,
              promptIfNecessary: promptIfNecessary,
            ).timeout(timeout);
      if (_usesAndroidAuthorization && generation != _mobileSessionGeneration) {
        return null;
      }
      if (headers == null && promptIfNecessary) {
        _setCurrentUser(null);
        throw const GoogleDriveAuthException(
          'Google Drive 권한 승인이 끝나지 않았어요. 다시 연결해 주세요.',
        );
      }
      return headers;
    } on GoogleSignInException catch (error) {
      throw GoogleDriveAuthException(_googleSignInMessage(error));
    } on PlatformException catch (error) {
      throw GoogleDriveAuthException(_platformAuthMessage(error));
    } on TimeoutException {
      throw const GoogleDriveAuthException(
        'Google Drive 권한 승인이 끝나지 않았어요. 승인 창을 닫았다면 다시 연결해 주세요.',
        timedOut: true,
      );
    }
  }

  /// Removes a token that Google rejected from the saved session or the mobile
  /// SDK's cache, which would otherwise return it again until it expires. The
  /// saved account is kept.
  Future<void> discardRejectedToken(Map<String, String> headers) async {
    final token = headers['Authorization']?.replaceFirst('Bearer ', '');
    if (token == null) return;
    if (_usesDesktopOAuth) {
      final saved = _desktopTokens;
      // An empty one is replaced with the refresh token at the next request.
      if (saved?.accessToken == token) {
        _desktopTokens = _DesktopTokens(
          accessToken: '',
          refreshToken: saved!.refreshToken,
          expiresAt: saved.expiresAt,
        );
      }
      return;
    }
    try {
      await GoogleSignIn.instance.authorizationClient
          .clearAuthorizationToken(accessToken: token)
          .timeout(_mobileAccountClearTimeout);
    } on Object {
      // The next request is rejected again and retries the removal.
    }
  }

  /// Handles a failed identity check of an Android token: an outage is
  /// transient, a rejected token must not be served from the cache again.
  Future<void> _handleIdentityFailure(
    http.Response response,
    Map<String, String> headers,
  ) async {
    if (response.statusCode == HttpStatus.tooManyRequests ||
        response.statusCode >= 500) {
      throw const GoogleDriveAuthException(
        'Google Drive 연결이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.',
        timedOut: true,
      );
    }
    _reconnectRequired = true;
    await discardRejectedToken(headers);
  }

  Future<Map<String, String>?> _restoredAndroidAuthorizationHeaders(
    List<String> requestedScopes, {
    bool promptIfNecessary = false,
  }) async {
    final email = _linkedGoogleEmail?.call()?.trim().toLowerCase();
    if (_androidRestorationBlocked ||
        _mobileSignInOperation != null ||
        _pendingAndroidNativeOperations.isNotEmpty ||
        email == null ||
        email.isEmpty) {
      return null;
    }
    final generation = _mobileSessionGeneration;
    final expectedSubject = _restoredAndroidSubject;
    final client = GoogleSignIn.instance.authorizationClient;
    final authorizationScopes = {
      ...requestedScopes,
      'openid',
      'email',
    }.toList();
    GoogleSignInClientAuthorization? authorization;
    try {
      authorization = await _trackAndroidNativeOperation(
        () => promptIfNecessary
            ? client.authorizeScopes(authorizationScopes)
            : client.authorizationForScopes(authorizationScopes),
        interactive: promptIfNecessary,
      );
    } on GoogleSignInException catch (error) {
      if (!promptIfNecessary && _isMissingAuthorizationCredential(error)) {
        _reconnectRequired = true;
        return null;
      }
      rethrow;
    }
    if (authorization == null) {
      _reconnectRequired = true;
      return null;
    }

    // Local account metadata is only a hint, never proof of authentication.
    // Verify Google's token identity before exposing either the account or token.
    final headers = {'Authorization': 'Bearer ${authorization.accessToken}'};
    final response = await _httpClient
        .get(
          Uri.https('www.googleapis.com', '/oauth2/v3/userinfo'),
          headers: headers,
        )
        .timeout(_desktopNetworkTimeout);
    if (response.statusCode != HttpStatus.ok) {
      await _handleIdentityFailure(response, headers);
      return null;
    }
    final Object? identity;
    try {
      identity = jsonDecode(response.body);
    } on FormatException {
      return null;
    }
    if (identity is! Map ||
        identity['sub'] is! String ||
        (identity['sub'] as String).isEmpty ||
        identity['email'] is! String ||
        (identity['email'] as String).trim().toLowerCase() != email ||
        identity['email_verified'] != true ||
        (expectedSubject != null && identity['sub'] != expectedSubject)) {
      _reconnectRequired = true;
      return null;
    }
    if (generation != _mobileSessionGeneration ||
        _androidRestorationBlocked ||
        _linkedGoogleEmail?.call()?.trim().toLowerCase() != email) {
      return null;
    }
    final account = GoogleDriveAccount(
      email: identity['email'] as String,
      displayName: identity['name'] is String
          ? identity['name'] as String
          : null,
    );
    final changed =
        _restoredAndroidAccount?.email != account.email ||
        _restoredAndroidAccount?.displayName != account.displayName;
    _restoredAndroidSubject = identity['sub'] as String;
    _restoredAndroidAccount = account;
    if (changed) _accountController.add(account);
    return headers;
  }

  Future<Map<String, String>?> _mobileAuthorizationHeaders(
    GoogleSignInAccount user,
    List<String> requestedScopes, {
    required bool promptIfNecessary,
    int? connectionGeneration,
  }) async {
    final canRecover = _usesAndroidAuthorization;
    final generation = _mobileSessionGeneration;
    if (!canRecover || _defaultAuthorizationAccountId != user.id) {
      try {
        Future<Map<String, String>?> request() =>
            user.authorizationClient.authorizationHeaders(
              requestedScopes,
              promptIfNecessary: promptIfNecessary,
            );
        final headers = await (canRecover
            ? _trackAndroidNativeOperation(
                request,
                interactive: promptIfNecessary,
              )
            : request());
        if (headers == null) _reconnectRequired = true;
        return headers;
      } on GoogleSignInException catch (error) {
        if (!canRecover || !_isMissingAuthorizationCredential(error)) {
          rethrow;
        }
      }
    }

    if (generation != _mobileSessionGeneration ||
        (connectionGeneration == null &&
            _pendingAndroidNativeOperations.isNotEmpty)) {
      return null;
    }

    // Credential Manager can sign in while AuthorizationClient cannot resolve
    // the explicit Android Account. Use its default account, then verify sub
    // before allowing any Drive/Calendar request with the recovered token.
    final recoveryScopes = {
      ...requestedScopes,
      'openid',
    }.toList(growable: false);
    final client = GoogleSignIn.instance.authorizationClient;
    GoogleSignInClientAuthorization? authorization;
    try {
      authorization = await _trackAndroidNativeOperation(
        () => promptIfNecessary
            ? client.authorizeScopes(recoveryScopes)
            : client.authorizationForScopes(recoveryScopes),
        interactive: promptIfNecessary,
      );
    } on GoogleSignInException catch (error) {
      if (!promptIfNecessary && _isMissingAuthorizationCredential(error)) {
        _reconnectRequired = true;
        return null;
      }
      rethrow;
    }
    if (authorization == null) {
      _reconnectRequired = true;
      return null;
    }
    final headers = {'Authorization': 'Bearer ${authorization.accessToken}'};
    final response = await _httpClient
        .get(
          Uri.https('www.googleapis.com', '/oauth2/v3/userinfo'),
          headers: headers,
        )
        .timeout(_desktopNetworkTimeout);
    if (response.statusCode != HttpStatus.ok) {
      await _handleIdentityFailure(response, headers);
      throw const GoogleDriveAuthException(
        'Google Drive 권한을 확인하지 못했어요. 다시 연결해 주세요.',
      );
    }
    Object? identity;
    try {
      identity = jsonDecode(response.body);
    } on FormatException {
      throw const GoogleDriveAuthException(
        'Google Drive 계정 정보를 확인하지 못했어요. 다시 연결해 주세요.',
      );
    }
    if (user.id.isEmpty || identity is! Map || identity['sub'] != user.id) {
      _reconnectRequired = true;
      throw const GoogleDriveAuthException(
        '로그인한 Google 계정과 Drive 권한을 허용한 계정이 달라요. 같은 계정으로 다시 연결해 주세요.',
      );
    }
    if (connectionGeneration != null
        ? connectionGeneration != _mobileSessionGeneration
        : _currentUser?.id != user.id) {
      return null;
    }
    if (connectionGeneration == null) {
      _defaultAuthorizationAccountId = user.id;
    }
    return headers;
  }

  bool _isAndroidAccountReauthFailure(GoogleSignInException error) {
    return error.code == GoogleSignInExceptionCode.canceled &&
        (error.description?.toLowerCase().contains('account reauth failed') ??
            false);
  }

  bool _isMissingAuthorizationCredential(GoogleSignInException error) {
    return error.code == GoogleSignInExceptionCode.unknownError &&
        (error.description?.toLowerCase().contains(
              'cannot find a matching credential',
            ) ??
            false);
  }

  Future<void> _initialize() async {
    _usesDesktopOAuth =
        _desktopOAuthOverride ??
        (Platform.isIOS ||
            Platform.isWindows ||
            Platform.isLinux ||
            _shouldUseMacosDesktopOAuth);
    if (_usesDesktopOAuth) {
      _usesDesktopOAuth = true;
      if (_configuredOAuthClientId.isEmpty) {
        _isAvailable = false;
        _setDesktopAccount(null);
        return;
      }
      return;
    }

    try {
      final appleClientId = _configuredAppleClientId;
      final serverClientId = _configuredGoogleSignInServerClientId;
      await GoogleSignIn.instance.initialize(
        clientId: appleClientId.isEmpty ? null : appleClientId,
        serverClientId: serverClientId.isEmpty ? null : serverClientId,
      );
    } on MissingPluginException {
      _isAvailable = false;
      _setCurrentUser(null);
      return;
    } on UnimplementedError {
      _isAvailable = false;
      _setCurrentUser(null);
      return;
    }

    GoogleSignIn.instance.authenticationEvents.listen(
      (event) {
        // google_sign_in_android 7.x has no native event stream: the Dart SDK
        // duplicates authenticate/signOut results into this stream, sometimes
        // after the Future completes. Consume only our expected duplicate events;
        // the owning Future maps cancellation and propagates actual failures.
        if (_usesAndroidAuthorization) {
          if (event is GoogleSignInAuthenticationEventSignIn &&
              _androidAuthenticationEventsPending > 0) {
            _androidAuthenticationEventsPending--;
            return;
          }
          if (event is GoogleSignInAuthenticationEventSignOut &&
              _androidCredentialClearEventsPending > 0) {
            _androidCredentialClearEventsPending--;
            return;
          }
        }
        switch (event) {
          case GoogleSignInAuthenticationEventSignIn(:final user):
            _setCurrentUser(user);
          case GoogleSignInAuthenticationEventSignOut():
            _setCurrentUser(null);
        }
      },
      onError: (Object error) {
        if (_usesAndroidAuthorization &&
            _androidAuthenticationEventsPending > 0) {
          _androidAuthenticationEventsPending--;
          return;
        }
        _setCurrentUser(null);
      },
    );

    _setCurrentUser(null);
  }

  Future<GoogleSignInAccount?> _attemptLightweightAuthentication() async {
    // Android's "lightweight" authentication can display One Tap/account UI.
    if (_usesAndroidAuthorization) return null;
    final attempt = GoogleSignIn.instance.attemptLightweightAuthentication();
    if (attempt == null) {
      return null;
    }
    return attempt.timeout(_mobileLightweightAuthTimeout);
  }

  Future<void> _clearMobileAccountForSelection() async {
    try {
      await _signOutMobileSdk().timeout(
        _mobileAccountClearTimeout,
        onTimeout: () {},
      );
    } on PlatformException catch (error) {
      if (_usesAndroidAuthorization && !_isCredentialClearFailure(error)) {
        rethrow;
      }
      // The following authenticate call can still present account selection.
    } on TimeoutException {
      // Ignore slow native account cleanup and continue to the sign-in UI.
    }
  }

  Future<void> _signOutMobileSdk() => _usesAndroidAuthorization
      ? _trackAndroidNativeOperation(
          () => GoogleSignIn.instance.signOut(),
          credentialClear: true,
        )
      : GoogleSignIn.instance.signOut();

  String get _appleClientConfigurationMessage {
    if (Platform.isIOS) {
      return 'iOS에서 Google Drive 연결 설정이 아직 준비되지 않았어요. 지금은 이 기기에만 저장해서 쓸 수 있어요.';
    }
    if (Platform.isMacOS) {
      return 'macOS에서 Google Drive 연결 설정이 아직 준비되지 않았어요. 지금은 이 기기에만 저장해서 쓸 수 있어요.';
    }
    return 'Google Drive 연결 설정이 아직 준비되지 않았어요.';
  }

  String get _macosKeychainConfigurationMessage =>
      'macOS에서 Google 로그인 정보를 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.';

  Future<GoogleDriveAccount?> _signInWithDesktopOAuth({
    List<String> requestedScopes = _desktopScopes,
    bool forceAccountSelection = false,
    bool saveOnlyLinkedAccount = false,
  }) async {
    if (_configuredOAuthClientId.isEmpty) {
      throw UnsupportedError(
        'Google Drive 연결 설정이 아직 준비되지 않았어요. 앱을 업데이트한 뒤 다시 시도해 주세요.',
      );
    }

    _invalidateDesktopSession();
    final generation = _desktopGeneration;
    _desktopSignInGeneration = generation;
    // The saved session is replaced only when the new login commits, so a
    // canceled or failed reconnect keeps the existing connection.
    try {
      await initialize();
      _checkDesktopGeneration(generation);
      final codeResponse = await _requestDesktopAuthorizationCode(
        requestedScopes,
        forceAccountSelection: forceAccountSelection,
      );
      _checkDesktopGeneration(generation);
      final tokens = await _exchangeAuthorizationCode(codeResponse);
      _checkDesktopGeneration(generation);
      final account = await _fetchDesktopAccount(tokens.accessToken);
      _checkDesktopGeneration(generation);
      if (saveOnlyLinkedAccount &&
          account.email.trim().toLowerCase() != _linkedEmail) {
        _unsavedLogin = (
          email: account.email,
          headers: {'Authorization': 'Bearer ${tokens.accessToken}'},
        );
        return account;
      }
      await _saveDesktopSession(tokens, account, generation);
      _unsavedLogin = null;
      return account;
    } finally {
      if (_desktopSignInGeneration == generation) {
        _desktopSignInGeneration = null;
      }
    }
  }

  String get _linkedEmail =>
      _linkedGoogleEmail?.call()?.trim().toLowerCase() ?? '';

  /// Whether a saved login may be the Drive session. Versions 3.0.1 to 3.2.1
  /// also saved the account that only allowed a calendar import on iPhone, and
  /// that login cannot be told apart from a Drive login later.
  bool _mayRestoreDesktopSession(String? email) {
    if (_linkedGoogleEmail == null) return true;
    final linked = _linkedEmail;
    // Other platforms have no calendar import, so a login without a linked
    // account there is a Drive login from before Daily accounts existed.
    if (linked.isEmpty) return defaultTargetPlatform != TargetPlatform.iOS;
    return email == null ||
        email.isEmpty ||
        email.trim().toLowerCase() == linked;
  }

  void _checkDesktopGeneration(int generation) {
    if (generation != _desktopGeneration) {
      throw const GoogleDriveAuthException('Google 계정 연결이 취소됐거나 계정이 바뀌었어요.');
    }
  }

  Future<Map<String, String>?> _desktopAuthorizationHeaders({
    required bool promptIfNecessary,
  }) async {
    if (_configuredOAuthClientId.isEmpty || _desktopSignInGeneration != null) {
      return null;
    }
    final generation = _desktopGeneration;
    await _restoreDesktopSession();
    if (generation != _desktopGeneration) return null;
    if (_desktopTokens == null) {
      _reconnectRequired = true;
      if (!promptIfNecessary) return null;
      return _interactiveDesktopHeaders();
    } else if (_desktopTokens!.needsRefresh) {
      try {
        await _refreshDesktopAccessToken();
      } on Object catch (error) {
        // Only a rejected refresh means the link is gone. A request that never
        // reached Google is reported as transient so callers retry it.
        if (generation == _desktopGeneration &&
            (error is TimeoutException ||
                error is IOException ||
                error is http.ClientException)) {
          throw const GoogleDriveAuthException(
            'Google Drive 연결이 너무 오래 걸렸어요. 네트워크를 확인한 뒤 다시 시도해 주세요.',
            timedOut: true,
          );
        }
        if (generation != _desktopGeneration) return null;
        if (error is GoogleDriveAuthException && error.timedOut) rethrow;
        // Anything else, such as a storage failure, is not Google's answer.
        _reconnectRequired = error is GoogleDriveAuthException;
        if (!promptIfNecessary) return null;
        return _interactiveDesktopHeaders();
      }
      // A successful refresh never changes the session generation.
      if (generation != _desktopGeneration) return null;
    }
    final accessToken = _desktopTokens?.accessToken;
    return accessToken == null
        ? null
        : {'Authorization': 'Bearer $accessToken'};
  }

  Future<Map<String, String>?> _interactiveDesktopHeaders() async {
    final login = _signInWithDesktopOAuth();
    final generation = _desktopGeneration;
    await login;
    if (generation != _desktopGeneration) return null;
    _reconnectRequired = false;
    final token = _desktopTokens?.accessToken;
    return token == null ? null : {'Authorization': 'Bearer $token'};
  }

  Future<_DesktopCodeResponse> _requestDesktopAuthorizationCode(
    List<String> requestedScopes, {
    bool forceAccountSelection = false,
  }) async {
    final override = _desktopAuthorizationCode;
    if (override != null) {
      final value = await override();
      return _DesktopCodeResponse(
        code: value.code,
        redirectUri: value.redirectUri,
        codeVerifier: value.codeVerifier,
      );
    }
    if (Platform.isIOS) {
      return _requestIosAuthorizationCode(
        requestedScopes,
        forceAccountSelection: forceAccountSelection,
      );
    }
    final cancelCompleter = Completer<void>();
    _desktopSignInCancelCompleter = cancelCompleter;
    final redirectHost = _configuredDesktopRedirectHost;
    final server = await HttpServer.bind(
      redirectHost == '::1'
          ? InternetAddress.loopbackIPv6
          : redirectHost == 'localhost'
          ? 'localhost'
          : InternetAddress.loopbackIPv4,
      0,
    );
    final redirectUri = redirectHost == '::1'
        ? 'http://[::1]:${server.port}/'
        : 'http://$redirectHost:${server.port}/';
    final verifier = _randomUrlSafeString(64);
    final challenge = _pkceChallenge(verifier);
    final state = _randomUrlSafeString(24);
    final authUri = googleAuthorizationUri(
      clientId: _configuredOAuthClientId,
      redirectUri: redirectUri,
      scopes: requestedScopes,
      challenge: challenge,
      state: state,
      forceAccountSelection: forceAccountSelection,
    );

    try {
      await (_openBrowserOverride ?? _openSystemBrowser)(authUri);
      final request = await Future.any<HttpRequest?>([
        _authorizationResponse(server, state),
        cancelCompleter.future.then((_) => null),
        Future<HttpRequest?>.delayed(
          _desktopUserApprovalTimeout,
          () => throw TimeoutException('Google Drive 연결이 너무 오래 걸렸어요.'),
        ),
      ]);
      if (request == null) {
        throw const GoogleDriveAuthException(
          'Google Drive 연결을 취소했어요. 다시 연결할 수 있어요.',
        );
      }
      final params = request.uri.queryParameters;
      final code = params['code'];
      final error = params['error'];

      if (error != null) {
        await _writeBrowserResponse(
          request,
          'Google Drive 연결을 취소했어요. 이 창을 닫고 Daily로 돌아가 주세요.',
        );
        throw GoogleDriveAuthException(
          _desktopAuthorizationErrorMessage(error),
        );
      }
      if (code == null || code.isEmpty) {
        await _writeBrowserResponse(
          request,
          'Google Drive 연결 결과를 확인하지 못했어요. 이 창을 닫고 다시 시도해 주세요.',
        );
        throw const GoogleDriveAuthException(
          'Google Drive 연결 결과를 확인하지 못했어요. 다시 시도해 주세요.',
        );
      }

      await _writeBrowserResponse(
        request,
        'Google Drive에 연결됐어요. 이 창을 닫고 Daily로 돌아가 주세요.',
      );
      return _DesktopCodeResponse(
        code: code,
        redirectUri: redirectUri,
        codeVerifier: verifier,
      );
    } finally {
      if (identical(_desktopSignInCancelCompleter, cancelCompleter)) {
        _desktopSignInCancelCompleter = null;
      }
      await server.close(force: true);
    }
  }

  /// The first loopback request that carries this login's [state]. Anything
  /// else, such as a favicon request or a port scan, gets a 404 and the wait
  /// goes on; its `error` or `code` must not end the login (#1335).
  Future<HttpRequest> _authorizationResponse(HttpServer server, String state) =>
      server.firstWhere((request) {
        if (request.uri.path == '/' && _requestState(request.uri) == state) {
          return true;
        }
        request.response.statusCode = HttpStatus.notFound;
        unawaited(request.response.close().then((_) {}, onError: (_) {}));
        return false;
      });

  String? _requestState(Uri uri) {
    try {
      return uri.queryParameters['state'];
    } on FormatException {
      return null;
    }
  }

  Future<_DesktopCodeResponse> _requestIosAuthorizationCode(
    List<String> requestedScopes, {
    required bool forceAccountSelection,
  }) async {
    final redirectScheme = _configuredIosRedirectScheme;
    if (redirectScheme.isEmpty) {
      throw const GoogleDriveAuthException(
        'iOS Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.',
      );
    }
    final redirectUri = '$redirectScheme:/oauth2redirect/google';
    final verifier = _randomUrlSafeString(64);
    final challenge = _pkceChallenge(verifier);
    final state = _randomUrlSafeString(24);
    final authUri = googleAuthorizationUri(
      clientId: _configuredOAuthClientId,
      redirectUri: redirectUri,
      scopes: requestedScopes,
      challenge: challenge,
      state: state,
      forceAccountSelection: forceAccountSelection,
    );

    final callbackUrl = await _iosOAuthChannel
        .invokeMethod<String>('authorize', {
          'authorizationUrl': authUri.toString(),
          'callbackUrlScheme': redirectScheme,
        })
        .timeout(_desktopUserApprovalTimeout);
    return _DesktopCodeResponse(
      code: iosAuthorizationCode(callbackUrl, expectedState: state),
      redirectUri: redirectUri,
      codeVerifier: verifier,
    );
  }

  /// The login code in the address iOS hands back, only when it answers the
  /// request that carried [expectedState].
  @visibleForTesting
  String iosAuthorizationCode(
    String? callbackUrl, {
    required String expectedState,
  }) {
    final callbackUri = Uri.tryParse(callbackUrl ?? '');
    if (callbackUri == null) {
      throw const GoogleDriveAuthException(
        'Google Drive 연결 결과를 확인하지 못했어요. 다시 시도해 주세요.',
      );
    }
    final params = callbackUri.queryParameters;
    final requestState = params['state'];
    final code = params['code'];
    final error = params['error'];
    if (error != null) {
      throw GoogleDriveAuthException(_desktopAuthorizationErrorMessage(error));
    }
    if (requestState != expectedState || code == null || code.isEmpty) {
      throw const GoogleDriveAuthException(
        'Google Drive 연결 결과를 확인하지 못했어요. 다시 시도해 주세요.',
      );
    }
    return code;
  }

  Future<_DesktopTokens> _exchangeAuthorizationCode(
    _DesktopCodeResponse codeResponse,
  ) async {
    final response = await _httpClient
        .post(
          Uri.https('oauth2.googleapis.com', '/token'),
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          body: _withDesktopClientSecret({
            'client_id': _configuredOAuthClientId,
            'code': codeResponse.code,
            'code_verifier': codeResponse.codeVerifier,
            'grant_type': 'authorization_code',
            'redirect_uri': codeResponse.redirectUri,
          }),
        )
        .timeout(_desktopNetworkTimeout);
    final decoded = _decodeTokenResponse(response);
    final refreshToken = decoded['refresh_token'] as String?;
    if (refreshToken == null || refreshToken.isEmpty) {
      throw const GoogleDriveAuthException(
        'Google Drive 연결을 마치지 못했어요. 다시 연결해 주세요.',
      );
    }
    return _tokensFromJson(decoded, refreshToken: refreshToken);
  }

  Future<void> _refreshDesktopAccessToken() {
    final generation = _desktopGeneration;
    if (_desktopRefreshGeneration == generation && _desktopRefresh != null) {
      return _desktopRefresh!;
    }
    final operation = _refreshDesktopSession(generation);
    _desktopRefreshGeneration = generation;
    _desktopRefresh = operation;
    return operation.whenComplete(() {
      if (identical(_desktopRefresh, operation)) _desktopRefresh = null;
    });
  }

  Future<void> _refreshDesktopSession(int generation) async {
    final accountAtStart = _desktopAccount;
    final refreshToken = _desktopTokens?.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      throw const GoogleDriveAuthException(
        'Google Drive 연결 정보가 저장되어 있지 않아요. 다시 연결해 주세요.',
      );
    }
    final response = await _httpClient
        .post(
          Uri.https('oauth2.googleapis.com', '/token'),
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          body: _withDesktopClientSecret({
            'client_id': _configuredOAuthClientId,
            'refresh_token': refreshToken,
            'grant_type': 'refresh_token',
          }),
        )
        .timeout(_desktopNetworkTimeout);
    _checkDesktopGeneration(generation);
    final decoded = _decodeTokenResponse(response);
    final tokens = _tokensFromJson(decoded, refreshToken: refreshToken);
    final account =
        accountAtStart ?? await _fetchDesktopAccount(tokens.accessToken);
    _checkDesktopGeneration(generation);
    await _saveDesktopSession(tokens, account, generation);
  }

  Map<String, String> _withDesktopClientSecret(Map<String, String> body) {
    final clientSecret = _configuredOAuthClientSecret;
    if (clientSecret.isEmpty) {
      return body;
    }
    return {...body, 'client_secret': clientSecret};
  }

  Map<String, Object?> _decodeTokenResponse(http.Response response) {
    final decoded = _decodeJsonObject(response.body);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return decoded;
    }
    throw GoogleDriveAuthException(
      _desktopTokenRequestMessage(response.statusCode, decoded),
      timedOut:
          response.statusCode == HttpStatus.tooManyRequests ||
          response.statusCode >= 500,
    );
  }

  _DesktopTokens _tokensFromJson(
    Map<String, Object?> json, {
    required String refreshToken,
  }) {
    final accessToken = json['access_token'] as String?;
    if (accessToken == null || accessToken.isEmpty) {
      throw const GoogleDriveAuthException(
        'Google Drive 연결을 마치지 못했어요. 다시 연결해 주세요.',
      );
    }
    final expiresIn = json['expires_in'] as int? ?? 3600;
    return _DesktopTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: DateTime.now().toUtc().add(
        Duration(seconds: max(60, expiresIn - 60)),
      ),
    );
  }

  Future<GoogleDriveAccount> _fetchDesktopAccount(String accessToken) async {
    final response = await _httpClient
        .get(
          Uri.https('openidconnect.googleapis.com', '/v1/userinfo'),
          headers: {'Authorization': 'Bearer $accessToken'},
        )
        .timeout(_desktopNetworkTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw GoogleDriveAuthException(
        _desktopAccountRequestMessage(response.statusCode),
      );
    }
    final decoded = jsonDecode(response.body) as Map<String, Object?>;
    final email = decoded['email'] as String?;
    if (email == null || email.isEmpty) {
      throw const GoogleDriveAuthException('Google 계정 이메일을 확인하지 못했어요.');
    }
    return GoogleDriveAccount(
      email: email,
      displayName: decoded['name'] as String?,
    );
  }

  Map<String, Object?> _decodeJsonObject(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        return Map<String, Object?>.from(decoded);
      }
    } on FormatException {
      return const {};
    }
    return const {};
  }

  String _desktopAuthorizationErrorMessage(String error) {
    final normalized = error.trim().toLowerCase();
    if (normalized == 'access_denied') {
      return 'Google Drive 연결을 취소했어요.';
    }
    if (normalized.contains('temporarily_unavailable') ||
        normalized.contains('server_error')) {
      return 'Google Drive 연결이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.';
    }
    return 'Google Drive에 연결하지 못했어요. 다시 시도해 주세요.';
  }

  String get _desktopPlatformLabel {
    if (Platform.isMacOS) {
      return 'macOS';
    }
    if (Platform.isWindows) {
      return 'Windows';
    }
    if (Platform.isLinux) {
      return 'Linux';
    }
    return '데스크톱';
  }

  String _desktopTokenRequestMessage(
    int statusCode,
    Map<String, Object?> decoded,
  ) {
    final error = '${decoded['error'] ?? ''}'.toLowerCase();
    final description = '${decoded['error_description'] ?? ''}'.toLowerCase();
    final detail = '$error $description';

    // "client_secret is missing" comes back as invalid_request. Reconnecting
    // cannot fix a build without it, so do not ask the user to try again.
    if (detail.contains('invalid_client') || detail.contains('client_secret')) {
      return '$_desktopPlatformLabel Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.';
    }
    if (detail.contains('redirect_uri')) {
      return '$_desktopPlatformLabel Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.';
    }
    if (statusCode == 401 ||
        detail.contains('invalid_grant') ||
        detail.contains('invalid_token')) {
      return 'Google Drive 연결이 끊겼어요. 다시 연결해 주세요.';
    }
    if (statusCode == 403 || detail.contains('access_denied')) {
      return 'Google Drive 권한이 부족해요. 다시 연결해서 권한을 허용해 주세요.';
    }
    if (statusCode == 429) {
      return 'Google 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.';
    }
    if (statusCode >= 500) {
      return 'Google Drive 연결이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.';
    }
    return 'Google Drive 연결 정보를 확인하지 못했어요. 다시 연결해 주세요.';
  }

  String _desktopAccountRequestMessage(int statusCode) {
    if (statusCode == 401) {
      return 'Google Drive 연결이 끊겼어요. 다시 연결해 주세요.';
    }
    if (statusCode == 403) {
      return 'Google 계정 정보를 볼 권한이 없어요. 다시 연결해 주세요.';
    }
    if (statusCode == 429) {
      return 'Google 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.';
    }
    if (statusCode >= 500) {
      return 'Google 계정이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.';
    }
    return 'Google 계정 정보를 확인하지 못했어요. 다시 연결해 주세요.';
  }

  Future<T> _withDesktopStorage<T>(Future<T> Function() operation) {
    final result = _desktopStorageTail.then((_) => operation());
    _desktopStorageTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> _restoreDesktopSession() {
    final generation = _desktopGeneration;
    return _withDesktopStorage(() async {
      if (_desktopRestoreBlocked ||
          _desktopTokens != null ||
          generation != _desktopGeneration) {
        return;
      }
      final envelope = await _readDesktopStorage(_sessionKey);
      String? refreshToken, accessToken, expiresAtValue, email, displayName;
      if (envelope != null) {
        final data = jsonDecode(envelope) as Map<String, dynamic>;
        if (data['signedOut'] == true) return;
        refreshToken = data['refreshToken'] as String?;
        accessToken = data['accessToken'] as String?;
        expiresAtValue = data['expiresAt'] as String?;
        email = data['email'] as String?;
        displayName = data['displayName'] as String?;
      } else {
        refreshToken = await _readDesktopStorage(_refreshTokenKey);
        accessToken = await _readDesktopStorage(_accessTokenKey);
        expiresAtValue = await _readDesktopStorage(_expiresAtKey);
        email = await _readDesktopStorage(_emailKey);
        displayName = await _readDesktopStorage(_displayNameKey);
      }
      if (generation != _desktopGeneration ||
          _desktopRestoreBlocked ||
          refreshToken == null ||
          refreshToken.isEmpty ||
          !_mayRestoreDesktopSession(email)) {
        return;
      }
      _desktopTokens = _DesktopTokens(
        accessToken: accessToken ?? '',
        refreshToken: refreshToken,
        expiresAt:
            DateTime.tryParse(expiresAtValue ?? '')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
      _setDesktopAccount(
        email == null || email.isEmpty
            ? null
            : GoogleDriveAccount(email: email, displayName: displayName),
      );
    });
  }

  Future<void> _saveDesktopSession(
    _DesktopTokens tokens,
    GoogleDriveAccount account,
    int generation,
  ) => _withDesktopStorage(() async {
    _checkDesktopGeneration(generation);
    // One secure-store entry prevents tokens and account metadata from tearing.
    final encoded = jsonEncode({
      'refreshToken': tokens.refreshToken,
      'accessToken': tokens.accessToken,
      'expiresAt': tokens.expiresAt.toIso8601String(),
      'email': account.email,
      'displayName': account.displayName,
    });
    final previous = await _readDesktopStorage(_sessionKey);
    _checkDesktopGeneration(generation);
    try {
      await _writeDesktopStorage(_sessionKey, encoded);
      final stored = await _readDesktopStorage(_sessionKey);
      _checkDesktopGeneration(generation);
      if (stored != encoded) {
        throw const GoogleDriveAuthException(
          'Google 로그인 정보를 안전하게 저장하지 못했어요. 기기 보안 설정을 확인한 뒤 다시 시도해 주세요.',
        );
      }
    } on Object {
      // Roll back a canceled or unverified commit before the next queued
      // login/logout. Tokens and identity always move as one envelope.
      await _writeDesktopStorage(_sessionKey, previous);
      rethrow;
    }
    _desktopTokens = tokens;
    _desktopRestoreBlocked = false;
    _setDesktopAccount(account);
  });

  Future<String?> _readDesktopStorage(String key) async {
    try {
      return await _secureStorage.read(key: key);
    } on PlatformException catch (error) {
      if (_isMissingSecureStorageEntitlement(error)) {
        throw GoogleDriveAuthException(_secureStorageConfigurationMessage);
      }
      rethrow;
    }
  }

  Future<void> _writeDesktopStorage(String key, String? value) async {
    try {
      await _secureStorage.write(key: key, value: value);
    } on PlatformException catch (error) {
      if (_isMissingSecureStorageEntitlement(error)) {
        throw GoogleDriveAuthException(_secureStorageConfigurationMessage);
      }
      rethrow;
    }
  }

  String get _secureStorageConfigurationMessage {
    if (Platform.isIOS) {
      return 'iOS에서 Google 로그인 정보를 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.';
    }
    if (Platform.isMacOS) {
      return _macosKeychainConfigurationMessage;
    }
    return 'Google 로그인 정보를 기기에 안전하게 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.';
  }

  Future<void> _deleteDesktopStorage(String key) async {
    try {
      await _secureStorage.delete(key: key);
    } on PlatformException catch (error) {
      if (!_isMissingSecureStorageEntitlement(error)) {
        rethrow;
      }
    }
  }

  Future<void> _clearDesktopSession() {
    _invalidateDesktopSession();
    _desktopRestoreBlocked = true;
    _desktopTokens = null;
    _unsavedLogin = null;
    _setDesktopAccount(null);
    return _withDesktopStorage(() async {
      // Retain a tombstone so a legacy key left by a failed delete cannot restore.
      const cleared = '{"signedOut":true}';
      await _writeDesktopStorage(_sessionKey, cleared);
      if (await _readDesktopStorage(_sessionKey) != cleared) {
        throw const GoogleDriveAuthException(
          'Google 로그아웃 기록을 저장하지 못했어요. 다시 시도해 주세요.',
        );
      }
      for (final key in [
        _accessTokenKey,
        _refreshTokenKey,
        _expiresAtKey,
        _emailKey,
        _displayNameKey,
      ]) {
        await _deleteDesktopStorage(key);
      }
    });
  }

  Future<void> _openSystemBrowser(Uri uri) async {
    final url = uri.toString();
    if (Platform.isWindows) {
      await Process.start('rundll32', [
        'url.dll,FileProtocolHandler',
        url,
      ], mode: ProcessStartMode.detached);
      return;
    }
    if (Platform.isMacOS) {
      await Process.start('open', [url], mode: ProcessStartMode.detached);
      return;
    }
    await Process.start('xdg-open', [url], mode: ProcessStartMode.detached);
  }

  Future<void> _writeBrowserResponse(
    HttpRequest request,
    String message,
  ) async {
    request.response.headers.contentType = ContentType.html;
    request.response.write(
      '<!doctype html><html lang="ko"><head><meta charset="utf-8">'
      '<title>Daily</title></head><body>'
      '<p style="font-family: sans-serif; font-size: 16px;">'
      '${htmlEscape.convert(message)}'
      '</p></body></html>',
    );
    await request.response.close();
  }

  String _randomUrlSafeString(int byteLength) {
    final random = Random.secure();
    final bytes = List<int>.generate(byteLength, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  String _pkceChallenge(String verifier) {
    final digest = sha256.convert(utf8.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  void _setCurrentUser(GoogleSignInAccount? user) {
    _restoredAndroidAccount = null;
    _restoredAndroidSubject = null;
    if (_currentUser?.id != user?.id) {
      _defaultAuthorizationAccountId = null;
    }
    _currentUser = user;
    _accountController.add(_toDriveAccount(user));
  }

  void _setDesktopAccount(GoogleDriveAccount? account) {
    _desktopAccount = account;
    _accountController.add(account);
  }

  GoogleDriveAccount? _toDriveAccount(GoogleSignInAccount? user) {
    if (user == null) {
      return null;
    }
    return GoogleDriveAccount(email: user.email, displayName: user.displayName);
  }

  String _googleSignInDetailText(GoogleSignInException error) {
    final description = error.description;
    final details = error.details;
    return [
      if (description != null && description.trim().isNotEmpty)
        description.trim(),
      if (details != null) '$details',
    ].join(' / ');
  }

  static const _androidClientConfigurationMessage =
      'Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.';

  String _googleSignInMessage(GoogleSignInException error) {
    if (_isMissingAuthorizationCredential(error)) {
      return '기기에 저장된 Google 계정의 Drive 권한을 확인하지 못했어요. 계정 상태를 확인한 뒤 다시 연결해 주세요.';
    }
    final detailText = _googleSignInDetailText(error);

    final hasKeychainError = detailText.toLowerCase().contains('keychain');
    final isApiConsoleRegistrationError = detailText.contains(
      'UNREGISTERED_ON_API_CONSOLE',
    );

    if (isApiConsoleRegistrationError && !Platform.isIOS && !Platform.isMacOS) {
      return _androidClientConfigurationMessage;
    }

    return switch (error.code) {
      GoogleSignInExceptionCode.canceled => 'Google Drive 연결을 취소했어요.',
      GoogleSignInExceptionCode.clientConfigurationError =>
        Platform.isIOS || Platform.isMacOS
            ? _appleClientConfigurationMessage
            : _androidClientConfigurationMessage,
      GoogleSignInExceptionCode.providerConfigurationError =>
        Platform.isMacOS && hasKeychainError
            ? _macosKeychainConfigurationMessage
            : '기기의 Google 설정 문제로 연결하지 못했어요. Google Play 서비스와 계정 상태를 확인해 주세요.',
      GoogleSignInExceptionCode.uiUnavailable =>
        'Google Drive 연결 화면을 열지 못했어요. 앱을 다시 열고 연결 버튼을 눌러 주세요.',
      _ => 'Google Drive에 연결하지 못했어요. 다시 시도해 주세요.',
    };
  }

  bool _isCredentialClearFailure(PlatformException error) {
    final code = error.code.toLowerCase();
    final message = error.message?.toLowerCase() ?? '';
    return code.contains('clear') || message.contains('clear failed');
  }

  bool _isMissingSecureStorageEntitlement(PlatformException error) {
    final code = error.code.toLowerCase();
    final message = error.message?.toLowerCase() ?? '';
    final details = error.details?.toString().toLowerCase() ?? '';
    return code.contains('-34018') ||
        message.contains('-34018') ||
        message.contains('entitlement') ||
        details.contains('-34018');
  }

  String _platformAuthMessage(PlatformException error) {
    if (_isCredentialClearFailure(error)) {
      return 'Google 계정 상태를 준비하지 못했어요. 앱을 다시 열고 연결 버튼을 눌러 주세요.';
    }
    debugPrint('Google Drive sign-in failed: ${error.code}');
    final detail = [
      if (error.code.trim().isNotEmpty) error.code,
      if (error.message != null && error.message!.trim().isNotEmpty)
        error.message!.trim(),
    ].join(' / ');
    if (Platform.isMacOS && detail.toLowerCase().contains('keychain')) {
      return _macosKeychainConfigurationMessage;
    }
    if ((Platform.isIOS || Platform.isMacOS) &&
        (detail.contains('No active configuration') ||
            detail.contains('GIDClientID'))) {
      return _appleClientConfigurationMessage;
    }
    return switch (error.code) {
      'busy' => 'Google 로그인이 이미 진행 중이에요.',
      'presentation_failed' => 'Google 로그인 창을 열지 못했어요. 다시 시도해 주세요.',
      _ => 'Google Drive에 연결하지 못했어요. 다시 시도해 주세요.',
    };
  }
}

class GoogleDriveAuthException implements Exception {
  const GoogleDriveAuthException(this.message, {this.timedOut = false});

  final String message;

  /// An auth step did not answer in time (e.g. while the app was inactive),
  /// could not reach the network or hit a Google outage, as opposed to a
  /// rejected or missing authorization. Such a failure is worth retrying.
  final bool timedOut;

  @override
  String toString() => message;
}

class _DesktopCodeResponse {
  const _DesktopCodeResponse({
    required this.code,
    required this.redirectUri,
    required this.codeVerifier,
  });

  final String code;
  final String redirectUri;
  final String codeVerifier;
}

class _DesktopTokens {
  const _DesktopTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;

  bool get needsRefresh =>
      accessToken.isEmpty ||
      expiresAt.isBefore(
        DateTime.now().toUtc().add(const Duration(minutes: 1)),
      );
}
