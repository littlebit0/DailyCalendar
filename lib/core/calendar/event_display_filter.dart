import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_category.dart';
import '../settings/app_settings.dart';
import 'calendar_event_ordering.dart';

/// Whether [filterVisibleCalendarEvents] currently restricts anything, so the
/// header filter button reflects every applied condition, not only search.
/// Hidden ids of categories that no longer exist cannot be cleared from the
/// filter sheet and hide nothing, so they do not count. [unlisted] categories
/// still have events, so the sheet shows them and they do count (#1579).
bool calendarDisplayFilterActive(
  AppSettings settings,
  String searchQuery, {
  Iterable<EventCategory> unlisted = const [],
}) {
  if (searchQuery.trim().isNotEmpty) return true;
  if (!settings.calendarShowHolidays || settings.calendarDdayOnly) return true;
  final hidden = settings.hiddenCategoryIds.toSet();
  return settings.categories
      .followedBy(unlisted)
      .any((category) => hidden.contains(category.id));
}

/// The calendar's display policy (hidden categories, holidays, D-day only and
/// the current search). The month grid and the day panel both apply it, so a
/// live database result never shows what the calendar itself hides.
List<CalendarEvent> filterVisibleCalendarEvents(
  Iterable<CalendarEvent> events,
  AppSettings settings,
  String searchQuery,
) {
  final hidden = settings.hiddenCategoryIds.toSet();
  final query = searchQuery.trim().toLowerCase();
  final filtered = events.where((event) {
    if (!settings.calendarShowHolidays && event.holiday) {
      return false;
    }
    if (hidden.contains(event.category.id)) {
      return false;
    }
    if (settings.calendarDdayOnly && !event.showDday) {
      return false;
    }
    if (query.isEmpty) {
      return true;
    }
    final searchable = [
      event.title,
      event.memo,
      event.location,
      event.url,
      event.weather,
      settings.currentCategory(event.category).label,
      // The title keeps only the short course name (#1276).
      event.lms?.courseTitle,
    ].whereType<String>().join(' ').toLowerCase();
    return searchable.contains(query);
  });
  return sortedCalendarEvents(
    filtered,
    priority: settings.calendarEventSortPriority,
    categoryOrder: settings.categories.map((category) => category.id).toList(),
  );
}
