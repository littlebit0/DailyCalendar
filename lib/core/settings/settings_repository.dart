import 'dart:convert';

import '../../features/imogi/data/imogi_store.dart';
import '../../features/timetable/data/timetable_store.dart';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../auth/account_removal.dart';
import '../auth/apple_account.dart';
import '../auth/daily_account.dart';
import '../auth/google_account.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/data/event_template_store.dart';
import '../../features/events/domain/event_category.dart';
import '../weather/weather_store.dart';
import '../widgets/lock_screen_wallpaper_service.dart';
import 'app_settings.dart';
import '../../features/onboarding/feature_announcements.dart';
import '../notifications/briefing_inbox.dart';
import '../notifications/schedule_digest.dart';
import '../academic/academic_store.dart';
import '../academic/academic_profile.dart';
import '../../features/events/domain/frequent_places.dart';
import '../sync/settings_sync_document.dart';
import '../sync/sync_version.dart';

class SettingsRepository {
  SettingsRepository({
    required SharedPreferences preferences,
    FlutterSecureStorage? secureStorage,
    DateTime Function()? now,
    this.digestAvailable = ScheduleDigestService.configuredEndpoint != '',
  }) : _preferences = preferences,
       _secureStorage = secureStorage ?? const FlutterSecureStorage(),
       _now = now ?? DateTime.now;

  /// Whether this build has a digest server. Without one the evening briefing
  /// and the AI text do not exist.
  final bool digestAvailable;

  static const _digestStateKey = 'scheduleDigest.v1';

  /// Sentences received from the digest server and today's number of calls.
  String? get digestState => _preferences.getString(_digestStateKey);

  Future<void> saveDigestState(String value) =>
      _preferences.setString(_digestStateKey, value);

  static const _premiumStateKey = 'premiumEntitlements.v1';

  /// The last answer of the billing server for each Google account.
  String? get premiumState => _preferences.getString(_premiumStateKey);

  Future<void> savePremiumState(String value) =>
      _preferences.setString(_premiumStateKey, value);

  static const _premiumClaimsKey = 'premiumClaims.v1';

  /// Which Daily account may link a purchase the server has not recorded yet.
  /// Holds no address. [resetAll] keeps it: a logout must not hand the purchase
  /// to the next account. A withdrawal removes it.
  String? get premiumClaims => _preferences.getString(_premiumClaimsKey);

  Future<void> savePremiumClaims(String? value) => value == null
      ? _preferences.remove(_premiumClaimsKey)
      : _preferences.setString(_premiumClaimsKey, value);

  /// Read by `DailyWallpaperStore` in Swift under `flutter.`.
  static const _wallpaperPaidUntilKey = 'wallpaperPaidUntil';

  /// Until when the iOS wallpaper may be updated; null is without a limit.
  Future<void> saveWallpaperPaidUntil(DateTime? until) async {
    final value = until?.millisecondsSinceEpoch;
    if (_preferences.getInt(_wallpaperPaidUntilKey) == value) return;
    await (value == null
        ? _preferences.remove(_wallpaperPaidUntilKey)
        : _preferences.setInt(_wallpaperPaidUntilKey, value));
  }

  static const _notificationCleanupKey = 'notificationCleanup.v1';
  static const _appliedWidgetActionsKey = 'widgetAppliedActionTokens.v1';
  static const _appliedWidgetActionsLimit = 200;

  /// Widget action tokens already applied to the database. A token that is
  /// delivered again (its acknowledgement could not be saved) must not
  /// overwrite a newer choice the user made in the app.
  Set<String> appliedWidgetActionTokens() =>
      (_preferences.getStringList(_appliedWidgetActionsKey) ?? const <String>[])
          .toSet();

  Future<void> rememberAppliedWidgetActionTokens(
    Iterable<String> tokens,
  ) async {
    final merged = <String>[
      ...(_preferences.getStringList(_appliedWidgetActionsKey) ??
          const <String>[]),
      ...tokens,
    ];
    final trimmed = merged.length > _appliedWidgetActionsLimit
        ? merged.sublist(merged.length - _appliedWidgetActionsLimit)
        : merged;
    await _preferences.setStringList(_appliedWidgetActionsKey, trimmed);
  }

  String? get notificationCleanupJournal =>
      _preferences.getString(_notificationCleanupKey);

  Future<void> saveNotificationCleanupJournal(String? value) async {
    final success = value == null
        ? await _preferences.remove(_notificationCleanupKey)
        : await _preferences.setString(_notificationCleanupKey, value);
    await _preferences.reload();
    if (!success || _preferences.getString(_notificationCleanupKey) != value) {
      throw StateError('알림 정리 기록을 저장하지 못했습니다. 다시 시도해 주세요.');
    }
  }

  static const _accountRemovalKey = 'accountRemoval.v1';

  /// The withdrawal, logout or unlinking that has started and not finished.
  /// It survives [resetAll] so one that is cut off there is still known.
  AccountRemoval? get accountRemoval =>
      AccountRemoval.decode(_preferences.getString(_accountRemovalKey));

  Future<void> saveAccountRemoval(AccountRemoval? removal) async {
    final value = removal?.encode();
    final success = value == null
        ? await _preferences.remove(_accountRemovalKey)
        : await _preferences.setString(_accountRemovalKey, value);
    await _preferences.reload();
    if (!success || _preferences.getString(_accountRemovalKey) != value) {
      throw StateError('계정 처리 기록을 저장하지 못했어요. 다시 시도해 주세요.');
    }
  }

  static const _deviceSecretCleanupPendingKey = 'deviceSecretCleanupPending.v1';

  /// Set while a logout or reset could not yet delete the saved school logins
  /// or the Siri activity log. It survives [resetAll] so the next app start
  /// can try again.
  bool get deviceSecretCleanupPending =>
      _preferences.getBool(_deviceSecretCleanupPendingKey) ?? false;

  Future<void> setDeviceSecretCleanupPending(bool pending) => _persist(
    pending
        ? _preferences.setBool(_deviceSecretCleanupPendingKey, true)
        : _preferences.remove(_deviceSecretCleanupPendingKey),
  );

  static const _notificationIdsKey = 'notificationIds.v2';
  static final _notificationIdTails = Expando<Future<void>>();

  /// Tables decoded from [_preferences], shared by every repository over the
  /// same store. Reminder scheduling looks them up many times per event, so
  /// each is parsed again only when its stored text changed.
  static final _decodedTables = Expando<Map<String, (String, Object)>>();

  /// How often a notification table was parsed; tests measure work with it.
  @visibleForTesting
  static int debugNotificationTableDecodes = 0;

  T _decodedTable<T extends Object>(
    String key,
    T empty,
    T Function(String raw) decode,
  ) {
    final raw = _preferences.getString(key);
    if (raw == null) return empty;
    final tables = _decodedTables[_preferences] ??= {};
    if (tables[key] case (final known, final T table) when known == raw) {
      // A reload replaces the string object; keep it so the next lookup
      // compares by identity again.
      if (!identical(known, raw)) tables[key] = (raw, table);
      return table;
    }
    debugNotificationTableDecodes++;
    final table = decode(raw);
    tables[key] = (raw, table);
    return table;
  }

  static final _retiredLegacyIds =
      Expando<Map<bool, ({dynamic raw, Set<int> ids})>>();

  Set<int> retiredLegacyNotificationIds({required bool delivered}) {
    final key = 'notificationLegacyRetired.v2.$delivered';
    // getStringList copies the list on every call; compare the stored object.
    final raw = _preferences.get(key);
    final cache = _retiredLegacyIds[_preferences] ??= {};
    final known = cache[delivered];
    if (known != null) {
      if (identical(known.raw, raw)) return known.ids;
      if (raw is List && known.raw is List && listEquals(known.raw, raw)) {
        cache[delivered] = (raw: raw, ids: known.ids);
        return known.ids;
      }
    }
    debugNotificationTableDecodes++;
    final ids = Set<int>.unmodifiable(
      (_preferences.getStringList(key) ?? const []).map(int.parse),
    );
    cache[delivered] = (raw: raw, ids: ids);
    return ids;
  }

  Future<void> retireLegacyNotificationIds(
    Set<int> ids, {
    required bool delivered,
  }) {
    final prior = _notificationIdTails[_preferences] ?? Future<void>.value();
    final operation = prior.then((_) async {
      final all = {
        ...retiredLegacyNotificationIds(delivered: delivered),
        ...ids,
      };
      final key = 'notificationLegacyRetired.v2.$delivered';
      final encoded = all.map((id) => '$id').toList();
      final success = await _preferences.setStringList(key, encoded);
      await _preferences.reload();
      if (!success || !listEquals(_preferences.getStringList(key), encoded)) {
        throw StateError('기존 알림 전환 기록을 저장하지 못했습니다.');
      }
      (_retiredLegacyIds[_preferences] ??= {})[delivered] = (
        raw: _preferences.get(key),
        ids: all,
      );
    });
    _notificationIdTails[_preferences] = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  _NotificationIds _notificationIds() => _decodedTable(
    _notificationIdsKey,
    const _NotificationIds({}, {}),
    _NotificationIds.decode,
  );

  int? existingNotificationId(String key) => _notificationIds().all[key];

  /// Allocated notification ids whose logical key starts with [prefix].
  Map<String, int> notificationIdsWithPrefix(String prefix) {
    final ids = _notificationIds();
    final group = _NotificationIds.groupOf(prefix);
    final candidates = group == null ? ids.all : ids.groups[group] ?? const {};
    return {
      for (final entry in candidates.entries)
        if (entry.key.startsWith(prefix)) entry.key: entry.value,
    };
  }

  static const _notificationTargetsKey = 'notificationTargets.v1';

  /// Scheduled notification id -> `[occurrence key, fire time ms]`. Widgets
  /// cancel a completed occurrence's pending reminders with it (#1266). A third
  /// value, when present, is how long the entry is kept once it has fired: until
  /// then [notificationFired] still knows about it, under a key of its own when
  /// the id was given to a later occurrence.
  Map<String, List<Object?>> _notificationTargets() => _decodedTable(
    _notificationTargetsKey,
    const {},
    _decodeNotificationTargets,
  );

  static Map<String, List<Object?>> _decodeNotificationTargets(String raw) {
    try {
      return {
        for (final entry in (jsonDecode(raw) as Map).entries)
          if (entry.value is List &&
              const [2, 3].contains((entry.value as List).length) &&
              (entry.value as List)[0] is String &&
              (entry.value as List)[1] is int)
            '${entry.key}': List<Object?>.from(entry.value as List),
      };
    } on Object {
      return {};
    }
  }

  /// Upcoming pending reminders grouped by occurrence key (an event id, or
  /// `eventId@start` for a repeating occurrence): `[[id, fireAtMs], ...]`.
  Map<String, List<List<int>>> pendingNotificationTargets(DateTime now) {
    final result = <String, List<List<int>>>{};
    for (final entry in _notificationTargets().entries) {
      final id = int.tryParse(entry.key);
      final at = entry.value[1] as int;
      if (id == null || at <= now.millisecondsSinceEpoch) continue;
      result.putIfAbsent(entry.value[0] as String, () => []).add([id, at]);
    }
    return result;
  }

  /// Whether a reminder of [target] scheduled for [at] has already fired.
  /// Known until the time passed as `keepUntil` when it was recorded.
  bool notificationFired(String target, DateTime at) {
    final fireAt = at.millisecondsSinceEpoch;
    return fireAt <= _now().millisecondsSinceEpoch &&
        _notificationTargets().values.any(
          (entry) => entry[0] == target && entry[1] == fireAt,
        );
  }

  /// Which of [ids] are recorded with a time that has passed.
  Set<int> passedNotificationIds(Iterable<int> ids) {
    final targets = _notificationTargets();
    final now = _now().millisecondsSinceEpoch;
    return {
      for (final id in ids)
        if (targets['$id'] case [_, final int at, ...] when at <= now) id,
    };
  }

  /// Records which occurrence notification [id] is scheduled for. Writes
  /// only on change and drops entries whose time has passed.
  Future<void> recordNotificationTarget(
    int id,
    String target,
    DateTime at, {
    DateTime? keepUntil,
  }) => _changeNotificationTargets((targets, now) {
    final value = <Object?>[
      target,
      at.millisecondsSinceEpoch,
      ?keepUntil?.millisecondsSinceEpoch,
    ];
    final previous = targets['$id'];
    if (previous != null && listEquals(previous, value)) return null;
    return {
      for (final MapEntry(:key, value: entry) in targets.entries)
        if ((entry.last as int) >= now)
          if (key != '$id')
            key: entry
          else if ((entry[1] as int) <= now)
            '${entry[0]}|${entry[1]}': entry,
      '$id': value,
    };
  });

  /// Drops the records of reminders cancelled before they fired.
  Future<void> forgetNotificationTargets(Set<int> ids) =>
      _changeNotificationTargets((targets, _) {
        final keys = {for (final id in ids) '$id'};
        if (!targets.keys.any(keys.contains)) return null;
        return {
          for (final MapEntry(:key, :value) in targets.entries)
            if (!keys.contains(key)) key: value,
        };
      });

  /// [change] returns the new table, or null to leave it as it is.
  Future<void> _changeNotificationTargets(
    Map<String, List<Object?>>? Function(
      Map<String, List<Object?>> targets,
      int now,
    )
    change,
  ) {
    final prior = _notificationIdTails[_preferences] ?? Future<void>.value();
    final operation = prior.then((_) async {
      final updated = change(
        _notificationTargets(),
        _now().millisecondsSinceEpoch,
      );
      if (updated == null) return;
      // Best effort: a missed record only means the app, not the widget,
      // cancels that reminder.
      final encoded = jsonEncode(updated);
      await _preferences.setString(_notificationTargetsKey, encoded);
      (_decodedTables[_preferences] ??= {})[_notificationTargetsKey] = (
        encoded,
        updated,
      );
    });
    _notificationIdTails[_preferences] = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<int> notificationId(String key) {
    final prior = _notificationIdTails[_preferences] ?? Future<void>.value();
    final operation = prior.then((_) async {
      final known = _notificationIds().all;
      if (known[key] case final id?) return id;
      // Old hashes are nonnegative. The negative range isolates migration and
      // all new logical keys share this one durable allocation table.
      final next = known.values.fold<int>(0, (a, b) => a < b ? a : b) - 1;
      if (next < -2147483647) throw StateError('알림 식별 공간이 부족합니다.');
      final ids = _notificationIds().adding(key, next);
      final encoded = jsonEncode(ids.all);
      final success = await _preferences.setString(
        _notificationIdsKey,
        encoded,
      );
      await _preferences.reload();
      if (!success || _preferences.getString(_notificationIdsKey) != encoded) {
        throw StateError('알림 식별 기록을 저장하지 못했습니다.');
      }
      (_decodedTables[_preferences] ??= {})[_notificationIdsKey] = (
        encoded,
        ids,
      );
      return next;
    });
    _notificationIdTails[_preferences] = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  static const _eventFollowUpKey = 'eventFollowUps.v1';
  Future<void> _eventFollowUpTail = Future<void>.value();

  Map<String, dynamic> pendingEventFollowUps() {
    final raw = _preferences.getString(_eventFollowUpKey);
    return raw == null ? {} : Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> _changeEventFollowUps(
    void Function(Map<String, dynamic>) change,
  ) {
    final operation = _eventFollowUpTail.then((_) async {
      final entries = pendingEventFollowUps();
      change(entries);
      final encoded = jsonEncode(entries);
      final success = await _preferences.setString(_eventFollowUpKey, encoded);
      await _preferences.reload();
      if (!success || _preferences.getString(_eventFollowUpKey) != encoded) {
        throw StateError('일정 후속 처리 기록을 저장하지 못했습니다.');
      }
    });
    _eventFollowUpTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> stageEventFollowUp(
    String id,
    String token,
    List<int> reminders,
  ) => _changeEventFollowUps((entries) {
    final old = entries[id];
    final previous = old is Map
        ? (old['reminders'] as List? ?? const [])
        : const [];
    entries[id] = {
      'token': token,
      'stages': ['notification', 'alarm', 'sync', 'briefing', 'widgets'],
      'reminders': <int>{...previous.whereType<int>(), ...reminders}.toList(),
    };
  });

  /// Records that the reminders and alarm of event [id] could not be rebuilt,
  /// keeping whatever an earlier save of it still has to finish.
  ///
  /// The event itself did not change, so `reconcileAlarm` makes the retry keep
  /// a ringing or snoozed alarm, unless a save still has to replace it.
  Future<void> stageEventScheduleRetry(String id, List<int> reminders) =>
      _changeEventFollowUps((entries) {
        final old = entries[id];
        List<T> previous<T>(String key) => old is Map
            ? (old[key] as List? ?? const []).whereType<T>().toList()
            : <T>[];
        final alarmOfSavePending =
            previous<String>('stages').contains('alarm') &&
            old['reconcileAlarm'] != true;
        entries[id] = {
          'token': const Uuid().v4(),
          'reconcileAlarm': !alarmOfSavePending,
          'stages': <String>{
            ...previous<String>('stages'),
            'notification',
            'alarm',
          }.toList(),
          'reminders': <int>{
            ...previous<int>('reminders'),
            ...reminders,
          }.toList(),
        };
      });

  /// Marks [stage] done for every event id in [tokens], with one write. A
  /// record staged again since then has another token and keeps its stages.
  Future<void> completeEventFollowUpStages(
    Map<String, String> tokens,
    String stage,
  ) => _changeEventFollowUps((entries) {
    for (final MapEntry(key: id, value: token) in tokens.entries) {
      if (entries[id] is Map && entries[id]['token'] == token) {
        final stages = List<String>.from(entries[id]['stages'] as List);
        stages.remove(stage);
        entries[id]['stages'] = stages;
      }
    }
  });

  /// Drops the finished records of [tokens] (event id -> token).
  Future<void> acknowledgeEventFollowUps(Map<String, String> tokens) =>
      _changeEventFollowUps((entries) {
        for (final MapEntry(key: id, value: token) in tokens.entries) {
          if (entries[id] is Map && entries[id]['token'] == token) {
            entries.remove(id);
          }
        }
      });

  final SharedPreferences _preferences;
  late final announcements = FeatureAnnouncementStore(_preferences);
  late final frequentPlaces = FrequentPlaces(_preferences);
  late final weatherStore = WeatherStore(_preferences);
  late final academicStore = AcademicStore(_preferences);
  late final timetableStore = TimetableStore(_preferences, now: _now);
  late final imogiStore = ImogiStore(_preferences, now: _now);

  /// Briefings that arrived on this device. Used only with [digestAvailable].
  late final briefingInbox = BriefingInbox(
    _preferences,
    readOwner: () => dailyAccount()?.googleAccount?.email,
    now: _now,
  );
  late final eventTemplates = EventTemplateStore(
    _preferences,
    readOwner: () => dailyAccount()?.googleAccount?.email,
    deviceId: deviceId,
    now: _now,
  );
  final FlutterSecureStorage _secureStorage;
  final DateTime Function() _now;
  Future<void> _settingsMutationTail = Future<void>.value();
  var _settingsMutationGeneration = 0;

  int get settingsMutationGeneration => _settingsMutationGeneration;

  String _lmsSuccessKey(String ownerId, String schoolId, String lmsUserId) {
    final identity = jsonEncode([
      ownerId.trim().toLowerCase(),
      schoolId,
      lmsUserId,
    ]);
    return 'daily.lms.lastSuccess.v1.${sha256.convert(utf8.encode(identity))}';
  }

  /// Local check time only; credentials and Drive-synced events do not contain it.
  DateTime? lmsLastSuccess({
    required String ownerId,
    required String schoolId,
    required String lmsUserId,
  }) {
    final owner = ownerId.trim().toLowerCase();
    if (owner.isEmpty ||
        schoolId.isEmpty ||
        lmsUserId.isEmpty ||
        dailyAccount()?.googleAccount?.email.trim().toLowerCase() != owner) {
      return null;
    }
    final raw = _preferences.get(_lmsSuccessKey(owner, schoolId, lmsUserId));
    return raw is String ? DateTime.tryParse(raw)?.toUtc() : null;
  }

  Future<void> saveLmsLastSuccess(
    DateTime checkedAt, {
    required String ownerId,
    required String schoolId,
    required String lmsUserId,
    void Function()? validateSession,
  }) {
    final owner = ownerId.trim().toLowerCase();
    final generation = _settingsMutationGeneration;
    void validate() {
      validateSession?.call();
      if (owner.isEmpty ||
          schoolId.isEmpty ||
          lmsUserId.isEmpty ||
          generation != _settingsMutationGeneration ||
          dailyAccount()?.googleAccount?.email.trim().toLowerCase() != owner) {
        throw StateError('LMS check belongs to a different account');
      }
    }

    return _enqueueSettingsMutation(() async {
      validate();
      final key = _lmsSuccessKey(owner, schoolId, lmsUserId);
      final previous = _preferences.getString(key);
      try {
        if (!await _preferences.setString(
          key,
          checkedAt.toUtc().toIso8601String(),
        )) {
          throw StateError('LMS check time write failed');
        }
        validate();
      } catch (_) {
        try {
          if (previous == null) {
            await _preferences.remove(key);
          } else {
            await _preferences.setString(key, previous);
          }
        } catch (_) {
          // Preserve the original failure after best-effort rollback.
        }
        rethrow;
      }
    });
  }

  String _lmsLearningCheckedKey(
    String ownerId,
    String schoolId,
    String lmsUserId,
  ) {
    final identity = jsonEncode([
      ownerId.trim().toLowerCase(),
      schoolId,
      lmsUserId,
    ]);
    return 'daily.lms.learningChecked.v1.${sha256.convert(utf8.encode(identity))}';
  }

  /// When each lecture's learning values were last confirmed by the school
  /// (event id -> UTC time), kept on this device only. A lecture the school did
  /// not report on a later sync keeps its older time, so the app can say which
  /// values may be stale instead of stamping them with the whole sync's time.
  Map<String, DateTime> lmsLearningCheckedAt({
    required String ownerId,
    required String schoolId,
    required String lmsUserId,
  }) {
    final raw = _preferences.get(
      _lmsLearningCheckedKey(ownerId, schoolId, lmsUserId),
    );
    if (raw is! String) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String && entry.value is int)
            entry.key as String: DateTime.fromMillisecondsSinceEpoch(
              entry.value as int,
              isUtc: true,
            ),
      };
    } on FormatException {
      return const {};
    }
  }

  Future<void> saveLmsLearningCheckedAt(
    Map<String, DateTime> checkedAt, {
    required String ownerId,
    required String schoolId,
    required String lmsUserId,
  }) async {
    final key = _lmsLearningCheckedKey(ownerId, schoolId, lmsUserId);
    if (checkedAt.isEmpty) {
      await _preferences.remove(key);
      return;
    }
    await _preferences.setString(
      key,
      jsonEncode({
        for (final entry in checkedAt.entries)
          entry.key: entry.value.toUtc().millisecondsSinceEpoch,
      }),
    );
  }

  String _lmsResumeCursorKey(
    String ownerId,
    String schoolId,
    String lmsUserId,
  ) {
    final identity = jsonEncode([
      ownerId.trim().toLowerCase(),
      schoolId,
      lmsUserId,
    ]);
    return 'daily.lms.resumeCursor.v1.${sha256.convert(utf8.encode(identity))}';
  }

  /// Where the next LMS sync resumes optional reads its deadline skipped
  /// (#892), kept on this device only.
  String? lmsSyncResumeCursor({
    required String ownerId,
    required String schoolId,
    required String lmsUserId,
  }) {
    final raw = _preferences.get(
      _lmsResumeCursorKey(ownerId, schoolId, lmsUserId),
    );
    return raw is String ? raw : null;
  }

  Future<void> saveLmsSyncResumeCursor(
    String? cursor, {
    required String ownerId,
    required String schoolId,
    required String lmsUserId,
  }) async {
    final key = _lmsResumeCursorKey(ownerId, schoolId, lmsUserId);
    if (cursor == null) {
      await _preferences.remove(key);
    } else {
      await _preferences.setString(key, cursor);
    }
  }

  static const _defaultReminderKey = 'defaultReminderMinutes';
  static const _defaultReminderListKey = 'defaultReminderMinutesList';
  static const _allDayReminderHourKey = 'allDayReminderHour';
  static const _allDayReminderMinuteKey = 'allDayReminderMinute';
  static const _briefingHourKey = 'morningBriefingHour';
  static const _briefingMinuteKey = 'morningBriefingMinute';
  static const _briefingEnabledKey = 'morningBriefingEnabled';
  static const _eveningBriefingHourKey = 'eveningBriefingHour';
  static const _eveningBriefingMinuteKey = 'eveningBriefingMinute';
  static const _eveningBriefingEnabledKey = 'eveningBriefingEnabled';
  static const _aiDigestEnabledKey = 'aiDigestEnabled';
  static const _weekStartsOnMondayKey = 'weekStartsOnMonday';
  static const _showLunarDatesKey = 'showLunarDates';
  static const _showAdjacentMonthDatesKey = 'showAdjacentMonthDates';
  static const _onboardingCompletedKey = 'onboardingCompleted';
  static const _aiEnabledKey = 'aiEnabled';
  static const _aiComplexOnlyKey = 'aiOnlyForComplexInput';
  static const _blockSensitiveAiKey = 'blockSensitiveAi';
  static const _categoriesKey = 'eventCategories';
  static const _dDayReminderOffsetsKey = 'dDayReminderOffsets';
  static const _lmsDueReminderKey = 'lmsDueReminder';
  static const _appTextSizeKey = 'appTextSize';
  static const _legacyCalendarEventTextSizeKey = 'calendarEventTextSize';
  static const _legacyCalendarDensityKey = 'calendarDensity';
  static const _appStartViewKey = 'appStartView';
  static const _defaultCalendarViewKey = 'defaultCalendarView';
  static const _weekDayLayoutModeKey = 'weekDayLayoutMode';
  static const _calendarEventTitleAlignmentKey = 'calendarEventTitleAlignment';
  static const _calendarEventSortPriorityKey = 'calendarEventSortPriority';
  static const _calendarManualEventOrdersKey = 'calendarManualEventOrders';
  static const _splitParentsKey = 'daily.friends.splitParents.v1';
  static const _hiddenCategoryIdsKey = 'hiddenCategoryIds';
  static const _calendarShowHolidaysKey = 'calendarShowHolidays';
  static const _calendarHolidayBackgroundEnabledKey =
      'calendarHolidayBackgroundEnabled';
  static const _calendarDdayOnlyKey = 'calendarDdayOnly';
  // Removed app-wide setting (#696); read only to seed the per-event value
  // when the event database upgrades (#791).
  static const _calendarShowOvernightEventsOnFollowingDaysKey =
      'calendarShowOvernightEventsOnFollowingDays';
  static const _appLockConfigurationKey = 'appLockConfiguration.v1';
  static const _appLockEnabledKey = 'appLockEnabled';
  static const _appLockBiometricsEnabledKey = 'appLockBiometricsEnabled';
  static const _appLockMethodKey = 'appLockMethod';
  static const _widgetHideTitlesKey = 'widgetHideTitles';
  static const _use24HourTimeKey = 'use24HourTime';
  static const _themeModeKey = 'themeMode';
  static const _designKey = 'dailyDesign';
  static const _calendarTopScreenKey = 'calendarTopScreen';
  static const _monthNavigationModeKey = 'monthNavigationMode';
  static const _languageKey = 'language';
  static const _academicProfileKey = 'academicProfile.v1';
  static const _academicProfileOwnerKey = 'academicProfile.owner.v1';
  static const _academicProfileAccountsKey = 'academicProfile.accounts.v1';
  static const _settingsSyncPendingKey = 'settingsSyncPending';
  static const _settingsSyncRevisionKey = 'settingsSyncRevision';
  static const _settingsSyncDocumentKey = 'settingsSyncDocument.v1';
  static const _settingsChangeInProgressKey = 'settingsChangeInProgress.v1';
  static const _driveChangeTokenKey = 'driveChangePageToken';
  static const _driveChangeAccountKey = 'driveChangeAccount';
  static const _driveDocumentsBootstrappedKey = 'driveDocumentsBootstrapped';
  static const _deviceIdKey = 'deviceId';
  static const _appleUserIdentifierKey = 'appleUserIdentifier';
  static const _appleEmailKey = 'appleEmail';
  static const _appleGivenNameKey = 'appleGivenName';
  static const _appleFamilyNameKey = 'appleFamilyName';
  static const _dailyAccountKey = 'dailyAccount';
  static const _geminiKey = 'geminiApiKey';
  static const _geminiKeyDeletedKey = 'geminiApiKeyDeleted';
  static const _appLockPinHashKey = 'appLockPinHash';
  static const _appLockPinLengthKey = 'appLockPinLength';

  AppSettings load() {
    final lock = _loadLockConfiguration();
    return AppSettings(
      academicProfile: _loadAcademicProfile(),
      defaultReminderMinutesList: _loadDefaultReminderMinutes(),
      allDayReminderHour: _preferences.getInt(_allDayReminderHourKey) ?? 9,
      allDayReminderMinute: _preferences.getInt(_allDayReminderMinuteKey) ?? 0,
      morningBriefingHour: _preferences.getInt(_briefingHourKey) ?? 8,
      morningBriefingMinute: _preferences.getInt(_briefingMinuteKey) ?? 0,
      morningBriefingEnabled: _preferences.getBool(_briefingEnabledKey) ?? true,
      eveningBriefingHour: _preferences.getInt(_eveningBriefingHourKey) ?? 21,
      eveningBriefingMinute:
          _preferences.getInt(_eveningBriefingMinuteKey) ?? 0,
      eveningBriefingEnabled:
          digestAvailable &&
          (_preferences.getBool(_eveningBriefingEnabledKey) ?? false),
      aiDigestEnabled:
          digestAvailable &&
          (_preferences.getBool(_aiDigestEnabledKey) ?? false),
      weekStartsOnMonday: _preferences.getBool(_weekStartsOnMondayKey) ?? false,
      showLunarDates: _preferences.getBool(_showLunarDatesKey) ?? true,
      showAdjacentMonthDates:
          _preferences.getBool(_showAdjacentMonthDatesKey) ?? true,
      onboardingCompleted:
          _preferences.getBool(_onboardingCompletedKey) ?? false,
      aiEnabled: _preferences.getBool(_aiEnabledKey) ?? false,
      aiOnlyForComplexInput: _preferences.getBool(_aiComplexOnlyKey) ?? true,
      blockSensitiveAi: _preferences.getBool(_blockSensitiveAiKey) ?? true,
      categories: _loadCategories(),
      dDayReminderOffsets: _loadDdayOffsets(),
      lmsDueReminder: _loadLmsDueReminder(),
      appTextSize: AppTextSize.fromName(
        _preferences.getString(_appTextSizeKey) ??
            _preferences.getString(_legacyCalendarEventTextSizeKey),
      ),
      appStartView: AppStartView.fromName(
        _preferences.getString(_appStartViewKey),
      ),
      defaultCalendarView: CalendarViewMode.fromName(
        _preferences.getString(_defaultCalendarViewKey),
      ),
      weekDayLayoutMode: WeekDayLayoutMode.fromName(
        _preferences.getString(_weekDayLayoutModeKey),
      ),
      calendarEventTitleAlignment: CalendarEventTitleAlignment.fromName(
        _preferences.getString(_calendarEventTitleAlignmentKey),
      ),
      calendarEventSortPriority: CalendarEventSortPriority.fromName(
        _preferences.getString(_calendarEventSortPriorityKey),
      ),
      calendarManualEventOrders: _loadCalendarManualEventOrders(),
      hiddenCategoryIds: _loadStringList(_hiddenCategoryIdsKey),
      calendarShowHolidays:
          _preferences.getBool(_calendarShowHolidaysKey) ?? true,
      calendarHolidayBackgroundEnabled:
          _preferences.getBool(_calendarHolidayBackgroundEnabledKey) ?? true,
      calendarDdayOnly: _preferences.getBool(_calendarDdayOnlyKey) ?? false,
      appLockEnabled: lock.enabled,
      appLockBiometricsEnabled: lock.biometrics,
      appLockMethod: lock.method,
      widgetHideTitles: _preferences.getBool(_widgetHideTitlesKey) ?? false,
      use24HourTime: _preferences.getBool(_use24HourTimeKey) ?? true,
      themeMode: AppThemeMode.fromName(_preferences.getString(_themeModeKey)),
      design: DailyDesign.fromName(_preferences.getString(_designKey)),
      calendarTopScreen: CalendarTopScreen.fromName(
        _preferences.getString(_calendarTopScreenKey),
      ),
      monthNavigationMode: MonthNavigationMode.fromName(
        _preferences.getString(_monthNavigationModeKey),
      ),
      language: AppLanguage.fromName(_preferences.getString(_languageKey)),
    );
  }

  /// A stored value this version cannot read (newer `schoolKind`, damaged
  /// JSON) must not block startup. The raw value stays stored for a version
  /// that can read it; it is replaced only when the user saves a profile.
  AcademicProfile? _loadAcademicProfile() {
    try {
      final raw = _preferences.get(_academicProfileKey);
      if (raw is! String) return null;
      return AcademicProfile.fromJson(
        Map<String, Object?>.from(jsonDecode(raw) as Map),
      );
    } on Object {
      return null;
    }
  }

  ({bool enabled, bool biometrics, AppLockMethod method})
  _loadLockConfiguration() {
    final encoded = _preferences.getString(_appLockConfigurationKey);
    if (encoded != null) {
      try {
        final value = jsonDecode(encoded) as Map<String, dynamic>;
        final method = AppLockMethod.values.byName(value['method'] as String);
        return (
          enabled: value['enabled'] as bool,
          biometrics: value['biometrics'] as bool,
          method: method,
        );
      } on Object {
        // Corrupt local lock configuration must not silently disable protection.
        return (enabled: true, biometrics: false, method: AppLockMethod.appPin);
      }
    }
    final biometrics =
        _preferences.getBool(_appLockBiometricsEnabledKey) ?? false;
    return (
      enabled: _preferences.getBool(_appLockEnabledKey) ?? false,
      biometrics: biometrics,
      method: AppLockMethod.fromName(
        _preferences.getString(_appLockMethodKey),
        legacyBiometricsEnabled: biometrics,
      ),
    );
  }

  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) {
    return _enqueueSettingsMutation(
      () => _saveSettings(
        settings,
        markSyncPending: markSyncPending,
        changedFrom: changedFrom,
      ),
    );
  }

  /// Applies [update] to the latest stored settings inside the settings queue.
  /// A caller that waited (dialog, drag, save) with an older snapshot uses this
  /// so values merged or imported meanwhile are not written back as removed.
  Future<void> updateLatest(AppSettings Function(AppSettings latest) update) =>
      _enqueueSettingsMutation(() async {
        final latest = load();
        await _saveSettings(
          update(latest),
          markSyncPending: true,
          changedFrom: latest,
        );
      });

  /// Adds [category] to the latest list inside the settings queue unless its
  /// id already exists, so a concurrent category edit is never overwritten by
  /// an older snapshot. Completes with the stored category.
  Future<EventCategory> ensureCategory(EventCategory category) async {
    EventCategory? stored;
    await _enqueueSettingsMutation(() async {
      final latest = load();
      stored = latest.categories.where((c) => c.id == category.id).firstOrNull;
      if (stored != null) return;
      await _saveSettings(
        latest.copyWith(categories: [...latest.categories, category]),
        markSyncPending: true,
        changedFrom: latest,
      );
      stored = category;
    });
    return stored!;
  }

  /// Replaces one category in the latest list inside the settings queue, so
  /// concurrent edits to other categories are kept. Completes with the
  /// replaced and new values, or null when [id] is missing.
  Future<({EventCategory previous, EventCategory updated})?> updateCategory(
    String id,
    EventCategory Function(EventCategory current) update, {
    bool Function()? isCurrent,
  }) async {
    ({EventCategory previous, EventCategory updated})? change;
    await _enqueueSettingsMutation(() async {
      // Checked in the queue, after any account switch queued before it.
      if (isCurrent != null && !isCurrent()) {
        throw StateError('Category update cancelled');
      }
      final latest = load();
      final current = latest.categories.where((c) => c.id == id).firstOrNull;
      if (current == null) return;
      final updated = update(current);
      await _saveSettings(
        latest.copyWith(
          categories: [
            for (final c in latest.categories) c.id == id ? updated : c,
          ],
        ),
        markSyncPending: true,
        changedFrom: latest,
      );
      change = (previous: current, updated: updated);
    });
    return change;
  }

  /// Shows or hides one category in the latest hidden list inside the
  /// settings queue, keeping concurrent changes to other categories.
  Future<void> setCategoryHidden(String id, bool hidden) =>
      _enqueueSettingsMutation(() async {
        final latest = load();
        final ids = latest.hiddenCategoryIds.toSet();
        if (!(hidden ? ids.add(id) : ids.remove(id))) return;
        await _saveSettings(
          latest.copyWith(hiddenCategoryIds: ids.toList()),
          markSyncPending: true,
          changedFrom: latest,
        );
      });

  /// A stale editor must not write academic details into a different account.
  Future<void> saveAcademicProfile(
    AcademicProfile profile, {
    required String expectedGoogleEmail,
  }) {
    final generation = _settingsMutationGeneration;
    void validate() {
      if (generation != _settingsMutationGeneration ||
          dailyAccount()?.googleAccount?.email.toLowerCase() !=
              expectedGoogleEmail.toLowerCase()) {
        throw StateError('Academic profile account changed');
      }
    }

    return _enqueueSettingsMutation(
      () => _saveAcademicProfile(profile, validate: validate),
    );
  }

  /// Changes only the school fields. The LMS fields come from the profile
  /// stored when this queued write runs, so an LMS login that finished while
  /// the editor was open is not replaced by the editor's older snapshot.
  Future<void> saveAcademicSchool(
    AcademicProfile school, {
    required String expectedGoogleEmail,
  }) {
    final generation = _settingsMutationGeneration;
    void validate() {
      if (generation != _settingsMutationGeneration ||
          dailyAccount()?.googleAccount?.email.toLowerCase() !=
              expectedGoogleEmail.toLowerCase()) {
        throw StateError('Academic profile account changed');
      }
    }

    return _enqueueSettingsMutation(() {
      final latest = load().academicProfile;
      final sameSchool =
          latest?.timetableUniversity != null &&
          latest!.timetableUniversity == school.timetableUniversity;
      return _saveAcademicProfile(
        AcademicProfile(
          universityId: school.universityId,
          universityName: school.universityName,
          schoolKind: school.schoolKind,
          campus: school.campus,
          campusId: school.campusId,
          lmsCategoryId: latest?.lmsCategoryId,
          lmsUserId: sameSchool ? latest.lmsUserId : null,
          lmsIntegrationEnabled: sameSchool
              ? latest.lmsIntegrationEnabled
              : null,
        ),
        validate: validate,
      );
    });
  }

  /// Update only LMS connection fields after queued school/category edits have
  /// committed. A finished login must not replace a newer profile snapshot.
  Future<bool> updateLmsConnection({
    required String expectedGoogleEmail,
    required String expectedSchoolId,
    String? userId,
    String? expectedLmsUserId,
    bool allowPrincipalChange = false,
    bool allowReenable = false,
    required bool enabled,
  }) {
    final generation = _settingsMutationGeneration;
    final owner = expectedGoogleEmail.trim().toLowerCase();
    void validate() {
      if (owner.isEmpty ||
          generation != _settingsMutationGeneration ||
          dailyAccount()?.googleAccount?.email.trim().toLowerCase() != owner) {
        throw StateError('LMS connection account changed');
      }
    }

    var changed = false;
    return _enqueueSettingsMutation(() async {
      validate();
      final current = load().academicProfile;
      if (current == null || current.timetableUniversity != expectedSchoolId) {
        return;
      }
      // A restored/automatic session must not overwrite a principal selected
      // by another device while this mutation waited in the settings queue.
      // Only a completed, explicit school login may replace that selection.
      if (!allowPrincipalChange &&
          (current.lmsUserId != expectedLmsUserId ||
              (enabled &&
                  current.lmsIntegrationEnabled == false &&
                  !allowReenable))) {
        return;
      }
      if (userId != null && userId.trim().isEmpty) {
        throw ArgumentError.value(userId, 'userId', 'Must not be empty');
      }
      final next = current.withLmsConnection(userId: userId, enabled: enabled);
      if (next == current) return;
      await _saveAcademicProfile(next, validate: validate);
      changed = true;
    }).then((_) => changed);
  }

  /// Caller already owns the settings mutation queue. Keep profile and its
  /// Drive revision together without nesting another queued operation.
  Future<void> _saveAcademicProfile(
    AcademicProfile profile, {
    required void Function() validate,
  }) async {
    validate();
    final keys = [
      _academicProfileKey,
      _settingsSyncDocumentKey,
      _settingsSyncPendingKey,
      _settingsSyncRevisionKey,
    ];
    final before = {for (final key in keys) key: _preferences.get(key)};
    try {
      final current = load();
      await _saveSettings(
        current.copyWith(academicProfile: profile),
        markSyncPending: true,
        changedFrom: current,
      );
      validate();
      if (load().academicProfile != profile ||
          !hasPendingSettingsSync && current.academicProfile != profile) {
        throw StateError('Academic profile persistence incomplete');
      }
    } catch (_) {
      for (final entry in before.entries) {
        try {
          switch (entry.value) {
            case null:
              await _preferences.remove(entry.key);
            case String value:
              await _preferences.setString(entry.key, value);
            case int value:
              await _preferences.setInt(entry.key, value);
            case bool value:
              await _preferences.setBool(entry.key, value);
          }
        } catch (_) {
          /* Preserve the original failure after best-effort rollback. */
        }
      }
      rethrow;
    }
  }

  Future<void> _saveSettings(
    AppSettings settings, {
    required bool markSyncPending,
    required AppSettings? changedFrom,
  }) async {
    final previous = load();
    final changedAt = _now();
    final previousSyncDocument = settingsSyncDocument();
    final before = syncSettingsValues(previous);
    if (markSyncPending &&
        canonicalSyncJson(before) !=
            canonicalSyncJson(syncSettingsValues(settings))) {
      // If the app is closed between the writes below, the next start still
      // knows what these values were and registers the change (#1506).
      await _persist(
        _preferences.setString(
          _settingsChangeInProgressKey,
          jsonEncode({
            'before': before,
            'changedAt': changedAt.toUtc().toIso8601String(),
          }),
        ),
      );
    }
    try {
      await _writeSettingsValues(
        settings,
        previous: previous,
        baseline: changedFrom ?? previous,
      );
    } on Object {
      // The plugin keeps a failed value in its cache; match it to storage.
      await _resyncPreferences();
      if (markSyncPending) {
        // Fields written before the failure stay stored, so register them.
        try {
          await _recordSettingsSyncChanges(
            before,
            previousSyncDocument,
            changedAt,
          );
        } on Object {
          await _resyncPreferences();
        }
      }
      rethrow;
    }
    if (!markSyncPending) return;
    try {
      await _recordSettingsSyncChanges(before, previousSyncDocument, changedAt);
    } on Object {
      await _resyncPreferences();
      rethrow;
    }
  }

  /// Registers the settings that a save stored before the app was closed in
  /// the middle of it, so they reach the other devices and are not undone by
  /// them. Call at start, before sync; every later change runs it too.
  Future<void> recoverInterruptedSettingsChange() =>
      _enqueueSettingsMutation(() async {});

  Future<void> _finishInterruptedSettingsChange() async {
    final raw = _preferences.getString(_settingsChangeInProgressKey);
    if (raw == null) return;
    final Map<String, Object?> before;
    final DateTime changedAt;
    try {
      final record = jsonDecode(raw) as Map;
      before = Map<String, Object?>.from(record['before'] as Map);
      changedAt = DateTime.parse(record['changedAt'] as String);
    } on Object {
      await _persist(_preferences.remove(_settingsChangeInProgressKey));
      return;
    }
    try {
      await _recordSettingsSyncChanges(
        before,
        settingsSyncDocument(),
        changedAt,
      );
    } on Object {
      // Or the next try would take the failed value for a stored one.
      await _resyncPreferences();
      rethrow;
    }
  }

  Future<void> _persist(Future<bool> write) async {
    if (!await write) throw StateError('Settings write failed');
  }

  Future<void> _resyncPreferences() async {
    try {
      await _preferences.reload();
    } on Object {
      /* Preserve the original failure. */
    }
  }

  Future<void> _writeSettingsValues(
    AppSettings settings, {
    required AppSettings previous,
    required AppSettings baseline,
  }) async {
    final previousReminderListJson = jsonEncode(
      previous.defaultReminderMinutesList,
    );
    final baselineReminderListJson = jsonEncode(
      baseline.defaultReminderMinutesList,
    );
    final reminderListJson = jsonEncode(settings.defaultReminderMinutesList);
    final shouldMigrateLegacyReminder =
        !_preferences.containsKey(_defaultReminderListKey) &&
        _preferences.containsKey(_defaultReminderKey);
    if ((baselineReminderListJson != reminderListJson &&
            previousReminderListJson != reminderListJson) ||
        shouldMigrateLegacyReminder) {
      await _persist(
        _preferences.setString(_defaultReminderListKey, reminderListJson),
      );
      if (settings.defaultReminderMinutesList.isEmpty) {
        if (_preferences.containsKey(_defaultReminderKey)) {
          await _persist(_preferences.remove(_defaultReminderKey));
        }
      } else if (_preferences.getInt(_defaultReminderKey) !=
          settings.defaultReminderMinutesList.first) {
        await _persist(
          _preferences.setInt(
            _defaultReminderKey,
            settings.defaultReminderMinutesList.first,
          ),
        );
      }
    }
    if (baseline.allDayReminderHour != settings.allDayReminderHour &&
        previous.allDayReminderHour != settings.allDayReminderHour) {
      await _persist(
        _preferences.setInt(
          _allDayReminderHourKey,
          settings.allDayReminderHour,
        ),
      );
    }
    if (baseline.allDayReminderMinute != settings.allDayReminderMinute &&
        previous.allDayReminderMinute != settings.allDayReminderMinute) {
      await _persist(
        _preferences.setInt(
          _allDayReminderMinuteKey,
          settings.allDayReminderMinute,
        ),
      );
    }
    if (baseline.morningBriefingHour != settings.morningBriefingHour &&
        previous.morningBriefingHour != settings.morningBriefingHour) {
      await _persist(
        _preferences.setInt(_briefingHourKey, settings.morningBriefingHour),
      );
    }
    if (baseline.morningBriefingMinute != settings.morningBriefingMinute &&
        previous.morningBriefingMinute != settings.morningBriefingMinute) {
      await _persist(
        _preferences.setInt(_briefingMinuteKey, settings.morningBriefingMinute),
      );
    }
    if (baseline.morningBriefingEnabled != settings.morningBriefingEnabled &&
        previous.morningBriefingEnabled != settings.morningBriefingEnabled) {
      await _persist(
        _preferences.setBool(
          _briefingEnabledKey,
          settings.morningBriefingEnabled,
        ),
      );
    }
    if (baseline.eveningBriefingHour != settings.eveningBriefingHour &&
        previous.eveningBriefingHour != settings.eveningBriefingHour) {
      await _persist(
        _preferences.setInt(
          _eveningBriefingHourKey,
          settings.eveningBriefingHour,
        ),
      );
    }
    if (baseline.eveningBriefingMinute != settings.eveningBriefingMinute &&
        previous.eveningBriefingMinute != settings.eveningBriefingMinute) {
      await _persist(
        _preferences.setInt(
          _eveningBriefingMinuteKey,
          settings.eveningBriefingMinute,
        ),
      );
    }
    if (baseline.eveningBriefingEnabled != settings.eveningBriefingEnabled &&
        previous.eveningBriefingEnabled != settings.eveningBriefingEnabled) {
      await _persist(
        _preferences.setBool(
          _eveningBriefingEnabledKey,
          settings.eveningBriefingEnabled,
        ),
      );
    }
    if (baseline.aiDigestEnabled != settings.aiDigestEnabled &&
        previous.aiDigestEnabled != settings.aiDigestEnabled) {
      await _persist(
        _preferences.setBool(_aiDigestEnabledKey, settings.aiDigestEnabled),
      );
    }
    if (baseline.weekStartsOnMonday != settings.weekStartsOnMonday &&
        previous.weekStartsOnMonday != settings.weekStartsOnMonday) {
      await _persist(
        _preferences.setBool(
          _weekStartsOnMondayKey,
          settings.weekStartsOnMonday,
        ),
      );
    }
    if (baseline.showLunarDates != settings.showLunarDates &&
        previous.showLunarDates != settings.showLunarDates) {
      await _persist(
        _preferences.setBool(_showLunarDatesKey, settings.showLunarDates),
      );
    }
    if (baseline.showAdjacentMonthDates != settings.showAdjacentMonthDates &&
        previous.showAdjacentMonthDates != settings.showAdjacentMonthDates) {
      await _persist(
        _preferences.setBool(
          _showAdjacentMonthDatesKey,
          settings.showAdjacentMonthDates,
        ),
      );
    }
    if (baseline.onboardingCompleted != settings.onboardingCompleted &&
        previous.onboardingCompleted != settings.onboardingCompleted) {
      await _persist(
        _preferences.setBool(
          _onboardingCompletedKey,
          settings.onboardingCompleted,
        ),
      );
    }
    if (baseline.aiEnabled != settings.aiEnabled &&
        previous.aiEnabled != settings.aiEnabled) {
      await _persist(_preferences.setBool(_aiEnabledKey, settings.aiEnabled));
    }
    if (baseline.aiOnlyForComplexInput != settings.aiOnlyForComplexInput &&
        previous.aiOnlyForComplexInput != settings.aiOnlyForComplexInput) {
      await _persist(
        _preferences.setBool(_aiComplexOnlyKey, settings.aiOnlyForComplexInput),
      );
    }
    if (baseline.blockSensitiveAi != settings.blockSensitiveAi &&
        previous.blockSensitiveAi != settings.blockSensitiveAi) {
      await _persist(
        _preferences.setBool(_blockSensitiveAiKey, settings.blockSensitiveAi),
      );
    }
    final previousCategoriesJson = jsonEncode(
      previous.categories.map((category) => category.toJson()).toList(),
    );
    final baselineCategoriesJson = jsonEncode(
      baseline.categories.map((category) => category.toJson()).toList(),
    );
    final categoriesJson = jsonEncode(
      settings.categories.map((category) => category.toJson()).toList(),
    );
    if (baselineCategoriesJson != categoriesJson &&
        previousCategoriesJson != categoriesJson) {
      await _persist(_preferences.setString(_categoriesKey, categoriesJson));
    }
    final previousDdayOffsetsJson = jsonEncode(previous.dDayReminderOffsets);
    final baselineDdayOffsetsJson = jsonEncode(baseline.dDayReminderOffsets);
    final ddayOffsetsJson = jsonEncode(settings.dDayReminderOffsets);
    if (baselineDdayOffsetsJson != ddayOffsetsJson &&
        previousDdayOffsetsJson != ddayOffsetsJson) {
      await _persist(
        _preferences.setString(_dDayReminderOffsetsKey, ddayOffsetsJson),
      );
    }
    final previousLmsReminderJson = jsonEncode(
      previous.lmsDueReminder.toJson(),
    );
    final baselineLmsReminderJson = jsonEncode(
      baseline.lmsDueReminder.toJson(),
    );
    final lmsReminderJson = jsonEncode(settings.lmsDueReminder.toJson());
    if (baselineLmsReminderJson != lmsReminderJson &&
        previousLmsReminderJson != lmsReminderJson) {
      await _persist(
        _preferences.setString(_lmsDueReminderKey, lmsReminderJson),
      );
    }
    final shouldMigrateLegacyTextSize =
        !_preferences.containsKey(_appTextSizeKey) &&
        _preferences.containsKey(_legacyCalendarEventTextSizeKey);
    if ((baseline.appTextSize != settings.appTextSize &&
            previous.appTextSize != settings.appTextSize) ||
        shouldMigrateLegacyTextSize) {
      await _persist(
        _preferences.setString(_appTextSizeKey, settings.appTextSize.name),
      );
    }
    if (baseline.monthNavigationMode != settings.monthNavigationMode &&
        previous.monthNavigationMode != settings.monthNavigationMode) {
      await _persist(
        _preferences.setString(
          _monthNavigationModeKey,
          settings.monthNavigationMode.name,
        ),
      );
    }
    if (_preferences.containsKey(_legacyCalendarEventTextSizeKey)) {
      await _persist(_preferences.remove(_legacyCalendarEventTextSizeKey));
    }
    if (_preferences.containsKey(_legacyCalendarDensityKey)) {
      await _persist(_preferences.remove(_legacyCalendarDensityKey));
    }
    if (baseline.appStartView != settings.appStartView &&
        previous.appStartView != settings.appStartView) {
      await _persist(
        _preferences.setString(_appStartViewKey, settings.appStartView.name),
      );
    }
    if (baseline.defaultCalendarView != settings.defaultCalendarView &&
        previous.defaultCalendarView != settings.defaultCalendarView) {
      await _persist(
        _preferences.setString(
          _defaultCalendarViewKey,
          settings.defaultCalendarView.name,
        ),
      );
    }
    if (baseline.weekDayLayoutMode != settings.weekDayLayoutMode &&
        previous.weekDayLayoutMode != settings.weekDayLayoutMode) {
      await _persist(
        _preferences.setString(
          _weekDayLayoutModeKey,
          settings.weekDayLayoutMode.name,
        ),
      );
    }
    if (baseline.calendarEventTitleAlignment !=
            settings.calendarEventTitleAlignment &&
        previous.calendarEventTitleAlignment !=
            settings.calendarEventTitleAlignment) {
      await _persist(
        _preferences.setString(
          _calendarEventTitleAlignmentKey,
          settings.calendarEventTitleAlignment.name,
        ),
      );
    }
    if (baseline.calendarEventSortPriority !=
            settings.calendarEventSortPriority &&
        previous.calendarEventSortPriority !=
            settings.calendarEventSortPriority) {
      await _persist(
        _preferences.setString(
          _calendarEventSortPriorityKey,
          settings.calendarEventSortPriority.name,
        ),
      );
    }
    final previousManualOrdersJson = jsonEncode(
      previous.calendarManualEventOrders.map(
        (date, order) => MapEntry(date, order.toJson()),
      ),
    );
    final baselineManualOrdersJson = jsonEncode(
      baseline.calendarManualEventOrders.map(
        (date, order) => MapEntry(date, order.toJson()),
      ),
    );
    final manualOrdersJson = jsonEncode(
      settings.calendarManualEventOrders.map(
        (date, order) => MapEntry(date, order.toJson()),
      ),
    );
    if (baselineManualOrdersJson != manualOrdersJson &&
        previousManualOrdersJson != manualOrdersJson) {
      await _persist(
        _preferences.setString(_calendarManualEventOrdersKey, manualOrdersJson),
      );
    }
    final previousHiddenCategoriesJson = jsonEncode(previous.hiddenCategoryIds);
    final baselineHiddenCategoriesJson = jsonEncode(baseline.hiddenCategoryIds);
    final hiddenCategoriesJson = jsonEncode(settings.hiddenCategoryIds);
    if (baselineHiddenCategoriesJson != hiddenCategoriesJson &&
        previousHiddenCategoriesJson != hiddenCategoriesJson) {
      await _persist(
        _preferences.setString(_hiddenCategoryIdsKey, hiddenCategoriesJson),
      );
    }
    if (baseline.calendarShowHolidays != settings.calendarShowHolidays &&
        previous.calendarShowHolidays != settings.calendarShowHolidays) {
      await _persist(
        _preferences.setBool(
          _calendarShowHolidaysKey,
          settings.calendarShowHolidays,
        ),
      );
    }
    if (baseline.calendarHolidayBackgroundEnabled !=
            settings.calendarHolidayBackgroundEnabled &&
        previous.calendarHolidayBackgroundEnabled !=
            settings.calendarHolidayBackgroundEnabled) {
      await _persist(
        _preferences.setBool(
          _calendarHolidayBackgroundEnabledKey,
          settings.calendarHolidayBackgroundEnabled,
        ),
      );
    }
    if (baseline.calendarDdayOnly != settings.calendarDdayOnly &&
        previous.calendarDdayOnly != settings.calendarDdayOnly) {
      await _persist(
        _preferences.setBool(_calendarDdayOnlyKey, settings.calendarDdayOnly),
      );
    }
    if (baseline.widgetHideTitles != settings.widgetHideTitles &&
        previous.widgetHideTitles != settings.widgetHideTitles) {
      await _persist(
        _preferences.setBool(_widgetHideTitlesKey, settings.widgetHideTitles),
      );
    }
    for (final legacyKey in const [
      'hideSensitiveEvents',
      'hideSensitiveNotifications',
      'privateEventHidingConfigured',
    ]) {
      if (_preferences.containsKey(legacyKey)) {
        await _persist(_preferences.remove(legacyKey));
      }
    }
    if (baseline.appLockEnabled != settings.appLockEnabled ||
        baseline.appLockBiometricsEnabled !=
            settings.appLockBiometricsEnabled ||
        baseline.appLockMethod != settings.appLockMethod) {
      final encoded = jsonEncode({
        'enabled': baseline.appLockEnabled != settings.appLockEnabled
            ? settings.appLockEnabled
            : previous.appLockEnabled,
        'biometrics':
            baseline.appLockBiometricsEnabled !=
                settings.appLockBiometricsEnabled
            ? settings.appLockBiometricsEnabled
            : previous.appLockBiometricsEnabled,
        'method':
            (baseline.appLockMethod != settings.appLockMethod
                    ? settings.appLockMethod
                    : previous.appLockMethod)
                .name,
      });
      try {
        final saved = await _preferences.setString(
          _appLockConfigurationKey,
          encoded,
        );
        // The plugin updates its cache even when its platform write fails.
        await _preferences.reload();
        if (!saved ||
            _preferences.getString(_appLockConfigurationKey) != encoded) {
          throw StateError('App lock configuration was not persisted');
        }
      } on Object {
        await _preferences.reload();
        rethrow;
      }
    }
    if (baseline.use24HourTime != settings.use24HourTime &&
        previous.use24HourTime != settings.use24HourTime) {
      await _persist(
        _preferences.setBool(_use24HourTimeKey, settings.use24HourTime),
      );
    }
    if (baseline.themeMode != settings.themeMode &&
        previous.themeMode != settings.themeMode) {
      await _persist(
        _preferences.setString(_themeModeKey, settings.themeMode.name),
      );
    }
    if (baseline.design != settings.design &&
        previous.design != settings.design) {
      await _persist(_preferences.setString(_designKey, settings.design.name));
    }
    if (baseline.calendarTopScreen != settings.calendarTopScreen &&
        previous.calendarTopScreen != settings.calendarTopScreen) {
      await _persist(
        _preferences.setString(
          _calendarTopScreenKey,
          settings.calendarTopScreen.name,
        ),
      );
    }
    if (baseline.language != settings.language &&
        previous.language != settings.language) {
      await _persist(
        _preferences.setString(_languageKey, settings.language.name),
      );
    }
    if (baseline.academicProfile != settings.academicProfile &&
        previous.academicProfile != settings.academicProfile) {
      final profile = settings.academicProfile;
      final saved = profile == null
          ? await _preferences.remove(_academicProfileKey)
          : await _preferences.setString(
              _academicProfileKey,
              jsonEncode(profile.toJson()),
            );
      if (!saved) throw StateError('Academic profile write failed');
    }
  }

  Future<void> _recordSettingsSyncChanges(
    Map<String, Object?> before,
    SettingsSyncDocument previousSyncDocument,
    DateTime changedAt,
  ) async {
    if (canonicalSyncJson(before) !=
        canonicalSyncJson(syncSettingsValues(load()))) {
      final document = previousSyncDocument.recordChanges(
        before: before,
        after: syncSettingsValues(load()),
        changedAt: changedAt,
        deviceId: await deviceId(),
      );
      // Pending goes first: a failure after the document is stored must still
      // leave the change queued for upload.
      if (!hasPendingSettingsSync) {
        if (!await _preferences.setBool(_settingsSyncPendingKey, true)) {
          throw StateError('Settings pending state write failed');
        }
      }
      final documentSaved = await _preferences.setString(
        _settingsSyncDocumentKey,
        canonicalSyncJson(document.toJson()),
      );
      if (!documentSaved) {
        throw StateError('Settings sync document write failed');
      }
      final revisionSaved = await _preferences.setInt(
        _settingsSyncRevisionKey,
        settingsSyncRevision + 1,
      );
      if (!revisionSaved) throw StateError('Settings revision write failed');
    }
    if (_preferences.containsKey(_settingsChangeInProgressKey)) {
      await _persist(_preferences.remove(_settingsChangeInProgressKey));
    }
  }

  bool get hasPendingSettingsSync =>
      _preferences.getBool(_settingsSyncPendingKey) ?? false;

  int get settingsSyncRevision =>
      _preferences.getInt(_settingsSyncRevisionKey) ?? 0;

  SettingsSyncDocument settingsSyncDocument() {
    final raw = _preferences.getString(_settingsSyncDocumentKey);
    if (raw != null) {
      try {
        return SettingsSyncDocument.fromJson(
          Map<String, Object?>.from(jsonDecode(raw) as Map),
        );
      } on Object {
        // The document holds only merge registers; the values live in their
        // own keys. Rebuild untimed registers from them so saving keeps
        // working, and the next recorded change replaces the damaged value.
        return SettingsSyncDocument.legacy(syncSettingsValues(load()));
      }
    }
    return hasPendingSettingsSync
        ? SettingsSyncDocument.legacy(syncSettingsValues(load()))
        : const SettingsSyncDocument();
  }

  Future<bool> mergeSettingsSyncDocument(
    SettingsSyncDocument remote,
    AppSettings Function(Map<String, Object?> values, AppSettings current)
    decode, {
    void Function()? validateSession,
  }) async {
    var changed = false;
    await _enqueueSettingsMutation(() async {
      validateSession?.call();
      final current = load();
      final merged = settingsSyncDocument().merge(remote);
      final target = decode(
        merged.values(syncSettingsValues(current)),
        current,
      );
      changed =
          canonicalSyncJson(syncSettingsValues(current)) !=
          canonicalSyncJson(syncSettingsValues(target));
      final previousDocumentRaw = _preferences.getString(
        _settingsSyncDocumentKey,
      );
      try {
        await _saveSettings(target, markSyncPending: false, changedFrom: null);
        await _persist(
          _preferences.setString(
            _settingsSyncDocumentKey,
            canonicalSyncJson(merged.toJson()),
          ),
        );
        await _persist(
          _preferences.setBool(_settingsSyncPendingKey, !merged.sameAs(remote)),
        );
      } on Object {
        // The caller keeps its restore cursor and retries this change; roll
        // back so that retry still sees the values as changed and notifies.
        await _resyncPreferences();
        try {
          await _saveSettings(
            current,
            markSyncPending: false,
            changedFrom: null,
          );
          if (_preferences.getString(_settingsSyncDocumentKey) !=
              previousDocumentRaw) {
            await _persist(
              previousDocumentRaw == null
                  ? _preferences.remove(_settingsSyncDocumentKey)
                  : _preferences.setString(
                      _settingsSyncDocumentKey,
                      previousDocumentRaw,
                    ),
            );
          }
        } on Object {
          await _resyncPreferences();
        }
        rethrow;
      }
    });
    return changed;
  }

  /// Ends the pending state when [uploaded], now on Drive, holds nothing this
  /// device lacks and nothing here changed since.
  ///
  /// With [decode] the document counts by what this app reads from it: a field
  /// only another app version knows, or another order of the hidden categories,
  /// is no difference (#1505). Such fields stay in the document.
  Future<bool> acknowledgeSettingsSyncDocument(
    SettingsSyncDocument uploaded, {
    AppSettings Function(Map<String, Object?> values, AppSettings current)?
    decode,
    void Function()? validateSession,
  }) async {
    var acknowledged = false;
    await _enqueueSettingsMutation(() async {
      validateSession?.call();
      final current = settingsSyncDocument();
      final merged = current.merge(uploaded);
      final settings = load();
      final values = syncSettingsValues(settings);
      String read(SettingsSyncDocument document) {
        final fields = document.values(values);
        return canonicalSyncJson(
          decode == null
              ? fields
              : syncSettingsValues(decode(fields, settings)),
        );
      }

      try {
        acknowledged =
            merged.sameAs(uploaded) &&
            read(merged) == read(const SettingsSyncDocument());
      } on FormatException {
        // A value this version cannot apply is not on this device.
        acknowledged = false;
      }
      if (acknowledged) {
        await _preferences.setString(
          _settingsSyncDocumentKey,
          canonicalSyncJson(merged.toJson()),
        );
        await _preferences.setBool(_settingsSyncPendingKey, false);
      }
    });
    return acknowledged;
  }

  /// Marks the settings for upload because Drive has no settings file. Settings
  /// that were never changed from their defaults have nothing to back up.
  Future<void> markSettingsMissingFromDrive({
    void Function()? validateSession,
  }) => _enqueueSettingsMutation(() async {
    validateSession?.call();
    if (hasPendingSettingsSync) return;
    if (settingsSyncDocument().fields.isEmpty &&
        canonicalSyncJson(syncSettingsValues(load())) ==
            canonicalSyncJson(syncSettingsValues(AppSettings()))) {
      return;
    }
    await _persist(_preferences.setBool(_settingsSyncPendingKey, true));
  });

  String? driveChangePageToken(String accountEmail) {
    final storedAccount = _preferences.getString(_driveChangeAccountKey);
    if (storedAccount == null ||
        storedAccount.toLowerCase() != accountEmail.trim().toLowerCase()) {
      return null;
    }
    final token = _preferences.getString(_driveChangeTokenKey)?.trim();
    return token == null || token.isEmpty ? null : token;
  }

  Future<void> saveDriveChangePageToken({
    required String accountEmail,
    required String pageToken,
  }) async {
    await _preferences.setString(
      _driveChangeAccountKey,
      accountEmail.trim().toLowerCase(),
    );
    await _preferences.setString(_driveChangeTokenKey, pageToken.trim());
  }

  /// Whether this device already read the timetable, imogi, template and
  /// settings documents once for [accountEmail] outside the change feed.
  bool driveDocumentsBootstrapped(String accountEmail) =>
      (_preferences.getStringList(_driveDocumentsBootstrappedKey) ?? const [])
          .contains(accountEmail.trim().toLowerCase());

  Future<void> markDriveDocumentsBootstrapped(String accountEmail) async {
    final email = accountEmail.trim().toLowerCase();
    final accounts =
        _preferences.getStringList(_driveDocumentsBootstrappedKey) ?? const [];
    if (accounts.contains(email)) return;
    await _preferences.setStringList(_driveDocumentsBootstrappedKey, [
      ...accounts,
      email,
    ]);
  }

  /// The next check then reads those documents again for [accountEmail].
  Future<void> unmarkDriveDocumentsBootstrapped(String accountEmail) async {
    final email = accountEmail.trim().toLowerCase();
    final accounts =
        _preferences.getStringList(_driveDocumentsBootstrappedKey) ?? const [];
    if (!accounts.contains(email)) return;
    await _preferences.setStringList(_driveDocumentsBootstrappedKey, [
      for (final account in accounts)
        if (account != email) account,
    ]);
  }

  Future<void> clearDriveChangePageToken() async {
    await _preferences.remove(_driveChangeTokenKey);
    await _preferences.remove(_driveChangeAccountKey);
    await _preferences.remove(_driveDocumentsBootstrappedKey);
  }

  List<int> _loadDefaultReminderMinutes() {
    final raw = _preferences.getString(_defaultReminderListKey);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return normalizeReminderMinutes(decoded.whereType<int>());
        }
      } on FormatException {
        // Fall through to the legacy single-value setting.
      }
    }
    return normalizeReminderMinutes([
      _preferences.getInt(_defaultReminderKey) ?? 60,
    ]);
  }

  Future<void> completeOnboarding() async {
    await _preferences.setBool(_onboardingCompletedKey, true);
  }

  Future<String> deviceId() async {
    final existing = _preferences.getString(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final created = const Uuid().v4();
    await _preferences.setString(_deviceIdKey, created);
    return created;
  }

  AppleAccount? appleAccount() {
    final userIdentifier = _preferences.getString(_appleUserIdentifierKey);
    if (userIdentifier == null || userIdentifier.trim().isEmpty) {
      return null;
    }
    return AppleAccount(
      userIdentifier: userIdentifier,
      email: _stringOrNull(_preferences.getString(_appleEmailKey)),
      givenName: _stringOrNull(_preferences.getString(_appleGivenNameKey)),
      familyName: _stringOrNull(_preferences.getString(_appleFamilyNameKey)),
    );
  }

  DailyAccount? dailyAccount() {
    final stored = _storedDailyAccount();
    if (stored != null) {
      return stored;
    }
    final apple = appleAccount();
    if (apple == null) {
      return null;
    }
    return DailyAccount(id: const Uuid().v4(), appleAccount: apple);
  }

  /// The removed app-wide "다음 날에도 표시" value (#696), used once to seed
  /// each existing event when the event database upgrades past schema 13.
  bool legacyShowOvernightOnFollowingDays() =>
      _preferences.getBool(_calendarShowOvernightEventsOnFollowingDaysKey) ??
      true;

  bool get hasStoredDailyAccount => _storedDailyAccount() != null;

  /// Queued with the Google account switch: both rewrite [_dailyAccountKey],
  /// and a switch (or its rollback) must not drop an Apple link saved meanwhile.
  Future<void> saveAppleAccount(AppleAccount account) =>
      _enqueueSettingsMutation(() => _saveAppleAccount(account));

  Future<void> _saveAppleAccount(AppleAccount account) async {
    final dailyAccount = _currentOrNewDailyAccount().copyWith(
      appleAccount: account,
    );
    await _saveDailyAccount(dailyAccount);
    await _preferences.setString(
      _appleUserIdentifierKey,
      account.userIdentifier,
    );
    await _setNullableString(_appleEmailKey, account.email);
    await _setNullableString(_appleGivenNameKey, account.givenName);
    await _setNullableString(_appleFamilyNameKey, account.familyName);
  }

  Future<void> deleteAppleAccount() =>
      _enqueueSettingsMutation(_deleteAppleAccount);

  Future<void> _deleteAppleAccount() async {
    await _preferences.remove(_appleUserIdentifierKey);
    await _preferences.remove(_appleEmailKey);
    await _preferences.remove(_appleGivenNameKey);
    await _preferences.remove(_appleFamilyNameKey);
    final dailyAccount = _storedDailyAccount();
    if (dailyAccount != null) {
      await _saveDailyAccount(dailyAccount.copyWith(clearAppleAccount: true));
    }
  }

  Future<void> saveGoogleAccount(GoogleAccount account) =>
      _enqueueSettingsMutation(() async {
        await _switchGoogleAccount(account);
        await adoptSignedOutTemplates();
      });

  /// Also run on app start, for an app that was already linked and for a
  /// failure here: the templates then stay in the signed-out bucket.
  Future<void> adoptSignedOutTemplates() async {
    try {
      await eventTemplates.adoptSignedOut();
    } on Object {
      // Neither linking nor the start may fail over this.
    }
  }

  Future<void> deleteGoogleAccount() =>
      _enqueueSettingsMutation(() => _switchGoogleAccount(null));

  /// Academic details belong to a Google account. Other settings retain their
  /// existing device-wide behavior. Keep inactive profiles and their exact LWW
  /// registers locally until that account returns, including pending edits.
  Future<void> _switchGoogleAccount(GoogleAccount? account) async {
    String? email(String? value) => value?.trim().toLowerCase();
    final currentAccount = _storedDailyAccount();
    final previousEmail = email(currentAccount?.googleAccount?.email);
    final nextEmail = email(account?.email);
    final owner =
        _preferences.getString(_academicProfileOwnerKey) ?? previousEmail;
    final keys = [
      _dailyAccountKey,
      _academicProfileKey,
      _academicProfileOwnerKey,
      _academicProfileAccountsKey,
      _settingsSyncDocumentKey,
      _settingsSyncPendingKey,
      _settingsSyncRevisionKey,
      _driveChangeTokenKey,
      _driveChangeAccountKey,
    ];
    final before = {for (final key in keys) key: _preferences.get(key)};
    try {
      if (owner != nextEmail || previousEmail != nextEmail) {
        final raw = _preferences.getString(_academicProfileAccountsKey);
        final cache = raw == null
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(jsonDecode(raw) as Map);
        final profile = load().academicProfile;
        final document = settingsSyncDocument();
        final activeRegister =
            document.fields['academicProfile'] ??
            (profile == null
                ? null
                : SettingsSyncValue(profile.toJson(), null, ''));
        if (profile != null || activeRegister != null) {
          // An ownerless legacy profile is never assigned to an arbitrary new
          // login. Retain it in quarantine instead of discarding or uploading it.
          cache[owner ?? '_unassigned'] = {
            'profile': profile?.toJson(),
            'register': activeRegister?.toJson(),
            'pending': hasPendingSettingsSync,
          };
        }
        final selected = nextEmail == null ? null : cache[nextEmail];
        final selectedProfile = selected?['profile'] == null
            ? null
            : AcademicProfile.fromJson(
                Map<String, Object?>.from(selected['profile'] as Map),
              );
        final selectedRegister = selected?['register'] == null
            ? null
            : SettingsSyncValue.fromJson(
                Map<String, Object?>.from(selected['register'] as Map),
              );
        if (activeRegister != null || selected != null || profile != null) {
          final remainingPending =
              hasPendingSettingsSync &&
              document.fields.keys.any((key) => key != 'academicProfile');
          await _writeAcademicAccountValue(
            _academicProfileAccountsKey,
            canonicalSyncJson(cache),
          );
          await _writeAcademicAccountValue(
            _academicProfileKey,
            selectedProfile == null
                ? null
                : jsonEncode(selectedProfile.toJson()),
          );
          await _writeAcademicAccountValue(
            _settingsSyncDocumentKey,
            canonicalSyncJson(
              document.withField('academicProfile', selectedRegister).toJson(),
            ),
          );
          await _writeAcademicAccountValue(
            _settingsSyncPendingKey,
            remainingPending || selected?['pending'] == true,
          );
          await _writeAcademicAccountValue(
            _settingsSyncRevisionKey,
            settingsSyncRevision + 1,
          );
        }
      }
      await _writeAcademicAccountValue(_academicProfileOwnerKey, nextEmail);
      final nextAccount = account == null
          ? currentAccount?.copyWith(clearGoogleAccount: true)
          : _currentOrNewDailyAccount().copyWith(googleAccount: account);
      await _writeAcademicAccountValue(
        _dailyAccountKey,
        nextAccount?.hasProviders == true
            ? jsonEncode(nextAccount!.toJson())
            : null,
      );
      if (account == null) {
        await _writeAcademicAccountValue(_driveChangeTokenKey, null);
        await _writeAcademicAccountValue(_driveChangeAccountKey, null);
      }
    } catch (_) {
      for (final entry in before.entries) {
        try {
          await _writeAcademicAccountValue(entry.key, entry.value);
        } catch (_) {
          // Preserve the first failure after attempting every rollback write.
        }
      }
      rethrow;
    }
  }

  /// Whether the academic details of a Google account that is not linked now
  /// are kept here; they return with that account.
  bool get keepsAcademicProfileOfUnlinkedAccount {
    final raw = _preferences.getString(_academicProfileAccountsKey);
    if (raw == null) return false;
    final linked = dailyAccount()?.googleAccount?.email.trim().toLowerCase();
    try {
      return (jsonDecode(raw) as Map).entries.any(
        (entry) =>
            entry.key != '_unassigned' &&
            entry.key != linked &&
            (entry.value as Map)['profile'] != null,
      );
    } on Object {
      return false;
    }
  }

  Future<void> _writeAcademicAccountValue(String key, Object? value) async {
    final saved = switch (value) {
      null => await _preferences.remove(key),
      String value => await _preferences.setString(key, value),
      int value => await _preferences.setInt(key, value),
      bool value => await _preferences.setBool(key, value),
      _ => throw StateError('Invalid academic account cache'),
    };
    if (!saved) throw StateError('Academic account change was not persisted');
  }

  Future<void> deleteDailyAccount() async {
    await _preferences.remove(_dailyAccountKey);
    await _preferences.remove(_appleUserIdentifierKey);
    await _preferences.remove(_appleEmailKey);
    await _preferences.remove(_appleGivenNameKey);
    await _preferences.remove(_appleFamilyNameKey);
  }

  /// Deletes the Gemini API key an earlier version stored for the removed AI
  /// input (#1344). A failure is tried again at the next start.
  Future<void> deleteLegacyGeminiApiKey() async {
    if (_preferences.getBool(_geminiKeyDeletedKey) ?? false) return;
    // Not _deleteSecureStorageKey: it hides a missing entitlement, and the key
    // would then be marked deleted while it is still stored.
    await _secureStorage.delete(key: _geminiKey);
    await _preferences.setBool(_geminiKeyDeletedKey, true);
  }

  Future<void> saveAppLockPin(String pin) async {
    await _secureStorage.write(key: _appLockPinHashKey, value: _hashPin(pin));
    await _secureStorage.write(
      key: _appLockPinLengthKey,
      value: '${pin.length}',
    );
  }

  Future<void> deleteAppLockPin() async {
    await _deleteSecureStorageKey(_appLockPinHashKey);
    await _deleteSecureStorageKey(_appLockPinLengthKey);
  }

  // A verified legacy PIN needs only length metadata; do not rewrite its hash.
  Future<void> saveAppLockPinLength(int length) async {
    if (length < 4) throw ArgumentError.value(length, 'length');
    await _secureStorage.write(key: _appLockPinLengthKey, value: '$length');
  }

  Future<int?> appLockPinLength() async {
    final raw = await _secureStorage.read(key: _appLockPinLengthKey);
    final length = int.tryParse(raw ?? '');
    return length != null && length >= 4 ? length : null;
  }

  Future<bool> verifyAppLockPin(String pin) async {
    final stored = await _secureStorage.read(key: _appLockPinHashKey);
    return stored != null && stored == _hashPin(pin);
  }

  /// The Android plugin error when the Keystore key under the stored values is
  /// gone (#968): nothing in secure storage can be decrypted again.
  static const secureStorageKeyLostCode = 'DailySecureStorageKeyLost';

  static bool isSecureStorageKeyLost(Object error) =>
      error is PlatformException && error.code == secureStorageKeyLostCode;

  Future<bool> hasAppLockPin() async =>
      await _secureStorage.read(key: _appLockPinHashKey) != null;

  /// Sets a new PIN after the lock screen verified the user another way (#968).
  /// When the stored values can no longer be decrypted they are cleared with
  /// their wrapped key first; readable values are never cleared here.
  Future<void> replaceUnreadableAppLockPin(String pin) async {
    try {
      await _secureStorage.read(key: _appLockPinHashKey);
    } on Object catch (error) {
      if (!isSecureStorageKeyLost(error)) rethrow;
      await _secureStorage.deleteAll();
    }
    await saveAppLockPin(pin);
  }

  Future<void> resetAll() {
    academicStore.invalidate();
    timetableStore.invalidate();
    imogiStore.invalidate();
    _settingsMutationGeneration += 1;
    return _enqueueSettingsMutation(_resetAll, recover: false);
  }

  Future<void> _resetAll() async {
    await academicStore.clear();
    await timetableStore.clearLocal();
    await imogiStore.clearLocal();
    await LockScreenWallpaperService.reset();
    await weatherStore.clear();
    await frequentPlaces.clear();
    await eventTemplates.clearLocal();
    await _preferences.remove(_defaultReminderKey);
    await _preferences.remove(_defaultReminderListKey);
    await _preferences.remove(_allDayReminderHourKey);
    await _preferences.remove(_allDayReminderMinuteKey);
    await _preferences.remove(_briefingHourKey);
    await _preferences.remove(_briefingMinuteKey);
    await _preferences.remove(_briefingEnabledKey);
    await _preferences.remove(_eveningBriefingHourKey);
    await _preferences.remove(_eveningBriefingMinuteKey);
    await _preferences.remove(_eveningBriefingEnabledKey);
    await _preferences.remove(_aiDigestEnabledKey);
    await _preferences.remove(_digestStateKey);
    await _preferences.remove(_premiumStateKey);
    await _preferences.remove(_wallpaperPaidUntilKey);
    await briefingInbox.clear();
    await _preferences.remove(_weekStartsOnMondayKey);
    await _preferences.remove(_showLunarDatesKey);
    await _preferences.remove(_showAdjacentMonthDatesKey);
    await _preferences.remove(_onboardingCompletedKey);
    await _preferences.remove(_aiEnabledKey);
    await _preferences.remove(_aiComplexOnlyKey);
    await _preferences.remove(_blockSensitiveAiKey);
    await _preferences.remove(_categoriesKey);
    await _preferences.remove(_dDayReminderOffsetsKey);
    await _preferences.remove(_lmsDueReminderKey);
    await _preferences.remove(_appTextSizeKey);
    await _preferences.remove(_legacyCalendarEventTextSizeKey);
    await _preferences.remove(_legacyCalendarDensityKey);
    await _preferences.remove(_appStartViewKey);
    await _preferences.remove(_defaultCalendarViewKey);
    await _preferences.remove(_weekDayLayoutModeKey);
    await _preferences.remove(_calendarEventTitleAlignmentKey);
    await _preferences.remove(_calendarEventSortPriorityKey);
    await _preferences.remove(_calendarManualEventOrdersKey);
    await _preferences.remove(_splitParentsKey);
    await _preferences.remove(_hiddenCategoryIdsKey);
    await _preferences.remove(_calendarShowHolidaysKey);
    await _preferences.remove(_calendarHolidayBackgroundEnabledKey);
    await _preferences.remove(_calendarDdayOnlyKey);
    await _preferences.remove(_calendarShowOvernightEventsOnFollowingDaysKey);
    await _preferences.remove('hideSensitiveEvents');
    await _preferences.remove('hideSensitiveNotifications');
    await _preferences.remove('privateEventHidingConfigured');
    await _preferences.remove(_appLockEnabledKey);
    await _preferences.remove(_appLockBiometricsEnabledKey);
    await _preferences.remove(_appLockMethodKey);
    await _preferences.remove(_appLockConfigurationKey);
    await _preferences.remove(_widgetHideTitlesKey);
    await _preferences.remove(_use24HourTimeKey);
    await _preferences.remove(_themeModeKey);
    await _preferences.remove(_designKey);
    await _preferences.remove(_calendarTopScreenKey);
    await _preferences.remove(_monthNavigationModeKey);
    await _preferences.remove(_languageKey);
    await _preferences.remove(_academicProfileKey);
    await _preferences.remove(_academicProfileOwnerKey);
    await _preferences.remove(_academicProfileAccountsKey);
    await _preferences.remove(_settingsSyncPendingKey);
    await _preferences.remove(_settingsSyncRevisionKey);
    await _preferences.remove(_settingsSyncDocumentKey);
    await _preferences.remove(_settingsChangeInProgressKey);
    await clearDriveChangePageToken();
    await _preferences.remove(_deviceIdKey);
    await _preferences.remove(_eventFollowUpKey);
    await _preferences.remove(_notificationTargetsKey);
    // Per-account LMS check times and resume cursor (`daily.lms.*`).
    for (final key in _preferences.getKeys().toList()) {
      if (key.startsWith('daily.lms.')) await _preferences.remove(key);
    }
    // An unfinished notification cleanup still looks its ids up here.
    if (notificationCleanupJournal == null) {
      await _preferences.remove(_notificationIdsKey);
    }
    await deleteDailyAccount();
    await _deleteSecureStorageKey(_geminiKey);
    await deleteAppLockPin();
  }

  Future<void> _enqueueSettingsMutation(
    Future<void> Function() mutation, {
    bool recover = true,
  }) {
    final operation = _settingsMutationTail.then((_) {
      // With nothing to recover the change starts at once, so an account
      // switch queued behind another change is not delayed past its effects.
      if (!recover || !_preferences.containsKey(_settingsChangeInProgressKey)) {
        return mutation();
      }
      return _finishInterruptedSettingsChange().then((_) => mutation());
    });
    _settingsMutationTail = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> _deleteSecureStorageKey(String key) async {
    try {
      await _secureStorage.delete(key: key);
    } on PlatformException catch (error) {
      if (!_isMissingSecureStorageEntitlement(error)) {
        rethrow;
      }
    }
  }

  bool _isMissingSecureStorageEntitlement(PlatformException error) {
    final details = error.details?.toString().toLowerCase() ?? '';
    final message = error.message?.toLowerCase() ?? '';
    final code = error.code.toLowerCase();
    return code.contains('-34018') ||
        details.contains('-34018') ||
        message.contains('-34018') ||
        message.contains('entitlement');
  }

  Map<String, CalendarManualEventOrder> _loadCalendarManualEventOrders() {
    final raw = _preferences.getString(_calendarManualEventOrdersKey);
    if (raw == null || raw.isEmpty) {
      return const <String, CalendarManualEventOrder>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return const <String, CalendarManualEventOrder>{};
      }
      final orders = <String, CalendarManualEventOrder>{};
      for (final entry in decoded.entries) {
        final date = entry.key?.toString() ?? '';
        final order = CalendarManualEventOrder.fromJson(entry.value);
        if (date.isNotEmpty && order != null) {
          orders[date] = order;
        }
      }
      return orders;
    } on Object {
      return const <String, CalendarManualEventOrder>{};
    }
  }

  List<EventCategory> _loadCategories() {
    final raw = _preferences.getString(_categoriesKey);
    if (raw == null || raw.isEmpty) {
      return const [EventCategory.basic, EventCategory.holiday];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [EventCategory.basic, EventCategory.holiday];
      }
      final categories = decoded
          .whereType<Map>()
          .map(
            (item) => EventCategory.fromJson(Map<String, Object?>.from(item)),
          )
          .where((category) => category.id.isNotEmpty)
          .toList();
      if (!categories.any(
        (category) => category.id == EventCategory.holiday.id,
      )) {
        categories.add(EventCategory.holiday);
      }
      return categories;
    } on Object {
      return const [EventCategory.basic, EventCategory.holiday];
    }
  }

  LmsDueReminder _loadLmsDueReminder() {
    final raw = _preferences.getString(_lmsDueReminderKey);
    if (raw == null || raw.isEmpty) return const LmsDueReminder();
    try {
      return LmsDueReminder.fromJson(jsonDecode(raw));
    } on Object {
      return const LmsDueReminder();
    }
  }

  List<int> _loadDdayOffsets() {
    final raw = _preferences.getString(_dDayReminderOffsetsKey);
    if (raw == null || raw.isEmpty) {
      return const [-7, -3, -1, 0];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [-7, -3, -1, 0];
      }
      return decoded.whereType<int>().toList();
    } on Object {
      return const [-7, -3, -1, 0];
    }
  }

  List<String> _loadStringList(String key) {
    final raw = _preferences.getString(key);
    if (raw == null || raw.isEmpty) {
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      return decoded.whereType<String>().toList();
    } on Object {
      return const [];
    }
  }

  /// The repeating event that each event was split off, as far as this device
  /// saw it (#1906). Kept here only, not synchronized.
  Map<String, String> splitParents() {
    try {
      return (jsonDecode(_preferences.getString(_splitParentsKey) ?? '{}')
              as Map)
          .cast<String, String>();
    } on FormatException {
      return const {};
    }
  }

  Future<void> saveSplitParents(Map<String, String> parents) =>
      _preferences.setString(_splitParentsKey, jsonEncode(parents));

  Future<void> _setNullableString(String key, String? value) async {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      await _preferences.remove(key);
      return;
    }
    await _preferences.setString(key, trimmed);
  }

  DailyAccount? _storedDailyAccount() {
    final raw = _preferences.getString(_dailyAccountKey);
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      return DailyAccount.fromJson(jsonDecode(raw));
    } on Object {
      return null;
    }
  }

  DailyAccount _currentOrNewDailyAccount() {
    return _storedDailyAccount() ??
        DailyAccount(id: const Uuid().v4(), appleAccount: appleAccount());
  }

  Future<void> _saveDailyAccount(DailyAccount account) async {
    if (!account.hasProviders) {
      await _preferences.remove(_dailyAccountKey);
      return;
    }
    await _preferences.setString(
      _dailyAccountKey,
      jsonEncode(account.toJson()),
    );
  }

  String? _stringOrNull(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  String _hashPin(String pin) {
    return sha256.convert(utf8.encode(pin)).toString();
  }
}

/// The durable notification id table, grouped by the event and kind part of
/// each key (`<event id>:reminder:`, `<event id>:dday:`) so one event's ids are
/// found without walking every other event's.
class _NotificationIds {
  const _NotificationIds(this.all, this.groups);

  factory _NotificationIds.of(Map<String, int> all) {
    final groups = <String, Map<String, int>>{};
    for (final MapEntry(:key, :value) in all.entries) {
      final group = groupOf(key);
      if (group != null) (groups[group] ??= {})[key] = value;
    }
    return _NotificationIds(all, groups);
  }

  _NotificationIds adding(String key, int id) {
    final group = groupOf(key);
    return _NotificationIds(
      {...all, key: id},
      group == null
          ? groups
          : {
              ...groups,
              group: {...?groups[group], key: id},
            },
    );
  }

  factory _NotificationIds.decode(String raw) {
    final values = Map<String, int>.from(jsonDecode(raw) as Map);
    if (values.values.any((id) => id >= 0 || id < -2147483647) ||
        values.values.toSet().length != values.length) {
      throw StateError('알림 식별 기록을 확인할 수 없습니다.');
    }
    return _NotificationIds.of(values);
  }

  final Map<String, int> all;
  final Map<String, Map<String, int>> groups;

  static final _kind = RegExp(':(?:reminder|dday):');

  static String? groupOf(String key) {
    final match = _kind.firstMatch(key);
    return match == null ? null : key.substring(0, match.end);
  }
}
