import 'dart:async';

import 'package:daily/core/academic/university_directory.dart';
import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/analytics/product_analytics.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

late UniversityDirectory universityDirectory;

/// The setup every test that starts the whole app shares.
void setUpDailyApp() {
  setUpAll(() async {
    // Decode the real directory outside the fake widget clock. Interactive
    // tests still use the complete bundled corpus, with no network access.
    universityDirectory = await UniversityDirectory.load();
  });

  setUp(() {
    // The fake clock never finishes real file access in the app folder.
    PathProviderPlatform.instance = NoAppFolder();
    // Calendar tests are independent of the separately tested update catalog.
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily',
      version: '3.3.0',
      buildNumber: '330',
      buildSignature: '',
    );
    TestWidgetsFlutterBinding.instance.platformDispatcher.localesTestValue =
        const [Locale('ko')];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('daily/android_alarms'),
          (call) async => switch (call.method) {
            'authorizationState' || 'requestAuthorization' => 'authorized',
            _ => null,
          },
        );
  });

  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearLocalesTestValue();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('daily/android_alarms'),
          null,
        );
  });
}

Future<void> openWelcomeStartPage(WidgetTester tester) async {
  for (var step = 0; step < 8; step += 1) {
    if (find.text('로컬로 시작').evaluate().isNotEmpty) return;
    final continueButton = find.text('계속');
    if (continueButton.evaluate().isNotEmpty) {
      await tester.tap(continueButton.first);
      await tester.pumpAndSettle();
      continue;
    }
    final laterButton = find.text('나중에');
    final defaultsButton = find.text('기본으로만 사용');
    if (defaultsButton.evaluate().isNotEmpty) {
      await tester.tap(defaultsButton);
      await tester.pumpAndSettle();
      continue;
    }
    if (laterButton.evaluate().isNotEmpty) {
      await tester.tap(laterButton.first);
      await tester.pumpAndSettle();
      continue;
    }
    break;
  }
  expect(find.text('로컬로 시작'), findsOneWidget);
}

Future<void> openAccountSettings(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('account-settings-navigation')));
  await tester.pumpAndSettle();
  expect(find.text('계정 설정'), findsOneWidget);
}

class FakeGoogleDriveAuthService extends GoogleDriveAuthService {
  FakeGoogleDriveAuthService({
    this.account = const GoogleDriveAccount(email: 'tester@example.com'),
    this.restoredAccount,
    this.signInAccount,
    this.signInCompleter,
    this.signInResponse,
    this.canCancelOnResume = false,
    this.restoreFailuresRemaining = 0,
    this.authorizationAvailable = true,
  });

  GoogleDriveAccount? account;
  final GoogleDriveAccount? restoredAccount;
  final GoogleDriveAccount? signInAccount;
  final Completer<GoogleDriveAccount?>? signInCompleter;
  final Future<GoogleDriveAccount?> Function()? signInResponse;
  final bool canCancelOnResume;
  int restoreFailuresRemaining;
  final bool authorizationAvailable;
  var cancelPendingSignInCalls = 0;
  var authorizationHeadersCalls = 0;
  var restorePreviousSignInCalls = 0;
  var signInCalls = 0;
  var signOutCalls = 0;

  @override
  GoogleDriveAccount? get currentAccount => account;

  @override
  bool get canCancelPendingSignInOnResume => canCancelOnResume;

  @override
  Future<void> initialize() async {}

  @override
  Future<GoogleDriveAccount?> restorePreviousSignIn() async {
    restorePreviousSignInCalls += 1;
    if (restoreFailuresRemaining > 0) {
      restoreFailuresRemaining -= 1;
      throw const GoogleDriveAuthException('temporary restore failure');
    }
    account ??= restoredAccount;
    return account;
  }

  @override
  Future<GoogleDriveAccount?> signIn({
    bool forceAccountSelection = false,
  }) async {
    signInCalls += 1;
    if (signInResponse != null) return signInResponse!();
    if (signInCompleter != null) {
      return signInCompleter!.future;
    }
    account ??= signInAccount;
    return account;
  }

  @override
  void cancelPendingSignIn() {
    cancelPendingSignInCalls += 1;
  }

  @override
  Future<void> signOut() async {
    signOutCalls += 1;
  }

  @override
  Future<Map<String, String>?> authorizationHeaders({
    bool promptIfNecessary = false,
  }) async {
    authorizationHeadersCalls += 1;
    if (account == null || !authorizationAvailable) {
      return null;
    }
    return const {'Authorization': 'Bearer test-token'};
  }
}

class FakeGoogleDriveSyncService extends GoogleDriveSyncService {
  FakeGoogleDriveSyncService({
    required super.authService,
    required super.eventRepository,
    required super.notificationService,
    required super.settingsRepository,
    this.onSyncPending,
  });

  final Future<void> Function()? onSyncPending;
  var settingsBackupCalls = 0;
  var deleteCloudBackupCalls = 0;
  var failDeleteCloudBackup = false;
  var startListeningOnlyCalls = 0;
  var syncNowCalls = 0;
  var syncOnResumeCalls = 0;
  var syncPendingChangesNowCalls = 0;
  var restoreNowCalls = 0;
  final backupPrompts = <bool>[];
  final restorePrompts = <bool>[];
  final restoreAfterBackupRequests = <bool>[];

  @override
  Future<void> queueSettingsBackup() async {
    settingsBackupCalls++;
  }

  @override
  Future<void> startListeningOnly({bool flushPendingChanges = true}) async {
    startListeningOnlyCalls += 1;
  }

  @override
  Future<void> syncNow({bool promptIfNecessary = false}) async {
    syncNowCalls += 1;
  }

  @override
  Future<void> syncOnResume({bool promptIfNecessary = false}) async {
    syncOnResumeCalls += 1;
  }

  @override
  Future<void> syncPendingChangesNow({
    bool promptIfNecessary = false,
    bool restoreAfterBackup = false,
  }) async {
    syncPendingChangesNowCalls += 1;
    backupPrompts.add(promptIfNecessary);
    restoreAfterBackupRequests.add(restoreAfterBackup);
    await onSyncPending?.call();
  }

  @override
  Future<void> restoreNow({bool promptIfNecessary = false}) async {
    restoreNowCalls += 1;
    restorePrompts.add(promptIfNecessary);
  }

  @override
  Future<void> deleteCloudBackup({
    bool promptIfNecessary = false,
    Future<void> Function()? beforeDelete,
  }) async {
    deleteCloudBackupCalls += 1;
    if (failDeleteCloudBackup) {
      throw const GoogleDriveSyncException('Google Drive에 연결하지 못했습니다.');
    }
  }
}

class FakeNotification implements NotificationService {
  FakeNotification({
    this.failCancelEventReminder = false,
    this.failCancelMorningBriefing = false,
    this.failScheduleEventReminder = false,
    this.initializeCompleter,
  });

  final bool failScheduleEventReminder;

  final bool failCancelEventReminder;
  final bool failCancelMorningBriefing;
  final Completer<void>? initializeCompleter;
  var cancelMorningBriefingCalls = 0;
  var initializeCalls = 0;
  final scheduledEventIds = <String>[];
  final scheduledImmediateFlags = <bool>[];

  @override
  Future<void> cancelMorningBriefing() async {
    cancelMorningBriefingCalls += 1;
    if (failCancelMorningBriefing) {
      throw Exception('cancel morning briefing failed');
    }
  }

  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {
    if (failCancelEventReminder) {
      throw Exception('cancel event reminder failed');
    }
  }

  @override
  Future<void> initialize() async {
    initializeCalls += 1;
    await initializeCompleter?.future;
  }

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {
    if (failScheduleEventReminder) {
      throw Exception('schedule event reminder failed');
    }
    scheduledEventIds.add(event.id);
    scheduledImmediateFlags.add(allowImmediate);
  }

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {}

  @override
  Future<int> pendingNotificationCount() async => scheduledEventIds.length;

  @override
  Future<String> permissionSummary() async => '테스트 권한 · 예약 0개';
}

class RecordingAlarms extends UnsupportedAlarmService {
  final scheduled = <String>[];

  @override
  Future<void> scheduleEventAlarm(CalendarEvent event) async =>
      scheduled.add(event.id);
}

class FakeSync implements SyncService {
  FakeSync({this.startupCompletion, List<Object>? startErrors})
    : startErrors = startErrors ?? [];
  final Future<void>? startupCompletion;
  // Thrown by successive start calls before they succeed.
  final List<Object> startErrors;
  @override
  Future<void> queueSettingsBackup() async {}

  var startCalls = 0;

  @override
  Future<void> queueEventDelete(String eventId) async {}

  @override
  Future<void> queueEventUpsert(CalendarEvent event) async {}

  @override
  Future<void> start() async {
    startCalls += 1;
    await startupCompletion;
    if (startErrors.isNotEmpty) throw startErrors.removeAt(0);
  }
}

class FakeProductAnalytics implements ProductAnalytics {
  FakeProductAnalytics({bool consentPromptCompleted = true}) {
    _consentPromptCompleted.value = consentPromptCompleted;
  }

  final ValueNotifier<bool> _enabled = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _consentPromptCompleted = ValueNotifier<bool>(true);
  final records = <AnalyticsRecord>[];
  var deleteCalls = 0;
  var completeConsentPromptCalls = 0;

  @override
  bool get consentPromptCompleted => _consentPromptCompleted.value;

  @override
  ValueListenable<bool> get consentPromptCompletedListenable =>
      _consentPromptCompleted;

  @override
  bool get enabled => _enabled.value;

  @override
  ValueListenable<bool> get enabledListenable => _enabled;

  @override
  int get pendingEventCount => records.length;

  @override
  Future<void> completeConsentPrompt({required bool enabled}) async {
    completeConsentPromptCalls += 1;
    await setEnabled(enabled);
    _consentPromptCompleted.value = true;
  }

  @override
  Future<void> deletePendingData() async {
    deleteCalls += 1;
    records.clear();
  }

  @override
  void dispose() {
    _enabled.dispose();
    _consentPromptCompleted.dispose();
  }

  @override
  Future<void> flush() async {}

  @override
  Future<void> initialize() async {}

  @override
  Future<void> record(AnalyticsRecord record) async {
    if (enabled) records.add(record);
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    _enabled.value = enabled;
    if (!enabled) await deletePendingData();
  }
}

class FakeEventRepository implements EventRepository, CategoryEventStore {
  FakeEventRepository({
    List<CalendarEvent> events = const [],
    this.searchable = false,
  }) : storedEvents = events;

  /// When true, `search` returns the events whose title contains the query.
  final bool searchable;

  final List<CalendarEvent> storedEvents;
  var clearAllCalls = 0;
  var failCategoryUpdate = false;
  var searchFailures = 0;
  var searchCalls = 0;

  @override
  Future<List<CalendarEvent>> eventsInCategory(
    EventCategory category, {
    bool matchLegacyLabel = true,
  }) async => storedEvents
      .where((e) => e.deletedAt == null && e.category.id == category.id)
      .toList();

  @override
  Future<List<CalendarEvent>> deleteEventsInCategory(
    EventCategory category, {
    required Set<String> ids,
    required bool Function(CalendarEvent event) deletable,
    required DateTime deletedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    final deleted = [
      for (final event in await eventsInCategory(category))
        if (ids.contains(event.id) && deletable(event))
          event.copyWith(deletedAt: deletedAt, syncStatus: 'pending_delete'),
    ];
    beforeWrite?.call();
    await saveAllAtomically(deleted);
    return deleted;
  }

  @override
  Future<void> delete(String eventId, {void Function()? beforeWrite}) async {}

  @override
  Future<void> save(CalendarEvent event) async {}

  @override
  Future<void> saveAllAtomically(Iterable<CalendarEvent> events) async {}

  @override
  Future<List<CalendarEvent>> search(String query) async {
    searchCalls += 1;
    if (searchFailures > 0) {
      searchFailures -= 1;
      throw StateError('lookup failed');
    }
    return searchable
        ? storedEvents.where((event) => event.title.contains(query)).toList()
        : const [];
  }

  @override
  Future<CalendarEvent?> findById(String id) async => null;

  @override
  Future<List<CalendarEvent>> pendingSyncEvents() async => const [];

  @override
  Future<List<CalendarEvent>> allEventsForSync() async => storedEvents;

  @override
  Future<List<CalendarEvent>> updateCategoryReferences({
    required EventCategory previous,
    required EventCategory updated,
    required DateTime updatedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    if (failCategoryUpdate) throw StateError('event rows were not updated');
    final affected = <CalendarEvent>[];
    for (var index = 0; index < storedEvents.length; index++) {
      final event = storedEvents[index];
      if (event.deletedAt != null || event.category.id != previous.id) {
        continue;
      }
      final next = event.copyWith(
        category: updated,
        colorValue: updated.colorValue,
        updatedAt: updatedAt,
        syncStatus: 'pending',
        holiday: updated.id == EventCategory.holiday.id,
      );
      storedEvents[index] = next;
      affected.add(next);
    }
    return affected;
  }

  @override
  Future<List<CalendarEvent>> eventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) async {
    return storedEvents
        .where(
          (event) =>
              event.deletedAt == null &&
              event.startAt.isBefore(rangeEnd) &&
              event.endAt.isAfter(rangeStart),
        )
        .toList();
  }

  @override
  Future<void> markSynced(String eventId) async {}

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async => const [];

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    return Stream.value(const []);
  }

  @override
  Future<void> hardDelete(String eventId) async {}

  @override
  Future<void> clearAll() async {
    clearAllCalls += 1;
  }
}

class StreamingEventRepository extends FakeEventRepository {
  StreamingEventRepository(List<CalendarEvent> events) : super(events: events);

  @override
  Future<CalendarEvent?> findById(String id) async {
    for (final event in storedEvents) {
      if (event.id == id) return event;
    }
    return null;
  }

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    return Stream.value(
      storedEvents
          .where(
            (event) =>
                event.deletedAt == null &&
                event.startAt.isBefore(rangeEnd) &&
                event.endAt.isAfter(rangeStart),
          )
          .toList(),
    );
  }
}

class RecordingStreamingEventRepository extends StreamingEventRepository {
  RecordingStreamingEventRepository(super.events);

  final savedEvents = <CalendarEvent>[];

  @override
  Future<void> save(CalendarEvent event) async {
    savedEvents.add(event);
  }

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async {
    final mutations = <EventRestoreMutation>[];
    for (final incoming in remoteEvents) {
      final previous = storedEvents
          .where((event) => event.id == incoming.id)
          .firstOrNull;
      final current = resolve(previous, incoming);
      if (identical(previous, current)) continue;
      await save(current);
      mutations.add(EventRestoreMutation(previous: previous, current: current));
    }
    return mutations;
  }
}

/// Holds the drop's event save open without the app's follow-up effects.
class GatedSaveCommands extends EventCommandService {
  GatedSaveCommands(EventRepository repository, SettingsRepository settings)
    : super(
        repository: repository,
        settingsRepository: settings,
        notificationService: FakeNotification(),
        syncService: FakeSync(),
      );

  final gate = Completer<void>();
  final saved = <CalendarEvent>[];

  @override
  Future<void> save(
    CalendarEvent event, {
    bool preserveCategory = false,
    EventDraft? editDraft,
    CalendarEvent Function(CalendarEvent latest)? change,
  }) async {
    saved.add(event);
    await gate.future;
  }
}

class PendingSaveStreamingEventRepository
    extends RecordingStreamingEventRepository {
  PendingSaveStreamingEventRepository(super.events);

  final _saveCompleter = Completer<void>();

  @override
  Future<void> save(CalendarEvent event) async {
    savedEvents.add(event);
    await _saveCompleter.future;
  }

  void completeSave() {
    if (!_saveCompleter.isCompleted) {
      _saveCompleter.complete();
    }
  }
}

class MemorySecureStorage extends FlutterSecureStorage {
  MemorySecureStorage();

  final storedValues = <String, String>{};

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
    if (value == null) {
      storedValues.remove(key);
    } else {
      storedValues[key] = value;
    }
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
  }) async => storedValues[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    storedValues.remove(key);
  }
}

class FailingPinStorage extends MemorySecureStorage {
  FailingPinStorage();
  bool failRead = false;
  bool failWrite = false;
  Completer<String?>? pendingRead;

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
    if (failWrite && key == 'appLockPinLength') {
      throw StateError('storage write failed');
    }
    if (value == null) {
      storedValues.remove(key);
    } else {
      storedValues[key] = value;
    }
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
    if (key == 'appLockPinHash') {
      if (failRead) throw StateError('storage read failed');
      if (pendingRead != null) return pendingRead!.future;
    }
    return storedValues[key];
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
  }) async {
    storedValues.remove(key);
  }
}

class RecordingAnalytics extends NoopProductAnalytics {
  RecordingAnalytics(this.records);
  final List<AnalyticsRecord> records;
  @override
  Future<void> record(AnalyticsRecord record) async => records.add(record);
}

class NoAppFolder extends PathProviderPlatform {
  @override
  Future<String?> getApplicationSupportPath() => throw MissingPluginException();
}
