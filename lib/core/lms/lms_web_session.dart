import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:html/dom.dart' show Document;
import 'package:html/parser.dart' as html;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'lms_models.dart';
import 'lms_learning_report_client.dart';
import 'lms_credentials_store.dart';
import 'lms_school.dart';

enum LmsWebSessionError {
  authenticationRequired,
  network,
  invalidResponse,
  unsupported,
  busy,
  hostUnavailable,
  viewUnavailable,
  viewMismatch,
  viewAmbiguous,
  scriptUnavailable,
  disallowedRequest,
  secureStorage,
}

/// Deliberately contains no response body, URL query, cookie, or platform error.
class LmsWebSessionException implements Exception {
  const LmsWebSessionException(this.code, {this.failure});
  final LmsWebSessionError code;

  /// The exact failure point, when the coarse [code] would merge distinct ones.
  final LmsLoginFailure? failure;
  @override
  String toString() => 'LmsWebSessionException(${code.name})';
}

/// Fixed diagnostic categories only; never expose school/native exception text.
enum LmsLoginFailure {
  network,
  timedOut,
  additionalAuthentication,
  credentialsRejected,
  accountLocked,
  passwordExpired,
  accountMismatch,
  unsupportedForm,
  authenticationUnconfirmed,
  invalidResponse,
  hostUnavailable,
  viewUnavailable,
  scriptUnavailable,
  busy,
  secureStorage,
  certificate,
  serverRejected,
  // Distinct failure points that used to merge into the codes above (#1254).
  // Codes are sent to the server and must stay stable; add, never rename.
  sessionClosed,
  sessionGenerationChanged,
  sessionReplaced,
  sessionNotAuthenticated,
  loginSessionMissing,
  controllerSessionMissing,
  restoreRootPrincipalMismatch,
  restoredSessionRejected,
  noStoredCookies,
  readRedirect,
  readUnauthorized,
  readOriginChanged,
  readLoginForm,
  readPrincipalMismatch,
  parsedLoginForm,
  persistPrincipalMissing,
  persistCookiesMissing,
  unsupportedSchool,
  webviewRuntimeMissing,
  requestNotAllowed,
  nativeViewMissing,
  nativeMarkerMissing,
  nativeViewAmbiguous,
  nativeStoreError,
  bindViewMissing,
  bindOriginChanged,
  bindScriptResultInvalid,
  cookieStoreNotBound,
  cookieWriteRejected,
  verifyViewMissing,
  verifyUrlMissing,
  rootOriginChanged,
  rootUnrecognized,
  rootRejectionUnclear,
  readRejectedRootValid,
  readResultInvalid,
  readReasonUnknown,
  readStatusInvalid,
  readUrlInvalid,
  quizPasswordPrompt,
  readPageUnrecognized,
  busyAutomatic,
  automaticLoginPaused,
  loginBlockedByRejectedIdentity,
  unknown;

  /// Plain-language text shown to people (#1255). The switch has no default, so
  /// a new failure code does not compile until it has a sentence. It is a
  /// translation key: show it through `tr`/`text`. Never put account values or
  /// school text in it; the code name sent to the server is separate.
  String get message => switch (this) {
    network => '학교 서버에 연결하지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.',
    timedOut => '학교 로그인 확인이 너무 오래 걸렸어요. 잠시 후 다시 시도해 주세요.',
    additionalAuthentication =>
      '학교에서 추가 확인을 요구했어요. 학교 로그인 화면에서 직접 로그인해 확인을 마쳐 주세요.',
    credentialsRejected =>
      '아이디나 비밀번호가 맞지 않는다고 학교에서 알려 왔어요. 저장된 로그인 정보를 확인해 고쳐 주세요.',
    accountLocked =>
      '학교에서 로그인이 잠시 제한됐다고 알려 왔어요. 학교 안내에 따라 제한을 푼 뒤에 다시 로그인해 주세요.',
    passwordExpired =>
      '학교에서 비밀번호를 바꿔 달라고 해요. 학교 사이트에서 바꾼 뒤 저장된 로그인 정보도 고쳐 주세요.',
    accountMismatch => '연결해 둔 학교 계정과 다른 계정으로 로그인했어요. 연결해 둔 계정으로 로그인해 주세요.',
    unsupportedForm =>
      '이 학교의 로그인 방식은 앱에서 자동으로 처리할 수 없어요. 학교 로그인 화면에서 직접 로그인해 주세요.',
    authenticationUnconfirmed =>
      '학교에서 로그인이 끝났다는 확인을 받지 못했어요. 학교 계정으로 다시 로그인해 주세요.',
    hostUnavailable =>
      '앱 화면이 아직 준비되지 않아 로그인 화면을 열지 못했어요. 앱을 화면에 띄운 뒤 다시 시도해 주세요.',
    scriptUnavailable => '학교 로그인 화면을 확인하지 못했어요. 로그인 화면을 다시 열어 주세요.',
    busy || busyAutomatic => '다른 학교 로그인이 진행 중이에요. 끝난 뒤에 다시 시도해 주세요.',
    secureStorage => '이 기기에서 저장된 로그인 정보를 읽거나 저장하지 못했어요. 기기 잠금을 풀고 다시 시도해 주세요.',
    certificate => '학교 서버의 보안 정보를 확인하지 못했어요. 인터넷 연결과 기기 날짜를 확인해 주세요.',
    serverRejected => '학교 서버가 요청을 받아 주지 않았어요. 잠시 후 다시 시도해 주세요.',
    invalidResponse ||
    rootUnrecognized ||
    rootRejectionUnclear ||
    readRejectedRootValid ||
    readResultInvalid ||
    readReasonUnknown ||
    readStatusInvalid ||
    readUrlInvalid ||
    readPageUnrecognized ||
    bindScriptResultInvalid =>
      '학교 화면이 예상과 달라 로그인 상태를 확인하지 못했어요. 잠시 후 다시 시도해 주세요.',
    bindOriginChanged ||
    rootOriginChanged => '학교가 다른 주소로 안내해서 로그인을 확인하지 못했어요. 잠시 후 다시 시도해 주세요.',
    nativeStoreError ||
    cookieWriteRejected => '이 기기에서 학교 로그인 정보를 다루지 못했어요. 앱을 다시 켠 뒤 로그인해 주세요.',
    viewUnavailable ||
    nativeViewMissing ||
    nativeMarkerMissing ||
    nativeViewAmbiguous ||
    bindViewMissing ||
    cookieStoreNotBound ||
    verifyViewMissing ||
    verifyUrlMissing => '학교 로그인 화면과 연결하지 못했어요. 로그인 화면을 닫고 다시 열어 주세요.',
    readRedirect ||
    readUnauthorized ||
    readLoginForm ||
    parsedLoginForm => '일정을 가져오는 중에 학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.',
    sessionNotAuthenticated ||
    controllerSessionMissing => '학교에 로그인되어 있지 않아요. 학교 계정으로 로그인해 주세요.',
    sessionClosed => '학교 로그인이 이미 끝난 상태예요. 학교 계정으로 다시 로그인해 주세요.',
    sessionGenerationChanged =>
      '로그아웃했거나 계정이 바뀌어서 학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.',
    sessionReplaced => '다른 로그인이 새로 시작되어 이전 로그인이 닫혔어요. 학교 계정으로 다시 로그인해 주세요.',
    loginSessionMissing => '로그인은 마쳤지만 학교 로그인 상태를 찾지 못했어요. 학교 계정으로 다시 로그인해 주세요.',
    restoreRootPrincipalMismatch =>
      '저장해 둔 로그인이 다른 학교 계정의 것이라 쓰지 않았어요. 연결해 둔 계정으로 다시 로그인해 주세요.',
    restoredSessionRejected =>
      '저장해 둔 학교 로그인을 학교에서 받아 주지 않았어요. 학교 계정으로 다시 로그인해 주세요.',
    noStoredCookies => '저장된 학교 로그인 기록이 없어요. 학교 계정으로 로그인해 주세요.',
    readOriginChanged => '학교가 다른 주소로 안내해서 일정을 가져오지 않았어요. 학교 계정으로 다시 로그인해 주세요.',
    readPrincipalMismatch =>
      '다른 학교 계정으로 로그인되어 있어서 일정을 가져오지 않았어요. 연결해 둔 계정으로 다시 로그인해 주세요.',
    persistPrincipalMissing =>
      '로그인한 계정을 확인하지 못해서 로그인을 저장하지 못했어요. 학교 계정으로 다시 로그인해 주세요.',
    persistCookiesMissing => '로그인은 됐지만 로그인 상태를 저장하지 못했어요. 학교 계정으로 다시 로그인해 주세요.',
    unsupportedSchool => '이 학교 계정 정보는 앱에서 쓸 수 없는 값이에요. 학교를 다시 선택해 로그인해 주세요.',
    webviewRuntimeMissing =>
      '이 컴퓨터에는 로그인 화면을 보여 줄 구성 요소가 없어요. 필요한 구성 요소를 설치한 뒤 다시 열어 주세요.',
    requestNotAllowed => '앱이 열 수 없는 학교 페이지라서 불러오지 않았어요. 같은 일이 계속되면 문의해 주세요.',
    automaticLoginPaused =>
      '자동 로그인을 잠시 멈췄어요. 비밀번호와 추가 확인 여부를 살펴본 뒤 로그인 정보를 다시 저장해 주세요.',
    loginBlockedByRejectedIdentity =>
      '이전에 학교에서 받아 주지 않은 로그인 정보라서 자동 로그인을 하지 않았어요. 로그인 정보를 고쳐 다시 저장해 주세요.',
    quizPasswordPrompt => '퀴즈에 별도 비밀번호가 필요해서 불러오지 못했어요. 학교 사이트에서 직접 확인해 주세요.',
    unknown => '로그인 중 문제가 생겼는데 원인은 알 수 없어요. 잠시 후 다시 시도해 주세요.',
  };

  /// Shown when sync needs a new sign-in but no reason was recorded.
  static const needsLoginDefaultMessage = '학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.';

  static LmsLoginFailure fromError(Object error) {
    if (error is WebResourceError) {
      if (error.type == WebResourceErrorType.TIMEOUT) return timedOut;
      if ({
        WebResourceErrorType.FAILED_SSL_HANDSHAKE,
        WebResourceErrorType.SECURE_CONNECTION_FAILED,
        WebResourceErrorType.SERVER_CERTIFICATE_HAS_BAD_DATE,
        WebResourceErrorType.SERVER_CERTIFICATE_HAS_UNKNOWN_ROOT,
        WebResourceErrorType.SERVER_CERTIFICATE_NOT_YET_VALID,
        WebResourceErrorType.SERVER_CERTIFICATE_UNTRUSTED,
        WebResourceErrorType.CLIENT_CERTIFICATE_REJECTED,
        WebResourceErrorType.CLIENT_CERTIFICATE_REQUIRED,
      }.contains(error.type)) {
        return certificate;
      }
      return network;
    }
    if (error is TimeoutException) return timedOut;
    if (error is HandshakeException) return certificate;
    if (error is SocketException || error is HttpException) return network;
    if (error is! LmsWebSessionException) return unknown;
    return error.failure ??
        switch (error.code) {
          LmsWebSessionError.network => network,
          LmsWebSessionError.secureStorage => secureStorage,
          LmsWebSessionError.authenticationRequired =>
            authenticationUnconfirmed,
          LmsWebSessionError.invalidResponse => invalidResponse,
          LmsWebSessionError.unsupported ||
          LmsWebSessionError.disallowedRequest => unsupportedForm,
          LmsWebSessionError.busy => busy,
          LmsWebSessionError.hostUnavailable => hostUnavailable,
          LmsWebSessionError.scriptUnavailable => scriptUnavailable,
          LmsWebSessionError.viewUnavailable ||
          LmsWebSessionError.viewMismatch ||
          LmsWebSessionError.viewAmbiguous => viewUnavailable,
        };
  }

  /// A sync error that ended in `needsLogin`; a school page that turned into a
  /// login form is its own point, not a session error.
  static LmsLoginFailure fromSyncError(Object error) =>
      error is LmsWebSessionException ? fromError(error) : parsedLoginForm;

  static LmsLoginFailure fromSchoolCode(Object? code) => switch (code) {
    'additionalAuthentication' => additionalAuthentication,
    'credentialsRejected' => credentialsRejected,
    'accountLocked' => accountLocked,
    'passwordExpired' => passwordExpired,
    _ => unsupportedForm,
  };
}

/// Bounded, nonsecret evidence for diagnosing the point of authentication loss.
/// Never add principal IDs, URLs, headers, cookies, or response text here.
enum LmsAuthenticationReason {
  readRedirect,
  readUnauthorized,
  readOriginChanged,
  readLoginForm,
  readPrincipalMismatch,
  rootLoginForm,
  rootPrincipalMismatch,
  rootUnrecognized,
  rootOriginChanged,
  rootAccepted,
  recoveryStarted,
  finalRootValidationStarted,
  snapshotRestoreStarted,
  recoverySucceeded,
  credentialsDiscarded,
  refreshConfirmed,
  closed,
  automaticLoginStarted,
  automaticHeadlessReady,
  automaticStoreBound,
  automaticEntryLoaded,
  automaticCredentialsSubmitted,
  automaticLoginChallenge,
}

class LmsAuthenticationDiagnostic {
  const LmsAuthenticationDiagnostic({
    required this.reason,
    required this.occurredAt,
    required this.generation,
  });
  final LmsAuthenticationReason reason;
  final DateTime occurredAt;
  final int generation;
}

/// Separate navigation permissions from the much narrower automatic read API.
class LmsWebRequestPolicy {
  const LmsWebRequestPolicy(this.baseUrl);
  final Uri baseUrl;

  bool isSchoolOrigin(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host == baseUrl.host &&
      uri.port == 443 &&
      uri.userInfo.isEmpty;

  bool allowsRead(Uri uri) {
    if (!isSchoolOrigin(uri) || uri.fragment.isNotEmpty) return false;
    if (uri.queryParametersAll.values.any((values) => values.length != 1)) {
      return false;
    }
    switch (uri.path) {
      case '/':
        return !uri.hasQuery;
      case '/mod/assign/index.php':
      case '/mod/quiz/index.php':
      case '/mod/quiz/view.php':
      case '/course/view.php':
      case '/report/ubcompletion/user_progress.php':
        return uri.queryParameters.length == 1 &&
            RegExp(r'^[1-9][0-9]*$').hasMatch(uri.queryParameters['id'] ?? '');
      default:
        // Only the quiz detail above is opened, to read its attempt state; the
        // school may record that as a view (#1451). Other detail, completion,
        // media, grade and token routes are never opened.
        return false;
    }
  }

  bool allowsLoginNavigation(Uri uri) {
    if (uri.toString() == 'about:blank') return true;
    final domain = LmsSchool.byHost(baseUrl.host)?.domain;
    return domain != null &&
        uri.scheme == 'https' &&
        uri.port == 443 &&
        uri.userInfo.isEmpty &&
        (uri.host == domain || uri.host.endsWith('.$domain'));
  }

  /// This link refers to the signed-in user's own preferences, not classmates.
  String? principalFromHtml(String source) =>
      principalFromDocument(html.parse(source));

  String? principalFromDocument(Document document) {
    if (document.querySelector('input[type="password"]') != null) return null;
    final ids = <String>{};
    for (final anchor in document.querySelectorAll('a[href]')) {
      final uri = resolveLmsLink(baseUrl, anchor.attributes['href']!);
      if (uri == null || !isSchoolOrigin(uri) || uri.path != '/user/edit.php') {
        continue;
      }
      final id = uri.queryParameters['id'];
      if (id != null && RegExp(r'^[1-9][0-9]*$').hasMatch(id)) ids.add(id);
    }
    return ids.length == 1 ? ids.single : null;
  }
}

/// Only Daily's embedded school browser is used. System browser data is never
/// accessed. The platform cookie manager is shared within this app, so school
/// sessions are activated serially and cleared when changing owner or school.
class LmsWebSession extends ChangeNotifier {
  LmsWebSession({
    required String ownerId,
    required this.schoolId,
    FlutterSecureStorage? secureStorage,
    this.verificationCallTimeout = const Duration(seconds: 15),
  }) : ownerId = ownerId.trim().toLowerCase(),
       _storage = secureStorage ?? const FlutterSecureStorage() {
    if (this.ownerId.isEmpty || LmsSchool.of(schoolId) == null) {
      throw const LmsWebSessionException(
        LmsWebSessionError.unsupported,
        failure: LmsLoginFailure.unsupportedSchool,
      );
    }
  }

  final String ownerId;
  final String schoolId;

  /// Limit for each browser or cookie-store call of a login check. Longer
  /// than the check script's own 10 second fetch limit.
  final Duration verificationCallTimeout;
  final FlutterSecureStorage _storage;
  static LmsWebSession? _active;
  static Future<void> _activationTail = Future<void>.value();
  Future<void> _readTail = Future<void>.value();
  Future<void>? _preparing;
  Future<String?>? _verification;
  Future<void>? _closing;
  HeadlessInAppWebView? _headless;
  InAppWebViewController? _controller;
  WebViewEnvironment? _environment;
  InAppWebViewKeepAlive? _keepAlive;
  String? _principalId;
  String? _expectedPrincipal;
  String? _lastPersistedAuthentication;
  LmsHtmlPage? _verifiedDashboard;
  DateTime? _verifiedDashboardAt;
  DateTime? _lastPageLoadedAt;
  int? _verifiedDashboardGeneration;
  int _generation = 0;
  int? _authenticationRejectedGeneration;
  LmsAuthenticationReason? _authenticationRejectedReason;
  final _authenticationDiagnostics = <LmsAuthenticationDiagnostic>[];
  bool _loginVisible = false;
  LmsLoginFailure? _lastAutomaticLoginFailure;
  bool _automaticLoginSubmitted = false;

  /// Whether the last [loginAutomatically] sent the password to the school, or
  /// may have done so before the page stopped answering.
  bool get automaticLoginSubmitted => _automaticLoginSubmitted;
  LmsLoginFailure? get lastAutomaticLoginFailure => _lastAutomaticLoginFailure;
  bool get hasPrincipalMismatch =>
      _authenticationRejectedReason ==
      LmsAuthenticationReason.rootPrincipalMismatch;
  bool _automaticLogin = false;
  bool _automaticLoginChallenge = false;
  bool _keptAlive = false;
  bool _disposed = false;
  bool _nativeCookieBound = false;
  // Binds that outlived their limit, one token each so an older bind finishing
  // cannot hide a newer one: close still sends `clear`, which makes the native
  // side drop them instead of registering this view's store late.
  final _unsettledNativeBinds = <Object>{};
  bool _authenticationRecoveryPending = false;
  bool _authenticationRecoveryAttempted = false;
  Completer<void>? _pageLoaded;
  static const _cookieChannel = MethodChannel('daily/lms_cookie_store');
  bool get _usesAppleStore => Platform.isIOS || Platform.isMacOS;
  final Set<Uri> _visitedLoginUrls = {};

  LmsSchool get school => LmsSchool.of(schoolId)!;
  Uri get baseUrl => school.baseUrl;
  LmsWebRequestPolicy get policy => LmsWebRequestPolicy(baseUrl);
  String? get principalId => _principalId;
  String? get storedPrincipalId => _expectedPrincipal;
  int get generation => _generation;
  List<LmsAuthenticationDiagnostic> get authenticationDiagnostics =>
      List.unmodifiable(_authenticationDiagnostics);
  bool get isAuthenticated =>
      !_disposed && _principalId != null && identical(_active, this);
  bool get isLoginVisible => _loginVisible;
  HeadlessInAppWebView? get headlessView => _headless;
  WebViewEnvironment? get webViewEnvironment => _environment;
  InAppWebViewKeepAlive get keepAlive => _keepAlive ??= InAppWebViewKeepAlive();
  Uri get loginUrl => baseUrl.resolve('/login.php');
  String get _ownerKey =>
      sha256.convert(utf8.encode('$ownerId\n$schoolId')).toString();
  static const _storageKeyPrefix = 'daily.lms.session.v1.';
  String get _storageKey => '$_storageKeyPrefix$_ownerKey';

  /// Deletes the stored session of every account and school on this device,
  /// including ones no [LmsWebSession] was created for in this run.
  static Future<void> deleteStoredSessions({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) async {
    for (final key in (await storage.readAll()).keys.toList()) {
      if (key.startsWith(_storageKeyPrefix)) await storage.delete(key: key);
    }
  }

  CookieManager get _cookies =>
      CookieManager.instance(webViewEnvironment: _environment);

  InAppWebViewSettings get webViewSettings => buildLmsWebViewSettings(
    isAndroid: Platform.isAndroid,
    isIOS: Platform.isIOS,
  );

  /// iPhone WKWebView·Android WebView는 기본이 모바일이라 학교 모바일 로그인 화면이 열린다.
  /// Android는 DESKTOP이 UA의 Mobile·Android 표기를 지우고 wide viewport를 켠다.
  /// macOS·Windows는 기본이 데스크톱이라 지정하지 않는다.
  @visibleForTesting
  static InAppWebViewSettings buildLmsWebViewSettings({
    required bool isAndroid,
    required bool isIOS,
  }) => InAppWebViewSettings(
    preferredContentMode: isIOS || isAndroid
        ? UserPreferredContentMode.DESKTOP
        : null,
    javaScriptEnabled: true,
    incognito: !isAndroid,
    useShouldOverrideUrlLoading: true,
    supportMultipleWindows: true,
    javaScriptCanOpenWindowsAutomatically: true,
    mediaPlaybackRequiresUserGesture: true,
    cacheEnabled: false,
    saveFormData: false,
    sharedCookiesEnabled: false,
    isInspectable: false,
    allowFileAccess: false,
    allowContentAccess: false,
  );

  Future<bool> hasStoredSession() async {
    _checkNotRetired();
    final startedGeneration = _generation;
    final data = await _readStored();
    _checkLifecycle(startedGeneration);
    _expectedPrincipal = data?['principal'] as String?;
    return data != null && (data['cookies'] as List).isNotEmpty;
  }

  Future<Map<String, dynamic>?> _readStored() async {
    final value = await _storage.read(key: _storageKey);
    if (value == null) return null;
    try {
      final data = jsonDecode(value);
      if (data is Map<String, dynamic> &&
          data['owner'] == ownerId &&
          data['school'] == schoolId &&
          data['principal'] is String &&
          RegExp(r'^[1-9][0-9]*$').hasMatch(data['principal'] as String) &&
          data['cookies'] is List) {
        return data;
      }
    } on FormatException {
      /* Expired or incompatible local material. */
    }
    await _storage.delete(key: _storageKey);
    return null;
  }

  Future<void> _activate() async {
    _checkNotRetired();
    if (identical(_active, this)) return;
    final startingGeneration = _generation;
    final previous = _activationTail;
    final done = Completer<void>();
    _activationTail = done.future;
    await previous;
    try {
      if (_disposed || startingGeneration != _generation) {
        throw LmsWebSessionException(
          LmsWebSessionError.authenticationRequired,
          failure: _disposed
              ? LmsLoginFailure.sessionClosed
              : LmsLoginFailure.sessionGenerationChanged,
        );
      }
      if (identical(_active, this)) return;
      await _active?.close();
      _checkLifecycle(startingGeneration);
      if (Platform.isWindows) {
        final version = await WebViewEnvironment.getAvailableVersion();
        _checkLifecycle(startingGeneration);
        if (version == null) {
          throw const LmsWebSessionException(
            LmsWebSessionError.unsupported,
            failure: LmsLoginFailure.webviewRuntimeMissing,
          );
        }
        final directory = await getApplicationSupportDirectory();
        _checkLifecycle(startingGeneration);
        _environment = await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(
            userDataFolder: '${directory.path}/lms-webview/$_ownerKey',
          ),
        );
      }
      if (_disposed || startingGeneration != _generation) {
        await _environment?.dispose();
        _environment = null;
        throw LmsWebSessionException(
          LmsWebSessionError.authenticationRequired,
          failure: _disposed
              ? LmsLoginFailure.sessionClosed
              : LmsLoginFailure.sessionGenerationChanged,
        );
      }
      _active = this;
      try {
        await _clearSchoolCookies();
      } catch (_) {
        // Another try has to clear them again instead of taking this one as
        // ready (#1540).
        await _environment?.dispose();
        _environment = null;
        if (identical(_active, this)) _active = null;
        rethrow;
      }
      _checkGeneration(startingGeneration);
    } finally {
      done.complete();
    }
  }

  /// No stored credentials means no native view is created during app startup.
  Future<void> prepare() {
    _checkNotRetired();
    if (isAuthenticated || _loginVisible) return Future<void>.value();
    return _preparing ??= _prepare().whenComplete(() => _preparing = null);
  }

  Future<void> _prepare() async {
    final startedGeneration = _generation;
    final data = await _readStored();
    _checkLifecycle(startedGeneration);
    if (data == null) return;
    _expectedPrincipal = data['principal'] as String;
    if ((data['cookies'] as List).isEmpty) return;
    try {
      await _activate();
      _checkGeneration(startedGeneration);
      if (_authenticationRecoveryAttempted &&
          _controller != null &&
          _authenticationRejectedReason !=
              LmsAuthenticationReason.rootLoginForm) {
        // Later lifecycle retries must not overwrite a live store after an
        // inconclusive root response either.
        if (await _validateCurrentStore()) return;
        if (_authenticationRejectedReason ==
            LmsAuthenticationReason.rootPrincipalMismatch) {
          await _discardAuthentication();
          throw const LmsWebSessionException(
            LmsWebSessionError.authenticationRequired,
            failure: LmsLoginFailure.restoreRootPrincipalMismatch,
          );
        }
      }
      final restoreGeneration = _generation;
      await _startHeadless();
      _checkGeneration(restoreGeneration);
      await _bindCookieStore();
      _checkGeneration(restoreGeneration);
      await _restoreCookies(data['cookies'] as List);
      _checkGeneration(restoreGeneration);
      await _reloadRoot();
      _checkGeneration(restoreGeneration);
      if (await verifyAuthentication() == null) {
        // Only a rejected root identity in this still-current lifecycle proves
        // these restored credentials unusable. View setup and cancellation do
        // not constitute a school authentication result.
        if (!_disposed &&
            identical(_active, this) &&
            _authenticationRejectedGeneration == _generation) {
          await _discardAuthentication();
        }
        throw const LmsWebSessionException(
          LmsWebSessionError.authenticationRequired,
          failure: LmsLoginFailure.restoredSessionRejected,
        );
      }
    } on LmsWebSessionException {
      await _discardUnboundHeadless();
      rethrow;
    } catch (_) {
      await _discardUnboundHeadless();
      throw const LmsWebSessionException(LmsWebSessionError.network);
    }
  }

  /// A read rejected by the server gets one restoration of Daily's own saved
  /// session. This neither opens an SSO route nor submits credentials. A server-
  /// revoked session still requires an explicit school login.
  Future<bool> recoverAuthentication() async {
    _checkNotRetired();
    if (!_authenticationRecoveryPending || _loginVisible) return false;
    _authenticationRecoveryPending = false;
    _authenticationRecoveryAttempted = true;
    _recordAuthentication(LmsAuthenticationReason.recoveryStarted);
    // A read can redirect while rotating an otherwise valid cookie. Validate
    // the live private store before replacing it with an older saved snapshot.
    if (await _validateCurrentStore()) {
      _recordAuthentication(LmsAuthenticationReason.recoverySucceeded);
      return isAuthenticated;
    }
    if (_authenticationRejectedReason ==
        LmsAuthenticationReason.rootPrincipalMismatch) {
      await _discardAuthentication();
      return false;
    }
    _recordAuthentication(LmsAuthenticationReason.snapshotRestoreStarted);
    await prepare();
    if (isAuthenticated) {
      _recordAuthentication(LmsAuthenticationReason.recoverySucceeded);
    }
    return isAuthenticated;
  }

  Future<bool> _validateCurrentStore() async {
    final startedGeneration = _generation;
    await _reloadRoot();
    _checkGeneration(startedGeneration);
    if (await verifyAuthentication() != null) return true;
    // Verification itself advances the generation on an explicit rejection.
    // A concurrent close/owner change clears this evidence and must stop here.
    if (_disposed ||
        !identical(_active, this) ||
        _authenticationRejectedGeneration != _generation) {
      throw const LmsWebSessionException(
        LmsWebSessionError.authenticationRequired,
        failure: LmsLoginFailure.sessionGenerationChanged,
      );
    }
    if (_authenticationRejectedReason !=
            LmsAuthenticationReason.rootLoginForm &&
        _authenticationRejectedReason !=
            LmsAuthenticationReason.rootPrincipalMismatch) {
      throw const LmsWebSessionException(
        LmsWebSessionError.invalidResponse,
        failure: LmsLoginFailure.rootRejectionUnclear,
      );
    }
    return false;
  }

  /// A root check alone does not replenish the retry budget. Only the owning
  /// controller's successful complete sync pass permits a later recovery.
  void acknowledgeSuccessfulRefresh() {
    if (!isAuthenticated || _loginVisible) return;
    _authenticationRecoveryAttempted = false;
    _authenticationRecoveryPending = false;
    _recordAuthentication(LmsAuthenticationReason.refreshConfirmed);
  }

  void _recordAuthentication(LmsAuthenticationReason reason) {
    _authenticationDiagnostics.add(
      LmsAuthenticationDiagnostic(
        reason: reason,
        occurredAt: DateTime.now().toUtc(),
        generation: _generation,
      ),
    );
    if (_authenticationDiagnostics.length > 24) {
      _authenticationDiagnostics.removeAt(0);
    }
  }

  Future<void> _rejectReadAuthentication(LmsAuthenticationReason reason) async {
    _recordAuthentication(reason);
    if (_authenticationRecoveryAttempted) {
      _recordAuthentication(LmsAuthenticationReason.finalRootValidationStarted);
      if (await _validateCurrentStore()) {
        // A specific endpoint can reject access while the school root still
        // verifies this account. Stop this read without another activity retry
        // or deleting the independently validated session.
        throw const LmsWebSessionException(
          LmsWebSessionError.invalidResponse,
          failure: LmsLoginFailure.readRejectedRootValid,
        );
      }
      // The current root has explicitly rejected login or the expected user.
      // Unknown/network responses throw above and preserve stored material.
      await _discardAuthentication();
    } else {
      _authenticationRecoveryPending = true;
      _invalidate();
    }
  }

  Future<void> _discardAuthentication() async {
    _recordAuthentication(LmsAuthenticationReason.credentialsDiscarded);
    _authenticationRecoveryPending = false;
    final principal = _expectedPrincipal ?? _principalId;
    _invalidate();
    if (principal == null) {
      await _storage.delete(key: _storageKey);
      return;
    }
    // Retaining an identity is not retaining an authenticated session. It lets
    // the owner recognize their last successful data after expiry/restart.
    await _storage.write(
      key: _storageKey,
      value: jsonEncode({
        'owner': ownerId,
        'school': schoolId,
        'principal': principal,
        'cookies': const [],
      }),
    );
  }

  void _checkGeneration(int expected) {
    if (expected != _generation || _disposed || !identical(_active, this)) {
      throw LmsWebSessionException(
        LmsWebSessionError.authenticationRequired,
        failure: _disposed
            ? LmsLoginFailure.sessionClosed
            : expected != _generation
            ? LmsLoginFailure.sessionGenerationChanged
            : LmsLoginFailure.sessionReplaced,
      );
    }
  }

  void _checkNotRetired() {
    if (_disposed) {
      throw const LmsWebSessionException(
        LmsWebSessionError.authenticationRequired,
        failure: LmsLoginFailure.sessionClosed,
      );
    }
  }

  void _checkLifecycle(int expected) {
    _checkNotRetired();
    if (expected != _generation) {
      throw const LmsWebSessionException(
        LmsWebSessionError.authenticationRequired,
        failure: LmsLoginFailure.sessionGenerationChanged,
      );
    }
  }

  Future<void> _startHeadless() async {
    if (_controller != null) return;
    final startedGeneration = _generation;
    if (_usesAppleStore) {
      try {
        final available = await _cookieChannel.invokeMethod<bool>(
          'canStartHeadless',
          {'host': baseUrl.host},
        );
        _checkGeneration(startedGeneration);
        if (available != true) {
          throw const LmsWebSessionException(
            LmsWebSessionError.hostUnavailable,
          );
        }
      } on PlatformException catch (error) {
        throw _cookieStoreError(error);
      }
    }
    final loaded = Completer<void>();
    _pageLoaded = loaded;
    _headless = HeadlessInAppWebView(
      webViewEnvironment: _environment,
      initialUrlRequest: URLRequest(url: WebUri(baseUrl.toString())),
      initialSettings: webViewSettings,
      onWebViewCreated: (controller) {
        if (!_disposed &&
            startedGeneration == _generation &&
            identical(_active, this)) {
          _controller = controller;
        }
      },
      onLoadStop: (_, _) => pageLoadFinished(),
      onReceivedError: (_, request, error) {
        if (request.isForMainFrame == true) {
          if (_automaticLogin) {
            _lastAutomaticLoginFailure = LmsLoginFailure.fromError(error);
          }
          pageLoadFailed();
        }
      },
      onReceivedHttpError: (_, request, response) {
        if (request.isForMainFrame == true &&
            (response.statusCode ?? 0) >= 400) {
          if (_automaticLogin) {
            _lastAutomaticLoginFailure = LmsLoginFailure.serverRejected;
          }
          pageLoadFailed();
        }
      },
      shouldOverrideUrlLoading: (_, action) async {
        final uri = action.request.url?.uriValue;
        return uri != null &&
                ((_automaticLogin &&
                        (policy.isSchoolOrigin(uri) ||
                            uri.scheme == 'https' &&
                                uri.host == school.sso?.host &&
                                uri.port == 443 &&
                                uri.userInfo.isEmpty)) ||
                    policy.isSchoolOrigin(uri) &&
                        const {
                          '/',
                          '/login.php',
                          '/login/index.php',
                        }.contains(uri.path))
            ? NavigationActionPolicy.ALLOW
            : NavigationActionPolicy.CANCEL;
      },
      onJsAlert: (_, request) async {
        if (!_automaticLogin) return null;
        _automaticLoginChallenge = true;
        return JsAlertResponse(handledByClient: true);
      },
      onJsConfirm: (_, request) async {
        if (!_automaticLogin) return null;
        _automaticLoginChallenge = true;
        return JsConfirmResponse(
          handledByClient: true,
          action: JsConfirmResponseAction.CANCEL,
        );
      },
      onJsPrompt: (_, request) async {
        if (!_automaticLogin) return null;
        _automaticLoginChallenge = true;
        return JsPromptResponse(
          handledByClient: true,
          action: JsPromptResponseAction.CANCEL,
        );
      },
      onCreateWindow: (_, _) async => false,
    );
    try {
      // Attach the error handler before the first native page callback.
      final completion = loaded.future.timeout(const Duration(seconds: 25));
      await Future.wait<void>([
        completion,
        Future<void>.sync(() => _headless!.run()),
      ], eagerError: true);
    } catch (_) {
      await _headless?.dispose();
      _headless = null;
      _controller = null;
      throw const LmsWebSessionException(LmsWebSessionError.network);
    }
  }

  Future<void> _discardUnboundHeadless() async {
    final headless = _headless;
    if (headless == null || _nativeCookieBound || _keptAlive) return;
    try {
      await headless.dispose();
    } catch (_) {
      // Retain a failed disposal handle so close/a later retry can finish
      // cleanup. A detached view never authorizes another cookie store.
      return;
    }
    if (identical(_headless, headless)) {
      _headless = null;
      _controller = null;
      _pageLoaded = null;
    }
  }

  static LmsWebSessionException _cookieStoreError(PlatformException error) =>
      switch (error.code) {
        'school_view_missing' => const LmsWebSessionException(
          LmsWebSessionError.viewUnavailable,
          failure: LmsLoginFailure.nativeViewMissing,
        ),
        'school_marker_missing' => const LmsWebSessionException(
          LmsWebSessionError.viewMismatch,
          failure: LmsLoginFailure.nativeMarkerMissing,
        ),
        'school_view_ambiguous' => const LmsWebSessionException(
          LmsWebSessionError.viewAmbiguous,
          failure: LmsLoginFailure.nativeViewAmbiguous,
        ),
        'school_script_unavailable' => const LmsWebSessionException(
          LmsWebSessionError.scriptUnavailable,
        ),
        // Never include native messages/details, cookies, or the marker.
        _ => const LmsWebSessionException(
          LmsWebSessionError.invalidResponse,
          failure: LmsLoginFailure.nativeStoreError,
        ),
      };

  /// The visible login view can outlive its Flutter route through keepAlive.
  /// Its callbacks must still settle restoration loads after the route closes.
  void pageLoadFinished() {
    _lastPageLoadedAt = DateTime.now();
    final pending = _pageLoaded;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
  }

  void pageLoadFailed() {
    final pending = _pageLoaded;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(
        const LmsWebSessionException(LmsWebSessionError.network),
      );
    }
  }

  Future<void> _reloadRoot() async {
    final loaded = Completer<void>();
    _pageLoaded = loaded;
    final waiting = loaded.future.timeout(const Duration(seconds: 25));
    try {
      // Observe both immediately: a native load-failure callback can arrive
      // before loadUrl's method-channel Future settles.
      await Future.wait<void>([
        waiting,
        Future<void>.sync(
          () => _controller!.loadUrl(
            urlRequest: URLRequest(url: WebUri(baseUrl.toString())),
          ),
        ),
      ], eagerError: true);
    } catch (_) {
      throw const LmsWebSessionException(LmsWebSessionError.network);
    }
  }

  /// An unanswered call ends as a network failure, which keeps the stored
  /// session, instead of blocking close and manual login forever.
  Future<T> _bounded<T>(Future<T> call) => call.timeout(
    verificationCallTimeout,
    onTimeout: () =>
        throw const LmsWebSessionException(LmsWebSessionError.network),
  );

  Future<void> _bindCookieStore() async {
    if (!_usesAppleStore || _nativeCookieBound) return;
    final startedGeneration = _generation;
    _checkGeneration(startedGeneration);
    final controller = _controller;
    final uri = controller == null
        ? null
        : (await _bounded(controller.getUrl()))?.uriValue;
    _checkGeneration(startedGeneration);
    if (controller == null || uri == null) {
      throw const LmsWebSessionException(
        LmsWebSessionError.viewUnavailable,
        failure: LmsLoginFailure.bindViewMissing,
      );
    }
    if (!policy.isSchoolOrigin(uri)) {
      throw const LmsWebSessionException(
        LmsWebSessionError.invalidResponse,
        failure: LmsLoginFailure.bindOriginChanged,
      );
    }
    final marker = 'daily-lms-${const Uuid().v4()}';
    final result = await _bounded(
      controller.callAsyncJavaScript(
        functionBody:
            'const previous = window.name; window.name = marker; return previous;',
        arguments: {'marker': marker},
      ),
    );
    final originalName = result?.value;
    if (result?.error != null) {
      throw const LmsWebSessionException(LmsWebSessionError.scriptUnavailable);
    }
    if (originalName is! String) {
      throw const LmsWebSessionException(
        LmsWebSessionError.invalidResponse,
        failure: LmsLoginFailure.bindScriptResultInvalid,
      );
    }
    try {
      _checkGeneration(startedGeneration);
      // A bind answered after the limit still marks this view's store as
      // bound, so close clears it; a closed view is left alone.
      final bind = Object();
      _unsettledNativeBinds.add(bind);
      await _bounded(
        _cookieChannel
            .invokeMethod<bool>('bind', {
              'marker': marker,
              'host': baseUrl.host,
            })
            .then((bound) {
              if (identical(_controller, controller)) {
                _nativeCookieBound = bound == true;
              }
            })
            .whenComplete(() => _unsettledNativeBinds.remove(bind)),
      );
      // Keep the native binding flag even if retirement happened during bind;
      // close awaits this operation, then clears that exact dedicated store.
      _checkGeneration(startedGeneration);
      if (!_nativeCookieBound) {
        throw const LmsWebSessionException(
          LmsWebSessionError.viewUnavailable,
          failure: LmsLoginFailure.cookieStoreNotBound,
        );
      }
    } on PlatformException catch (error) {
      throw _cookieStoreError(error);
    } finally {
      await _bounded(
        controller.callAsyncJavaScript(
          functionBody: 'if (window.name === marker) window.name = previous;',
          arguments: {'marker': marker, 'previous': originalName},
        ),
      );
    }
    _checkGeneration(startedGeneration);
  }

  Future<List<Map<String, dynamic>>> _authenticationCookies() async {
    if (_usesAppleStore) {
      final values = await _cookieChannel.invokeListMethod<dynamic>('read', {
        'host': baseUrl.host,
      });
      return [
        for (final value in values ?? const [])
          if (value is Map &&
              value['name'] is String &&
              _isSessionCookie(value['name'] as String))
            Map<String, dynamic>.from(value),
      ];
    }
    if (Platform.isWindows) {
      final raw = await _controller!.callDevToolsProtocolMethod(
        methodName: 'Network.getCookies',
        parameters: {
          'urls': [baseUrl.toString()],
        },
      );
      final value = raw is String ? jsonDecode(raw) : raw;
      final cookies = value is Map ? value['cookies'] : null;
      if (cookies is! List) return [];
      return [
        for (final cookie in cookies)
          if (cookie is Map &&
              cookie['name'] is String &&
              _isSessionCookie(cookie['name'] as String))
            {
              'name': cookie['name'],
              'value': cookie['value'],
              'expires':
                  cookie['session'] == true ||
                      (cookie['expires'] as num? ?? -1) <= 0
                  ? null
                  : ((cookie['expires'] as num) * 1000).toInt(),
            },
      ];
    }
    final cookies = await _cookies.getCookies(url: WebUri(baseUrl.toString()));
    return [
      for (final cookie in cookies)
        if (_isSessionCookie(cookie.name))
          {
            'name': cookie.name,
            'value': cookie.value,
            'expires': cookie.expiresDate,
          },
    ];
  }

  Future<void> _restoreCookies(List<dynamic> input) async {
    final startedGeneration = _generation;
    _checkGeneration(startedGeneration);
    final cookies = <Map<String, dynamic>>[];
    for (final raw in input) {
      if (raw is! Map ||
          raw['name'] is! String ||
          raw['value'] is! String ||
          !_isSessionCookie(raw['name'] as String)) {
        continue;
      }
      final expires = raw['expires'] as int?;
      if (expires != null && expires <= DateTime.now().millisecondsSinceEpoch) {
        continue;
      }
      cookies.add({
        'name': raw['name'],
        'value': raw['value'],
        'expires': expires,
      });
    }
    if (cookies.isEmpty) {
      _checkGeneration(startedGeneration);
      await _discardAuthentication();
      throw const LmsWebSessionException(
        LmsWebSessionError.authenticationRequired,
        failure: LmsLoginFailure.noStoredCookies,
      );
    }
    if (_usesAppleStore) {
      final restored = await _cookieChannel.invokeMethod<bool>('write', {
        'host': baseUrl.host,
        'cookies': cookies,
      });
      _checkGeneration(startedGeneration);
      if (restored != true) {
        throw const LmsWebSessionException(
          LmsWebSessionError.invalidResponse,
          failure: LmsLoginFailure.cookieWriteRejected,
        );
      }
      return;
    }
    for (final cookie in cookies) {
      _checkGeneration(startedGeneration);
      if (Platform.isWindows) {
        await _controller!.callDevToolsProtocolMethod(
          methodName: 'Network.setCookie',
          parameters: {
            'url': baseUrl.toString(),
            'name': cookie['name'],
            'value': cookie['value'],
            'path': '/',
            'secure': true,
            'httpOnly': true,
            if (cookie['expires'] != null)
              'expires': (cookie['expires'] as int) / 1000,
          },
        );
      } else {
        await _cookies.setCookie(
          url: WebUri(baseUrl.toString()),
          name: cookie['name'] as String,
          value: cookie['value'] as String,
          path: '/',
          expiresDate: cookie['expires'] as int?,
          isSecure: true,
          isHttpOnly: true,
        );
      }
      _checkGeneration(startedGeneration);
    }
  }

  /// Uses only the school's publicly verified SSO form; submits credentials once.
  /// No secrets are interpolated into scripts, URLs, diagnostics or exceptions.
  Future<bool> loginAutomatically(
    LmsLocalCredentials credentials, {
    String? expectedPrincipal,
  }) async {
    _checkNotRetired();
    _lastAutomaticLoginFailure = null;
    _automaticLoginSubmitted = false;
    bool fail(LmsLoginFailure failure) {
      _lastAutomaticLoginFailure = failure;
      return false;
    }

    if (credentials.paused ||
        _loginVisible ||
        _automaticLogin ||
        _authenticationRejectedReason ==
            LmsAuthenticationReason.rootPrincipalMismatch) {
      return fail(
        hasPrincipalMismatch
            ? LmsLoginFailure.accountMismatch
            : _loginVisible
            ? LmsLoginFailure.busy
            : _automaticLogin
            ? LmsLoginFailure.busyAutomatic
            : credentials.paused
            ? LmsLoginFailure.automaticLoginPaused
            : LmsLoginFailure.loginBlockedByRejectedIdentity,
      );
    }
    await _activate();
    _expectedPrincipal = expectedPrincipal ?? _expectedPrincipal;
    _automaticLogin = true;
    _automaticLoginChallenge = false;
    var stage = 'entry';
    _recordAuthentication(LmsAuthenticationReason.automaticLoginStarted);
    try {
      await _startHeadless();
      _recordAuthentication(LmsAuthenticationReason.automaticHeadlessReady);
      await _bindCookieStore();
      _recordAuthentication(LmsAuthenticationReason.automaticStoreBound);
      final started = _generation;
      final loaded = Completer<void>();
      _pageLoaded = loaded;
      await Future.wait<void>([
        loaded.future.timeout(const Duration(seconds: 25)),
        Future<void>.sync(
          () => _controller!.loadUrl(
            urlRequest: URLRequest(url: WebUri(loginUrl.toString())),
          ),
        ),
      ], eagerError: true);
      _recordAuthentication(LmsAuthenticationReason.automaticEntryLoaded);
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (DateTime.now().isBefore(deadline)) {
        if (_automaticLoginChallenge) {
          _recordAuthentication(
            LmsAuthenticationReason.automaticLoginChallenge,
          );
          return fail(LmsLoginFailure.additionalAuthentication);
        }
        _checkGeneration(started);
        // Until the page answers, this call may have sent the login.
        _automaticLoginSubmitted = true;
        final result = await _controller!
            .callAsyncJavaScript(
              functionBody: automaticLoginScript,
              arguments: {
                ...school.scriptArguments,
                'stage': stage,
                'username': credentials.username,
                'password': credentials.password,
              },
            )
            .timeout(const Duration(seconds: 5));
        _checkGeneration(started);
        final data = result?.value;
        if (result?.error != null) {
          return fail(LmsLoginFailure.scriptUnavailable);
        }
        if (data is! Map) return fail(LmsLoginFailure.invalidResponse);
        _automaticLoginSubmitted =
            stage == 'submitted' || data['state'] == 'credentialsSubmitted';
        if (data['state'] == 'blocked') {
          return fail(LmsLoginFailure.fromSchoolCode(data['failure']));
        }
        switch (data['state']) {
          case 'entrySubmitted':
            stage = 'sso';
          case 'credentialsSubmitted':
            _recordAuthentication(
              LmsAuthenticationReason.automaticCredentialsSubmitted,
            );
            stage = 'submitted';
          case 'authenticated':
            try {
              if (await verifyAuthentication() != null) return true;
              if (_authenticationRejectedReason != null) {
                return fail(
                  hasPrincipalMismatch
                      ? LmsLoginFailure.accountMismatch
                      : LmsLoginFailure.authenticationUnconfirmed,
                );
              }
            } on LmsWebSessionException catch (error) {
              if (error.code != LmsWebSessionError.invalidResponse) rethrow;
              // A transient SSO return page can precede the dashboard.
            }
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      return fail(LmsLoginFailure.timedOut);
    } on LmsWebSessionException catch (error) {
      _lastAutomaticLoginFailure ??= LmsLoginFailure.fromError(error);
      rethrow;
    } catch (error) {
      _lastAutomaticLoginFailure ??= LmsLoginFailure.fromError(error);
      throw const LmsWebSessionException(LmsWebSessionError.network);
    } finally {
      _automaticLogin = false;
      // Never retain password fields in a failed background login page.
      if (!isAuthenticated) await close();
    }
  }

  @visibleForTesting
  static const automaticLoginScript =
      r'''    if (location.protocol !== 'https:' || (location.port && location.port !== '443')) return {state:'blocked'};
    if (document.readyState !== 'complete') return {state:'waiting'};
    if (location.hostname !== lmsHost && !(ssoHost && location.hostname === ssoHost)) return {state:'blocked'};
    const schoolErrors = [...document.querySelectorAll('.alert-danger, .loginerrors, #loginerrormsg, #error_message')]
      .filter(e => e.getClientRects().length).map(e => e.textContent || '').join(' ');
    if (/계정.*잠[금김]|로그인.*(시도.*초과|제한)|account.*locked|too many.*attempt/i.test(schoolErrors)) return {state:'blocked', failure:'accountLocked'};
    if (/비밀번호.*(만료|변경.*필요)|password.*(expired|must.*change)/i.test(schoolErrors)) return {state:'blocked', failure:'passwordExpired'};
    if (/(아이디|비밀번호).*(일치하지|올바르지|틀렸|잘못|오류)|invalid (username|password)|incorrect (username|password)/i.test(schoolErrors)) return {state:'blocked', failure:'credentialsRejected'};
    if (/추가.?인증|보안.?문자|인증.?번호|captcha|one.time.password/i.test(schoolErrors)) return {state:'blocked', failure:'additionalAuthentication'};
    if (location.hostname === lmsHost) {
      if (!document.querySelector('input[type="password"]')) return {state:'authenticated'};
      if (stage !== 'entry') return {state:'waiting'};
      const f = ssoEntryForm ? document.querySelector(ssoEntryForm) : null;
      if (!f) {
        // The official Coursemos theme offers this local login form when the
        // school has no SSO entry form. Submit it once, on its own origin.
        const mobile = document.querySelector(loginForm);
        if (!mobile || mobile.method.toLowerCase() !== 'post' || new URL(mobile.action).origin !== location.origin || new URL(mobile.action).pathname !== '/login/index.php') return {state:'blocked'};
        const user = mobile.querySelector('input[name="username"]'), pwd = mobile.querySelector('input[name="password"]');
        if (!user || !pwd || pwd.type !== 'password' || mobile.dataset.dailyAutoSubmitted === 'true') return {state:'blocked'};
        if ([...mobile.querySelectorAll('input')].some(e => e.getClientRects().length && /captcha|otp|motp/i.test(e.id + ' ' + e.name))) return {state:'blocked', failure:'additionalAuthentication'};
        // Pick the school's ID/password (external) login, never its SSO.
        if (externalLoginToggle) document.querySelector(externalLoginToggle)?.click();
        const keep = mobile.querySelector('input[name="rememberusername"]');
        if (keep) keep.checked = false;
        mobile.dataset.dailyAutoSubmitted = 'true';
        user.value = username; pwd.value = password;
        user.dispatchEvent(new Event('input', {bubbles:true})); pwd.dispatchEvent(new Event('input', {bubbles:true}));
        setTimeout(() => mobile.requestSubmit(), 0);
        return {state:'credentialsSubmitted'};
      }
      if (f.method.toLowerCase() !== 'post' || new URL(f.action).origin !== location.origin || new URL(f.action).pathname !== ssoEntryPath) return {state:'blocked'};
      setTimeout(() => f.requestSubmit(), 0);
      return {state:'entrySubmitted'};
    }
    const f = document.querySelector(ssoForm);
    if (!f) return {state:'waiting'};
    if (stage === 'submitted') return {state: f.dataset.dailyAutoSubmitted === 'true' ? 'waiting' : 'blocked'};
    if (stage !== 'sso' || f.method.toLowerCase() !== 'post' || new URL(f.action).origin !== location.origin || new URL(f.action).pathname !== ssoPath) return {state:'blocked'};
    const user = f.querySelector(ssoUser), pwd = f.querySelector(ssoPassword);
    if (!user || !pwd || pwd.type !== 'password' || typeof window[ssoFunction] !== 'function') return {state:'blocked'};
    if ([...f.querySelectorAll('input')].some(e => e.getClientRects().length && /captcha|otp|motp/i.test(e.id + ' ' + e.name))) return {state:'blocked', failure:'additionalAuthentication'};
    const remember = document.querySelector(ssoRemember);
    if (remember) remember.checked = false;
    f.dataset.dailyAutoSubmitted = 'true';
    user.value = username; pwd.value = password;
    user.dispatchEvent(new Event('input', {bubbles:true})); pwd.dispatchEvent(new Event('input', {bubbles:true}));
    setTimeout(() => window[ssoFunction](), 0);
    return {state:'credentialsSubmitted'};
  ''';

  /// Inspect fixed school error categories without submitting a form. The
  /// inspect stage cannot enter either credential-submission branch.
  Future<LmsLoginFailure> explainLoginFailure([Object? error]) async {
    if (hasPrincipalMismatch) return LmsLoginFailure.accountMismatch;
    if (error != null &&
        (error is! LmsWebSessionException ||
            error.code != LmsWebSessionError.invalidResponse)) {
      return LmsLoginFailure.fromError(error);
    }
    final started = _generation;
    final controller = _controller;
    if (controller != null && !_disposed) {
      try {
        final result = await controller
            .callAsyncJavaScript(
              functionBody: automaticLoginScript,
              arguments: {
                ...school.scriptArguments,
                'stage': 'inspect',
                'username': '',
                'password': '',
              },
            )
            .timeout(const Duration(seconds: 2));
        _checkGeneration(started);
        final data = result?.value;
        if (data is Map && data['failure'] != null) {
          return LmsLoginFailure.fromSchoolCode(data['failure']);
        }
      } catch (_) {
        /* Retain the original safe failure category. */
      }
    }
    return error == null
        ? LmsLoginFailure.authenticationUnconfirmed
        : LmsLoginFailure.fromError(error);
  }

  /// Called only after the user explicitly opens the login page.
  Future<void> beginLogin() async {
    _checkNotRetired();
    try {
      await _preparing;
    } catch (_) {
      /* Manual login can recover. */
    }
    await _closing;
    _checkNotRetired();
    await _readTail;
    _checkNotRetired();
    await _verification;
    _checkNotRetired();
    await _activate();
    _checkNotRetired();
    _loginVisible = true;
    _authenticationRecoveryPending = false;
    _authenticationRecoveryAttempted = false;
    _expectedPrincipal = null;
    _generation++;
    _notify();
  }

  /// Script that opens the school's external (ID/password) login form, or null
  /// when [uri] is not this school's own `/login.php` or it needs no toggle.
  String? externalLoginClickScript(Uri? uri) {
    final toggle = school.externalLoginToggle;
    if (toggle == null || uri == null || !policy.isSchoolOrigin(uri)) {
      return null;
    }
    if (uri.path != '/login.php') return null;
    return 'document.querySelector(${jsonEncode(toggle)})?.click()';
  }

  void attachLoginController(InAppWebViewController controller) {
    if (_disposed || !_loginVisible || !identical(_active, this)) return;
    _controller = controller;
    _keptAlive = true;
  }

  void recordLoginNavigation(Uri? uri) {
    if (!_disposed &&
        _loginVisible &&
        identical(_active, this) &&
        uri != null &&
        policy.allowsLoginNavigation(uri) &&
        uri.scheme == 'https') {
      _visitedLoginUrls.add(uri.replace(query: '', fragment: ''));
    }
  }

  /// Mobile themes can omit the own-preferences menu link. In that case ask
  /// the school's read-only, current-user preferences page, never a supplied ID
  /// or another student's profile. Its server enforces login and rejects guests.
  @visibleForTesting
  static const authenticationScript = r'''
      if (location.origin !== origin) return {unexpectedOrigin: true};
      if (document.querySelector('input[type="password"]')) return {authenticationRequired: true};
      const ownIds = doc => {
        const ids = new Set();
        for (const a of doc.querySelectorAll('a[href]')) {
          try {
            const u = new URL(a.getAttribute('href'), origin);
            const id = u.searchParams.get('id');
            if (u.origin === origin && u.pathname === '/user/edit.php' && /^[1-9][0-9]*$/.test(id || '')) ids.add(id);
          } catch (_) { /* An invalid link cannot establish identity. */ }
        }
        return ids;
      };
      const ids = ownIds(document);
      if (ids.size > 1) return {unrecognized: true};
      if (ids.size === 0) {
        const abort = new AbortController();
        const timer = setTimeout(() => abort.abort(), 10000);
        try {
          const response = await fetch(origin + '/user/preferences.php', {
            method:'GET', credentials:'same-origin', mode:'same-origin',
            redirect:'manual', cache:'no-store', signal:abort.signal
          });
          if (response.status === 401) return {authenticationRequired:true};
          if (!response.ok || response.type === 'opaqueredirect') return {unrecognized:true};
          const u = new URL(response.url);
          if (u.origin !== origin || u.pathname !== '/user/preferences.php' || u.search) return {unexpectedOrigin:true};
          if (!(response.headers.get('content-type') || '').toLowerCase().includes('text/html')) return {unrecognized:true};
          const source = await response.text();
          if (source.length > 4000000) return {unrecognized:true};
          const preferences = new DOMParser().parseFromString(source, 'text/html');
          if (preferences.body?.id !== 'page-user-preferences' || preferences.querySelector('input[type="password"]')) return {unrecognized:true};
          const current = ownIds(preferences);
          if (current.size !== 1) return {unrecognized:true};
          ids.add(Array.from(current)[0]);
        } catch (_) { return {network:true}; }
        finally { clearTimeout(timer); }
      }
      return {
        principal: Array.from(ids)[0], url: location.href, identityVerified: true,
        dashboard: location.pathname === '/' && !location.search
          ? document.documentElement.outerHTML : null
      };
    ''';

  Future<String?> verifyAuthentication() {
    _checkNotRetired();
    return _verification ??= _verifyAuthentication().whenComplete(
      () => _verification = null,
    );
  }

  Future<String?> _verifyAuthentication() async {
    _verifiedDashboard = null;
    _verifiedDashboardAt = null;
    _verifiedDashboardGeneration = null;
    final startedGeneration = _generation;
    final controller = _controller;
    if (controller == null) {
      throw const LmsWebSessionException(
        LmsWebSessionError.viewUnavailable,
        failure: LmsLoginFailure.verifyViewMissing,
      );
    }
    _checkGeneration(startedGeneration);
    final at = (await _bounded(controller.getUrl()))?.uriValue;
    _checkGeneration(startedGeneration);
    if (at == null) {
      throw const LmsWebSessionException(
        LmsWebSessionError.viewUnavailable,
        failure: LmsLoginFailure.verifyUrlMissing,
      );
    }
    if (!policy.isSchoolOrigin(at)) {
      _recordAuthentication(LmsAuthenticationReason.rootOriginChanged);
      throw const LmsWebSessionException(
        LmsWebSessionError.invalidResponse,
        failure: LmsLoginFailure.rootOriginChanged,
      );
    }
    await _bindCookieStore();
    _checkGeneration(startedGeneration);
    final value = await _bounded(
      controller.callAsyncJavaScript(
        functionBody: authenticationScript,
        arguments: {'origin': baseUrl.origin},
      ),
    );
    _checkGeneration(startedGeneration);
    if (value == null || value.error != null) {
      _recordAuthentication(LmsAuthenticationReason.rootUnrecognized);
      throw const LmsWebSessionException(
        LmsWebSessionError.invalidResponse,
        failure: LmsLoginFailure.rootUnrecognized,
      );
    }
    final verified = value.value;
    if (verified is Map && verified['network'] == true) {
      throw const LmsWebSessionException(LmsWebSessionError.network);
    }
    final id = verified is Map && verified['principal'] is String
        ? verified['principal']
        : verified;
    if ((id is Map && id['authenticationRequired'] == true) ||
        (id is String &&
            _expectedPrincipal != null &&
            _expectedPrincipal != id)) {
      _principalId = null;
      _generation++;
      _authenticationRejectedGeneration = _generation;
      _authenticationRejectedReason = id is String
          ? LmsAuthenticationReason.rootPrincipalMismatch
          : LmsAuthenticationReason.rootLoginForm;
      _recordAuthentication(_authenticationRejectedReason!);
      _notify();
      return null;
    }
    if (id is! String) {
      final originChanged = id is Map && id['unexpectedOrigin'] == true;
      _recordAuthentication(
        originChanged
            ? LmsAuthenticationReason.rootOriginChanged
            : LmsAuthenticationReason.rootUnrecognized,
      );
      throw LmsWebSessionException(
        LmsWebSessionError.invalidResponse,
        failure: originChanged
            ? LmsLoginFailure.rootOriginChanged
            : LmsLoginFailure.rootUnrecognized,
      );
    }
    _authenticationRejectedGeneration = null;
    _authenticationRejectedReason = null;
    if (_principalId != id) {
      _principalId = id;
      _generation++;
    }
    final authenticatedGeneration = _generation;
    try {
      await _persist();
      _checkGeneration(authenticatedGeneration);
    } catch (_) {
      if (!_disposed && authenticatedGeneration == _generation) _invalidate();
      rethrow;
    }
    // Restoration/login has just loaded this authenticated dashboard. Consume
    // it once, immediately, instead of fetching the same document again. No
    // quiz/index data is cached and subsequent reads still validate identity.
    final snapshotUrl = verified is Map && verified['url'] is String
        ? Uri.tryParse(verified['url'] as String)
        : null;
    final snapshot = verified is Map ? verified['dashboard'] : null;
    final dashboard =
        snapshotUrl == baseUrl.resolve('/') &&
            snapshot is String &&
            snapshot.length <= 4000000
        ? LmsHtmlPage(url: snapshotUrl!, html: snapshot)
        : null;
    if (dashboard != null &&
        (policy.principalFromDocument(dashboard.document) == id ||
            verified is Map && verified['identityVerified'] == true) &&
        dashboard.document.querySelector('input[type="password"]') == null) {
      _verifiedDashboard = dashboard;
      // Verification alone does not make an old DOM a fresh server response.
      _verifiedDashboardAt = _lastPageLoadedAt;
      _verifiedDashboardGeneration = _generation;
    }
    _recordAuthentication(LmsAuthenticationReason.rootAccepted);
    _notify();
    return id;
  }

  bool _isRecognizedMobilePage(String? bodyId, Uri uri) => switch (uri.path) {
    '/' => bodyId == 'page-site-index',
    '/course/view.php' => bodyId?.startsWith('page-course-view-') == true,
    '/mod/assign/index.php' => bodyId == 'page-mod-assign-index',
    '/mod/quiz/index.php' => bodyId == 'page-mod-quiz-index',
    '/mod/quiz/view.php' => bodyId == 'page-mod-quiz-view',
    '/report/ubcompletion/user_progress.php' =>
      bodyId == 'page-report-ubcompletion-user_progress',
    _ => false,
  };

  Future<void> finishLogin({required bool authenticated}) async {
    if (authenticated) {
      _checkGeneration(_generation);
      if (!isAuthenticated) {
        throw const LmsWebSessionException(
          LmsWebSessionError.authenticationRequired,
          failure: LmsLoginFailure.loginSessionMissing,
        );
      }
    }
    _loginVisible = false;
    // The visible view now owns the converted headless view, if there was one.
    if (_keptAlive) _headless = null;
    if (!authenticated) {
      await close();
    } else {
      _notify();
    }
  }

  Future<LmsHtmlPage> fetchHtml(Uri uri) async {
    if (!policy.allowsRead(uri)) {
      throw const LmsWebSessionException(
        LmsWebSessionError.disallowedRequest,
        failure: LmsLoginFailure.requestNotAllowed,
      );
    }
    final before = _readTail;
    final done = Completer<void>();
    _readTail = done.future;
    await before;
    try {
      if (_loginVisible) {
        throw const LmsWebSessionException(LmsWebSessionError.busy);
      }
      if (!isAuthenticated || _controller == null) {
        throw const LmsWebSessionException(
          LmsWebSessionError.authenticationRequired,
          failure: LmsLoginFailure.sessionNotAuthenticated,
        );
      }
      final startedGeneration = _generation;
      final snapshot = _verifiedDashboard;
      final snapshotAt = _verifiedDashboardAt;
      _verifiedDashboard = null;
      _verifiedDashboardAt = null;
      if (uri == baseUrl.resolve('/') &&
          snapshot != null &&
          snapshotAt != null &&
          _verifiedDashboardGeneration == startedGeneration &&
          DateTime.now().difference(snapshotAt) >= Duration.zero &&
          DateTime.now().difference(snapshotAt) < const Duration(seconds: 2)) {
        return snapshot;
      }
      Map<String, dynamic>? nativeReport;
      if (Platform.isIOS &&
          uri.path == '/report/ubcompletion/user_progress.php') {
        final cookies = await _authenticationCookies();
        _checkGeneration(startedGeneration);
        nativeReport = await LmsLearningReportClient().read(uri, cookies);
      }
      final result = nativeReport == null
          ? await _controller!
                .callAsyncJavaScript(
                  functionBody: '''
        if (location.origin !== origin) return {status: 'auth', reason: 'origin'};
        const abort = new AbortController();
        const timer = setTimeout(() => abort.abort(), 20000);
        try {
          const response = await fetch(url, {method: 'GET', credentials: 'same-origin',
            mode: 'same-origin', redirect: 'manual', cache: 'no-store', signal: abort.signal});
          if (response.type === 'opaqueredirect') return {status: 'auth', reason: 'redirect'};
          if (response.status === 401) return {status: 'auth', reason: 'unauthorized'};
          if (response.status === 403) return {status: 'invalid'};
          if (!response.ok) return {status: 'network'};
          if (!(response.headers.get('content-type') || '').toLowerCase().includes('text/html')) return {status: 'invalid'};
          const body = await response.text();
          if (body.length > 4000000) return {status: 'invalid'};
          return {status: 'ok', url: response.url, html: body};
        } catch (_) { return {status: 'network'}; }
        finally { clearTimeout(timer); }
      ''',
                  arguments: {'origin': baseUrl.origin, 'url': uri.toString()},
                )
                .timeout(const Duration(seconds: 25))
          : null;
      if (startedGeneration != _generation || !isAuthenticated) {
        throw const LmsWebSessionException(
          LmsWebSessionError.authenticationRequired,
          failure: LmsLoginFailure.sessionGenerationChanged,
        );
      }
      final data = nativeReport ?? result?.value;
      if (data is! Map) {
        throw const LmsWebSessionException(
          LmsWebSessionError.invalidResponse,
          failure: LmsLoginFailure.readResultInvalid,
        );
      }
      if (data['status'] == 'auth') {
        final reason = switch (data['reason']) {
          'origin' => LmsAuthenticationReason.readOriginChanged,
          'redirect' => LmsAuthenticationReason.readRedirect,
          'unauthorized' => LmsAuthenticationReason.readUnauthorized,
          _ => null,
        };
        if (reason == null) {
          throw const LmsWebSessionException(
            LmsWebSessionError.invalidResponse,
            failure: LmsLoginFailure.readReasonUnknown,
          );
        }
        await _rejectReadAuthentication(reason);
        throw LmsWebSessionException(
          LmsWebSessionError.authenticationRequired,
          failure: switch (reason) {
            LmsAuthenticationReason.readOriginChanged =>
              LmsLoginFailure.readOriginChanged,
            LmsAuthenticationReason.readRedirect =>
              LmsLoginFailure.readRedirect,
            _ => LmsLoginFailure.readUnauthorized,
          },
        );
      }
      if (data['status'] != 'ok') {
        final invalid = data['status'] == 'invalid';
        throw LmsWebSessionException(
          invalid
              ? LmsWebSessionError.invalidResponse
              : LmsWebSessionError.network,
          failure: invalid ? LmsLoginFailure.readStatusInvalid : null,
        );
      }
      final finalUrl = Uri.tryParse(data['url'] as String? ?? '');
      final source = data['html'];
      if (finalUrl == null ||
          !policy.allowsRead(finalUrl) ||
          source is! String) {
        throw const LmsWebSessionException(
          LmsWebSessionError.invalidResponse,
          failure: LmsLoginFailure.readUrlInvalid,
        );
      }
      final page = LmsHtmlPage(url: finalUrl, html: source);
      final document = page.document;
      // A quiz access-password prompt is not a revoked school login. Leave
      // such a detail unresolved without discarding the authenticated session.
      if (finalUrl.path == '/mod/quiz/view.php') {
        if (document.body?.id == 'page-mod-quiz-view' &&
            document.querySelector('input[type="password"]') != null) {
          throw const LmsWebSessionException(
            LmsWebSessionError.invalidResponse,
            failure: LmsLoginFailure.quizPasswordPrompt,
          );
        }
      }
      var pagePrincipal = policy.principalFromDocument(document);
      if (pagePrincipal == null &&
          document.querySelector('input[type="password"]') == null &&
          _isRecognizedMobilePage(document.body?.id, finalUrl)) {
        // A mobile course page lacks the desktop own-user link. Confirm the
        // current user through the same private view and server preferences;
        // do not substitute a classmate link or the previously cached identity.
        pagePrincipal = await verifyAuthentication();
        _checkGeneration(startedGeneration);
      }
      if (pagePrincipal == null &&
          document.querySelector('input[type="password"]') == null) {
        // A changed/error page is not proof that the school session expired.
        throw const LmsWebSessionException(
          LmsWebSessionError.invalidResponse,
          failure: LmsLoginFailure.readPageUnrecognized,
        );
      }
      if (pagePrincipal != _principalId) {
        final readFailure = pagePrincipal == null
            ? LmsLoginFailure.readLoginForm
            : LmsLoginFailure.readPrincipalMismatch;
        if (pagePrincipal == null) {
          await _rejectReadAuthentication(
            LmsAuthenticationReason.readLoginForm,
          );
        } else {
          // A different verified user is not an expired cookie. Never restore
          // or retry a read under that newly observed identity automatically.
          _recordAuthentication(LmsAuthenticationReason.readPrincipalMismatch);
          await _discardAuthentication();
        }
        throw LmsWebSessionException(
          LmsWebSessionError.authenticationRequired,
          failure: readFailure,
        );
      }
      final rotated = data['rotatedCookies'];
      if (rotated is List && rotated.isNotEmpty) {
        final previous = await _authenticationCookies();
        _checkGeneration(startedGeneration);
        final names = rotated.whereType<Map>().map((c) => c['name']).toSet();
        await _restoreCookies([
          ...previous.where((c) => !names.contains(c['name'])),
          ...rotated,
        ]);
        _checkGeneration(startedGeneration);
      }
      await _persist();
      _checkGeneration(startedGeneration);
      return page;
    } on LmsWebSessionException {
      rethrow;
    } catch (_) {
      throw const LmsWebSessionException(LmsWebSessionError.network);
    } finally {
      done.complete();
    }
  }

  static bool _isSessionCookie(String name) =>
      name == 'MoodleSession' || name.startsWith('MoodleSession_');

  Future<void> _persist() async {
    final startedGeneration = _generation;
    final principal = _principalId;
    _checkGeneration(startedGeneration);
    if (principal == null) {
      throw const LmsWebSessionException(
        LmsWebSessionError.authenticationRequired,
        failure: LmsLoginFailure.persistPrincipalMissing,
      );
    }
    final authentication = await _authenticationCookies();
    _checkGeneration(startedGeneration);
    if (authentication.isEmpty) {
      throw const LmsWebSessionException(
        LmsWebSessionError.invalidResponse,
        failure: LmsLoginFailure.persistCookiesMissing,
      );
    }
    final encoded = jsonEncode({
      'owner': ownerId,
      'school': schoolId,
      'principal': principal,
      'cookies': authentication,
    });
    // Still inspect live cookies on every authenticated response. Only skip
    // the secure-store write when this instance has successfully saved the
    // exact same identity and cookie snapshot; rotations are saved immediately.
    final fingerprint = sha256.convert(utf8.encode(encoded)).toString();
    if (fingerprint != _lastPersistedAuthentication) {
      try {
        await _storage.write(key: _storageKey, value: encoded);
      } catch (_) {
        throw const LmsWebSessionException(LmsWebSessionError.secureStorage);
      }
      _checkGeneration(startedGeneration);
      _lastPersistedAuthentication = fingerprint;
    }
    _checkGeneration(startedGeneration);
    _expectedPrincipal = principal;
  }

  Future<void> _clearSchoolCookies() async {
    if (_usesAppleStore) {
      if (_nativeCookieBound || _unsettledNativeBinds.isNotEmpty) {
        await _cookieChannel.invokeMethod<bool>('clear', {
          'host': baseUrl.host,
        });
      }
      return;
    }
    if (Platform.isWindows) {
      // This controller belongs to Daily's private WebView2 profile, not Edge.
      if (_controller != null) {
        await _controller!.callDevToolsProtocolMethod(
          methodName: 'Network.clearBrowserCookies',
        );
      }
      return;
    }
    final roots = <Uri>{
      baseUrl,
      ..._visitedLoginUrls,
      if (school.sso != null) Uri.https(school.sso!.host, '/'),
    };
    for (final uri in roots) {
      final cookies = await _cookies.getCookies(url: WebUri(uri.toString()));
      for (final cookie in cookies) {
        await _cookies.deleteCookie(
          url: WebUri(uri.toString()),
          name: cookie.name,
          path: cookie.path ?? '/',
          domain: cookie.domain,
        );
      }
    }
    _visitedLoginUrls.clear();
  }

  void _invalidate() {
    _lastPersistedAuthentication = null;
    _verifiedDashboard = null;
    _verifiedDashboardAt = null;
    _verifiedDashboardGeneration = null;
    _lastPageLoadedAt = null;
    _principalId = null;
    _authenticationRejectedGeneration = null;
    _authenticationRejectedReason = null;
    _generation++;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> disconnect() async {
    try {
      await close();
    } finally {
      _expectedPrincipal = null;
      _authenticationRecoveryPending = false;
      await _storage.delete(key: _storageKey);
    }
  }

  Future<void> close() {
    if (_closing != null) return _closing!;
    _invalidate();
    _recordAuthentication(LmsAuthenticationReason.closed);
    return _closing = _close().whenComplete(() => _closing = null);
  }

  Future<void> _close() async {
    _lastPersistedAuthentication = null;
    try {
      await _preparing;
    } catch (_) {
      /* Dispose failed restores too. */
    }

    try {
      await _verification;
    } catch (_) {
      /* An invalidated verification must finish before cookie-store disposal. */
    }

    _loginVisible = false;
    if (!identical(_active, this)) return;
    await _readTail;
    try {
      await _controller?.stopLoading();
      await _clearSchoolCookies();
    } finally {
      if (_keptAlive && _keepAlive != null) {
        await InAppWebViewController.disposeKeepAlive(_keepAlive!);
      } else {
        await _headless?.dispose();
      }
      await _environment?.dispose();
      _nativeCookieBound = false;
      _unsettledNativeBinds.clear();
      _environment = null;
      _headless = null;
      _controller = null;
      _keepAlive = null;
      _keptAlive = false;
      _active = null;
    }
  }

  @override
  void dispose() {
    unawaited(retire().catchError((_) {}));
    super.dispose();
  }

  /// Owner/school changes permanently invalidate old login pages immediately.
  /// A normal login cancellation uses [close] so the current session can retry.
  Future<void> retire() {
    _disposed = true;
    return close();
  }
}
