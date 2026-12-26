import '../../features/events/domain/calendar_event.dart';
import '../settings/app_settings.dart';
import 'korean_holiday_service.dart';

Comparator<CalendarEvent> calendarEventComparator({
  required CalendarEventSortPriority priority,
  required List<String> categoryOrder,
  List<String> manualOrder = const <String>[],
  bool completedLast = true,
}) {
  final categoryRanks = <String, int>{
    for (var index = 0; index < categoryOrder.length; index++)
      categoryOrder[index]: index,
  };
  final manualRanks = _manualRanks(manualOrder);
  return (first, second) {
    // Holidays stay at the top of the day (#1300), ahead of completion,
    // manual and category/time order; among themselves the usual rules apply.
    if (first.holiday != second.holiday) {
      return first.holiday ? -1 : 1;
    }
    // Completed events sink below the open ones; each group keeps its own
    // manual and category/time order. Stored manual order is not touched.
    if (completedLast && first.completed != second.completed) {
      return first.completed ? 1 : -1;
    }
    return _compareCalendarEvents(
      first,
      second,
      priority,
      categoryRanks,
      manualRanks,
    );
  };
}

int _compareCalendarEvents(
  CalendarEvent first,
  CalendarEvent second,
  CalendarEventSortPriority priority,
  Map<String, int> categoryRanks,
  Map<String, int> manualRanks,
) {
  final firstManualRank = manualRanks[calendarEventOrderKey(first)];
  final secondManualRank = manualRanks[calendarEventOrderKey(second)];
  if (firstManualRank != null || secondManualRank != null) {
    final manualComparison = (firstManualRank ?? manualRanks.length).compareTo(
      secondManualRank ?? manualRanks.length,
    );
    if (manualComparison != 0) {
      return manualComparison;
    }
  }

  final categoryComparison = _categoryRank(
    first,
    categoryRanks,
  ).compareTo(_categoryRank(second, categoryRanks));
  final startComparison = first.startAt.compareTo(second.startAt);

  if (priority == CalendarEventSortPriority.category) {
    if (categoryComparison != 0) {
      return categoryComparison;
    }
    if (startComparison != 0) {
      return startComparison;
    }
  } else {
    if (startComparison != 0) {
      return startComparison;
    }
    if (categoryComparison != 0) {
      return categoryComparison;
    }
  }

  final endComparison = first.endAt.compareTo(second.endAt);
  if (endComparison != 0) {
    return endComparison;
  }
  final titleComparison = first.title.toLowerCase().compareTo(
    second.title.toLowerCase(),
  );
  if (titleComparison != 0) {
    return titleComparison;
  }
  return first.id.compareTo(second.id);
}

List<CalendarEvent> sortedCalendarEvents(
  Iterable<CalendarEvent> events, {
  required CalendarEventSortPriority priority,
  required List<String> categoryOrder,
  List<String> manualOrder = const <String>[],
  bool completedLast = true,
}) {
  return events.toList()..sort(
    calendarEventComparator(
      priority: priority,
      categoryOrder: categoryOrder,
      manualOrder: manualOrder,
      completedLast: completedLast,
    ),
  );
}

/// Clamps a drop position in [others] (the day's sorted events without the
/// moved one) so holidays stay on top (#1300): another event dropped above a
/// holiday lands right below the holidays, and a holiday moves only among
/// the holidays.
int calendarEventInsertionIndex(
  List<CalendarEvent> others,
  CalendarEvent moved,
  int index,
) {
  final holidayCount = others.where((event) => event.holiday).length;
  return moved.holiday
      ? index.clamp(0, holidayCount).toInt()
      : index.clamp(holidayCount, others.length).toInt();
}

/// [shown] with every key of [previous] it lacks put back right after the key
/// it followed there, or first when it followed none that is left.
List<String> calendarOrderKeepingHidden(
  List<String> shown, {
  required List<String> previous,
}) {
  final result = [...shown];
  final known = {...shown};
  var position = 0;
  for (final key in previous) {
    if (known.add(key)) {
      result.insert(position, key);
      position += 1;
    } else {
      position = result.indexOf(key) + 1;
    }
  }
  return result;
}

String calendarDateKey(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

String calendarEventOrderKey(CalendarEvent event) =>
    event.occurrenceId ?? event.id;

Map<String, int> _manualRanks(List<String> manualOrder) {
  final ranks = <String, int>{};
  for (var index = 0; index < manualOrder.length; index++) {
    final key = manualOrder[index];
    ranks[key] = index;
    // Orders saved (or synced from older versions) with a renamed holiday id
    // still rank the holiday; an explicitly stored current id wins.
    final current = KoreanHolidayService.currentEventId(key);
    if (current != key) {
      ranks.putIfAbsent(current, () => index);
    }
  }
  return ranks;
}

int _categoryRank(CalendarEvent event, Map<String, int> categoryRanks) {
  return categoryRanks[event.category.id] ?? categoryRanks.length;
}
