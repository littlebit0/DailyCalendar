import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/calendar_event_span.dart';
import '../../../core/calendar/calendar_period_label.dart';
import '../../../core/calendar/korean_lunar_calendar.dart';
import '../../../core/calendar/calendar_event_ordering.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/calendar_date_color.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/theme/event_completion_style.dart';
import '../../../core/time/calendar_clock.dart';
import '../../../core/weather/weather_widgets.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/design_event_row.dart';
import '../../events/presentation/event_completion_action.dart';
import 'calendar_event_drag_layer.dart';
import 'semester_rail.dart';

/// Shortest week, with its spacing, whose date, one event bar and +N line do
/// not cover each other.
double calendarMinimumWeekHeight({required bool compact, bool line = false}) =>
    _MonthFlagMetrics.minimumRowHeight(compact: compact, line: line) +
    (line ? 0 : _weekSpacing);

/// Whether the grid draws the line design: flat weeks separated by thin rules,
/// one-day events as chips and longer ones as lines.
bool calendarUsesLineGrid(BuildContext context) =>
    DailyDesignTokens.of(context) != null;

/// Whether an event of several days is a thin line instead of a filled bar.
bool calendarDrawsLastingLines(BuildContext context) =>
    DailyDesignTokens.of(context)?.design == DailyDesign.line;

const _weekSpacing = 4.0;

EdgeInsets _gridMargin(bool compact, bool line) => line
    ? EdgeInsets.zero
    : compact
    ? const EdgeInsets.fromLTRB(4, 0, 4, 8)
    : const EdgeInsets.fromLTRB(12, 0, 12, 10);
EdgeInsets _gridPadding(bool compact, bool line) => line
    ? EdgeInsets.zero
    : compact
    ? const EdgeInsets.fromLTRB(3, 6, 3, 6)
    : const EdgeInsets.fromLTRB(8, 7, 8, 8);

/// Shortest grid without a weekday header that shows six such weeks.
double calendarMinimumGridHeight({required bool compact, bool line = false}) =>
    _gridMargin(compact, line).vertical +
    _gridPadding(compact, line).vertical +
    6 * calendarMinimumWeekHeight(compact: compact, line: line);

/// Where a week is in a grid without a weekday header.
({double top, double bottom}) calendarWeekBounds({
  required double gridHeight,
  required bool compact,
  required int week,
  required int weekCount,
  bool line = false,
}) {
  final margin = _gridMargin(compact, line);
  final padding = _gridPadding(compact, line);
  final height = (gridHeight - margin.vertical - padding.vertical) / weekCount;
  final top = margin.top + padding.top + week * height;
  return (top: top, bottom: top + height);
}

/// Whether the month grid of this width uses its phone layout.
bool calendarMonthGridIsCompact(BuildContext context, double width) {
  final androidTablet =
      Theme.of(context).platform == TargetPlatform.android &&
      dailyWindowClassFor(MediaQuery.sizeOf(context)) !=
          DailyWindowClass.compact;
  return width < 720 && !androidTablet;
}

class CalendarMonthGrid extends StatefulWidget {
  const CalendarMonthGrid({
    super.key,
    required this.month,
    required this.selectedDate,
    required this.events,
    required this.weekStartsOnMonday,
    required this.showLunarDates,
    this.showAdjacentMonthDates = true,
    this.availableWidth,
    this.holidayBackgroundEnabled = true,
    this.holidayColorValue = 0xffef4444,
    this.centerEventTitles = false,
    this.use24HourTime = true,
    this.eventSortPriority = CalendarEventSortPriority.time,
    this.categoryOrder = const <String>[],
    this.manualEventOrders = const <String, CalendarManualEventOrder>{},
    this.continuous = false,
    this.showWeekdayHeader = true,
    this.onRangeHitTestBoxChanged,
    this.externalRangeStart,
    this.externalRangeEnd,
    this.enableRangeGestures = true,
    required this.onDateSelected,
    this.onDateRangeSelected,
    this.onEventDropped,
    this.onEventDragStateChanged,
    this.onEventDragInteractionStateChanged,
    this.externalEventDragActive = false,
    this.externalEventDragInteractionActive = false,
  });

  final DateTime month;
  final DateTime selectedDate;
  final List<CalendarEvent> events;
  final bool weekStartsOnMonday;
  final bool showLunarDates;
  final bool showAdjacentMonthDates;
  final double? availableWidth;
  final bool holidayBackgroundEnabled;
  final int holidayColorValue;
  final bool centerEventTitles;
  final bool use24HourTime;
  final CalendarEventSortPriority eventSortPriority;
  final List<String> categoryOrder;
  final Map<String, CalendarManualEventOrder> manualEventOrders;
  final bool continuous;
  final bool showWeekdayHeader;
  final ValueChanged<RenderBox?>? onRangeHitTestBoxChanged;
  final DateTime? externalRangeStart;
  final DateTime? externalRangeEnd;
  final bool enableRangeGestures;
  final ValueChanged<DateTime> onDateSelected;
  final Future<void> Function(DateTime start, DateTime end)?
  onDateRangeSelected;
  final CalendarEventDropCallback? onEventDropped;
  final ValueChanged<bool>? onEventDragStateChanged;
  final ValueChanged<bool>? onEventDragInteractionStateChanged;
  final bool externalEventDragActive;
  final bool externalEventDragInteractionActive;

  @override
  State<CalendarMonthGrid> createState() => _CalendarMonthGridState();
}

class _CalendarMonthGridState extends State<CalendarMonthGrid> {
  DateTime? _rangeStart;
  DateTime? _rangeEnd;
  bool _mouseRangeActive = false;
  bool _longPressRangeActive = false;
  Offset? _mouseDownPosition;
  late List<DateTime> _days;
  late List<List<DateTime>> _weeks;
  late Set<DateTime> _holidayDays;
  RenderBox? _reportedRangeHitTestBox;

  /// The event whose drag this grid started, until its drop finished saving.
  CalendarEvent? _activeDragEvent;
  bool get _eventDragActive => _activeDragEvent != null;
  bool _eventDragInteractionActive = false;
  CalendarEvent? _draggingEvent;
  DateTime? _dragHoverDate;
  int? _dragHoverIndex;
  bool _eventDropAccepted = false;
  final _scrollController = ScrollController();
  EdgeDraggingAutoScroller? _autoScroller;
  PointerEvent? _autoScrollMove;
  final _weeksKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _rebuildCalendarCache();
  }

  @override
  void dispose() {
    if (_eventDragActive || _eventDragInteractionActive) {
      final dragStateChanged = _eventDragActive
          ? widget.onEventDragStateChanged
          : null;
      final interactionStateChanged = _eventDragInteractionActive
          ? widget.onEventDragInteractionStateChanged
          : null;
      // The page rebuilds itself in these, which the framework forbids while
      // it is removing this grid.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        dragStateChanged?.call(false);
        interactionStateChanged?.call(false);
      });
    }
    widget.onRangeHitTestBoxChanged?.call(null);
    _stopAutoScroll();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CalendarMonthGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.month != widget.month ||
        oldWidget.weekStartsOnMonday != widget.weekStartsOnMonday) {
      _rebuildDayCache();
    }
    if (oldWidget.month != widget.month ||
        !_sameDay(oldWidget.selectedDate, widget.selectedDate)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showSelectedWeek());
    }
    if (!identical(oldWidget.events, widget.events)) {
      _holidayDays = _holidayDaysFor(widget.events);
    }
    if (oldWidget.externalEventDragActive &&
        !widget.externalEventDragActive &&
        !_eventDragActive) {
      _draggingEvent = null;
      _dragHoverDate = null;
      _dragHoverIndex = null;
      _eventDropAccepted = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = widget.availableWidth ?? MediaQuery.sizeOf(context).width;
    final compact = calendarMonthGridIsCompact(context, width);
    final platform = Theme.of(context).platform;
    // Desktop windows turn months with the wheel, and a vertical calendar
    // already gives each month the height it needs.
    final canScroll =
        !widget.continuous &&
        (platform == TargetPlatform.iOS || platform == TargetPlatform.android);
    final maxFlags = _standardMaxFlagsForWidth(width);
    final colorScheme = Theme.of(context).colorScheme;
    final line = calendarUsesLineGrid(context);
    final gutter = SemesterScope.gutterOf(context, width);
    final bands = gutter == 0 ? const <CalendarEventSpan>[] : _semesterBands();
    final events = withoutBands(widget.events, bands);
    final onEventDropped = dropBesideRail(
      widget.onEventDropped,
      all: widget.events,
      shown: events,
      priority: widget.eventSortPriority,
      categoryOrder: widget.categoryOrder,
      manualEventOrders: widget.manualEventOrders,
    );

    return Padding(
      padding: _gridMargin(compact, line),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: line ? null : BorderRadius.circular(10),
          boxShadow: line
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
        ),
        child: Padding(
          padding: _gridPadding(compact, line),
          child: Column(
            children: [
              if (widget.showWeekdayHeader)
                CalendarWeekdayHeader(
                  weekStartsOnMonday: widget.weekStartsOnMonday,
                  gutter: gutter,
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, viewport) {
                    _reportRangeHitTestBox();
                    final minimumHeight =
                        _weeks.length *
                        calendarMinimumWeekHeight(compact: compact, line: line);
                    final scrolls =
                        canScroll && viewport.maxHeight < minimumHeight;
                    final constraints = scrolls
                        ? BoxConstraints.tightFor(
                            width: viewport.maxWidth - gutter,
                            height: minimumHeight,
                          )
                        : viewport.deflate(EdgeInsets.only(left: gutter));
                    final days = Listener(
                      onPointerDown: (event) {
                        if (!widget.enableRangeGestures) {
                          return;
                        }
                        if (!_isDesktopRangePointer(event.kind) ||
                            !_hasPrimaryButton(event.buttons)) {
                          return;
                        }
                        _mouseRangeActive = false;
                        _longPressRangeActive = false;
                        _mouseDownPosition = event.localPosition;
                      },
                      onPointerMove: (event) {
                        if (scrolls) _autoScroll(event.original ?? event);
                        if (!widget.enableRangeGestures) {
                          return;
                        }
                        if (_eventDragInteractionActive ||
                            widget.externalEventDragInteractionActive) {
                          return;
                        }
                        if (!_isDesktopRangePointer(event.kind)) {
                          return;
                        }
                        final downPosition = _mouseDownPosition;
                        if (downPosition == null) {
                          return;
                        }
                        if (!_mouseRangeActive) {
                          final downDay = _dayAtPosition(
                            downPosition,
                            _days,
                            constraints,
                          );
                          final currentDay = _dayAtPosition(
                            event.localPosition,
                            _days,
                            constraints,
                          );
                          if (downDay == null ||
                              currentDay == null ||
                              _sameDay(downDay, currentDay)) {
                            return;
                          }
                          _mouseRangeActive = true;
                          _startRangeSelection(
                            downPosition,
                            _days,
                            constraints,
                          );
                        }
                        _updateRangeSelection(
                          event.localPosition,
                          _days,
                          constraints,
                        );
                      },
                      onPointerUp: (event) {
                        _resendAutoScrollMove();
                        _stopAutoScroll();
                        if (!widget.enableRangeGestures) {
                          return;
                        }
                        if (!_isDesktopRangePointer(event.kind)) {
                          return;
                        }
                        _mouseDownPosition = null;
                        if (!_mouseRangeActive) {
                          return;
                        }
                        _mouseRangeActive = false;
                        _finishRangeSelection();
                      },
                      onPointerCancel: (event) {
                        _stopAutoScroll();
                        if (!widget.enableRangeGestures) {
                          return;
                        }
                        if (!_isDesktopRangePointer(event.kind)) {
                          return;
                        }
                        _mouseDownPosition = null;
                        if (!_mouseRangeActive && !_longPressRangeActive) {
                          return;
                        }
                        _mouseRangeActive = false;
                        _longPressRangeActive = false;
                        _clearRangeSelection();
                      },
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        // Desktop range selection is handled by the Listener
                        // above. Keeping this recognizer touch-only prevents a
                        // mouse click from entering the long-press gesture arena
                        // with the day cell's InkWell.
                        supportedDevices: const {
                          PointerDeviceKind.touch,
                          PointerDeviceKind.stylus,
                          PointerDeviceKind.invertedStylus,
                        },
                        onLongPressStart: widget.enableRangeGestures
                            ? (details) {
                                if (_mouseRangeActive) {
                                  return;
                                }
                                _longPressRangeActive = true;
                                _startRangeSelection(
                                  details.localPosition,
                                  _days,
                                  constraints,
                                );
                              }
                            : null,
                        onLongPressMoveUpdate: widget.enableRangeGestures
                            ? (details) {
                                if (!_longPressRangeActive) {
                                  return;
                                }
                                _updateRangeAt(details.globalPosition);
                              }
                            : null,
                        onLongPressEnd: widget.enableRangeGestures
                            ? (_) {
                                if (!_longPressRangeActive) {
                                  return;
                                }
                                _longPressRangeActive = false;
                                _finishRangeSelection();
                              }
                            : null,
                        onLongPressCancel: widget.enableRangeGestures
                            ? () {
                                if (!_longPressRangeActive) {
                                  return;
                                }
                                _longPressRangeActive = false;
                                _clearRangeSelection();
                              }
                            : null,
                        child: Column(
                          key: _weeksKey,
                          children: [
                            for (final week in _weeks)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: _weekSpacing / 2,
                                  ),
                                  child: _WeekRow(
                                    key: ValueKey(
                                      'week-row-${week.first.year}-${week.first.month}-${week.first.day}',
                                    ),
                                    month: widget.month,
                                    selectedDate: widget.selectedDate,
                                    selectedRangeStart:
                                        widget.externalRangeStart ??
                                        _rangeStart,
                                    selectedRangeEnd:
                                        widget.externalRangeEnd ?? _rangeEnd,
                                    weekDays: week,
                                    events: events,
                                    maxFlags: maxFlags,
                                    holidayDays: _holidayDays,
                                    holidayBackgroundEnabled:
                                        widget.holidayBackgroundEnabled,
                                    holidayColorValue: widget.holidayColorValue,
                                    centerEventTitles: widget.centerEventTitles,
                                    eventSortPriority: widget.eventSortPriority,
                                    categoryOrder: widget.categoryOrder,
                                    manualEventOrders: widget.manualEventOrders,
                                    showLunarDates: widget.showLunarDates,
                                    showAdjacentMonthDates:
                                        widget.showAdjacentMonthDates,
                                    showEventTimes: !compact,
                                    use24HourTime: widget.use24HourTime,
                                    compact: compact,
                                    onDateSelected: widget.onDateSelected,
                                    onEventDropped: onEventDropped,
                                    draggedEvent: _draggingEvent,
                                    dragHoverDate: _dragHoverDate,
                                    dragHoverIndex: _dragHoverIndex,
                                    eventDropAccepted: _eventDropAccepted,
                                    onEventDragStateChanged: _setEventDragging,
                                    onEventDragInteractionStateChanged:
                                        _setEventDragInteraction,
                                    onEventDropAccepted: _setEventDropAccepted,
                                    onEventDropHoverChanged: _setEventDropHover,
                                    eventDragInteractionActive:
                                        _eventDragInteractionActive ||
                                        widget
                                            .externalEventDragInteractionActive,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                    final grid = gutter == 0
                        ? days
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                width: gutter,
                                child: SemesterRail(
                                  bands: bands,
                                  month: widget.month,
                                  dayCount: _days.length,
                                  wide: gutter > 60,
                                ),
                              ),
                              Expanded(child: days),
                            ],
                          );
                    if (!scrolls) return grid;
                    if (!_scrollController.hasClients) {
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _showSelectedWeek(),
                      );
                    }
                    return SingleChildScrollView(
                      key: const ValueKey('month-grid-scroll'),
                      controller: _scrollController,
                      child: SizedBox(height: minimumHeight, child: grid),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Scrolls a month that is taller than the screen to its selected week.
  void _showSelectedWeek() {
    if (!mounted || !_scrollController.hasClients) return;
    final week = _weeks.indexWhere(
      (days) => days.any((day) => _sameDay(day, widget.selectedDate)),
    );
    if (week < 0) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    final height =
        (position.viewportDimension + position.maxScrollExtent) / _weeks.length;
    final top = week * height;
    final bottom = top + height - position.viewportDimension;
    if (position.pixels > top) {
      _scrollController.jumpTo(top);
    } else if (position.pixels < bottom) {
      _scrollController.jumpTo(bottom);
    }
  }

  /// Weeks outside the screen come into view when an event or a date range is
  /// held at the edge.
  void _autoScroll(PointerEvent move) {
    if (!(_eventDragInteractionActive || _longPressRangeActive) ||
        !_scrollController.hasClients) {
      return _stopAutoScroll();
    }
    _autoScrollMove = move;
    final scrollable = _scrollController.position.context as ScrollableState;
    if (_autoScroller?.scrollable != scrollable) {
      _autoScroller?.stopAutoScroll();
      _autoScroller = EdgeDraggingAutoScroller(
        scrollable,
        // A pointer that rests at the edge keeps scrolling.
        onScrollViewScrolled: () {
          final move = _autoScrollMove;
          if (move == null) return;
          _resendAutoScrollMove();
          _autoScroll(move);
        },
        velocityScalar: 20,
      );
    }
    _autoScroller!.startAutoScrollIfNecessary(
      Rect.fromCenter(center: move.position, width: 1, height: 56),
    );
  }

  /// Drags and long presses look for the day under the finger only when it
  /// moves, so they are told again when the weeks moved instead.
  void _resendAutoScrollMove() {
    final move = _autoScrollMove;
    if (move == null) return;
    GestureBinding.instance.pointerRouter.route(
      move.copyWith(delta: Offset.zero, synthesized: true),
    );
  }

  void _stopAutoScroll() {
    _autoScrollMove = null;
    _autoScroller?.stopAutoScroll();
  }

  void _setEventDragging(CalendarEvent event, bool active) {
    // The drop's save can finish after this grid has been removed.
    if (!mounted) return;
    // A slow save can end while the next event is being dragged.
    if (_sameDraggedEvent(_activeDragEvent, event) == active) return;
    final wasActive = _eventDragActive;
    setState(() {
      _activeDragEvent = active ? event : null;
      if (!active && !_sameDraggedEvent(_draggingEvent, event)) return;
      _draggingEvent = active ? event : null;
      _dragHoverDate = null;
      _dragHoverIndex = null;
      _eventDropAccepted = false;
    });
    if (wasActive != active) widget.onEventDragStateChanged?.call(active);
    if (active) {
      _mouseDownPosition = null;
      _mouseRangeActive = false;
      _longPressRangeActive = false;
      _clearRangeSelection();
    }
  }

  void _setEventDragInteraction(CalendarEvent event, bool active) {
    if (!mounted) return;
    if (_eventDragInteractionActive == active) {
      return;
    }
    setState(() => _eventDragInteractionActive = active);
    widget.onEventDragInteractionStateChanged?.call(active);
  }

  void _setEventDropHover(CalendarEvent? event, DateTime? date, int? index) {
    if (!mounted) return;
    if (event == null || date == null || index == null) {
      if (_dragHoverDate == null && _dragHoverIndex == null) return;
      setState(() {
        _dragHoverDate = null;
        _dragHoverIndex = null;
      });
      return;
    }
    if (_sameDraggedEvent(_draggingEvent, event) &&
        _sameDay(date, _dragHoverDate) &&
        _dragHoverIndex == index) {
      return;
    }
    setState(() {
      _draggingEvent = event;
      _dragHoverDate = date;
      _dragHoverIndex = index;
    });
  }

  void _setEventDropAccepted(CalendarEvent event) {
    if (!mounted) return;
    if (_eventDropAccepted) return;
    setState(() {
      _draggingEvent = event;
      _eventDropAccepted = true;
    });
  }

  /// The rail's periods, cut to the days the grid shows.
  List<CalendarEventSpan> _semesterBands() {
    final first = widget.showAdjacentMonthDates
        ? 0
        : _days.indexWhere((day) => day.month == widget.month.month);
    final count = widget.showAdjacentMonthDates
        ? _days.length
        : DateUtils.getDaysInMonth(widget.month.year, widget.month.month);
    return [
      for (final band in semesterBands(widget.events, _days[first], count))
        band.copyWith(
          startCol: band.startCol + first,
          endCol: band.endCol + first,
        ),
    ];
  }

  void _rebuildCalendarCache() {
    _rebuildDayCache();
    _holidayDays = _holidayDaysFor(widget.events);
  }

  void _reportRangeHitTestBox() {
    if (widget.onRangeHitTestBoxChanged == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final renderObject = _weeksKey.currentContext?.findRenderObject();
      final box = renderObject is RenderBox && renderObject.hasSize
          ? renderObject
          : null;
      if (identical(_reportedRangeHitTestBox, box)) {
        return;
      }
      _reportedRangeHitTestBox = box;
      widget.onRangeHitTestBoxChanged?.call(box);
    });
  }

  void _rebuildDayCache() {
    _days = _visibleDays(widget.month, widget.weekStartsOnMonday);
    _weeks = List.generate(
      _days.length ~/ 7,
      (weekIndex) => _days.sublist(weekIndex * 7, weekIndex * 7 + 7),
      growable: false,
    );
  }

  void _startRangeSelection(
    Offset position,
    List<DateTime> days,
    BoxConstraints constraints,
  ) {
    final day = _dayAtPosition(position, days, constraints);
    if (day == null) {
      return;
    }
    setState(() {
      _rangeStart = day;
      _rangeEnd = day;
    });
  }

  void _updateRangeSelection(
    Offset position,
    List<DateTime> days,
    BoxConstraints constraints,
  ) {
    if (_rangeStart == null) {
      return;
    }
    final day = _dayAtPosition(position, days, constraints);
    if (day == null || _sameDay(day, _rangeEnd)) {
      return;
    }
    setState(() => _rangeEnd = day);
  }

  /// The weeks can have scrolled since the finger went down, so the gesture's
  /// own local position is not where it is now.
  void _updateRangeAt(Offset globalPosition) {
    final box = _weeksKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    _updateRangeSelection(
      box.globalToLocal(globalPosition),
      _days,
      BoxConstraints.tight(box.size),
    );
  }

  void _finishRangeSelection() {
    final start = _rangeStart;
    final end = _rangeEnd;
    _clearRangeSelection();
    if (start == null || end == null) {
      return;
    }
    final normalizedStart = _isAfter(start, end) ? end : start;
    final normalizedEnd = _isAfter(start, end) ? start : end;
    if (_sameDay(normalizedStart, normalizedEnd)) {
      return;
    }
    final callback = widget.onDateRangeSelected;
    if (callback != null) {
      unawaited(callback(normalizedStart, normalizedEnd));
    }
  }

  void _clearRangeSelection() {
    if (_rangeStart == null && _rangeEnd == null) {
      return;
    }
    setState(() {
      _rangeStart = null;
      _rangeEnd = null;
    });
  }

  DateTime? _dayAtPosition(
    Offset position,
    List<DateTime> days,
    BoxConstraints constraints,
  ) {
    if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) {
      return null;
    }
    final col = (position.dx / (constraints.maxWidth / 7)).floor().clamp(0, 6);
    final weekCount = days.length ~/ 7;
    final row = (position.dy / (constraints.maxHeight / weekCount))
        .floor()
        .clamp(0, weekCount - 1);
    final day = days[row * 7 + col];
    // A hidden adjacent-month cell is blank, so a range never reaches into it.
    if (!widget.showAdjacentMonthDates &&
        (day.year != widget.month.year || day.month != widget.month.month)) {
      return null;
    }
    return day;
  }

  List<DateTime> _visibleDays(DateTime month, bool weekStartsOnMonday) {
    final first = DateTime(month.year, month.month);
    final leadingDays = weekStartsOnMonday
        ? first.weekday - 1
        : first.weekday % 7;
    final start = calendarDayAfter(first, -leadingDays);
    final daysInMonth = DateUtils.getDaysInMonth(month.year, month.month);
    final requiredWeeks = ((leadingDays + daysInMonth) / 7).ceil();
    final weekCount = widget.continuous
        ? requiredWeeks
        : math.max(5, requiredWeeks);
    return List.generate(
      weekCount * 7,
      (index) => calendarDayAfter(start, index),
    );
  }

  Set<DateTime> _holidayDaysFor(List<CalendarEvent> events) {
    final days = <DateTime>{};
    for (final event in events.where((event) => event.holiday)) {
      var cursor = DateTime(
        event.startAt.year,
        event.startAt.month,
        event.startAt.day,
      );
      final end = DateTime(
        event.endAt.year,
        event.endAt.month,
        event.endAt.day,
      );
      while (cursor.isBefore(end)) {
        days.add(cursor);
        cursor = calendarDayAfter(cursor, 1);
      }
    }
    return days;
  }

  bool _isAfter(DateTime a, DateTime b) {
    return DateTime(
      a.year,
      a.month,
      a.day,
    ).isAfter(DateTime(b.year, b.month, b.day));
  }

  bool _sameDay(DateTime a, DateTime? b) {
    return b != null &&
        a.year == b.year &&
        a.month == b.month &&
        a.day == b.day;
  }

  bool _isDesktopRangePointer(PointerDeviceKind kind) {
    return kind == PointerDeviceKind.mouse ||
        kind == PointerDeviceKind.trackpad;
  }

  bool _hasPrimaryButton(int buttons) {
    return (buttons & kPrimaryMouseButton) != 0;
  }

  int _standardMaxFlagsForWidth(double width) {
    return switch (width) {
      <= 390 => 4,
      <= 430 => 5,
      <= 520 => 6,
      <= 720 => 7,
      <= 880 => 8,
      <= 1120 => 9,
      <= 1360 => 10,
      _ => 12,
    };
  }
}

class CalendarWeekdayHeader extends StatelessWidget {
  const CalendarWeekdayHeader({
    super.key,
    required this.weekStartsOnMonday,
    this.gutter = 0,
  });

  final bool weekStartsOnMonday;

  /// Width before the first day.
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final firstDay = weekStartsOnMonday ? DateTime.monday : DateTime.sunday;
    final labels = List.generate(
      DateTime.daysPerWeek,
      (index) => DateFormat.E(
        locale,
      ).format(DateTime(2024, 1, 1 + (firstDay - 1 + index) % 7)),
    );
    return Padding(
      padding: calendarUsesLineGrid(context)
          ? EdgeInsets.fromLTRB(gutter, 2, 0, 3)
          : const EdgeInsets.fromLTRB(0, 4, 0, 8),
      child: Row(
        children: labels
            .map(
              (label) => Expanded(
                child: Center(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: _weekdayColor(
                        labels.indexOf(label),
                        Theme.of(context).colorScheme,
                      ),
                      fontSize: calendarUsesLineGrid(context) ? 13 : null,
                      fontWeight: calendarUsesLineGrid(context)
                          ? FontWeight.w600
                          : FontWeight.w800,
                    ),
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  Color _weekdayColor(int index, ColorScheme colorScheme) {
    final weekday = weekStartsOnMonday
        ? (index + DateTime.monday - 1) % DateTime.daysPerWeek + 1
        : (index + DateTime.sunday - 1) % DateTime.daysPerWeek + 1;
    if (weekday == DateTime.sunday) {
      return calendarSundayAccent(colorScheme.brightness);
    }
    if (weekday == DateTime.saturday) {
      return calendarSaturdayAccent(colorScheme.brightness);
    }
    return colorScheme.onSurfaceVariant;
  }
}

class _WeekRow extends StatefulWidget {
  const _WeekRow({
    super.key,
    required this.month,
    required this.selectedDate,
    required this.selectedRangeStart,
    required this.selectedRangeEnd,
    required this.weekDays,
    required this.events,
    required this.maxFlags,
    required this.holidayDays,
    required this.holidayBackgroundEnabled,
    required this.holidayColorValue,
    required this.centerEventTitles,
    required this.eventSortPriority,
    required this.categoryOrder,
    required this.manualEventOrders,
    required this.showLunarDates,
    required this.showAdjacentMonthDates,
    required this.showEventTimes,
    required this.use24HourTime,
    required this.compact,
    required this.onDateSelected,
    required this.onEventDropped,
    required this.draggedEvent,
    required this.dragHoverDate,
    required this.dragHoverIndex,
    required this.eventDropAccepted,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
    required this.onEventDropAccepted,
    required this.onEventDropHoverChanged,
    required this.eventDragInteractionActive,
  });

  final DateTime month;
  final DateTime selectedDate;
  final DateTime? selectedRangeStart;
  final DateTime? selectedRangeEnd;
  final List<DateTime> weekDays;
  final List<CalendarEvent> events;
  final int maxFlags;
  final Set<DateTime> holidayDays;
  final bool holidayBackgroundEnabled;
  final int holidayColorValue;
  final bool centerEventTitles;
  final CalendarEventSortPriority eventSortPriority;
  final List<String> categoryOrder;
  final Map<String, CalendarManualEventOrder> manualEventOrders;
  final bool showLunarDates;
  final bool showAdjacentMonthDates;
  final bool showEventTimes;
  final bool use24HourTime;
  final bool compact;
  final ValueChanged<DateTime> onDateSelected;
  final CalendarEventDropCallback? onEventDropped;
  final CalendarEvent? draggedEvent;
  final DateTime? dragHoverDate;
  final int? dragHoverIndex;
  final bool eventDropAccepted;
  final void Function(CalendarEvent event, bool active) onEventDragStateChanged;
  final void Function(CalendarEvent event, bool active)
  onEventDragInteractionStateChanged;
  final ValueChanged<CalendarEvent> onEventDropAccepted;
  final void Function(CalendarEvent? event, DateTime? date, int? index)
  onEventDropHoverChanged;
  final bool eventDragInteractionActive;

  @override
  State<_WeekRow> createState() => _WeekRowState();
}

class _WeekRowState extends State<_WeekRow> {
  late List<_EventSegment> _segments;
  // True for the frame in which an event was completed or reopened, so its
  // bar slides to its new lane instead of jumping (#1270).
  bool _completionMoved = false;

  @override
  void initState() {
    super.initState();
    _rebuildSegments();
  }

  @override
  void didUpdateWidget(covariant _WeekRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.events, widget.events) &&
        !setEquals(
          _completedKeys(oldWidget.events),
          _completedKeys(widget.events),
        )) {
      _completionMoved = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _completionMoved = false,
      );
    }
    if (oldWidget.month != widget.month ||
        oldWidget.showAdjacentMonthDates != widget.showAdjacentMonthDates ||
        oldWidget.eventSortPriority != widget.eventSortPriority ||
        !_sameCategoryOrder(oldWidget.categoryOrder, widget.categoryOrder) ||
        !_sameManualEventOrders(
          oldWidget.manualEventOrders,
          widget.manualEventOrders,
        ) ||
        !_sameEventInstances(oldWidget.events, widget.events) ||
        !_sameDays(oldWidget.weekDays, widget.weekDays)) {
      _rebuildSegments();
    }
  }

  static Set<String> _completedKeys(List<CalendarEvent> events) => {
    for (final event in events)
      if (event.completed) calendarEventOrderKey(event),
  };

  void _rebuildSegments() {
    final weekStart = widget.weekDays.first;
    _segments = _layoutSegments(weekStart, calendarDayAfter(weekStart, 7));
  }

  bool _sameEventInstances(
    List<CalendarEvent> first,
    List<CalendarEvent> second,
  ) {
    if (identical(first, second)) {
      return true;
    }
    if (first.length != second.length) {
      return false;
    }
    for (var index = 0; index < first.length; index++) {
      if (!identical(first[index], second[index])) {
        return false;
      }
    }
    return true;
  }

  bool _sameCategoryOrder(List<String> first, List<String> second) {
    if (first.length != second.length) {
      return false;
    }
    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) {
        return false;
      }
    }
    return true;
  }

  bool _sameManualEventOrders(
    Map<String, CalendarManualEventOrder> first,
    Map<String, CalendarManualEventOrder> second,
  ) {
    if (identical(first, second)) {
      return true;
    }
    if (first.length != second.length) {
      return false;
    }
    for (final entry in first.entries) {
      final other = second[entry.key];
      if (other == null ||
          other.updatedAt != entry.value.updatedAt ||
          other.deviceId != entry.value.deviceId ||
          !_sameCategoryOrder(other.eventKeys, entry.value.eventKeys)) {
        return false;
      }
    }
    return true;
  }

  bool _sameDays(List<DateTime> first, List<DateTime> second) {
    if (identical(first, second)) {
      return true;
    }
    if (first.length != second.length) {
      return false;
    }
    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final line = calendarUsesLineGrid(context);
    final weekStart = widget.weekDays.first;
    final originalSegments = _segments;
    final segments = widget.draggedEvent == null
        ? originalSegments
        : _projectedSegments();

    return LayoutBuilder(
      builder: (context, constraints) {
        final cellWidth = constraints.maxWidth / 7;
        final weather = WeatherScope.of(context);
        final showWeather =
            weather?.settings.enabled == true && constraints.maxHeight >= 70;
        final weatherDays = [
          for (final day in widget.weekDays)
            showWeather &&
                (widget.showAdjacentMonthDates ||
                    (day.year == widget.month.year &&
                        day.month == widget.month.month)) &&
                weather!.forDate(day) != null,
        ];
        // The rail narrows the days, so the lunar date goes below the number.
        final stackLunar =
            widget.showLunarDates &&
            widget.compact &&
            DailyDesignTokens.of(context)?.design == DailyDesign.rail &&
            constraints.maxWidth / 7 < 66 &&
            constraints.maxHeight >= 90;
        var metrics = _MonthFlagMetrics.forLayout(
          stackLunar: stackLunar,
          compact: widget.compact,
          rowHeight: constraints.maxHeight,
          maxFlags: widget.maxFlags,
          reserveOverflow: false,
          line: line,
        );
        final flagInset = widget.compact
            ? 1.0
            : line
            ? 3.0
            : 5.0;
        var visibleLanes = metrics.visibleLanes;
        var footerLanes = visibleLanes;
        if (weatherDays.contains(true) ||
            segments.any((segment) => segment.lane >= visibleLanes)) {
          metrics = _MonthFlagMetrics.forLayout(
            stackLunar: stackLunar,
            compact: widget.compact,
            rowHeight: constraints.maxHeight,
            maxFlags: widget.maxFlags,
            reserveOverflow: true,
            line: line,
          );
          visibleLanes = metrics.visibleLanes;
          footerLanes = metrics.lanesWithoutFooter;
        }
        final fitted = _fitFooterLanes(
          segments,
          visibleLanes: visibleLanes,
          footerLanes: footerLanes,
          weatherDays: weatherDays,
        );
        final overflowCounts = fitted.overflowCounts;
        final visibleSegments = fitted.segments;
        final sourceSegments = widget.draggedEvent == null
            ? const <_EventSegment>[]
            : _fitFooterLanes(
                    originalSegments,
                    visibleLanes: visibleLanes,
                    footerLanes: footerLanes,
                    weatherDays: weatherDays,
                  ).segments
                  .where(
                    (segment) =>
                        _sameDraggedEvent(segment.event, widget.draggedEvent),
                  )
                  .toList();
        final overflowTop = math.min(
          metrics.top +
              visibleLanes * (metrics.height + metrics.gap) +
              metrics.overflowGap,
          math.max(0.0, constraints.maxHeight - metrics.overflowHeight - 2),
        );
        // The weather icon keeps its own 14 px height when the row has room.
        final footerHeight = math.max(
          metrics.overflowHeight,
          math.min(
            weatherDays.contains(true) ? 14.0 : 0.0,
            constraints.maxHeight - overflowTop,
          ),
        );
        final rangeSegment = _rangeHighlightSegment(weekStart);

        return ClipRRect(
          borderRadius: BorderRadius.circular(line ? 0 : 8),
          child: Stack(
            children: [
              if (line)
                Positioned(
                  left: 0,
                  top: 0,
                  right: 0,
                  height: 1,
                  child: ColoredBox(color: colorScheme.outlineVariant),
                ),
              if (rangeSegment != null)
                Positioned(
                  left: rangeSegment.startCol * cellWidth + 1.5,
                  top: 2,
                  width:
                      (rangeSegment.endCol - rangeSegment.startCol + 1) *
                          cellWidth -
                      3,
                  bottom: 2,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      key: ValueKey(
                        'selected-range-${weekStart.year}-${weekStart.month}-${weekStart.day}',
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer.withValues(
                          alpha: 0.55,
                        ),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: colorScheme.primary.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                  ),
                ),
              Row(
                children: [
                  for (final day in widget.weekDays)
                    Expanded(
                      child: Builder(
                        builder: (context) {
                          final showContent =
                              widget.showAdjacentMonthDates ||
                              (day.year == widget.month.year &&
                                  day.month == widget.month.month);
                          return _DayCellBackground(
                            // Narrow cells keep the tighter padding they used
                            // when weather sat beside the lunar date.
                            showWeather: showWeather,
                            day: day,
                            inMonth:
                                day.year == widget.month.year &&
                                day.month == widget.month.month,
                            selected:
                                showContent &&
                                _sameDay(day, widget.selectedDate),
                            rangeHighlighted:
                                showContent && _inSelectedRange(day),
                            today: _sameDay(
                              day,
                              CalendarClock.todayOf(context),
                            ),
                            holiday: widget.holidayDays.contains(
                              _dayStart(day),
                            ),
                            holidayBackgroundEnabled:
                                widget.holidayBackgroundEnabled,
                            holidayColorValue: widget.holidayColorValue,
                            showLunarDate: widget.showLunarDates,
                            stackLunar: stackLunar,
                            showContent: showContent,
                            eventCount: widget.events
                                .where((event) => _shownOnDay(event, day))
                                .length,
                            onTap: showContent
                                ? () => widget.onDateSelected(day)
                                : null,
                          );
                        },
                      ),
                    ),
                ],
              ),
              Stack(
                children: [
                  for (final segment in visibleSegments)
                    AnimatedPositioned(
                      key: ValueKey(
                        'event-span-${segment.event.occurrenceId ?? segment.event.id}-${weekStart.year}-${weekStart.month}-${weekStart.day}${_sameDraggedEvent(segment.event, widget.draggedEvent) ? '-preview' : ''}',
                      ),
                      duration: widget.draggedEvent != null
                          ? const Duration(milliseconds: 180)
                          : _completionMoved &&
                                !MediaQuery.disableAnimationsOf(context)
                          ? const Duration(milliseconds: 280)
                          : Duration.zero,
                      curve: Curves.easeOutCubic,
                      left: segment.startCol * cellWidth + flagInset,
                      top:
                          metrics.top +
                          segment.lane * (metrics.height + metrics.gap),
                      width:
                          (segment.endCol - segment.startCol + 1) * cellWidth -
                          flagInset * 2,
                      height: metrics.height,
                      child: _EventSpanFlag(
                        event: segment.event,
                        segmentStart: calendarDayAfter(
                          weekStart,
                          segment.startCol,
                        ),
                        segmentEnd: calendarDayAfter(weekStart, segment.endCol),
                        inset: flagInset,
                        showTime: widget.showEventTimes,
                        use24HourTime: widget.use24HourTime,
                        compact: widget.compact,
                        dense: metrics.denseText,
                        centerTitle: widget.centerEventTitles,
                        draggable:
                            !_sameDraggedEvent(
                              segment.event,
                              widget.draggedEvent,
                            ) &&
                            widget.onEventDropped != null,
                        preview: _sameDraggedEvent(
                          segment.event,
                          widget.draggedEvent,
                        ),
                        previewVisible: widget.eventDropAccepted,
                        onDragStateChanged: (active) => widget
                            .onEventDragStateChanged(segment.event, active),
                        onDragInteractionStateChanged: (active) =>
                            widget.onEventDragInteractionStateChanged(
                              segment.event,
                              active,
                            ),
                        onDateSelected: widget.onDateSelected,
                      ),
                    ),
                  for (final segment in sourceSegments)
                    Positioned(
                      key: ValueKey(
                        'event-span-${segment.event.occurrenceId ?? segment.event.id}-${weekStart.year}-${weekStart.month}-${weekStart.day}',
                      ),
                      left: segment.startCol * cellWidth + flagInset,
                      top:
                          metrics.top +
                          segment.lane * (metrics.height + metrics.gap),
                      width:
                          (segment.endCol - segment.startCol + 1) * cellWidth -
                          flagInset * 2,
                      height: metrics.height,
                      child: _EventSpanFlag(
                        event: segment.event,
                        segmentStart: calendarDayAfter(
                          weekStart,
                          segment.startCol,
                        ),
                        segmentEnd: calendarDayAfter(weekStart, segment.endCol),
                        inset: flagInset,
                        showTime: widget.showEventTimes,
                        use24HourTime: widget.use24HourTime,
                        compact: widget.compact,
                        dense: metrics.denseText,
                        centerTitle: widget.centerEventTitles,
                        draggable: true,
                        hidden: true,
                        onDragStateChanged: (active) => widget
                            .onEventDragStateChanged(segment.event, active),
                        onDragInteractionStateChanged: (active) =>
                            widget.onEventDragInteractionStateChanged(
                              segment.event,
                              active,
                            ),
                        onDateSelected: widget.onDateSelected,
                      ),
                    ),
                  if (widget.eventDragInteractionActive)
                    Positioned.fill(
                      child: Row(
                        children: [
                          for (final day in widget.weekDays)
                            Expanded(
                              child: _CalendarEventDropTarget(
                                key: ValueKey(
                                  'event-drop-target-${day.year}-${day.month}-${day.day}',
                                ),
                                day: day,
                                enabled:
                                    (widget.showAdjacentMonthDates ||
                                        (day.year == widget.month.year &&
                                            day.month == widget.month.month)) &&
                                    widget.onEventDropped != null,
                                eventCount: _eventsForDay(day)
                                    .where(
                                      (event) => !_sameDraggedEvent(
                                        event,
                                        widget.draggedEvent,
                                      ),
                                    )
                                    .length,
                                flagTop: metrics.top,
                                flagHeight: metrics.height,
                                flagGap: metrics.gap,
                                onDropped: widget.onEventDropped,
                                onDropAccepted: widget.onEventDropAccepted,
                                onHoverChanged: widget.onEventDropHoverChanged,
                                child: const SizedBox.expand(),
                              ),
                            ),
                        ],
                      ),
                    ),
                  for (var index = 0; index < overflowCounts.length; index++)
                    if (overflowCounts[index] > 0 || weatherDays[index])
                      Positioned(
                        left: index * cellWidth,
                        top: overflowTop,
                        width: cellWidth,
                        height: footerHeight,
                        child: _MonthCellFooter(
                          overflowCount: overflowCounts[index],
                          overflowHeight: metrics.overflowHeight,
                          weatherDay: weatherDays[index]
                              ? widget.weekDays[index]
                              : null,
                          compact: widget.compact,
                        ),
                      ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  List<_EventSegment> _projectedSegments() {
    final draggedEvent = widget.draggedEvent;
    if (draggedEvent == null) {
      return _segments;
    }
    final projectedEvents = widget.events
        .where((event) => !_sameDraggedEvent(event, draggedEvent))
        .toList();
    final hoverDate = widget.dragHoverDate;
    CalendarEvent? previewEvent;
    if (hoverDate != null) {
      previewEvent = shiftCalendarEventToDate(
        draggedEvent,
        activeCalendarEventDrag.value?.startDateFor(hoverDate) ?? hoverDate,
      );
      projectedEvents.add(previewEvent);
    }
    final weekStart = widget.weekDays.first;
    return _layoutSegments(
      weekStart,
      calendarDayAfter(weekStart, 7),
      events: projectedEvents,
      previewEvent: previewEvent,
      previewDate: hoverDate,
      previewIndex: widget.dragHoverIndex,
    );
  }

  _RangeHighlightSegment? _rangeHighlightSegment(DateTime weekStart) {
    final start = widget.selectedRangeStart;
    final end = widget.selectedRangeEnd;
    if (start == null || end == null) {
      return null;
    }

    final normalizedStart = _dayStart(start.isAfter(end) ? end : start);
    final normalizedEnd = _dayStart(start.isAfter(end) ? start : end);
    final weekLast = calendarDayAfter(weekStart, 6);
    if (normalizedEnd.isBefore(weekStart) ||
        normalizedStart.isAfter(weekLast)) {
      return null;
    }

    var segmentStart = normalizedStart.isAfter(weekStart)
        ? normalizedStart
        : weekStart;
    var segmentEnd = normalizedEnd.isBefore(weekLast)
        ? normalizedEnd
        : weekLast;
    if (!widget.showAdjacentMonthDates) {
      final monthStart = DateTime(widget.month.year, widget.month.month);
      final monthEnd = DateTime(widget.month.year, widget.month.month + 1, 0);
      if (segmentStart.isBefore(monthStart)) {
        segmentStart = monthStart;
      }
      if (segmentEnd.isAfter(monthEnd)) {
        segmentEnd = monthEnd;
      }
      if (segmentEnd.isBefore(segmentStart)) {
        return null;
      }
    }
    return _RangeHighlightSegment(
      startCol: calendarDayDifference(segmentStart, weekStart),
      endCol: calendarDayDifference(segmentEnd, weekStart),
    );
  }

  List<_EventSegment> _layoutSegments(
    DateTime weekStart,
    DateTime weekEnd, {
    List<CalendarEvent>? events,
    CalendarEvent? previewEvent,
    DateTime? previewDate,
    int? previewIndex,
  }) {
    final sourceEvents = events ?? widget.events;
    List<String>? previewManualOrder;
    if (previewEvent != null && previewDate != null) {
      final dayStart = _dayStart(previewDate);
      final dayEnd = calendarDayAfter(dayStart, 1);
      final targetEvents = sortedCalendarEvents(
        sourceEvents.where(
          (event) =>
              !_sameDraggedEvent(event, previewEvent) &&
              _listedOnDay(event, dayStart, dayEnd),
        ),
        priority: widget.eventSortPriority,
        categoryOrder: widget.categoryOrder,
        manualOrder:
            widget.manualEventOrders[calendarDateKey(previewDate)]?.eventKeys ??
            const <String>[],
      );
      final insertionIndex = calendarEventInsertionIndex(
        targetEvents,
        previewEvent,
        previewIndex ?? targetEvents.length,
      );
      targetEvents.insert(insertionIndex, previewEvent);
      previewManualOrder = targetEvents.map(calendarEventOrderKey).toList();
    }
    // Build each start column's comparator (category and manual rank maps)
    // once per layout instead of once per comparison.
    final columnComparators = <int, Comparator<CalendarEvent>>{};
    Comparator<CalendarEvent> comparatorForColumn(int column) =>
        columnComparators.putIfAbsent(column, () {
          final comparisonDate = calendarDayAfter(weekStart, column);
          return calendarEventComparator(
            priority: widget.eventSortPriority,
            categoryOrder: widget.categoryOrder,
            manualOrder:
                previewManualOrder != null &&
                    previewDate != null &&
                    _sameDay(comparisonDate, previewDate)
                ? previewManualOrder
                : widget
                          .manualEventOrders[calendarDateKey(comparisonDate)]
                          ?.eventKeys ??
                      const <String>[],
          );
        });
    final rawSegments =
        sourceEvents
            .where((event) => event.overlaps(weekStart, weekEnd))
            .map(
              (event) => _EventSegment.fromEvent(
                event,
                weekStart,
                startDayOnly:
                    !event.showOvernightOnFollowingDays && !event.allDay,
              ),
            )
            .where((segment) => segment != null)
            .cast<_EventSegment>()
            .map(_clipToVisibleMonth)
            .where((segment) => segment != null)
            .cast<_EventSegment>()
            .toList()
          ..sort((a, b) {
            // Holiday bars hold the top lanes of their days (#1300).
            if (a.event.holiday != b.event.holiday) {
              return a.event.holiday ? -1 : 1;
            }
            // Completed bars go below every open bar of the week, even one
            // that starts later, so they never hold an upper lane (#1270).
            if (a.event.completed != b.event.completed) {
              return a.event.completed ? 1 : -1;
            }
            // A bar that starts earlier keeps the upper lane. Only bars starting
            // on the same column are ordered by that date's manual order, so the
            // reference date never depends on which pair is compared (a pairwise
            // date could make A<B, B<C and C<A at the same time).
            final startCompare = a.startCol.compareTo(b.startCol);
            if (startCompare != 0) {
              return startCompare;
            }
            final eventCompare = comparatorForColumn(a.startCol)(
              a.event,
              b.event,
            );
            if (eventCompare != 0) {
              return eventCompare;
            }
            final spanCompare = b.span.compareTo(a.span);
            if (spanCompare != 0) {
              return spanCompare;
            }
            return a.event.id.compareTo(b.event.id);
          });

    return layoutCalendarEventLanes(rawSegments);
  }

  bool _listedOnDay(CalendarEvent event, DateTime dayStart, DateTime dayEnd) =>
      calendarEventListedOnDay(event, dayStart, dayEnd);

  List<CalendarEvent> _eventsForDay(DateTime day) {
    final dayStart = _dayStart(day);
    final dayEnd = calendarDayAfter(dayStart, 1);
    return sortedCalendarEvents(
      widget.events.where((event) => _listedOnDay(event, dayStart, dayEnd)),
      priority: widget.eventSortPriority,
      categoryOrder: widget.categoryOrder,
      manualOrder:
          widget.manualEventOrders[calendarDateKey(day)]?.eventKeys ??
          const <String>[],
    );
  }

  _EventSegment? _clipToVisibleMonth(_EventSegment segment) {
    if (widget.showAdjacentMonthDates) {
      return segment;
    }
    final visibleColumns = <int>[
      for (var index = 0; index < widget.weekDays.length; index++)
        if (widget.weekDays[index].year == widget.month.year &&
            widget.weekDays[index].month == widget.month.month)
          index,
    ];
    if (visibleColumns.isEmpty) {
      return null;
    }
    final startCol = math.max(segment.startCol, visibleColumns.first);
    final endCol = math.min(segment.endCol, visibleColumns.last);
    if (endCol < startCol) {
      return null;
    }
    return segment.copyWith(startCol: startCol, endCol: endCol);
  }

  /// Lanes in [visibleLanes, footerLanes) share the footer line (+N and
  /// weather), so a bar may use them only where every spanned cell leaves that
  /// line empty. Otherwise it moves to an empty upper lane or joins +N.
  static ({List<_EventSegment> segments, List<int> overflowCounts})
  _fitFooterLanes(
    List<_EventSegment> segments, {
    required int visibleLanes,
    required int footerLanes,
    required List<bool> weatherDays,
  }) {
    final counts = List.filled(7, 0);
    final shown = <_EventSegment>[];
    final footer = <_EventSegment>[];
    void countOverflow(_EventSegment segment) {
      for (var col = segment.startCol; col <= segment.endCol; col++) {
        counts[col] += 1;
      }
    }

    for (final segment in segments) {
      if (segment.lane < visibleLanes) {
        shown.add(segment);
      } else if (segment.lane < footerLanes) {
        footer.add(segment);
      } else {
        countOverflow(segment);
      }
    }
    bool blocked(_EventSegment segment) {
      for (var col = segment.startCol; col <= segment.endCol; col++) {
        if (weatherDays[col] || counts[col] > 0) {
          return true;
        }
      }
      return false;
    }

    int? freeUpperLane(_EventSegment segment) {
      for (var lane = 0; lane < visibleLanes; lane++) {
        if (shown.every(
          (other) =>
              other.lane != lane ||
              other.endCol < segment.startCol ||
              other.startCol > segment.endCol,
        )) {
          return lane;
        }
      }
      return null;
    }

    // A bar hidden into +N fills more footers, so repeat until stable.
    var changed = true;
    while (changed) {
      changed = false;
      for (final segment in footer.where(blocked).toList()) {
        footer.remove(segment);
        final lane = freeUpperLane(segment);
        if (lane == null) {
          countOverflow(segment);
        } else {
          shown.add(segment.copyWith(lane: lane));
        }
        changed = true;
      }
    }
    return (segments: [...shown, ...footer], overflowCounts: counts);
  }

  bool _sameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  DateTime _dayStart(DateTime value) {
    return DateTime(value.year, value.month, value.day);
  }

  bool _inSelectedRange(DateTime day) {
    final start = widget.selectedRangeStart;
    final end = widget.selectedRangeEnd;
    if (start == null || end == null) {
      return false;
    }
    final dayStart = _dayStart(day);
    final normalizedStart = _dayStart(start.isAfter(end) ? end : start);
    final normalizedEnd = _dayStart(start.isAfter(end) ? start : end);
    return !dayStart.isBefore(normalizedStart) &&
        !dayStart.isAfter(normalizedEnd);
  }
}

class _DayCellBackground extends StatelessWidget {
  const _DayCellBackground({
    required this.day,
    required this.inMonth,
    required this.selected,
    required this.rangeHighlighted,
    required this.today,
    required this.holiday,
    required this.holidayBackgroundEnabled,
    required this.holidayColorValue,
    required this.showLunarDate,
    this.stackLunar = false,
    required this.showContent,
    required this.eventCount,
    required this.onTap,
    this.showWeather = false,
  });

  final DateTime day;
  final bool inMonth;
  final bool selected;
  final bool rangeHighlighted;
  final bool today;
  final bool holiday;
  final bool holidayBackgroundEnabled;
  final int holidayColorValue;
  final bool showLunarDate;

  /// The lunar date is below the number instead of beside it.
  final bool stackLunar;
  final bool showContent;
  final int eventCount;
  final VoidCallback? onTap;
  final bool showWeather;

  static const _lunarCalendar = KoreanLunarCalendar();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final holidayBackground = Color(holidayColorValue).withValues(
      alpha: Theme.of(context).brightness == Brightness.dark ? 0.22 : 0.14,
    );
    final fill = rangeHighlighted
        ? Colors.transparent
        : selected
        ? colorScheme.primaryContainer.withValues(alpha: 0.45)
        : holiday && inMonth && holidayBackgroundEnabled
        ? holidayBackground
        : Colors.transparent;
    final lunar = showContent && showLunarDate
        ? _lunarCalendar.fromSolar(day)
        : null;

    final line = calendarUsesLineGrid(context);
    final numberSize = line ? 26.0 : 21.0;
    final radius = BorderRadius.circular(line ? 10 : 8);
    final cell = InkWell(
      onTap: onTap,
      borderRadius: radius,
      child: Container(
        key: ValueKey('day-cell-${day.year}-${day.month}-${day.day}'),
        margin: line
            ? const EdgeInsets.fromLTRB(1, 1, 1, 0)
            : const EdgeInsets.symmetric(horizontal: 1.5),
        padding: line
            ? EdgeInsets.zero
            : EdgeInsets.fromLTRB(
                showWeather ? 4 : 6,
                4,
                showWeather ? 4 : 6,
                4,
              ),
        decoration: BoxDecoration(
          color: line && selected ? Colors.transparent : fill,
          borderRadius: radius,
          border: selected && !rangeHighlighted
              ? Border.all(
                  width: line ? 1.5 : 1,
                  color: colorScheme.primary.withValues(alpha: line ? 1 : 0.30),
                )
              : Border.all(width: line ? 1.5 : 1, color: Colors.transparent),
        ),
        alignment: Alignment.topLeft,
        child: !showContent
            ? const SizedBox.shrink()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      _DayNumber(
                        key: ValueKey(
                          'day-number-${day.year}-${day.month}-${day.day}',
                        ),
                        day: day,
                        inMonth: inMonth,
                        today: today,
                        holiday: holiday,
                      ),
                      if (lunar != null && !stackLunar)
                        // The gap gives way first in a cell narrower than it.
                        Flexible(
                          child: Container(
                            height: numberSize,
                            padding: EdgeInsets.only(left: line ? 1 : 3),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  lunar.shortLabel,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: line ? 11 : 8.5,
                                    height: 1.0,
                                    letterSpacing: line ? -0.4 : null,
                                    color: inMonth
                                        ? colorScheme.onSurfaceVariant
                                        : colorScheme.outline,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (lunar != null && stackLunar)
                    SizedBox(
                      height: 13,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          lunar.shortLabel,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.1,
                            letterSpacing: -0.4,
                            color: inMonth
                                ? colorScheme.onSurfaceVariant
                                : colorScheme.outline,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
    if (!showContent) return cell;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: [
        DateFormat.MMMMEEEEd(
          Localizations.localeOf(context).toLanguageTag(),
        ).format(day),
        if (today) context.tr('오늘'),
        if (lunar != null)
          context.tr('음력 {date}', args: {'date': lunar.shortLabel}),
        eventCount == 0
            ? context.tr('일정 없음')
            : context.tr('일정 {count}개', args: {'count': eventCount}),
      ].join(', '),
      onTap: onTap,
      excludeSemantics: true,
      child: cell,
    );
  }
}

class _DayNumber extends StatelessWidget {
  const _DayNumber({
    super.key,
    required this.day,
    required this.inMonth,
    required this.today,
    required this.holiday,
  });

  final DateTime day;
  final bool inMonth;
  final bool today;
  final bool holiday;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // Today sits on the blue circle even in an adjacent month's cell.
    final line = calendarUsesLineGrid(context);
    final size = line ? 26.0 : 21.0;
    final color = today
        ? DailyDesignTokens.of(context)?.onMark ?? Colors.white
        : !inMonth
        ? colorScheme.outline
        : holiday || day.weekday == DateTime.sunday
        ? calendarSundayAccent(colorScheme.brightness)
        : day.weekday == DateTime.saturday
        ? calendarSaturdayAccent(colorScheme.brightness)
        : colorScheme.onSurface;

    final child = Text(
      '${day.day}',
      style: TextStyle(
        fontSize: line ? 17 : 12,
        height: 1.1,
        letterSpacing: line ? -0.5 : null,
        fontWeight: line
            ? (today ? FontWeight.w700 : FontWeight.w600)
            : today
            ? FontWeight.w800
            : FontWeight.w700,
        color: color,
      ),
    );

    final content = today
        ? Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(
                DailyDesignTokens.of(context)?.markRadius ?? size / 2,
              ),
              color:
                  DailyDesignTokens.of(context)?.mark ??
                  const Color(0xff2563eb),
            ),
            child: line ? FittedBox(child: child) : child,
          )
        : SizedBox(
            width: size,
            height: size,
            child: Align(
              alignment: Alignment.center,
              child: line ? FittedBox(child: child) : child,
            ),
          );

    return SizedBox(width: size, height: size, child: content);
  }
}

class _CalendarEventDropTarget extends StatefulWidget {
  const _CalendarEventDropTarget({
    super.key,
    required this.day,
    required this.enabled,
    required this.eventCount,
    required this.flagTop,
    required this.flagHeight,
    required this.flagGap,
    required this.onDropped,
    required this.onDropAccepted,
    required this.onHoverChanged,
    required this.child,
  });

  final DateTime day;
  final bool enabled;
  final int eventCount;
  final double flagTop;
  final double flagHeight;
  final double flagGap;
  final CalendarEventDropCallback? onDropped;
  final ValueChanged<CalendarEvent> onDropAccepted;
  final void Function(CalendarEvent? event, DateTime? date, int? index)
  onHoverChanged;
  final Widget child;

  @override
  State<_CalendarEventDropTarget> createState() =>
      _CalendarEventDropTargetState();
}

class _CalendarEventDropTargetState extends State<_CalendarEventDropTarget> {
  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.child;
    }
    return DragTarget<CalendarEventDragPayload>(
      onWillAcceptWithDetails: (details) {
        if (!calendarEventCanDropOnDate(details.data.event, widget.day)) {
          return false;
        }
        _updateHover(details.data.event, details.offset);
        return true;
      },
      onMove: (details) {
        _updateHover(details.data.event, details.offset);
      },
      onLeave: (_) {
        widget.onHoverChanged(null, null, null);
      },
      onAcceptWithDetails: (details) {
        final targetIndex = _targetIndex(details.offset);
        widget.onHoverChanged(details.data.event, widget.day, targetIndex);
        widget.onDropAccepted(details.data.event);
        unawaited(
          performCalendarEventDrop(
            details.data.event,
            () => widget.onDropped!(details.data, widget.day, targetIndex),
          ),
        );
      },
      builder: (context, candidateData, rejectedData) => widget.child,
    );
  }

  void _updateHover(CalendarEvent event, Offset globalOffset) {
    widget.onHoverChanged(event, widget.day, _targetIndex(globalOffset));
  }

  int _targetIndex(Offset globalOffset) {
    final box = context.findRenderObject();
    final localOffset = box is RenderBox
        ? box.globalToLocal(globalOffset)
        : Offset.zero;
    final rowExtent = widget.flagHeight + widget.flagGap;
    final rawIndex = rowExtent <= 0
        ? widget.eventCount
        : ((localOffset.dy - widget.flagTop + widget.flagHeight / 2) /
                  rowExtent)
              .floor();
    return rawIndex.clamp(0, widget.eventCount).toInt();
  }
}

Widget calendarMonthDragCard(
  CalendarEvent event, {
  required bool centerTitle,
  required bool showTime,
  required bool use24HourTime,
  required bool compact,
}) => _EventSpanFlag(
  event: event,
  segmentStart: DateTime(
    event.startAt.year,
    event.startAt.month,
    event.startAt.day,
  ),
  segmentEnd: DateTime(
    event.startAt.year,
    event.startAt.month,
    event.startAt.day,
  ),
  showTime: showTime,
  use24HourTime: use24HourTime,
  compact: compact,
  dense: false,
  centerTitle: centerTitle,
  draggable: false,
  onDragStateChanged: (_) {},
  onDragInteractionStateChanged: (_) {},
  onDateSelected: (_) {},
);

class _EventSpanFlag extends StatelessWidget {
  const _EventSpanFlag({
    required this.event,
    required this.segmentStart,
    required this.segmentEnd,
    required this.showTime,
    required this.use24HourTime,
    required this.compact,
    required this.dense,
    required this.centerTitle,
    required this.draggable,
    required this.onDragStateChanged,
    required this.onDragInteractionStateChanged,
    required this.onDateSelected,
    this.inset = 0,
    this.hidden = false,
    this.preview = false,
    this.previewVisible = false,
  });

  final CalendarEvent event;
  final DateTime segmentStart;
  final DateTime segmentEnd;
  final bool showTime;
  final bool use24HourTime;
  final bool compact;
  final bool dense;
  final bool centerTitle;
  final bool draggable;
  final ValueChanged<bool> onDragStateChanged;
  final ValueChanged<bool> onDragInteractionStateChanged;
  final ValueChanged<DateTime> onDateSelected;

  /// Gap between the bar and its day cells on each side.
  final double inset;
  final bool hidden;
  final bool preview;
  final bool previewVisible;

  @override
  Widget build(BuildContext context) {
    final color = Color(event.colorValue);
    final backgroundColor = calendarEventBackgroundColor(
      context,
      color,
      completed: event.completed,
      categoryAlpha: event.holiday ? 0.12 : 0.15,
    );
    final showStartTime =
        showTime &&
        !event.allDay &&
        event.startAt.year == segmentStart.year &&
        event.startAt.month == segmentStart.month &&
        event.startAt.day == segmentStart.day;
    final prefix = event.showDday && !compact
        ? '${calendarDdayLabel(event.startAt, CalendarClock.todayOf(context))}  '
        : '';
    final suffix = showStartTime
        ? '  ${calendarTimeLabel(event.startAt, locale: Localizations.localeOf(context).toLanguageTag(), use24HourTime: use24HourTime)}'
        : '';
    final title = context.l10n.eventTitle(event.title, holiday: event.holiday);

    final line = calendarUsesLineGrid(context);
    final startsHere = !_shownOnDay(event, calendarDayAfter(segmentStart, -1));
    final endsHere = !_shownOnDay(event, calendarDayAfter(segmentEnd, 1));
    final lasting =
        !startsHere ||
        !endsHere ||
        calendarDayDifference(segmentEnd, segmentStart) > 0;
    final twoPane =
        DailyDesignTokens.of(context)?.design == DailyDesign.twoPane;
    final flag = twoPane && !lasting
        ? _MarkedEventTitle(
            title: '$prefix$title$suffix',
            color: color,
            completed: event.completed,
            compact: compact || dense,
          )
        : lasting && calendarDrawsLastingLines(context)
        ? LastingEventLine(
            title: '$prefix$title$suffix',
            color: color,
            completed: event.completed,
            startsHere: startsHere,
            endsHere: endsHere,
            compact: compact,
          )
        : DecoratedBox(
            decoration: BoxDecoration(
              color: backgroundColor,
              // A bar is cut straight where it goes on in another week.
              borderRadius: line && lasting
                  ? BorderRadius.horizontal(
                      left: Radius.circular(startsHere ? 8 : 0),
                      right: Radius.circular(endsHere ? 8 : 0),
                    )
                  : BorderRadius.circular(line && !compact ? 6 : 5),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: dense
                    ? 2
                    : compact
                    ? 3
                    : 7,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '$prefix$title$suffix',
                      textAlign: centerTitle
                          ? TextAlign.center
                          : TextAlign.start,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: calendarEventCompletionStyle(
                        context,
                        TextStyle(
                          fontSize: line
                              ? (compact || dense ? 11 : 13)
                              : dense
                              ? 10
                              : compact
                              ? 10.5
                              : 11,
                          height: dense
                              ? 1.0
                              : line
                              ? 1.2
                              : null,
                          letterSpacing: line ? -0.5 : null,
                          fontWeight: line ? FontWeight.w600 : FontWeight.w700,
                          color: color,
                        ),
                        completed: event.completed,
                        eventColor: color,
                        backgroundColor: backgroundColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final tappableFlag = EventCompletionAction(
          event: event,
          builder: (onDoubleTap) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTap: onDoubleTap,
            onTapUp: (details) => onDateSelected(
              _dateAt(details.localPosition.dx, constraints.maxWidth),
            ),
            child: flag,
          ),
        );
        if (!draggable) {
          return IgnorePointer(
            ignoring: preview || hidden,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: hidden || (preview && !previewVisible) ? 0 : 1,
              child: tappableFlag,
            ),
          );
        }
        return IgnorePointer(
          ignoring: hidden,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 120),
            opacity: hidden ? 0 : 1,
            child: CalendarEventDraggable(
              key: ValueKey(
                'calendar-month-event-drag-${event.occurrenceId ?? event.id}',
              ),
              event: event,
              grabbedDateAt: (dx) => _dateAt(dx, constraints.maxWidth),
              onDragStateChanged: onDragStateChanged,
              onDragInteractionStateChanged: onDragInteractionStateChanged,
              child: tappableFlag,
            ),
          ),
        );
      },
    );
  }

  DateTime _dateAt(double dx, double width) {
    final dayCount = calendarDayDifference(segmentEnd, segmentStart) + 1;
    if (dayCount <= 1 || width <= 0) {
      return segmentStart;
    }
    // Measured on the day cells, which are also the drop targets.
    final dayWidth = (width + inset * 2) / dayCount;
    final dayIndex = ((dx + inset) / dayWidth).floor().clamp(0, dayCount - 1);
    return calendarDayAfter(segmentStart, dayIndex);
  }
}

/// One cell's bottom line: +N on the left and the weather on the right, each
/// inset by three spaces of its own text. The insets shrink when both meet.
class _MonthCellFooter extends StatelessWidget {
  const _MonthCellFooter({
    required this.overflowCount,
    required this.overflowHeight,
    required this.weatherDay,
    required this.compact,
  });

  final int overflowCount;
  final double overflowHeight;
  final DateTime? weatherDay;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final line = calendarUsesLineGrid(context);
    final overflowStyle = TextStyle(
      fontSize: line
          ? (compact ? 11 : 12)
          : compact
          ? 9
          : 10,
      height: 1.0,
      fontWeight: FontWeight.w800,
      color: colorScheme.onSurfaceVariant,
    );
    final textScaler = MediaQuery.textScalerOf(context);
    double threeSpaces(TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: '   ', style: style),
        textDirection: Directionality.of(context),
        textScaler: textScaler,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final day = weatherDay;
    return CustomMultiChildLayout(
      delegate: _MonthCellFooterLayout(
        leftInset: overflowCount > 0 ? threeSpaces(overflowStyle) : 0,
        // CalendarWeather(small: true) draws its value at 9 px.
        rightInset: day != null
            ? threeSpaces(const TextStyle(fontSize: 9, height: 1.0))
            : 0,
      ),
      children: [
        if (overflowCount > 0)
          LayoutId(
            id: _MonthCellFooterLayout.overflow,
            child: IgnorePointer(
              child: SizedBox(
                height: overflowHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: line
                        ? null
                        : colorScheme.surfaceContainerHighest.withValues(
                            alpha: 0.92,
                          ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: compact ? 2 : 4),
                    child: Center(
                      widthFactor: 1,
                      child: Text(
                        '+$overflowCount',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: overflowStyle,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (day != null)
          LayoutId(
            id: _MonthCellFooterLayout.weather,
            child: CalendarWeather(date: day, small: true),
          ),
      ],
    );
  }
}

class _MonthCellFooterLayout extends MultiChildLayoutDelegate {
  _MonthCellFooterLayout({required this.leftInset, required this.rightInset});

  static const overflow = 'overflow';
  static const weather = 'weather';
  static const _minimumGap = 2.0;

  final double leftInset;
  final double rightInset;

  @override
  void performLayout(Size size) {
    final hasOverflow = hasChild(overflow);
    final hasWeather = hasChild(weather);
    final overflowSize = hasOverflow
        ? layoutChild(overflow, BoxConstraints.loose(size))
        : Size.zero;
    final gap = hasOverflow && hasWeather ? _minimumGap : 0.0;
    final weatherSize = hasWeather
        ? layoutChild(
            weather,
            BoxConstraints.loose(
              Size(
                math.max(0.0, size.width - overflowSize.width - gap),
                size.height,
              ),
            ),
          )
        : Size.zero;
    final free = size.width - overflowSize.width - weatherSize.width - gap;
    final insets = leftInset + rightInset;
    final scale = insets <= 0 || free >= insets
        ? 1.0
        : math.max(0.0, free) / insets;
    if (hasOverflow) {
      positionChild(
        overflow,
        Offset(leftInset * scale, (size.height - overflowSize.height) / 2),
      );
    }
    if (hasWeather) {
      positionChild(
        weather,
        Offset(
          size.width - rightInset * scale - weatherSize.width,
          (size.height - weatherSize.height) / 2,
        ),
      );
    }
  }

  @override
  bool shouldRelayout(_MonthCellFooterLayout oldDelegate) =>
      leftInset != oldDelegate.leftInset ||
      rightInset != oldDelegate.rightInset;
}

class _MonthFlagMetrics {
  const _MonthFlagMetrics({
    required this.top,
    required this.height,
    required this.gap,
    required this.visibleLanes,
    required this.denseText,
    required this.overflowHeight,
    required this.overflowGap,
    required this.lanesWithoutFooter,
  });

  final double top;
  final double height;
  final double gap;
  final int visibleLanes;
  final bool denseText;
  final double overflowHeight;
  final double overflowGap;

  /// Lanes that fit when a cell leaves its footer line (+N and weather) empty.
  final int lanesWithoutFooter;

  static const _top = 27.0;
  static const _tightHeight = 12.0;
  static const _tightGap = 1.0;
  static const _lineTop = 30.0;
  static const _stackedTop = 43.0;
  static const _lineTightHeight = 14.0;
  static double _overflowHeight(bool compact, bool line) =>
      (compact ? 10 : 12) + (line ? 3 : 0);
  static double _overflowGap(bool compact) => compact ? 1 : 2;

  /// The date, one tight bar and the +N line below each other, with the 2 px
  /// that [_WeekRow] keeps under +N.
  static double minimumRowHeight({required bool compact, bool line = false}) =>
      (line ? _lineTop : _top) +
      (line ? _lineTightHeight : _tightHeight) +
      _tightGap +
      _overflowGap(compact) +
      _overflowHeight(compact, line) +
      2;

  static _MonthFlagMetrics forLayout({
    required bool compact,
    required double rowHeight,
    required int maxFlags,
    required bool reserveOverflow,
    bool line = false,
    bool stackLunar = false,
  }) {
    final top = stackLunar
        ? _stackedTop
        : line
        ? _lineTop
        : _top;
    var bottomReserve = compact ? 3.0 : 10.0;
    final overflowHeight = _overflowHeight(compact, line);
    final overflowGap = _overflowGap(compact);
    final regularHeight = compact
        ? (line ? 17.0 : 13.0)
        : line
        ? 21.0
        : 19.0;
    final regularGap = compact && !line ? 1.0 : 2.0;
    final tightHeight = line ? _lineTightHeight : _tightHeight;
    const tightGap = _tightGap;
    final overflowReserve = reserveOverflow ? overflowHeight + overflowGap : 0;
    final minimumVisibleLanes = math.min(4, maxFlags);
    double usableHeight() =>
        math.max(0.0, rowHeight - top - bottomReserve - overflowReserve);

    var height = regularHeight;
    var gap = regularGap;
    var visibleLanes = _lanesThatFit(
      usableHeight: usableHeight(),
      height: height,
      gap: gap,
      maxFlags: maxFlags,
    );
    var denseText = false;

    if (visibleLanes < minimumVisibleLanes) {
      if (!compact) {
        bottomReserve = 1.0;
      }
      height = tightHeight;
      gap = tightGap;
      visibleLanes = _lanesThatFit(
        usableHeight: usableHeight(),
        height: height,
        gap: gap,
        maxFlags: maxFlags,
      );
      denseText = true;
    }

    final lanes = math.max(1, visibleLanes);
    return _MonthFlagMetrics(
      top: top,
      height: height,
      gap: gap,
      visibleLanes: lanes,
      denseText: denseText,
      overflowHeight: overflowHeight,
      overflowGap: overflowGap,
      lanesWithoutFooter: math.max(
        lanes,
        _lanesThatFit(
          usableHeight: math.max(0.0, rowHeight - top - bottomReserve),
          height: height,
          gap: gap,
          maxFlags: maxFlags,
        ),
      ),
    );
  }

  static int _lanesThatFit({
    required double usableHeight,
    required double height,
    required double gap,
    required int maxFlags,
  }) {
    if (usableHeight <= 0) {
      return 1;
    }
    final lanes = ((usableHeight + gap) / (height + gap)).floor();
    return math.max(1, math.min(maxFlags, lanes));
  }
}

/// An event of one day in the two-pane design: a bar in its color before a
/// title in the text color.
class _MarkedEventTitle extends StatelessWidget {
  const _MarkedEventTitle({
    required this.title,
    required this.color,
    required this.completed,
    required this.compact,
  });

  final String title;
  final Color color;
  final bool completed;
  final bool compact;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const SizedBox(width: 1),
      Container(
        width: 3,
        margin: const EdgeInsets.symmetric(vertical: 2),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      SizedBox(width: compact ? 3 : 5),
      Expanded(
        child: Text(
          title,
          maxLines: 1,
          softWrap: false,
          overflow: compact ? TextOverflow.clip : TextOverflow.ellipsis,
          style: designTitleStyle(context, completed: completed).copyWith(
            fontSize: compact ? 11 : 13,
            height: 1.2,
            letterSpacing: compact ? -0.55 : -0.5,
          ),
        ),
      ),
    ],
  );
}

/// An event of several days in the line design: a dot where it starts, its
/// title, a line through its days and a ring where it ends.
class LastingEventLine extends StatelessWidget {
  const LastingEventLine({
    super.key,
    required this.title,
    required this.color,
    required this.completed,
    required this.startsHere,
    required this.endsHere,
    required this.compact,
  });

  final String title;
  final Color color;
  final bool completed;
  final bool startsHere;
  final bool endsHere;
  final bool compact;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final room = constraints.maxWidth > 70;
      return Padding(
        padding: EdgeInsets.only(
          left: startsHere ? 2 : 3,
          right: endsHere ? 3 : 0,
        ),
        child: Row(
          children: [
            if (startsHere) ...[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              ),
              const SizedBox(width: 3),
            ],
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.max(
                  0,
                  constraints.maxWidth -
                      (startsHere ? 11 : 3) -
                      (room ? 20 : 3),
                ),
              ),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: calendarEventCompletionStyle(
                  context,
                  TextStyle(
                    fontSize: compact ? 11 : 13,
                    height: 1.2,
                    letterSpacing: -0.4,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                  completed: completed,
                  eventColor: color,
                ),
              ),
            ),
            if (room) ...[
              const SizedBox(width: 4),
              Expanded(child: Container(height: 2, color: color)),
              if (endsHere)
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: color, width: 1.5),
                  ),
                ),
            ],
          ],
        ),
      );
    },
  );
}

class _RangeHighlightSegment {
  const _RangeHighlightSegment({required this.startCol, required this.endCol});

  final int startCol;
  final int endCol;
}

typedef _EventSegment = CalendarEventSpan;

bool _shownOnDay(CalendarEvent event, DateTime day) => calendarEventListedOnDay(
  event,
  DateTime(day.year, day.month, day.day),
  DateTime(day.year, day.month, day.day + 1),
);

bool _sameDraggedEvent(CalendarEvent? first, CalendarEvent? second) {
  return first != null &&
      second != null &&
      calendarEventOrderKey(first) == calendarEventOrderKey(second);
}
