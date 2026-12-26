import 'package:flutter/material.dart' show DateUtils;
import 'package:flutter/foundation.dart';
import '../../features/events/application/event_command_service.dart';
import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_category.dart';
import '../../features/events/domain/event_repository.dart';
import '../settings/settings_repository.dart';
import '../sync/sync_service.dart';
import 'academic_source.dart';
import 'academic_store.dart';

class AcademicPreview {
  const AcademicPreview(
    this.source,
    this.year,
    this.events,
    this.generation, [
    this.account,
    this.supplementMissing = false,
  ]);
  final AcademicSource source;
  final int year;
  final List<AcademicEvent> events;
  final int generation;

  /// Google account active when the preview was fetched.
  final String? account;

  /// A separately published part (such as last winter's session) is absent.
  final bool supplementMissing;
}

class AcademicResult {
  const AcademicResult({
    this.added = 0,
    this.updated = 0,
    this.preserved = 0,
    this.failed = 0,
    this.supplementMissing = false,
  });
  final int added;
  final int updated;
  final int preserved;
  final int failed;
  final bool supplementMissing;
}

class AcademicCalendarService extends ChangeNotifier {
  AcademicCalendarService({
    required this.sources,
    required AcademicStore store,
    required SettingsRepository settings,
    required EventRepository repository,
    required EventCommandService commands,
    required SyncService sync,
    DateTime Function()? now,
    bool Function()? blocked,
  }) : _blocked = blocked,
       _store = store,
       _settings = settings,
       _repository = repository,
       _commands = commands,
       _sync = sync,
       _now = now ?? DateTime.now {
    _reload();
    _store.addListener(_reset);
  }

  final List<AcademicSource> sources;
  final bool Function()? _blocked;
  final AcademicStore _store;
  final SettingsRepository _settings;
  final EventRepository _repository;
  final EventCommandService _commands;
  final SyncService _sync;
  final DateTime Function() _now;
  Map<String, AcademicSubscription> _subscriptions = {};
  Map<String, AcademicSubscription> get subscriptions =>
      Map.unmodifiable(_subscriptions);
  bool busy = false;
  bool unavailable = false;
  bool _disposed = false;
  bool _storageError = false;
  AcademicResult? result;

  static String categoryId(String universityId) => 'academic_$universityId';

  Future<void> setCategoryColor(String universityId, int colorValue) => _run((
    generation,
  ) async {
    // The colour applies to every imported row of this subscription.
    _requireManageable(universityId);
    bool current() => _isCurrentIgnoringBlock(generation);
    final change = await _settings.updateCategory(
      categoryId(universityId),
      (current) => current.copyWith(colorValue: colorValue),
      isCurrent: current,
    );
    if (change == null) throw StateError('Academic category is missing');
    final (previous: category, updated: updated) = change;
    try {
      // An account switch after the setting saved cancels propagation, and
      // the setting is rolled back with it.
      _check(generation);
      await _commands.updateCategoryUsage(
        previous: category,
        updated: updated,
        isCurrent: current,
        // The label is the university name, which a personal category may
        // share; only rows stored under the academic ID belong to it.
        matchLegacyLabel: false,
      );
    } on Object {
      // Event rows stay on the old colour when propagation fails; restore only
      // this colour in the latest list so concurrent category edits survive.
      await _settings.updateCategory(
        category.id,
        (current) => current.copyWith(colorValue: category.colorValue),
      );
      rethrow;
    }
    _check(generation);
    await _sync.queueSettingsBackup();
  });

  void _reload() {
    try {
      _subscriptions = _store.load();
      _storageError = false;
    } on Object {
      _storageError = true;
      unavailable = true;
    }
  }

  void _reset() {
    _subscriptions = {};
    result = null;
    unavailable = false;
    _storageError = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Google account active for the running operation.
  String? _operationAccount;

  /// Owner recorded for imports made while no Google account was linked.
  static const localOwner = '';

  String _ownerKey(String? account) => account ?? localOwner;

  /// Whether the current account may refresh, import into or remove this
  /// subscription. Subscriptions without an owner (saved before owners were
  /// recorded) or made while signed out are adopted by an explicit action.
  bool canManage(String universityId) {
    final owner = _subscriptions[universityId]?.owner;
    return owner == null ||
        owner == localOwner ||
        owner == _ownerKey(_account());
  }

  /// Saves subscriptions; on failure, puts [universityId] back to [before]
  /// (absent when null) so memory never runs ahead of storage.
  Future<void> _saveOrRestore(
    int generation,
    String universityId,
    Map<String, dynamic>? before,
  ) async {
    try {
      await _store.save(_subscriptions, generation);
    } on Object {
      if (before == null) {
        _subscriptions.remove(universityId);
      } else {
        _subscriptions[universityId] = AcademicSubscription.fromJson(before);
      }
      rethrow;
    }
  }

  void _requireManageable(String universityId) {
    if (!canManage(universityId)) {
      throw StateError('Academic subscription belongs to another account');
    }
  }

  String? _account() =>
      _settings.dailyAccount()?.googleAccount?.email.trim().toLowerCase();

  /// A reset (store generation) or account switch cancels remaining work, so a
  /// late write never lands in, or uploads for, a different account.
  bool _isCurrent(int generation) =>
      !(_blocked?.call() ?? false) && _isCurrentIgnoringBlock(generation);

  /// What event writes check. A required update is enforced by the event
  /// service before each write, so an event already saved still completes its
  /// reminder, alarm and upload.
  bool _isCurrentIgnoringBlock(int generation) =>
      !_disposed &&
      generation == _store.generation &&
      _account() == _operationAccount;

  /// For bookkeeping of writes that already happened: a required update stops
  /// further writes, but must not lose the record of the saved ones.
  void _checkAccount(int generation) {
    if (!_isCurrentIgnoringBlock(generation)) {
      throw StateError('Academic operation cancelled');
    }
  }

  void _check(int generation) {
    if (!_isCurrent(generation)) {
      throw StateError('Academic operation cancelled');
    }
  }

  Future<T> _run<T>(Future<T> Function(int generation) action) async {
    if (busy || _storageError) {
      throw StateError('Academic operation unavailable');
    }
    busy = true;
    unavailable = false;
    result = null;
    final generation = _store.generation;
    _operationAccount = _account();
    _notify();
    try {
      return await action(generation);
    } on Object {
      if (_isCurrent(generation)) unavailable = true;
      rethrow;
    } finally {
      busy = false;
      _notify();
    }
  }

  static bool _supplementMissing(AcademicSource source) =>
      source is SupplementedAcademicSource && source.supplementMissing;

  Future<AcademicPreview> preview(AcademicSource source, int year) =>
      _run((generation) async {
        final events = await source.fetch(year);
        _check(generation);
        if (events.isEmpty) throw const FormatException('No academic records');
        return AcademicPreview(
          source,
          year,
          events,
          generation,
          _account(),
          _supplementMissing(source),
        );
      });

  Future<void> importSelection(
    AcademicPreview preview,
    Set<String> selected, {
    int? colorValue,
  }) => _run((generation) async {
    if (preview.generation != generation ||
        preview.account != _operationAccount) {
      throw StateError('Stale academic preview');
    }
    if (selected.isEmpty) {
      throw ArgumentError('No academic events selected');
    }
    final source = preview.source;
    // Never take over another account's exclusions and imported events.
    _requireManageable(source.id);
    final before = _subscriptions[source.id]?.toJson();
    final subscription = _subscriptions.putIfAbsent(
      source.id,
      () => AcademicSubscription(universityId: source.id, year: preview.year),
    );
    subscription
      ..enabled = true
      ..owner = _ownerKey(_operationAccount)
      ..year = preview.year
      ..followCurrentYear = preview.year >= _now().year
      ..lastAttempt = _now();
    // Exclusions matching this preview are replaced by the user's choice;
    // ones for events absent from the feed are kept.
    final resolved = _resolveExcluded(preview.events, subscription);
    final feedIds = {for (final event in preview.events) event.sourceId};
    final snapshotIds = {
      for (final snapshot in subscription.excludedEvents) snapshot.sourceId,
    };
    final legacy = {
      for (final id in subscription.excluded)
        if (!snapshotIds.contains(id) && !feedIds.contains(id)) id,
    };
    subscription.excludedEvents = [
      for (var j = 0; j < subscription.excludedEvents.length; j++)
        if (!resolved.snapshots.containsKey(j)) subscription.excludedEvents[j],
      for (final event in preview.events)
        if (!selected.contains(event.sourceId)) event,
    ];
    subscription.excluded = {
      ...legacy,
      for (final snapshot in subscription.excludedEvents) snapshot.sourceId,
    };
    await _saveOrRestore(generation, source.id, before);
    try {
      result = await _apply(
        source,
        subscription,
        preview.events,
        generation,
        initialColor: colorValue,
        supplementMissing: preview.supplementMissing,
      );
    } on Object {
      _check(generation);
      subscription.failed = true;
      await _store.save(_subscriptions, generation);
      rethrow;
    }
  });

  /// Moves a subscription that follows the calendar on to this year. One
  /// imported ahead for next year keeps that year until it has passed; older
  /// versions pinned it there, so any pinned year not yet past follows too.
  void _followYear(AcademicSubscription subscription) {
    final year = _now().year;
    if (subscription.year >= year) {
      subscription.followCurrentYear = true;
    } else if (subscription.followCurrentYear) {
      subscription.year = year;
    }
  }

  Future<void> refresh(String universityId) => _run((generation) async {
    final source = sources.firstWhere((source) => source.id == universityId);
    final subscription = _subscriptions[universityId]!;
    _requireManageable(universityId);
    final before = subscription.toJson();
    // An explicit refresh adopts an ownerless or signed-out subscription.
    subscription.owner = _ownerKey(_operationAccount);
    subscription.lastAttempt = _now();
    _followYear(subscription);
    // Unsaved owner, attempt time or year must not throttle or redirect a
    // later refresh in this session.
    await _saveOrRestore(generation, universityId, before);
    try {
      final events = await source.fetch(subscription.year);
      _check(generation);
      result = await _apply(
        source,
        subscription,
        events,
        generation,
        supplementMissing: _supplementMissing(source),
      );
    } on Object {
      _check(generation);
      subscription.failed = true;
      await _store.save(_subscriptions, generation);
      rethrow;
    }
  });

  /// Lifecycle-triggered, no timer/polling; failed attempts are throttled too.
  Future<void> refreshIfDue() async {
    if (busy || _storageError || _disposed) return;
    for (final source in sources) {
      final subscription = _subscriptions[source.id];
      if (subscription == null || !subscription.enabled) continue;
      // Automatic refresh runs only what this account (or, signed out, this
      // device) imported; ownerless legacy entries wait for an explicit
      // refresh, even while signed out.
      final owner = subscription.owner;
      if (owner == null || owner != _ownerKey(_account())) continue;
      final previous = subscription.lastAttempt;
      final now = _now();
      final yearChanged =
          subscription.followCurrentYear && subscription.year < now.year;
      // Once per local calendar day; a future timestamp (clock or zone
      // correction) must not suppress refreshes.
      if (!yearChanged &&
          previous != null &&
          !previous.isAfter(now) &&
          DateUtils.isSameDay(previous, now)) {
        continue;
      }
      try {
        await refresh(source.id);
      } on Object {
        // Keep the calendar usable; settings retain the failure status.
      }
    }
  }

  Future<AcademicResult> _apply(
    AcademicSource source,
    AcademicSubscription subscription,
    List<AcademicEvent> events,
    int generation, {
    int? initialColor,
    bool supplementMissing = false,
  }) async {
    _check(generation);
    if (events.isEmpty) throw const FormatException('No academic records');
    final id = categoryId(source.id);
    var category = _settings
        .load()
        .categories
        .where((c) => c.id == id)
        .firstOrNull;
    if (category == null) {
      category = await _settings.ensureCategory(
        EventCategory(
          id: id,
          label: source.name,
          colorValue: initialColor ?? EventCategory.basic.colorValue,
        ),
      );
      _check(generation);
      await _sync.queueSettingsBackup();
    }
    _check(generation);
    final deviceId = await _settings.deviceId();
    _check(generation);
    final now = _now();
    final resolved = _resolveExcluded(events, subscription);
    final excluded = resolved.events;
    // Matched exclusions follow the feed's current ID and dates; legacy
    // ID-only exclusions gain a snapshot.
    final snapshotIds = {
      for (final snapshot in subscription.excludedEvents) snapshot.sourceId,
    };
    subscription.excludedEvents = [
      for (var j = 0; j < subscription.excludedEvents.length; j++)
        resolved.snapshots.containsKey(j)
            ? events[resolved.snapshots[j]!]
            : subscription.excludedEvents[j],
      for (final i in excluded)
        if (!resolved.snapshots.containsValue(i) &&
            !snapshotIds.contains(events[i].sourceId))
          events[i],
    ];
    subscription.excluded = {
      for (final id in subscription.excluded)
        if (!snapshotIds.contains(id)) id,
      for (final snapshot in subscription.excludedEvents) snapshot.sourceId,
    };
    // Local IDs are assigned over the whole feed first, so an excluded event
    // still holds its imported row and no other event can take that row.
    final excludedEvents = Set<AcademicEvent>.identity()
      ..addAll([for (final i in excluded) events[i]]);
    final external = {
      for (final entry in _localIds(
        source.id,
        events,
        subscription.baselines,
        subscription.excludedEvents,
      ).entries)
        if (!excludedEvents.contains(entry.value)) entry.key: entry.value,
    };
    final candidates = [
      for (final entry in external.entries)
        CalendarEvent(
          id: entry.key,
          title: entry.value.title,
          startAt: entry.value.start,
          endAt: entry.value.end,
          allDay: true,
          category: category,
          colorValue: category.colorValue,
          url: entry.value.url,
          createdAt: now,
          updatedAt: now,
          deviceId: deviceId,
        ),
    ];
    final newIds = <String>{};
    subscription.managedIds.addAll(external.keys);
    await _store.save(_subscriptions, generation);
    final unchanged = <String>{};
    var preserved = 0;
    // Sync compaction drops deleted rows and keeps only a deletion record.
    // Neither such a record (checked inside each write transaction below) nor
    // a vanished row imported before may be re-imported, or the user's
    // deletion would return and re-upload.
    final importing = <CalendarEvent>[];
    for (final candidate in candidates) {
      if (subscription.baselines.containsKey(candidate.id) &&
          await _repository.findById(candidate.id) == null) {
        preserved++;
        unchanged.add(candidate.id);
      } else {
        importing.add(candidate);
      }
    }
    _check(generation);
    final recordedDeletions = <String>{};
    final saved = await _commands.importBatch(
      importing,
      isCurrent: () => _isCurrentIgnoringBlock(generation),
      skippedDeleted: recordedDeletions,
      resolveLatest: (local, incoming) {
        _check(generation);
        if (local == null) {
          newIds.add(incoming.id);
          return incoming;
        }
        final baseline = subscription.baselines[incoming.id];
        final remote = external[incoming.id]!;
        // A deleted or locally edited source stays under the user's control.
        // On another device with no baseline, only an exact match is adopted.
        if (local.isDeleted || !_matches(local, baseline ?? remote)) {
          preserved++;
          unchanged.add(incoming.id);
          return null;
        }
        if (_matches(local, remote)) {
          unchanged.add(incoming.id);
          return null;
        }
        // The previous row for this id still exists in the feed under another
        // id: the feed was reordered or shifted, not edited. Moving this row's
        // personal state onto a different date would swap user data.
        if (baseline != null &&
            external.entries.any(
              (entry) =>
                  entry.key != incoming.id &&
                  _sameSource(entry.value, baseline),
            )) {
          preserved++;
          unchanged.add(incoming.id);
          return null;
        }
        return local.copyWith(
          title: incoming.title,
          startAt: incoming.startAt,
          endAt: incoming.endAt,
          url: incoming.url,
        );
      },
    );
    // Without these baselines an update could later mistake a saved row for a
    // user edit, or lose its link to a corrected source ID and duplicate it.
    _checkAccount(generation);
    preserved += recordedDeletions.length;
    unchanged.addAll(recordedDeletions);
    for (final id in {...saved, ...unchanged}) {
      subscription.baselines[id] = external[id]!;
    }
    final failed = candidates.length - saved.length - unchanged.length;
    subscription.failed = failed > 0;
    if (failed == 0) subscription.lastSuccess = _now();
    await _store.save(_subscriptions, generation);
    return AcademicResult(
      added: saved.intersection(newIds).length,
      updated: saved.difference(newIds).length,
      preserved: preserved,
      failed: failed,
      supplementMissing: supplementMissing,
    );
  }

  /// Maps feed events to local event IDs. Occurrence-numbered source IDs
  /// shift when a same-title event is inserted earlier in the year, so an
  /// event identical to an imported baseline keeps that baseline's row first.
  /// The rest reuse the row last imported for the same source record (so a
  /// date correction updates it), else the row of a record the school
  /// corrected under a new source ID (see [_corrections]), else their own ID,
  /// or a start-dated ID when that row already represents another event.
  static Map<String, AcademicEvent> _localIds(
    String universityId,
    List<AcademicEvent> events,
    Map<String, AcademicEvent> baselines,
    List<AcademicEvent> excludedEvents,
  ) {
    final result = <String, AcademicEvent>{};
    final unmatched = <AcademicEvent>[];
    for (final event in events) {
      final baseline = baselines.entries
          .where(
            (entry) =>
                !result.containsKey(entry.key) &&
                _sameSource(entry.value, event),
          )
          .firstOrNull;
      if (baseline == null) {
        unmatched.add(event);
      } else {
        result[baseline.key] = event;
      }
    }
    // Source IDs that embed dates or titles change when the school corrects
    // them; such an event takes over the row of the record it replaced.
    final feedIds = {for (final event in events) event.sourceId};
    final vanished = [
      for (final entry in baselines.entries)
        if (!result.containsKey(entry.key) &&
            !feedIds.contains(entry.value.sourceId))
          entry,
    ];
    final orphans = [
      for (final event in unmatched)
        if (!baselines.values.any((b) => b.sourceId == event.sourceId)) event,
    ];
    // A vanished exclusion is a candidate too, so an event that may be the
    // excluded record never takes an imported row.
    final corrected = _corrections(orphans, [
      for (final entry in vanished) entry.value,
      for (final snapshot in excludedEvents)
        if (!feedIds.contains(snapshot.sourceId) &&
            !events.any((event) => _sameSource(event, snapshot)))
          snapshot,
    ]);
    final adopted = Set<AcademicEvent>.identity();
    for (final MapEntry(key: orphan, value: record) in corrected.entries) {
      if (record < vanished.length) {
        result[vanished[record].key] = orphans[orphan];
        adopted.add(orphans[orphan]);
      }
    }
    for (final event in unmatched) {
      if (adopted.contains(event)) continue;
      var id = event.dailyId(universityId);
      // A date correction keeps the row last imported for this source record,
      // including one that was given a start-dated ID after a shift.
      final linked = baselines.entries
          .where(
            (entry) =>
                !result.containsKey(entry.key) &&
                entry.value.sourceId == event.sourceId,
          )
          .toList();
      final own = linked.where((entry) => entry.key == id).firstOrNull;
      if ((own ?? linked.firstOrNull) case final entry?) id = entry.key;
      for (var attempt = 0; result.containsKey(id); attempt++) {
        id = AcademicEvent(
          sourceId:
              '${event.sourceId}@${event.start.toIso8601String()}#$attempt',
          title: event.title,
          start: event.start,
          end: event.end,
          url: event.url,
        ).dailyId(universityId);
      }
      result[id] = event;
    }
    return result;
  }

  /// Feed events the user excluded, with the snapshot each matched
  /// (snapshot index to feed index). An identical snapshot matches first, the
  /// same source ID preferred, so a shifted occurrence ID never moves an
  /// exclusion onto another event. A remaining event keeps an exclusion by
  /// source ID (a date correction, or IDs saved before snapshots) unless it is
  /// identical to an imported baseline.
  static ({Set<int> events, Map<int, int> snapshots}) _resolveExcluded(
    List<AcademicEvent> feed,
    AcademicSubscription subscription,
  ) {
    final snapshots = subscription.excludedEvents;
    final events = <int>{};
    final matches = <int, int>{};
    void match(bool Function(AcademicEvent snapshot, AcademicEvent e) test) {
      for (var i = 0; i < feed.length; i++) {
        if (events.contains(i)) continue;
        for (var j = 0; j < snapshots.length; j++) {
          if (!matches.containsKey(j) && test(snapshots[j], feed[i])) {
            events.add(i);
            matches[j] = i;
            break;
          }
        }
      }
    }

    match((s, e) => s.sourceId == e.sourceId && _sameSource(s, e));
    match(_sameSource);
    final snapshotIds = {for (final s in snapshots) s.sourceId};
    for (var i = 0; i < feed.length; i++) {
      if (events.contains(i)) continue;
      final event = feed[i];
      if (subscription.baselines.values.any((b) => _sameSource(b, event))) {
        continue;
      }
      for (var j = 0; j < snapshots.length; j++) {
        if (!matches.containsKey(j) &&
            snapshots[j].sourceId == event.sourceId) {
          events.add(i);
          matches[j] = i;
          break;
        }
      }
      if (!events.contains(i) &&
          subscription.excluded.contains(event.sourceId) &&
          !snapshotIds.contains(event.sourceId)) {
        events.add(i);
      }
    }
    // An exclusion follows its record when the school corrected it under a
    // new source ID; a vanished imported record is a candidate too, so a
    // corrected imported event is never taken for the excluded one.
    final feedIds = {for (final e in feed) e.sourceId};
    final orphans = [
      for (var i = 0; i < feed.length; i++)
        if (!events.contains(i) &&
            !snapshotIds.contains(feed[i].sourceId) &&
            !subscription.baselines.values.any(
              (b) => b.sourceId == feed[i].sourceId || _sameSource(b, feed[i]),
            ))
          i,
    ];
    final free = [
      for (var j = 0; j < snapshots.length; j++)
        if (!matches.containsKey(j) && !feedIds.contains(snapshots[j].sourceId))
          j,
    ];
    final corrected = _corrections(
      [for (final i in orphans) feed[i]],
      [
        for (final j in free) snapshots[j],
        for (final b in subscription.baselines.values)
          if (!feedIds.contains(b.sourceId) &&
              !feed.any((e) => _sameSource(b, e)))
            b,
      ],
    );
    for (final MapEntry(key: orphan, value: record) in corrected.entries) {
      if (record < free.length) {
        events.add(orphans[orphan]);
        matches[free[record]] = orphans[orphan];
      }
    }
    return (events: events, snapshots: matches);
  }

  /// Pairs feed events that match no earlier record ([orphans]) with records
  /// that vanished from the feed ([previous]) when the school most likely
  /// corrected one into the other: the same title starting in the same year
  /// (a date correction), or the same dates and the same title once spaces
  /// and bracketed notes are ignored (a title correction such as "개강일" to
  /// "개강(개시)일"; an unrelated event on the same dates is no correction).
  /// A pair is made only when, counting both kinds together, it is the sole
  /// candidate on both sides; otherwise nothing is linked, so personal state
  /// never moves to a different event.
  static Map<int, int> _corrections(
    List<AcademicEvent> orphans,
    List<AcademicEvent> previous,
  ) {
    String core(String title) =>
        title.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]|\s'), '');
    bool corrected(AcademicEvent a, AcademicEvent b) =>
        (a.title == b.title && a.start.year == b.start.year) ||
        (a.start == b.start &&
            a.end == b.end &&
            core(a.title) == core(b.title));
    final candidates = [
      for (final orphan in orphans)
        [
          for (var j = 0; j < previous.length; j++)
            if (corrected(orphan, previous[j])) j,
        ],
    ];
    final claims = <int, int>{};
    for (final found in candidates) {
      for (final j in found) {
        claims.update(j, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return {
      for (var i = 0; i < orphans.length; i++)
        if (candidates[i].length == 1 && claims[candidates[i].single] == 1)
          i: candidates[i].single,
    };
  }

  /// Source IDs of [events] that the saved subscription excludes; used to
  /// pre-select a preview.
  Set<String> excludedSourceIds(
    String universityId,
    List<AcademicEvent> events,
  ) {
    final subscription = _subscriptions[universityId];
    if (subscription == null) return const {};
    final resolved = _resolveExcluded(events, subscription);
    return {for (final i in resolved.events) events[i].sourceId};
  }

  static bool _sameSource(AcademicEvent a, AcademicEvent b) =>
      a.title == b.title && a.start == b.start && a.end == b.end;

  static bool _matches(CalendarEvent local, AcademicEvent baseline) =>
      local.title == baseline.title &&
      local.startAt == baseline.start &&
      local.endAt == baseline.end &&
      local.allDay &&
      !local.isRecurring &&
      local.url == baseline.url;

  Future<void> setEnabled(String universityId, bool enabled) =>
      _run((generation) async {
        _requireManageable(universityId);
        final subscription = _subscriptions[universityId]!;
        final before = subscription.toJson();
        subscription.enabled = enabled;
        // Reconnecting an ownerless or signed-out subscription adopts it, so
        // automatic refresh resumes for this account.
        if (enabled) subscription.owner = _ownerKey(_operationAccount);
        // Memory follows storage so refresh never acts on an unsaved change.
        await _saveOrRestore(generation, universityId, before);
      });

  Future<void> removeImported(String universityId) => _run((generation) async {
    // Another account's imported events stay intact and are not tombstoned.
    _requireManageable(universityId);
    final subscription = _subscriptions[universityId]!;
    final before = subscription.toJson();
    // Provenance IDs, not category/title matching: never remove personal events.
    for (final id in subscription.managedIds) {
      _check(generation);
      final local = await _repository.findById(id);
      if (local != null && !local.isDeleted) {
        subscription.pendingRemovals.add(id);
      }
    }
    _check(generation);
    subscription.enabled = false;
    // Recorded first, so a row tombstoned before a failed reminder, alarm or
    // sync follow-up is deleted again (follow-ups included) on retry.
    await _saveOrRestore(generation, universityId, before);
    try {
      for (final id in subscription.pendingRemovals.toList()) {
        _check(generation);
        await _commands.delete(
          id,
          isCurrent: () => _isCurrentIgnoringBlock(generation),
        );
        _checkAccount(generation);
        subscription.pendingRemovals.remove(id);
      }
    } finally {
      if (_isCurrentIgnoringBlock(generation)) {
        try {
          await _store.save(_subscriptions, generation);
        } on Object {
          // Unsaved progress only repeats completed deletions on retry.
        }
      }
    }
  });

  @override
  void dispose() {
    _disposed = true;
    _store.removeListener(_reset);
    for (final source in sources) {
      source.close();
    }
    super.dispose();
  }
}
