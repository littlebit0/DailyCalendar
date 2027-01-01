import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/calendar/calendar_event_span.dart';
import '../../../core/calendar/calendar_period_label.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/theme/calendar_date_color.dart';
import '../../../core/theme/event_completion_style.dart';
import '../../../core/time/calendar_clock.dart';
import '../../../core/weather/weather_widgets.dart';
import '../../../core/widgets/smooth_mouse_wheel_scroll_controller.dart';
import '../../ads/day_list_ad.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/design_event_row.dart';
import '../../events/presentation/event_completion_action.dart';
import 'calendar_event_drag_layer.dart';
import 'calendar_month_grid.dart';
import 'calendar_week_strip.dart';
import 'edge_pull.dart';

class ScheduleTimelineView extends StatefulWidget {
  const ScheduleTimelineView({
    super.key,
    required this.days,
    required this.events,
    required this.selectedDate,
    required this.use24HourTime,
    required this.showAllDayEvents,
    required this.holidayBackgroundEnabled,
    required this.holidayColorValue,
    this.showDateHeader = true,
    this.eventActions = const {},
    this.holidayDates,
    this.centerEventTitles = false,
    this.eventSortPriority = CalendarEventSortPriority.time,
    this.categoryOrder = const <String>[],
    this.weekStartsOnMonday = false,
    this.onEventDropped,
    this.onEventTimeDropped,
    this.onEventDragStateChanged,
    this.onEventDragInteractionStateChanged,
    this.externalEventDragActive = false,
    this.externalEventDragInteractionActive = false,
    required this.onShowAllDayEventsChanged,
    required this.onDateSelected,
    this.onEventSelected,
    this.adHeight,
  });

  final Map<String, VoidCallback> eventActions;
  final List<DateTime> days;
  final List<CalendarEvent> events;
  final DateTime selectedDate;
  final bool use24HourTime;
  final bool showAllDayEvents;
  final bool holidayBackgroundEnabled;
  final int holidayColorValue;
  final bool showDateHeader;
  final Set<DateTime>? holidayDates;
  final bool centerEventTitles;
  final CalendarEventSortPriority eventSortPriority;
  final List<String> categoryOrder;
  final bool weekStartsOnMonday;
  final CalendarEventDropCallback? onEventDropped;
  final CalendarEventTimeDropCallback? onEventTimeDropped;
  final ValueChanged<bool>? onEventDragStateChanged;
  final ValueChanged<bool>? onEventDragInteractionStateChanged;
  final bool externalEventDragActive;
  final bool externalEventDragInteractionActive;
  final ValueChanged<bool> onShowAllDayEventsChanged;
  final ValueChanged<DateTime> onDateSelected;

  /// Space for an ad between two hours; null where there is none.
  final double? adHeight;

  /// A tapped event without an action of its own; its day is selected if null.
  final ValueChanged<CalendarEvent>? onEventSelected;

  @override
  State<ScheduleTimelineView> createState() => _ScheduleTimelineViewState();
}

class _ScheduleTimelineViewState extends State<ScheduleTimelineView> {
  // Distance from the top or bottom edge where a held drag starts scrolling.
  static const _dragAutoScrollEdge = 48.0;
  // Fastest scroll step per frame, reached at the very edge.
  static const _dragAutoScrollMaxStep = 14.0;

  ScrollController? _scrollController;
  Timer? _dragAutoScrollTimer;
  double _dragAutoScrollStep = 0;
  VoidCallback? _refreshDragPreview;
  CalendarEvent? _draggingEvent;
  DateTime? _dragPreviewStart;
  DateTime? _acceptedDropDate;
  var _dragInteractionActive = false;
  var _eventDropAccepted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scrollController != null) {
      return;
    }
    var initialScrollOffset = scheduleInitialScrollOffset(
      widget.days,
      widget.events,
      DateTime.now(),
    );
    // Opening at the hour of the ad, the ad comes first.
    if (initialScrollOffset > (_scale.adTop ?? double.infinity)) {
      initialScrollOffset += _scale.adHeight;
    }
    // The hours come after the line at the start.
    if (initialScrollOffset > 0 && EdgePullPage.maybeOf(context) != null) {
      initialScrollOffset += edgeLineHeight;
    }
    _scrollController = Theme.of(context).platform == TargetPlatform.windows
        ? SmoothMouseWheelScrollController(
            initialScrollOffset: initialScrollOffset,
          )
        : ScrollController(initialScrollOffset: initialScrollOffset);
  }

  @override
  void dispose() {
    _stopDragAutoScroll();
    _scrollController?.dispose();
    super.dispose();
  }

  _HourScale get _scale => _scaleOf(widget);

  static _HourScale _scaleOf(ScheduleTimelineView view) => _HourScale(
    adMinute: view.adHeight == null
        ? null
        : scheduleAdMinute(view.days, view.events),
    adHeight: view.adHeight ?? 0,
  );

  /// The hours below the ad stay in place when it comes.
  void _keepHours(ScheduleTimelineView oldWidget) {
    final controller = _scrollController;
    if (widget.adHeight == oldWidget.adHeight ||
        controller == null ||
        !controller.hasClients) {
      return;
    }
    final before = _scaleOf(oldWidget);
    final adTop = before.adTop;
    if (adTop == null || controller.offset <= adTop + before.adHeight) return;
    controller.position.correctBy(
      (widget.adHeight ?? 0) - (oldWidget.adHeight ?? 0),
    );
  }

  @override
  void didUpdateWidget(covariant ScheduleTimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _keepHours(oldWidget);
    if (oldWidget.externalEventDragActive &&
        !widget.externalEventDragActive &&
        _draggingEvent == null) {
      _dragPreviewStart = null;
      _acceptedDropDate = null;
      _eventDropAccepted = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final draggingEvent = _effectiveDraggingEvent;
    final dragInteractionActive =
        _dragInteractionActive || widget.externalEventDragInteractionActive;
    // A day names lasting events in pills above the hours.
    final pills = widget.days.length == 1 && widget.showAllDayEvents
        ? widget.events.where(isLastingEvent).toList()
        : const <CalendarEvent>[];
    final allDayEvents = widget.events
        .where((event) => event.allDay && !pills.contains(event))
        .toList();
    final showAllDayArea = widget.showAllDayEvents && allDayEvents.isNotEmpty;
    final scheme = Theme.of(context).colorScheme;
    final scrollController = _scrollController!;
    final holidayEvents = widget.events
        .where((event) => event.holiday)
        .toList();
    final holidayDates =
        widget.holidayDates ??
        {
          for (final day in widget.days)
            if (holidayEvents.any((event) => _eventOccursOnDate(event, day)))
              DateTime(day.year, day.month, day.day),
        };

    final timeline = Column(
      key: const ValueKey('schedule-timeline'),
      children: [
        if (widget.showDateHeader)
          _ScheduleDayHeader(
            days: widget.days,
            selectedDate: widget.selectedDate,
            holidayDates: holidayDates,
            holidayColorValue: widget.holidayColorValue,
            onEventDropped: widget.onEventDropped,
            onEventDropAccepted: _setEventDateDropAccepted,
            onDateSelected: widget.onDateSelected,
          ),
        if (!widget.showDateHeader && widget.days.length == 1)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: CalendarWeather(date: widget.days.single),
          ),
        if (pills.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: DesignLastingPills(
              events: pills,
              onTap:
                  widget.onEventSelected ??
                  (_) => widget.onDateSelected(widget.days.single),
              draggable: (event, pill) => CalendarEventDraggable(
                key: ValueKey('schedule-lasting-drag-${event.id}'),
                event: event,
                grabbedDateAt: (_) => widget.days.single,
                enabled:
                    widget.onEventDropped != null &&
                    calendarEventCanMove(event),
                onDragStateChanged: (dragging) =>
                    _setDraggingEvent(event, dragging),
                onDragInteractionStateChanged: _setDragInteraction,
                child: pill,
              ),
            ),
          ),
        if (_splitsSchool(context, widget.days))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                const SizedBox(width: 54),
                for (final title in ['학교', '개인'])
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        context.tr(title),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (showAllDayArea)
          _AllDayEventStrip(
            days: widget.days,
            events: allDayEvents,
            centerEventTitles: widget.centerEventTitles,
            eventSortPriority: widget.eventSortPriority,
            categoryOrder: widget.categoryOrder,
            draggingEvent: draggingEvent,
            eventDropAccepted: _eventDropAccepted,
            acceptedDropDate: _acceptedDropDate,
            onEventDropped: widget.onEventDropped,
            onEventDropAccepted: _setEventDateDropAccepted,
            onEventDragStateChanged: _setDraggingEvent,
            onEventDragInteractionStateChanged: _setDragInteraction,
            onEventSelected: widget.onEventSelected,
            onDateSelected: widget.onDateSelected,
          ),
        Divider(height: 1, color: scheme.outlineVariant),
        Expanded(
          child: Stack(
            children: [
              EdgePull(
                period: EdgePullPeriod.days(widget.days),
                controller: scrollController,
                builder: (context, pull) => Scrollbar(
                  controller: scrollController,
                  child: SingleChildScrollView(
                    key: const ValueKey('schedule-time-scroll'),
                    controller: scrollController,
                    physics:
                        pull?.physics(const ClampingScrollPhysics()) ??
                        const ClampingScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ?pull?.start,
                        _ScheduleTimeGrid(
                          scale: _scale,
                          hasAd: widget.adHeight != null,
                          eventActions: widget.eventActions,
                          days: widget.days,
                          events: widget.events
                              .where((event) => !event.allDay)
                              .toList(),
                          use24HourTime: widget.use24HourTime,
                          centerEventTitles: widget.centerEventTitles,
                          eventSortPriority: widget.eventSortPriority,
                          categoryOrder: widget.categoryOrder,
                          draggingEvent: draggingEvent,
                          dragPreviewStart: _dragPreviewStart,
                          eventDropAccepted: _eventDropAccepted,
                          onEventDropped: widget.onEventDropped,
                          onEventTimeDropped: widget.onEventTimeDropped,
                          onDragPreviewStartChanged: _setDragPreviewStart,
                          onTimeDragMove: _handleTimeDragMove,
                          onTimeDragStop: _stopDragAutoScroll,
                          onEventDropAccepted: _setEventTimeDropAccepted,
                          onEventDragStateChanged: _setDraggingEvent,
                          onEventDragInteractionStateChanged:
                              _setDragInteraction,
                          dragInteractionActive: dragInteractionActive,
                          onEventSelected: widget.onEventSelected,
                          onDateSelected: widget.onDateSelected,
                        ),
                        ?pull?.end,
                        SizedBox(height: MediaQuery.paddingOf(context).bottom),
                      ],
                    ),
                  ),
                ),
              ),
              PositionedDirectional(
                end: 12,
                bottom: 12 + MediaQuery.paddingOf(context).bottom,
                child: DailyIconAction(
                  key: const ValueKey('schedule-all-day-toggle'),
                  tooltip: context.tr(
                    widget.showAllDayEvents ? '종일 일정 숨기기' : '종일 일정 표시',
                  ),
                  selected: widget.showAllDayEvents,
                  icon: widget.showAllDayEvents
                      ? Icons.view_agenda_rounded
                      : Icons.horizontal_rule_rounded,
                  borderless: true,
                  onPressed: () => widget.onShowAllDayEventsChanged(
                    !widget.showAllDayEvents,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return timeline;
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

  // Scrolls the hours while a dragged event is held near the top or bottom
  // edge, so times outside the visible range can be reached in one drag.
  // jumpTo keeps the scroll view hit-testable; an animated scroll would ignore
  // the pointer and make the drop target lose the drag.
  void _handleTimeDragMove(
    ScrollableState scrollable,
    Offset globalPointer,
    VoidCallback refreshPreview,
  ) {
    final box = scrollable.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      return;
    }
    final local = box.globalToLocal(globalPointer).dy;
    final height = box.size.height - MediaQuery.paddingOf(context).bottom;
    if (height <= _dragAutoScrollEdge * 2) {
      return _stopDragAutoScroll();
    }
    final double step;
    if (local < _dragAutoScrollEdge) {
      step = -(1 - math.max(0, local) / _dragAutoScrollEdge);
    } else if (local > height - _dragAutoScrollEdge) {
      step = 1 - math.max(0, height - local) / _dragAutoScrollEdge;
    } else {
      return _stopDragAutoScroll();
    }
    _dragAutoScrollStep = step * _dragAutoScrollMaxStep;
    _refreshDragPreview = refreshPreview;
    _dragAutoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _dragAutoScrollTick(),
    );
  }

  void _dragAutoScrollTick() {
    final controller = _scrollController;
    if (!mounted || controller == null || !controller.hasClients) {
      return _stopDragAutoScroll();
    }
    final position = controller.position;
    final next = (position.pixels + _dragAutoScrollStep).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (next == position.pixels) {
      return;
    }
    controller.jumpTo(next);
    // The pointer did not move, but the hour under it did.
    _refreshDragPreview?.call();
  }

  void _stopDragAutoScroll() {
    _dragAutoScrollTimer?.cancel();
    _dragAutoScrollTimer = null;
    _dragAutoScrollStep = 0;
    _refreshDragPreview = null;
  }

  void _setDraggingEvent(CalendarEvent event, bool isDragging) {
    if (!mounted) return;
    final current = _draggingEvent;
    final same =
        current != null &&
        calendarEventOrderKey(current) == calendarEventOrderKey(event);
    // A slow save can end while the next event is being dragged.
    if (isDragging == same) return;
    if (!isDragging) _stopDragAutoScroll();
    final wasDragging = current != null;
    setState(() {
      _draggingEvent = isDragging ? event : null;
      _dragPreviewStart = isDragging && !event.allDay ? event.startAt : null;
      _acceptedDropDate = null;
      _eventDropAccepted = false;
    });
    if (wasDragging != isDragging) {
      widget.onEventDragStateChanged?.call(isDragging);
    }
  }

  void _setDragInteraction(bool active) {
    if (!mounted || _dragInteractionActive == active) return;
    setState(() => _dragInteractionActive = active);
    widget.onEventDragInteractionStateChanged?.call(active);
  }

  void _setDragPreviewStart(DateTime? value) {
    if (!mounted || _dragPreviewStart == value) return;
    setState(() => _dragPreviewStart = value);
  }

  void _setEventDateDropAccepted(CalendarEvent event, DateTime target) {
    _setEventDropAccepted(
      event,
      shiftCalendarEventToDate(
        event,
        activeCalendarEventDrag.value?.startDateFor(target) ?? target,
      ).startAt,
    );
  }

  void _setEventTimeDropAccepted(CalendarEvent event, DateTime target) {
    _setEventDropAccepted(event, target);
  }

  void _setEventDropAccepted(CalendarEvent event, DateTime targetStart) {
    final draggingEvent = _effectiveDraggingEvent;
    if (!mounted ||
        draggingEvent == null ||
        !_sameDraggedEvent(draggingEvent, event) ||
        _eventDropAccepted) {
      return;
    }
    setState(() {
      _eventDropAccepted = true;
      _acceptedDropDate = targetStart;
      if (!event.allDay) {
        _dragPreviewStart = targetStart;
      }
    });
  }
}

/// The rail design shows a day as a column of the school and one of the user.
bool _splitsSchool(BuildContext context, List<DateTime> days) =>
    days.length == 1 &&
    DailyDesignTokens.of(context).design == DailyDesign.rail;

class _ScheduleDayHeader extends StatelessWidget {
  const _ScheduleDayHeader({
    required this.days,
    required this.selectedDate,
    required this.holidayDates,
    required this.holidayColorValue,
    required this.onEventDropped,
    required this.onEventDropAccepted,
    required this.onDateSelected,
  });

  final List<DateTime> days;
  final DateTime selectedDate;
  final Set<DateTime> holidayDates;
  final int holidayColorValue;
  final CalendarEventDropCallback? onEventDropped;
  final void Function(CalendarEvent event, DateTime target) onEventDropAccepted;
  final ValueChanged<DateTime> onDateSelected;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final scheme = Theme.of(context).colorScheme;
    final tokens = DailyDesignTokens.of(context);
    final compact = days.length > 1;
    final showWeather = WeatherScope.of(context)?.settings.enabled == true;
    return SizedBox(
      height:
          48 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 2) +
          (showWeather ? 18 : 0),
      child: Row(
        children: [
          SizedBox(width: compact ? 42 : 54),
          for (final day in days)
            Expanded(
              child: CalendarEventDateDropTarget(
                date: day,
                onEventDropped: onEventDropped,
                onDropAccepted: (event) => onEventDropAccepted(event, day),
                child: InkWell(
                  onTap: () => onDateSelected(day),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (compact)
                        _designedDay(context, tokens, day, locale)
                      else
                        Container(
                          key: ValueKey(
                            'schedule-day-background-${day.year}-${day.month}-${day.day}',
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: _isSameDay(day, selectedDate)
                                ? scheme.primaryContainer
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            key: ValueKey(
                              'schedule-day-header-${day.year}-${day.month}-${day.day}',
                            ),
                            DateFormat.MMMEd(locale).format(day),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: _dayColor(day, scheme),
                                  fontWeight:
                                      _isSameDay(
                                        day,
                                        CalendarClock.todayOf(context),
                                      )
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                          ),
                        ),
                      if (showWeather)
                        SizedBox(height: 18, child: CalendarWeather(date: day)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _designedDay(
    BuildContext context,
    DailyDesignTokens tokens,
    DateTime day,
    String locale,
  ) {
    final today = _isSameDay(day, CalendarClock.todayOf(context));
    final color = _dayColor(day, Theme.of(context).colorScheme);
    return Column(
      key: ValueKey('schedule-day-header-${day.year}-${day.month}-${day.day}'),
      children: [
        Text(
          DateFormat.E(locale).format(day),
          maxLines: 1,
          style: TextStyle(
            fontSize: 12,
            height: 1.3,
            color: day.weekday >= DateTime.saturday ? color : tokens.sub,
          ),
        ),
        Container(
          width: 27,
          height: 27,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(tokens.markRadius),
            color: today ? tokens.mark : null,
          ),
          child: FittedBox(
            child: Text(
              '${day.day}',
              style: TextStyle(
                fontSize: 17,
                height: 1.1,
                letterSpacing: -0.5,
                fontWeight: today ? FontWeight.w700 : FontWeight.w600,
                color: today ? tokens.onMark : color,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Color _dayColor(DateTime day, ColorScheme scheme) {
    final accent = calendarDateAccent(
      day,
      isHoliday: _isHoliday(day),
      holidayColorValue: holidayColorValue,
      brightness: scheme.brightness,
    );
    if (accent != null) return accent;
    if (_isSameDay(day, selectedDate)) {
      return scheme.onPrimaryContainer;
    }
    return scheme.onSurface;
  }

  bool _isHoliday(DateTime day) {
    return holidayDates.contains(DateTime(day.year, day.month, day.day));
  }
}

class _AllDayEventStrip extends StatelessWidget {
  const _AllDayEventStrip({
    required this.days,
    required this.events,
    required this.centerEventTitles,
    required this.eventSortPriority,
    required this.categoryOrder,
    required this.draggingEvent,
    required this.eventDropAccepted,
    required this.acceptedDropDate,
    required this.onEventDropped,
    required this.onEventDropAccepted,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
    this.onEventSelected,
    required this.onDateSelected,
  });

  final List<DateTime> days;
  final List<CalendarEvent> events;
  final bool centerEventTitles;
  final CalendarEventSortPriority eventSortPriority;
  final List<String> categoryOrder;
  final CalendarEvent? draggingEvent;
  final bool eventDropAccepted;
  final DateTime? acceptedDropDate;
  final CalendarEventDropCallback? onEventDropped;
  final void Function(CalendarEvent event, DateTime target) onEventDropAccepted;
  final void Function(CalendarEvent, bool) onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;
  final ValueChanged<CalendarEvent>? onEventSelected;
  final ValueChanged<DateTime> onDateSelected;

  @override
  Widget build(BuildContext context) {
    final compact = days.length > 1;
    // Schedule mode places events by time, not by list order (#1270).
    final eventComparator = calendarEventComparator(
      priority: eventSortPriority,
      categoryOrder: categoryOrder,
      completedLast: false,
    );
    final displayedEvents =
        eventDropAccepted &&
            draggingEvent?.allDay == true &&
            acceptedDropDate != null
        ? <CalendarEvent>[
            ...events.where(
              (event) => !_sameDraggedEvent(event, draggingEvent),
            ),
            shiftCalendarEventToDate(draggingEvent!, acceptedDropDate!),
          ]
        : events;
    final orderedEvents = [...displayedEvents]..sort(eventComparator);
    final split = _splitsSchool(context, days);
    final columns = split ? 2 : days.length;
    List<CalendarEventSpan> lay(Iterable<CalendarEvent> events) =>
        layoutCalendarEventLanes(
          events
              .map(
                (event) => CalendarEventSpan.fromEvent(
                  event,
                  days.first,
                  dayCount: days.length,
                ),
              )
              .whereType<CalendarEventSpan>(),
        );
    final segments = !split
        ? lay(orderedEvents)
        : [
            ...lay(orderedEvents.where(isSchoolEvent)),
            for (final segment in lay(
              orderedEvents.where((event) => !isSchoolEvent(event)),
            ))
              segment.copyWith(startCol: 1, endCol: 1),
          ];
    final rowCount = segments.fold<int>(
      0,
      (current, segment) => math.max(current, segment.lane + 1),
    );
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);
    final chipHeight = 24.0 * textScale;
    const rowGap = 2.0;
    const verticalPadding = 7.0;
    const maximumVisibleRows = 4;
    final visibleRows = math.min(rowCount, maximumVisibleRows);
    final stripHeight = math.max(
      34.0,
      verticalPadding + visibleRows * chipHeight + (visibleRows - 1) * rowGap,
    );

    return SizedBox(
      key: const ValueKey('schedule-all-day-area'),
      height: stripHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: compact ? 42 : 54,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(top: 7, end: 5),
              child: Text(
                context.tr('종일'),
                textAlign: TextAlign.end,
                maxLines: 1,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              key: const ValueKey('schedule-all-day-scroll'),
              primary: false,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final cellWidth = constraints.maxWidth / columns;
                  DateTime dateAt(double x) =>
                      days[(x / cellWidth).floor().clamp(0, days.length - 1)];
                  return DragTarget<CalendarEventDragPayload>(
                    onWillAcceptWithDetails: (details) =>
                        onEventDropped != null &&
                        calendarEventCanMove(details.data.event),
                    onAcceptWithDetails: (details) {
                      final box = context.findRenderObject()! as RenderBox;
                      final day = dateAt(box.globalToLocal(details.offset).dx);
                      onEventDropAccepted(details.data.event, day);
                      unawaited(
                        performCalendarEventDrop(
                          details.data.event,
                          () => onEventDropped!(
                            details.data,
                            day,
                            calendarEventAppendIndex,
                          ),
                        ),
                      );
                    },
                    builder: (context, candidates, rejected) => SizedBox(
                      height: math.max(
                        stripHeight,
                        verticalPadding + rowCount * (chipHeight + rowGap),
                      ),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: (details) => onDateSelected(
                                dateAt(details.localPosition.dx),
                              ),
                            ),
                          ),
                          for (final segment in segments)
                            Positioned(
                              key: ValueKey(
                                'schedule-all-day-span-${calendarEventOrderKey(segment.event)}',
                              ),
                              left: segment.startCol * cellWidth + 2,
                              top: 3 + segment.lane * (chipHeight + rowGap),
                              width: segment.span * cellWidth - 4,
                              height: chipHeight,
                              child: Opacity(
                                opacity:
                                    !eventDropAccepted &&
                                        _sameDraggedEvent(
                                          segment.event,
                                          draggingEvent,
                                        )
                                    ? 0
                                    : 1,
                                child: CalendarEventDraggable(
                                  event: segment.event,
                                  grabbedDateAt: (dx) => dateAt(
                                    segment.startCol * cellWidth + 2 + dx,
                                  ),
                                  // Time views move dates, which fixed rows keep.
                                  enabled:
                                      onEventDropped != null &&
                                      calendarEventCanMove(segment.event),
                                  onDragStateChanged: (dragging) =>
                                      onEventDragStateChanged(
                                        segment.event,
                                        dragging,
                                      ),
                                  onDragInteractionStateChanged:
                                      onEventDragInteractionStateChanged,
                                  child: EventCompletionAction(
                                    event: segment.event,
                                    builder: (onDoubleTap) => GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTapUp: (details) {
                                        if (onEventSelected case final open?) {
                                          open(segment.event);
                                          return;
                                        }
                                        onDateSelected(
                                          dateAt(
                                            segment.startCol * cellWidth +
                                                2 +
                                                details.localPosition.dx,
                                          ),
                                        );
                                      },
                                      onDoubleTap: onDoubleTap,
                                      child: _AllDayEventChip(
                                        event: segment.event,
                                        centerTitle: centerEventTitles,
                                        height: chipHeight,
                                        continuesBefore: segment.event.startAt
                                            .isBefore(days.first),
                                        continuesAfter: segment.event.endAt
                                            .isAfter(
                                              DateTime(
                                                days.last.year,
                                                days.last.month,
                                                days.last.day + 1,
                                              ),
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AllDayEventChip extends StatelessWidget {
  const _AllDayEventChip({
    required this.event,
    required this.centerTitle,
    required this.height,
    this.continuesBefore = false,
    this.continuesAfter = false,
  });

  final CalendarEvent event;
  final bool centerTitle;
  final double height;
  final bool continuesBefore;
  final bool continuesAfter;

  @override
  Widget build(BuildContext context) {
    final categoryColor = Color(event.colorValue);
    final color = calendarEventAccentColor(
      context,
      categoryColor,
      completed: event.completed,
    );
    final backgroundColor = calendarEventBackgroundColor(
      context,
      categoryColor,
      completed: event.completed,
      categoryAlpha: 0.17,
    );
    if (calendarDrawsLastingLines(context) && isLastingEvent(event)) {
      return SizedBox(
        height: height,
        child: LastingEventLine(
          title: context.l10n.eventTitle(event.title, holiday: event.holiday),
          color: color,
          completed: event.completed,
          startsHere: !continuesBefore,
          endsHere: !continuesAfter,
          compact: true,
        ),
      );
    }
    return Container(
      key: ValueKey(
        'schedule-all-day-letterbox-${calendarEventOrderKey(event)}',
      ),
      height: height,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.horizontal(
          left: continuesBefore ? Radius.zero : const Radius.circular(5),
          right: continuesAfter ? Radius.zero : const Radius.circular(5),
        ),
        border: continuesBefore
            ? null
            : BorderDirectional(start: BorderSide(color: color, width: 3)),
      ),
      child: Text(
        context.l10n.eventTitle(event.title, holiday: event.holiday),
        textAlign: centerTitle ? TextAlign.center : TextAlign.start,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: calendarEventCompletionStyle(
          context,
          Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
          completed: event.completed,
          eventColor: categoryColor,
          backgroundColor: backgroundColor,
        ),
      ),
    );
  }
}

Widget calendarScheduleDragCard(
  BuildContext context,
  CalendarEvent event, {
  required double height,
  required bool use24HourTime,
  required bool centerEventTitles,
  VoidCallback? onTap,
  VoidCallback? onDoubleTap,
  String? subtitle,
  bool roomy = false,
}) {
  if (event.allDay) {
    return _AllDayEventChip(
      event: event,
      centerTitle: centerEventTitles,
      height: height,
    );
  }
  final categoryColor = Color(event.colorValue);
  final color = calendarEventAccentColor(
    context,
    categoryColor,
    completed: event.completed,
  );
  final backgroundColor = calendarEventBackgroundColor(
    context,
    categoryColor,
    completed: event.completed,
    categoryAlpha: 0.18,
  );
  final locale = Localizations.localeOf(context).toLanguageTag();
  final start = event.startAt;
  final time = calendarTimeLabel(
    start,
    locale: locale,
    use24HourTime: use24HourTime,
  );

  return _DesignedScheduleCard(
    event: event,
    color: color,
    background: backgroundColor,
    height: height,
    time: time,
    subtitle: subtitle,
    roomy: roomy,
    center: centerEventTitles,
    onTap: onTap,
    onDoubleTap: onDoubleTap,
  );
}

/// An hour blocked schedule. A [roomy] one, wide enough in the
/// day view, adds the place and the completion circle.
class _DesignedScheduleCard extends StatelessWidget {
  const _DesignedScheduleCard({
    required this.event,
    required this.color,
    required this.background,
    required this.height,
    required this.time,
    required this.subtitle,
    required this.roomy,
    required this.center,
    required this.onTap,
    required this.onDoubleTap,
  });

  final CalendarEvent event;
  final Color color;
  final Color background;
  final double height;
  final String time;
  final String? subtitle;
  final bool roomy;
  final bool center;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;

  @override
  Widget build(BuildContext context) {
    final tall = height >= 42;
    TextStyle style(double size, FontWeight weight, {bool title = false}) =>
        calendarEventCompletionStyle(
          context,
          TextStyle(
            fontSize: size,
            height: 1.25,
            fontWeight: weight,
            letterSpacing: -0.3,
          ),
          completed: title && event.completed,
          eventColor: Color(event.colorValue),
          backgroundColor: background,
        );
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(roomy && tall ? 12 : 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        child: Container(
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: color, width: roomy ? 4 : 3),
            ),
          ),
          padding: EdgeInsetsDirectional.fromSTEB(roomy ? 10 : 4, 3, 2, 2),
          child: Row(
            crossAxisAlignment: roomy
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: context.l10n.eventTitle(
                          event.title,
                          holiday: event.holiday,
                        ),
                        style: style(
                          roomy && tall ? 17 : 12,
                          FontWeight.w600,
                          title: true,
                        ),
                      ),
                      TextSpan(
                        text:
                            '\n${subtitle != null
                                ? '$time · $subtitle'
                                : roomy
                                ? designEventMeta(context, event)
                                : time}',
                      ),
                    ],
                  ),
                  maxLines: !tall
                      ? 1
                      : roomy
                      ? 2
                      : math.max(2, (height - 6) ~/ 16),
                  overflow: TextOverflow.ellipsis,
                  textAlign: center ? TextAlign.center : TextAlign.start,
                  style: style(roomy ? 13 : 11, FontWeight.w400),
                ),
              ),
              if (roomy && height >= 46) DesignCompletionCircle(event: event),
            ],
          ),
        ),
      ),
    );
  }
}

const _hourHeight = 64.0;

/// Where the minutes of a day are drawn, with the ad between two of them.
class _HourScale {
  const _HourScale({this.adMinute, this.adHeight = 0});

  /// Null without a place for the ad.
  final int? adMinute;
  final double adHeight;

  double? get adTop => switch (adMinute) {
    final minute? => minute / 60 * _hourHeight,
    null => null,
  };

  double get height => bottom(24 * 60);

  /// The place of what starts at [minute]: at the ad's, below it.
  double top(int minute) => below(minute / 60 * _hourHeight);

  /// The place of what ends at [minute]: at the ad's, above it.
  double bottom(int minute) {
    final place = minute / 60 * _hourHeight;
    return place > (adTop ?? double.infinity) ? place + adHeight : place;
  }

  /// Where [place] of a day without an ad is.
  double below(double place) =>
      place >= (adTop ?? double.infinity) ? place + adHeight : place;

  /// The minute drawn at [place]. All of the ad is its one minute.
  double minuteAt(double place) {
    final adTop = this.adTop;
    final hours = adTop == null || place <= adTop
        ? place
        : math.max(adTop, place - adHeight);
    return hours / _hourHeight * 60;
  }
}

/// The full hour nearest noon at which nothing on [days] is under way, for the
/// ad: it must not cut an event in two. Null if there is none.
@visibleForTesting
int? scheduleAdMinute(List<DateTime> days, List<CalendarEvent> events) {
  final segments = [
    for (final day in days)
      ..._segmentsForDate(events, day, (a, b) => a.id.compareTo(b.id)),
  ];
  for (var away = 0; away < 12; away++) {
    for (final hour in {12 + away, 12 - away}) {
      final minute = hour * 60;
      if (!segments.any(
        (segment) =>
            segment.drawnStartMinute < minute &&
            segment.drawnEndMinute > minute,
      )) {
        return minute;
      }
    }
  }
  return null;
}

class _ScheduleTimeGrid extends StatelessWidget {
  const _ScheduleTimeGrid({
    required this.scale,
    required this.hasAd,
    this.eventActions = const {},
    required this.days,
    required this.events,
    required this.use24HourTime,
    required this.centerEventTitles,
    required this.eventSortPriority,
    required this.categoryOrder,
    required this.draggingEvent,
    required this.dragPreviewStart,
    required this.eventDropAccepted,
    required this.onEventDropped,
    required this.onEventTimeDropped,
    required this.onDragPreviewStartChanged,
    required this.onTimeDragMove,
    required this.onTimeDragStop,
    required this.onEventDropAccepted,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
    required this.dragInteractionActive,
    this.onEventSelected,
    required this.onDateSelected,
  });

  final _HourScale scale;
  final bool hasAd;
  final Map<String, VoidCallback> eventActions;
  final List<DateTime> days;
  final List<CalendarEvent> events;
  final bool use24HourTime;
  final bool centerEventTitles;
  final CalendarEventSortPriority eventSortPriority;
  final List<String> categoryOrder;
  final CalendarEvent? draggingEvent;
  final DateTime? dragPreviewStart;
  final bool eventDropAccepted;
  final CalendarEventDropCallback? onEventDropped;
  final CalendarEventTimeDropCallback? onEventTimeDropped;
  final ValueChanged<DateTime?> onDragPreviewStartChanged;
  final _TimeDragMoveCallback onTimeDragMove;
  final VoidCallback onTimeDragStop;
  final void Function(CalendarEvent event, DateTime target) onEventDropAccepted;
  final void Function(CalendarEvent, bool) onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;
  final bool dragInteractionActive;
  final ValueChanged<CalendarEvent>? onEventSelected;
  final ValueChanged<DateTime> onDateSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final compact = days.length > 1;
    final gutterWidth = compact ? 42.0 : 54.0;
    // Schedule mode places events by time, not by list order (#1270).
    final eventComparator = calendarEventComparator(
      priority: eventSortPriority,
      categoryOrder: categoryOrder,
      completedLast: false,
    );
    final split = _splitsSchool(context, days);
    final columns = split ? [days.single, days.single] : days;
    // One entry per column.
    Map<int, List<_TimelineSegmentLayout>> lay(List<CalendarEvent> events) => {
      for (var index = 0; index < columns.length; index++)
        index: _layoutSegments(
          _segmentsForDate(
            split
                ? events
                      .where((event) => isSchoolEvent(event) == (index == 0))
                      .toList()
                : events,
            columns[index],
            eventComparator,
          ),
          eventComparator,
        ),
    };
    final originalLayouts = lay(events);
    final activeEvent = draggingEvent?.allDay == false ? draggingEvent : null;
    final projectedEvents = activeEvent == null
        ? events
        : <CalendarEvent>[
            ...events.where((event) => !_sameDraggedEvent(event, activeEvent)),
            // Segmenting per day keeps only the displayed overlap, so a start
            // before the view (a moved overnight continuation) still shows.
            if (dragPreviewStart != null)
              shiftCalendarEventToStart(activeEvent, dragPreviewStart!),
          ];
    final projectedLayouts = activeEvent == null
        ? originalLayouts
        : lay(projectedEvents);

    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = math.max(1.0, constraints.maxWidth - gutterWidth);
        final dayWidth = contentWidth / days.length;
        final columnWidth = contentWidth / columns.length;
        return SizedBox(
          height: scale.height,
          width: constraints.maxWidth,
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              for (var hour = 0; hour <= 24; hour++) ...[
                Positioned(
                  top: scale.top(hour * 60),
                  left: gutterWidth,
                  right: 0,
                  child: Divider(height: 1, color: scheme.outlineVariant),
                ),
                if (hour < 24)
                  Positioned(
                    top: scale.top(hour * 60) + 3,
                    left: 0,
                    width: gutterWidth - 5,
                    child: Text(
                      _hourLabel(context, hour),
                      textAlign: TextAlign.end,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],

              for (var dayIndex = 0; dayIndex < days.length; dayIndex++)
                Positioned(
                  left: gutterWidth + dayWidth * dayIndex,
                  top: 0,
                  width: dayWidth,
                  height: scale.height,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () => onDateSelected(days[dayIndex]),
                  ),
                ),
              if (split)
                Positioned(
                  left: gutterWidth + columnWidth,
                  top: 0,
                  bottom: 0,
                  child: VerticalDivider(
                    width: 1,
                    color: scheme.outlineVariant,
                  ),
                ),
              if (scale.adTop case final adTop? when hasAd)
                Positioned(
                  top: adTop,
                  left: 0,
                  right: 0,
                  height: scale.adHeight,
                  // Beside the ad, a tap does not go to the day behind it.
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        border: Border(
                          top: BorderSide(color: scheme.outlineVariant),
                        ),
                      ),
                      child: const AdBanner(),
                    ),
                  ),
                ),
              for (final entry in projectedLayouts.entries)
                for (final layout in entry.value)
                  _buildEventBlock(
                    context,
                    layout,
                    gutterWidth + columnWidth * entry.key,
                    columnWidth,
                    columns[entry.key],
                    preview:
                        activeEvent != null &&
                        _sameDraggedEvent(layout.event, activeEvent),
                  ),
              if (activeEvent != null)
                for (final entry in originalLayouts.entries)
                  for (final layout in entry.value)
                    if (_sameDraggedEvent(layout.event, activeEvent))
                      _buildEventBlock(
                        context,
                        layout,
                        gutterWidth + columnWidth * entry.key,
                        columnWidth,
                        columns[entry.key],
                        hidden: true,
                      ),
              if (days.any(
                (day) => _isSameDay(day, CalendarClock.todayOf(context)),
              ))
                _buildCurrentTimeIndicator(
                  context,
                  days,
                  gutterWidth,
                  dayWidth,
                ),
              if (activeEvent != null &&
                  dragInteractionActive &&
                  onEventTimeDropped != null)
                for (var dayIndex = 0; dayIndex < days.length; dayIndex++)
                  Positioned(
                    left: gutterWidth + dayWidth * dayIndex,
                    top: 0,
                    width: dayWidth,
                    height: scale.height,
                    child: _ScheduleTimeDropTarget(
                      day: days[dayIndex],
                      scale: scale,
                      onPreviewStartChanged: onDragPreviewStartChanged,
                      onDragMove: onTimeDragMove,
                      onDragStop: onTimeDragStop,
                      onDropAccepted: onEventDropAccepted,
                      onEventTimeDropped: onEventTimeDropped!,
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildEventBlock(
    BuildContext context,
    _TimelineSegmentLayout layout,
    double dayLeft,
    double dayWidth,
    DateTime day, {
    bool hidden = false,
    bool preview = false,
  }) {
    const gap = 2.0;
    final laneWidth = (dayWidth - gap * 2) / layout.laneCount;
    final left = dayLeft + gap + laneWidth * layout.lane;
    final height = math.max(
      _minBlockHeight,
      scale.bottom(layout.endMinute) - scale.top(layout.startMinute) - 2,
    );
    // A short event late in the evening stays whole above midnight.
    final top = math.min(
      scale.top(layout.startMinute) + 1,
      scale.height - height,
    );
    final eventStart = layout.event.startAt;
    final eventBlock = CalendarEventDraggable(
      event: layout.event,
      grabbedDateAt: (_) => day,
      // Wall-clock gap so a block clipped at midnight keeps its event start.
      sourceStartOffset:
          DateTime.utc(
            day.year,
            day.month,
            day.day,
            0,
            layout.startMinute,
          ).difference(
            DateTime.utc(
              eventStart.year,
              eventStart.month,
              eventStart.day,
              eventStart.hour,
              eventStart.minute,
            ),
          ),
      enabled:
          !preview &&
          calendarEventCanMove(layout.event) &&
          (onEventTimeDropped != null || onEventDropped != null),
      onDragStateChanged: (dragging) =>
          onEventDragStateChanged(layout.event, dragging),
      onDragInteractionStateChanged: onEventDragInteractionStateChanged,
      child: EventCompletionAction(
        event: layout.event,
        builder: (onDoubleTap) => calendarScheduleDragCard(
          context,
          layout.event,
          height: height,
          use24HourTime: use24HourTime,
          centerEventTitles: centerEventTitles,
          roomy: laneWidth >= 150,
          subtitle: eventActions.containsKey(layout.event.id)
              ? [
                  layout.event.location,
                  layout.event.memo,
                ].whereType<String>().where((s) => s.isNotEmpty).join(' · ')
              : null,
          onTap:
              eventActions[layout.event.id] ??
              () => onEventSelected == null
                  ? onDateSelected(day)
                  : onEventSelected!(layout.event),
          onDoubleTap: onDoubleTap,
        ),
      ),
    );
    return AnimatedPositioned(
      key: ValueKey(
        'schedule-event-${calendarEventOrderKey(layout.event)}-${day.toIso8601String()}${preview ? '-preview' : ''}',
      ),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      left: left,
      top: top,
      width: math.max(1, laneWidth - gap),
      height: height,
      child: IgnorePointer(
        ignoring: preview || hidden,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 120),
          opacity: hidden
              ? 0
              : preview && !eventDropAccepted
              ? 0.48
              : 1,
          child: eventBlock,
        ),
      ),
    );
  }

  Widget _buildCurrentTimeIndicator(
    BuildContext context,
    List<DateTime> days,
    double gutterWidth,
    double dayWidth,
  ) {
    return CalendarMinuteTicker(
      builder: (context, now) {
        final dayIndex = days.indexWhere((day) => _isSameDay(day, now));
        if (dayIndex < 0) {
          // The minute tick can land just before the midnight rebuild.
          return const SizedBox.shrink();
        }
        final top = scale.top(now.hour * 60 + now.minute);
        return Positioned(
          left: gutterWidth + dayWidth * dayIndex,
          top: top,
          width: dayWidth,
          child: _currentTimeLine(context),
        );
      },
    );
  }

  Widget _currentTimeLine(BuildContext context) {
    final tokens = DailyDesignTokens.of(context);
    return ColoredBox(
      key: const ValueKey('schedule-current-time-indicator'),
      color: tokens.accentText,
      child: const SizedBox(height: 2),
    );
  }

  String _hourLabel(BuildContext context, int hour) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final value = DateTime(2020, 1, 1, hour);
    return calendarTimeLabel(
      value,
      locale: locale,
      use24HourTime: use24HourTime,
    );
  }
}

typedef _TimeDragMoveCallback =
    void Function(
      ScrollableState scrollable,
      Offset globalPointer,
      VoidCallback refreshPreview,
    );

class _ScheduleTimeDropTarget extends StatelessWidget {
  const _ScheduleTimeDropTarget({
    required this.day,
    required this.scale,
    required this.onPreviewStartChanged,
    required this.onDragMove,
    required this.onDragStop,
    required this.onDropAccepted,
    required this.onEventTimeDropped,
  });

  static const _snapMinutes = 30;

  final DateTime day;
  final _HourScale scale;
  final ValueChanged<DateTime?> onPreviewStartChanged;
  final _TimeDragMoveCallback onDragMove;
  final VoidCallback onDragStop;
  final void Function(CalendarEvent event, DateTime target) onDropAccepted;
  final CalendarEventTimeDropCallback onEventTimeDropped;

  @override
  Widget build(BuildContext context) {
    return DragTarget<CalendarEventDragPayload>(
      onWillAcceptWithDetails: (details) {
        if (details.data.event.allDay ||
            !calendarEventCanMove(details.data.event)) {
          return false;
        }
        // Entering counts as a move: a drag can re-enter without moving.
        _handleMove(context, details);
        return true;
      },
      onMove: (details) => _handleMove(context, details),
      onLeave: (_) {
        onDragStop();
        onPreviewStartChanged(null);
      },
      onAcceptWithDetails: (details) {
        onDragStop();
        final targetStart = _targetStart(context, details);
        onPreviewStartChanged(targetStart);
        onDropAccepted(details.data.event, targetStart);
        unawaited(
          performCalendarEventDrop(
            details.data.event,
            () => onEventTimeDropped(details.data.event, targetStart),
          ),
        );
      },
      builder: (context, candidateData, rejectedData) =>
          const SizedBox.expand(key: ValueKey('schedule-time-drop-target')),
    );
  }

  void _handleMove(
    BuildContext context,
    DragTargetDetails<CalendarEventDragPayload> details,
  ) {
    void refreshPreview() {
      if (context.mounted) {
        onPreviewStartChanged(_targetStart(context, details));
      }
    }

    refreshPreview();
    if (details.data.origin != CalendarEventDragOrigin.sidebar) {
      // The drag anchor is the pointer itself.
      onDragMove(Scrollable.of(context), details.offset, refreshPreview);
    }
  }

  DateTime _targetStart(
    BuildContext context,
    DragTargetDetails<CalendarEventDragPayload> details,
  ) {
    if (details.data.origin == CalendarEventDragOrigin.sidebar) {
      final start = details.data.event.startAt;
      final startDay = details.data.startDateFor(day);
      return DateTime(
        startDay.year,
        startDay.month,
        startDay.day,
        start.hour,
        start.minute,
        start.second,
        start.millisecond,
        start.microsecond,
      );
    }
    final renderObject = context.findRenderObject();
    final localOffset = renderObject is RenderBox
        ? renderObject.globalToLocal(details.offset)
        : Offset.zero;
    final payload = details.data;
    final grabDy =
        payload.grabOffset?.dy ??
        math.max(
              _minBlockHeight,
              payload.event.duration.inMinutes / 60 * _hourHeight - 2,
            ) /
            2;
    // Event blocks sit 1px below their start line; keep the grabbed point
    // under the pointer, as the drag feedback does.
    final blockTop = localOffset.dy - grabDy - 1;
    final sourceOffsetMinutes = payload.sourceStartOffset.inMinutes;
    final rawMinutes = scale.minuteAt(blockTop) - sourceOffsetMinutes;
    // A block pulled up from midnight does not show its own start; put back at
    // the bottom, it keeps that time.
    final start = payload.event.startAt;
    final lowestMinute = 24 * 60 - (_minBlockHeight + 1) / _hourHeight * 60;
    if (sourceOffsetMinutes == 0 &&
        start.hour * 60 + start.minute > lowestMinute &&
        rawMinutes > lowestMinute - _snapMinutes / 4) {
      return DateTime(day.year, day.month, day.day, start.hour, start.minute);
    }
    final snappedMinutes = (rawMinutes / _snapMinutes).round() * _snapMinutes;
    // Keep the dropped block's top inside this day.
    final startMinute = snappedMinutes.clamp(
      -sourceOffsetMinutes,
      24 * 60 - _snapMinutes - sourceOffsetMinutes,
    );
    final dayShift = (startMinute / (24 * 60)).floor();
    final minuteOfDay = startMinute - dayShift * 24 * 60;
    final startDay = calendarDayAfter(
      DateTime(day.year, day.month, day.day),
      dayShift,
    );
    return DateTime(
      startDay.year,
      startDay.month,
      startDay.day,
      minuteOfDay ~/ 60,
      minuteOfDay % 60,
    );
  }
}

class _TimelineSegment {
  const _TimelineSegment({
    required this.event,
    required this.startMinute,
    required this.endMinute,
  });

  final CalendarEvent event;
  final int startMinute;
  final int endMinute;

  /// Start of the drawn block: a short event late in the evening is pulled up
  /// to stay above midnight.
  int get drawnStartMinute => math.min(startMinute, 24 * 60 - _minBlockMinutes);

  /// End of the drawn block: short events are drawn at least
  /// [_minBlockMinutes] tall, so lanes must treat them as that long.
  int get drawnEndMinute =>
      math.max(endMinute, drawnStartMinute + _minBlockMinutes);
}

const _minBlockHeight = 24.0;

// [_minBlockHeight] at 64px per hour, rounded up to whole minutes.
const _minBlockMinutes = 23;

class _TimelineSegmentLayout {
  const _TimelineSegmentLayout({
    required this.event,
    required this.startMinute,
    required this.endMinute,
    required this.lane,
    required this.laneCount,
  });

  final CalendarEvent event;
  final int startMinute;
  final int endMinute;
  final int lane;
  final int laneCount;
}

/// Wall-clock minute ranges of [events] on [date], for regression tests.
@visibleForTesting
List<({CalendarEvent event, int startMinute, int endMinute})>
timelineSegmentMinutesForDate(List<CalendarEvent> events, DateTime date) {
  return [
    for (final segment in _segmentsForDate(
      events,
      date,
      (a, b) => a.id.compareTo(b.id),
    ))
      (
        event: segment.event,
        startMinute: segment.startMinute,
        endMinute: segment.endMinute,
      ),
  ];
}

List<_TimelineSegment> _segmentsForDate(
  List<CalendarEvent> events,
  DateTime date,
  Comparator<CalendarEvent> eventComparator,
) {
  final dayStart = DateTime(date.year, date.month, date.day);
  final dayEnd = calendarDayAfter(dayStart, 1);
  final segments = <_TimelineSegment>[];
  for (final event in events) {
    if (event.allDay || !event.overlaps(dayStart, dayEnd)) {
      continue;
    }
    final start = event.startAt.isAfter(dayStart) ? event.startAt : dayStart;
    final end = event.endAt.isBefore(dayEnd) ? event.endAt : dayEnd;
    // Minutes are wall-clock positions on the timeline grid; elapsed time since
    // midnight differs from them on 23/25-hour daylight-saving days.
    final startMinute = start.hour * 60 + start.minute;
    final endMinute = end.isBefore(dayEnd)
        ? (end.hour * 60 + end.minute).clamp(1, 1440)
        : 1440;
    segments.add(
      _TimelineSegment(
        event: event,
        startMinute: startMinute,
        endMinute: math.max(startMinute + 1, endMinute),
      ),
    );
  }
  segments.sort((a, b) {
    final byStart = a.startMinute.compareTo(b.startMinute);
    if (byStart != 0) return byStart;
    return eventComparator(a.event, b.event);
  });
  return segments;
}

List<_TimelineSegmentLayout> _layoutSegments(
  List<_TimelineSegment> segments,
  Comparator<CalendarEvent> eventComparator,
) {
  final layouts = <_TimelineSegmentLayout>[];
  var offset = 0;
  while (offset < segments.length) {
    var groupEnd = segments[offset].drawnEndMinute;
    var end = offset + 1;
    while (end < segments.length && segments[end].drawnStartMinute < groupEnd) {
      groupEnd = math.max(groupEnd, segments[end].drawnEndMinute);
      end++;
    }
    final group = segments.sublist(offset, end)
      ..sort((a, b) => eventComparator(a.event, b.event));
    final lanes = <List<_TimelineSegment>>[];
    final assigned = <({_TimelineSegment segment, int lane})>[];
    for (final segment in group) {
      var lane = lanes.indexWhere(
        (items) => items.every((item) => !_segmentsOverlap(item, segment)),
      );
      if (lane == -1) {
        lane = lanes.length;
        lanes.add(<_TimelineSegment>[]);
      }
      lanes[lane].add(segment);
      assigned.add((segment: segment, lane: lane));
    }
    for (final item in assigned) {
      layouts.add(
        _TimelineSegmentLayout(
          event: item.segment.event,
          startMinute: item.segment.startMinute,
          endMinute: item.segment.endMinute,
          lane: item.lane,
          laneCount: lanes.length,
        ),
      );
    }
    offset = end;
  }
  return layouts;
}

bool _segmentsOverlap(_TimelineSegment first, _TimelineSegment second) {
  return first.drawnStartMinute < second.drawnEndMinute &&
      first.drawnEndMinute > second.drawnStartMinute;
}

/// First scroll position of a timeline, an hour before the anchor so it has
/// context above it: now when [days] includes today, else the earliest timed
/// event on [days], else 07:00.
@visibleForTesting
double scheduleInitialScrollOffset(
  List<DateTime> days,
  List<CalendarEvent> events,
  DateTime now,
) {
  int? anchorHour;
  if (days.any((day) => _isSameDay(day, now))) {
    anchorHour = now.hour;
  } else {
    for (final day in days) {
      final dayStart = DateTime(day.year, day.month, day.day);
      final dayEnd = calendarDayAfter(dayStart, 1);
      for (final event in events) {
        if (event.allDay || !event.overlaps(dayStart, dayEnd)) continue;
        final start = event.startAt.isAfter(dayStart)
            ? event.startAt
            : dayStart;
        if (anchorHour == null || start.hour < anchorHour) {
          anchorHour = start.hour;
        }
      }
    }
  }
  final hour = anchorHour == null ? 7 : math.max(0, anchorHour - 1);
  return hour * _hourHeight;
}

bool _isSameDay(DateTime first, DateTime second) =>
    first.year == second.year &&
    first.month == second.month &&
    first.day == second.day;

bool _eventOccursOnDate(CalendarEvent event, DateTime date) {
  final start = DateTime(date.year, date.month, date.day);
  final end = calendarDayAfter(start, 1);
  return event.overlaps(start, end);
}

bool _sameDraggedEvent(CalendarEvent event, CalendarEvent? draggedEvent) {
  return draggedEvent != null &&
      calendarEventOrderKey(event) == calendarEventOrderKey(draggedEvent);
}
