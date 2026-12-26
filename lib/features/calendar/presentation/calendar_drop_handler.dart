import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/update/update_required_view.dart';
import '../../events/application/event_command_service.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/event_save_failure.dart';
import '../../timetable/presentation/timetable_schedule.dart';
import '../application/calendar_day_events.dart';
import '../application/calendar_drop_service.dart';

/// Runs the save of a drop. When the event was deleted or changed while it was
/// dragged, or the write failed, it is left as it is and the user is told.
Future<CalendarEvent?> _saveCalendarDrop(
  WidgetRef ref,
  Future<CalendarEvent?> Function() move,
) async {
  try {
    return await move();
  } on EventEditTargetGone {
    _showDropTargetChanged(ref);
  } on StateError {
    // The recurring moves report a changed occurrence this way.
    _showDropTargetChanged(ref);
  } on Object {
    if (ref.context.mounted) {
      EventChangeNotice.of(ref.context).show('일정을 옮기지 못했어요. 다시 시도해 주세요.');
    }
  }
  return null;
}

void _showDropTargetChanged(WidgetRef ref) {
  if (!ref.context.mounted) return;
  ScaffoldMessenger.maybeOf(ref.context)?.showSnackBar(
    SnackBar(content: Text(ref.context.tr('일정이 바뀌었어요. 다시 확인해 주세요.'))),
  );
}

/// The update check right before a recurring move is written.
bool _dropBlockedByUpdate(WidgetRef ref) {
  if (!updateRequired(ref)) return false;
  if (ref.context.mounted) showUpdateRequiredNotice(ref.context, ref);
  return true;
}

Future<void> handleCalendarEventDrop(
  BuildContext context,
  WidgetRef ref,
  CalendarEventDragPayload drag,
  DateTime targetDate,
  int targetIndex, {
  // The month grid passes the rows it drew (search-filtered) and its settings
  // so the drop index is read against what the user saw.
  ({List<CalendarEvent> events, AppSettings settings})? shown,
}) async {
  final event = drag.event;
  if (!calendarEventCanDropOnDate(event, targetDate)) {
    return;
  }
  if (blockedByRequiredUpdate(context, ref)) return;
  // The order save runs after awaits the dropping view can be removed during.
  final container = ProviderScope.containerOf(context, listen: false);
  final normalizedTarget = calendarDateOnly(targetDate);
  // A fixed event only reorders the day it was dropped on.
  final sourceDate = calendarEventCanMove(event)
      ? calendarDateOnly(drag.grabbedDate)
      : normalizedTarget;
  final movedStartDate = drag.startDateFor(normalizedTarget);
  final AppSettings settings = shown?.settings ?? ref.read(appSettingsProvider);
  final visibleEvents =
      shown?.events ??
      await _shownDropRangeEvents(
        context,
        ref,
        container,
        settings,
        sourceDate,
        normalizedTarget,
      );
  if (visibleEvents == null || !context.mounted) {
    return;
  }
  if (updateRequired(ref)) {
    if (context.mounted) showUpdateRequiredNotice(context, ref);
    return;
  }

  var movedEvent = event;
  if (!isSameCalendarDay(sourceDate, normalizedTarget)) {
    if (event.isRecurring) {
      final scope = await _showCalendarRecurringDragScopeDialog(context);
      if (scope == null || !context.mounted) {
        return;
      }
      if (updateRequired(ref)) {
        if (context.mounted) showUpdateRequiredNotice(context, ref);
        return;
      }
      final result = await _saveCalendarDrop(
        ref,
        () => moveRecurringCalendarEvent(
          container,
          event,
          movedStartDate,
          scope,
          blockedByUpdate: () => _dropBlockedByUpdate(ref),
        ),
      );
      if (result == null) {
        return;
      }
      movedEvent = result;
    } else {
      final commands = ref.read(eventCommandServiceProvider);
      final result = await _saveCalendarDrop(
        ref,
        () => commands.moveEvent(
          event,
          (latest) => shiftCalendarEventToDate(latest, movedStartDate),
        ),
      );
      if (result == null) {
        return;
      }
      movedEvent = result;
    }
  }

  await saveCalendarManualOrderAfterDrop(
    container,
    sourceDate: sourceDate,
    targetDate: normalizedTarget,
    targetIndex: targetIndex,
    originalEvent: event,
    movedEvent: movedEvent,
    visibleEvents: visibleEvents,
    settings: settings,
  );
}

/// Events of the drop's source-to-target range as the day lists show them,
/// or null when [context] unmounted while loading.
Future<List<CalendarEvent>?> _shownDropRangeEvents(
  BuildContext context,
  WidgetRef ref,
  ProviderContainer container,
  AppSettings settings,
  DateTime sourceDate,
  DateTime targetDate,
) async {
  final events = await calendarDropRangeEvents(
    container,
    settings,
    sourceDate,
    targetDate,
  );
  if (!context.mounted) {
    return null;
  }
  // Lists show lecture-mode rows and only the searched events; match both so
  // the drop index counts the rows the user saw.
  final searchQuery = ref.read(calendarSearchQueryProvider);
  return withLectureModeChanges(
    context,
    ref.read(timetableStoreProvider),
    lectureModeChangesShown(settings, searchQuery) ? [targetDate] : const [],
    filterVisibleCalendarEvents(events, settings, searchQuery),
  );
}

Future<void> handleCalendarEventTimeDrop(
  BuildContext context,
  WidgetRef ref,
  CalendarEvent event,
  DateTime targetStart,
) async {
  if (!calendarEventCanMove(event) ||
      event.allDay ||
      event.startAt == targetStart) {
    return;
  }
  if (blockedByRequiredUpdate(context, ref)) return;
  // The order save runs after awaits the dropping view can be removed during.
  final container = ProviderScope.containerOf(context, listen: false);
  final sourceDate = calendarDateOnly(event.startAt);
  final targetDate = calendarDateOnly(targetStart);
  final settings = ref.read(appSettingsProvider);
  final events = await calendarDropRangeEvents(
    container,
    settings,
    sourceDate,
    targetDate,
  );
  final visibleEvents = filterVisibleCalendarEvents(events, settings, '');
  if (!context.mounted) {
    return;
  }
  if (updateRequired(ref)) {
    if (context.mounted) showUpdateRequiredNotice(context, ref);
    return;
  }

  final CalendarEvent movedEvent;
  if (event.isRecurring) {
    final scope = await _showCalendarRecurringDragScopeDialog(context);
    if (scope == null || !context.mounted) {
      return;
    }
    if (updateRequired(ref)) {
      if (context.mounted) showUpdateRequiredNotice(context, ref);
      return;
    }
    final result = await _saveCalendarDrop(
      ref,
      () => moveRecurringCalendarEventToStart(
        container,
        event,
        targetStart,
        scope,
        blockedByUpdate: () => _dropBlockedByUpdate(ref),
      ),
    );
    if (result == null) {
      return;
    }
    movedEvent = result;
  } else {
    final commands = ref.read(eventCommandServiceProvider);
    final result = await _saveCalendarDrop(
      ref,
      () => commands.moveEvent(
        event,
        (latest) => shiftCalendarEventToStart(latest, targetStart),
      ),
    );
    if (result == null) {
      return;
    }
    movedEvent = result;
  }

  await saveCalendarOrderAfterTimeDrop(
    container,
    sourceDate: sourceDate,
    targetDate: targetDate,
    originalEvent: event,
    movedEvent: movedEvent,
    visibleEvents: visibleEvents,
    settings: settings,
  );
}

Future<RecurringDragScope?> _showCalendarRecurringDragScopeDialog(
  BuildContext context,
) {
  return showDialog<RecurringDragScope>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.tr('반복 일정 이동')),
      content: Text(context.tr('이 반복 일정의 어느 범위를 이동할까요?')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('취소')),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(RecurringDragScope.onlyThis),
          child: Text(context.tr('이 일정만')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(RecurringDragScope.future),
          child: Text(context.tr('이후 일정')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(RecurringDragScope.all),
          child: Text(context.tr('전체 반복')),
        ),
      ],
    ),
  );
}

@visibleForTesting
Future<void> debugDropCalendarEventAtTime(
  BuildContext context,
  WidgetRef ref,
  CalendarEvent event,
  DateTime targetStart,
) => handleCalendarEventTimeDrop(context, ref, event, targetStart);

@visibleForTesting
Future<void> debugDropCalendarEventOnDate(
  BuildContext context,
  WidgetRef ref,
  CalendarEvent event,
  DateTime targetDate, {
  int targetIndex = 0,
  DateTime? grabbedDate,
}) => handleCalendarEventDrop(
  context,
  ref,
  CalendarEventDragPayload(event, grabbedDate: grabbedDate),
  targetDate,
  targetIndex,
);
