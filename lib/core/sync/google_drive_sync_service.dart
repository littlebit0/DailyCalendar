import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException, IOException;
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';

import '../../features/events/domain/alarm_triggers.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_category.dart';
import '../../features/events/domain/event_repository.dart';
import '../../features/events/domain/event_schedule.dart';
import '../../features/events/domain/recurrence_rule.dart';
import '../../features/events/domain/event_deletion.dart';
import '../../features/imogi/data/imogi_store.dart';
import '../../features/events/data/event_template_store.dart';
import '../../features/timetable/data/timetable_store.dart';
import '../../features/timetable/data/timetable_sync_document.dart';
import 'event_merge.dart';
import 'sync_version.dart';
import 'settings_sync_document.dart';
import '../analytics/product_analytics.dart';
import '../auth/account_removal.dart';
import '../notifications/local_notification_service.dart'
    show runNotificationReconciliation;
import '../notifications/notification_service.dart';
import '../alarms/alarm_service.dart';
import '../settings/app_settings.dart';
import '../academic/academic_profile.dart';
import '../calendar/detached_occurrence_id.dart';
import '../lms/lms_models.dart';
import '../settings/settings_repository.dart';
import 'google_drive_auth_service.dart';
import 'sync_service.dart';
import 'paced_http_client.dart';

/// Our own budget for one `q` string, not a documented Drive limit; it keeps the
/// encoded request URI well below the sizes servers and proxies commonly accept.
const _maxDriveQueryLength = 4000;

/// Splits `name = '...'` conditions into groups whose OR-joined text stays within
/// [maxLength], keeping order and never dropping or repeating a condition. A
/// single over-long condition still forms its own group.
@visibleForTesting
List<List<String>> splitDriveNameConditions(
  Iterable<String> conditions, {
  int maxLength = _maxDriveQueryLength,
}) {
  const separatorLength = 4; // ' or '
  final groups = <List<String>>[];
  var current = <String>[];
  var length = 0;
  for (final condition in conditions) {
    final added = condition.length + (current.isEmpty ? 0 : separatorLength);
    if (current.isNotEmpty && length + added > maxLength) {
      groups.add(current);
      current = <String>[];
      length = 0;
    }
    length += condition.length + (current.isEmpty ? 0 : separatorLength);
    current.add(condition);
  }
  if (current.isNotEmpty) groups.add(current);
  return groups;
}

class GoogleDriveSyncService implements SyncService {
  GoogleDriveSyncService({
    required GoogleDriveAuthService authService,
    required EventRepository eventRepository,
    required NotificationService notificationService,
    AlarmService alarmService = const UnsupportedAlarmService(),
    required SettingsRepository settingsRepository,
    http.Client? httpClient,
    Duration changeSyncDelay = _defaultChangeSyncDelay,
    Duration driveRequestDelay = PacedHttpClient.defaultDelay,
    int driveConcurrency = defaultDriveConcurrency,
    List<Duration> driveRateLimitRetryDelays =
        PacedHttpClient.driveRateLimitRetryDelays,
    List<Duration> automaticRetryDelays = _automaticRetryDelays,
    ProductAnalytics analytics = const NoopProductAnalytics(),
    Future<void> Function()? onEventsChanged,
    DateTime Function()? now,
  }) : _authService = authService,
       _eventRepository = eventRepository,
       _notificationService = notificationService,
       _alarmService = alarmService,
       _settingsRepository = settingsRepository,
       _changeSyncDelay = changeSyncDelay,
       _retryDelays = automaticRetryDelays,
       _driveConcurrency = driveConcurrency,
       _analytics = analytics,
       _onEventsChanged = onEventsChanged,
       _now = now ?? DateTime.now {
    _httpClient = PacedHttpClient(
      client: httpClient ?? http.Client(),
      ownsClient: httpClient == null,
      delay: driveRequestDelay,
      validateRequest: () => _validateSyncSession?.call(),
      maxConcurrent: driveConcurrency,
      rateLimitRetryDelays: driveRateLimitRetryDelays,
    );
    _timetableStore.localRevisionNotifier.addListener(_timetableChanged);
    _imogiStore.localRevisionNotifier.addListener(_imogiChanged);
    _templateStore.localRevisionNotifier.addListener(_templatesChanged);
  }

  /// Event files are independent; a few parallel requests hide most of the
  /// per-request round trip without approaching Drive's per-user limits.
  static const defaultDriveConcurrency = 6;
  static const _legacySyncFileName = 'daily-sync-v1.json';
  static const _settingsFileName = 'daily-sync-v2-settings.json';
  static const _timetableFileName = 'daily-sync-v2-timetable.json';
  static const _imogiFileName = 'daily-sync-v2-imogi.json';
  // Must not start with the event prefix, or it would be read as an event.
  static const _templatesFileName = 'daily-sync-v2-templates.json';
  static const _eventFilePrefix = 'daily-sync-v2-event-';
  static const _eventFileSuffix = '.json';
  static const _v2FilePrefix = 'daily-sync-v2-';
  static const _driveHost = 'www.googleapis.com';
  static const _defaultChangeSyncDelay = Duration(seconds: 1);
  static const _automaticRetryDelays = <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 10),
    Duration(seconds: 30),
  ];

  final GoogleDriveAuthService _authService;
  final EventRepository _eventRepository;
  final NotificationService _notificationService;
  final AlarmService _alarmService;
  final SettingsRepository _settingsRepository;
  TimetableStore get _timetableStore => _settingsRepository.timetableStore;
  ImogiStore get _imogiStore => _settingsRepository.imogiStore;
  EventTemplateStore get _templateStore => _settingsRepository.eventTemplates;

  /// Timetable, event templates and imogi travel in the same "documents"
  /// requests (`includeTimetable`); each one uploads only what it owns.
  bool get _documentsPending =>
      _timetableStore.hasPendingSync ||
      _templateStore.hasPendingSync ||
      _imogiStore.hasPendingSync;

  static const _settingsLabel = '설정';
  static const _timetableLabel = '시간표';
  static const _imogiLabel = '잊모기';
  static const _templatesLabel = '일정 템플릿';

  /// Whether a document still has a change this run could have uploaded. Not
  /// so when the saved value here or the file on Drive cannot be read: the
  /// change stays pending, but does not fail the run.
  bool get _timetableUploadPending =>
      _timetableStore.hasPendingSync &&
      _timetableStore.loadError == null &&
      !_unreadableDriveDocuments.contains(_timetableLabel);
  bool get _imogiUploadPending =>
      _imogiStore.hasPendingSync &&
      _imogiStore.loadError == null &&
      !_unreadableDriveDocuments.contains(_imogiLabel);
  bool get _templatesUploadPending =>
      _templateStore.hasPendingSync &&
      _templateStore.loadError == null &&
      !_unreadableDriveDocuments.contains(_templatesLabel);
  bool get _settingsUploadPending =>
      _settingsRepository.hasPendingSettingsSync &&
      !_unreadableDriveDocuments.contains(_settingsLabel);
  bool get _uploadableDocumentsPending =>
      _timetableUploadPending || _templatesUploadPending || _imogiUploadPending;

  /// Stores the running sync left out because they could not be read.
  final _skippedUnreadableDocuments = <String>{};

  /// Documents the running sync left out because their Drive file could not be
  /// read. Neither side is changed; the rest of the run goes on.
  final _unreadableDriveDocuments = <String>{};
  // A downloaded document was not merged, so the change cursor must stay.
  var _remoteMergeSkipped = false;

  /// An unreadable store is neither uploaded (it would overwrite Drive) nor
  /// merged with a download. The rest of the run goes on.
  bool _skipUnreadable(Object? loadError, String label) {
    if (loadError == null) return false;
    _skippedUnreadableDocuments.add(label);
    return true;
  }

  /// Downloads a document to merge here. When its file cannot be read the
  /// change cursor stays, so the next check reads it again.
  Future<T?> _downloadReadable<T>(
    String label,
    Future<T?> Function() download,
  ) async {
    try {
      return await download();
    } on _CorruptDocument {
      _unreadableDriveDocuments.add(label);
      _remoteMergeSkipped = true;
      return null;
    }
  }

  /// Uploads a document unless its Drive file cannot be read: overwriting
  /// could lose what another device or app version stored there.
  Future<void> _backupReadable(
    String label,
    Future<void> Function() backup,
  ) async {
    if (_unreadableDriveDocuments.contains(label)) return;
    try {
      await backup();
    } on _CorruptDocument {
      _unreadableDriveDocuments.add(label);
    }
  }

  late final PacedHttpClient _httpClient;
  final Duration _changeSyncDelay;
  final List<Duration> _retryDelays;
  final int _driveConcurrency;
  final ProductAnalytics _analytics;
  final Future<void> Function()? _onEventsChanged;

  /// A sync changed a stored event since the briefing was last scheduled.
  bool _briefingOutdated = false;
  final DateTime Function() _now;
  EventSyncMaintenance? get _maintenance =>
      _eventRepository is EventSyncMaintenance
      ? _eventRepository as EventSyncMaintenance
      : null;
  RemoteEventFileCache? get _remoteFileCache =>
      _eventRepository is RemoteEventFileCache
      ? _eventRepository as RemoteEventFileCache
      : null;
  SeriesBaseStore? get _seriesBaseStore => _eventRepository is SeriesBaseStore
      ? _eventRepository as SeriesBaseStore
      : null;
  Future<void>? _syncInFlight;
  int _sessionGeneration = 0;
  VoidCallback? _validateSyncSession;

  (String?, String?, String?) get _accountIdentity => (
    _settingsRepository.dailyAccount()?.id,
    _settingsRepository.dailyAccount()?.googleAccount?.email.toLowerCase(),
    _authService.currentAccount?.email.toLowerCase(),
  );
  String? get _lmsOwner =>
      _authService.currentAccount?.email ??
      _settingsRepository.dailyAccount()?.googleAccount?.email;

  bool _canSyncEvent(CalendarEvent event) => event.isVisibleToOwner(_lmsOwner);
  bool _canSyncDeletion(EventDeletion deletion) =>
      deletion.isVisibleToOwner(_lmsOwner);
  StreamSubscription<GoogleDriveAccount?>? _accountSubscription;
  Timer? _changeSyncTimer;
  // Each kind of sync has its own retries: one kind failing or using them up
  // must not leave another without any (#1317).
  final _automaticRetryTimers = <_SyncRequestKind, Timer>{};
  final _automaticRetryCounts = <_SyncRequestKind, int>{};
  final _pendingSyncRequests = <_PendingSyncRequest>[];
  final _queuedEventIds = <String>{};
  final _syncStageDurationsMs = <AnalyticsSyncStage, int>{};
  final _syncStageStopwatch = Stopwatch();
  AnalyticsSyncStage? _syncStage;
  // Above 0 while [whilePaused] runs.
  var _pauses = 0;
  var _started = false;
  var _manualRestoreDepth = 0;
  // Drive IDs of the unreadable event files the running sync skipped.
  final _skippedCorruptEventFiles = <String>{};
  // Events the running sync could not back up because of such a file. They
  // stay pending; overwriting could lose a newer change of another device.
  final _corruptBackupEventIds = <String>{};

  /// Called for every failed sync run (startup, uploads after edits, automatic
  /// retries), except sign-in problems and cancellations. Used for automatic
  /// error reports; must not throw.
  void Function(Object error, StackTrace stackTrace)? onSyncFailure;

  final statusNotifier = ValueNotifier<GoogleDriveSyncStatus>(
    const GoogleDriveSyncStatus(),
  );
  final settingsRevisionNotifier = ValueNotifier<int>(0);

  @override
  Future<void> start() {
    return _start(runInitialRestore: true);
  }

  Future<void> startListeningOnly({bool flushPendingChanges = true}) {
    return _start(
      runInitialRestore: false,
      flushPendingChanges: flushPendingChanges,
    );
  }

  Future<void> _start({
    required bool runInitialRestore,
    bool flushPendingChanges = true,
  }) async {
    final generation = _sessionGeneration;
    final account = _settingsRepository.dailyAccount();
    void validateStartup() {
      final current = _settingsRepository.dailyAccount();
      if (generation != _sessionGeneration ||
          account?.id != current?.id ||
          account?.googleAccount?.email != current?.googleAccount?.email) {
        throw const GoogleDriveAuthException('Google Drive 계정이 바뀌었어요.');
      }
    }

    if (_started) {
      if (!runInitialRestore && !flushPendingChanges) {
        return;
      }
      if (runInitialRestore) {
        await checkForRemoteChangesNow();
        validateStartup();
        await syncPendingChangesNow();
        return;
      }
      return syncPendingChangesNow();
    }
    await _authService.initialize();
    validateStartup();
    _started = true;
    _accountSubscription = _authService.accountChanges.listen((account) {
      if (account != null) {
        _requestAutomaticChangeCheck();
      }
    });
    if (runInitialRestore) {
      await checkForRemoteChangesNow();
    }
    if (flushPendingChanges) {
      validateStartup();
      await syncPendingChangesNow();
    }
  }

  @override
  Future<void> queueEventUpsert(CalendarEvent event) {
    if (!_canSyncEvent(event)) return Future.value();
    _queuedEventIds.add(event.id);
    _queueChangeSync();
    return Future.value();
  }

  @override
  Future<void> queueEventDelete(String eventId) {
    _queuedEventIds.add(eventId);
    _queueChangeSync();
    return Future.value();
  }

  @override
  Future<void> queueSettingsBackup() {
    _queueChangeSync();
    return Future.value();
  }

  void _timetableChanged() {
    if (_started && _timetableStore.hasPendingSync) _queueChangeSync();
  }

  void _imogiChanged() {
    if (_started && _imogiStore.hasPendingSync) _queueChangeSync();
  }

  void _templatesChanged() {
    if (_started && _templateStore.hasPendingSync) _queueChangeSync();
  }

  Future<void> syncNow({bool promptIfNecessary = false}) async {
    final eventIds = await _takePendingEventIds();
    await _enqueueSync(
      _SyncRequestKind.backupThenDetectRemoteChanges,
      initializeChangeToken: true,
      promptIfNecessary: promptIfNecessary,
      eventIds: eventIds,
      includeSettings: _settingsRepository.hasPendingSettingsSync,
      includeTimetable: _documentsPending,
    );
  }

  Future<void> syncOnResume({bool promptIfNecessary = false}) async {
    final eventIds = await _takePendingEventIds();
    await _enqueueSync(
      _SyncRequestKind.backupThenDetectRemoteChanges,
      promptIfNecessary: promptIfNecessary,
      eventIds: eventIds,
      includeSettings: _settingsRepository.hasPendingSettingsSync,
      includeTimetable: _documentsPending,
      initializeChangeToken: true,
    );
  }

  Future<void> checkForRemoteChangesNow({
    bool promptIfNecessary = false,
    bool initializeChangeToken = true,
  }) {
    return _enqueueSync(
      _SyncRequestKind.detectRemoteChanges,
      promptIfNecessary: promptIfNecessary,
      initializeChangeToken: initializeChangeToken,
    );
  }

  Future<void> backupNow({
    bool promptIfNecessary = false,
    Set<String>? eventIds,
    bool? includeSettings,
    bool? includeTimetable,
  }) {
    final shouldIncludeSettings = includeSettings ?? eventIds == null;
    final shouldIncludeTimetable =
        includeTimetable ?? (eventIds == null && _documentsPending);
    if (!shouldIncludeSettings &&
        !shouldIncludeTimetable &&
        eventIds != null &&
        eventIds.isEmpty) {
      return Future.value();
    }
    return _enqueueSync(
      _SyncRequestKind.backupOnly,
      promptIfNecessary: promptIfNecessary,
      eventIds: eventIds,
      includeSettings: shouldIncludeSettings,
      includeTimetable: shouldIncludeTimetable,
    );
  }

  Future<void> restoreNow({bool promptIfNecessary = false}) async {
    _manualRestoreDepth += 1;
    _changeSyncTimer?.cancel();
    _changeSyncTimer = null;
    var succeeded = false;
    try {
      await _enqueueSync(
        _SyncRequestKind.restoreOnly,
        promptIfNecessary: promptIfNecessary,
        prioritize: true,
      );
      succeeded = true;
    } finally {
      _manualRestoreDepth -= 1;
      if (succeeded &&
          _manualRestoreDepth == 0 &&
          (_queuedEventIds.isNotEmpty ||
              _documentsPending ||
              _settingsRepository.hasPendingSettingsSync)) {
        _queueChangeSync();
      }
    }
  }

  Future<void> syncPendingChangesNow({
    bool promptIfNecessary = false,
    bool restoreAfterBackup = false,
  }) async {
    final eventIds = await _takePendingEventIds();
    final includeSettings = _settingsRepository.hasPendingSettingsSync;
    final includeTimetable = _documentsPending;

    if (restoreAfterBackup) {
      await _enqueueSync(
        _SyncRequestKind.backupThenDetectRemoteChanges,
        initializeChangeToken: true,
        promptIfNecessary: promptIfNecessary,
        eventIds: eventIds,
        includeSettings: includeSettings,
        includeTimetable: includeTimetable,
      );
    } else if (eventIds.isNotEmpty || includeSettings || includeTimetable) {
      await backupNow(
        promptIfNecessary: promptIfNecessary,
        eventIds: eventIds,
        includeSettings: includeSettings,
        includeTimetable: includeTimetable,
      );
    } else {
      // Everything a failed backup left behind has been sent since.
      _resetAutomaticRetry(_SyncRequestKind.backupOnly);
    }
  }

  /// Downloads the current v2 event snapshots without writing to the local
  /// repository. Startup schema migration uses this before Drift opens the
  /// database so it can merge remote changes into a validated working copy.
  List<EventDeletion> migrationDeletions = const [];

  Future<List<CalendarEvent>?> downloadEventsForMigration() async {
    migrationDeletions = const [];
    final headers = await _authService.authorizationHeaders(
      promptIfNecessary: false,
    );
    if (headers == null) return null;
    // Startup migration runs before the database may be opened through Drift;
    // touching the file cache would upgrade it ahead of the protected snapshot.
    final records = await _downloadEventFiles(
      headers,
      await _listEventFiles(headers),
      useCache: false,
    );
    migrationDeletions = records
        .map((record) => record.deletion)
        .whereType<EventDeletion>()
        .where(_canSyncDeletion)
        .toList();
    return records
        .map((record) => record.event)
        .whereType<CalendarEvent>()
        .where(_canSyncEvent)
        .toList();
  }

  Future<Set<String>> _takePendingEventIds() async {
    _changeSyncTimer?.cancel();
    await _maintenance?.compactDeletedEvents(_now());
    final eventIds = <String>{};
    final queued = _queuedEventIds.toList();
    _queuedEventIds.removeAll(queued);
    for (final id in queued) {
      final event = await _eventRepository.findById(id);
      if (event != null && _canSyncEvent(event)) eventIds.add(id);
    }
    final pendingEvents = await _eventRepository.pendingSyncEvents();
    eventIds.addAll(
      pendingEvents.where(_canSyncEvent).map((event) => event.id),
    );
    eventIds.addAll(
      (await _maintenance?.deletionRecords(pendingOnly: true) ??
              const <EventDeletion>[])
          .where(_canSyncDeletion)
          .map((item) => item.id),
    );
    return eventIds;
  }

  Future<bool> hasPendingChanges() async =>
      _backupRemovalUnfinished ||
      _documentsPending ||
      _settingsRepository.hasPendingSettingsSync ||
      await _eventsPending();

  /// A withdrawal or unlinking began deleting the Drive backup and has not
  /// finished: Drive cannot be called up to date, and an upload would bring
  /// back what the user asked to delete.
  bool get _backupRemovalUnfinished =>
      switch (_settingsRepository.accountRemoval?.kind) {
        AccountRemovalKind.delete || AccountRemovalKind.disconnect => true,
        AccountRemovalKind.logout || null => false,
      };

  /// Stores every event, deletion and document on this device as pending,
  /// whatever Drive still has, and makes the next check compare with all of
  /// Drive. Without the deletions another device could bring old events back.
  Future<void> markEverythingForUpload() async {
    await _settingsRepository.clearDriveChangePageToken();
    await _maintenance?.requeueDeletions();
    await _queueEventsMissingFromDrive(const {}, includeDeleted: true);
    await _queueDocumentsMissingFromDrive(
      settings: true,
      timetable: true,
      imogi: true,
      templates: true,
    );
  }

  /// [except] holds event IDs that do not count.
  Future<bool> _eventsPending({Set<String> except = const {}}) async =>
      (await _eventRepository.pendingSyncEvents()).any(
        (event) => _canSyncEvent(event) && !except.contains(event.id),
      ) ||
      (await _maintenance?.deletionRecords(pendingOnly: true) ??
              const <EventDeletion>[])
          .any((item) => _canSyncDeletion(item) && !except.contains(item.id));

  /// Runs [action], which deletes the Drive backup, with no sync running and
  /// none allowed to start: an upload that Drive has not received yet would put
  /// a file back. The waiting retry is dropped as well. The changes stay
  /// stored as pending, and are tried again when [action] fails.
  Future<T> whilePaused<T>(Future<T> Function() action) async {
    _pauses++;
    var failed = true;
    try {
      _dropWaitingSyncs();
      await whenIdle();
      final result = await action();
      failed = false;
      return result;
    } finally {
      _pauses--;
      if (_pauses == 0) {
        _dropWaitingSyncs();
        if (failed && _started && !_syncBlocked) {
          unawaited(syncPendingChangesNow().catchError((_) {}));
        }
      }
    }
  }

  void _dropWaitingSyncs() {
    _changeSyncTimer?.cancel();
    _changeSyncTimer = null;
    _cancelAutomaticRetries();
    _queuedEventIds.clear();
    _cancelQueuedRequests();
  }

  bool get _syncBlocked => _pauses > 0 || _backupRemovalUnfinished;

  /// [beforeDelete] runs once, after Drive answered and before the first file is
  /// deleted. When it was not called, the backup is untouched.
  Future<void> deleteCloudBackup({
    bool promptIfNecessary = false,
    Future<void> Function()? beforeDelete,
  }) => whilePaused(() async {
    final headers = await _authService.authorizationHeaders(
      promptIfNecessary: promptIfNecessary,
    );
    if (headers == null) {
      throw const GoogleDriveAuthException('Google Drive 연결이 필요합니다.');
    }

    final files = <_DriveFile>[
      ...await _listFiles(
        headers,
        "name contains '$_v2FilePrefix' and trashed = false",
      ),
      ...await _listFiles(
        headers,
        "name = '$_legacySyncFileName' and trashed = false",
      ),
    ];

    if (files.isNotEmpty) await beforeDelete?.call();
    await _mapConcurrently(files, (file) async {
      final response = await _httpClient.delete(
        Uri.https(_driveHost, '/drive/v3/files/${file.id}'),
        headers: headers,
      );
      _throwIfFailed(response);
    });
  });

  Future<void> stop() async {
    _sessionGeneration++;
    _started = false;
    _changeSyncTimer?.cancel();
    _changeSyncTimer = null;
    _cancelAutomaticRetries();
    _queuedEventIds.clear();
    _cancelQueuedRequests();
    final inFlight = _syncInFlight;
    if (inFlight != null) {
      await inFlight.catchError((_) {});
    }
    await _accountSubscription?.cancel();
    _accountSubscription = null;
    _started = false;
    statusNotifier.value = const GoogleDriveSyncStatus();
  }

  void dispose() {
    _sessionGeneration++;
    _timetableStore.localRevisionNotifier.removeListener(_timetableChanged);
    _imogiStore.localRevisionNotifier.removeListener(_imogiChanged);
    _templateStore.localRevisionNotifier.removeListener(_templatesChanged);
    _cancelQueuedRequests();
    _changeSyncTimer?.cancel();
    _cancelAutomaticRetries();
    unawaited(_accountSubscription?.cancel());
    statusNotifier.dispose();
    settingsRevisionNotifier.dispose();
    _httpClient.close();
  }

  void _cancelQueuedRequests() {
    for (final request in _pendingSyncRequests) {
      for (final completer in request.completers) {
        if (!completer.isCompleted) {
          completer.completeError(
            const GoogleDriveAuthException('동기화를 취소했어요.'),
          );
        }
      }
    }
    _pendingSyncRequests.clear();
  }

  Future<void> _enqueueSync(
    _SyncRequestKind kind, {
    required bool promptIfNecessary,
    Set<String>? eventIds,
    bool includeSettings = false,
    bool includeTimetable = false,
    bool initializeChangeToken = false,
    bool prioritize = false,
  }) {
    if (_syncBlocked) {
      const error = GoogleDriveSyncException('탈퇴나 연동 해지가 끝나지 않아 동기화를 멈췄어요.');
      statusNotifier.value = statusNotifier.value.copyWith(
        syncing: false,
        message: '동기화 실패',
        clearProgress: true,
        error: error.message,
      );
      return Future.error(error);
    }
    final completer = Completer<void>();
    for (final pending in _pendingSyncRequests.reversed) {
      if (pending.canMerge(kind, eventIds)) {
        pending.merge(
          promptIfNecessary: promptIfNecessary,
          eventIds: eventIds,
          includeSettings: includeSettings,
          includeTimetable: includeTimetable,
          initializeChangeToken: initializeChangeToken,
          completer: completer,
          retryAttempt: Zone.current[_retryAttemptKey] as int?,
        );
        return completer.future;
      }
    }

    final request = _PendingSyncRequest(
      retryAttempt: Zone.current[_retryAttemptKey] as int?,
      kind: kind,
      promptIfNecessary: promptIfNecessary,
      eventIds: eventIds == null ? null : Set<String>.from(eventIds),
      includeSettings: includeSettings,
      includeTimetable: includeTimetable,
      initializeChangeToken: initializeChangeToken,
      completers: [completer],
    );
    if (prioritize) {
      _pendingSyncRequests.insert(0, request);
    } else {
      _pendingSyncRequests.add(request);
    }

    if (_syncInFlight == null) {
      _startSyncDrain();
    }
    return completer.future;
  }

  /// Completes once no sync is running or queued, so follow-up work that must
  /// see the merged events (not a mid-restore snapshot) can wait for it.
  Future<void> whenIdle() async {
    while (_syncInFlight != null) {
      await _syncInFlight!.catchError((Object _) {});
    }
  }

  void _startSyncDrain() {
    final future = _drainSyncQueue().whenComplete(() {
      _syncInFlight = null;
      if (_pendingSyncRequests.isNotEmpty) {
        _startSyncDrain();
      }
    });
    _syncInFlight = future;
  }

  Future<void> _drainSyncQueue() async {
    while (_pendingSyncRequests.isNotEmpty) {
      final request = _pendingSyncRequests.removeAt(0);
      try {
        await _runSyncRequest(request);
        for (final completer in request.completers) {
          if (!completer.isCompleted) {
            completer.complete();
          }
        }
      } on Object catch (error, stackTrace) {
        for (final completer in request.completers) {
          if (!completer.isCompleted) {
            completer.completeError(error, stackTrace);
          }
        }
      }
    }
  }

  void _queueChangeSync() {
    _changeSyncTimer?.cancel();
    if (_manualRestoreDepth > 0) {
      _changeSyncTimer = null;
      return;
    }
    _changeSyncTimer = Timer(_changeSyncDelay, _requestQueuedEventBackup);
  }

  void _requestAutomaticChangeCheck() {
    if (!_started) return;
    unawaited(checkForRemoteChangesNow().catchError((_) {}));
  }

  void _requestQueuedEventBackup() {
    final eventIds = Set<String>.from(_queuedEventIds);
    _queuedEventIds.clear();
    final includeSettings = _settingsRepository.hasPendingSettingsSync;
    final includeTimetable = _documentsPending;
    if (eventIds.isEmpty && !includeSettings && !includeTimetable) {
      return;
    }
    unawaited(
      backupNow(
        eventIds: eventIds,
        includeSettings: includeSettings,
        includeTimetable: includeTimetable,
      ).catchError((_) {}),
    );
  }

  Future<void> _runSyncRequest(_PendingSyncRequest request) async {
    final generation = _sessionGeneration;
    var identity = _accountIdentity;
    void validateSession() {
      if (generation != _sessionGeneration || identity != _accountIdentity) {
        throw const GoogleDriveAuthException('Google Drive 계정이 바뀌었어요.');
      }
    }

    _validateSyncSession = validateSession;
    final stopwatch = Stopwatch()..start();
    _skippedUnreadableDocuments.clear();
    _unreadableDriveDocuments.clear();
    _syncStageDurationsMs.clear();
    _syncStage = null;
    _skippedCorruptEventFiles.clear();
    _corruptBackupEventIds.clear();
    final analyticsOperation = _analyticsOperation(request.kind);
    final analyticsTrigger = _analyticsTrigger(request);
    // Only a request created by the automatic retry timer is numbered (from 2);
    // every other sync, including a manual one that happens to run while a
    // retry is pending, is a first attempt of its own.
    final analyticsAttempt = request.retryAttempt ?? 1;
    _recordAnalytics(
      AnalyticsRecord.syncStarted(
        analyticsOperation,
        trigger: analyticsTrigger,
        attempt: analyticsAttempt,
      ),
    );
    final message = switch (request.kind) {
      _SyncRequestKind.backupOnly => '백업 중',
      _SyncRequestKind.restoreOnly => '복원 중',
      _SyncRequestKind.backupThenRestore => '동기화 중',
      _SyncRequestKind.detectRemoteChanges => '다른 기기 변경 확인 중',
      _SyncRequestKind.backupThenDetectRemoteChanges => '동기화 중',
    };
    statusNotifier.value = statusNotifier.value.copyWith(
      syncing: true,
      message: message,
      clearError: true,
      clearProgress: true,
    );
    Map<String, String>? usedHeaders;
    try {
      var completionMessage = switch (request.kind) {
        _SyncRequestKind.backupOnly => '백업 완료',
        _SyncRequestKind.restoreOnly => '복원 완료',
        _SyncRequestKind.backupThenRestore => '동기화 완료',
        _SyncRequestKind.detectRemoteChanges => '최신 상태',
        _SyncRequestKind.backupThenDetectRemoteChanges => '동기화 완료',
      };
      // A Google login alone is not consent to upload: Drive must be linked.
      final linkedEmail = identity.$2;
      if (linkedEmail == null) {
        throw const GoogleDriveAuthException('Google Drive 연결이 필요합니다.');
      }
      final headers = await _authService.authorizationHeaders(
        promptIfNecessary: request.promptIfNecessary,
      );
      if (headers == null) {
        throw const GoogleDriveAuthException('Google Drive 연결이 필요합니다.');
      }
      usedHeaders = headers;
      // Restoring token metadata can populate a previously absent auth account.
      // This is valid only while the linked Daily identity is unchanged.
      if (identity.$3 == null &&
          identity.$1 == _accountIdentity.$1 &&
          identity.$2 == _accountIdentity.$2) {
        identity = _accountIdentity;
      }
      validateSession();
      final authenticatedEmail = identity.$3;
      if (authenticatedEmail != null && linkedEmail != authenticatedEmail) {
        throw const GoogleDriveAuthException('Google Drive 계정이 바뀌었어요.');
      }

      switch (request.kind) {
        case _SyncRequestKind.backupOnly:
          _enterSyncStage(AnalyticsSyncStage.backup);
          final conflicts = await _backup(
            headers,
            eventIds: request.eventIds,
            includeSettings: request.includeSettings,
            includeTimetable: request.includeTimetable,
          );
          if (conflicts > 0) {
            throw const GoogleDriveSyncException(
              '다른 기기에 더 새로운 변경이 있어 일부 백업을 미뤘어요. 복원한 뒤 다시 백업해 주세요.',
            );
          }
          if (request.includeSettings && _settingsUploadPending) {
            throw const GoogleDriveSyncException(
              '아직 합쳐지지 않은 설정 변경이 남아 있어요. 복원한 뒤 다시 백업해 주세요.',
            );
          }
          if (request.includeTimetable && _timetableUploadPending) {
            throw const GoogleDriveSyncException(
              '아직 동기화되지 않은 시간표 변경이 남아 있어요. 다시 시도해 주세요.',
              retryable: true,
            );
          }
          if (request.includeTimetable && _imogiUploadPending) {
            throw const GoogleDriveSyncException(
              '아직 동기화되지 않은 잊모기 변경이 남아 있어요. 다시 시도해 주세요.',
              retryable: true,
            );
          }
          if (request.includeTimetable && _templatesUploadPending) {
            throw const GoogleDriveSyncException(
              '아직 동기화되지 않은 일정 템플릿 변경이 남아 있어요. 다시 시도해 주세요.',
              retryable: true,
            );
          }
          break;
        case _SyncRequestKind.restoreOnly:
          await _restore(headers);
          break;
        case _SyncRequestKind.backupThenRestore:
          _enterSyncStage(AnalyticsSyncStage.backup);
          final eventIds = request.eventIds;
          if (eventIds != null && eventIds.isNotEmpty) {
            await _backupQueuedEvents(headers, eventIds);
          }
          if (request.includeSettings) {
            await _backupSettings(headers);
          }
          if (request.includeTimetable) await _backupDocuments(headers);
          statusNotifier.value = statusNotifier.value.copyWith(message: '복원 중');
          await _restore(headers);
          break;
        case _SyncRequestKind.detectRemoteChanges:
          final restored = await _detectAndRestoreExternalChanges(
            headers,
            initializeIfNeeded: request.initializeChangeToken,
          );
          completionMessage = restored ? '다른 기기 변경 복원 완료' : '최신 상태';
          break;
        case _SyncRequestKind.backupThenDetectRemoteChanges:
          _enterSyncStage(AnalyticsSyncStage.backup);
          final eventIds = request.eventIds;
          final remoteConflictIds = <String>{};
          if (eventIds != null && eventIds.isNotEmpty) {
            await _backupQueuedEvents(
              headers,
              eventIds,
              conflicts: remoteConflictIds,
            );
          }
          if (request.includeSettings) {
            await _backupSettings(headers);
          }
          if (request.includeTimetable) await _backupDocuments(headers);
          statusNotifier.value = statusNotifier.value.copyWith(
            message: '다른 기기 변경 확인 준비 중',
          );
          final restored = await _detectAndRestoreExternalChanges(
            headers,
            initializeIfNeeded: request.initializeChangeToken,
          );
          // A local edit with an older clock may conflict with a snapshot
          // already covered by the saved cursor. Fetch only those winners.
          var conflictRestored = false;
          _enterSyncStage(AnalyticsSyncStage.download);
          final conflictEvents = remoteConflictIds.isEmpty
              ? null
              : await _downloadEventFiles(
                  headers,
                  await _listEventFilesForIds(headers, remoteConflictIds),
                );
          final remoteSettings =
              request.includeSettings &&
                  _settingsRepository.hasPendingSettingsSync
              ? await _downloadReadable(
                  _settingsLabel,
                  () => _downloadRestorableSettings(headers),
                )
              : null;
          _enterSyncStage(AnalyticsSyncStage.apply);
          if (conflictEvents != null) {
            conflictRestored = await _applyDownloadedEvents(conflictEvents);
          }
          if (remoteSettings != null) {
            conflictRestored =
                await _applyDownloadedSettings(remoteSettings) ||
                conflictRestored;
          }
          if (conflictRestored) await _refreshWidgets();
          completionMessage = restored || conflictRestored
              ? '동기화 완료 · 다른 기기 변경 복원'
              : '동기화 완료';
          break;
      }
      validateSession();
      if (request.kind == _SyncRequestKind.backupThenRestore ||
          request.kind == _SyncRequestKind.backupThenDetectRemoteChanges) {
        _enterSyncStage(AnalyticsSyncStage.backup);
        final remaining = await _takePendingEventIds();
        final conflicts = await _backup(
          headers,
          eventIds: remaining,
          includeSettings: _settingsRepository.hasPendingSettingsSync,
          includeTimetable: _documentsPending,
        );
        if (conflicts > 0 ||
            _uploadableDocumentsPending ||
            _settingsUploadPending ||
            await _eventsPending(except: _corruptBackupEventIds)) {
          throw const GoogleDriveSyncException(
            '아직 동기화되지 않은 변경이 남아 있어요. 다시 시도해 주세요.',
            retryable: true,
          );
        }
        // Every synced row now equals its Drive file.
        final account = _syncAccount;
        if (account != null) {
          await _seriesBaseStore?.addMissingSeriesBases(account);
        }
      }
      if (_skippedUnreadableDocuments.isNotEmpty) {
        completionMessage =
            '$completionMessage · 읽을 수 없는 ${_skippedUnreadableDocuments.join('·')} 데이터는 건너뛰었어요';
      }
      _resetAutomaticRetry(request.kind);
      if (_skippedCorruptEventFiles.isNotEmpty) {
        completionMessage =
            '$completionMessage · 읽을 수 없는 일정 파일 ${_skippedCorruptEventFiles.length}개는 건너뛰었어요';
      }
      if (_unreadableDriveDocuments.isNotEmpty) {
        completionMessage =
            '$completionMessage · Google Drive에서 읽을 수 없는 ${_unreadableDriveDocuments.join('·')} 데이터는 건너뛰었어요';
      }
      statusNotifier.value = statusNotifier.value.copyWith(
        syncing: false,
        lastSyncedAt: DateTime.now(),
        message: completionMessage,
        clearError: true,
        reconnectRequired: false,
        clearProgress: true,
      );
      _enterSyncStage(null);
      _recordAnalytics(
        AnalyticsRecord.sync(
          analyticsOperation,
          trigger: analyticsTrigger,
          outcome: AnalyticsOutcome.succeeded,
          durationMs: stopwatch.elapsedMilliseconds,
          attempt: analyticsAttempt,
          stageDurationsMs: _syncStageDurationsMs,
        ),
      );
    } on Object catch (error, stackTrace) {
      _enterSyncStage(null);
      if (generation != _sessionGeneration || identity != _accountIdentity) {
        if (generation == _sessionGeneration) {
          statusNotifier.value = const GoogleDriveSyncStatus();
        }
        _recordAnalytics(
          AnalyticsRecord.syncAbandoned(
            analyticsOperation,
            trigger: analyticsTrigger,
            reason: AnalyticsSyncAbandonReason.sessionChanged,
            durationMs: stopwatch.elapsedMilliseconds,
            attempt: analyticsAttempt,
          ),
        );
        rethrow;
      }
      _scheduleAutomaticRetry(request, error);
      if (error is! GoogleDriveAuthException &&
          categorizeAnalyticsError(error) != AnalyticsErrorCode.canceled) {
        try {
          onSyncFailure?.call(error, stackTrace);
        } on Object {
          // Reporting never changes the sync outcome.
        }
      }
      final rejected = error is GoogleDriveSyncException
          ? error.reconnectRequired
          : usedHeaders == null && _authService.reconnectRequired;
      if (rejected && usedHeaders != null) {
        unawaited(_authService.discardRejectedToken(usedHeaders));
      }
      statusNotifier.value = statusNotifier.value.copyWith(
        syncing: false,
        reconnectRequired: rejected ? true : null,
        message: '동기화 실패',
        clearProgress: true,
        error: _syncErrorMessage(error),
      );
      _recordAnalytics(
        AnalyticsRecord.sync(
          analyticsOperation,
          trigger: analyticsTrigger,
          outcome:
              categorizeAnalyticsError(error) == AnalyticsErrorCode.canceled
              ? AnalyticsOutcome.canceled
              : AnalyticsOutcome.failed,
          durationMs: stopwatch.elapsedMilliseconds,
          errorCode: categorizeAnalyticsError(error),
          attempt: analyticsAttempt,
          stageDurationsMs: _syncStageDurationsMs,
        ),
      );
      rethrow;
    } finally {
      _validateSyncSession = null;
      // Also after a later step failed: the events are stored by then.
      if (generation == _sessionGeneration && identity == _accountIdentity) {
        await _updateBriefing();
      }
    }
  }

  /// The briefing's text is written when it is scheduled, so events received in
  /// this sync need a new one. Best effort: a failure does not fail the sync,
  /// and the next one tries again.
  Future<void> _updateBriefing() async {
    if (!_briefingOutdated) return;
    try {
      final settings = _settingsRepository.load();
      if (settings.morningBriefingEnabled) {
        await _notificationService.scheduleMorningBriefing(
          hour: settings.morningBriefingHour,
          minute: settings.morningBriefingMinute,
        );
      }
      _briefingOutdated = false;
    } on Object {
      // Kept as outdated.
    }
  }

  /// Ends the running sync stage, adds its time, and starts [stage]. Stages are
  /// sequential within one run, so the times never overlap.
  void _enterSyncStage(AnalyticsSyncStage? stage) {
    final previous = _syncStage;
    if (previous != null) {
      _syncStageDurationsMs[previous] =
          (_syncStageDurationsMs[previous] ?? 0) +
          _syncStageStopwatch.elapsedMilliseconds;
    }
    _syncStage = stage;
    _syncStageStopwatch
      ..reset()
      ..start();
  }

  AnalyticsSyncOperation _analyticsOperation(_SyncRequestKind kind) {
    return switch (kind) {
      _SyncRequestKind.backupOnly => AnalyticsSyncOperation.backup,
      _SyncRequestKind.restoreOnly => AnalyticsSyncOperation.restore,
      _SyncRequestKind.backupThenRestore =>
        AnalyticsSyncOperation.backupThenRestore,
      _SyncRequestKind.detectRemoteChanges =>
        AnalyticsSyncOperation.detectRemoteChanges,
      _SyncRequestKind.backupThenDetectRemoteChanges =>
        AnalyticsSyncOperation.backupThenDetectRemoteChanges,
    };
  }

  AnalyticsTrigger _analyticsTrigger(_PendingSyncRequest request) {
    if (request.promptIfNecessary) return AnalyticsTrigger.manual;
    return switch (request.kind) {
      _SyncRequestKind.backupOnly => AnalyticsTrigger.localChange,
      _SyncRequestKind.backupThenDetectRemoteChanges => AnalyticsTrigger.resume,
      _SyncRequestKind.detectRemoteChanges =>
        request.initializeChangeToken
            ? AnalyticsTrigger.startup
            : AnalyticsTrigger.automatic,
      _ => AnalyticsTrigger.automatic,
    };
  }

  void _recordAnalytics(AnalyticsRecord record) {
    unawaited(_analytics.record(record).catchError((_) {}));
  }

  void _cancelAutomaticRetries() {
    for (final timer in _automaticRetryTimers.values) {
      timer.cancel();
    }
    _automaticRetryTimers.clear();
    _automaticRetryCounts.clear();
  }

  /// A sync of [kind] succeeded, so its failures are over. A waiting backup
  /// retry stays: the backup may have been of other events than the ones that
  /// failed, and a retry with nothing left to send uploads nothing.
  void _resetAutomaticRetry(_SyncRequestKind kind) {
    if (kind == _SyncRequestKind.backupOnly &&
        _automaticRetryTimers[kind] != null) {
      return;
    }
    _automaticRetryTimers.remove(kind)?.cancel();
    _automaticRetryCounts.remove(kind);
  }

  void _scheduleAutomaticRetry(_PendingSyncRequest request, Object error) {
    final kind = request.kind;
    final retries = _automaticRetryCounts[kind] ?? 0;
    if (_pauses > 0 ||
        request.promptIfNecessary ||
        !_isRetryableSyncError(error) ||
        _automaticRetryTimers[kind] != null ||
        retries >= _retryDelays.length) {
      return;
    }
    _automaticRetryCounts[kind] = retries + 1;
    final delay = _retryDelays[retries];
    // The first retry is attempt 2. The number travels with the request the
    // timer creates (through the zone), not through scheduler state that later,
    // unrelated requests of the same kind would also see.
    final attempt = retries + 2;
    _automaticRetryTimers[kind] = Timer(delay, () {
      _automaticRetryTimers.remove(kind);
      final retry = runZoned(
        () => switch (kind) {
          _SyncRequestKind.backupOnly => syncPendingChangesNow(),
          _SyncRequestKind.detectRemoteChanges => checkForRemoteChangesNow(
            initializeChangeToken: request.initializeChangeToken,
          ),
          _SyncRequestKind.backupThenDetectRemoteChanges => syncOnResume(),
          _SyncRequestKind.backupThenRestore => syncPendingChangesNow(
            restoreAfterBackup: true,
          ),
          _SyncRequestKind.restoreOnly => restoreNow(),
        },
        zoneValues: {_retryAttemptKey: attempt},
      );
      unawaited(retry.catchError((_) {}));
    });
  }

  /// Decided by what failed, never by its wording: a message can be reworded
  /// or translated (#1321).
  bool _isRetryableSyncError(Object error) => switch (error) {
    GoogleDriveSyncException() => error.retryable,
    GoogleDriveAuthException() => error.timedOut,
    _ => isNetworkError(error),
  };

  /// For the user: never the text of an unknown error, which can hold the
  /// request address and with it an event ID.
  String _syncErrorMessage(Object error) => switch (error) {
    GoogleDriveAuthException() => error.message,
    GoogleDriveSyncException() => error.message,
    TimeoutException() => '네트워크 연결이 느려서 마치지 못했어요. 연결을 확인한 뒤 다시 시도해 주세요.',
    _ when isNetworkError(error) => '네트워크 연결을 확인한 뒤 다시 시도해 주세요.',
    _ => '동기화를 마치지 못했어요. 잠시 후 다시 시도해 주세요.',
  };

  Future<int> _backup(
    Map<String, String> authHeaders, {
    Set<String>? eventIds,
    required bool includeSettings,
    required bool includeTimetable,
  }) async {
    var conflicts = 0;
    if (eventIds != null && eventIds.isNotEmpty) {
      conflicts = await _backupQueuedEvents(authHeaders, eventIds);
    }
    if (includeSettings) {
      await _backupSettings(authHeaders);
    }
    if (includeTimetable) await _backupDocuments(authHeaders);
    return conflicts;
  }

  Future<void> _backupDocuments(Map<String, String> headers) async {
    if (_timetableStore.hasPendingSync &&
        !_skipUnreadable(_timetableStore.loadError, _timetableLabel)) {
      await _backupReadable(_timetableLabel, () => _backupTimetable(headers));
    }
    if (_templateStore.hasPendingSync &&
        !_skipUnreadable(_templateStore.loadError, _templatesLabel)) {
      await _backupReadable(_templatesLabel, () => _backupTemplates(headers));
    }
    if (_imogiStore.hasPendingSync &&
        !_skipUnreadable(_imogiStore.loadError, _imogiLabel)) {
      await _backupReadable(_imogiLabel, () => _backupImogi(headers));
    }
  }

  Future<void> _restore(Map<String, String> authHeaders) async {
    _enterSyncStage(AnalyticsSyncStage.download);
    final remoteSettings = await _downloadReadable(
      _settingsLabel,
      () => _downloadRestorableSettings(authHeaders),
    );
    final remoteFiles = await _listEventFiles(authHeaders);
    final remoteEvents = await _downloadEventFiles(authHeaders, remoteFiles);
    final remoteTimetable = await _downloadReadable(
      _timetableLabel,
      () => _downloadRestorableTimetable(authHeaders),
    );
    final remoteImogi = await _downloadReadable(
      _imogiLabel,
      () => _downloadRestorableImogi(authHeaders),
    );
    final remoteTemplates = await _downloadReadable(
      _templatesLabel,
      () => _downloadRestorableTemplates(authHeaders),
    );
    _validateSyncSession?.call();
    _enterSyncStage(AnalyticsSyncStage.apply);
    await _applyDownloadedEvents(remoteEvents);
    await _queueEventsMissingFromDrive({
      for (final file in remoteFiles) ?_eventIdFromFileName(file.name),
    });
    if (remoteSettings != null) await _applyDownloadedSettings(remoteSettings);
    await _applyDownloadedTimetable(remoteTimetable);
    await _applyDownloadedImogi(remoteImogi);
    await _applyDownloadedTemplates(remoteTemplates);
    await _queueDocumentsMissingFromDrive(
      settings:
          remoteSettings == null &&
          !_unreadableDriveDocuments.contains(_settingsLabel),
      timetable:
          remoteTimetable == null &&
          !_unreadableDriveDocuments.contains(_timetableLabel),
      imogi:
          remoteImogi == null &&
          !_unreadableDriveDocuments.contains(_imogiLabel),
      templates:
          remoteTemplates == null &&
          !_unreadableDriveDocuments.contains(_templatesLabel),
    );
    await _refreshWidgets();
  }

  /// The document counterpart of [_queueEventsMissingFromDrive]. A flag is set
  /// only when Drive listed no such file: a listing or download failure throws
  /// before this point and an unreadable file is left out, so neither leads to
  /// an upload.
  Future<void> _queueDocumentsMissingFromDrive({
    required bool settings,
    required bool timetable,
    required bool imogi,
    required bool templates,
  }) async {
    final validate = _validateSyncSession;
    if (settings) {
      await _settingsRepository.markSettingsMissingFromDrive(
        validateSession: validate,
      );
    }
    if (timetable) {
      await _timetableStore.markMissingFromDrive(validateSession: validate);
    }
    if (imogi) {
      await _imogiStore.markMissingFromDrive(validateSession: validate);
    }
    if (templates) {
      await _templateStore.markMissingFromDrive(validateSession: validate);
    }
    if (_uploadableDocumentsPending || _settingsUploadPending) {
      _queueChangeSync();
    }
  }

  /// A full restore sees every Drive event file. A local event with no file
  /// at all (not even a deletion record) is not on Drive yet, so it is marked
  /// pending and queued for the normal event upload whatever its sync status
  /// says. The pending mark is stored, so a failed upload is retried later.
  Future<void> _queueEventsMissingFromDrive(
    Set<String> driveEventIds, {
    bool includeDeleted = false,
  }) async {
    final missing = <CalendarEvent>[];
    for (final event in await _eventRepository.allEventsForSync()) {
      _validateSyncSession?.call();
      if (event.isDeleted && !includeDeleted ||
          !_canSyncEvent(event) ||
          driveEventIds.contains(event.id)) {
        continue;
      }
      missing.add(event);
    }
    if (missing.isEmpty) return;
    // Only flip the status of a row that still matches what was read; a
    // concurrent edit keeps its own (already pending) state.
    CalendarEvent resolve(CalendarEvent? existing, CalendarEvent read) {
      if (existing == null) return read;
      return _sameEventSnapshot(existing, read)
          ? existing.copyWith(syncStatus: 'pending')
          : existing;
    }

    if (_maintenance != null) {
      await _maintenance!.mergeSyncRecords(missing, [], resolve: resolve);
    } else {
      await _eventRepository.mergeRestoredEventsAtomically(
        missing,
        resolve: resolve,
      );
    }
    _queuedEventIds.addAll(missing.map((event) => event.id));
    _queueChangeSync();
  }

  Future<bool> _applyDownloadedEvents(List<_DownloadedEvent> records) async {
    _validateSyncSession?.call();
    final keptLocalEventIds = <String>{};
    final repairedMetadataIds = <String>{};
    final combine = await _seriesMerger([
      for (final record in records) ?record.event,
    ]);
    CalendarEvent resolve(CalendarEvent? local, CalendarEvent remote) {
      _validateSyncSession?.call();
      if (local != null) {
        final merged = combine(local, remote);
        if (!identical(merged, local) && !identical(merged, remote)) {
          keptLocalEventIds.add(local.id);
          return merged;
        }
      }
      if (local != null && _shouldKeepLocalEvent(local, remote)) {
        keptLocalEventIds.add(local.id);
        return local.copyWith(syncStatus: 'pending');
      }
      if (repairedMetadataIds.contains(remote.id)) {
        keptLocalEventIds.add(remote.id);
        return remote.copyWith(syncStatus: 'pending');
      }
      if (local != null && _sameEventSnapshot(local, remote)) {
        return local.syncStatus == 'synced'
            ? local
            : local.copyWith(syncStatus: 'synced');
      }
      return remote.copyWith(syncStatus: 'synced');
    }

    final events = <CalendarEvent>[];
    final deletions = <EventDeletion>[];
    final liveBefore = <String>{};
    final markers = {
      for (final item
          in await _maintenance?.deletionRecords() ?? <EventDeletion>[])
        item.id: item,
    };
    for (final record in records) {
      final local = await _eventRepository.findById(record.id);
      _validateSyncSession?.call();
      if (local != null && !_canSyncEvent(local)) continue;
      if (local != null && !local.isDeleted) liveBefore.add(local.id);
      final marker = markers[record.id];
      if (marker?.lmsOwnerId != null && !_canSyncDeletion(marker!)) continue;
      var event = record.event;
      if (event != null) {
        // An older writer drops the fields it does not know (#819, #1577);
        // keep this device's values and re-upload them.
        final adopted = record.withLocalLegacyFields(local).event!;
        if (!_sameEventSnapshot(adopted, event)) {
          event = adopted;
          repairedMetadataIds.add(event.id);
        }
        if (event.lms == null && local?.lms != null) {
          event = event.copyWith(lms: local!.lms);
          repairedMetadataIds.add(event.id);
        }
        if (_canSyncEvent(event)) events.add(event);
        continue;
      }
      var deletion = record.deletion!;
      final knownOwner = local?.lms?.ownerId ?? markers[record.id]?.lmsOwnerId;
      if (deletion.lmsOwnerId == null && knownOwner != null) {
        deletion = EventDeletion(
          id: deletion.id,
          deletedAt: deletion.deletedAt,
          pending: true,
          lmsOwnerId: knownOwner,
        );
      }
      if (_canSyncDeletion(deletion) &&
          (knownOwner == null || knownOwner == deletion.lmsOwnerId)) {
        deletions.add(deletion);
      }
    }
    if (deletions.isNotEmpty && _maintenance == null) {
      throw const GoogleDriveSyncException(
        '이 기기의 저장 방식이 삭제 기록을 지원하지 않아요. 앱을 업데이트해 주세요.',
      );
    }
    final mutations = await _mergeKeepingBases(events, () async {
      final merged = _maintenance == null
          ? await _eventRepository.mergeRestoredEventsAtomically(
              events,
              resolve: resolve,
            )
          : await _maintenance!.mergeSyncRecords(
              events,
              deletions,
              resolve: resolve,
            );
      final settled = [
        ...await _settleContestedSplits(events),
        ...await _deleteLeftShiftedDays(events),
      ];
      keptLocalEventIds.addAll(settled.map((item) => item.current.id));
      return [...merged, ...settled];
    });
    if (keptLocalEventIds.isNotEmpty) {
      _queuedEventIds.addAll(keptLocalEventIds);
      _queueChangeSync();
    }
    final eventsChanged = mutations.any(
      (mutation) =>
          mutation.previous == null ||
          !_sameEventSnapshot(mutation.previous!, mutation.current),
    );
    await _applyRestoredEventSideEffects(mutations);
    for (final deletion in deletions) {
      _validateSyncSession?.call();
      if (!_canSyncDeletion(deletion)) continue;
      final current = await _eventRepository.findById(deletion.id);
      _validateSyncSession?.call();
      if (current != null && !current.isDeleted) continue;
      // A deletion record stays on Drive; only its first arrival is a change.
      if (liveBefore.contains(deletion.id)) _briefingOutdated = true;
      try {
        await _notificationService.cancelEventReminder(deletion.id);
        await _alarmService.cancelEventAlarm(deletion.id);
      } on Object {
        /* Reconciled again when notification services initialize. */
      }
    }
    return deletions.isNotEmpty || eventsChanged;
  }

  Future<bool> _detectAndRestoreExternalChanges(
    Map<String, String> authHeaders, {
    required bool initializeIfNeeded,
  }) async {
    final accountEmail =
        _authService.currentAccount?.email ??
        _settingsRepository.dailyAccount()?.googleAccount?.email;
    if (accountEmail == null || accountEmail.trim().isEmpty) {
      throw const GoogleDriveAuthException('Google Drive 계정 정보를 확인하지 못했어요.');
    }

    _remoteMergeSkipped = false;
    final savedToken = _settingsRepository.driveChangePageToken(accountEmail);
    if (savedToken == null && !initializeIfNeeded) {
      return false;
    }
    _enterSyncStage(AnalyticsSyncStage.changes);
    // Null when there is no saved cursor or Drive no longer takes it. A full
    // restore then replaces it once; until that succeeds the old one stays.
    final batch = savedToken == null
        ? null
        : await _listDriveChanges(authHeaders, savedToken);
    if (batch == null) {
      final startToken = await _getDriveStartPageToken(authHeaders);
      await _restore(authHeaders);
      _validateSyncSession?.call();
      // Unmarked, the next check reads the unmerged document again. An account
      // with a rejected cursor may be marked already, so the mark goes first:
      // the new cursor no longer lists that document.
      if (_remoteMergeSkipped) {
        await _settingsRepository.unmarkDriveDocumentsBootstrapped(
          accountEmail,
        );
      }
      await _settingsRepository.saveDriveChangePageToken(
        accountEmail: accountEmail,
        pageToken: startToken,
      );
      if (!_remoteMergeSkipped) {
        await _settingsRepository.markDriveDocumentsBootstrapped(accountEmail);
      }
      return true;
    }

    _enterSyncStage(AnalyticsSyncStage.download);
    _validateSyncSession?.call();
    final dailyChanges = <String, _DriveChange>{};
    for (final change in batch.changes) {
      if (!change.removed && _isDailySyncFileName(change.fileName)) {
        dailyChanges[change.fileId] = change;
      }
    }

    _DownloadedSettings? externalSettings;
    var didLookupSettings = false;
    final academicRegister = _settingsRepository
        .settingsSyncDocument()
        .fields['academicProfile'];
    final explicitlyDeletedProfile =
        academicRegister != null && academicRegister.value == null;
    // A token saved by an older client may already be newer than these
    // documents, so each account reads them once per device even when the feed
    // is empty. The mark is stored, so later app sessions use the feed only.
    final bootstrapDocuments = !_settingsRepository.driveDocumentsBootstrapped(
      accountEmail,
    );
    var needsTimetable = bootstrapDocuments;
    var needsImogi = bootstrapDocuments;
    var needsTemplates = bootstrapDocuments;
    final externalEvents = <_DownloadedEvent>[];
    final eventIds = <String>{};
    for (final change in dailyChanges.values) {
      if (change.fileName == _timetableFileName) {
        needsTimetable = true;
        continue;
      }
      if (change.fileName == _imogiFileName) {
        needsImogi = true;
        continue;
      }
      if (change.fileName == _templatesFileName) {
        needsTemplates = true;
        continue;
      }
      if (change.fileName == _settingsFileName) {
        if (!didLookupSettings) {
          externalSettings = await _downloadReadable(
            _settingsLabel,
            () => _downloadRestorableSettings(authHeaders),
          );
          didLookupSettings = true;
        }
        continue;
      }
      if (_eventIdFromFileName(change.fileName) == null) {
        continue;
      }
      eventIds.add(_eventIdFromFileName(change.fileName)!);
    }
    if (eventIds.isNotEmpty) {
      externalEvents.addAll(
        await _downloadEventFiles(
          authHeaders,
          await _listEventFilesForIds(authHeaders, eventIds),
        ),
      );
    }
    // Older clients can advance the cursor while omitting unknown LMS fields
    // from the decoded local profile, and a first restore can leave settings it
    // could not read. Never for an explicit profile deletion. This reads no
    // event snapshots and adds no poll.
    if (bootstrapDocuments && !explicitlyDeletedProfile && !didLookupSettings) {
      externalSettings = await _downloadReadable(
        _settingsLabel,
        () => _downloadRestorableSettings(authHeaders),
      );
    }
    final externalTimetable = needsTimetable
        ? await _downloadReadable(
            _timetableLabel,
            () => _downloadRestorableTimetable(authHeaders),
          )
        : null;
    final externalImogi = needsImogi
        ? await _downloadReadable(
            _imogiLabel,
            () => _downloadRestorableImogi(authHeaders),
          )
        : null;
    final externalTemplates = needsTemplates
        ? await _downloadReadable(
            _templatesLabel,
            () => _downloadRestorableTemplates(authHeaders),
          )
        : null;

    var restored = false;
    _validateSyncSession?.call();
    _enterSyncStage(AnalyticsSyncStage.apply);
    if (externalSettings != null) {
      restored = await _applyDownloadedSettings(externalSettings);
    }
    if (externalEvents.isNotEmpty) {
      restored = await _applyDownloadedEvents(externalEvents) || restored;
    }
    if (needsTimetable) {
      restored = await _applyDownloadedTimetable(externalTimetable) || restored;
    }
    if (needsImogi) await _applyDownloadedImogi(externalImogi);
    if (needsTemplates) {
      restored = await _applyDownloadedTemplates(externalTemplates) || restored;
    }
    if (restored) {
      await _refreshWidgets();
    }
    _validateSyncSession?.call();
    // Keeping the cursor makes the next check download that document again.
    if (_remoteMergeSkipped) return restored;
    await _settingsRepository.saveDriveChangePageToken(
      accountEmail: accountEmail,
      pageToken: batch.newStartPageToken,
    );
    if (bootstrapDocuments) {
      await _settingsRepository.markDriveDocumentsBootstrapped(accountEmail);
    }
    return restored;
  }

  bool _isDailySyncFileName(String fileName) {
    return fileName == _settingsFileName ||
        fileName == _timetableFileName ||
        fileName == _imogiFileName ||
        fileName == _templatesFileName ||
        _eventIdFromFileName(fileName) != null;
  }

  Future<String> _getDriveStartPageToken(
    Map<String, String> authHeaders,
  ) async {
    final response = await _httpClient.get(
      Uri.https(_driveHost, '/drive/v3/changes/startPageToken'),
      headers: authHeaders,
    );
    _throwIfFailed(response);
    final decoded = jsonDecode(response.body) as Map<String, Object?>;
    final token = decoded['startPageToken'] as String?;
    if (token == null || token.isEmpty) {
      throw const GoogleDriveSyncException('Google Drive 변경 확인 정보를 가져오지 못했어요.');
    }
    return token;
  }

  /// Null when Drive rejected [startPageToken] itself.
  Future<_DriveChangeBatch?> _listDriveChanges(
    Map<String, String> authHeaders,
    String startPageToken,
  ) async {
    final changes = <_DriveChange>[];
    var pageToken = startPageToken;
    String? newStartPageToken;
    do {
      final response = await _httpClient.get(
        Uri.https(_driveHost, '/drive/v3/changes', {
          'pageToken': pageToken,
          'spaces': 'appDataFolder',
          'includeRemoved': 'true',
          'pageSize': '1000',
          'fields':
              'nextPageToken,newStartPageToken,changes(fileId,removed,file(id,name,trashed))',
        }),
        headers: authHeaders,
      );
      if (_isPageTokenRejected(response)) return null;
      _throwIfFailed(response);
      final decoded = jsonDecode(response.body) as Map<String, Object?>;
      final rawChanges = decoded['changes'];
      if (rawChanges is List) {
        changes.addAll(
          rawChanges
              .whereType<Map>()
              .map((item) => Map<String, Object?>.from(item))
              .map(_DriveChange.tryFromJson)
              .whereType<_DriveChange>(),
        );
      }
      final nextPageToken = decoded['nextPageToken'] as String?;
      newStartPageToken = decoded['newStartPageToken'] as String?;
      if (nextPageToken == null || nextPageToken.isEmpty) {
        break;
      }
      pageToken = nextPageToken;
    } while (true);

    if (newStartPageToken == null || newStartPageToken.isEmpty) {
      throw const GoogleDriveSyncException('Google Drive 변경 확인 정보를 갱신하지 못했어요.');
    }
    return _DriveChangeBatch(
      changes: changes,
      newStartPageToken: newStartPageToken,
    );
  }

  Future<void> _refreshWidgets() async {
    try {
      await _onEventsChanged?.call();
    } on Object {
      // Widget refresh is best-effort and must not fail account sync.
    }
  }

  Future<List<_DriveFile>> _listTimetableFiles(Map<String, String> headers) =>
      _listFiles(headers, "name = '$_timetableFileName' and trashed = false");

  Future<_DownloadedTimetable> _downloadTimetableFile(
    Map<String, String> headers,
    String fileId, {
    bool requireVersion = false,
  }) async {
    final (response, etag) = await _downloadJson(
      headers,
      fileId,
      requireVersion,
    );
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data['schemaVersion'] != 2 || data['type'] != 'timetable') {
        throw const FormatException('Unsupported timetable sync document');
      }
      return _DownloadedTimetable(
        TimetableSyncDocument.fromJson(
          Map<String, Object?>.from(data['document'] as Map),
        ),
        fileId,
        etag,
      );
    } on Object {
      // Decoding does no I/O, so anything it throws means an unreadable file.
      throw const _CorruptDocument(_timetableLabel);
    }
  }

  Future<TimetableSyncDocument?> _downloadRestorableTimetable(
    Map<String, String> headers,
  ) async {
    final files = await _listTimetableFiles(headers);
    if (files.isEmpty) return null;
    var merged = TimetableSyncDocument();
    for (final file in files) {
      merged = merged.merge(
        (await _downloadTimetableFile(headers, file.id)).document,
      );
    }
    return merged;
  }

  Future<bool> _applyDownloadedTimetable(TimetableSyncDocument? remote) async {
    _validateSyncSession?.call();
    var changed = false;
    if (remote != null &&
        _skipUnreadable(_timetableStore.loadError, _timetableLabel)) {
      _remoteMergeSkipped = true;
    } else if (remote != null) {
      final before = _timetableStore.syncDocument();
      await _timetableStore.mergeSyncDocument(
        remote,
        validateSession: _validateSyncSession,
      );
      changed = !before.sameAs(_timetableStore.syncDocument());
      _timetableChanged();
    }
    _validateSyncSession?.call();
    return changed;
  }

  Future<void> _backupTimetable(Map<String, String> headers) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      final files = await _listTimetableFiles(headers);
      final remote = await _mapSequentially(
        files,
        (file) =>
            _downloadTimetableFile(headers, file.id, requireVersion: true),
      );
      _validateSyncSession?.call();
      var merged = _timetableStore.syncDocument();
      for (final item in remote) {
        merged = merged.merge(item.document);
      }
      final payload = jsonEncode({
        'schemaVersion': 2,
        'type': 'timetable',
        'document': merged.toJson(),
      });
      try {
        if (files.isEmpty) {
          if (!merged.isEmpty) {
            await _uploadJsonFile(
              headers,
              fileName: _timetableFileName,
              jsonBody: payload,
            );
          }
        } else {
          for (final item in remote) {
            if (item.document.sameAs(merged)) continue;
            await _uploadJsonFile(
              headers,
              fileName: _timetableFileName,
              fileId: item.fileId,
              expectedEtag: item.etag,
              jsonBody: payload,
            );
          }
        }
      } on _ConcurrentDriveWrite {
        continue;
      }
      _validateSyncSession?.call();
      await _timetableStore.acknowledgeSyncDocument(
        merged,
        validateSession: _validateSyncSession,
      );
      return;
    }
    throw const GoogleDriveSyncException(
      '동시에 변경된 시간표가 있어요. 다시 동기화해 주세요.',
      retryable: true,
    );
  }

  Future<List<_DriveFile>> _listImogiFiles(Map<String, String> headers) =>
      _listFiles(headers, "name = '$_imogiFileName' and trashed = false");

  Future<(ImogiSyncDocument, String, String?)> _downloadImogiFile(
    Map<String, String> headers,
    String fileId, {
    bool requireVersion = false,
  }) async {
    final (response, etag) = await _downloadJson(
      headers,
      fileId,
      requireVersion,
    );
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data['schemaVersion'] != 2 || data['type'] != 'imogi') {
        throw const FormatException('Unsupported imogi sync document');
      }
      return (
        ImogiSyncDocument.fromJson(
          Map<String, dynamic>.from(data['document'] as Map),
        ),
        fileId,
        etag,
      );
    } on Object {
      // Decoding does no I/O, so anything it throws means an unreadable file.
      throw const _CorruptDocument(_imogiLabel);
    }
  }

  Future<ImogiSyncDocument?> _downloadRestorableImogi(
    Map<String, String> headers,
  ) async {
    final files = await _listImogiFiles(headers);
    if (files.isEmpty) return null;
    var merged = ImogiSyncDocument();
    for (final file in files) {
      merged = merged.merge((await _downloadImogiFile(headers, file.id)).$1);
    }
    return merged;
  }

  /// Merges, never replaces: an item missing from Drive is kept locally.
  Future<void> _applyDownloadedImogi(ImogiSyncDocument? remote) async {
    _validateSyncSession?.call();
    if (remote != null && _skipUnreadable(_imogiStore.loadError, _imogiLabel)) {
      _remoteMergeSkipped = true;
    } else if (remote != null) {
      await _imogiStore.mergeSyncDocument(
        remote,
        validateSession: _validateSyncSession,
      );
      _imogiChanged();
    }
    _validateSyncSession?.call();
  }

  Future<void> _backupImogi(Map<String, String> headers) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      final files = await _listImogiFiles(headers);
      final remote = await _mapSequentially(
        files,
        (file) => _downloadImogiFile(headers, file.id, requireVersion: true),
      );
      _validateSyncSession?.call();
      var merged = _imogiStore.syncDocument();
      for (final item in remote) {
        merged = merged.merge(item.$1);
      }
      final payload = jsonEncode({
        'schemaVersion': 2,
        'type': 'imogi',
        'document': merged.toJson(),
      });
      try {
        if (files.isEmpty) {
          if (!merged.isEmpty) {
            await _uploadJsonFile(
              headers,
              fileName: _imogiFileName,
              jsonBody: payload,
            );
          }
        } else {
          for (final item in remote) {
            if (item.$1.sameAs(merged)) continue;
            await _uploadJsonFile(
              headers,
              fileName: _imogiFileName,
              fileId: item.$2,
              expectedEtag: item.$3,
              jsonBody: payload,
            );
          }
        }
      } on _ConcurrentDriveWrite {
        continue;
      }
      _validateSyncSession?.call();
      await _imogiStore.acknowledgeSyncDocument(
        merged,
        validateSession: _validateSyncSession,
      );
      return;
    }
    throw const GoogleDriveSyncException(
      '동시에 변경된 잊모기가 있어요. 다시 동기화해 주세요.',
      retryable: true,
    );
  }

  Future<List<_DriveFile>> _listTemplateFiles(Map<String, String> headers) =>
      _listFiles(headers, "name = '$_templatesFileName' and trashed = false");

  Future<_DownloadedSettings> _downloadTemplateFile(
    Map<String, String> headers,
    String fileId, {
    bool requireVersion = false,
  }) async {
    final (response, etag) = await _downloadJson(
      headers,
      fileId,
      requireVersion,
    );
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data['schemaVersion'] != 2 || data['type'] != 'eventTemplates') {
        throw const FormatException('Unsupported template sync document');
      }
      final document = SettingsSyncDocument.fromJson(
        Map<String, Object?>.from(data['document'] as Map),
      );
      EventTemplateStore.materialize(document);
      return _DownloadedSettings(
        document: document,
        fileId: fileId,
        etag: etag,
      );
    } on Object {
      // Decoding does no I/O, so anything it throws means an unreadable file.
      throw const _CorruptDocument(_templatesLabel);
    }
  }

  Future<SettingsSyncDocument?> _downloadRestorableTemplates(
    Map<String, String> headers,
  ) async {
    final files = await _listTemplateFiles(headers);
    if (files.isEmpty) return null;
    var merged = const SettingsSyncDocument();
    for (final file in files) {
      merged = merged.merge(
        (await _downloadTemplateFile(headers, file.id)).document,
      );
    }
    return merged;
  }

  Future<bool> _applyDownloadedTemplates(SettingsSyncDocument? remote) async {
    _validateSyncSession?.call();
    var changed = false;
    if (remote != null &&
        _skipUnreadable(_templateStore.loadError, _templatesLabel)) {
      _remoteMergeSkipped = true;
    } else if (remote != null) {
      final before = _templateStore.syncDocument();
      await _templateStore.mergeSyncDocument(
        remote,
        validateSession: _validateSyncSession,
      );
      changed = !before.sameAs(_templateStore.syncDocument());
      _templatesChanged();
    }
    _validateSyncSession?.call();
    return changed;
  }

  Future<void> _backupTemplates(Map<String, String> headers) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      final files = await _listTemplateFiles(headers);
      final remote = await _mapSequentially(
        files,
        (file) => _downloadTemplateFile(headers, file.id, requireVersion: true),
      );
      _validateSyncSession?.call();
      var merged = _templateStore.syncDocument();
      for (final item in remote) {
        merged = merged.merge(item.document);
      }
      final payload = jsonEncode({
        'schemaVersion': 2,
        'type': 'eventTemplates',
        'document': merged.toJson(),
      });
      try {
        if (files.isEmpty) {
          if (merged.fields.isNotEmpty) {
            await _uploadJsonFile(
              headers,
              fileName: _templatesFileName,
              jsonBody: payload,
            );
          }
        } else {
          for (final item in remote) {
            if (item.document.sameAs(merged)) continue;
            await _uploadJsonFile(
              headers,
              fileName: _templatesFileName,
              fileId: item.fileId,
              expectedEtag: item.etag,
              jsonBody: payload,
            );
          }
        }
      } on _ConcurrentDriveWrite {
        continue;
      }
      _validateSyncSession?.call();
      await _templateStore.acknowledgeSyncDocument(
        merged,
        validateSession: _validateSyncSession,
      );
      return;
    }
    throw const GoogleDriveSyncException(
      '동시에 변경된 일정 템플릿이 있어요. 다시 동기화해 주세요.',
      retryable: true,
    );
  }

  Future<void> _backupSettings(Map<String, String> authHeaders) =>
      _backupReadable(_settingsLabel, () => _uploadSettings(authHeaders));

  Future<void> _uploadSettings(Map<String, String> authHeaders) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      final files = await _listSettingsFiles(authHeaders);
      final remote = await _mapSequentially(
        files,
        (file) =>
            _downloadSettingsFile(authHeaders, file.id, requireVersion: true),
      );
      var merged = SettingsSyncDocument.legacy(
        syncSettingsValues(_settingsRepository.load()),
      ).merge(_settingsRepository.settingsSyncDocument());
      for (final item in remote) {
        merged = merged.merge(item.document);
      }
      final current = _settingsRepository.load();
      final payload = jsonEncode({
        'schemaVersion': 2,
        'type': 'settings',
        'updatedAt': _now().toUtc().toIso8601String(),
        'sourceDeviceId': await _settingsRepository.deviceId(),
        'settings': merged.values(syncSettingsValues(current)),
        'fieldRevisions': merged.toJson(),
      });
      try {
        if (files.isEmpty) {
          await _uploadJsonFile(
            authHeaders,
            fileName: _settingsFileName,
            jsonBody: payload,
          );
        } else {
          for (final item in remote) {
            if (item.document.sameAs(merged)) continue;
            await _uploadJsonFile(
              authHeaders,
              fileName: _settingsFileName,
              fileId: item.fileId,
              expectedEtag: item.etag,
              jsonBody: payload,
            );
          }
        }
      } on _ConcurrentDriveWrite {
        continue;
      }
      _validateSyncSession?.call();
      await _settingsRepository.acknowledgeSettingsSyncDocument(
        merged,
        decode: _decodeSettings,
        validateSession: _validateSyncSession,
      );
      return;
    }
    throw const GoogleDriveSyncException(
      '동시에 변경된 설정이 있어요. 다시 동기화해 주세요.',
      retryable: true,
    );
  }

  Future<List<_DriveFile>> _listSettingsFiles(Map<String, String> headers) =>
      _listFiles(headers, "name = '$_settingsFileName' and trashed = false");

  Future<_DownloadedSettings?> _downloadRestorableSettings(
    Map<String, String> authHeaders,
  ) async {
    final files = await _listSettingsFiles(authHeaders);
    if (files.isEmpty) return null;
    var merged = const SettingsSyncDocument();
    for (final file in files) {
      merged = merged.merge(
        (await _downloadSettingsFile(authHeaders, file.id)).document,
      );
    }
    return _DownloadedSettings(document: merged);
  }

  /// The settings a document stands for on this device, whose own choices
  /// that are never synced come from [current].
  AppSettings _decodeSettings(
    Map<String, Object?> values,
    AppSettings current,
  ) => _settingsFromJson(values).copyWith(
    onboardingCompleted: current.onboardingCompleted,
    appLockEnabled: current.appLockEnabled,
    appLockBiometricsEnabled: current.appLockBiometricsEnabled,
    appLockMethod: current.appLockMethod,
    widgetHideTitles: current.widgetHideTitles,
    language: current.language,
  );

  Future<bool> _applyDownloadedSettings(_DownloadedSettings remote) async {
    final changed = await _settingsRepository.mergeSettingsSyncDocument(
      remote.document,
      _decodeSettings,
      validateSession: _validateSyncSession,
    );
    if (changed) settingsRevisionNotifier.value += 1;
    return changed;
  }

  Future<List<_DownloadedEvent>> _downloadEventFiles(
    Map<String, String> headers,
    List<_DriveFile> files, {
    bool useCache = true,
  }) async {
    // One unreadable file must not stop the others: it is skipped and its
    // local event stays as it is. Network and auth errors still fail the run.
    final downloaded = await _mapConcurrently<_DriveFile, _DownloadedEvent?>(
      files,
      (file) async {
        try {
          return await _downloadEventFile(
            headers,
            file.id,
            md5Checksum: file.md5Checksum,
            useCache: useCache,
          );
        } on _CorruptEventFile {
          _skippedCorruptEventFiles.add(file.id);
          return null;
        }
      },
      concurrency: _driveConcurrency,
      progressMessage: '복원 중',
    );
    final winners = <String, _DownloadedEvent>{};
    for (final item in downloaded.nonNulls) {
      if (item.event?.lms != null && !_canSyncEvent(item.event!) ||
          item.deletion?.lmsOwnerId != null &&
              !_canSyncDeletion(item.deletion!)) {
        continue;
      }
      final previous = winners[item.id];
      if (previous == null || item.compareTo(previous) > 0) {
        winners[item.id] = item;
      }
    }
    return winners.values.toList();
  }

  /// One batch: planning the reminders reads the whole event list, and every
  /// restored event is already stored.
  Future<void> _applyRestoredEventSideEffects(
    Iterable<EventRestoreMutation> mutations,
  ) => runNotificationReconciliation(() async {
    // Deleted or changed while the ones before it were handled.
    Future<CalendarEvent?> latest(CalendarEvent restored) async {
      final event = await _eventRepository.findById(restored.id);
      return event == null || event.isDeleted || !_canSyncEvent(event)
          ? null
          : event;
    }

    for (final mutation in mutations) {
      _validateSyncSession?.call();
      final previous = mutation.previous;
      final current = mutation.current;
      if (!_canSyncEvent(current)) continue;
      if (previous != null && _sameEventSnapshot(previous, current)) {
        continue;
      }
      _briefingOutdated = true;
      try {
        await _notificationService.cancelEventReminder(
          current.id,
          reminderMinutesBeforeList: _combinedReminderMinutes(
            previous,
            current,
          ),
        );
        final reminder = await latest(current);
        _validateSyncSession?.call();
        if (reminder != null) {
          await _notificationService.scheduleEventReminder(reminder);
        }
        final alarm = await latest(current);
        _validateSyncSession?.call();
        if (alarm != null) {
          await _alarmService.scheduleEventAlarm(alarm);
        } else {
          await _alarmService.cancelEventAlarm(current.id);
        }
      } on Object {
        // Restored calendar data remains authoritative. Notification and alarm
        // reconciliation is retried when the app next initializes.
      }
    }
  });

  Future<int> _backupQueuedEvents(
    Map<String, String> authHeaders,
    Set<String> eventIds, {
    Set<String>? conflicts,
  }) async {
    await _maintenance?.compactDeletedEvents(_now());
    final deletions =
        (await _maintenance?.deletionRecords() ?? const <EventDeletion>[])
            .where(_canSyncDeletion)
            .toList();
    final deletionById = {for (final item in deletions) item.id: item};
    final ids = <String>{
      ...deletions.where((item) => item.pending).map((item) => item.id),
    };
    for (final id in eventIds) {
      final event = await _eventRepository.findById(id);
      if (event != null && _canSyncEvent(event) ||
          deletionById.containsKey(id)) {
        ids.add(id);
      }
    }
    _validateSyncSession?.call();
    if (ids.isEmpty) return 0;
    final remoteFilesById = <String, List<_DriveFile>>{};
    for (final file in await _listEventFilesForIds(authHeaders, ids)) {
      final id = _eventIdFromFileName(file.name);
      if (id != null) (remoteFilesById[id] ??= []).add(file);
    }
    var mergedLocally = false;
    // `ids` is a set, so each event's read-compare-upload runs in exactly one
    // task and never overlaps itself.
    // `ids` is a set, so one event's read-compare-upload never overlaps itself.
    final Future<List<int>> uploads = _mapConcurrently<String, int>(ids, (
      eventId,
    ) async {
      var files = List.of(remoteFilesById[eventId] ?? const <_DriveFile>[]);
      for (var attempt = 0; attempt < 4; attempt++) {
        _validateSyncSession?.call();
        final local = await _eventRepository.findById(eventId);
        final deletion = deletionById[eventId];
        if (local == null && deletion == null) return 0;
        if (local != null && !_canSyncEvent(local) ||
            deletion != null && !_canSyncDeletion(deletion)) {
          return 0;
        }
        var candidate = _DownloadedEvent(
          event: local,
          deletion: local == null ? deletion : null,
          sourceDeviceId: null,
        );
        if (deletion != null) {
          final marker = _DownloadedEvent(
            deletion: deletion,
            sourceDeviceId: null,
          );
          if (marker.compareTo(candidate) > 0) candidate = marker;
        }
        // Compare a 4.1.0-or-older file as restore applies it, with this
        // device's following-day value and alarm lists, so it can upload.
        final remote = <_DownloadedEvent>[];
        for (final file in files) {
          try {
            final item = await _downloadEventFile(
              authHeaders,
              file.id,
              requireVersion: true,
              md5Checksum: file.md5Checksum,
            );
            remote.add(item.withLocalLegacyFields(local));
          } on _CorruptEventFile {
            // As in a restore, one unreadable file must not stop the others.
            _skippedCorruptEventFiles.add(file.id);
            _corruptBackupEventIds.add(eventId);
            return 0;
          }
        }
        for (final item in remote) {
          if (item.event?.lms != null && !_canSyncEvent(item.event!) ||
              item.deletion?.lmsOwnerId != null &&
                  !_canSyncDeletion(item.deletion!)) {
            throw const GoogleDriveSyncException('LMS 일정의 계정 정보를 확인하지 못했어요.');
          }
          if (item.compareTo(candidate) > 0) {
            conflicts?.add(eventId);
            return 1;
          }
        }
        // The older Drive file can hold days this device never received.
        final uploading = candidate.event;
        if (uploading != null && remote.isNotEmpty) {
          final onDrive = [for (final item in remote) ?item.event];
          final combine = await _seriesMerger(onDrive);
          final additions = [
            for (final event in onDrive)
              if (!identical(combine(uploading, event), uploading)) event,
          ];
          if (additions.isNotEmpty) {
            await _mergeIntoLocalEvents(additions, combine);
            mergedLocally = true;
            continue;
          }
          // Nothing to add, but the upload replaces the other end.
          await _saveContestedSplits(onDrive);
        }
        final json = candidate.deletion != null
            ? _encodeDeletionFile(candidate.deletion!)
            : _encodeEventFile(
                candidate.event!,
                sourceDeviceId: await _settingsRepository.deviceId(),
              );
        try {
          if (files.isEmpty) {
            await _cacheUploadedEventFile(
              await _uploadJsonFile(
                authHeaders,
                fileName: _eventFileName(eventId),
                jsonBody: json,
              ),
              json,
            );
          } else {
            for (final item in remote) {
              // A file without the key that reads differently still needs it.
              if (item.compareTo(candidate) == 0 &&
                  !item.restoredFields &&
                  (item.overnightDisplayKnown ||
                      candidate.event?.showOvernightOnFollowingDays != false &&
                          candidate.event?.hasMultipleAlarmTimes != true)) {
                continue;
              }
              await _cacheUploadedEventFile(
                await _uploadJsonFile(
                  authHeaders,
                  fileName: _eventFileName(eventId),
                  fileId: item.fileId,
                  expectedEtag:
                      item.etag ?? await _cachedFileEtag(authHeaders, item),
                  jsonBody: json,
                ),
                json,
              );
            }
          }
        } on _ConcurrentDriveWrite {
          files = await _listEventFilesForIds(authHeaders, {eventId});
          continue;
        }
        _validateSyncSession?.call();
        if (candidate.deletion != null) {
          await _maintenance?.markDeletionSynced(candidate.deletion!);
        } else {
          await _saveSyncedEvent(candidate.event!);
          if (deletion != null) {
            await _maintenance?.markDeletionSynced(deletion);
          }
        }
        return 0;
      }
      throw const GoogleDriveSyncException(
        '동시에 변경된 일정이 있어요. 다시 동기화해 주세요.',
        retryable: true,
      );
    }, progressMessage: '백업 중');
    final List<int> conflictCounts;
    try {
      conflictCounts = await uploads;
    } finally {
      // Days merged before another upload failed are already in the calendar.
      if (mergedLocally) await _refreshWidgets();
    }
    var conflictCount = 0;
    for (final count in conflictCounts) {
      conflictCount += count;
    }
    return conflictCount;
  }

  Future<List<T>> _mapSequentially<S, T>(
    Iterable<S> items,
    Future<T> Function(S item) mapper, {
    String? progressMessage,
  }) => _mapConcurrently(
    items,
    mapper,
    concurrency: 1,
    progressMessage: progressMessage,
  );

  /// Runs up to [concurrency] mappers at once and returns results in input
  /// order. After the first failure no new item starts; items already running
  /// finish (so their local writes are kept) and the first error is rethrown.
  Future<List<T>> _mapConcurrently<S, T>(
    Iterable<S> items,
    Future<T> Function(S item) mapper, {
    int? concurrency,
    String? progressMessage,
  }) async {
    concurrency ??= _driveConcurrency;
    final source = items.toList();
    final result = List<T?>.filled(source.length, null);
    var completed = 0;
    var next = 0;
    Object? firstError;
    StackTrace? firstStack;
    void progress() {
      if (progressMessage == null ||
          source.isEmpty ||
          !statusNotifier.value.syncing) {
        return;
      }
      statusNotifier.value = statusNotifier.value.copyWith(
        message: progressMessage,
        completedItems: completed,
        totalItems: source.length,
      );
    }

    Future<void> worker() async {
      while (firstError == null && next < source.length) {
        final index = next++;
        try {
          _validateSyncSession?.call();
          result[index] = await mapper(source[index]);
          completed++;
          progress();
        } catch (error, stack) {
          if (firstError == null) {
            firstError = error;
            firstStack = stack;
          }
        }
      }
    }

    progress();
    final workers = concurrency.clamp(1, source.isEmpty ? 1 : source.length);
    await Future.wait([for (var i = 0; i < workers; i++) worker()]);
    if (firstError != null) Error.throwWithStackTrace(firstError!, firstStack!);
    return result.cast<T>();
  }

  Future<List<_DriveFile>> _listEventFilesForIds(
    Map<String, String> authHeaders,
    Set<String> eventIds,
  ) async {
    if (eventIds.isEmpty) {
      return [];
    }
    // One request per query batch, sent one after another so the existing
    // request pacing still applies; each batch follows all of its pages.
    final files = <_DriveFile>[];
    final seenFileIds = <String>{};
    for (final conditions in splitDriveNameConditions([
      for (final id in eventIds)
        "name = '${_escapeDriveQueryString(_eventFileName(id))}'",
    ])) {
      final batch = await _listFiles(
        authHeaders,
        '(${conditions.join(' or ')}) and trashed = false',
        pageSize: min(conditions.length, 1000),
      );
      for (final file in batch) {
        if (eventIds.contains(_eventIdFromFileName(file.name)) &&
            seenFileIds.add(file.id)) {
          files.add(file);
        }
      }
    }
    return files;
  }

  String _escapeDriveQueryString(String value) {
    return value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
  }

  Future<void> _saveSyncedEvent(CalendarEvent event) async {
    _validateSyncSession?.call();
    CalendarEvent resolve(CalendarEvent? existing, CalendarEvent uploaded) {
      if (existing == null) return uploaded.copyWith(syncStatus: 'synced');
      return _sameEventSnapshot(existing, uploaded)
          ? existing.copyWith(syncStatus: 'synced')
          : existing;
    }

    await _mergeKeepingBases(
      [event],
      () => _maintenance != null
          ? _maintenance!.mergeSyncRecords([event], [], resolve: resolve)
          : _eventRepository.mergeRestoredEventsAtomically([
              event,
            ], resolve: resolve),
    );
  }

  /// Adds what [remote] versions have to this device's newer events before
  /// those replace them on Drive.
  Future<void> _mergeIntoLocalEvents(
    List<CalendarEvent> remote,
    _VersionMerger combine,
  ) async {
    final mutations = await _mergeKeepingBases(
      remote,
      () => _eventRepository.mergeRestoredEventsAtomically(
        remote,
        resolve: (local, remote) {
          _validateSyncSession?.call();
          // Deleted since it was read; the next backup handles the deletion.
          if (local == null) {
            throw const GoogleDriveSyncException(
              '동시에 변경된 일정이 있어요. 다시 동기화해 주세요.',
            );
          }
          final merged = combine(local, remote);
          return identical(merged, remote) ? local : merged;
        },
      ),
    );
    await _applyRestoredEventSideEffects(mutations);
  }

  String? get _syncAccount =>
      (_authService.currentAccount?.email ??
              _settingsRepository.dailyAccount()?.googleAccount?.email)
          ?.trim()
          .toLowerCase();

  /// Runs [merge], which brings the Drive versions [remote] into this device,
  /// and records them as the versions both sides now have in common.
  Future<T> _mergeKeepingBases<T>(
    List<CalendarEvent> remote,
    Future<T> Function() merge,
  ) {
    final store = _seriesBaseStore;
    final account = _syncAccount;
    if (store == null || account == null) return merge();
    return store.atomically(() async {
      await _saveContestedSplits(remote);
      final result = await merge();
      await store.saveSeriesBases(remote, account);
      return result;
    });
  }

  /// Remembers which series the merge of [remote] ends, or leaves open, before
  /// the event that the other device detached from it is here. The two files can
  /// come in separate syncs.
  Future<void> _saveContestedSplits(List<CalendarEvent> remote) async {
    final store = _seriesBaseStore;
    final account = _syncAccount;
    if (store == null || account == null) return;
    final remoteById = {for (final event in remote) event.id: event};
    final bases = await store.seriesBases(remoteById.keys, account);
    for (final event in remote) {
      final base = bases[event.id];
      if (base == null) continue;
      final local = await _eventRepository.findById(event.id);
      if (local == null) continue;
      final ends = contestedEnds(local, event, base);
      if (ends == null) continue;
      final ended = EventSchedule.of(ends.ended);
      final next = occurrenceAfterEnd(base.schedule, ended)!;
      final (id: detachedId, here: detached, there: arriving) =
          await _detachedFrom(event.id, next, ended.startAt, remoteById);
      // Drive also returns what this device uploaded itself.
      if (arriving != null &&
          (detached == null ||
              !arriving.createdAt.isAtSameMomentAs(detached.createdAt))) {
        continue;
      }
      // The device that ended the series made a new one. Anything else there
      // came from the other device already.
      final endedHere =
          local.recurrence.until != null &&
          local.recurrence.until == ends.ended.recurrence.until;
      if (detached != null && detached.recurrence.isRepeating != endedHere) {
        continue;
      }
      await store.saveContestedSplit((
        seriesId: event.id,
        detachedId: detachedId,
        createdAt: detached?.createdAt,
        ended: (schedule: ended, changedAt: eventChangedAt(ends.ended)),
        open: (
          schedule: EventSchedule.of(ends.open),
          changedAt: eventChangedAt(ends.open),
        ),
      ), account);
    }
  }

  /// The event that the occurrence of [seriesId] starting at [next] was detached
  /// as, on this device and among [remoteById]: the last one, when a changed
  /// series brought several there (#1355). Every start time has its own numbers,
  /// so the times the last ones were made tell which that is. Without one, the
  /// ID it would get here now.
  Future<({String id, CalendarEvent? here, CalendarEvent? there})>
  _detachedFrom(
    String seriesId,
    DateTime next,
    DateTime seriesStart,
    Map<String, CalendarEvent> remoteById,
  ) async {
    var last = (
      id: detachedOccurrenceId(seriesId, next),
      here: null as CalendarEvent?,
      there: null as CalendarEvent?,
    );
    final purged = {
      for (final item
          in await _maintenance?.deletionRecords() ?? <EventDeletion>[])
        item.id,
    };
    DateTime? lastMade;
    var found = false;
    List<String> ids(int number) => detachedOccurrenceIds(
      seriesId,
      next,
      seriesStart: seriesStart,
      number: number,
    ).toList();
    final first = ids(1);
    for (var start = 0; start < first.length; start++) {
      var id = first[start];
      ({String id, CalendarEvent? here, CalendarEvent? there})? used;
      for (var number = 2; ; number++) {
        final here = await _eventRepository.findById(id);
        final there = remoteById[id];
        if (here == null && there == null && !purged.contains(id)) break;
        used = (id: id, here: here, there: there);
        id = ids(number)[start];
      }
      if (used == null) continue;
      final made = [?used.here?.createdAt, ?used.there?.createdAt]
          .fold<DateTime?>(
            null,
            (last, time) => last == null || time.isAfter(last) ? time : last,
          );
      if (found &&
          (made == null || lastMade != null && !made.isAfter(lastMade))) {
        continue;
      }
      found = true;
      lastMade = made;
      last = used;
    }
    return last;
  }

  /// Chooses the end of a series again when the event the other device detached
  /// from it is among [arrived].
  Future<List<EventRestoreMutation>> _settleContestedSplits(
    List<CalendarEvent> arrived,
  ) async {
    final store = _seriesBaseStore;
    final account = _syncAccount;
    if (store == null || account == null) return const [];
    final mutations = <EventRestoreMutation>[];
    final arrivedIds = {for (final event in arrived) event.id};
    for (final split in await store.contestedSplits(account)) {
      final ended = split.ended.schedule;
      final (id: detachedId, here: detached, there: _) = await _detachedFrom(
        split.seriesId,
        occurrenceAfterEnd(split.open.schedule, ended)!,
        ended.startAt,
        const {},
      );
      if (!arrivedIds.contains(detachedId)) continue;
      // Still the one the end was chosen for, whatever was changed in it.
      if (detached == null ||
          split.createdAt != null &&
              detached.createdAt.isAtSameMomentAs(split.createdAt!)) {
        continue;
      }
      await store.removeContestedSplit(split.detachedId);
      final series = await _eventRepository.findById(split.seriesId);
      final settled = series == null
          ? null
          : settleContestedSplit(series, split, detached);
      if (settled == null) continue;
      mutations.addAll(
        await _eventRepository.mergeRestoredEventsAtomically([
          settled,
        ], resolve: (_, settled) => settled),
      );
    }
    return mutations;
  }

  /// Deletes the day split off with an '이후 일정' series (#1504) once a newer
  /// '이 일정만' change of the same occurrence replaced that series. The two can
  /// arrive in separate syncs, so every stored event is compared.
  Future<List<EventRestoreMutation>> _deleteLeftShiftedDays(
    List<CalendarEvent> arrived,
  ) async {
    // Both have a name-based (version 5) ID.
    if (!arrived.any((event) => event.id.length == 36 && event.id[14] == '5')) {
      return const [];
    }
    final stored = {
      for (final event in await _eventRepository.allEventsForSync())
        event.id: event,
    };
    final left = <CalendarEvent>[];
    for (final event in stored.values) {
      if (event.isDeleted || event.recurrence.isRepeating) continue;
      final day = stored[shiftedDayId(event.id)];
      final changedAt = eventChangedAt(event);
      // The day was made together with the series, and one changed later stays.
      if (day == null ||
          day.isDeleted ||
          day.createdAt.isAtSameMomentAs(event.createdAt) ||
          !changedAt.isAfter(eventChangedAt(day))) {
        continue;
      }
      left.add(
        day.copyWith(
          deletedAt: changedAt,
          updatedAt: changedAt,
          syncStatus: 'pending_delete',
        ),
      );
    }
    return left.isEmpty
        ? const []
        : _eventRepository.mergeRestoredEventsAtomically(
            left,
            resolve: (_, deleted) => deleted,
          );
  }

  /// [mergeEventVersions] for the [remote] versions about to be merged, with
  /// what this device knows about their series.
  Future<_VersionMerger> _seriesMerger(List<CalendarEvent> remote) async {
    final store = _seriesBaseStore;
    final account = _syncAccount;
    if (store == null || account == null) return mergeEventVersions;
    final bases = await store.seriesBases(
      remote.map((event) => event.id),
      account,
    );
    if (bases.isEmpty) return mergeEventVersions;
    final remoteById = {for (final event in remote) event.id: event};
    final singles = <(String, DateTime), DateTime>{};
    for (final MapEntry(key: id, value: base) in bases.entries) {
      for (final version in [
        remoteById[id],
        await _eventRepository.findById(id),
      ]) {
        if (version == null) continue;
        final schedule = EventSchedule.of(version);
        final next = occurrenceAfterEnd(base.schedule, schedule);
        // Without that excluded day nothing was detached there.
        if (next == null ||
            !schedule.recurrence.excludedDates.any(
              (day) =>
                  day.year == next.year &&
                  day.month == next.month &&
                  day.day == next.day,
            )) {
          continue;
        }
        final (id: _, :here, :there) = await _detachedFrom(
          id,
          next,
          schedule.startAt,
          remoteById,
        );
        final latest = here == null || there == null
            ? here ?? there
            : compareEventVersions(here, there) >= 0
            ? here
            : there;
        if (latest != null && !latest.recurrence.isRepeating) {
          singles[(id, next)] = latest.createdAt;
        }
      }
    }
    return (a, b) => mergeEventVersions(
      a,
      b,
      base: bases[a.id],
      singleDetachedAt: (start) => singles[(a.id, start)],
    );
  }

  bool _shouldKeepLocalEvent(
    CalendarEvent existing,
    CalendarEvent restoredSnapshot,
  ) {
    return compareEventVersions(existing, restoredSnapshot) > 0;
  }

  bool _sameEventSnapshot(CalendarEvent left, CalendarEvent right) {
    return canonicalSyncJson(eventVersionValues(left)) ==
        canonicalSyncJson(eventVersionValues(right));
  }

  Future<List<_DriveFile>> _listEventFiles(
    Map<String, String> authHeaders,
  ) async {
    final files = await _listFiles(
      authHeaders,
      "name contains '$_eventFilePrefix' and trashed = false",
    );
    return files
        .where((file) => _eventIdFromFileName(file.name) != null)
        .toList();
  }

  Future<List<_DriveFile>> _listFiles(
    Map<String, String> authHeaders,
    String query, {
    int pageSize = 1000,
  }) async {
    final files = <_DriveFile>[];
    String? pageToken;
    do {
      final queryParameters = {
        'spaces': 'appDataFolder',
        'q': query,
        'fields': 'nextPageToken,files(id,name,modifiedTime,md5Checksum)',
        'pageSize': '$pageSize',
      };
      final token = pageToken;
      if (token != null) {
        queryParameters['pageToken'] = token;
      }
      final response = await _httpClient.get(
        Uri.https(_driveHost, '/drive/v3/files', queryParameters),
        headers: authHeaders,
      );
      _throwIfFailed(response);

      final decoded = jsonDecode(response.body) as Map<String, Object?>;
      final rawFiles = decoded['files'];
      if (rawFiles is List) {
        files.addAll(
          rawFiles
              .whereType<Map>()
              .map((item) => Map<String, Object?>.from(item))
              .map(_DriveFile.tryFromJson)
              .whereType<_DriveFile>(),
        );
      }
      pageToken = decoded['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);
    return files;
  }

  /// [md5Checksum] is the checksum Drive listed for [fileId]. When the local
  /// cache holds that exact revision, its body is used instead of a download;
  /// the result then has no etag, see [_cachedFileEtag].
  Future<_DownloadedEvent> _downloadEventFile(
    Map<String, String> authHeaders,
    String fileId, {
    bool requireVersion = false,
    String? md5Checksum,
    bool useCache = true,
  }) async {
    final cache = useCache ? _remoteFileCache : null;
    if (md5Checksum != null && cache != null) {
      final cached = await cache.cachedRemoteEventFile(fileId, md5Checksum);
      if (cached != null) {
        return _decodeEventFile(cached, fileId, null, md5Checksum);
      }
    }
    final (response, etag) = await _downloadJson(
      authHeaders,
      fileId,
      requireVersion,
    );
    final checksum = md5.convert(response.bodyBytes).toString();
    final event = _decodeEventFile(response.body, fileId, etag, checksum);
    if (cache != null) {
      String? body;
      try {
        body = utf8.decode(response.bodyBytes);
      } on FormatException {
        body = null;
      }
      if (body != null) {
        await cache.cacheRemoteEventFile(fileId, checksum, body);
      }
    }
    return event;
  }

  /// Etag for a revision read from the cache, fetched only when it is about
  /// to be overwritten. A different md5 means Drive changed after listing.
  Future<String> _cachedFileEtag(
    Map<String, String> headers,
    _DownloadedEvent item,
  ) async {
    final metadata = await _httpClient.get(
      Uri.https(_driveHost, '/drive/v2/files/${item.fileId}', {
        'fields': 'etag,md5Checksum',
      }),
      headers: headers,
    );
    if (metadata.statusCode == 404) throw const _ConcurrentDriveWrite();
    _throwIfFailed(metadata);
    final data = jsonDecode(metadata.body) as Map<String, dynamic>;
    final etag = data['etag'] as String?;
    if (etag == null || etag.isEmpty || data['md5Checksum'] == null) {
      throw const GoogleDriveSyncException(
        'Google Drive 파일의 변경 확인 정보를 받지 못했어요. 기존 데이터는 덮어쓰지 않았어요.',
      );
    }
    if (data['md5Checksum'] != item.md5Checksum) {
      throw const _ConcurrentDriveWrite();
    }
    return etag;
  }

  Future<void> _cacheUploadedEventFile(
    Map<String, Object?> uploaded,
    String body,
  ) async {
    final fileId = uploaded['id'], checksum = uploaded['md5Checksum'];
    if (fileId is String && checksum is String) {
      await _remoteFileCache?.cacheRemoteEventFile(fileId, checksum, body);
    }
  }

  /// Parsing does no I/O, so anything it throws means an unreadable file.
  _DownloadedEvent _decodeEventFile(
    String body,
    String fileId,
    String? etag,
    String md5Checksum,
  ) {
    try {
      return _parseEventFile(body, fileId, etag, md5Checksum);
    } on Object {
      throw const _CorruptEventFile();
    }
  }

  _DownloadedEvent _parseEventFile(
    String body,
    String fileId,
    String? etag,
    String md5Checksum,
  ) {
    final decoded = jsonDecode(body) as Map<String, Object?>;
    if (decoded['compacted'] == true) {
      return _DownloadedEvent(
        deletion: EventDeletion.fromJson(
          Map<String, Object?>.from(decoded['deletion'] as Map),
        ),
        sourceDeviceId: decoded['sourceDeviceId'] as String?,
        etag: etag,
        fileId: fileId,
        md5Checksum: md5Checksum,
      );
    }
    final event = decoded['event'];
    final eventJson = event is Map ? Map<String, Object?>.from(event) : decoded;
    final parsedEvent = _eventFromJson(eventJson);
    if (parsedEvent == null) {
      throw const _CorruptEventFile();
    }
    return _DownloadedEvent(
      event: parsedEvent,
      sourceDeviceId: decoded['sourceDeviceId'] as String?,
      etag: etag,
      fileId: fileId,
      overnightDisplayKnown: eventJson.containsKey(
        'showOvernightOnFollowingDays',
      ),
      unknownFields: {
        for (final key in _laterEventFields)
          if (!eventJson.containsKey(key)) key,
      },
      md5Checksum: md5Checksum,
    );
  }

  Future<_DownloadedSettings> _downloadSettingsFile(
    Map<String, String> authHeaders,
    String fileId, {
    bool requireVersion = false,
  }) async {
    final (response, etag) = await _downloadJson(
      authHeaders,
      fileId,
      requireVersion,
    );
    try {
      final decoded = jsonDecode(response.body) as Map<String, Object?>;
      final settings = Map<String, Object?>.from(decoded['settings'] as Map);
      final revisions = decoded['fieldRevisions'];
      final document = revisions is Map
          ? SettingsSyncDocument.fromJson(Map<String, Object?>.from(revisions))
          : SettingsSyncDocument.legacy(
              settings..remove('onboardingCompleted'),
            );
      // A value this version cannot apply, such as a school kind added later,
      // must be found before anything is merged. One replaced here since then
      // does not matter.
      _settingsFromJson(
        _settingsRepository
            .settingsSyncDocument()
            .merge(document)
            .values(syncSettingsValues(_settingsRepository.load())),
      );
      return _DownloadedSettings(
        document: document,
        fileId: fileId,
        etag: etag,
      );
    } on Object {
      // Decoding does no I/O, so anything it throws means an unreadable file.
      throw const _CorruptDocument(_settingsLabel);
    }
  }

  Future<(http.Response, String?)> _downloadJson(
    Map<String, String> headers,
    String fileId,
    bool requireVersion,
  ) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      final body = await _httpClient.get(
        Uri.https(_driveHost, '/drive/v3/files/$fileId', {'alt': 'media'}),
        headers: headers,
      );
      _throwIfFailed(body);
      if (!requireVersion) return (body, null);
      // Media ETags are not file metadata ETags. Drive v2 exposes the latter;
      // the checksum binds it to the exact snapshot we are about to merge.
      final metadata = await _httpClient.get(
        Uri.https(_driveHost, '/drive/v2/files/$fileId', {
          'fields': 'etag,md5Checksum',
        }),
        headers: headers,
      );
      _throwIfFailed(metadata);
      final data = jsonDecode(metadata.body) as Map<String, dynamic>;
      final etag = data['etag'] as String?;
      if (etag == null || etag.isEmpty || data['md5Checksum'] == null) {
        throw const GoogleDriveSyncException(
          'Google Drive 파일의 변경 확인 정보를 받지 못했어요. 기존 데이터는 덮어쓰지 않았어요.',
        );
      }
      if (data['md5Checksum'] == md5.convert(body.bodyBytes).toString()) {
        return (body, etag);
      }
    }
    throw const GoogleDriveSyncException(
      '동시에 변경된 파일이 있어요. 다시 동기화해 주세요.',
      retryable: true,
    );
  }

  /// Returns Drive's `id` and `md5Checksum` for the stored file.
  Future<Map<String, Object?>> _uploadJsonFile(
    Map<String, String> authHeaders, {
    required String fileName,
    required String jsonBody,
    String? fileId,
    String? expectedEtag,
  }) async {
    _validateSyncSession?.call();
    if (fileId != null) {
      if (expectedEtag == null || expectedEtag.isEmpty) {
        throw const GoogleDriveSyncException(
          'Google Drive 파일의 변경 확인 정보를 받지 못했어요. 기존 데이터는 덮어쓰지 않았어요.',
        );
      }
      final response = await _httpClient.put(
        Uri.https(_driveHost, '/upload/drive/v2/files/$fileId', {
          'uploadType': 'media',
          'fields': 'id,md5Checksum',
        }),
        headers: {
          ...authHeaders,
          'Content-Type': 'application/json; charset=UTF-8',
          'If-Match': expectedEtag,
        },
        body: utf8.encode(jsonBody),
      );
      if (response.statusCode == 412 || response.statusCode == 404) {
        throw const _ConcurrentDriveWrite();
      }
      _throwIfFailed(response);
      return _uploadedFile(response);
    }

    final boundary = 'daily-sync-v2-${DateTime.now().microsecondsSinceEpoch}';
    final metadata = jsonEncode({
      'name': fileName,
      'parents': ['appDataFolder'],
    });
    final body = utf8.encode(
      '--$boundary\r\n'
      'Content-Type: application/json; charset=UTF-8\r\n\r\n'
      '$metadata\r\n'
      '--$boundary\r\n'
      'Content-Type: application/json; charset=UTF-8\r\n\r\n'
      '$jsonBody\r\n'
      '--$boundary--\r\n',
    );

    final response = await _httpClient.post(
      Uri.https(_driveHost, '/upload/drive/v3/files', {
        'uploadType': 'multipart',
        'fields': 'id,md5Checksum',
      }),
      headers: {
        ...authHeaders,
        'Content-Type': 'multipart/related; boundary=$boundary',
      },
      body: body,
    );
    _throwIfFailed(response);
    return _uploadedFile(response);
  }

  Map<String, Object?> _uploadedFile(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      return decoded is Map ? Map<String, Object?>.from(decoded) : const {};
    } on FormatException {
      // The write succeeded; without its checksum the file is simply not
      // cached and is downloaded next time.
      return const {};
    }
  }

  bool _isPageTokenRejected(http.Response response) {
    if (response.statusCode != 400) return false;
    try {
      final error = (jsonDecode(response.body) as Map)['error'] as Map;
      return (error['errors'] as List).any(
        (item) => (item as Map)['location'] == 'pageToken',
      );
    } on Object {
      return false; // Not a Drive error document.
    }
  }

  void _throwIfFailed(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return;
    }
    throw _driveRequestError(response);
  }

  GoogleDriveSyncException _driveRequestError(http.Response response) {
    final body = response.body.toLowerCase();
    if (response.statusCode == 401 ||
        body.contains('invalid_grant') ||
        body.contains('invalid_token')) {
      return const GoogleDriveSyncException(
        'Google Drive 연결 시간이 지났어요. 다시 연결해 주세요.',
        reconnectRequired: true,
      );
    }
    // Drive reports request throttling with both 403 and 429. It does not
    // require reconnecting the account; preserve the automatic retry path.
    if (response.statusCode == 429 ||
        (response.statusCode == 403 &&
            (body.contains('userratelimitexceeded') ||
                body.contains('ratelimitexceeded')))) {
      return const GoogleDriveSyncException(
        'Google Drive 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.',
        retryable: true,
      );
    }
    // A full Drive is also a 403, but reconnecting cannot free any space.
    if (body.contains('storagequotaexceeded')) {
      return const GoogleDriveSyncException(
        'Google Drive 저장 공간이 부족해요. 공간을 비운 뒤 다시 동기화해 주세요.',
      );
    }
    if (response.statusCode == 403 ||
        body.contains('insufficient') ||
        body.contains('permission')) {
      return const GoogleDriveSyncException(
        'Google Drive 권한이 부족해요. 다시 연결해서 권한을 허용해 주세요.',
        reconnectRequired: true,
      );
    }
    if (response.statusCode == 404) {
      return const GoogleDriveSyncException(
        'Google Drive에서 백업 파일을 찾지 못했어요. 다시 동기화해 주세요.',
      );
    }
    if (response.statusCode == 409) {
      return const GoogleDriveSyncException(
        'Google Drive 백업이 바뀌었어요. 다시 동기화해 주세요.',
      );
    }
    if (response.statusCode >= 500) {
      return const GoogleDriveSyncException(
        'Google Drive가 잠시 불안정해요. 잠시 후 다시 시도해 주세요.',
        retryable: true,
      );
    }
    return const GoogleDriveSyncException(
      'Google Drive 동기화를 마치지 못했어요. 잠시 후 다시 시도해 주세요.',
    );
  }

  String _encodeEventFile(
    CalendarEvent event, {
    required String sourceDeviceId,
  }) {
    return jsonEncode({
      'schemaVersion': 2,
      'type': 'event',
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'sourceDeviceId': sourceDeviceId,
      'event': _eventToJson(event),
    });
  }

  String _encodeDeletionFile(EventDeletion deletion) => jsonEncode({
    'schemaVersion': 2,
    'type': 'event',
    'compacted': true,
    'deletion': deletion.toJson(),
  });

  String _eventFileName(String eventId) {
    return '$_eventFilePrefix$eventId$_eventFileSuffix';
  }

  String? _eventIdFromFileName(String fileName) {
    if (!fileName.startsWith(_eventFilePrefix) ||
        !fileName.endsWith(_eventFileSuffix)) {
      return null;
    }
    return fileName.substring(
      _eventFilePrefix.length,
      fileName.length - _eventFileSuffix.length,
    );
  }

  Map<String, Object?> _eventToJson(CalendarEvent event) {
    final normalized = event.normalizeAllDayBounds();
    return {
      'id': normalized.id,
      'title': normalized.title,
      'memo': normalized.memo,
      'location': normalized.location,
      'url': normalized.url,
      'weather': normalized.weather,
      if (normalized.lms != null) 'lms': normalized.lms!.toJson(),
      'startAt': _dateTimeToJson(normalized.startAt, normalized.allDay),
      'endAt': _dateTimeToJson(normalized.endAt, normalized.allDay),
      if (normalized.allDay) ...{
        'startDate': _dateOnlyToJson(normalized.startAt),
        'endDate': _dateOnlyToJson(normalized.endAt),
      },
      'allDay': normalized.allDay,
      'category': normalized.category.name,
      'categoryLabel': normalized.category.label,
      'categoryLocked': normalized.category.locked,
      'colorValue': normalized.colorValue,
      'reminderMinutesBefore': normalized.reminderMinutesBefore,
      'reminderMinutesBeforeList': normalized.reminderMinutesBeforeList,
      'recurrenceFrequency': normalized.recurrence.frequency.name,
      'recurrenceInterval': normalized.recurrence.interval,
      'recurrenceUntil': normalized.recurrence.until?.toUtc().toIso8601String(),
      'recurrenceUntilDate': normalized.recurrence.until == null
          ? null
          : _dateOnlyToJson(normalized.recurrence.until!),
      'recurrenceExcludedDatesOnly': normalized.recurrence.excludedDates
          .map(_dateOnlyToJson)
          .toList(),
      'recurrenceCount': normalized.recurrence.count,
      'recurrenceAnchorDay': normalized.recurrence.anchorDay,
      'recurrenceDetails': normalized.recurrence.detailsJson,
      'recurrenceExcludedDates': normalized.recurrence.excludedDates
          .map((date) => DateTime(date.year, date.month, date.day))
          .map((date) => date.toUtc().toIso8601String())
          .toList(),
      'createdAt': normalized.createdAt.toUtc().toIso8601String(),
      'updatedAt': normalized.updatedAt.toUtc().toIso8601String(),
      'deletedAt': normalized.deletedAt?.toUtc().toIso8601String(),
      'deviceId': normalized.deviceId,
      'showDday': normalized.showDday,
      'completed': normalized.completed,
      'alarmEnabled': normalized.alarmEnabled,
      'allDayAlarmMinutes': normalized.allDayAlarmMinutes,
      'alarmMinutesBefore': normalized.alarmMinutesBefore,
      'alarmCustomAt': normalized.alarmCustomAt?.toUtc().toIso8601String(),
      // Several alarm times (#784). The keys above keep the earliest one, so
      // 4.1.0 and older still ring once; their rewrite drops these lists.
      if (normalized.hasMultipleAlarmTimes) ...{
        'alarmMinutesBeforeList': normalized.alarmMinutesBeforeList,
        'alarmCustomAtList': encodeAlarmCustomList(
          normalized.alarmCustomAtList,
        ),
      },
      'showOvernightOnFollowingDays': normalized.showOvernightOnFollowingDays,
    };
  }

  CalendarEvent? _eventFromJson(Map<String, Object?> json) {
    final id = json['id'] as String?;
    final allDay = json['allDay'] as bool? ?? false;
    final startAt = allDay
        ? _readAllDayDate(json['startDate'] ?? json['startAt'])
        : _readDate(json['startAt']);
    final endAt = allDay
        ? _readAllDayDate(json['endDate'] ?? json['endAt'])
        : _readDate(json['endAt']);
    final createdAt = _readDate(json['createdAt']);
    final updatedAt = _readDate(json['updatedAt']);
    if (id == null ||
        startAt == null ||
        endAt == null ||
        createdAt == null ||
        updatedAt == null) {
      return null;
    }

    final colorValue = json['colorValue'] as int?;
    final category = _categoryFromJson(json, colorValue);
    final allDayAlarmMinutes = json['allDayAlarmMinutes'] as int? ?? 9 * 60;
    final alarmMinutesBefore = json['alarmMinutesBefore'] as int? ?? 0;
    final alarmCustomAt = _readDate(json['alarmCustomAt']);
    final alarmLists = acceptedAlarmLists(
      legacyMinutes: alarmMinutesBefore,
      legacyCustomAt: alarmCustomAt,
      minutes: json['alarmMinutesBeforeList'],
      customs: json['alarmCustomAtList'],
    );
    return CalendarEvent(
      id: id,
      title: json['title'] as String? ?? 'New event',
      memo: json['memo'] as String?,
      location: json['location'] as String?,
      url: json['url'] as String?,
      weather: json['weather'] as String?,
      lms: json['lms'] == null
          ? null
          : LmsEventMetadata.fromJson(
              Map<String, Object?>.from(json['lms'] as Map),
            ),
      startAt: startAt,
      endAt: endAt,
      allDay: allDay,
      category: category,
      colorValue: colorValue ?? category.colorValue,
      reminderMinutesBeforeList: _reminderMinutesFromJson(json),
      recurrence: RecurrenceRule.withDetailsJson(
        RecurrenceRule(
          frequency: RecurrenceFrequency.fromName(
            json['recurrenceFrequency'] as String?,
          ),
          interval: json['recurrenceInterval'] as int? ?? 1,
          until: json.containsKey('recurrenceUntilDate')
              ? _readAllDayDate(json['recurrenceUntilDate'])
              : _readDate(json['recurrenceUntil']),
          count: json['recurrenceCount'] as int?,
          anchorDay: json['recurrenceAnchorDay'] as int?,
          excludedDates: json['recurrenceExcludedDatesOnly'] is List
              ? (json['recurrenceExcludedDatesOnly'] as List)
                    .map(_readAllDayDate)
                    .whereType<DateTime>()
                    .toList()
              : _dateListValue(json['recurrenceExcludedDates']),
        ),
        json['recurrenceDetails'],
      ),
      createdAt: createdAt,
      updatedAt: updatedAt,
      deletedAt: _readDate(json['deletedAt']),
      deviceId: json['deviceId'] as String? ?? '',
      syncStatus: 'synced',
      showDday: json['showDday'] as bool? ?? false,
      completed: json['completed'] as bool? ?? false,
      alarmEnabled: json['alarmEnabled'] as bool? ?? false,
      allDayAlarmMinutes: allDayAlarmMinutes,
      alarmMinutesBefore: alarmMinutesBefore,
      alarmCustomAt: alarmCustomAt,
      alarmMinutesBeforeList: alarmLists.minutes,
      alarmCustomAtList: alarmLists.customs,
      // Files from 4.1.0 and older have no key: they read as on.
      showOvernightOnFollowingDays:
          json['showOvernightOnFollowingDays'] as bool? ?? true,
    ).normalizeAllDayBounds();
  }

  String _dateTimeToJson(DateTime value, bool allDay) {
    if (allDay) {
      return DateTime(value.year, value.month, value.day).toIso8601String();
    }
    return value.toUtc().toIso8601String();
  }

  String _dateOnlyToJson(DateTime value) {
    final year = value.year.toString().padLeft(4, '0');
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  DateTime? _readDate(Object? value) {
    if (value is! String) {
      return null;
    }
    return DateTime.tryParse(value)?.toLocal();
  }

  DateTime? _readAllDayDate(Object? value) {
    if (value is! String) {
      return null;
    }
    final datePrefix = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(value);
    if (datePrefix != null) {
      final year = int.parse(datePrefix.group(1)!);
      final month = int.parse(datePrefix.group(2)!);
      final day = int.parse(datePrefix.group(3)!);
      final date = DateTime(year, month, day);
      if (date.year == year && date.month == month && date.day == day) {
        return date;
      }
    }
    final parsed = DateTime.tryParse(value)?.toLocal();
    if (parsed == null) {
      return null;
    }
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  List<DateTime> _dateListValue(Object? value) {
    if (value is! List) {
      return const [];
    }
    return value
        .whereType<String>()
        .map(DateTime.tryParse)
        .whereType<DateTime>()
        .map((date) => date.toLocal())
        .map((date) => DateTime(date.year, date.month, date.day))
        .toList();
  }

  EventCategory _categoryFromJson(Map<String, Object?> json, int? colorValue) {
    final rawCategory = json['category'] as String?;
    final label = json['categoryLabel'] as String?;
    if (label != null && label.isNotEmpty) {
      return EventCategory.fromJson({
        'id': rawCategory ?? '',
        'label': label,
        'colorValue': colorValue,
        'locked': json['categoryLocked'] as bool? ?? false,
      });
    }
    return EventCategory.fromStored(rawCategory, colorValue: colorValue);
  }

  AppSettings _settingsFromJson(Map<String, Object?> json) {
    return AppSettings(
      academicProfile: json['academicProfile'] == null
          ? null
          : AcademicProfile.fromJson(
              Map<String, Object?>.from(json['academicProfile'] as Map),
            ),
      defaultReminderMinutesList: json.containsKey('defaultReminderMinutesList')
          ? _intListValue(json['defaultReminderMinutesList'], const <int>[])
          : <int>[_intValue(json['defaultReminderMinutes'], 60)],
      allDayReminderHour: _intValue(json['allDayReminderHour'], 9),
      allDayReminderMinute: _intValue(json['allDayReminderMinute'], 0),
      morningBriefingHour: _intValue(json['morningBriefingHour'], 8),
      morningBriefingMinute: _intValue(json['morningBriefingMinute'], 0),
      morningBriefingEnabled: json['morningBriefingEnabled'] as bool? ?? true,
      weekStartsOnMonday: json['weekStartsOnMonday'] as bool? ?? false,
      showLunarDates: json['showLunarDates'] as bool? ?? true,
      showAdjacentMonthDates: json['showAdjacentMonthDates'] as bool? ?? true,
      monthNavigationMode: MonthNavigationMode.fromName(
        json['monthNavigationMode'] as String?,
      ),
      onboardingCompleted: json['onboardingCompleted'] as bool? ?? false,
      aiEnabled: json['aiEnabled'] as bool? ?? false,
      aiOnlyForComplexInput: json['aiOnlyForComplexInput'] as bool? ?? true,
      blockSensitiveAi: json['blockSensitiveAi'] as bool? ?? true,
      categories: _categoriesFromJson(json['categories']),
      dDayReminderOffsets: _intListValue(json['dDayReminderOffsets'], const [
        -7,
        -3,
        -1,
        0,
      ]),
      lmsDueReminder: LmsDueReminder.fromJson(json['lmsDueReminder']),
      appTextSize: AppTextSize.fromName(
        json['appTextSize'] as String? ??
            json['calendarEventTextSize'] as String?,
      ),
      appStartView: AppStartView.fromName(json['appStartView'] as String?),
      defaultCalendarView: CalendarViewMode.fromName(
        json['defaultCalendarView'] as String?,
      ),
      weekDayLayoutMode: WeekDayLayoutMode.fromName(
        json['weekDayLayoutMode'] as String?,
      ),
      calendarEventTitleAlignment: CalendarEventTitleAlignment.fromName(
        json['calendarEventTitleAlignment'] as String?,
      ),
      calendarEventSortPriority: CalendarEventSortPriority.fromName(
        json['calendarEventSortPriority'] as String?,
      ),
      calendarManualEventOrders: _manualEventOrdersFromJson(
        json['calendarManualEventOrders'],
      ),
      hiddenCategoryIds: _stringListValue(json['hiddenCategoryIds']),
      calendarShowHolidays: json['calendarShowHolidays'] as bool? ?? true,
      calendarHolidayBackgroundEnabled:
          json['calendarHolidayBackgroundEnabled'] as bool? ?? true,
      calendarDdayOnly: json['calendarDdayOnly'] as bool? ?? false,
      use24HourTime: json['use24HourTime'] as bool? ?? true,
      themeMode: AppThemeMode.fromName(json['themeMode'] as String?),
    );
  }

  List<EventCategory> _categoriesFromJson(Object? value) {
    if (value is! List) {
      return const [EventCategory.basic, EventCategory.holiday];
    }
    final categories = value
        .whereType<Map>()
        .map((item) => EventCategory.fromJson(Map<String, Object?>.from(item)))
        .where((category) => category.id.isNotEmpty)
        .toList();
    if (!categories.any(
      (category) => category.id == EventCategory.holiday.id,
    )) {
      categories.add(EventCategory.holiday);
    }
    return categories;
  }

  Map<String, CalendarManualEventOrder> _manualEventOrdersFromJson(
    Object? value,
  ) {
    if (value is! Map) {
      return const <String, CalendarManualEventOrder>{};
    }
    final orders = <String, CalendarManualEventOrder>{};
    for (final entry in value.entries) {
      final date = entry.key?.toString() ?? '';
      final order = CalendarManualEventOrder.fromJson(entry.value);
      if (date.isNotEmpty && order != null) {
        orders[date] = order;
      }
    }
    return orders;
  }

  List<int> _intListValue(Object? value, List<int> fallback) {
    if (value is! List) {
      return fallback;
    }
    // An explicit empty list (for example every D-day reminder switched off)
    // is a real choice; only unreadable contents fall back.
    if (value.isEmpty) {
      return <int>[];
    }
    final items = value.whereType<int>().toList();
    return items.isEmpty ? fallback : (items..sort());
  }

  List<int> _reminderMinutesFromJson(Map<String, Object?> json) {
    final listValue = json['reminderMinutesBeforeList'];
    if (listValue is List) {
      return normalizeReminderMinutes(listValue.whereType<int>());
    }
    final legacyValue = json['reminderMinutesBefore'];
    if (legacyValue is int) {
      return normalizeReminderMinutes([legacyValue]);
    }
    return const <int>[];
  }

  List<int> _combinedReminderMinutes(
    CalendarEvent? existing,
    CalendarEvent updated,
  ) {
    return normalizeReminderMinutes([
      ...?existing?.reminderMinutesBeforeList,
      ...updated.reminderMinutesBeforeList,
    ]);
  }

  List<String> _stringListValue(Object? value) {
    if (value is! List) {
      return const [];
    }
    return value.whereType<String>().toList();
  }

  int _intValue(Object? value, int fallback) {
    return value is int ? value : fallback;
  }
}

/// Whether the connection failed, such as one closed before the response or a
/// broken TLS handshake. A [FileSystemException] is about this device's files.
bool isNetworkError(Object error) =>
    error is http.ClientException ||
    error is TimeoutException ||
    error is IOException && error is! FileSystemException;

class GoogleDriveSyncException implements Exception {
  const GoogleDriveSyncException(
    this.message, {
    this.reconnectRequired = false,
    this.retryable = false,
  });

  final String message;

  /// The same sync can succeed a little later without anyone doing anything,
  /// for example after a server error or a simultaneous change.
  final bool retryable;

  /// Drive rejected the saved authorization, so only a new login can help.
  final bool reconnectRequired;

  @override
  String toString() => message;
}

class GoogleDriveSyncStatus {
  const GoogleDriveSyncStatus({
    this.syncing = false,
    this.lastSyncedAt,
    this.message = '',
    this.error,
    this.reconnectRequired = false,
    this.completedItems,
    this.totalItems,
  });

  final bool syncing;
  final DateTime? lastSyncedAt;
  final String message;
  final String? error;

  /// Google rejected the connection. Stays set through later transient
  /// failures until a sync succeeds or the user reconnects.
  final bool reconnectRequired;
  final int? completedItems;
  final int? totalItems;

  GoogleDriveSyncStatus copyWith({
    bool? syncing,
    DateTime? lastSyncedAt,
    String? message,
    String? error,
    bool clearError = false,
    bool? reconnectRequired,
    bool clearProgress = false,
    int? completedItems,
    int? totalItems,
  }) {
    return GoogleDriveSyncStatus(
      syncing: syncing ?? this.syncing,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      message: message ?? this.message,
      error: clearError ? null : error ?? this.error,
      reconnectRequired: reconnectRequired ?? this.reconnectRequired,
      completedItems: clearProgress
          ? null
          : completedItems ??
                (message != null && message != this.message
                    ? null
                    : this.completedItems),
      totalItems: clearProgress
          ? null
          : totalItems ??
                (message != null && message != this.message
                    ? null
                    : this.totalItems),
    );
  }
}

enum _SyncRequestKind {
  backupOnly,
  restoreOnly,
  backupThenRestore,
  detectRemoteChanges,
  backupThenDetectRemoteChanges,
}

class _DownloadedTimetable {
  const _DownloadedTimetable(this.document, this.fileId, this.etag);
  final TimetableSyncDocument document;
  final String fileId;
  final String? etag;
}

class _DownloadedSettings {
  const _DownloadedSettings({required this.document, this.fileId, this.etag});
  final SettingsSyncDocument document;
  final String? fileId;
  final String? etag;
}

/// [remote] (from a 4.1.0-or-older writer) with [local]'s several alarm
/// times, or null when [remote] changed the alarm or [local] has one.
/// The approved single-alarm overwrite (#798) still applies otherwise.
CalendarEvent? _withUnchangedLegacyAlarmLists(
  CalendarEvent remote,
  CalendarEvent? local,
) {
  if (local == null ||
      !local.hasMultipleAlarmTimes ||
      remote.hasMultipleAlarmTimes ||
      remote.alarmEnabled != local.alarmEnabled ||
      !_sameLegacyAlarm(remote, local)) {
    return null;
  }
  final kept = remote.copyWith(
    alarmMinutesBeforeList: local.alarmMinutesBeforeList,
    alarmCustomAtList: local.alarmCustomAtList,
  );
  // A moved start can make another trigger the earliest; then 4.1.0's single
  // alarm would no longer match, so take its edit as written.
  return _sameLegacyAlarm(kept, remote) ? kept : null;
}

bool _sameLegacyAlarm(CalendarEvent left, CalendarEvent right) {
  // SQLite keeps the legacy custom time in whole seconds.
  int? seconds(DateTime? value) =>
      value == null ? null : value.millisecondsSinceEpoch ~/ 1000;
  return left.alarmMinutesBefore == right.alarmMinutesBefore &&
      seconds(left.alarmCustomAt) == seconds(right.alarmCustomAt);
}

/// Event fields the app always writes but its first versions did not know:
/// `completed` came with 3.2.0, the others with 4.1.0. Absent means the writer
/// did not know the value; null means it was cleared.
const _laterEventFields = {
  'recurrenceDetails',
  'recurrenceAnchorDay',
  'alarmMinutesBefore',
  'alarmCustomAt',
  'completed',
};

/// [remote] with [local]'s values for the [unknown] fields of its file, unless
/// the older writer changed what they belong to (#1577).
CalendarEvent _withLocalUnknownFields(
  CalendarEvent remote,
  CalendarEvent local,
  Set<String> unknown,
) {
  if (unknown.isEmpty || remote.isDeleted) return remote;
  // The later time below must not let it win over a deletion it loses to.
  if (local.isDeleted && compareEventVersions(remote, local) < 0) return remote;
  final theirs = remote.recurrence, ours = local.recurrence;
  // SQLite keeps whole seconds.
  int seconds(DateTime value) => value.millisecondsSinceEpoch ~/ 1000;
  final sameRepeat =
      theirs.frequency == ours.frequency &&
      theirs.interval == ours.interval &&
      seconds(remote.startAt) == seconds(local.startAt);
  var kept = remote;
  if (sameRepeat && unknown.contains('recurrenceDetails')) {
    kept = kept.copyWith(
      recurrence: RecurrenceRule.withDetailsJson(
        kept.recurrence,
        ours.detailsJson,
      ),
    );
  }
  if (sameRepeat && unknown.contains('recurrenceAnchorDay')) {
    kept = kept.copyWith(
      recurrence: kept.recurrence.copyWith(anchorDay: ours.anchorDay),
    );
  }
  if (unknown.contains('alarmMinutesBefore') &&
      unknown.contains('alarmCustomAt') &&
      remote.alarmEnabled == local.alarmEnabled) {
    kept = kept.copyWith(
      alarmMinutesBefore: local.alarmMinutesBefore,
      alarmCustomAt: local.alarmCustomAt,
      alarmMinutesBeforeList: local.alarmMinutesBeforeList,
      alarmCustomAtList: local.alarmCustomAtList,
    );
  }
  if (unknown.contains('completed')) {
    kept = kept.copyWith(completed: local.completed);
  }
  if (canonicalSyncJson(eventVersionValues(kept)) ==
      canonicalSyncJson(eventVersionValues(remote))) {
    return remote;
  }
  // Just after the older writer's edit, so every device takes this one over
  // the file without the values.
  return kept.copyWith(
    updatedAt: eventChangedAt(remote).add(const Duration(microseconds: 1)),
  );
}

class _DownloadedEvent {
  const _DownloadedEvent({
    this.event,
    this.deletion,
    required this.sourceDeviceId,
    this.etag,
    this.fileId,
    this.overnightDisplayKnown = true,
    this.unknownFields = const {},
    this.restoredFields = false,
    this.md5Checksum,
  });

  final CalendarEvent? event;

  /// False when the Drive file has no `showOvernightOnFollowingDays` key.
  final bool overnightDisplayKnown;

  /// The [_laterEventFields] the Drive file does not have.
  final Set<String> unknownFields;

  /// True when [event] has values the Drive file still lacks.
  final bool restoredFields;

  /// This record with [local]'s values for the fields an older writer dropped:
  /// [unknownFields], and the following-day value and alarm lists of a
  /// 4.1.0-or-older writer (no following-day key).
  _DownloadedEvent withLocalLegacyFields(CalendarEvent? local) {
    final remoteEvent = event;
    if (remoteEvent == null ||
        local == null ||
        overnightDisplayKnown && unknownFields.isEmpty) {
      return this;
    }
    var adopted = _withLocalUnknownFields(remoteEvent, local, unknownFields);
    final restored = !identical(adopted, remoteEvent);
    if (!overnightDisplayKnown) {
      adopted = adopted.copyWith(
        showOvernightOnFollowingDays: local.showOvernightOnFollowingDays,
      );
      adopted = _withUnchangedLegacyAlarmLists(adopted, local) ?? adopted;
    }
    return _DownloadedEvent(
      event: adopted,
      sourceDeviceId: sourceDeviceId,
      etag: etag,
      fileId: fileId,
      overnightDisplayKnown: overnightDisplayKnown,
      unknownFields: unknownFields,
      restoredFields: restored,
      md5Checksum: md5Checksum,
    );
  }

  final EventDeletion? deletion;
  final String? sourceDeviceId;
  final String? etag;
  final String? fileId;
  final String? md5Checksum;
  String get id => event?.id ?? deletion!.id;
  DateTime get changedAt =>
      event == null ? deletion!.deletedAt : eventChangedAt(event!);
  bool get isDeleted => deletion != null || event!.isDeleted;

  int compareTo(_DownloadedEvent other) {
    final time = changedAt.compareTo(other.changedAt);
    if (time != 0) return time;
    if (isDeleted != other.isDeleted) return isDeleted ? 1 : -1;
    final owner = event?.lms?.ownerId ?? deletion?.lmsOwnerId;
    final otherOwner = other.event?.lms?.ownerId ?? other.deletion?.lmsOwnerId;
    final source = (owner != null ? 1 : 0).compareTo(
      otherOwner != null ? 1 : 0,
    );
    if (source != 0) return source;
    if (isDeleted && (deletion != null || other.deletion != null)) {
      return (deletion != null ? 1 : 0).compareTo(
        other.deletion != null ? 1 : 0,
      );
    }
    return compareEventVersions(event!, other.event!);
  }
}

typedef _VersionMerger =
    CalendarEvent Function(CalendarEvent local, CalendarEvent remote);

class _ConcurrentDriveWrite implements Exception {
  const _ConcurrentDriveWrite();
}

/// A Drive event file whose JSON or fields cannot be read.
class _CorruptEventFile extends GoogleDriveSyncException {
  const _CorruptEventFile() : super('Google Drive 일정 백업이 손상되었어요.');
}

/// A Drive settings, timetable, imogi or template file that cannot be read.
class _CorruptDocument extends GoogleDriveSyncException {
  const _CorruptDocument(String label)
    : super(
        'Google Drive $label 데이터가 손상되었거나 지원하지 않는 형식이에요. 기존 데이터는 그대로 남아 있어요.',
      );
}

/// Zone key carrying the attempt number of a request made by the retry timer.
const _retryAttemptKey = #dailySyncRetryAttempt;

class _PendingSyncRequest {
  _PendingSyncRequest({
    this.retryAttempt,
    required this.kind,
    required this.promptIfNecessary,
    required this.completers,
    required this.includeSettings,
    required this.includeTimetable,
    required this.initializeChangeToken,
    this.eventIds,
  });

  /// 2 or more for a request made by the automatic retry timer, else null.
  int? retryAttempt;
  final _SyncRequestKind kind;
  bool promptIfNecessary;
  bool includeSettings;
  bool includeTimetable;
  bool initializeChangeToken;
  final Set<String>? eventIds;
  final List<Completer<void>> completers;

  bool canMerge(_SyncRequestKind nextKind, Set<String>? nextEventIds) {
    if (kind != nextKind) {
      return false;
    }
    if (kind == _SyncRequestKind.restoreOnly) {
      return true;
    }
    return (eventIds == null) == (nextEventIds == null);
  }

  void merge({
    required bool promptIfNecessary,
    required Set<String>? eventIds,
    required bool includeSettings,
    required bool includeTimetable,
    required bool initializeChangeToken,
    required Completer<void> completer,
    int? retryAttempt,
  }) {
    // A request that is not itself a retry makes the merged sync a first attempt.
    if (retryAttempt == null) this.retryAttempt = null;
    this.promptIfNecessary = this.promptIfNecessary || promptIfNecessary;
    this.includeSettings = this.includeSettings || includeSettings;
    this.includeTimetable = this.includeTimetable || includeTimetable;
    this.initializeChangeToken =
        this.initializeChangeToken || initializeChangeToken;
    if (eventIds != null) {
      this.eventIds?.addAll(eventIds);
    }
    completers.add(completer);
  }
}

class _DriveChangeBatch {
  const _DriveChangeBatch({
    required this.changes,
    required this.newStartPageToken,
  });

  final List<_DriveChange> changes;
  final String newStartPageToken;
}

class _DriveChange {
  const _DriveChange({
    required this.fileId,
    required this.fileName,
    required this.removed,
  });

  static _DriveChange? tryFromJson(Map<String, Object?> json) {
    final fileId = json['fileId'] as String?;
    final file = json['file'];
    final fileJson = file is Map ? Map<String, Object?>.from(file) : null;
    final fileName = fileJson?['name'] as String?;
    if (fileId == null || fileName == null) {
      return null;
    }
    return _DriveChange(
      fileId: fileId,
      fileName: fileName,
      removed:
          json['removed'] as bool? ?? fileJson?['trashed'] as bool? ?? false,
    );
  }

  final String fileId;
  final String fileName;
  final bool removed;
}

class _DriveFile {
  const _DriveFile({required this.id, required this.name, this.md5Checksum});

  static _DriveFile? tryFromJson(Map<String, Object?> json) {
    final id = json['id'] as String?;
    final name = json['name'] as String?;
    if (id == null || name == null) {
      return null;
    }
    return _DriveFile(
      id: id,
      name: name,
      md5Checksum: json['md5Checksum'] as String?,
    );
  }

  final String id;
  final String name;
  final String? md5Checksum;
}
