import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/calendar/calendar_period_label.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/calendar_date_color.dart';
import '../../../core/theme/event_completion_style.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/time/calendar_clock.dart';
import '../../../core/update/update_required_view.dart';
import '../../../core/weather/weather_widgets.dart';
import '../../../core/widgets/reorder_slide.dart';
import '../../ads/day_list_ad.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/event_completion_action.dart';
import '../../events/presentation/design_event_row.dart';
import '../../events/presentation/event_details_panel.dart';
import '../../timetable/presentation/timetable_schedule.dart';
import '../application/calendar_day_events.dart';
import '../widgets/calendar_event_drag_layer.dart';
import '../widgets/calendar_week_strip.dart';
import '../widgets/edge_pull.dart';
import '../widgets/schedule_timeline_view.dart';
import '../widgets/semester_rail.dart';
import 'calendar_drop_handler.dart';
import 'calendar_load_error.dart';
import 'calendar_month_view.dart' show openNewEventEditor;
import 'calendar_page_navigation.dart';
import 'calendar_quick_view.dart';
import '../widgets/design_two_pane.dart';
import '../widgets/page_motion.dart';

class WeekPageView extends StatelessWidget {
  const WeekPageView({
    super.key,
    required this.selectedDate,
    required this.settings,
    required this.searchQuery,
    required this.showAllDayScheduleEvents,
    required this.onShowAllDayScheduleEventsChanged,
    required this.onWeekDelta,
    required this.onDateSelected,
    required this.externalEventDragActive,
    required this.externalEventDragInteractionActive,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
  });

  final DateTime selectedDate;
  final AppSettings settings;
  final String searchQuery;
  final bool showAllDayScheduleEvents;
  final ValueChanged<bool> onShowAllDayScheduleEventsChanged;
  final ValueChanged<int> onWeekDelta;
  final void Function(DateTime date, List<CalendarEvent> events) onDateSelected;
  final bool externalEventDragActive;
  final bool externalEventDragInteractionActive;
  final ValueChanged<bool> onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;

  @override
  Widget build(BuildContext context) {
    final pages = _DatePageView(
      pointerNavigationKey: const ValueKey('week-pointer-navigation'),
      selectedDate: selectedDate,
      daysPerPage: 7,
      turnAxis: pageTurnAxis(settings),
      allowVerticalMouseWheel:
          settings.weekDayLayoutMode == WeekDayLayoutMode.list,
      pageDelta: (from, to) {
        final fromStart = calendarWeekRange(
          from,
          settings.weekStartsOnMonday,
        ).start;
        final toStart = calendarWeekRange(
          to,
          settings.weekStartsOnMonday,
        ).start;
        return calendarDayDifference(toStart, fromStart) ~/ 7;
      },
      onPageDelta: onWeekDelta,
      // The weeks on either side are already built, out of sight.
      pageBuilder: (context, pageDate) => DayListAdScope(
        inSight: DateUtils.isSameDay(pageDate, selectedDate),
        child: _CalendarWeekPage(
          selectedDate: pageDate,
          settings: settings,
          searchQuery: searchQuery,
          showAllDayScheduleEvents: showAllDayScheduleEvents,
          onShowAllDayScheduleEventsChanged: onShowAllDayScheduleEventsChanged,
          onDateSelected: onDateSelected,
          externalEventDragActive: externalEventDragActive,
          externalEventDragInteractionActive:
              externalEventDragInteractionActive,
          onEventDragStateChanged: onEventDragStateChanged,
          onEventDragInteractionStateChanged:
              onEventDragInteractionStateChanged,
        ),
      ),
    );
    if (settings.weekDayLayoutMode == WeekDayLayoutMode.schedule) return pages;
    if (!usesDesignedDayLists(context)) return _belowAd(pages);
    return Column(
      children: [
        PagePiece(
          part: PagePart.strip,
          child: CalendarWeekStrip(
            selectedDate: selectedDate,
            settings: settings,
            searchQuery: searchQuery,
            onDateSelected: (date) => onDateSelected(date, const []),
            bordered: !_inPane(context),
            semesterLines: false,
          ),
        ),
        const PagePiece(child: AdBanner.fixed()),
        Expanded(
          child: _inPane(context)
              ? _DayPane(
                  header: PagePiece(
                    child: _WeekPaneTitle(
                      range: calendarWeekRange(
                        selectedDate,
                        settings.weekStartsOnMonday,
                      ),
                      selectedDate: selectedDate,
                      settings: settings,
                    ),
                  ),
                  child: pages,
                )
              : pages,
        ),
      ],
    );
  }
}

Widget _belowAd(Widget pages) => Column(
  children: [
    const PagePiece(child: AdBanner.fixed()),
    Expanded(child: pages),
  ],
);

/// 주·일 보기가 공유하는 날짜 페이지. 한 페이지는 [daysPerPage]일이다.
class _DatePageView extends StatefulWidget {
  const _DatePageView({
    required this.pointerNavigationKey,
    required this.selectedDate,
    required this.daysPerPage,
    required this.turnAxis,
    required this.allowVerticalMouseWheel,
    required this.pageDelta,
    required this.onPageDelta,
    required this.pageBuilder,
  });

  final Key pointerNavigationKey;
  final DateTime selectedDate;
  final int daysPerPage;
  final Axis turnAxis;
  final bool allowVerticalMouseWheel;
  final int Function(DateTime from, DateTime to) pageDelta;
  final ValueChanged<int> onPageDelta;
  final Widget Function(BuildContext context, DateTime pageDate) pageBuilder;

  @override
  State<_DatePageView> createState() => _DatePageViewState();
}

class _DatePageViewState extends State<_DatePageView>
    with CalendarPageNavigation<_DatePageView> {
  late final DateTime _anchorDate;
  late final _edgePull = EdgePullController(
    currentPage: () => currentPage,
    turnAxis: () => turnAxis,
    jump: jumpByPage,
  );

  @override
  void initState() {
    super.initState();
    _anchorDate = calendarDateOnly(widget.selectedDate);
  }

  @override
  void dispose() {
    _edgePull.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _DatePageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!controller.hasClients) {
      return;
    }
    final targetPage =
        calendarInitialPage +
        widget.pageDelta(_anchorDate, widget.selectedDate);
    if (targetPage == currentPage) {
      return;
    }
    // Where the swipe commits at scroll end (Windows), a plain rebuild (e.g.
    // an event reload) still carries the last reported date: it is not a
    // request to pull the swipe back. A changed date is explicit navigation.
    if (targetPage == reportedPage &&
        DateUtils.isSameDay(oldWidget.selectedDate, widget.selectedDate)) {
      return;
    }
    startExternalPageAnimation(targetPage);
  }

  @override
  Widget build(BuildContext context) {
    return buildCalendarPager(
      key: widget.pointerNavigationKey,
      pageBuilder: (context, index) {
        final pageOffset = index - calendarInitialPage;
        // _anchorDate는 페이지 위치 계산용이다. 선택 날짜가 있는 페이지에는 실제 선택 날짜를 넘긴다.
        final pageDate =
            pageOffset == widget.pageDelta(_anchorDate, widget.selectedDate)
            ? calendarDateOnly(widget.selectedDate)
            : shiftCalendarDateByDays(
                _anchorDate,
                pageOffset * widget.daysPerPage,
              );
        return EdgePullPage(
          controller: _edgePull,
          page: index,
          child: Builder(
            builder: (context) => widget.pageBuilder(context, pageDate),
          ),
        );
      },
    );
  }

  @override
  Axis get turnAxis => widget.turnAxis;

  @override
  void reportPageDelta(int delta) => widget.onPageDelta(delta);

  @override
  void handlePointerSignal(PointerSignalEvent event) {
    if (_edgePull.handleWheel(event)) return;
    navigateFromPointerDelta(
      event,
      pointerPageNavigationDelta(
        context,
        event,
        allowVerticalMouseWheel: widget.allowVerticalMouseWheel,
      ),
    );
  }
}

class _CalendarWeekPage extends ConsumerWidget {
  const _CalendarWeekPage({
    required this.selectedDate,
    required this.settings,
    required this.searchQuery,
    required this.showAllDayScheduleEvents,
    required this.onShowAllDayScheduleEventsChanged,
    required this.onDateSelected,
    required this.externalEventDragActive,
    required this.externalEventDragInteractionActive,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
  });

  final DateTime selectedDate;
  final AppSettings settings;
  final String searchQuery;
  final bool showAllDayScheduleEvents;
  final ValueChanged<bool> onShowAllDayScheduleEventsChanged;
  final void Function(DateTime date, List<CalendarEvent> events) onDateSelected;
  final bool externalEventDragActive;
  final bool externalEventDragInteractionActive;
  final ValueChanged<bool> onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = calendarWeekRange(selectedDate, settings.weekStartsOnMonday);
    final eventsAsync = ref.watch(eventsInRangeProvider(range));
    return eventsAsync.when(
      skipLoadingOnReload: true,
      data: (events) {
        final visibleEvents = filterVisibleCalendarEvents(
          events,
          settings,
          searchQuery,
        );
        if (settings.weekDayLayoutMode == WeekDayLayoutMode.schedule) {
          final days = List.generate(
            7,
            (index) => calendarDayAfter(range.start, index),
          );
          return BesideSemesterRail(
            firstDay: range.start,
            dayCount: 7,
            events: visibleEvents,
            builder: (context, rest) => TimetableSchedule(
              days: days,
              events: rest,
              showLectureModeChanges: lectureModeChangesShown(
                settings,
                searchQuery,
              ),
              builder: (scheduleEvents, classActions) => AdBannerSpace(
                builder: (context, adHeight) => ScheduleTimelineView(
                  adHeight: adHeight,
                  eventActions: _gatedClassActions(context, ref, classActions),
                  days: days,
                  holidayDates: {
                    for (final day in days)
                      if (settings.calendarShowHolidays &&
                          ref
                              .read(koreanHolidayServiceProvider)
                              .isPublicHoliday(day))
                        calendarDateOnly(day),
                  },
                  events: scheduleEvents,
                  selectedDate: selectedDate,
                  use24HourTime: settings.use24HourTime,
                  showAllDayEvents: showAllDayScheduleEvents,
                  holidayBackgroundEnabled:
                      settings.calendarHolidayBackgroundEnabled,
                  holidayColorValue: settings.holidayCategory.colorValue,
                  centerEventTitles:
                      settings.calendarEventTitleAlignment ==
                      CalendarEventTitleAlignment.center,
                  eventSortPriority: settings.calendarEventSortPriority,
                  categoryOrder: settings.categories
                      .map((category) => category.id)
                      .toList(),
                  weekStartsOnMonday: settings.weekStartsOnMonday,
                  onEventDropped: (drag, targetDate, targetIndex) =>
                      handleCalendarEventDrop(
                        context,
                        ref,
                        drag,
                        targetDate,
                        targetIndex,
                      ),
                  onEventTimeDropped: (event, targetStart) =>
                      handleCalendarEventTimeDrop(
                        context,
                        ref,
                        event,
                        targetStart,
                      ),
                  onEventDragStateChanged: onEventDragStateChanged,
                  onEventDragInteractionStateChanged:
                      onEventDragInteractionStateChanged,
                  externalEventDragActive: externalEventDragActive,
                  externalEventDragInteractionActive:
                      externalEventDragInteractionActive,
                  onShowAllDayEventsChanged: onShowAllDayScheduleEventsChanged,
                  onEventSelected: (event) => _openEvent(context, ref, event),
                  onDateSelected: (date) => onDateSelected(
                    date,
                    calendarEventsForDay(visibleEvents, date),
                  ),
                ),
              ),
            ),
          );
        }
        return BesideSemesterRail(
          firstDay: range.start,
          dayCount: 7,
          events: visibleEvents,
          builder: (context, rest) => LectureModeChanges(
            days: lectureModeChangesShown(settings, searchQuery)
                ? calendarDaysIn(range)
                : const [],
            events: rest,
            builder: (displayEvents) => CalendarDayPanels(
              selectedDate: selectedDate,
              weekStartsOnMonday: settings.weekStartsOnMonday,
              showLunarDates: settings.showLunarDates,
              centerEventTitles:
                  settings.calendarEventTitleAlignment ==
                  CalendarEventTitleAlignment.center,
              use24HourTime: settings.use24HourTime,
              eventSortPriority: settings.calendarEventSortPriority,
              categoryOrder: settings.categories
                  .map((category) => category.id)
                  .toList(),
              manualEventOrders: settings.calendarManualEventOrders,
              events: displayEvents,
              externalEventDragActive: externalEventDragActive,
              onEventDropped: dropBesideRail(
                (drag, targetDate, targetIndex) => handleCalendarEventDrop(
                  context,
                  ref,
                  drag,
                  targetDate,
                  targetIndex,
                ),
                all: visibleEvents,
                shown: rest,
                priority: settings.calendarEventSortPriority,
                categoryOrder: settings.categories
                    .map((category) => category.id)
                    .toList(),
                manualEventOrders: settings.calendarManualEventOrders,
              )!,
              onEventDragStateChanged: onEventDragStateChanged,
              onEventDragInteractionStateChanged:
                  onEventDragInteractionStateChanged,
              onDateSelected: onDateSelected,
            ),
          ),
        );
      },
      error: (error, stackTrace) => CalendarLoadError(range: range),
      loading: () => const Center(child: CircularProgressIndicator()),
    );
  }
}

class DayPageView extends StatelessWidget {
  const DayPageView({
    super.key,
    required this.selectedDate,
    required this.settings,
    required this.searchQuery,
    required this.showAllDayScheduleEvents,
    required this.onShowAllDayScheduleEventsChanged,
    required this.onDayDelta,
    required this.onDateSelected,
    required this.externalEventDragActive,
    required this.externalEventDragInteractionActive,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
  });

  final DateTime selectedDate;
  final AppSettings settings;
  final String searchQuery;
  final bool showAllDayScheduleEvents;
  final ValueChanged<bool> onShowAllDayScheduleEventsChanged;
  final ValueChanged<int> onDayDelta;
  final ValueChanged<DateTime> onDateSelected;
  final bool externalEventDragActive;
  final bool externalEventDragInteractionActive;
  final ValueChanged<bool> onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;

  @override
  Widget build(BuildContext context) {
    final pages = _DatePageView(
      pointerNavigationKey: const ValueKey('day-pointer-navigation'),
      selectedDate: selectedDate,
      daysPerPage: 1,
      turnAxis: pageTurnAxis(settings),
      allowVerticalMouseWheel:
          settings.weekDayLayoutMode == WeekDayLayoutMode.list,
      pageDelta: (from, to) => calendarDayDifference(to, from),
      onPageDelta: onDayDelta,
      // The days on either side are already built, out of sight.
      pageBuilder: (context, pageDate) => DayListAdScope(
        inSight: DateUtils.isSameDay(pageDate, selectedDate),
        child: _CalendarDayPage(
          date: pageDate,
          settings: settings,
          searchQuery: searchQuery,
          showAllDayScheduleEvents: showAllDayScheduleEvents,
          onShowAllDayScheduleEventsChanged: onShowAllDayScheduleEventsChanged,
          onDateSelected: onDateSelected,
          externalEventDragActive: externalEventDragActive,
          externalEventDragInteractionActive:
              externalEventDragInteractionActive,
          onEventDragStateChanged: onEventDragStateChanged,
          onEventDragInteractionStateChanged:
              onEventDragInteractionStateChanged,
        ),
      ),
    );
    if (!usesDesignedDayLists(context)) {
      return settings.weekDayLayoutMode == WeekDayLayoutMode.list
          ? _belowAd(pages)
          : pages;
    }
    return Column(
      children: [
        PagePiece(
          part: PagePart.strip,
          child: CalendarWeekStrip(
            selectedDate: selectedDate,
            settings: settings,
            searchQuery: searchQuery,
            markSelected: true,
            onDateSelected: onDateSelected,
            bordered:
                !_inPane(context) ||
                settings.weekDayLayoutMode == WeekDayLayoutMode.schedule,
            semesterLines: settings.weekDayLayoutMode == WeekDayLayoutMode.list,
          ),
        ),
        if (settings.weekDayLayoutMode == WeekDayLayoutMode.list)
          const PagePiece(child: AdBanner.fixed()),
        Expanded(
          child:
              _inPane(context) &&
                  settings.weekDayLayoutMode == WeekDayLayoutMode.list
              ? _DayPane(child: pages)
              : pages,
        ),
      ],
    );
  }
}

class _CalendarDayPage extends ConsumerWidget {
  const _CalendarDayPage({
    required this.date,
    required this.settings,
    required this.searchQuery,
    required this.showAllDayScheduleEvents,
    required this.onShowAllDayScheduleEventsChanged,
    required this.onDateSelected,
    required this.externalEventDragActive,
    required this.externalEventDragInteractionActive,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
  });

  final DateTime date;
  final AppSettings settings;
  final String searchQuery;
  final bool showAllDayScheduleEvents;
  final ValueChanged<bool> onShowAllDayScheduleEventsChanged;
  final ValueChanged<DateTime> onDateSelected;
  final bool externalEventDragActive;
  final bool externalEventDragInteractionActive;
  final ValueChanged<bool> onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eventsAsync = ref.watch(
      eventsInRangeProvider(calendarDayRange(date)),
    );
    return eventsAsync.when(
      skipLoadingOnReload: true,
      data: (events) {
        // The schedule timeline always places the real interval (#696).
        final visibleEvents = calendarEventsForDay(
          filterVisibleCalendarEvents(events, settings, searchQuery),
          date,
          allOverlapping: true,
        );
        if (settings.weekDayLayoutMode == WeekDayLayoutMode.schedule) {
          return BesideSemesterRail(
            firstDay: date,
            dayCount: 1,
            events: visibleEvents,
            builder: (context, rest) => TimetableSchedule(
              days: [date],
              events: rest,
              showLectureModeChanges: lectureModeChangesShown(
                settings,
                searchQuery,
              ),
              builder: (scheduleEvents, classActions) => AdBannerSpace(
                builder: (context, adHeight) => ScheduleTimelineView(
                  adHeight: adHeight,
                  eventActions: _gatedClassActions(context, ref, classActions),
                  days: [date],
                  showDateHeader: false,
                  events: scheduleEvents,
                  selectedDate: date,
                  use24HourTime: settings.use24HourTime,
                  showAllDayEvents: showAllDayScheduleEvents,
                  holidayBackgroundEnabled:
                      settings.calendarHolidayBackgroundEnabled,
                  holidayColorValue: settings.holidayCategory.colorValue,
                  centerEventTitles:
                      settings.calendarEventTitleAlignment ==
                      CalendarEventTitleAlignment.center,
                  eventSortPriority: settings.calendarEventSortPriority,
                  categoryOrder: settings.categories
                      .map((category) => category.id)
                      .toList(),
                  weekStartsOnMonday: settings.weekStartsOnMonday,
                  onEventDropped: (drag, targetDate, targetIndex) =>
                      handleCalendarEventDrop(
                        context,
                        ref,
                        drag,
                        targetDate,
                        targetIndex,
                      ),
                  onEventTimeDropped: (event, targetStart) =>
                      handleCalendarEventTimeDrop(
                        context,
                        ref,
                        event,
                        targetStart,
                      ),
                  onEventDragStateChanged: onEventDragStateChanged,
                  onEventDragInteractionStateChanged:
                      onEventDragInteractionStateChanged,
                  externalEventDragActive: externalEventDragActive,
                  externalEventDragInteractionActive:
                      externalEventDragInteractionActive,
                  onShowAllDayEventsChanged: onShowAllDayScheduleEventsChanged,
                  onEventSelected: (event) => _openEvent(context, ref, event),
                  onDateSelected: onDateSelected,
                ),
              ),
            ),
          );
        }
        return PagePiece(
          child: EventDetailsPanel(
            date: date,
            colorWeekdayOnly: true,
            events: orderedCalendarEventsForDay(
              visibleEvents,
              date,
              priority: settings.calendarEventSortPriority,
              categoryOrder: settings.categories
                  .map((category) => category.id)
                  .toList(),
              manualEventOrders: settings.calendarManualEventOrders,
            ),
            onEventDropped: (drag, targetDate, targetIndex) =>
                handleCalendarEventDrop(
                  context,
                  ref,
                  drag,
                  targetDate,
                  targetIndex,
                ),
            onEventDragStateChanged: onEventDragStateChanged,
            onEventDragInteractionStateChanged:
                onEventDragInteractionStateChanged,
          ),
        );
      },
      error: (error, stackTrace) =>
          CalendarLoadError(range: calendarDayRange(date)),
      loading: () => const Center(child: CircularProgressIndicator()),
    );
  }
}

typedef CalendarDayPanelBuilder =
    Widget Function(
      DateTime day, {
      bool Function(CalendarEvent event)? hides,
      Widget? footer,
    });

/// Days with their events, which can be moved between the days: a week, or
/// what [layout] places.
class CalendarDayPanels extends StatefulWidget {
  const CalendarDayPanels({
    super.key,
    required this.selectedDate,
    required this.weekStartsOnMonday,
    required this.showLunarDates,
    required this.centerEventTitles,
    required this.use24HourTime,
    required this.eventSortPriority,
    required this.categoryOrder,
    required this.manualEventOrders,
    required this.events,
    required this.externalEventDragActive,
    required this.onEventDropped,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
    required this.onDateSelected,
    this.layout,
  });

  /// Replaces the week. [panel] is one day, [pills] the lasting
  /// events of a range.
  final Widget Function(
    BuildContext context,
    CalendarDayPanelBuilder panel,
    Widget Function(CalendarRange range) pills,
  )?
  layout;
  final DateTime selectedDate;
  final bool weekStartsOnMonday;
  final bool showLunarDates;
  final bool centerEventTitles;
  final bool use24HourTime;
  final CalendarEventSortPriority eventSortPriority;
  final List<String> categoryOrder;
  final Map<String, CalendarManualEventOrder> manualEventOrders;
  final List<CalendarEvent> events;
  final bool externalEventDragActive;
  final CalendarEventDropCallback onEventDropped;
  final ValueChanged<bool> onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;
  final void Function(DateTime date, List<CalendarEvent> events) onDateSelected;

  @override
  State<CalendarDayPanels> createState() => _CalendarDayPanelsState();
}

class _CalendarDayPanelsState extends State<CalendarDayPanels> {
  static const _fallbackDraggedExtent = 42.0;

  final Map<String, GlobalKey> _itemMeasureKeys = {};
  CalendarEvent? _draggingEvent;
  DateTime? _hoverDate;
  int? _hoverIndex;
  double _draggedExtent = _fallbackDraggedExtent;
  bool _eventDropAccepted = false;
  bool _settlingAcceptedDrop = false;

  @override
  void didUpdateWidget(covariant CalendarDayPanels oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.externalEventDragActive &&
        !widget.externalEventDragActive &&
        _draggingEvent == null &&
        (_hoverDate != null || _hoverIndex != null || _eventDropAccepted)) {
      final settleAcceptedDrop = _eventDropAccepted;
      _hoverDate = null;
      _hoverIndex = null;
      _eventDropAccepted = false;
      _draggedExtent = _fallbackDraggedExtent;
      _settlingAcceptedDrop = settleAcceptedDrop;
      if (settleAcceptedDrop) {
        _finishAcceptedDropSettlement();
      }
    }
    if (_draggingEvent == null && !identical(oldWidget.events, widget.events)) {
      _itemMeasureKeys.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final draggingEvent = _effectiveDraggingEvent;
    final range = calendarWeekRange(
      widget.selectedDate,
      widget.weekStartsOnMonday,
    );
    final days = List.generate(
      7,
      (index) => calendarDayAfter(range.start, index),
    );
    final compact = MediaQuery.sizeOf(context).width < 720;

    if (widget.layout case final layout?) {
      return layout(
        context,
        (day, {hides, footer}) =>
            _panel(day, draggingEvent, hides: hides, footer: footer),
        _lastingPills,
      );
    }

    if (compact) {
      final designed = usesDesignedDayLists(context);
      return ListView.separated(
        padding: designed
            ? EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 12)
            : const EdgeInsets.fromLTRB(12, 0, 12, 12),
        itemBuilder: (context, itemIndex) {
          if (designed && itemIndex == 0) {
            return _lastingPills(range);
          }
          if (itemIndex > days.length) return const DayListAd();
          final day = days[designed ? itemIndex - 1 : itemIndex];
          return _panel(day, draggingEvent);
        },
        separatorBuilder: (context, index) =>
            SizedBox(height: designed ? 0 : 8),
        itemCount: days.length + (designed ? 2 : 0),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final day in days)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Builder(
                  builder: (context) {
                    final dayEvents = orderedCalendarEventsForDay(
                      widget.events,
                      day,
                      priority: widget.eventSortPriority,
                      categoryOrder: widget.categoryOrder,
                      manualEventOrders: widget.manualEventOrders,
                    );
                    return _WeekDayPanel(
                      day: day,
                      selected: isSameCalendarDay(day, widget.selectedDate),
                      events: dayEvents,
                      centerEventTitles: widget.centerEventTitles,
                      use24HourTime: widget.use24HourTime,
                      compact: false,
                      draggingEvent: draggingEvent,
                      hoverDate: _hoverDate,
                      hoverIndex: _hoverIndex,
                      draggedExtent: _draggedExtent,
                      itemMeasureKeys: _itemMeasureKeys,
                      onEventDropped: widget.onEventDropped,
                      onEventDragStateChanged: _setEventDragging,
                      onEventDragInteractionStateChanged:
                          widget.onEventDragInteractionStateChanged,
                      eventDropAccepted: _eventDropAccepted,
                      settlingAcceptedDrop: _settlingAcceptedDrop,
                      onEventDropAccepted: _setEventDropAccepted,
                      onDropHoverChanged: _setDropHover,
                      onTap: () => widget.onDateSelected(day, dayEvents),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _lastingPills(CalendarRange range) => DesignLastingPills(
    events: sortedCalendarEvents(
      widget.events.where(
        (event) =>
            isLastingEvent(event) && event.overlaps(range.start, range.end),
      ),
      priority: widget.eventSortPriority,
      categoryOrder: widget.categoryOrder,
    ),
    onTap: (event) => showQuickEventDetails(context, event),
    draggable: (event, pill) {
      // An event from before the range is held by its first day here.
      final start = calendarDateOnly(event.startAt);
      final day = start.isBefore(range.start) ? range.start : start;
      return CalendarEventDraggable(
        key: ValueKey('week-lasting-drag-${event.id}'),
        event: event,
        grabbedDateAt: (_) => day,
        onDragStateChanged: (active) => _setEventDragging(event, day, active),
        onDragInteractionStateChanged:
            widget.onEventDragInteractionStateChanged,
        child: pill,
      );
    },
  );

  Widget _panel(
    DateTime day,
    CalendarEvent? draggingEvent, {
    bool Function(CalendarEvent event)? hides,
    Widget? footer,
  }) {
    final dayEvents = orderedCalendarEventsForDay(
      widget.events,
      day,
      priority: widget.eventSortPriority,
      categoryOrder: widget.categoryOrder,
      manualEventOrders: widget.manualEventOrders,
    );
    return _WeekDayPanel(
      day: day,
      selected: isSameCalendarDay(day, widget.selectedDate),
      events: dayEvents,
      centerEventTitles: widget.centerEventTitles,
      use24HourTime: widget.use24HourTime,
      compact: true,
      designed: widget.layout != null || usesDesignedDayLists(context),
      hides: hides ?? isLastingEvent,
      footer: footer,
      draggingEvent: draggingEvent,
      hoverDate: _hoverDate,
      hoverIndex: _hoverIndex,
      draggedExtent: _draggedExtent,
      itemMeasureKeys: _itemMeasureKeys,
      onEventDropped: widget.onEventDropped,
      onEventDragStateChanged: _setEventDragging,
      onEventDragInteractionStateChanged:
          widget.onEventDragInteractionStateChanged,
      eventDropAccepted: _eventDropAccepted,
      settlingAcceptedDrop: _settlingAcceptedDrop,
      onEventDropAccepted: _setEventDropAccepted,
      onDropHoverChanged: _setDropHover,
      onTap: () => widget.onDateSelected(day, dayEvents),
    );
  }

  CalendarEvent? get _effectiveDraggingEvent {
    if (_draggingEvent != null) {
      return _draggingEvent;
    }
    if (!widget.externalEventDragActive) {
      return null;
    }
    return activeCalendarEventDrag.value?.event;
  }

  void _setEventDragging(
    CalendarEvent event,
    DateTime sourceDate,
    bool dragging,
  ) {
    // The drop's save can finish after this week view has been removed; the
    // page must still leave the drag this view started.
    if (!mounted) {
      if (!dragging && _isSameCalendarEventOrNull(_draggingEvent, event)) {
        widget.onEventDragStateChanged(false);
      }
      return;
    }
    if (dragging) {
      final measureKey = _weekEventMeasureKey(event, sourceDate);
      final renderObject = _itemMeasureKeys[measureKey]?.currentContext
          ?.findRenderObject();
      final measuredHeight = renderObject is RenderBox
          ? renderObject.size.height
          : _fallbackDraggedExtent;
      final sourceEvents = orderedCalendarEventsForDay(
        widget.events,
        sourceDate,
        priority: widget.eventSortPriority,
        categoryOrder: widget.categoryOrder,
        manualEventOrders: widget.manualEventOrders,
      );
      final sourceIndex = sourceEvents.indexWhere(
        (candidate) => isSameCalendarEvent(candidate, event),
      );
      setState(() {
        _draggingEvent = event;
        _hoverDate = calendarDateOnly(sourceDate);
        _hoverIndex = sourceIndex < 0 ? sourceEvents.length : sourceIndex;
        _draggedExtent = measuredHeight + 6;
        _eventDropAccepted = false;
        _settlingAcceptedDrop = false;
      });
      widget.onEventDragStateChanged(true);
      return;
    }
    if (!_isSameCalendarEventOrNull(_draggingEvent, event)) {
      return;
    }
    final settleAcceptedDrop = _eventDropAccepted;
    setState(() {
      _draggingEvent = null;
      _hoverDate = null;
      _hoverIndex = null;
      _draggedExtent = _fallbackDraggedExtent;
      _eventDropAccepted = false;
      _settlingAcceptedDrop = settleAcceptedDrop;
    });
    if (settleAcceptedDrop) {
      _finishAcceptedDropSettlement();
    }
    widget.onEventDragStateChanged(false);
  }

  void _finishAcceptedDropSettlement() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _settlingAcceptedDrop) {
        setState(() => _settlingAcceptedDrop = false);
      }
    });
  }

  void _setDropHover(DateTime? date, int? index) {
    if (date == null || index == null) {
      if (_hoverDate == null && _hoverIndex == null) return;
      setState(() {
        _hoverDate = null;
        _hoverIndex = null;
      });
      return;
    }
    if (_hoverDate != null &&
        isSameCalendarDay(_hoverDate!, date) &&
        _hoverIndex == index) {
      return;
    }
    setState(() {
      _hoverDate = date;
      _hoverIndex = index;
    });
  }

  void _setEventDropAccepted(CalendarEvent event) {
    final draggingEvent = _effectiveDraggingEvent;
    if (_eventDropAccepted) {
      return;
    }
    if (draggingEvent == null) {
      setState(() {
        _hoverDate = null;
        _hoverIndex = null;
      });
      return;
    }
    if (!_isSameCalendarEventOrNull(draggingEvent, event)) return;
    setState(() => _eventDropAccepted = true);
  }
}

class _WeekDayPanel extends ConsumerWidget {
  const _WeekDayPanel({
    required this.day,
    required this.selected,
    required this.events,
    required this.centerEventTitles,
    required this.use24HourTime,
    required this.compact,
    required this.draggingEvent,
    required this.hoverDate,
    required this.hoverIndex,
    required this.draggedExtent,
    required this.itemMeasureKeys,
    required this.onEventDropped,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
    required this.eventDropAccepted,
    required this.settlingAcceptedDrop,
    required this.onEventDropAccepted,
    required this.onDropHoverChanged,
    required this.onTap,
    this.designed = false,
    this.hides = isLastingEvent,
    this.footer,
  });

  final bool designed;

  /// Events shown elsewhere. Their places in the order count.
  final bool Function(CalendarEvent event) hides;
  final Widget? footer;
  final DateTime day;
  final bool selected;
  final List<CalendarEvent> events;
  final bool centerEventTitles;
  final bool use24HourTime;
  final bool compact;
  final CalendarEvent? draggingEvent;
  final DateTime? hoverDate;
  final int? hoverIndex;
  final double draggedExtent;
  final Map<String, GlobalKey> itemMeasureKeys;
  final CalendarEventDropCallback onEventDropped;
  final void Function(CalendarEvent event, DateTime sourceDate, bool dragging)
  onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;
  final bool eventDropAccepted;
  final bool settlingAcceptedDrop;
  final ValueChanged<CalendarEvent> onEventDropAccepted;
  final void Function(DateTime? date, int? index) onDropHoverChanged;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final settings = ref.watch(appSettingsProvider);
    final color =
        calendarDateAccent(
          day,
          isHoliday:
              settings.calendarShowHolidays &&
              ref.read(koreanHolidayServiceProvider).isPublicHoliday(day),
          holidayColorValue: settings.holidayCategory.colorValue,
          brightness: colorScheme.brightness,
        ) ??
        colorScheme.onSurface;
    final visibleEvents = compact && !designed
        ? events.take(4).toList()
        : events;
    final eventChildren = _eventChildren(
      context,
      ref,
      visibleEvents,
      designed: designed,
    );
    return _WeekDayDropTarget(
      date: day,
      events: visibleEvents,
      draggingEvent: draggingEvent,
      itemMeasureKeys: itemMeasureKeys,
      onEventDropped: onEventDropped,
      onEventDropAccepted: onEventDropAccepted,
      onDropHoverChanged: onDropHoverChanged,
      child: designed
          ? Padding(
              key: ValueKey(
                'week-day-panel-${day.year}-${day.month}-${day.day}',
              ),
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
              child: DesignDayBlock(
                day: day,
                onTap: onTap,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [...eventChildren, ?footer],
                ),
              ),
            )
          : Material(
              key: ValueKey(
                'week-day-panel-${day.year}-${day.month}-${day.day}',
              ),
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(10),
              child: Semantics(
                container: true,
                button: true,
                selected: selected,
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selected
                            ? colorScheme.primary
                            : colorScheme.outlineVariant,
                        width: selected ? 1.4 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          label: [
                            DateFormat.MMMMEEEEd(
                              Localizations.localeOf(context).toLanguageTag(),
                            ).format(day),
                            if (isSameCalendarDay(
                              day,
                              CalendarClock.todayOf(context),
                            ))
                              context.tr('오늘'),
                          ].join(', '),
                          excludeSemantics: true,
                          child: LayoutBuilder(
                            builder: (context, constraints) => Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    key: ValueKey(
                                      'week-list-weekday-${day.year}-${day.month}-${day.day}',
                                    ),
                                    DateFormat.E(
                                      Localizations.localeOf(
                                        context,
                                      ).toLanguageTag(),
                                    ).format(day),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: color,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                // 좁은 창에서는 날짜가 패널 폭을 넘지 않도록 잘라내지 않고 축소한다.
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: constraints.maxWidth,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      '${day.month}/${day.day}',
                                      style: TextStyle(
                                        color: color,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        CalendarWeather(date: day),
                        if (events.isEmpty &&
                            !(hoverDate != null &&
                                isSameCalendarDay(hoverDate!, day)))
                          Text(
                            context.tr('일정 없음'),
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(color: colorScheme.outline),
                          )
                        else if (compact)
                          Column(
                            children: [
                              ...eventChildren,
                              if (events.length > visibleEvents.length)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '+${events.length - visibleEvents.length}',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelSmall,
                                  ),
                                ),
                            ],
                          )
                        else
                          Expanded(
                            child: ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: eventChildren,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  List<Widget> _eventChildren(
    BuildContext context,
    WidgetRef ref,
    List<CalendarEvent> visibleEvents, {
    required bool designed,
  }) {
    Widget flag(CalendarEvent event) => designed
        ? DesignEventRow(
            event: event,
            onTap: () => _openEvent(context, ref, event),
          )
        : WeekEventFlag(
            event: event,
            centerTitle: centerEventTitles,
            use24HourTime: use24HourTime,
          );
    final gap = designed ? 0.0 : 6.0;
    final draggedKey = draggingEvent == null
        ? null
        : calendarEventOrderKey(draggingEvent!);
    final targetActive =
        hoverDate != null && isSameCalendarDay(hoverDate!, day);
    final remainingCount = visibleEvents
        .where((event) => calendarEventOrderKey(event) != draggedKey)
        .length;
    final insertionIndex = targetActive
        ? (hoverIndex ?? remainingCount).clamp(0, remainingCount).toInt()
        : null;
    final children = <Widget>[];
    var remainingIndex = 0;
    final completedSignature = Object.hashAll(
      visibleEvents
          .where((event) => event.completed)
          .map(calendarEventOrderKey),
    );
    for (var index = 0; index < visibleEvents.length; index++) {
      final event = visibleEvents[index];
      final eventKey = calendarEventOrderKey(event);
      final dragged = eventKey == draggedKey;
      if (!dragged) {
        children.add(
          _WeekEventInsertionGap(
            key: ValueKey(
              'week-event-gap-${day.toIso8601String()}-$remainingIndex',
            ),
            active: insertionIndex == remainingIndex,
            extent: draggedExtent,
            animate: !settlingAcceptedDrop,
            child:
                eventDropAccepted &&
                    insertionIndex == remainingIndex &&
                    draggingEvent != null
                ? Padding(
                    padding: EdgeInsets.only(bottom: gap),
                    child: IgnorePointer(
                      child: KeyedSubtree(
                        key: ValueKey(
                          'week-event-accepted-preview-${calendarEventOrderKey(draggingEvent!)}',
                        ),
                        child: flag(draggingEvent!),
                      ),
                    ),
                  )
                : null,
          ),
        );
      }
      if (designed && hides(event)) {
        if (!dragged) remainingIndex += 1;
        continue;
      }
      final segmentKey = _weekEventMeasureKey(event, day);
      final measureKey = itemMeasureKeys.putIfAbsent(segmentKey, GlobalKey.new);
      final entry = Padding(
        padding: EdgeInsets.only(bottom: gap),
        child: SizedBox(
          key: measureKey,
          child: CalendarEventDraggable(
            key: ValueKey('week-event-drag-$segmentKey'),
            event: event,
            grabbedDateAt: (_) => day,
            onDragStateChanged: (active) =>
                onEventDragStateChanged(event, day, active),
            onDragInteractionStateChanged: onEventDragInteractionStateChanged,
            child: designed
                ? flag(event)
                : EventCompletionAction(
                    event: event,
                    builder: (onDoubleTap) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _openEvent(context, ref, event),
                      onDoubleTap: onDoubleTap,
                      child: flag(event),
                    ),
                  ),
          ),
        ),
      );
      // A completed event slides to the end of the day (#1270).
      children.add(
        ReorderSlide(
          key: ValueKey('week-event-slide-$eventKey'),
          index: index,
          trigger: completedSignature,
          child: settlingAcceptedDrop
              ? entry
              : TweenAnimationBuilder<double>(
                  key: ValueKey('week-event-entry-$eventKey'),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  tween: Tween<double>(end: dragged ? 0 : 1),
                  child: entry,
                  builder: (context, factor, child) => ClipRect(
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: factor,
                      child: child,
                    ),
                  ),
                ),
        ),
      );
      if (!dragged) {
        remainingIndex += 1;
      }
    }
    children.add(
      _WeekEventInsertionGap(
        key: ValueKey(
          'week-event-gap-${day.toIso8601String()}-$remainingIndex',
        ),
        active: insertionIndex == remainingIndex,
        extent: draggedExtent,
        animate: !settlingAcceptedDrop,
        child:
            eventDropAccepted &&
                insertionIndex == remainingIndex &&
                draggingEvent != null
            ? Padding(
                padding: EdgeInsets.only(bottom: gap),
                child: IgnorePointer(
                  child: KeyedSubtree(
                    key: ValueKey(
                      'week-event-accepted-preview-${calendarEventOrderKey(draggingEvent!)}',
                    ),
                    child: flag(draggingEvent!),
                  ),
                ),
              )
            : null,
      ),
    );
    return children;
  }
}

class _WeekDayDropTarget extends StatelessWidget {
  const _WeekDayDropTarget({
    required this.date,
    required this.events,
    required this.draggingEvent,
    required this.itemMeasureKeys,
    required this.onEventDropped,
    required this.onEventDropAccepted,
    required this.onDropHoverChanged,
    required this.child,
  });

  final DateTime date;
  final List<CalendarEvent> events;
  final CalendarEvent? draggingEvent;
  final Map<String, GlobalKey> itemMeasureKeys;
  final CalendarEventDropCallback onEventDropped;
  final ValueChanged<CalendarEvent> onEventDropAccepted;
  final void Function(DateTime? date, int? index) onDropHoverChanged;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DragTarget<CalendarEventDragPayload>(
      onWillAcceptWithDetails: (details) {
        if (!calendarEventCanDropOnDate(details.data.event, date)) {
          return false;
        }
        onDropHoverChanged(date, _targetIndex(details.offset));
        return true;
      },
      onMove: (details) {
        onDropHoverChanged(date, _targetIndex(details.offset));
      },
      onLeave: (_) => onDropHoverChanged(null, null),
      onAcceptWithDetails: (details) {
        final targetIndex = _targetIndex(details.offset);
        onDropHoverChanged(date, targetIndex);
        onEventDropAccepted(details.data.event);
        unawaited(
          performCalendarEventDrop(
            details.data.event,
            () => onEventDropped(details.data, date, targetIndex),
          ),
        );
      },
      builder: (context, candidateData, rejectedData) => child,
    );
  }

  int _targetIndex(Offset globalOffset) {
    final dragged = draggingEvent;
    final draggedKey = dragged == null ? null : calendarEventOrderKey(dragged);
    final others = [
      for (final event in events)
        if (calendarEventOrderKey(event) != draggedKey) event,
    ];
    var index = others.length;
    for (var position = 0; position < others.length; position++) {
      final event = others[position];
      final renderObject = itemMeasureKeys[_weekEventMeasureKey(event, date)]
          ?.currentContext
          ?.findRenderObject();
      if (renderObject is RenderBox && renderObject.hasSize) {
        final bounds =
            renderObject.localToGlobal(Offset.zero) & renderObject.size;
        if (globalOffset.dy < bounds.center.dy) {
          index = position;
          break;
        }
      }
    }
    return dragged == null
        ? index
        : calendarEventInsertionIndex(others, dragged, index);
  }
}

class _WeekEventInsertionGap extends StatelessWidget {
  const _WeekEventInsertionGap({
    super.key,
    required this.active,
    required this.extent,
    required this.animate,
    this.child,
  });

  final bool active;
  final double extent;
  final bool animate;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final content = active
        ? SizedBox(height: extent, child: child)
        : const SizedBox.shrink();
    if (!animate) {
      return content;
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: content,
    );
  }
}

class WeekEventFlag extends StatelessWidget {
  const WeekEventFlag({
    super.key,
    required this.event,
    required this.centerTitle,
    required this.use24HourTime,
  });

  final CalendarEvent event;
  final bool centerTitle;
  final bool use24HourTime;

  @override
  Widget build(BuildContext context) {
    final categoryColor = Color(event.colorValue);
    final eventColor = calendarEventAccentColor(
      context,
      categoryColor,
      completed: event.completed,
    );
    final backgroundColor = calendarEventBackgroundColor(
      context,
      categoryColor,
      completed: event.completed,
    );
    final title = context.l10n.eventTitle(event.title, holiday: event.holiday);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              event.allDay
                  ? title
                  : '$title  ${calendarTimeLabel(event.startAt, locale: Localizations.localeOf(context).toLanguageTag(), use24HourTime: use24HourTime)}',
              maxLines: 2,
              textAlign: centerTitle ? TextAlign.center : TextAlign.start,
              overflow: TextOverflow.ellipsis,
              style: calendarEventCompletionStyle(
                context,
                TextStyle(
                  color: eventColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
                completed: event.completed,
                eventColor: categoryColor,
                backgroundColor: backgroundColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

bool _isSameCalendarEventOrNull(CalendarEvent? first, CalendarEvent? second) {
  return first != null && second != null && isSameCalendarEvent(first, second);
}

String _weekEventMeasureKey(CalendarEvent event, DateTime date) {
  return '${calendarEventOrderKey(event)}@${calendarDateKey(date)}';
}

Map<String, VoidCallback> _gatedClassActions(
  BuildContext context,
  WidgetRef ref,
  Map<String, VoidCallback> actions,
) => {
  for (final entry in actions.entries)
    entry.key: () {
      if (blockedByRequiredUpdate(context, ref)) return;
      entry.value();
    },
};

@visibleForTesting
Map<String, VoidCallback> debugGatedClassActions(
  BuildContext context,
  WidgetRef ref,
  Map<String, VoidCallback> actions,
) => _gatedClassActions(context, ref, actions);

void _openEvent(BuildContext context, WidgetRef ref, CalendarEvent event) {
  if (openTimetableProjection(context, ref, event)) return;
  showQuickEventDetails(context, event);
}

bool _inPane(BuildContext context) =>
    DailyDesignTokens.of(context).design == DailyDesign.twoPane;

/// The list of the two-pane week and day views, rounded below the week.
class _DayPane extends StatelessWidget {
  const _DayPane({required this.child, this.header});

  final Widget? header;
  final Widget child;

  @override
  Widget build(BuildContext context) => GrowingPane(
    closedHeight: twoPaneClosedHeight,
    child: Builder(
      builder: (context) => Material(
        key: const ValueKey('design-day-panel'),
        color:
            PageMotion.hidesBackground(context) &&
                PageMotion.maybeOf(context)!.shared.contains(PagePart.fullPane)
            ? Colors.transparent
            : DailyDesignTokens.of(context).group,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            ?header,
            Expanded(child: child),
          ],
        ),
      ),
    ),
  );
}

class _WeekPaneTitle extends ConsumerWidget {
  const _WeekPaneTitle({
    required this.range,
    required this.selectedDate,
    required this.settings,
  });

  final CalendarRange range;
  final DateTime selectedDate;
  final AppSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = DailyDesignTokens.of(context);
    final today = CalendarClock.todayOf(context);
    final thisWeek = !today.isBefore(range.start) && today.isBefore(range.end);
    final days =
        '${designDateLabel(context, range.start)} – '
        '${designDateLabel(context, calendarDayAfter(range.start, 6))}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 4),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                text: thisWeek ? context.tr('이번 주') : days,
                children: [
                  if (thisWeek)
                    TextSpan(
                      text: '  $days',
                      style: designMetaStyle(
                        context,
                      ).copyWith(fontSize: 15, fontWeight: FontWeight.w400),
                    ),
                ],
              ),
              style: TextStyle(
                fontSize: 22,
                height: 1.2,
                letterSpacing: -0.7,
                fontWeight: FontWeight.w700,
                color: tokens.ink,
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('week-add-event'),
            tooltip: context.tr('일정 추가'),
            onPressed: () => unawaited(
              openNewEventEditor(context, ref, selectedDate, settings),
            ),
            style: IconButton.styleFrom(
              backgroundColor: tokens.accent,
              foregroundColor: tokens.onAccent,
              fixedSize: const Size.square(44),
              shape: const CircleBorder(),
            ),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }
}
