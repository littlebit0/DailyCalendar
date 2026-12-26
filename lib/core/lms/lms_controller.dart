import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../features/events/application/event_command_service.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_repository.dart';
import '../analytics/product_analytics.dart';
import '../settings/settings_repository.dart';
import 'lms_login_analytics.dart';
import 'lms_models.dart';
import 'lms_school.dart';
import 'lms_sync_service.dart';
import 'lms_web_session.dart';
import 'lms_credentials_store.dart';

/// Coordinates one school browser with the current Daily account. Merely reading
/// this controller never starts a browser or a network request.
class LmsController extends ChangeNotifier {
  LmsController({
    required SettingsRepository settings,
    required EventRepository repository,
    required EventCommandService commands,
    LmsWebSession Function(String owner, String school)? createSession,
    FutureOr<void> Function()? onIntegrationChanged,
    bool Function()? blocked,
    LmsCredentialsStore? credentialsStore,
    ProductAnalytics analytics = const NoopProductAnalytics(),
    List<Duration> automaticLoginRetryDelays = const [
      Duration(seconds: 3),
      Duration(seconds: 8),
    ],
  }) : _credentials = credentialsStore ?? LmsCredentialsStore(),
       _automaticLoginRetryDelays = automaticLoginRetryDelays,
       _loginReporter = LmsLoginReporter(analytics),
       _settings = settings,
       _onIntegrationChanged = onIntegrationChanged,
       _blocked = blocked,
       _createSession =
           createSession ??
           ((owner, school) =>
               LmsWebSession(ownerId: owner, schoolId: school)) {
    sync = LmsSyncService(
      settings: settings,
      repository: repository,
      commands: commands,
      fetchHtml: (uri) async {
        final active = _session;
        if (active == null) {
          throw const LmsWebSessionException(
            LmsWebSessionError.authenticationRequired,
            failure: LmsLoginFailure.controllerSessionMissing,
          );
        }
        return active.fetchHtml(uri);
      },
      readSession: _readIdentity,
      blocked: blocked,
      isAuthenticationError: (error) =>
          error is LmsWebSessionException &&
          error.code == LmsWebSessionError.authenticationRequired,
      onAuthenticationLost: (stage, error) => _loginReporter.report(
        method: AnalyticsLmsMethod.sync,
        stage: stage,
        result: AnalyticsLmsResult.failed,
        cause: LmsLoginFailure.fromSyncError(error),
      ),
    );
    sync.addListener(_notify);
  }

  final LmsCredentialsStore _credentials;
  final List<Duration> _automaticLoginRetryDelays;
  final _automaticAttempts = <String>{};

  /// Account/school keys whose automatic login ended without an answer from
  /// the school once already, with the password sent and not sent. Each may be
  /// repeated by one later refresh.
  final _unansweredSubmissions = <String>{};
  final _unansweredEntries = <String>{};
  void _forgetUnanswered(String? key) {
    _unansweredSubmissions.remove(key);
    _unansweredEntries.remove(key);
  }

  bool automaticLoginPaused = false;
  LmsLoginFailure? lastLoginFailure;
  String? _credentialKey;
  String? _localLoginUsername;
  bool _localLoginLoading = false;
  bool _localLoginReadFailed = false;
  int _credentialRevision = 0;

  /// Counts the saved logins replaced or deleted in this run, and its value
  /// when the running refresh last read one to sign in with.
  int _loginRevision = 0;
  int? _attemptedLoginRevision;

  String? get localLoginUsername =>
      _credentialKey == _desiredKey ? _localLoginUsername : null;
  bool get localLoginLoading =>
      _credentialKey == _desiredKey && _localLoginLoading;
  bool get localLoginReadFailed =>
      _credentialKey == _desiredKey && _localLoginReadFailed;

  /// Read device-local identity without exposing passwords or starting login.
  Future<void> loadLocalLoginInfo() async {
    final key = _desiredKey;
    final revision = ++_credentialRevision;
    if (_credentialKey != key) _localLoginUsername = null;
    _credentialKey = key;
    _localLoginReadFailed = false;
    _localLoginLoading = key != null;
    _notify();
    if (key == null) return;
    final owner = _settings.dailyAccount()!.googleAccount!.email;
    final school = schoolId!;
    bool valid() =>
        !_disposed && revision == _credentialRevision && key == _desiredKey;
    try {
      final stored = await _credentials.read(owner, school);
      if (!valid()) return;
      _localLoginUsername = stored?.username;
      automaticLoginPaused = stored?.paused ?? false;
    } catch (_) {
      if (!valid()) return;
      _localLoginReadFailed = true;
    } finally {
      if (valid()) {
        _localLoginLoading = false;
        _notify();
      }
    }
  }

  final SettingsRepository _settings;
  final FutureOr<void> Function()? _onIntegrationChanged;
  final bool Function()? _blocked;
  bool get _isBlocked => _blocked?.call() ?? false;
  final LmsWebSession Function(String, String) _createSession;
  late final LmsSyncService sync;
  LmsWebSession? _session;
  String? _key;
  String? _restoredPrincipal;
  int _generation = 0;
  bool _disposed = false;
  bool _restoring = false;
  bool _stored = false;
  bool _disconnecting = false;
  bool _queuedForce = false;
  bool _forceCurrentRefresh = false;
  bool _networkRefreshStarted = false;
  Future<void>? _operation;
  Future<void>? _disconnectOperation;
  Timer? _timer;
  bool _foreground = false;
  bool _preparingLogin = false;
  bool _configuringAutomaticLogin = false;
  bool? _configuredIntegrationEnabled;
  String? _configuredLmsUserId;

  String? get schoolId => _settings.load().academicProfile?.timetableUniversity;
  // Supported schools are the rows of the single school configuration list.
  static bool supportsSchool(String? schoolId) =>
      LmsSchool.of(schoolId) != null;
  bool get supported => supportsSchool(schoolId);

  /// The school's login page needs a web view, which Linux does not have
  /// (#1540). LMS events synced from other devices are still shown there.
  static bool get loginAvailable =>
      defaultTargetPlatform != TargetPlatform.linux;
  bool get restoring => _restoring || _disconnecting;
  bool get connected =>
      !_disconnecting &&
      _settings.load().academicProfile?.lmsIntegrationEnabled != false &&
      _key == _desiredKey &&
      _matchesSelectedPrincipal(_session?.principalId ?? _restoredPrincipal) &&
      (_stored || _session?.isAuthenticated == true);
  bool get needsLogin =>
      loginAvailable && sync.state == LmsSyncState.needsLogin;

  /// True while a refresh is running, including the session recovery and saved
  /// login it may try; its needsLogin state is not final until it ends.
  bool get refreshing => _operation != null;
  LmsWebSession? get session => _session;

  /// The Daily owner and school a request belongs to; a different value means
  /// the user switched school accounts.
  String? get accountKey => _desiredKey;

  String? get _desiredKey {
    final owner = _settings.dailyAccount()?.googleAccount?.email;
    if (owner == null || !supported) return null;
    return '${normalizeLmsOwner(owner)}|$schoolId';
  }

  LmsSyncSession? _readIdentity() {
    final current = _session;
    final principal = current?.principalId ?? _restoredPrincipal;
    if (_disconnecting ||
        current == null ||
        principal == null ||
        !_matchesSelectedPrincipal(principal) ||
        _desiredKey != _key) {
      return null;
    }
    return LmsSyncSession(
      schoolId: current.schoolId,
      ownerId: current.ownerId,
      lmsUserId: principal,
      baseUrl: current.baseUrl,
      generation: _generation,
    );
  }

  bool isEventVisible(CalendarEvent event) => sync.isEventVisible(event);

  /// Called synchronously as soon as account/profile settings change, so stale
  /// in-flight results and cached rows stop being eligible before any await.
  void settingsChanged() {
    final profile = _settings.load().academicProfile;
    final enabled = profile?.lmsIntegrationEnabled;
    final selected = profile?.lmsUserId;
    if (_key == _desiredKey &&
        _configuredIntegrationEnabled == enabled &&
        _configuredLmsUserId == selected) {
      return;
    }
    _configuredIntegrationEnabled = enabled;
    _configuredLmsUserId = selected;
    _generation++;
    if (_credentialKey != _desiredKey) {
      _credentialRevision++;
      _credentialKey = null;
      _localLoginUsername = null;
      _localLoginLoading = false;
      _localLoginReadFailed = false;
      unawaited(loadLocalLoginInfo());
    }
    automaticLoginPaused = false;
    lastLoginFailure = null;
    _restoredPrincipal = null;
    _stored = false;
    _restoring = false;
    sync.invalidateSession();
    _notify();
    if (_foreground) unawaited(refresh());
  }

  void setForeground(bool active) {
    _foreground = active;
    _timer?.cancel();
    _timer = null;
    if (active) {
      _timer = Timer.periodic(LmsSyncService.refreshInterval, (_) {
        unawaited(refresh());
      });
    }
  }

  Future<void> refresh({bool force = false}) {
    if (_disposed || _disconnecting || _isBlocked) {
      return Future.value();
    }
    final running = _operation;
    if (running != null) {
      // A force request before collection starts belongs to the upcoming
      // snapshot. Once collection has started, retain the trailing refresh:
      // the user's newly submitted quiz may postdate an already-read page.
      if (force && !_networkRefreshStarted) {
        _forceCurrentRefresh = true;
      } else {
        _queuedForce = _queuedForce || force;
      }
      return running.then<void>((_) async {
        if (_disposed || _disconnecting) return;
        final forceAgain = _queuedForce;
        _queuedForce = false;
        // The login saved meanwhile has not been submitted yet.
        final newLogin =
            _attemptedLoginRevision != null &&
            _attemptedLoginRevision != _loginRevision &&
            _session?.isAuthenticated != true;
        if (newLogin) _automaticAttempts.remove(_desiredKey);
        if (forceAgain || newLogin || _key != _desiredKey) {
          await refresh(force: forceAgain);
        }
      });
    }
    _forceCurrentRefresh = force;
    _networkRefreshStarted = false;
    _attemptedLoginRevision = null;
    final operation = _refresh(force: force).catchError((Object error) {
      if (_disposed) return;
      _restoring = false;
      sync.markRestoreFailed(
        authenticationRequired:
            error is LmsWebSessionException &&
            error.code == LmsWebSessionError.authenticationRequired,
      );
      _notify();
    });
    _operation = operation;
    return operation.whenComplete(() {
      if (identical(_operation, operation)) {
        _operation = null;
        _notify();
      }
    });
  }

  Future<void> saveAutomaticLogin(String username, String password) async {
    final owner = _settings.dailyAccount()?.googleAccount?.email;
    final school = schoolId;
    if (!loginAvailable ||
        owner == null ||
        !supported ||
        school == null ||
        _isBlocked) {
      return;
    }
    lastLoginFailure = null;
    try {
      await _credentials.save(
        owner,
        school,
        LmsLocalCredentials(username, password),
        clearUnreadable: true,
      );
    } catch (_) {
      if (!_disposed && _desiredKey == '${normalizeLmsOwner(owner)}|$school') {
        lastLoginFailure = LmsLoginFailure.secureStorage;
        _notify();
      }
      rethrow;
    }
    if (_disposed || _desiredKey != '${normalizeLmsOwner(owner)}|$school') {
      return;
    }
    _credentialRevision++;
    _loginRevision++;
    _credentialKey = _desiredKey;
    _localLoginUsername = username.trim();
    _localLoginLoading = false;
    _localLoginReadFailed = false;
    _automaticAttempts.remove(_desiredKey);
    _forgetUnanswered(_desiredKey);
    automaticLoginPaused = false;
    _notify();
    _configuringAutomaticLogin = true;
    try {
      await refresh(force: true);
    } finally {
      _configuringAutomaticLogin = false;
    }
  }

  /// The user asked to sign in again with the login saved on this device.
  ///
  /// One request is one attempt: the per-process attempt limit and a paused
  /// state from an earlier rejection are lifted for that attempt only. The
  /// stored record is not touched up front: it is unpaused only after the school
  /// has accepted the login, and a rejection or error leaves it paused, so
  /// nothing retries by itself and an interrupted attempt cannot re-enable
  /// automatic submission. Nothing is deleted.
  Future<void> retryAutomaticLogin() async {
    final owner = _settings.dailyAccount()?.googleAccount?.email;
    final school = schoolId;
    if (!loginAvailable || owner == null || !supported || school == null) {
      return;
    }
    final key = _desiredKey;
    LmsLocalCredentials? stored;
    try {
      stored = await _credentials.read(owner, school);
    } catch (_) {
      // An unreadable store is not "no saved login".
      if (!_disposed && _desiredKey == key) {
        lastLoginFailure = LmsLoginFailure.secureStorage;
        _notify();
      }
      return;
    }
    if (stored == null || _disposed || _desiredKey != key) return;
    _automaticAttempts.remove(key);
    _explicitRetryKey = key;
    lastLoginFailure = null;
    _notify();
    _configuringAutomaticLogin = true;
    try {
      await refresh(force: true);
    } finally {
      _configuringAutomaticLogin = false;
      if (_explicitRetryKey == key) _explicitRetryKey = null;
    }
  }

  /// Account/school key of a requested re-login that is running right now.
  String? _explicitRetryKey;

  Future<void> removeAutomaticLogin() async {
    final owner = _settings.dailyAccount()?.googleAccount?.email;
    final school = schoolId;
    if (owner == null || school == null) return;
    await _credentials.delete(owner, school);
    if (_disposed || _desiredKey != '${normalizeLmsOwner(owner)}|$school') {
      return;
    }
    _credentialRevision++;
    _loginRevision++;
    _credentialKey = _desiredKey;
    _localLoginUsername = null;
    _localLoginLoading = false;
    _localLoginReadFailed = false;
    automaticLoginPaused = false;
    lastLoginFailure = null;
    _notify();
  }

  /// Deletes every saved school login and stored web session on this device,
  /// whether or not a session was created in this run. For logout and reset,
  /// once the Daily account is gone; unlike [disconnect] it changes no synced
  /// setting.
  Future<void> forgetLocalSecrets() async {
    final current = _session;
    settingsChanged();
    try {
      // A live session must not save its cookies again after the deletion.
      await current?.retire();
    } on Object {
      // The stored values below are deleted either way.
    }
    try {
      await _credentials.deleteAll();
    } finally {
      // Still deleted when the saved logins could not be.
      await LmsWebSession.deleteStoredSessions();
    }
    _credentialRevision++;
    _loginRevision++;
    _credentialKey = null;
    _localLoginUsername = null;
    _localLoginLoading = false;
    _localLoginReadFailed = false;
    _notify();
  }

  /// Failures that say nothing about the saved login. A rejected password or a
  /// required extra step is never repeated: the same password would be sent to
  /// the school again and could lock the account.
  static const _transientLoginFailures = {
    LmsLoginFailure.network,
    LmsLoginFailure.timedOut,
    LmsLoginFailure.serverRejected,
  };

  /// Submits the saved login, then repeats it after each delay in
  /// [_automaticLoginRetryDelays] only while the failure is transient and the
  /// password has not been sent: a slow school, or a rejection the app did not
  /// recognize, must not get the same password again right away. Nor is a login
  /// submitted again once it was [replaced].
  Future<bool> _loginAutomaticallyWithRetries(
    LmsWebSession current,
    LmsLocalCredentials submitted,
    bool Function() valid,
    bool Function() replaced,
  ) async {
    for (var attempt = 0; ; attempt++) {
      Object? failedWith;
      var success = false;
      try {
        success = await current.loginAutomatically(
          submitted,
          expectedPrincipal: _settings.load().academicProfile?.lmsUserId,
        );
      } catch (error) {
        failedWith = error;
      }
      if (failedWith == null && success) return true;
      final failure =
          current.lastAutomaticLoginFailure ??
          (failedWith == null
              ? LmsLoginFailure.authenticationUnconfirmed
              : LmsLoginFailure.fromError(failedWith));
      if (attempt >= _automaticLoginRetryDelays.length ||
          current.automaticLoginSubmitted ||
          !_transientLoginFailures.contains(failure) ||
          replaced() ||
          !valid()) {
        if (failedWith != null) throw failedWith;
        return false;
      }
      await Future<void>.delayed(_automaticLoginRetryDelays[attempt]);
      if (replaced() || !valid()) {
        if (failedWith != null) throw failedWith;
        return false;
      }
    }
  }

  /// Whether an automatic login that ended with [failure] leaves the saved
  /// login unpaused. The first transient failure also lets one later refresh
  /// try again; a password sent twice without an answer pauses.
  bool _keepsAutomaticLogin(
    LmsWebSession current,
    String key,
    LmsLoginFailure failure,
  ) {
    if (!_transientLoginFailures.contains(failure)) return false;
    final submitted = current.automaticLoginSubmitted;
    if ((submitted ? _unansweredSubmissions : _unansweredEntries).add(key)) {
      _automaticAttempts.remove(key);
      return true;
    }
    return !submitted;
  }

  Future<bool> _tryAutomaticLogin(
    LmsWebSession current,
    bool Function() valid,
  ) async {
    final key = _desiredKey;
    if (!loginAvailable || _preparingLogin || key == null || !valid()) {
      return false;
    }
    if (_automaticAttempts.contains(key)) {
      _reportAutomaticSkip(key, AnalyticsLmsSkipReason.attemptLimit);
      return false;
    }
    // A login saved while this attempt runs replaces the record read here;
    // the attempt's outcome must then leave the stored record alone.
    final revision = _attemptedLoginRevision = _loginRevision;
    bool replaced() => revision != _loginRevision;
    LmsLocalCredentials? credentials;
    try {
      credentials = await _credentials.read(current.ownerId, current.schoolId);
    } catch (_) {
      if (valid()) {
        lastLoginFailure = LmsLoginFailure.secureStorage;
        _reportAutomatic(
          AnalyticsLmsStage.credentials,
          AnalyticsLmsResult.failed,
          cause: LmsLoginFailure.secureStorage,
        );
      } else {
        _reportAutomatic(
          AnalyticsLmsStage.credentials,
          AnalyticsLmsResult.canceled,
        );
      }
      return false;
    } // Keychain failure must not destroy normal session/cache.
    if (!valid()) {
      _reportAutomatic(
        AnalyticsLmsStage.credentials,
        AnalyticsLmsResult.canceled,
      );
      return false;
    }
    // Not submitted: the refresh that follows signs in with the new login.
    if (replaced()) return false;
    if (credentials == null) {
      _reportAutomaticSkip(key, AnalyticsLmsSkipReason.noCredentials);
      return false;
    }
    automaticLoginPaused = credentials.paused;
    final explicit = _explicitRetryKey == key;
    if (credentials.paused && !explicit) {
      _reportAutomaticSkip(key, AnalyticsLmsSkipReason.paused);
      return false;
    }
    // The attempt submits the login as saved, whatever its paused flag says.
    final submitted = credentials.paused
        ? LmsLocalCredentials(credentials.username, credentials.password)
        : credentials;
    _automaticAttempts.add(
      key,
    ); // Never automatically repeat a login this process.
    _restoring = true;
    lastLoginFailure = null;
    _notify();
    Future<void> pause() async {
      if (replaced()) return;
      await _credentials.save(
        current.ownerId,
        current.schoolId,
        LmsLocalCredentials(
          credentials!.username,
          credentials.password,
          paused: true,
        ),
      );
      if (valid()) automaticLoginPaused = true;
    }

    final bool success;
    try {
      success = await _loginAutomaticallyWithRetries(
        current,
        submitted,
        valid,
        replaced,
      );
    } catch (error) {
      final failure =
          current.lastAutomaticLoginFailure ?? LmsLoginFailure.fromError(error);
      if (failure == LmsLoginFailure.hostUnavailable) {
        // The app window could not host the school browser, so nothing was
        // submitted to the school: the next activation may sign in again.
        _automaticAttempts.remove(key);
      }
      if (valid()) {
        // A failure of the old login says nothing about the new one.
        if (!replaced()) lastLoginFailure = failure;
        _reportAutomatic(
          AnalyticsLmsStage.authentication,
          AnalyticsLmsResult.failed,
          cause: failure,
        );
      } else {
        _reportAutomatic(
          AnalyticsLmsStage.authentication,
          AnalyticsLmsResult.canceled,
        );
      }
      _reportedAutomaticError = error;
      // A login saved meanwhile starts with its own count.
      if (valid() &&
          !replaced() &&
          _transientLoginFailures.contains(failure) &&
          !_keepsAutomaticLogin(current, key, failure)) {
        await pause();
      }
      rethrow;
    }
    if (!valid()) {
      // The account or session changed while the school was answering.
      _reportAutomatic(
        AnalyticsLmsStage.authentication,
        AnalyticsLmsResult.canceled,
      );
      return false;
    }
    if (!success) {
      final failure =
          current.lastAutomaticLoginFailure ??
          LmsLoginFailure.authenticationUnconfirmed;
      _reportAutomatic(
        AnalyticsLmsStage.authentication,
        AnalyticsLmsResult.failed,
        cause: failure,
      );
      if (replaced()) return false;
      lastLoginFailure = failure;
      if (!_keepsAutomaticLogin(current, key, failure)) {
        await pause();
        if (!valid()) return false;
      }
      sync.markRestoreFailed(authenticationRequired: true);
      return false;
    }
    lastLoginFailure = null;
    _forgetUnanswered(key);
    _stored = current.isAuthenticated;
    _restoredPrincipal = current.principalId;
    _reportAutomatic(AnalyticsLmsStage.session, AnalyticsLmsResult.succeeded);
    if (credentials.paused && !replaced()) {
      // The school accepted this login: only now is the pause lifted.
      try {
        await _credentials.save(current.ownerId, current.schoolId, submitted);
        if (!valid()) return false;
        automaticLoginPaused = false;
      } catch (_) {
        // The sign-in worked, but the record could not be updated: say so
        // instead of keeping the earlier rejection on screen.
        if (valid()) lastLoginFailure = LmsLoginFailure.secureStorage;
      }
    }
    await _saveConnection(current, enabled: true);
    if (!valid()) return false;
    await _refreshAuthenticatedSession(current, valid, force: true);
    // A later session expiry may sign in again. Kept while the first sync did
    // not become ready so a login the school keeps bouncing cannot loop.
    if (valid() && sync.state == LmsSyncState.ready) {
      _automaticAttempts.remove(key);
    }
    return true;
  }

  final LmsLoginReporter _loginReporter;

  /// A saved or live school session that could not be restored or kept.
  void _reportSessionLost(LmsLoginFailure cause) => _loginReporter.report(
    method: AnalyticsLmsMethod.sync,
    stage: AnalyticsLmsStage.syncRestore,
    result: AnalyticsLmsResult.failed,
    cause: cause,
  );
  final Set<String> _reportedAutomaticSkips = {};

  /// The error whose automatic attempt already has its terminal outcome, so the
  /// outer recovery does not re-enter and emit a second one.
  Object? _reportedAutomaticError;

  void _reportAutomatic(
    AnalyticsLmsStage stage,
    AnalyticsLmsResult result, {
    LmsLoginFailure? cause,
  }) => _loginReporter.report(
    method: AnalyticsLmsMethod.automatic,
    stage: stage,
    result: result,
    cause: cause,
  );

  /// A skipped automatic login is not a failure. It is reported once per
  /// account/school and reason so repeated refreshes do not repeat it.
  void _reportAutomaticSkip(String key, AnalyticsLmsSkipReason reason) {
    if (!_reportedAutomaticSkips.add('$key:${reason.name}')) return;
    _loginReporter.report(
      method: AnalyticsLmsMethod.automatic,
      stage: AnalyticsLmsStage.credentials,
      result: AnalyticsLmsResult.skipped,
      skipReason: reason,
    );
  }

  Future<void> _refresh({required bool force}) async {
    await loadLocalLoginInfo();
    if (_disposed || _disconnecting || _isBlocked) return;
    await sync.applyConfiguredCategory();
    final desired = _desiredKey;
    if (_key != desired) {
      _generation++;
      final old = _session;
      _restoredPrincipal = null;
      _stored = false;
      sync.invalidateSession();
      final activationGeneration = _generation;
      // Keep the old handle until cleanup succeeds. A failed retirement must
      // remain retryable, and must not activate a new owner in an uncleared
      // browser environment. Its old key makes it invisible immediately.
      await old?.retire();
      if (_disposed ||
          _disconnecting ||
          activationGeneration != _generation ||
          _desiredKey != desired) {
        return;
      }
      _session = null;
      _key = desired;
      if (desired == null) return;
      _session = _createSession(
        normalizeLmsOwner(_settings.dailyAccount()!.googleAccount!.email),
        schoolId!,
      );
    }
    final current = _session;
    if (current == null || current.isLoginVisible) return;
    _configuredIntegrationEnabled = _settings
        .load()
        .academicProfile
        ?.lmsIntegrationEnabled;
    _configuredLmsUserId = _settings.load().academicProfile?.lmsUserId;
    if (_configuredIntegrationEnabled == false && !_configuringAutomaticLogin) {
      _stored = false;
      if (!_preparingLogin) await current.close();
      // prepareLogin only creates a handle. Reconnection becomes enabled after
      // the user's official login has actually verified a principal.
      return;
    }
    final generation = _generation;
    bool valid() =>
        !_disposed &&
        generation == _generation &&
        identical(current, _session) &&
        _key == _desiredKey &&
        !_isBlocked;
    _restoring = !current.isAuthenticated;
    _notify();
    try {
      if (current.isAuthenticated &&
          !_matchesSelectedPrincipal(current.principalId)) {
        _stored = false;
        _restoredPrincipal = _configuredLmsUserId;
        await current.close();
        if (valid()) {
          _reportSessionLost(LmsLoginFailure.accountMismatch);
          sync.markRestoreFailed(authenticationRequired: true);
        }
        return;
      }
      if (!current.isAuthenticated) {
        final stored = await current.hasStoredSession();
        if (!valid()) return;
        _stored = stored;
        _restoredPrincipal = current.storedPrincipalId;
        if (!_matchesSelectedPrincipal(_restoredPrincipal)) {
          _stored = false;
          _restoredPrincipal = _configuredLmsUserId;
          if (stored) _reportSessionLost(LmsLoginFailure.accountMismatch);
          sync.markRestoreFailed(authenticationRequired: true);
          if (!stored) await _tryAutomaticLogin(current, valid);
          return;
        }
        if (!stored) {
          sync.markRestoreFailed(authenticationRequired: true);
          await _tryAutomaticLogin(current, valid);
          return;
        }
        if (!valid()) return;
        await current.prepare();
      }
      if (!valid()) return;
      _stored = current.isAuthenticated;
      _restoredPrincipal = current.principalId ?? _restoredPrincipal;
      if (current.isAuthenticated) {
        lastLoginFailure = null;
        await _saveConnection(current, enabled: true);
      }
      if (!valid()) return;
      await _refreshAuthenticatedSession(
        current,
        valid,
        force: force || _forceCurrentRefresh,
      );
    } catch (error) {
      if (valid()) {
        final expired =
            error is LmsWebSessionException &&
            error.code == LmsWebSessionError.authenticationRequired;
        if (expired) {
          _stored = false;
          if (!identical(error, _reportedAutomaticError)) {
            _reportSessionLost(LmsLoginFailure.fromError(error));
          }
        }
        sync.markRestoreFailed(authenticationRequired: expired);
        if (expired && !identical(error, _reportedAutomaticError)) {
          try {
            await _tryAutomaticLogin(current, valid);
          } catch (_) {
            if (valid()) sync.markRestoreFailed();
          }
        }
      }
    } finally {
      if (valid() || _isBlocked) {
        _restoring = false;
        _notify();
      }
    }
  }

  // A successful credential submission needs the same bounded cookie recovery
  // as restored/manual sessions when the first school read redirects.
  Future<void> _refreshAuthenticatedSession(
    LmsWebSession current,
    bool Function() valid, {
    required bool force,
  }) async {
    if (!valid()) return;
    _restoring = false;
    _networkRefreshStarted = true;
    await sync.refresh(force: force);
    if (valid() && sync.state == LmsSyncState.ready) {
      current.acknowledgeSuccessfulRefresh();
    }
    if (!valid() || sync.state != LmsSyncState.needsLogin) return;
    // fetchHtml requests recovery only after a previously authenticated GET
    // was rejected. The session consumes that request once, using only its
    // own saved cookies and verified root identity, never SSO credentials.
    _restoring = true;
    _notify();
    final recovered = await current.recoverAuthentication();
    if (!valid()) return;
    _stored = current.isAuthenticated;
    _restoredPrincipal = current.principalId ?? _restoredPrincipal;
    _restoring = false;
    if (recovered) {
      await _saveConnection(current, enabled: true);
      if (valid()) await sync.refresh(force: true);
      if (valid() && sync.state == LmsSyncState.ready) {
        current.acknowledgeSuccessfulRefresh();
      }
      if (valid()) _stored = current.isAuthenticated;
    }
    if (valid() && sync.state == LmsSyncState.needsLogin) {
      await _tryAutomaticLogin(current, valid);
    }
  }

  /// Prepares the account-scoped object; the caller alone presents the visible
  /// official school login. Automatic credential submission is suppressed here.
  Future<LmsWebSession?> prepareLogin() async {
    _preparingLogin = true;
    lastLoginFailure = null;
    try {
      await refresh();
    } finally {
      _preparingLogin = false;
    }
    if (_disposed || _key != _desiredKey) return null;
    return _session;
  }

  Future<void> loginCompleted(LmsWebSession loginSession) async {
    if (_disposed ||
        !identical(loginSession, _session) ||
        _key != _desiredKey ||
        !loginSession.isAuthenticated ||
        _isBlocked) {
      return;
    }
    lastLoginFailure = null;
    _generation++;
    _restoredPrincipal = loginSession.principalId;
    _stored = true;
    await _saveConnection(
      loginSession,
      enabled: true,
      allowPrincipalChange: true,
    );
    if (_disposed ||
        !identical(loginSession, _session) ||
        _key != _desiredKey) {
      return;
    }
    sync.invalidateSession();
    await refresh(force: true);
  }

  Future<void> disconnect() {
    final running = _disconnectOperation;
    if (running != null) return running;
    final operation = _disconnect();
    _disconnectOperation = operation;
    return operation.whenComplete(() => _disconnectOperation = null);
  }

  Future<void> _disconnect() async {
    _disconnecting = true;
    lastLoginFailure = null;
    _restoring = false;
    _queuedForce = false;
    _generation++;
    _stored = false;
    _restoredPrincipal = null;
    final current = _session;
    _session = null;
    _key = null;
    sync.invalidateSession();
    try {
      try {
        if (current != null) await _saveConnection(current, enabled: false);
      } finally {
        try {
          if (current != null) {
            await _credentials.delete(current.ownerId, current.schoolId);
            if (_desiredKey == '${current.ownerId}|${current.schoolId}') {
              _credentialRevision++;
              _credentialKey = _desiredKey;
              _localLoginUsername = null;
              _localLoginLoading = false;
              _localLoginReadFailed = false;
            }
          }
        } finally {
          try {
            await current?.disconnect();
          } finally {
            await current?.retire();
          }
        }
      }
    } finally {
      _disconnecting = false;
      _notify();
    }
  }

  Future<void> _saveConnection(
    LmsWebSession current, {
    required bool enabled,
    bool allowPrincipalChange = false,
  }) async {
    final owner = _settings.dailyAccount()?.googleAccount?.email;
    final profile = _settings.load().academicProfile;
    if (owner == null ||
        normalizeLmsOwner(owner) != current.ownerId ||
        profile?.timetableUniversity != current.schoolId ||
        (enabled && !current.isAuthenticated) ||
        (!allowPrincipalChange &&
            enabled &&
            !_matchesSelectedPrincipal(current.principalId))) {
      return;
    }
    final principal = enabled ? current.principalId : null;
    final next = profile!.withLmsConnection(
      userId: principal,
      enabled: enabled,
    );
    if (next == profile) return;
    _configuredIntegrationEnabled = enabled;
    _configuredLmsUserId = next.lmsUserId;
    final changed = await _settings.updateLmsConnection(
      expectedGoogleEmail: owner,
      expectedSchoolId: current.schoolId,
      userId: principal,
      enabled: enabled,
      expectedLmsUserId: profile.lmsUserId,
      allowPrincipalChange: allowPrincipalChange,
      allowReenable: _configuringAutomaticLogin,
    );
    if (_disposed || !changed) return;
    await _onIntegrationChanged?.call();
  }

  bool _matchesSelectedPrincipal(String? principal) {
    final selected = _settings.load().academicProfile?.lmsUserId;
    return selected == null || principal == selected;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    sync.removeListener(_notify);
    sync.dispose();
    unawaited(_session?.retire().catchError((_) {}));
    super.dispose();
  }
}

/// A presentation-only reference keeps widget export independent of the command
/// service graph. It cannot create an LMS controller while commands are running.
class LmsPresentationState {
  LmsPresentationState({bool Function(CalendarEvent)? cachedVisibility})
    : _cachedVisibility = cachedVisibility;
  final bool Function(CalendarEvent)? _cachedVisibility;
  LmsController? controller;

  bool isEventVisible(CalendarEvent event) =>
      controller?.isEventVisible(event) ??
      _cachedVisibility?.call(event) ??
      (event.lms == null && !event.id.startsWith('lms:'));

  DateTime? get verifiedAt => controller?.sync.lastSuccess;
}
