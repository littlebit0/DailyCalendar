import 'calendar_event.dart';
import 'event_category.dart';

typedef RestoredEventResolver =
    CalendarEvent Function(CalendarEvent? local, CalendarEvent remote);

class EventRestoreMutation {
  const EventRestoreMutation({required this.previous, required this.current});

  final CalendarEvent? previous;
  final CalendarEvent current;
}

abstract interface class EventRepository {
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  );

  Future<List<CalendarEvent>> eventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  );

  Future<List<CalendarEvent>> search(String query);

  Future<CalendarEvent?> findById(String id);

  Future<List<CalendarEvent>> pendingSyncEvents();

  Future<List<CalendarEvent>> allEventsForSync();

  Future<List<CalendarEvent>> updateCategoryReferences({
    required EventCategory previous,
    required EventCategory updated,
    required DateTime updatedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  });

  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  });

  Future<void> save(CalendarEvent event);

  Future<void> saveAllAtomically(Iterable<CalendarEvent> events);

  Future<void> markSynced(String eventId);

  /// [beforeWrite] runs after the stored row is read and before it is
  /// written, inside the same transaction; throwing aborts the delete.
  Future<void> delete(String eventId, {void Function()? beforeWrite});

  Future<void> hardDelete(String eventId);

  Future<void> clearAll();
}

/// The few rows a widget refresh needs besides the shown month, so saving one
/// event does not read every past one (#1574).
abstract interface class WidgetEventSource {
  /// Live rows that show a D-day or come from an LMS, oldest change first.
  Future<List<CalendarEvent>> widgetEvents();
}

/// Runs reads and writes of one repository as a single transaction.
abstract interface class EventTransactions {
  Future<T> inTransaction<T>(Future<T> Function() action);
}

/// A repository whose open streams miss writes by other code, such as Siri,
/// which changes the database file itself.
abstract interface class OutsideWriteListener {
  /// Makes every open stream read the stored events again.
  void eventsWrittenOutside();
}

/// The category values live rows are stored under, updated with the rows.
abstract interface class CategoryValueStore {
  Stream<Set<String>> watchCategoryValues();
}

/// Category reads and deletes that match the stored category value, so a
/// legacy row that stored a label is never confused with another category
/// whose id happens to equal that label's hash.
abstract interface class CategoryEventStore {
  /// Live rows stored under [category]'s id, or under its label when
  /// [matchLegacyLabel] is true.
  Future<List<CalendarEvent>> eventsInCategory(
    EventCategory category, {
    bool matchLegacyLabel = true,
  });

  /// In one transaction, rereads the rows in [ids] and tombstones those still
  /// live, still stored under [category] and accepted by [deletable]. Returns
  /// the tombstoned rows; rows changed meanwhile are left as they are.
  Future<List<CalendarEvent>> deleteEventsInCategory(
    EventCategory category, {
    required Set<String> ids,
    required bool Function(CalendarEvent event) deletable,
    required DateTime deletedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  });
}
