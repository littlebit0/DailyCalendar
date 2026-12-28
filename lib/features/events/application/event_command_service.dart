import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:uuid/uuid.dart';

import '../../../core/analytics/product_analytics.dart';
import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/detached_occurrence_id.dart';
import '../../../core/calendar/recurring_event_edit.dart';
import '../data/recurrence_expander.dart';
import '../../../core/notifications/local_notification_service.dart'
    show runNotificationReconciliation;
import '../../../core/notifications/notification_service.dart';
import '../../../core/alarms/alarm_service.dart';
import '../../../core/settings/settings_repository.dart';
import '../../../core/sync/sync_service.dart';
import '../../../core/sync/sync_version.dart';
import '../../../core/time/korea_time.dart';
import '../domain/calendar_event.dart';
import '../domain/event_draft.dart';
import '../domain/event_category.dart';
import '../domain/event_deletion.dart';
import '../domain/event_repository.dart';
import '../domain/recurrence_rule.dart';

enum RecurringMoveScope { onlyThis, future }

class RecurringMoveResult {
  const RecurringMoveResult(this.event, {required this.followUpFailed});
  final CalendarEvent event;
  // The database commit succeeded even if a platform/network follow-up failed.
  final bool followUpFailed;
}

/// A required update was detected before this event change was written.
class EventWritesBlocked implements Exception {
  const EventWritesBlocked();
}

/// The event was deleted, or is no longer the kind of event that was being
/// changed, by the time the change was written. Nothing was saved.
class EventEditTargetGone implements Exception {
  const EventEditTargetGone();
}

/// The same for a repeating event: its series or that occurrence changed. Not
/// any [StateError], which can also be a failed write (#1375).
class RecurringEditTargetGone extends StateError
    implements EventEditTargetGone {
  RecurringEditTargetGone(super.message);
}

/// A delete whose caller went stale before its tombstone was written.
class _DeleteCancelled implements Exception {
  const _DeleteCancelled();
}

class EventCommandService {
  EventCommandService({
    required EventRepository repository,
    required SettingsRepository settingsRepository,
    required NotificationService notificationService,
    AlarmService alarmService = const UnsupportedAlarmService(),
    required SyncService syncService,
    ProductAnalytics analytics = const NoopProductAnalytics(),
    Future<void> Function()? onEventsChanged,
    void Function()? onFollowUpFailure,
    Future<void> Function()? askForNotificationPermission,
    bool Function()? blocked,
    KoreaTime? clock,
    Uuid? uuid,
  }) : _repository = repository,
       _settingsRepository = settingsRepository,
       _notificationService = notificationService,
       _alarmService = alarmService,
       _syncService = syncService,
       _analytics = analytics,
       _onEventsChanged = onEventsChanged,
       _onFollowUpFailure = onFollowUpFailure,
       _askForNotificationPermission = askForNotificationPermission,
       _blocked = blocked,
       _clock = clock ?? const KoreaTime(),
       _uuid = uuid ?? const Uuid();

  final EventRepository _repository;
  final SettingsRepository _settingsRepository;
  final NotificationService _notificationService;
  final AlarmService _alarmService;
  final SyncService _syncService;
  final ProductAnalytics _analytics;
  final Future<void> Function()? _onEventsChanged;
  final void Function()? _onFollowUpFailure;
  final Future<void> Function()? _askForNotificationPermission;
  final bool Function()? _blocked;
  final KoreaTime _clock;
  final Uuid _uuid;
  Future<void> _categoryUpdateTail = Future<void>.value();
  static final _recurringEffectTails = Expando<Future<void>>();

  /// Screens check before they start; this covers a release found while a
  /// change is already waiting on a lookup, right before the database write.
  /// Resolvers call it too: an atomic merge reads its rows before resolving,
  /// and throwing there rolls that transaction back.
  void _requireWritable() {
    if (_blocked?.call() ?? false) throw const EventWritesBlocked();
  }

  Future<T> _serializeRecurringEffects<T>(Future<T> Function() action) {
    final previous = _recurringEffectTails[_repository] ?? Future<void>.value();
    final operation = previous.then((_) => action());
    _recurringEffectTails[_repository] = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  /// [id] lets a caller that persisted the identity first retry safely.
  Future<CalendarEvent> create(EventDraft draft, {String? id}) async {
    final now = _clock.now();
    final event = draft.toEvent(
      id: id ?? _uuid.v4(),
      now: now,
      deviceId: await _settingsRepository.deviceId(),
    );
    await save(event);
    return event;
  }

  /// [editDraft] marks an editor save of an existing event: the draft is
  /// applied to the latest stored row inside the write transaction, so changes
  /// made while the editor was open (completion, deletion) are not undone.
  /// [change] does the same for a change that is not a whole draft, such as a
  /// move. Both throw [EventEditTargetGone] when that row was deleted
  /// meanwhile, and [editDraft] also when it became a repeating event.
  Future<void> save(
    CalendarEvent event, {
    bool preserveCategory = false,
    EventDraft? editDraft,
    CalendarEvent Function(CalendarEvent latest)? change,
  }) async {
    final stopwatch = Stopwatch()..start();
    var updated = event
        .copyWith(updatedAt: _clock.now(), syncStatus: 'pending')
        .normalizeAllDayBounds();
    CalendarEvent? existing;
    try {
      existing = await _repository.findById(updated.id);
      if (preserveCategory && existing != null) {
        updated = updated.copyWith(
          category: _resolveStoredCategory(existing.category),
          colorValue: existing.colorValue,
        );
      }
      if (!_isCurrentOwner(existing?.lms != null ? existing! : updated)) return;
      _requireWritable();
      // Persist intent before the database write so process termination cannot
      // lose recovery. Replay always rereads the database, never the draft.
      await _settingsRepository.stageEventFollowUp(
        updated.id,
        _uuid.v4(),
        _combinedReminderMinutes(existing, updated),
      );
      if (existing?.lms != null || event.lms != null) {
        if (existing == null ||
            existing.isDeleted ||
            !_isCurrentOwner(existing)) {
          return;
        }
        _requireWritable();
        final mutations = await _repository.mergeRestoredEventsAtomically(
          [updated],
          resolve: (latest, edited) {
            _requireWritable();
            if (latest == null) {
              throw StateError('LMS 일정이 삭제되었습니다. 다시 확인해 주세요.');
            }
            if (latest.isDeleted || !_isCurrentOwner(latest)) return latest;
            // The editor may have opened before the LMS refreshed its title,
            // deadline or status. Only personal editor fields come from it.
            return _withLmsSource(
              edited.copyWith(
                completed: latest.completed,
                category: preserveCategory
                    ? _resolveStoredCategory(latest.category)
                    : edited.category,
                colorValue: preserveCategory
                    ? latest.colorValue
                    : edited.colorValue,
              ),
              latest,
            ).copyWith(updatedAt: _nextChange(latest), syncStatus: 'pending');
          },
        );
        if (mutations.isEmpty) return;
        existing = mutations.single.previous;
        updated = mutations.single.current;
      } else if (editDraft != null || change != null) {
        if (!_isCurrentOwner(updated)) return;
        _requireWritable();
        final now = updated.updatedAt;
        var mutations = const <EventRestoreMutation>[];
        Future<void> write() async {
          CalendarEvent? completedDay;
          late DateTime completedStart;
          mutations = await _repository.mergeRestoredEventsAtomically(
            [updated],
            resolve: (latest, _) {
              _requireWritable();
              if (latest == null || latest.isDeleted) {
                throw const EventEditTargetGone();
              }
              if (!_isCurrentOwner(latest)) return latest;
              // Only an event that did not repeat is edited this way. Its draft
              // would drop the days the series now leaves out (#1440).
              if (editDraft != null && latest.recurrence.isRepeating) {
                throw const EventEditTargetGone();
              }
              var merged = change?.call(latest) ?? editDraft!.applyTo(latest);
              if (preserveCategory) {
                merged = merged.copyWith(
                  category: _resolveStoredCategory(latest.category),
                  colorValue: latest.colorValue,
                );
              }
              final split = splitCompletedDay(latest, merged);
              if (split != null) {
                merged = split.series;
                completedDay = split.completed;
                completedStart = latest.startAt;
              }
              return merged.copyWith(
                updatedAt: _nextChange(latest),
                syncStatus: 'pending',
              );
            },
          );
          final done = completedDay;
          if (done == null) return;
          // Stored the way completing one occurrence stores it. The ID holds the
          // start that was completed: another device can give the same event
          // another time, and both must write the same row.
          final id = await _detachedId(done.id, completedStart, next: true);
          await _settingsRepository.stageEventFollowUp(
            id,
            _uuid.v4(),
            done.reminderMinutesBeforeList,
          );
          _requireWritable();
          await _repository.save(
            done
                .copyWith(
                  id: id,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: 'pending',
                )
                .normalizeAllDayBounds(),
          );
        }

        // Only a draft that repeats can add the completed day's row.
        editDraft?.recurrence.isRepeating ?? false
            ? await _inTransaction(write)
            : await write();
        if (mutations.isEmpty) return;
        existing = mutations.single.previous;
        updated = mutations.single.current;
      } else {
        if (!_isCurrentOwner(updated)) return;
        _requireWritable();
        updated = updated.copyWith(updatedAt: _nextChange(existing));
        await _repository.save(updated);
      }
    } on Object catch (error) {
      _recordMutation(
        existing == null
            ? AnalyticsOperation.create
            : AnalyticsOperation.update,
        stopwatch,
        error: error,
      );
      rethrow;
    }
    _recordMutation(
      existing == null ? AnalyticsOperation.create : AnalyticsOperation.update,
      stopwatch,
    );
    // From here the write succeeded: failures must not keep the draft in the
    // input or invite another create with a fresh ID.
    await _askForPermissions(updated);
    final followUpWatch = Stopwatch()..start();
    final succeeded = await retryPendingFollowUps(
      allowImmediate: _remindsAnew(existing, updated),
    );
    unawaited(
      _analytics
          .record(
            AnalyticsRecord.eventSave(
              existing == null
                  ? AnalyticsOperation.create
                  : AnalyticsOperation.update,
              succeeded: succeeded,
              durationMs: followUpWatch.elapsedMilliseconds,
              phase: AnalyticsSavePhase.followUp,
            ),
          )
          .catchError((_) {}),
    );
  }

  /// Asks before scheduling: iOS and macOS refuse a reminder without the
  /// permission. The event is already stored, whatever the answer is.
  Future<void> _askForPermissions(CalendarEvent event) async {
    if (event.isDeleted || event.completed) return;
    try {
      if (event.reminderMinutesBeforeList.isNotEmpty || event.showDday) {
        await _askForNotificationPermission?.call();
      }
      if (event.alarmEnabled &&
          await _alarmService.authorizationState() ==
              AlarmAuthorizationState.notDetermined) {
        await _alarmService.requestAuthorization();
      }
    } on Object {
      // Scheduling reports what does not work without the permission.
    }
  }

  /// Whether a save may show a reminder that is already due right away: a new
  /// event, or one whose times or reminders changed. A new title or memo is no
  /// reason to remind again (#1502).
  static bool _remindsAnew(CalendarEvent? existing, CalendarEvent updated) =>
      existing == null ||
      existing.isDeleted ||
      existing.startAt != updated.startAt ||
      existing.allDay != updated.allDay ||
      existing.recurrence.frequency != updated.recurrence.frequency ||
      existing.recurrence.interval != updated.recurrence.interval ||
      existing.recurrence.detailsJson != updated.recurrence.detailsJson ||
      !setEquals(
        existing.reminderMinutesBeforeList.toSet(),
        updated.reminderMinutesBeforeList.toSet(),
      );

  Future<bool> retryPendingFollowUps({
    bool allowImmediate = false,
  }) => _serializeRecurringEffects(() async {
    var failed = false;
    Future<void> attempt(Future<void> Function() effect) async {
      try {
        await effect();
      } on Object {
        failed = true;
      }
    }

    await attempt(() async {
      final entries = _settingsRepository.pendingEventFollowUps();
      final tokens = <String, String>{};
      final shared = <String, Set<String>>{};
      final failedIds = <String>{};
      for (final entry in entries.entries) {
        var entryFailed = false;
        Future<void> run(Future<void> Function() effect) async {
          try {
            await effect();
          } on Object {
            entryFailed = true;
          }
        }

        await run(() async {
          final record = entry.value as Map;
          final token = record['token'] as String;
          final stages = List<String>.from(record['stages'] as List);
          // A recovered general reminder must again coordinate with its alarm.
          if (stages.contains('notification') && !stages.contains('alarm')) {
            stages.add('alarm');
          }
          Future<void> stage(
            String name,
            Future<void> Function() effect,
          ) async {
            if (!stages.contains(name)) return;
            await run(() async {
              final latest = await _repository.findById(entry.key);
              if (latest != null && !_isCurrentOwner(latest)) {
                entryFailed = true;
                return;
              }
              await effect();
              await _settingsRepository.completeEventFollowUpStages({
                entry.key: token,
              }, name);
            });
          }

          // A missing row was compacted into the deletion log or cleared; its
          // remaining cleanup still runs before the record is acknowledged.
          final event = await _repository.findById(entry.key);
          // Retain another owner's pending work without touching that account.
          if (event != null && !_isCurrentOwner(event)) return;
          await stage('notification', () async {
            await _notificationService.cancelEventReminder(
              entry.key,
              reminderMinutesBeforeList: normalizeReminderMinutes([
                ...(record['reminders'] as List).whereType<int>(),
                ...?event?.reminderMinutesBeforeList,
              ]),
            );
            if (event != null &&
                !event.isDeleted &&
                !event.completed &&
                _isCurrentOwner(event)) {
              await _notificationService.scheduleEventReminder(
                event,
                allowImmediate: allowImmediate,
              );
            }
          });
          await stage('alarm', () async {
            if (event != null && !_isCurrentOwner(event)) return;
            if (event != null && !event.isDeleted && !event.completed) {
              if (record['reconcileAlarm'] == true) {
                await reconcileEventAlarm(_alarmService, event);
              } else {
                await _alarmService.scheduleEventAlarm(event);
              }
            } else {
              await _alarmService.cancelEventAlarm(entry.key);
            }
          });
          await stage('sync', () async {
            // The deletion log already carries a compacted tombstone.
            if (event == null || !_isCurrentOwner(event)) return;
            if (event.isDeleted) {
              await _syncService.queueEventDelete(event.id);
            } else {
              await _syncService.queueEventUpsert(event);
            }
          });
          if (event != null && !_isCurrentOwner(event)) return;
          tokens[entry.key] = token;
          for (final name in stages) {
            (shared[name] ??= {}).add(entry.key);
          }
        });
        if (entryFailed) failedIds.add(entry.key);
      }

      // The briefing and the widgets are rebuilt as a whole, so all entries
      // share one run of each (#1352).
      Future<void> sharedStage(
        String name,
        Future<void> Function() effect,
      ) async {
        final done = <String, String>{};
        try {
          for (final id in shared[name] ?? const <String>{}) {
            final latest = await _repository.findById(id);
            if (latest != null && !_isCurrentOwner(latest)) {
              failedIds.add(id);
            } else {
              done[id] = tokens[id]!;
            }
          }
          if (done.isEmpty) return;
          await effect();
          await _settingsRepository.completeEventFollowUpStages(done, name);
        } on Object {
          failedIds.addAll(shared[name]!);
        }
      }

      await sharedStage('briefing', _rescheduleMorningBriefingIfNeeded);
      await sharedStage('widgets', () async {
        await _onEventsChanged?.call();
      });
      failed = failedIds.isNotEmpty;
      tokens.removeWhere((id, _) => failedIds.contains(id));
      if (tokens.isNotEmpty) {
        await _settingsRepository.acknowledgeEventFollowUps(tokens);
      }
    });
    if (failed) {
      try {
        _onFollowUpFailure?.call();
      } on Object {
        /* DB success is final. */
      }
    }
    return !failed;
  });

  /// Moves a single event as it is stored now, so edits made while it was
  /// being dragged are kept. Throws [EventEditTargetGone] when it was deleted
  /// or became a repeating event meanwhile.
  Future<CalendarEvent> moveEvent(
    CalendarEvent event,
    CalendarEvent Function(CalendarEvent latest) shift,
  ) async {
    var moved = shift(event);
    await save(
      moved,
      change: (latest) {
        if (latest.recurrence.isRepeating || !calendarEventCanMove(latest)) {
          throw const EventEditTargetGone();
        }
        return moved = shift(latest);
      },
    );
    return moved;
  }

  /// Moves every occurrence of the series the way [occurrence] moves to
  /// [targetStart]. Throws [EventEditTargetGone] when the series no longer has
  /// that occurrence: moving it again would shift the series twice.
  Future<void> moveRecurringSeries({
    required CalendarEvent occurrence,
    required DateTime targetStart,
  }) => save(
    occurrence.copyWith(clearOccurrenceId: true),
    change: (latest) {
      if (!latest.recurrence.isRepeating ||
          !calendarEventCanMove(latest) ||
          !_hasOccurrenceAt(latest, occurrence.startAt)) {
        throw const EventEditTargetGone();
      }
      return moveCalendarSeries(
        latest,
        occurrenceStart: occurrence.startAt,
        targetStart: targetStart,
      );
    },
  );

  bool _hasOccurrenceAt(CalendarEvent series, DateTime start) =>
      RecurrenceExpander()
          .expand(series, start, start.add(const Duration(microseconds: 1)))
          .any((item) => item.startAt == start);

  Future<RecurringMoveResult> moveRecurringOccurrence({
    required CalendarEvent occurrence,
    required DateTime targetStart,
    required RecurringMoveScope scope,
    EventDraft? draft,
  }) async {
    late DateTime now;
    final deviceId = await _settingsRepository.deviceId();
    CalendarEvent? source;
    CalendarEvent? moved;
    CalendarEvent? shiftedDay;
    bool available = false;
    CalendarEvent leftOf(CalendarEvent series) {
      if (scope == RecurringMoveScope.onlyThis) {
        return excludingOccurrence(series, occurrence.startAt);
      }
      final ended = endingRecurringSeriesBefore(series, occurrence.startAt);
      // The excluded day hides nothing after the end. It tells the sync that a
      // new series went on from here; a deletion or an edit to a single event
      // leaves no such day.
      return draft?.recurrence.isRepeating ?? true
          ? excludingOccurrence(ended, occurrence.startAt)
          : ended;
    }

    // Whether [event], which has the ID of the occurrence, is what this request
    // made before. A completion that was undone has that ID too (#1580).
    bool isStored(CalendarEvent event) {
      if (scope == RecurringMoveScope.future &&
          (draft?.recurrence.isRepeating ?? true)) {
        return event.recurrence.isRepeating;
      }
      return _sameContent(
        event,
        draft == null
            ? shiftCalendarEventToStart(
                event,
                targetStart,
              ).copyWith(recurrence: const RecurrenceRule())
            : applyRecurringEventDraft(
                latest: event,
                occurrence: occurrence,
                draft: draft,
                scope: RecurringEditScope.onlyThis,
              ),
      );
    }

    _requireWritable();
    // The ID is chosen and used in one transaction, and stable across retries:
    // once the occurrence left the series, its last ID is the one already stored.
    await _inTransaction(() async {
      final stored = await _repository.findById(occurrence.id);
      final movedId = await _detachedId(
        occurrence.id,
        occurrence.startAt,
        next: _isAvailable(stored, occurrence.startAt),
      );
      // Journaled before the write, as in save (#1356).
      for (final (id, event) in [
        (occurrence.id, stored),
        (movedId, occurrence),
      ]) {
        if (event == null) continue;
        await _settingsRepository.stageEventFollowUp(
          id,
          _uuid.v4(),
          event.reminderMinutesBeforeList,
        );
      }
      _requireWritable();
      final placeholder = occurrence.copyWith(
        id: movedId,
        clearOccurrenceId: true,
      );
      await _repository.mergeRestoredEventsAtomically(
        // A purged series can still have the detached row a retry is after.
        [if (stored != null) occurrence, placeholder],
        resolve: (latest, incoming) {
          _requireWritable();
          if (incoming.id == occurrence.id) {
            if (latest != null && latest.isDeleted && _isCurrentOwner(latest)) {
              // Moving the last occurrences away deletes the series (#1347), so
              // a retry finds it deleted; the detached row resolves it below.
              return source = latest;
            }
            if (latest == null ||
                !calendarEventCanMove(latest) ||
                !_isCurrentOwner(latest) ||
                !latest.recurrence.isRepeating) {
              throw RecurringEditTargetGone('반복 일정이 변경되었습니다. 다시 확인해 주세요.');
            }
            source = latest;
            available = _hasOccurrenceAt(latest, occurrence.startAt);
            if (!available) {
              return latest; // A retry is resolved by the detached row.
            }
            // One time for both events: the sync tells by it that this change made
            // the detached one.
            now = _nextChange(latest);
            return _leftOrDeleted(leftOf(latest), now);
          }
          if (latest != null) {
            if (available ||
                latest.isDeleted ||
                latest.completed != occurrence.completed ||
                !calendarEventCanMove(latest) ||
                !_isCurrentOwner(latest) ||
                !isStored(latest)) {
              throw RecurringEditTargetGone('이미 처리된 반복 일정입니다. 다시 확인해 주세요.');
            }
            moved = latest;
            return latest;
          }
          if (!available || source == null) {
            throw RecurringEditTargetGone('해당 반복 회차가 변경되었습니다. 다시 확인해 주세요.');
          }
          final currentOccurrence = source!.copyWith(
            startAt: occurrence.startAt,
            endAt: calendarEventEndForStart(source!, occurrence.startAt),
          );
          final rule = scope == RecurringMoveScope.onlyThis
              ? const RecurrenceRule()
              : recurrenceRuleForMovedFuture(
                  base: source!,
                  occurrence: currentOccurrence,
                  targetDate: targetStart,
                );
          final edited = draft == null
              ? shiftCalendarEventToStart(
                  currentOccurrence,
                  scope == RecurringMoveScope.onlyThis
                      ? targetStart
                      : seriesStartOn(
                          targetStart,
                          source!,
                          occurrenceStart: occurrence.startAt,
                          targetStart: targetStart,
                        ),
                ).copyWith(recurrence: rule)
              : applyRecurringEventDraft(
                  latest: source!,
                  occurrence: occurrence,
                  draft: draft,
                  scope: scope == RecurringMoveScope.onlyThis
                      ? RecurringEditScope.onlyThis
                      : RecurringEditScope.future,
                );
          final split = scope == RecurringMoveScope.onlyThis
              ? null
              : splitShiftedStart(
                  edited,
                  source: source!,
                  occurrenceStart: occurrence.startAt,
                  targetStart: targetStart,
                );
          shiftedDay = split?.single;
          moved = (split?.series ?? edited)
              .copyWith(
                id: movedId,
                clearOccurrenceId: true,
                deviceId: deviceId,
                createdAt: now,
                updatedAt: now,
                syncStatus: 'pending',
              )
              .normalizeAllDayBounds();
          return moved!;
        },
      );
      // The series has the ID of the occurrence, so another device's change of
      // that occurrence is merged with it as with any '이후 일정'. The shifted
      // day only gets an ID of its own.
      if (scope == RecurringMoveScope.onlyThis) return;
      final id = shiftedDayId(movedId);
      final day = shiftedDay;
      if (day == null) {
        // A repeated request finds the day it stored before.
        final stored = await _repository.findById(id);
        if (!available && stored != null && !stored.isDeleted) {
          shiftedDay = stored;
        }
        return;
      }
      await _settingsRepository.stageEventFollowUp(
        id,
        _uuid.v4(),
        day.reminderMinutesBeforeList,
      );
      _requireWritable();
      await _repository.save(
        shiftedDay = day.copyWith(
          id: id,
          clearOccurrenceId: true,
          deviceId: deviceId,
          createdAt: now,
          updatedAt: now,
          syncStatus: 'pending',
        ),
      );
    });
    final result = shiftedDay ?? moved!;
    await _askForPermissions(result);
    return RecurringMoveResult(
      result,
      followUpFailed: !await retryPendingFollowUps(),
    );
  }

  Future<RecurringMoveResult> editRecurringOccurrence({
    required CalendarEvent occurrence,
    required EventDraft draft,
    required RecurringEditScope scope,
  }) async {
    if (scope != RecurringEditScope.all) {
      return moveRecurringOccurrence(
        occurrence: occurrence,
        targetStart: draft.startAt,
        scope: scope == RecurringEditScope.onlyThis
            ? RecurringMoveScope.onlyThis
            : RecurringMoveScope.future,
        draft: draft,
      );
    }
    CalendarEvent? saved;
    final stored = await _repository.findById(occurrence.id);
    final endedBySplit = stored != null && await _endedBySplit(stored);
    _requireWritable();
    // Journaled before the write and serialized with replay, as in [delete].
    await _serializeRecurringEffects(() async {
      await _settingsRepository.stageEventFollowUp(
        occurrence.id,
        _uuid.v4(),
        (stored ?? occurrence).reminderMinutesBeforeList,
      );
      _requireWritable();
      await _repository.mergeRestoredEventsAtomically(
        [occurrence],
        resolve: (latest, _) {
          _requireWritable();
          if (latest == null ||
              latest.isDeleted ||
              !calendarEventCanMove(latest) ||
              !latest.recurrence.isRepeating ||
              !_isCurrentOwner(latest)) {
            throw RecurringEditTargetGone('반복 일정이 변경되었습니다. 다시 확인해 주세요.');
          }
          saved = applyRecurringEventDraft(
            latest: latest,
            occurrence: occurrence,
            draft: draft,
            scope: scope,
            endedBySplit: endedBySplit,
          ).copyWith(updatedAt: _nextChange(latest), syncStatus: 'pending');
          return saved!;
        },
      );
    });
    await _askForPermissions(saved!);
    return RecurringMoveResult(
      saved!,
      followUpFailed: !await retryPendingFollowUps(),
    );
  }

  /// Returns the event that now carries the completion. For one occurrence of
  /// a series that is its own stored event, no longer the occurrence.
  Future<CalendarEvent> setCompleted(
    CalendarEvent event,
    bool completed,
  ) async {
    if (event.readOnly || event.systemEvent || event.holiday) {
      return event;
    }
    final CalendarEvent saved;
    final stopwatch = Stopwatch()..start();
    try {
      final source = await _repository.findById(event.id) ?? event;
      if (!_isCurrentOwner(source)) return event;
      if (event.occurrenceId != null && source.recurrence.isRepeating) {
        final detached = await _setRecurringOccurrenceCompleted(
          source: source,
          occurrence: event,
          completed: completed,
        );
        _recordMutation(
          completed
              ? AnalyticsOperation.complete
              : AnalyticsOperation.uncomplete,
          stopwatch,
        );
        return detached;
      }
      if (source.completed == completed &&
          (source.lms == null || source.lms!.manuallyCompleted == completed)) {
        return source;
      }
      var updated = source.copyWith(
        completed: completed,
        updatedAt: _nextChange(source),
        syncStatus: 'pending',
      );
      _requireWritable();
      await _settingsRepository.stageEventFollowUp(
        updated.id,
        _uuid.v4(),
        _combinedReminderMinutes(source, updated),
      );
      _requireWritable();
      final mutations = await _repository.mergeRestoredEventsAtomically(
        [updated],
        resolve: (latest, _) {
          _requireWritable();
          if (source.lms == null) {
            if (latest == null ||
                latest.isDeleted ||
                latest.recurrence.isRepeating !=
                    source.recurrence.isRepeating) {
              throw const EventEditTargetGone();
            }
            return latest.copyWith(
              completed: completed,
              updatedAt: _nextChange(latest),
              syncStatus: 'pending',
            );
          }
          if (latest == null) {
            throw StateError('LMS 일정이 삭제되었습니다. 다시 확인해 주세요.');
          }
          if (latest.isDeleted || !_isCurrentOwner(latest)) return latest;
          return latest.copyWith(
            completed: completed,
            lms: latest.lms?.copyWith(manuallyCompleted: completed),
            updatedAt: _nextChange(latest),
            syncStatus: 'pending',
          );
        },
      );
      if (mutations.isEmpty) return source;
      updated = mutations.single.current;
      saved = updated;
      await retryPendingFollowUps();
    } on Object catch (error) {
      _recordMutation(
        completed ? AnalyticsOperation.complete : AnalyticsOperation.uncomplete,
        stopwatch,
        error: error,
      );
      rethrow;
    }
    _recordMutation(
      completed ? AnalyticsOperation.complete : AnalyticsOperation.uncomplete,
      stopwatch,
    );
    return saved;
  }

  Future<CalendarEvent> _setRecurringOccurrenceCompleted({
    required CalendarEvent source,
    required CalendarEvent occurrence,
    required bool completed,
  }) async {
    final now = _clock.now();
    CalendarEvent? latestSource;
    CalendarEvent? detachedOccurrence;
    var available = false;
    _requireWritable();
    // The ID is chosen and used in one transaction: two requests for the same
    // occurrence must not both take the next free one.
    await _inTransaction(() async {
      final stored = await _repository.findById(source.id);
      final detachedID = _isAvailable(stored, occurrence.startAt)
          ? await _returnedCompletionId(stored!, occurrence.startAt) ??
                await _detachedId(source.id, occurrence.startAt, next: true)
          : await _lastCompletionId(source.id, occurrence.startAt);
      await _settingsRepository.stageEventFollowUp(
        source.id,
        _uuid.v4(),
        source.reminderMinutesBeforeList,
      );
      await _settingsRepository.stageEventFollowUp(
        detachedID,
        _uuid.v4(),
        occurrence.reminderMinutesBeforeList,
      );
      _requireWritable();
      await _repository.mergeRestoredEventsAtomically(
        [
          // Completing the last occurrence deletes the series, and a sync may
          // have purged its row since; the detached one is enough to undo it.
          if (stored != null) source,
          occurrence.copyWith(id: detachedID, clearOccurrenceId: true),
        ],
        resolve: (latest, incoming) {
          _requireWritable();
          if (incoming.id == source.id) {
            if (latest != null && latest.isDeleted && _isCurrentOwner(latest)) {
              return latest; // The detached row below resolves it.
            }
            if (latest == null ||
                !latest.recurrence.isRepeating ||
                !calendarEventCanMove(latest) ||
                !_isCurrentOwner(latest)) {
              throw StateError('반복 일정이 변경되었습니다. 다시 확인해 주세요.');
            }
            latestSource = latest;
            available = _hasOccurrenceAt(latest, occurrence.startAt);
            return available
                ? _leftOrDeleted(
                    excludingOccurrence(latest, occurrence.startAt),
                    _nextChange(latest),
                  )
                : latest;
          }
          if (latest != null) {
            if (latest.isDeleted || !_isCurrentOwner(latest)) {
              throw StateError('해당 회차가 삭제되었습니다. 다시 확인해 주세요.');
            }
            if (latest.recurrence.isRepeating ||
                latest.startAt != occurrence.startAt) {
              // The occurrence was moved away, alone or with the later ones.
              throw StateError('해당 반복 회차가 변경되었습니다. 다시 확인해 주세요.');
            }
            detachedOccurrence = latest.copyWith(
              completed: completed,
              updatedAt: _nextChange(latest),
              syncStatus: 'pending',
            );
          } else {
            if (!available || latestSource == null) {
              throw StateError('해당 반복 회차가 변경되었습니다. 다시 확인해 주세요.');
            }
            detachedOccurrence = latestSource!
                .copyWith(
                  id: detachedID,
                  clearOccurrenceId: true,
                  recurrence: const RecurrenceRule(),
                  startAt: occurrence.startAt,
                  endAt: calendarEventEndForStart(
                    latestSource!,
                    occurrence.startAt,
                  ),
                  completed: completed,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: 'pending',
                )
                .normalizeAllDayBounds();
          }
          return detachedOccurrence!;
        },
      );
    });

    await retryPendingFollowUps();
    return detachedOccurrence!;
  }

  /// What to store for a series once some of its occurrences left it: [left], or
  /// its tombstone when none is left. The tombstone has the same end and excluded
  /// days: the sync tells by them that nobody deleted the series.
  CalendarEvent _leftOrDeleted(CalendarEvent left, DateTime changedAt) {
    final deleted = !seriesHasOccurrence(left);
    return left.copyWith(
      deletedAt: deleted ? changedAt : null,
      updatedAt: changedAt,
      syncStatus: deleted ? 'pending_delete' : 'pending',
    );
  }

  Future<T> _inTransaction<T>(Future<T> Function() action) {
    final repository = _repository;
    return repository is EventTransactions
        ? (repository as EventTransactions).inTransaction(action)
        : action();
  }

  /// Whether '이후 일정' detached the day after the end of [series], which is
  /// excluded then too. That event is a series; what is left of a compacted one
  /// does not tell, so its day stays excluded.
  Future<bool> _endedBySplit(CalendarEvent series) async {
    final until = series.recurrence.until;
    if (until == null) return false;
    final start = DateTime(
      until.year,
      until.month,
      until.day + 1,
      series.startAt.hour,
      series.startAt.minute,
      series.startAt.second,
      series.startAt.millisecond,
      series.startAt.microsecond,
    );
    if (!series.recurrence.excludedDates.any(
      (day) => calendarDayDifference(day, start) == 0,
    )) {
      return false;
    }
    final deleted = await _deletedIds();
    for (var number = 1, used = true; used; number++) {
      used = false;
      for (final id in detachedOccurrenceIds(
        series.id,
        start,
        seriesStart: series.startAt,
        number: number,
      )) {
        final event = await _repository.findById(id);
        if (event == null && !deleted.contains(id)) continue;
        if (event?.recurrence.isRepeating ?? false) return true;
        used = true;
      }
    }
    return false;
  }

  /// IDs of compacted deletions, whose rows are gone.
  Future<Set<String>> _deletedIds() async {
    final repository = _repository;
    return {
      if (repository is EventSyncMaintenance)
        for (final record
            in await (repository as EventSyncMaintenance).deletionRecords())
          record.id,
    };
  }

  /// Whether both hold the same, apart from the completion and from what says
  /// which event it is and when it was made.
  bool _sameContent(CalendarEvent a, CalendarEvent b) =>
      eventContent(a) == eventContent(b.copyWith(completed: a.completed));

  /// Whether the stored [series] still has the occurrence starting at [start].
  bool _isAvailable(CalendarEvent? series, DateTime start) =>
      series != null && !series.isDeleted && _hasOccurrenceAt(series, start);

  /// ID of the event that holds the occurrence of [seriesId] starting at
  /// [start] once a completion or a move detached it.
  ///
  /// A changed series can bring a new occurrence to a start that was detached
  /// before (#1355, #1581). Each of those gets its own numbered ID: [next] is the
  /// first unused one, otherwise the last used one, which a repeated request
  /// or an undo belongs to. A compacted deletion still uses its number.
  Future<String> _detachedId(
    String seriesId,
    DateTime start, {
    required bool next,
  }) async {
    final used = await _usedIds(
      (number) => detachedOccurrenceId(seriesId, start, number: number),
    );
    return next || used.isEmpty
        ? detachedOccurrenceId(seriesId, start, number: used.length + 1)
        : used.last;
  }

  /// The IDs [id] gives for 1, 2, 3… up to the first one no event ever had.
  Future<List<String>> _usedIds(
    String Function(int number) id, {
    Set<String>? deletedIds,
  }) async {
    final deleted = deletedIds ?? await _deletedIds();
    final used = <String>[];
    while (true) {
      final next = id(used.length + 1);
      if (!deleted.contains(next) && await _repository.findById(next) == null) {
        return used;
      }
      used.add(next);
    }
  }

  /// ID of the event that completing the occurrence of [seriesId] starting at
  /// [start], which is no longer in the series, made: the last one, whichever
  /// app version made it.
  Future<String> _lastCompletionId(String seriesId, DateTime start) async {
    final id = await _detachedId(seriesId, start, next: false);
    final legacy = (await _usedIds(
      (number) => legacyCompletionId(seriesId, start, number: number),
    )).lastOrNull;
    if (legacy == null) return id;
    final old = await _repository.findById(legacy);
    final current = await _repository.findById(id);
    if (current == null) {
      // A compacted deletion of the newer event does not bring the older back.
      return (await _deletedIds()).contains(id) ? id : legacy;
    }
    // A sync deletes the older ID when both hold one completion (#1848), as of
    // its last change: only then can that be the moment it was made, whatever
    // was changed in [current] since. Anything else was deleted by the user.
    final merged =
        old != null &&
        old.isDeleted &&
        (!old.deletedAt!.isAfter(old.createdAt) ||
            _sameContent(old.copyWith(clearDeletedAt: true), current));
    return old != null && !merged && old.createdAt.isAfter(current.createdAt)
        ? legacy
        : id;
  }

  /// ID of the event an occurrence was completed as before it came back to
  /// [series] unchanged, because a sync lost the excluded day (#1580). Null
  /// when the occurrence at [start] is a new one: one that a moved series
  /// brought there (#1581), or whose earlier event was changed or deleted.
  Future<String?> _returnedCompletionId(
    CalendarEvent series,
    DateTime start,
  ) async {
    CalendarEvent? old;
    for (final id in [detachedOccurrenceId, legacyCompletionId]) {
      final used = await _usedIds((n) => id(series.id, start, number: n));
      if (used.isEmpty) continue;
      final event = await _repository.findById(used.last);
      // A sync deleted the older ID in favour of [old] (#1848).
      if (old != null && (event == null || event.isDeleted)) continue;
      if (event == null ||
          event.isDeleted ||
          event.recurrence.isRepeating ||
          !event.completed ||
          !_sameContent(
            event,
            series
                .copyWith(
                  recurrence: const RecurrenceRule(),
                  startAt: start,
                  endAt: calendarEventEndForStart(series, start),
                )
                .normalizeAllDayBounds(),
          )) {
        return null;
      }
      old = event;
    }
    if (old == null) return null;
    // A moved series took its excluded days along, so one of them has no event
    // of its own.
    final deleted = await _deletedIds();
    for (final day in series.recurrence.excludedDates) {
      final at = DateTime(
        day.year,
        day.month,
        day.day,
        series.startAt.hour,
        series.startAt.minute,
        series.startAt.second,
        series.startAt.millisecond,
        series.startAt.microsecond,
      );
      final detached = [
        for (final id in [detachedOccurrenceId, legacyCompletionId])
          ...await _usedIds(
            (n) => id(series.id, at, number: n),
            deletedIds: deleted,
          ),
      ];
      if (detached.isEmpty) {
        return null;
      }
    }
    return old.id;
  }

  Future<Set<String>> importBatch(
    Iterable<CalendarEvent> events, {
    Future<CalendarEvent?> Function(CalendarEvent event)? prepare,
    CalendarEvent? Function(CalendarEvent? latest, CalendarEvent incoming)?
    resolveLatest,
    EventCategory? Function()? lmsCategory,
    bool preserveLmsSource = false,
    Set<String> keepLatestLmsStatus = const {},
    bool Function()? isCurrent,
    Set<String>? skippedDeleted,
  }) async {
    // A batch stops, keeping what it already saved, when a required update appears.
    bool current() => isCurrent == null || isCurrent();
    // A required update stops the next write, never the follow-up of an event
    // that was already saved: its reminder, alarm and upload still complete.
    bool writable() => !(_blocked?.call() ?? false) && current();
    final importedIds = <String>{};
    final saved = <CalendarEvent>[];
    for (final event in events) {
      if (!writable()) break;
      CalendarEvent imported;
      try {
        if (resolveLatest != null) {
          // The decision reads the current row inside the write transaction,
          // so an edit or deletion saved while the import ran cannot be
          // overwritten by an older snapshot. Returning null keeps the row.
          CalendarEvent? decided;
          CalendarEvent resolve(CalendarEvent? latest, CalendarEvent incoming) {
            if (!writable()) {
              throw StateError('가져오기 대상이 변경되었습니다.');
            }
            final result = resolveLatest(latest, incoming);
            if (result == null) {
              if (latest == null) throw StateError('저장할 일정이 없습니다.');
              return latest;
            }
            decided = result
                .copyWith(updatedAt: _nextChange(latest), syncStatus: 'pending')
                .normalizeAllDayBounds();
            return decided!;
          }

          // With [skippedDeleted], a recorded deletion is checked in the
          // write transaction so a compacted deletion is never recreated.
          final repository = _repository;
          final mutations =
              skippedDeleted != null && repository is EventSyncMaintenance
              ? await (repository as EventSyncMaintenance)
                    .mergeUndeletedEventsAtomically(
                      [event],
                      resolve: resolve,
                      skipped: skippedDeleted,
                    )
              : await _repository.mergeRestoredEventsAtomically([
                  event,
                ], resolve: resolve);
          if (!current()) break;
          if (mutations.isEmpty || decided == null) continue;
          imported = decided!;
        } else {
          final prepared = prepare == null ? event : await prepare(event);
          if (!writable()) break;
          if (prepared == null) continue;
          imported = prepared
              .copyWith(
                updatedAt: _nextChange(await _repository.findById(prepared.id)),
                syncStatus: 'pending',
              )
              .normalizeAllDayBounds();
          if (imported.lms == null) {
            await _repository.save(imported);
          } else {
            if (!_isCurrentOwner(imported)) break;
            await _repository.mergeRestoredEventsAtomically(
              [imported],
              resolve: (latest, source) {
                if (!writable() || !_isCurrentOwner(source)) {
                  throw StateError('LMS 계정이 변경되었습니다.');
                }
                final destination = lmsCategory?.call();
                if (latest == null) {
                  imported = source.copyWith(
                    category: destination,
                    colorValue: destination?.colorValue,
                    completed: preserveLmsSource
                        ? source.completed
                        : source.lms?.sourceCompleted ?? source.completed,
                  );
                  return imported;
                }
                final recoverStrippedSource =
                    latest.lms == null && latest.id.startsWith('lms:');
                if (!_isCurrentOwner(latest) && !recoverStrippedSource) {
                  imported = latest;
                  return latest;
                }
                // A source whose school status was not read keeps the status
                // stored now, which may be newer than the fetch's snapshot.
                final keepStatus =
                    keepLatestLmsStatus.contains(source.id) &&
                    latest.lms != null;
                if (keepStatus) {
                  source = source.copyWith(
                    lms: source.lms?.copyWith(
                      sourceCompleted: latest.lms!.sourceCompleted,
                      submissionStatus: latest.lms!.submissionStatus,
                    ),
                  );
                }
                // Re-read personal fields in the same write transaction, after
                // any editor save which completed while prepare was awaiting.
                imported =
                    (preserveLmsSource
                            ? latest
                            : _withLmsSource(latest, source))
                        .copyWith(
                          category: destination,
                          colorValue: destination?.colorValue,
                          // User completion wins over a negative school state.
                          // Read its provenance in this transaction, not from
                          // the possibly stale snapshot prepared by the fetch.
                          lms: preserveLmsSource
                              ? latest.lms
                              : source.lms?.copyWith(
                                  manuallyCompleted:
                                      latest.lms?.manuallyCompleted ?? false,
                                ),
                          completed: preserveLmsSource
                              ? latest.completed
                              : latest.lms?.manuallyCompleted == true
                              ? true
                              : keepStatus
                              ? latest.completed
                              : source.lms?.sourceCompleted ?? latest.completed,
                          createdAt: latest.createdAt,
                          updatedAt: _nextChange(latest),
                          syncStatus: 'pending',
                        );
                return imported;
              },
            );
          }
        }
      } on Object {
        continue;
      }

      importedIds.add(imported.id);
      saved.add(imported);
      if (!current()) break;
    }

    // One batch once every event is stored: planning the reminders reads the
    // whole event list, which is then shared and already holds all of them.
    if (saved.isNotEmpty) {
      await runNotificationReconciliation(() async {
        for (final event in saved) {
          if (!current()) break;
          if (event.isDeleted || !_isCurrentOwner(event)) continue;
          if (!await _followUpImported(event.id, current)) break;
        }
      });
    }

    if (importedIds.isNotEmpty && (isCurrent == null || isCurrent())) {
      await _rescheduleMorningBriefingIfNeeded();
      if (isCurrent == null || isCurrent()) await _refreshWidgets();
    }
    return importedIds;
  }

  /// Reminder, alarm and upload of one imported event, from its row as it is
  /// now: the event may have been edited, completed or deleted while the ones
  /// before it were handled. False when the account or session changed.
  Future<bool> _followUpImported(String id, bool Function() current) async {
    Future<CalendarEvent?> read() async {
      final event = await _repository.findById(id);
      return event == null || event.isDeleted ? null : event;
    }

    bool valid(CalendarEvent event) => current() && _isCurrentOwner(event);

    var event = await read();
    if (event == null) return current();
    if (!valid(event)) return false;
    try {
      if (event.lms != null && event.completed) {
        await _notificationService.cancelEventReminder(
          event.id,
          reminderMinutesBeforeList: event.reminderMinutesBeforeList,
        );
      } else {
        await _notificationService.scheduleEventReminder(event);
      }
    } on Object {
      // Import must preserve the event even if notification scheduling fails.
    }
    event = await read();
    if (event == null) return current();
    if (!valid(event)) return false;
    try {
      if (event.lms != null && event.completed) {
        await _alarmService.cancelEventAlarm(event.id);
      } else {
        await _alarmService.scheduleEventAlarm(event);
      }
    } on Object {
      // Imported events do not enable alarms by default; keep this best-effort.
    }
    if (!valid(event)) return false;
    try {
      await _syncService.queueEventUpsert(event);
    } on Object {
      // The pending sync status lets a later lifecycle sync retry the upload.
    }
    return true;
  }

  /// Deletes [occurrence], or it and the later ones, from its series as stored
  /// now. The series is deleted in the same write when none is left, so it never
  /// stays behind empty (#1501). Does nothing when the series is gone already.
  Future<void> deleteRecurringOccurrence(
    CalendarEvent occurrence, {
    required RecurringMoveScope scope,
  }) async {
    final stopwatch = Stopwatch()..start();
    var operation = AnalyticsOperation.update;
    try {
      final existing = await _repository.findById(occurrence.id);
      if (existing == null ||
          existing.isDeleted ||
          !_isCurrentOwner(existing)) {
        return;
      }
      _requireWritable();
      // Journaled before the write and serialized with replay, as in [delete].
      await _serializeRecurringEffects(() async {
        await _settingsRepository.stageEventFollowUp(
          existing.id,
          _uuid.v4(),
          existing.reminderMinutesBeforeList,
        );
        await _repository.mergeRestoredEventsAtomically(
          [existing],
          resolve: (latest, _) {
            _requireWritable();
            if (latest == null) throw const EventEditTargetGone();
            if (latest.isDeleted || !_isCurrentOwner(latest)) return latest;
            if (!latest.recurrence.isRepeating) {
              throw const EventEditTargetGone();
            }
            final now = _nextChange(latest);
            final CalendarEvent left;
            if (scope == RecurringMoveScope.onlyThis) {
              left = _leftOrDeleted(
                excludingOccurrence(latest, occurrence.startAt),
                now,
              );
            } else {
              final kept = recurringSeriesBefore(latest, occurrence.startAt);
              // Deleting all that was left is an ordinary deletion: the
              // tombstone keeps the end the series had.
              left = (kept ?? latest).copyWith(
                deletedAt: kept == null ? now : null,
                updatedAt: now,
                syncStatus: kept == null ? 'pending_delete' : 'pending',
              );
            }
            if (left.isDeleted) operation = AnalyticsOperation.delete;
            return left;
          },
        );
      });
    } on Object catch (error) {
      _recordMutation(operation, stopwatch, error: error);
      rethrow;
    }
    _recordMutation(operation, stopwatch);
    await retryPendingFollowUps();
  }

  Future<void> delete(String eventId, {bool Function()? isCurrent}) async {
    if (isCurrent != null && !isCurrent()) return;
    final stopwatch = Stopwatch()..start();
    try {
      final existing = await _repository.findById(eventId);
      bool current() =>
          (isCurrent == null || isCurrent()) &&
          (existing == null || _isCurrentOwner(existing));
      if (isCurrent != null && !isCurrent()) return;
      if (existing != null && !_isCurrentOwner(existing)) return;
      _requireWritable();
      // Journal before the soft delete, as save does, so every cleanup stage
      // survives a failure or process exit. Serialized with replay so a
      // concurrent retry cannot consume the record while the row is live.
      var cancelled = false;
      await _serializeRecurringEffects(() async {
        // The account or session may have changed while queued behind replay.
        if (!current()) {
          cancelled = true;
          return;
        }
        _requireWritable();
        if (existing != null) {
          await _settingsRepository.stageEventFollowUp(
            eventId,
            _uuid.v4(),
            existing.reminderMinutesBeforeList,
          );
        }
        try {
          await _repository.delete(
            eventId,
            beforeWrite: () {
              _requireWritable();
              if (!current()) throw const _DeleteCancelled();
            },
          );
        } on _DeleteCancelled {
          // Rolled back; a staged record only replays the live row's schedules.
          cancelled = true;
        }
      });
      if (cancelled || !current()) return;
      if (existing != null) {
        // The tombstone is committed; follow-up failures are reported and
        // retried without failing (or reviving) the deletion.
        await retryPendingFollowUps();
      } else {
        // No stored row to journal; clean up best-effort, each independently.
        for (final effect in <Future<void> Function()>[
          () => _notificationService.cancelEventReminder(eventId),
          () => _alarmService.cancelEventAlarm(eventId),
          _rescheduleMorningBriefingIfNeeded,
          () => _syncService.queueEventDelete(eventId),
          _refreshWidgets,
        ]) {
          if (!current()) return;
          try {
            await effect();
          } on Object {
            /* nothing was deleted, so nothing is left to recover */
          }
        }
      }
    } on Object catch (error) {
      _recordMutation(AnalyticsOperation.delete, stopwatch, error: error);
      rethrow;
    }
    _recordMutation(AnalyticsOperation.delete, stopwatch);
  }

  Future<void> updateCategoryUsage({
    required EventCategory previous,
    required EventCategory updated,
    bool Function()? isCurrent,
    bool? matchLegacyLabel,
  }) {
    final operation = _categoryUpdateTail.then(
      (_) => _updateCategoryUsage(
        previous: previous,
        updated: updated,
        isCurrent: isCurrent,
        // A category the user edits takes its legacy label rows along even when
        // an academic category has the same name, but never rows that read back
        // as another category.
        matchLegacyLabel:
            matchLegacyLabel ?? !_labelReadsAsOtherCategory(previous),
      ),
    );
    _categoryUpdateTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  /// Events still stored in [category]: every row counts once, so a repeating
  /// series is one event. [protected] rows cannot be deleted by the user.
  Future<({int total, int protected})> categoryEventCounts(
    EventCategory category,
  ) async {
    final events = await _eventsInCategory(category);
    return (
      total: events.length,
      protected: events.where((event) => !_userDeletable(event)).length,
    );
  }

  /// Moves every event of [from] to [to] before [from] is removed.
  Future<void> moveCategoryEvents(EventCategory from, EventCategory to) =>
      updateCategoryUsage(
        previous: from,
        updated: to,
        matchLegacyLabel: _matchesLegacyLabel(from),
      );

  /// Tombstones every user-deletable event of [category] in one transaction,
  /// then moves the protected ones (LMS, holiday, system and read-only rows)
  /// to [protectedTarget], or leaves them when it is null. Throws if the
  /// deletion is not committed; the caller then keeps the category.
  Future<void> deleteCategoryEvents(
    EventCategory category, {
    EventCategory? protectedTarget,
  }) {
    final operation = _categoryUpdateTail.then(
      (_) => _deleteCategoryEvents(category, protectedTarget),
    );
    _categoryUpdateTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _deleteCategoryEvents(
    EventCategory category,
    EventCategory? protectedTarget,
  ) async {
    _requireWritable();
    final store = _categoryStore;
    final matchLegacyLabel = _matchesLegacyLabel(category);
    final candidates = (await _eventsInCategory(
      category,
    )).where(_userDeletable).toList();
    if (candidates.isNotEmpty) {
      await _serializeRecurringEffects(() async {
        _requireWritable();
        // Journaled first, as in delete, so reminder, alarm and tombstone
        // upload cleanup survives a failure; a record for a row that stays
        // live (it changed meanwhile, or the write failed) only replays its
        // own schedules.
        for (final event in candidates) {
          await _settingsRepository.stageEventFollowUp(
            event.id,
            _uuid.v4(),
            event.reminderMinutesBeforeList,
          );
        }
        // Rows are reread in the transaction: one a merge moved to another
        // category or made protected meanwhile is not deleted.
        await store.deleteEventsInCategory(
          category,
          ids: {for (final event in candidates) event.id},
          deletable: (event) => _userDeletable(event) && _isCurrentOwner(event),
          deletedAt: DateTime.now().toUtc(),
          beforeWrite: _requireWritable,
          matchLegacyLabel: matchLegacyLabel,
        );
      });
      // The tombstones are committed; follow-up failures are retried later.
      await retryPendingFollowUps();
    }
    // Whatever is still stored in the category (protected rows, and rows a
    // merge changed or added meanwhile) moves, so nothing is left orphaned.
    if (protectedTarget != null) {
      await _updateCategoryUsage(
        previous: category,
        updated: protectedTarget,
        matchLegacyLabel: matchLegacyLabel,
      );
    }
  }

  CategoryEventStore get _categoryStore {
    final repository = _repository;
    if (repository is CategoryEventStore) {
      return repository as CategoryEventStore;
    }
    throw UnsupportedError('Category events need a CategoryEventStore');
  }

  /// A legacy row stored only a label. The label is not matched when it is
  /// also another category's stored value (its id, or its label), when it reads
  /// back as another category's id (one renamed from this label), or when it
  /// reads back as a built-in category such as `basic` or `holiday`.
  bool _matchesLegacyLabel(EventCategory category) {
    final readsAs = EventCategory.fromStored(category.label).id;
    if (readsAs == EventCategory.basic.id ||
        readsAs == EventCategory.holiday.id) {
      return readsAs == category.id;
    }
    if (_labelReadsAsOtherCategory(category)) return false;
    return !_settingsRepository.load().categories.any(
      (other) =>
          other.id != category.id &&
          (other.label == category.label || other.id == category.label),
    );
  }

  /// Whether a row that stored only the label of [category] reads back as
  /// another category, such as one renamed from this label (#1516).
  bool _labelReadsAsOtherCategory(EventCategory category) {
    final readsAs = EventCategory.fromStored(category.label).id;
    return _settingsRepository.load().categories.any(
      (other) => other.id != category.id && other.id == readsAs,
    );
  }

  /// Categories of this account's events that [listed] no longer has: another
  /// device deleted the category before it received a change here, or the other
  /// way round (#1579). [stored] holds the values the rows are stored under.
  Future<List<EventCategory>> unlistedCategories(
    Set<String> stored,
    List<EventCategory> listed,
  ) async {
    final result = <String, EventCategory>{};
    for (final value in stored) {
      final readsAs = EventCategory.fromStored(value).id;
      if (listed.any(
        (category) =>
            category.id == value ||
            category.label == value ||
            category.id == readsAs,
      )) {
        continue;
      }
      final events = (await _categoryStore.eventsInCategory(
        EventCategory(id: value, label: value, colorValue: 0),
        matchLegacyLabel: false,
      )).where(_isCurrentOwner);
      if (events.isEmpty) continue;
      final category = events
          .reduce((a, b) => b.updatedAt.isAfter(a.updatedAt) ? b : a)
          .category;
      if (!listed.contains(category)) result[category.id] = category;
    }
    return result.values.toList()..sort((a, b) => a.label.compareTo(b.label));
  }

  Future<List<CalendarEvent>> _eventsInCategory(EventCategory category) async =>
      (await _categoryStore.eventsInCategory(
        category,
        matchLegacyLabel: _matchesLegacyLabel(category),
      )).where(_isCurrentOwner).toList();

  static bool _userDeletable(CalendarEvent event) =>
      !event.readOnly &&
      event.lms == null &&
      !event.systemEvent &&
      !event.holiday;

  Future<void> _updateCategoryUsage({
    required EventCategory previous,
    required EventCategory updated,
    bool Function()? isCurrent,
    required bool matchLegacyLabel,
  }) async {
    if (isCurrent != null && !isCurrent()) {
      throw StateError('Category update cancelled');
    }
    _requireWritable();
    final affected = await _repository.updateCategoryReferences(
      previous: previous,
      updated: updated,
      updatedAt: _clock.now(),
      beforeWrite: _requireWritable,
      matchLegacyLabel: matchLegacyLabel,
    );
    if (affected.isEmpty) {
      return;
    }

    // The rows are already saved as pending; a failed upload is retried by the
    // next sync and must not look like a failed category update.
    for (final event in affected) {
      // Rows stay pending; a cancelled caller only stops queueing uploads.
      if (isCurrent != null && !isCurrent()) break;
      try {
        await _syncService.queueEventUpsert(event);
      } on Object {
        /* pending status keeps the upload retryable */
      }
    }
    await _refreshWidgets();
  }

  Future<void> _refreshWidgets() async {
    try {
      await _onEventsChanged?.call();
    } on Object {
      // Widget refresh is best-effort and must not fail calendar mutations.
    }
  }

  EventCategory _resolveStoredCategory(EventCategory category) {
    final categories = _settingsRepository.load().categories;
    final exact = categories.where((c) => c.id == category.id).firstOrNull;
    if (exact != null) return exact;
    final legacy = categories
        .where(
          (c) =>
              c.label == category.label &&
              EventCategory.fromStored(c.label).id == category.id,
        )
        .toList();
    return legacy.length == 1 ? legacy.single : category;
  }

  bool _isCurrentOwner(CalendarEvent event) => event.isVisibleToOwner(
    _settingsRepository.dailyAccount()?.googleAccount?.email,
  );

  DateTime _nextChange(CalendarEvent? latest) =>
      nextEventChange(latest, _clock.now());

  CalendarEvent _withLmsSource(CalendarEvent personal, CalendarEvent source) =>
      personal.copyWith(
        title: source.title,
        startAt: source.startAt,
        endAt: source.endAt,
        allDay: source.allDay,
        recurrence: source.recurrence,
        location: source.location,
        clearLocation: source.location == null,
        url: source.url,
        clearUrl: source.url == null,
        weather: source.weather,
        clearWeather: source.weather == null,
        createdAt: source.createdAt,
        deletedAt: source.deletedAt,
        clearDeletedAt: source.deletedAt == null,
        lms: source.lms,
      );

  List<int> _combinedReminderMinutes(
    CalendarEvent? existing,
    CalendarEvent updated,
  ) {
    return normalizeReminderMinutes([
      ...?existing?.reminderMinutesBeforeList,
      ...updated.reminderMinutesBeforeList,
    ]);
  }

  Future<void> _rescheduleMorningBriefingIfNeeded() async {
    final settings = _settingsRepository.load();
    if (!settings.morningBriefingEnabled) {
      return;
    }
    await _notificationService.scheduleMorningBriefing(
      hour: settings.morningBriefingHour,
      minute: settings.morningBriefingMinute,
    );
  }

  void _recordMutation(
    AnalyticsOperation operation,
    Stopwatch stopwatch, {
    Object? error,
  }) {
    stopwatch.stop();
    unawaited(
      _analytics
          .record(
            AnalyticsRecord.eventSave(
              operation,
              succeeded: error == null,
              durationMs: stopwatch.elapsedMilliseconds,
              errorCode: error == null ? null : categorizeAnalyticsError(error),
            ),
          )
          .catchError((_) {}),
    );
  }
}
