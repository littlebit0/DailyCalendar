import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_span.dart';
import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/calendar/korean_lunar_calendar.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/calendar_date_color.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/time/calendar_clock.dart';
import '../../../core/weather/weather_widgets.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/design_event_row.dart';
import '../application/calendar_day_events.dart';
import 'calendar_event_drag_layer.dart';
import 'calendar_month_grid.dart' show CalendarWeekdayHeader;
import 'semester_rail.dart';

/// Whether the redesigned phone layout of the week, day and quick views is on.
bool usesDesignedDayLists(BuildContext context) =>
    DailyDesignTokens.of(context) != null &&
    MediaQuery.sizeOf(context).width < 720;

Color designDayColor(
  BuildContext context,
  WidgetRef ref,
  AppSettings settings,
  DateTime day,
) =>
    calendarDateAccent(
      day,
      isHoliday:
          settings.calendarShowHolidays &&
          ref.read(koreanHolidayServiceProvider).isPublicHoliday(day),
      holidayColorValue: settings.holidayCategory.colorValue,
      brightness: Theme.of(context).brightness,
    ) ??
    Theme.of(context).colorScheme.onSurface;

/// One week above the week and day lists: lasting events as lines, the rest as
/// dots. Tapping a day selects it.
class CalendarWeekStrip extends ConsumerWidget {
  const CalendarWeekStrip({
    super.key,
    required this.selectedDate,
    required this.settings,
    required this.searchQuery,
    required this.onDateSelected,
    this.markSelected = false,
    this.markedDate,
    this.showWeekdays = true,
    this.bordered = true,
    this.events,
    this.month,
    this.height,
    this.onEventDropped,
    this.semesterLines = true,
  });

  static const _maxLines = 3;

  final DateTime selectedDate;
  final AppSettings settings;
  final String searchQuery;
  final ValueChanged<DateTime> onDateSelected;

  /// The day view rings the day it shows; the week view shows them all.
  final bool markSelected;

  /// The selected day when [selectedDate] only names the week.
  final DateTime? markedDate;
  final bool showWeekdays;
  final bool bordered;

  /// Visible events that cover the week; null reads them here.
  final List<CalendarEvent>? events;

  /// Days of other months are faint, or left out as the settings say.
  final DateTime? month;

  /// Null fits what the week shows.
  final double? height;

  /// Lets an event of the day list be dropped on a date.
  final CalendarEventDropCallback? onEventDropped;

  /// False where the semester rail beside the strip shows the periods.
  final bool semesterLines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = DailyDesignTokens.of(context)!;
    if (showWeekdays && tokens.design == DailyDesign.scroll) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
        child: CalendarCompactMonth(
          month: selectedDate,
          selectedDate: selectedDate,
          settings: settings,
          searchQuery: searchQuery,
          onlySelectedWeek: true,
          markSelected: markSelected,
          onDateSelected: onDateSelected,
        ),
      );
    }
    final range = calendarWeekRange(selectedDate, settings.weekStartsOnMonday);
    final days = calendarDaysIn(range);
    var events =
        this.events ??
        filterVisibleCalendarEvents(
          ref.watch(eventsInRangeProvider(range)).value ?? const [],
          settings,
          searchQuery,
        );
    if (!semesterLines && tokens.design == DailyDesign.rail) {
      events = withoutBands(events, semesterBands(events, range.start, 7));
    }
    final height = this.height;
    // The scroll design has the lasting events in a row below the calendar.
    final band = tokens.design == DailyDesign.scroll;
    final marksWeek =
        band &&
        days.any((day) => isSameCalendarDay(day, markedDate ?? selectedDate));
    // The date, the gaps and the dots take 51.
    final maxLines = band
        ? 0
        : height == null
        ? _maxLines
        : ((height - 51) ~/ 4).clamp(0, _maxLines);
    final lines = layoutCalendarEventLanes(
      (events.where(isLastingEvent).toList()
            ..sort((a, b) => a.startAt.compareTo(b.startAt)))
          .map((event) => CalendarEventSpan.fromEvent(event, range.start))
          .whereType<CalendarEventSpan>(),
    ).where((span) => span.lane < maxLines).toList();
    final lanes = lines.fold(0, (m, s) => s.lane + 1 > m ? s.lane + 1 : m);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: DecoratedBox(
        key: const ValueKey('calendar-week-strip'),
        decoration: BoxDecoration(
          color: marksWeek ? tokens.group : null,
          borderRadius: band ? BorderRadius.circular(16) : null,
          border: bordered && !band
              ? Border(bottom: BorderSide(color: tokens.line))
              : null,
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth / 7;
            // The circle keeps its size; only the weekday follows the text size.
            final head = showWeekdays
                ? 30 + 1.35 * MediaQuery.textScalerOf(context).scale(12)
                : 29.0;
            return Stack(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final day in days)
                      SizedBox(
                        width: width,
                        height: height,
                        child: _outside(day) && !settings.showAdjacentMonthDates
                            ? null
                            : CalendarEventDateDropTarget(
                                date: day,
                                onEventDropped: onEventDropped,
                                child: _day(
                                  context,
                                  ref,
                                  tokens,
                                  day,
                                  calendarEventsForDay(events, day),
                                  head: head,
                                  linesHeight: band ? 0 : lanes * 4.0 + 4,
                                  band: band,
                                ),
                              ),
                      ),
                  ],
                ),
                for (final line in lines)
                  Positioned(
                    left:
                        line.startCol * width +
                        (_startsAt(line.event, days[line.startCol]) ? 3 : 0),
                    width:
                        line.span * width -
                        (_startsAt(line.event, days[line.startCol]) ? 3 : 0) -
                        (isSameCalendarDay(
                              eventLastDay(line.event),
                              days[line.endCol],
                            )
                            ? 3
                            : 0),
                    top: head + 2 + line.lane * 4.0,
                    height: 2.5,
                    child: IgnorePointer(
                      child: ColoredBox(color: Color(line.event.colorValue)),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  bool _outside(DateTime day) =>
      month != null && (day.month != month!.month || day.year != month!.year);

  bool _startsAt(CalendarEvent event, DateTime day) =>
      isSameCalendarDay(event.startAt, day);

  Widget _day(
    BuildContext context,
    WidgetRef ref,
    DailyDesignTokens tokens,
    DateTime day,
    List<CalendarEvent> events, {
    required double head,
    required double linesHeight,
    required bool band,
  }) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final today = isSameCalendarDay(day, CalendarClock.todayOf(context));
    final selected =
        markSelected && isSameCalendarDay(day, markedDate ?? selectedDate);
    final color = _outside(day)
        ? Theme.of(context).colorScheme.outline
        : designDayColor(context, ref, settings, day);
    final lunar = settings.showLunarDates && !band
        ? const KoreanLunarCalendar().fromSolar(day)
        : null;
    final own = events.where((event) => !isLastingEvent(event)).toList();
    final holiday =
        settings.calendarHolidayBackgroundEnabled &&
        settings.calendarShowHolidays &&
        ref.read(koreanHolidayServiceProvider).isPublicHoliday(day);
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: [
        DateFormat.MMMMEEEEd(locale).format(day),
        if (today) context.tr('오늘'),
        events.isEmpty
            ? context.tr('일정 없음')
            : context.tr('일정 {count}개', args: {'count': events.length}),
      ].join(', '),
      onTap: () => onDateSelected(day),
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('week-strip-${day.year}-${day.month}-${day.day}'),
        onTap: () => onDateSelected(day),
        child: Container(
          decoration: BoxDecoration(
            color: holiday && !band
                ? Color(
                    settings.holidayCategory.colorValue,
                  ).withValues(alpha: 0.08)
                : null,
          ),
          foregroundDecoration: selected && band
              ? BoxDecoration(
                  border: Border.all(color: tokens.accent, width: 2),
                  borderRadius: BorderRadius.circular(10),
                )
              : null,
          padding: band ? EdgeInsets.zero : const EdgeInsets.only(bottom: 4),
          child: Column(
            children: [
              SizedBox(
                height: head,
                child: Column(
                  children: [
                    if (showWeekdays)
                      Text(
                        DateFormat.E(locale).format(day),
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.3,
                          color: day.weekday >= DateTime.saturday
                              ? color
                              : tokens.sub,
                        ),
                      ),
                    const Spacer(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 27,
                          height: 27,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(
                              tokens.markRadius,
                            ),
                            color: today
                                ? tokens.mark
                                : selected && !band
                                ? tokens.soft
                                : null,
                          ),
                          child: FittedBox(
                            child: Text(
                              '${day.day}',
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.1,
                                letterSpacing: -0.5,
                                fontWeight: today || selected
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: today ? tokens.onMark : color,
                              ),
                            ),
                          ),
                        ),
                        if (lunar != null)
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                lunar.shortLabel,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  letterSpacing: -0.4,
                                  color: tokens.dim,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              SizedBox(height: linesHeight),
              SizedBox(
                height: band ? 10 : 14,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final event in own.take(own.length > 3 ? 2 : 3))
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 1.5),
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: band && event.completed
                                  ? null
                                  : Color(event.colorValue),
                              border: band && event.completed
                                  ? Border.all(
                                      color: Color(event.colorValue),
                                      width: 1.5,
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      if (own.length > 3)
                        Text(
                          '+${own.length - 2}',
                          style: TextStyle(fontSize: 11, color: tokens.sub),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The calendar above a day list: a month, or the week of the selected date,
/// with dots for the events. Its height is fixed so a list can keep its place.
class CalendarCompactMonth extends ConsumerWidget {
  const CalendarCompactMonth({
    super.key,
    required this.month,
    required this.selectedDate,
    required this.settings,
    required this.searchQuery,
    required this.onDateSelected,
    this.onEventDropped,
    this.onlySelectedWeek = false,
    this.markSelected = true,
    this.rowHeight,
  });

  static const _headerHeight = 24.0;
  static const _rowsHeight = 330.0;
  static const _weekRowHeight = 58.0;
  static const monthHeight = _headerHeight + _rowsHeight;
  static const weekHeight = _headerHeight + _weekRowHeight;

  final DateTime month;
  final DateTime selectedDate;
  final AppSettings settings;
  final String searchQuery;
  final ValueChanged<DateTime> onDateSelected;
  final CalendarEventDropCallback? onEventDropped;
  final bool onlySelectedWeek;
  final bool markSelected;

  /// Height of each week, without the row of weekday names; null fills the
  /// fixed height.
  final double? rowHeight;

  /// Weeks of [month] with at least one of its days.
  static int weeksOf(DateTime month, bool weekStartsOnMonday) {
    final days = calendarDaysIn(calendarMonthRange(month, weekStartsOnMonday));
    return [
      for (var start = 0; start < days.length; start += 7)
        if (days.skip(start).take(7).any((day) => day.month == month.month))
          start,
    ].length;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = onlySelectedWeek
        ? calendarWeekRange(selectedDate, settings.weekStartsOnMonday)
        : calendarMonthRange(month, settings.weekStartsOnMonday);
    final events = filterVisibleCalendarEvents(
      ref.watch(eventsInRangeProvider(range)).value ?? const [],
      settings,
      searchQuery,
    );
    final days = calendarDaysIn(range);
    // The range has six weeks; the last ones can belong to the next month.
    final weeks = onlySelectedWeek
        ? 1
        : weeksOf(month, settings.weekStartsOnMonday);
    return Column(
      children: [
        if (rowHeight == null)
          SizedBox(
            height: _headerHeight,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.15,
              child: CalendarWeekdayHeader(
                weekStartsOnMonday: settings.weekStartsOnMonday,
              ),
            ),
          ),
        for (var week = 0; week < weeks; week++)
          CalendarWeekStrip(
            key: ValueKey('compact-week-$week'),
            selectedDate: days[week * 7],
            markedDate: selectedDate,
            settings: settings,
            searchQuery: searchQuery,
            events: events,
            month: onlySelectedWeek ? null : month,
            height:
                rowHeight ??
                (DailyDesignTokens.of(context)!.design == DailyDesign.scroll
                    ? 44
                    : onlySelectedWeek
                    ? _weekRowHeight
                    : _rowsHeight / weeks),
            markSelected: markSelected,
            showWeekdays: false,
            bordered: false,
            onEventDropped: onEventDropped,
            onDateSelected: onDateSelected,
          ),
      ],
    );
  }
}

/// A day of the week list, quick view or search results: a large date on the
/// left and its events on the right.
class DesignDayBlock extends ConsumerWidget {
  const DesignDayBlock({
    super.key,
    required this.day,
    required this.child,
    this.caption,
    this.onTap,
  });

  final DateTime day;
  final Widget child;

  /// Replaces the lunar date beside the weekday.
  final String? caption;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = DailyDesignTokens.of(context)!;
    final settings = ref.watch(appSettingsProvider);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final today = isSameCalendarDay(day, CalendarClock.todayOf(context));
    final color = designDayColor(context, ref, settings, day);
    final small =
        caption ??
        (settings.showLunarDates
            ? const KoreanLunarCalendar().fromSolar(day)?.shortLabel
            : null);
    final weather = WeatherScope.of(context)?.forDate(day);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: tokens.line)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              container: true,
              button: onTap != null,
              header: true,
              label: [
                DateFormat.MMMMEEEEd(locale).format(day),
                if (today) context.tr('오늘'),
                if (weather != null) conditionLabel(context, weather.condition),
              ].join(', '),
              onTap: onTap,
              excludeSemantics: true,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 62,
                    maxWidth: 62,
                    minHeight: 48,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Transform.translate(
                        offset: Offset(today ? -3 : 0, 0),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: today ? tokens.mark : null,
                            borderRadius: BorderRadius.circular(
                              tokens.markRadius,
                            ),
                          ),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: today ? 5 : 0,
                            ),
                            child: Text(
                              '${day.day}',
                              style: TextStyle(
                                fontSize: 24,
                                height: 1.25,
                                letterSpacing: -0.7,
                                fontWeight: FontWeight.w700,
                                color: today ? tokens.onMark : color,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Text.rich(
                        TextSpan(
                          text: DateFormat.E(locale).format(day),
                          children: [
                            if (small != null)
                              TextSpan(
                                text: ' $small',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: tokens.dim,
                                ),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          letterSpacing: -0.2,
                          color: color,
                        ),
                      ),
                      if (weather != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Icon(
                            weatherIcon(weather.condition),
                            size: 16,
                            color: tokens.sub,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

/// Lasting events of the shown days above a list or an hour grid.
class DesignLastingPills extends StatelessWidget {
  const DesignLastingPills({
    super.key,
    required this.events,
    required this.onTap,
    required this.draggable,
  });

  final List<CalendarEvent> events;
  final ValueChanged<CalendarEvent> onTap;

  /// Lets a long press move the event as it does in the lists.
  final Widget Function(CalendarEvent event, Widget pill) draggable;

  @override
  Widget build(BuildContext context) => events.isEmpty
      ? const SizedBox.shrink()
      : SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          primary: false,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: Row(
            children: [
              for (final event in events)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: draggable(
                    event,
                    DesignLastingPill(event: event, onTap: () => onTap(event)),
                  ),
                ),
            ],
          ),
        );
}
