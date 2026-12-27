import '../../../core/calendar/recurring_event_edit.dart';
import 'calendar_event.dart';
import '../../../core/lms/lms_models.dart';
import '../data/recurrence_expander.dart';
import 'event_repository.dart';

class EventDeletion {
  const EventDeletion({
    required this.id,
    required this.deletedAt,
    this.pending = true,
    this.lmsOwnerId,
  });
  final String id;
  final DateTime deletedAt;
  final bool pending;
  final String? lmsOwnerId;

  bool isVisibleToOwner(String? owner) => lmsOwnerId == null
      ? !id.startsWith('lms:')
      : owner != null &&
            normalizeLmsOwner(owner) == normalizeLmsOwner(lmsOwnerId!);

  Map<String, Object?> toJson() => {
    'id': id,
    'deletedAt': deletedAt.toUtc().toIso8601String(),
    if (lmsOwnerId != null) 'lmsOwnerId': normalizeLmsOwner(lmsOwnerId!),
  };

  factory EventDeletion.fromJson(Map<String, Object?> json) {
    final id = json['id'] as String?;
    final deletedAt = DateTime.tryParse(json['deletedAt'] as String? ?? '');
    if (id == null || id.isEmpty || deletedAt == null) {
      throw const FormatException('Invalid deletion record');
    }
    final owner = json['lmsOwnerId'];
    if (owner != null && (owner is! String || owner.trim().isEmpty)) {
      throw const FormatException('Invalid deletion owner');
    }
    return EventDeletion(
      id: id,
      deletedAt: deletedAt.toUtc(),
      pending: false,
      lmsOwnerId: owner == null ? null : normalizeLmsOwner(owner as String),
    );
  }
}

bool canCompactDeletedEvent(CalendarEvent event, DateTime now) {
  if (!event.isDeleted) return false;
  final today = DateTime(now.year, now.month, now.day);
  var end = event.endAt;
  if (event.recurrence.isRepeating) {
    // Its occurrences left it, nobody deleted it. The sync still needs that
    // schedule when another device changed the series (#1347, #1501).
    if (!seriesHasOccurrence(event)) return false;
    final until = event.recurrence.until;
    final count = event.recurrence.count;
    // An unbounded deleted series still has future planned dates.
    if (until == null && count == null) return false;
    end = RecurrenceExpander().lastPlannedEnd(event);
  }
  // endAt is exclusive; an event ending at midnight is past on that date.
  return !end.isAfter(today);
}

abstract interface class EventSyncMaintenance {
  Future<List<EventRestoreMutation>> mergeSyncRecords(
    List<CalendarEvent> events,
    List<EventDeletion> deletions, {
    required RestoredEventResolver resolve,
  });

  /// [ids] limits the result to those events.
  Future<List<EventDeletion>> deletionRecords({
    bool pendingOnly = false,
    Set<String>? ids,
  });

  /// [EventRepository.mergeRestoredEventsAtomically] for imports: in the same
  /// transaction, an event whose row is gone but whose deletion record remains
  /// is left out (never recreated) and its id is added to [skipped].
  Future<List<EventRestoreMutation>> mergeUndeletedEventsAtomically(
    Iterable<CalendarEvent> events, {
    required RestoredEventResolver resolve,
    required Set<String> skipped,
  });
  Future<void> mergeDeletionRecords(Iterable<EventDeletion> records);
  Future<void> compactDeletedEvents(DateTime now);
  Future<void> markDeletionSynced(EventDeletion deletion);

  /// Marks every deletion record for upload again, whatever account it is of.
  Future<void> requeueDeletions();
}

/// Device-local copy of Drive event files. An entry is the exact content of
/// one Drive file revision, identified by its md5, so a matching listed md5
/// can stand in for a download without changing any merge decision.
abstract interface class RemoteEventFileCache {
  Future<String?> cachedRemoteEventFile(String fileId, String md5Checksum);
  Future<void> cacheRemoteEventFile(
    String fileId,
    String md5Checksum,
    String body,
  );
}
