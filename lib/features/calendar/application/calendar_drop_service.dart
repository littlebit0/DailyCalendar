import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/calendar/calendar_event_span.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../events/application/event_command_service.dart';
import '../../events/domain/calendar_event.dart';
import '../../friends/application/received_service.dart';
import 'calendar_day_events.dart';

enum RecurringDragScope { onlyThis, future, all }

Future<CalendarEvent?> moveRecurringCalendarEvent(
  ProviderContainer container,
  CalendarEvent occurrence,
  DateTime targetDate,
  RecurringDragScope scope, {
  required bool Function() blockedByUpdate,
}) => moveRecurringCalendarEventToStart(
  container,
  occurrence,
  shiftCalendarEventToDate(occurrence, targetDate).startAt,
  scope,
  blockedByUpdate: blockedByUpdate,
);

/// Null when [blockedByUpdate], asked right before the write, stopped the move.
Future<CalendarEvent?> moveRecurringCalendarEventToStart(
  ProviderContainer container,
  CalendarEvent occurrence,
  DateTime targetStart,
  RecurringDragScope scope, {
  required bool Function() blockedByUpdate,
}) async {
  final repository = container.read(visibleEventRepositoryProvider);
  final commandService = container.read(eventCommandServiceProvider);
  final base = await repository.findById(occurrence.id);
  if (base == null) {
    throw const EventEditTargetGone();
  }
  if (blockedByUpdate()) return null;
  switch (scope) {
    case RecurringDragScope.onlyThis:
    case RecurringDragScope.future:
      final result = await commandService.moveRecurringOccurrence(
        occurrence: occurrence,
        targetStart: targetStart,
        scope: scope == RecurringDragScope.onlyThis
            ? RecurringMoveScope.onlyThis
            : RecurringMoveScope.future,
      );
      final created = result.event;
      return created.recurrence.isRepeating
          ? created.copyWith(
              occurrenceId:
                  '${created.id}@${created.startAt.toIso8601String()}',
            )
          : created;
    case RecurringDragScope.all:
      await commandService.moveRecurringSeries(
        occurrence: occurrence,
        targetStart: targetStart,
      );
      return occurrence.copyWith(
        occurrenceId: '${base.id}@${targetStart.toIso8601String()}',
        startAt: targetStart,
        endAt: calendarEventEndForStart(occurrence, targetStart),
      );
  }
}

/// Stored, received events and holidays of every day from [sourceDate] to [targetDate].
Future<List<CalendarEvent>> calendarDropRangeEvents(
  ProviderContainer container,
  AppSettings settings,
  DateTime sourceDate,
  DateTime targetDate,
) async {
  final rangeStart = sourceDate.isBefore(targetDate) ? sourceDate : targetDate;
  final rangeLastDate = sourceDate.isAfter(targetDate)
      ? sourceDate
      : targetDate;
  final rangeEnd = calendarDayAfter(rangeLastDate, 1);
  final repository = container.read(visibleEventRepositoryProvider);
  final storedEvents = await repository.eventsInRange(rangeStart, rangeEnd);
  final holidayEvents = container
      .read(koreanHolidayServiceProvider)
      .holidayEventsInRange(
        rangeStart,
        rangeEnd,
        category: settings.holidayCategory,
      );
  final received = container.read(receivedEventsProvider)(rangeStart, rangeEnd);
  return [...storedEvents, ...holidayEvents, ...received];
}

/// The order save of a drop on a time: the event takes its sorted place.
Future<void> saveCalendarOrderAfterTimeDrop(
  ProviderContainer container, {
  required DateTime sourceDate,
  required DateTime targetDate,
  required CalendarEvent originalEvent,
  required CalendarEvent movedEvent,
  required List<CalendarEvent> visibleEvents,
  required AppSettings settings,
}) async {
  final existingTarget =
      calendarEventsForDay(visibleEvents, targetDate)
          .where((candidate) => !isSameCalendarEvent(candidate, originalEvent))
          .toList()
        ..add(movedEvent);
  final sortedTarget = sortedCalendarEvents(
    existingTarget,
    priority: settings.calendarEventSortPriority,
    categoryOrder: settings.categories.map((category) => category.id).toList(),
  );
  final targetIndex = sortedTarget.indexWhere(
    (candidate) => isSameCalendarEvent(candidate, movedEvent),
  );
  await saveCalendarManualOrderAfterDrop(
    container,
    sourceDate: sourceDate,
    targetDate: targetDate,
    targetIndex: targetIndex < 0 ? sortedTarget.length : targetIndex,
    originalEvent: originalEvent,
    movedEvent: movedEvent,
    visibleEvents: visibleEvents,
    settings: settings,
    // Dragging to a time is not choosing an order for the day.
    createsTargetOrder: false,
  );
}

Future<void> saveCalendarManualOrderAfterDrop(
  ProviderContainer container, {
  required DateTime sourceDate,
  required DateTime targetDate,
  required int targetIndex,
  required CalendarEvent originalEvent,
  required CalendarEvent movedEvent,
  required List<CalendarEvent> visibleEvents,
  required AppSettings settings,
  bool createsTargetOrder = true,
}) async {
  final sourceKey = calendarDateKey(sourceDate);
  final targetKey = calendarDateKey(targetDate);
  final originalOrderKey = calendarEventOrderKey(originalEvent);
  final movedOrderKey = calendarEventOrderKey(movedEvent);
  final categoryOrder = settings.categories
      .map((category) => category.id)
      .toList();
  final manualOrders = <String, CalendarManualEventOrder>{
    ...settings.calendarManualEventOrders,
  };
  final deviceId = await container.read(settingsRepositoryProvider).deviceId();
  final now = DateTime.now();

  // A multi-day event can still cover the day it was dragged from; that day's
  // order is then left alone. Without a stored order the day keeps following
  // the default sort.
  final sourceOrder = manualOrders[sourceKey]?.eventKeys;
  if (sourceOrder != null &&
      sourceKey != targetKey &&
      !calendarEventListedOnDay(
        movedEvent,
        sourceDate,
        calendarDayAfter(sourceDate, 1),
      )) {
    manualOrders[sourceKey] = CalendarManualEventOrder(
      eventKeys: [
        for (final key in sourceOrder)
          if (key != originalOrderKey) key,
      ],
      updatedAt: now,
      deviceId: deviceId,
    );
  }

  final targetOrder = manualOrders[targetKey]?.eventKeys;
  if (createsTargetOrder || targetOrder != null) {
    final existingTarget = calendarEventsForDay(visibleEvents, targetDate)
        .where(
          (candidate) =>
              calendarEventOrderKey(candidate) != originalOrderKey &&
              calendarEventOrderKey(candidate) != movedOrderKey &&
              candidate.id != originalEvent.id,
        )
        .toList();
    final sortedTarget = sortedCalendarEvents(
      existingTarget,
      priority: settings.calendarEventSortPriority,
      categoryOrder: categoryOrder,
      manualOrder: targetOrder ?? const <String>[],
    );
    final insertionIndex = calendarEventInsertionIndex(
      sortedTarget,
      movedEvent,
      targetIndex,
    );
    sortedTarget.insert(insertionIndex, movedEvent);
    manualOrders[targetKey] = CalendarManualEventOrder(
      eventKeys: calendarOrderKeepingHidden(
        _storedOrderKeys(sortedTarget),
        // Rows hidden by a category or a search keep their place.
        previous: [
          for (final key in targetOrder ?? const <String>[])
            if (key != originalOrderKey) key,
        ],
      ),
      updatedAt: now,
      deviceId: deviceId,
    );
  }

  if (identical(
        manualOrders[sourceKey],
        settings.calendarManualEventOrders[sourceKey],
      ) &&
      identical(
        manualOrders[targetKey],
        settings.calendarManualEventOrders[targetKey],
      )) {
    return;
  }
  final updatedSettings = settings.copyWith(
    calendarManualEventOrders: manualOrders,
  );
  await _persistCalendarManualOrder(
    container,
    previous: settings,
    updated: updatedSettings,
  );
}

Future<void> _persistCalendarManualOrder(
  ProviderContainer container, {
  required AppSettings previous,
  required AppSettings updated,
}) async {
  // [previous] is the snapshot from before the drag, its dialog and the event
  // save. Only the dates this drop changed are written, onto the orders as
  // they are now, so another date merged meanwhile is kept.
  final changed = {
    for (final entry in updated.calendarManualEventOrders.entries)
      if (!identical(
        previous.calendarManualEventOrders[entry.key],
        entry.value,
      ))
        entry.key: entry.value,
  };
  AppSettings apply(AppSettings latest) => latest.copyWith(
    calendarManualEventOrders: {
      ...latest.calendarManualEventOrders,
      ...changed,
    },
  );
  final settingsNotifier = container.read(appSettingsProvider.notifier);
  final before = settingsNotifier.state;
  final shown = settingsNotifier.state = apply(before);
  try {
    final repository = container.read(settingsRepositoryProvider);
    await repository.updateLatest(apply);
    if (identical(settingsNotifier.state, shown)) {
      settingsNotifier.state = repository.load();
    }
    await container.read(syncServiceProvider).queueSettingsBackup();
  } on Object {
    if (identical(settingsNotifier.state, shown)) {
      settingsNotifier.state = before;
    }
    rethrow;
  }
}

/// Manual order keys for stored events; timetable projections are positional
/// only and never persisted (#771).
List<String> _storedOrderKeys(Iterable<CalendarEvent> events) => [
  for (final event in events) calendarEventOrderKey(event),
];
