import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../core/analytics/product_analytics.dart';
import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/update/update_required_view.dart';
import '../../../core/widgets/smooth_mouse_wheel_scroll_controller.dart';
import '../../ads/day_list_ad.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/domain/event_category.dart';
import '../../events/domain/event_draft.dart';
import '../../events/presentation/event_editor_dialog.dart';
import '../../events/presentation/event_save_failure.dart';
import '../../events/presentation/event_template_actions.dart';
import '../../friends/application/friends_service.dart';
import '../../friends/application/sharing_service.dart';
import '../../friends/presentation/new_event_sharing.dart';
import '../../timetable/presentation/timetable_schedule.dart';
import '../application/calendar_day_events.dart';
import '../widgets/calendar_month_grid.dart';
import '../widgets/page_motion.dart';
import '../widgets/semester_rail.dart';
import 'calendar_drop_handler.dart';
import 'calendar_load_error.dart';
import 'calendar_page_navigation.dart';

class MonthPageView extends ConsumerStatefulWidget {
  const MonthPageView({
    super.key,
    required this.month,
    required this.selectedDate,
    required this.settings,
    required this.searchQuery,
    required this.onMonthDelta,
    required this.onDateSelected,
    required this.externalEventDragActive,
    required this.externalEventDragInteractionActive,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
  });

  final DateTime month;
  final DateTime selectedDate;
  final AppSettings settings;
  final String searchQuery;
  final ValueChanged<int> onMonthDelta;
  final void Function(DateTime date, List<CalendarEvent> events) onDateSelected;
  final bool externalEventDragActive;
  final bool externalEventDragInteractionActive;
  final ValueChanged<bool> onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;

  @override
  ConsumerState<MonthPageView> createState() => _MonthPageViewState();
}

class _MonthPageViewState extends ConsumerState<MonthPageView>
    with SingleTickerProviderStateMixin, CalendarPageNavigation<MonthPageView> {
  static const _initialPage = calendarInitialPage;

  /// Runs while a new view slides in. The months beside the one it opens on are
  /// built after it, one a frame: three months in one frame held up the slide.
  late final AnimationController _opening;
  var _neighborsBuilt = 0;

  SmoothMouseWheelScrollController? _verticalController;
  double? _verticalItemExtent;
  var _verticalViewport = Size.zero;
  Size? _verticalHostSize;
  double? _verticalStableItemExtent;

  /// What the ad above each month takes of its height.
  var _verticalAdHeight = 0.0;
  late final DateTime _anchorMonth;
  var _verticalExtentRevision = 0;
  var _preservingVerticalExtent = false;
  final Map<int, RenderBox> _continuousGridBoxes = {};
  final ValueNotifier<(DateTime?, DateTime?)> _continuousRangeNotifier =
      ValueNotifier((null, null));
  DateTime? _continuousRangeStart;
  DateTime? _continuousRangeEnd;
  bool _continuousMouseRangeActive = false;
  bool _continuousEventDragActive = false;

  @override
  void initState() {
    super.initState();
    _anchorMonth = DateTime(widget.month.year, widget.month.month);
    _opening =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 300),
          )
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed) _buildNextNeighbor();
          })
          ..forward();
  }

  void _buildNextNeighbor() {
    if (!mounted || _neighborsBuilt == 2) return;
    setState(() => _neighborsBuilt++);
    WidgetsBinding.instance.addPostFrameCallback((_) => _buildNextNeighbor());
  }

  /// A scroll shows them right away.
  bool _buildNeighborsForScroll(ScrollStartNotification notification) {
    if (notification.depth != 0 || _neighborsBuilt == 2) return false;
    void build() {
      if (mounted) setState(() => _neighborsBuilt = 2);
    }

    // The page can start a scroll itself while it is being built.
    final binding = WidgetsBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) => build());
    } else {
      build();
    }
    return false;
  }

  bool _waitsForOpening(int page) =>
      page != _initialPage && _neighborsBuilt < (page > _initialPage ? 1 : 2);

  @override
  void didUpdateWidget(covariant MonthPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final activeController =
        widget.settings.monthNavigationMode == MonthNavigationMode.vertical
        ? _verticalController
        : controller;
    if (activeController == null || !activeController.hasClients) {
      return;
    }
    final reportedMonth = _monthForPage(reportedPage);
    final monthChanged = !_sameMonth(oldWidget.month, widget.month);
    // The parent echoing the month this view just reported is not a request.
    final echo = monthChanged && _sameMonth(widget.month, reportedMonth);
    final explicitRequest =
        !echo &&
        (monthChanged ||
            !DateUtils.isSameDay(oldWidget.selectedDate, widget.selectedDate));
    if (!explicitRequest) {
      // Plain rebuilds (e.g. async event loads) compare with the reported
      // month, so they never pull an active scroll back.
      if (!_sameMonth(reportedMonth, widget.month)) {
        _animateToExternalPage(
          reportedPage + _monthDelta(reportedMonth, widget.month),
        );
      }
      return;
    }
    // Explicit navigation (Today, month picker) wins over an in-flight scroll,
    // even when it targets the month that was last reported.
    final currentMonth = _monthForPage(currentPage);
    if (_sameMonth(currentMonth, widget.month) &&
        !activeController.position.isScrollingNotifier.value) {
      _showSelectedVerticalWeek();
      return;
    }
    final targetPage = currentPage + _monthDelta(currentMonth, widget.month);
    _animateToExternalPage(targetPage);
  }

  @override
  void dispose() {
    _opening.dispose();
    _verticalController?.dispose();
    _continuousRangeNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollStartNotification>(
        onNotification: _buildNeighborsForScroll,
        child: _buildMonths(context),
      );

  Widget _buildMonths(BuildContext context) {
    if (widget.settings.monthNavigationMode == MonthNavigationMode.vertical) {
      return Column(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 0),
            child: LayoutBuilder(
              builder: (context, box) => PagePiece(
                child: CalendarWeekdayHeader(
                  weekStartsOnMonday: widget.settings.weekStartsOnMonday,
                  gutter: SemesterScope.gutterOf(context, box.maxWidth),
                ),
              ),
            ),
          ),
          Expanded(
            child: AdBannerSpace(
              builder: (context, adHeight) => LayoutBuilder(
                builder: (context, box) {
                  // A month fills what the bar over the end leaves free.
                  final constraints = box.deflate(
                    EdgeInsets.only(
                      bottom: MediaQuery.paddingOf(context).bottom,
                    ),
                  );
                  _verticalAdHeight = adHeight ?? 0;
                  final itemExtent = _stableVerticalItemExtent(
                    context,
                    constraints,
                  );
                  final verticalController = _verticalControllerFor(
                    itemExtent,
                    constraints.biggest,
                  );
                  return NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification.depth != 0) {
                        return false;
                      }
                      if (notification is ScrollUpdateNotification &&
                          !applyingExternalPage &&
                          !_preservingVerticalExtent) {
                        final index = _pageAtCenter(
                          verticalController,
                          itemExtent,
                        );
                        currentPage = index;
                      } else if (notification is ScrollEndNotification &&
                          !applyingExternalPage &&
                          !_preservingVerticalExtent) {
                        final index = _pageAtCenter(
                          verticalController,
                          itemExtent,
                        );
                        currentPage = index;
                        if (index != reportedPage) {
                          final delta = index - reportedPage;
                          reportedPage = index;
                          widget.onMonthDelta(delta);
                        }
                      }
                      return false;
                    },
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: _handleContinuousPointerDown,
                      onPointerMove: _handleContinuousPointerMove,
                      onPointerUp: _handleContinuousPointerUp,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        supportedDevices: const {
                          PointerDeviceKind.touch,
                          PointerDeviceKind.stylus,
                          PointerDeviceKind.invertedStylus,
                        },
                        onLongPressStart: (details) =>
                            _startContinuousRange(details.globalPosition),
                        onLongPressMoveUpdate: (details) =>
                            _updateContinuousRange(details.globalPosition),
                        onLongPressEnd: (details) {
                          if (_continuousDateAt(details.globalPosition) ==
                              null) {
                            _cancelContinuousRange();
                          } else {
                            _commitContinuousRange();
                          }
                        },
                        onLongPressCancel: _cancelContinuousRange,
                        child: ListView.builder(
                          key: const ValueKey('continuous-month-scroll'),
                          controller: verticalController,
                          itemExtent: itemExtent,
                          physics: const BouncingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                          itemBuilder: (context, index) {
                            if (_waitsForOpening(index)) {
                              return const SizedBox.shrink();
                            }
                            final pageMonth = _monthForPage(index);
                            return Column(
                              key: ValueKey(
                                'continuous-month-${pageMonth.year}-${pageMonth.month}',
                              ),
                              children: [
                                // Not at the end: there the menu would be right below.
                                const PagePiece(child: AdBanner()),
                                PagePiece(
                                  child: _MonthBoundaryLabel(month: pageMonth),
                                ),
                                Expanded(
                                  child:
                                      ValueListenableBuilder<
                                        (DateTime?, DateTime?)
                                      >(
                                        valueListenable:
                                            _continuousRangeNotifier,
                                        builder: (context, range, _) =>
                                            _CalendarMonthPage(
                                              month: pageMonth,
                                              selectedDate: widget.selectedDate,
                                              settings: widget.settings,
                                              searchQuery: widget.searchQuery,
                                              continuous: true,
                                              showWeekdayHeader: false,
                                              onRangeHitTestBoxChanged: (box) {
                                                if (box == null) {
                                                  _continuousGridBoxes.remove(
                                                    index,
                                                  );
                                                } else {
                                                  _continuousGridBoxes[index] =
                                                      box;
                                                }
                                              },
                                              externalRangeStart: range.$1,
                                              externalRangeEnd: range.$2,
                                              enableRangeGestures: false,
                                              onEventDragStateChanged: widget
                                                  .onEventDragStateChanged,
                                              onEventDragInteractionStateChanged:
                                                  _setContinuousEventDragActive,
                                              externalEventDragActive: widget
                                                  .externalEventDragActive,
                                              externalEventDragInteractionActive:
                                                  widget
                                                      .externalEventDragInteractionActive,
                                              onDateSelected:
                                                  widget.onDateSelected,
                                            ),
                                      ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      );
    }
    final pager = buildCalendarPager(
      key: const ValueKey('month-pointer-navigation'),
      pageBuilder: (context, index) => _waitsForOpening(index)
          ? const SizedBox.shrink()
          : _CalendarMonthPage(
              month: _monthForPage(index),
              selectedDate: widget.selectedDate,
              settings: widget.settings,
              searchQuery: widget.searchQuery,
              externalEventDragActive: widget.externalEventDragActive,
              externalEventDragInteractionActive:
                  widget.externalEventDragInteractionActive,
              onEventDragStateChanged: widget.onEventDragStateChanged,
              onEventDragInteractionStateChanged:
                  widget.onEventDragInteractionStateChanged,
              onDateSelected: widget.onDateSelected,
            ),
    );
    return Column(
      children: [
        const PagePiece(child: AdBanner.fixed()),
        Expanded(child: pager),
      ],
    );
  }

  @override
  void reportPageDelta(int delta) => widget.onMonthDelta(delta);

  void _handleContinuousPointerDown(PointerDownEvent event) {
    if (_continuousEventDragActive) {
      return;
    }
    if ((event.kind != PointerDeviceKind.mouse &&
            event.kind != PointerDeviceKind.trackpad) ||
        (event.buttons != 0 && (event.buttons & kPrimaryMouseButton) == 0)) {
      return;
    }
    _continuousMouseRangeActive = false;
    _startContinuousRange(event.position, showImmediately: false);
  }

  void _handleContinuousPointerMove(PointerMoveEvent event) {
    if (_continuousEventDragActive) {
      return;
    }
    final start = _continuousRangeStart;
    if (start == null ||
        (event.kind != PointerDeviceKind.mouse &&
            event.kind != PointerDeviceKind.trackpad)) {
      return;
    }
    final target = _continuousDateAt(event.position);
    if (target == null || isSameCalendarDay(target, start)) {
      return;
    }
    _continuousMouseRangeActive = true;
    _updateContinuousRange(event.position);
  }

  void _handleContinuousPointerUp(PointerUpEvent event) {
    if (_continuousEventDragActive) {
      return;
    }
    if (event.kind != PointerDeviceKind.mouse &&
        event.kind != PointerDeviceKind.trackpad) {
      return;
    }
    if (_continuousMouseRangeActive &&
        _continuousDateAt(event.position) != null) {
      _commitContinuousRange();
    } else {
      _cancelContinuousRange();
    }
    _continuousMouseRangeActive = false;
  }

  void _startContinuousRange(
    Offset globalPosition, {
    bool showImmediately = true,
  }) {
    if (_continuousEventDragActive) {
      return;
    }
    final date = _continuousDateAt(globalPosition);
    if (date == null) {
      _cancelContinuousRange();
      return;
    }
    _continuousRangeStart = date;
    _continuousRangeEnd = showImmediately ? date : null;
    _publishContinuousRange();
  }

  void _updateContinuousRange(Offset globalPosition) {
    if (_continuousEventDragActive) {
      return;
    }
    final start = _continuousRangeStart;
    final end = _continuousRangeEnd;
    final date = _continuousDateAt(globalPosition);
    if (start == null ||
        date == null ||
        (end != null && isSameCalendarDay(date, end))) {
      return;
    }
    _continuousRangeEnd = date;
    _publishContinuousRange();
  }

  void _cancelContinuousRange() {
    if (_continuousRangeStart == null && _continuousRangeEnd == null) {
      return;
    }
    _continuousRangeStart = null;
    _continuousRangeEnd = null;
    _publishContinuousRange();
  }

  void _publishContinuousRange() {
    _continuousRangeNotifier.value = (
      _continuousRangeStart,
      _continuousRangeEnd,
    );
  }

  void _commitContinuousRange() {
    if (_continuousEventDragActive) {
      _cancelContinuousRange();
      return;
    }
    final start = _continuousRangeStart;
    final end = _continuousRangeEnd;
    _cancelContinuousRange();
    if (start == null || end == null || isSameCalendarDay(start, end)) {
      return;
    }
    final normalizedStart = start.isBefore(end) ? start : end;
    final normalizedEnd = start.isBefore(end) ? end : start;
    unawaited(
      _openRangeEventEditor(
        context,
        ref,
        normalizedStart,
        normalizedEnd,
        widget.settings.categories,
        widget.settings.defaultReminderMinutesList,
      ),
    );
  }

  DateTime? _continuousDateAt(Offset globalPosition) {
    for (final entry in _continuousGridBoxes.entries) {
      final renderObject = entry.value;
      if (!renderObject.hasSize || !renderObject.attached) {
        continue;
      }
      final local = renderObject.globalToLocal(globalPosition);
      if (local.dx < 0 ||
          local.dy < 0 ||
          local.dx >= renderObject.size.width ||
          local.dy >= renderObject.size.height) {
        continue;
      }
      final month = _monthForPage(entry.key);
      final first = DateTime(month.year, month.month);
      final leadingDays = widget.settings.weekStartsOnMonday
          ? first.weekday - 1
          : first.weekday % 7;
      final daysInMonth = DateUtils.getDaysInMonth(month.year, month.month);
      final weekCount = ((leadingDays + daysInMonth) / 7).ceil();
      final column = (local.dx / (renderObject.size.width / 7)).floor();
      final row = (local.dy / (renderObject.size.height / weekCount)).floor();
      final date = shiftCalendarDateByDays(
        first,
        row * 7 + column - leadingDays,
      );
      if (date.year != month.year || date.month != month.month) {
        return null;
      }
      return date;
    }
    return null;
  }

  void _setContinuousEventDragActive(bool active) {
    if (_continuousEventDragActive == active) {
      return;
    }
    _continuousEventDragActive = active;
    widget.onEventDragInteractionStateChanged(active);
    if (active) {
      _continuousMouseRangeActive = false;
      _cancelContinuousRange();
    }
  }

  @override
  void handlePointerSignal(PointerSignalEvent event) {
    navigateFromPointerDelta(
      event,
      primaryPointerPageNavigationDelta(context, event),
    );
  }

  void _animateToExternalPage(int targetPage) {
    startExternalPageAnimation(
      targetPage,
      animate:
          widget.settings.monthNavigationMode == MonthNavigationMode.vertical
          ? () => _verticalController!.animateTo(
              _verticalOffsetFor(targetPage),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            )
          : null,
    );
  }

  bool get _verticalMonthIsOversized =>
      (_verticalItemExtent ?? 0) > _verticalViewport.height;

  /// Where [page] is shown: from its top, or from [offset], moved only as far
  /// as the selected week needs when the month is taller than the view.
  double _verticalOffsetFor(int page, {double? offset}) {
    final itemExtent = _verticalItemExtent!;
    final pageTop = page * itemExtent;
    final from = offset ?? pageTop;
    final month = _monthForPage(page);
    final selected = widget.selectedDate;
    if (!_verticalMonthIsOversized || !_sameMonth(month, selected)) return from;
    final leadingDays = widget.settings.weekStartsOnMonday
        ? month.weekday - 1
        : month.weekday % 7;
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final label = _MonthBoundaryLabel.heightOf(context);
    final week = calendarWeekBounds(
      gridHeight: itemExtent - label - _verticalAdHeight,
      week: (leadingDays + selected.day - 1) ~/ 7,
      weekCount: ((leadingDays + days) / 7).ceil(),
    );
    final grid = pageTop + _verticalAdHeight + label;
    final top = grid + week.top;
    final bottom = grid + week.bottom - _verticalViewport.height;
    return math.min(top, math.max(bottom, from));
  }

  void _showSelectedVerticalWeek() {
    final controller = _verticalController;
    if (widget.settings.monthNavigationMode != MonthNavigationMode.vertical ||
        controller == null ||
        !_verticalMonthIsOversized) {
      return;
    }
    final target = _verticalOffsetFor(currentPage, offset: controller.offset);
    if (target == controller.offset) return;
    unawaited(
      controller.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  SmoothMouseWheelScrollController _verticalControllerFor(
    double itemExtent,
    Size viewport,
  ) {
    final current = _verticalController;
    final previousExtent = _verticalItemExtent;
    final wasOversized = _verticalMonthIsOversized;
    _verticalViewport = viewport;
    if (current != null && previousExtent == itemExtent) {
      return current;
    }
    // A zero extent (iOS can lay out before the window has a size) carries no
    // position; dividing by it made the next offset NaN and the month blank.
    final logicalPage =
        current != null &&
            previousExtent != null &&
            previousExtent > 0 &&
            current.hasClients
        ? current.offset / previousExtent
        : currentPage.toDouble();
    _verticalItemExtent = itemExtent;
    // Inside a month taller than the view, an offset is no share of a month
    // that keeps its meaning in another size.
    final offset = current == null || wasOversized || _verticalMonthIsOversized
        ? _verticalOffsetFor(currentPage)
        : logicalPage * itemExtent;
    final replacement = SmoothMouseWheelScrollController(
      initialScrollOffset: offset,
      keepScrollOffset: false,
    );
    final revision = ++_verticalExtentRevision;
    _preservingVerticalExtent = true;
    _verticalController = replacement;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      current?.dispose();
      if (mounted && revision == _verticalExtentRevision) {
        if (replacement.hasClients) {
          replacement.jumpTo(offset);
        }
        _preservingVerticalExtent = false;
      }
    });
    return replacement;
  }

  /// The month in the middle of the view; a month can be taller than it.
  int _pageAtCenter(ScrollController controller, double itemExtent) =>
      ((controller.offset + controller.position.viewportDimension / 2) /
              itemExtent)
          .floor();

  double _stableVerticalItemExtent(
    BuildContext context,
    BoxConstraints constraints,
  ) {
    final hostSize = MediaQuery.sizeOf(context);
    if (_verticalHostSize != hostSize) {
      _verticalHostSize = hostSize;
      _verticalStableItemExtent = constraints.maxHeight;
    } else if (_verticalStableItemExtent == null ||
        constraints.maxHeight > _verticalStableItemExtent!) {
      _verticalStableItemExtent = constraints.maxHeight;
    }
    // iOS can lay out before the window has a size.
    if (_verticalStableItemExtent == 0) return 0;
    return math.max(
      _verticalStableItemExtent!,
      _MonthBoundaryLabel.heightOf(context) +
          _verticalAdHeight +
          calendarMinimumGridHeight(
            compact: calendarMonthGridIsCompact(context, constraints.maxWidth),
          ),
    );
  }

  bool _sameMonth(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month;
  }

  DateTime _monthForPage(int page) {
    return DateTime(
      _anchorMonth.year,
      _anchorMonth.month + page - _initialPage,
    );
  }

  int _monthDelta(DateTime from, DateTime to) {
    return (to.year - from.year) * 12 + to.month - from.month;
  }
}

class _MonthBoundaryLabel extends StatelessWidget {
  const _MonthBoundaryLabel({required this.month});

  final DateTime month;

  static const _padding = EdgeInsets.fromLTRB(16, 8, 12, 10);

  static TextStyle? _style(BuildContext context) =>
      Theme.of(context).textTheme.headlineMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurface,
        fontSize: 34,
        fontWeight: FontWeight.w800,
      );

  static double heightOf(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(
        text: DateFormat.MMMM(
          Localizations.localeOf(context).toLanguageTag(),
        ).format(DateTime(2026)),
        style: DefaultTextStyle.of(context).style.merge(_style(context)),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final height = painter.height;
    painter.dispose();
    return height + _padding.vertical;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: _padding,
      child: Row(
        children: [
          Text(
            DateFormat.MMMM(
              Localizations.localeOf(context).toLanguageTag(),
            ).format(month),
            style: _style(context),
          ),
          const SizedBox(width: 14),
          Expanded(child: Divider(color: colorScheme.outlineVariant)),
        ],
      ),
    );
  }
}

class _CalendarMonthPage extends ConsumerWidget {
  const _CalendarMonthPage({
    required this.month,
    required this.selectedDate,
    required this.settings,
    required this.searchQuery,
    required this.onDateSelected,
    this.continuous = false,
    this.showWeekdayHeader = true,
    this.onRangeHitTestBoxChanged,
    this.externalRangeStart,
    this.externalRangeEnd,
    this.enableRangeGestures = true,
    this.onEventDragStateChanged,
    this.onEventDragInteractionStateChanged,
    this.externalEventDragActive = false,
    this.externalEventDragInteractionActive = false,
  });

  final DateTime month;
  final DateTime selectedDate;
  final AppSettings settings;
  final String searchQuery;
  final void Function(DateTime date, List<CalendarEvent> events) onDateSelected;
  final bool continuous;
  final bool showWeekdayHeader;
  final ValueChanged<RenderBox?>? onRangeHitTestBoxChanged;
  final DateTime? externalRangeStart;
  final DateTime? externalRangeEnd;
  final bool enableRangeGestures;
  final ValueChanged<bool>? onEventDragStateChanged;
  final ValueChanged<bool>? onEventDragInteractionStateChanged;
  final bool externalEventDragActive;
  final bool externalEventDragInteractionActive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eventsAsync = ref.watch(
      eventsInRangeProvider(
        calendarMonthRange(month, settings.weekStartsOnMonday),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : null;
        return eventsAsync.when(
          skipLoadingOnReload: true,
          data: (events) {
            final visibleEvents = filterVisibleCalendarEvents(
              events,
              settings,
              searchQuery,
            );
            final range = calendarMonthRange(
              month,
              settings.weekStartsOnMonday,
            );
            // Day panels add their own lecture-mode rows, so date selection
            // keeps the stored events. Drops get the displayed rows so the
            // drop index matches; saved orders skip projections (#771).
            return LectureModeChanges(
              days: lectureModeChangesShown(settings, searchQuery)
                  ? calendarDaysIn(range)
                  : const [],
              events: visibleEvents,
              builder: (displayEvents) => CalendarMonthGrid(
                availableWidth: availableWidth,
                month: month,
                selectedDate: selectedDate,
                events: displayEvents,
                weekStartsOnMonday: settings.weekStartsOnMonday,
                showLunarDates: settings.showLunarDates,
                holidayBackgroundEnabled:
                    settings.calendarHolidayBackgroundEnabled,
                holidayColorValue: settings.holidayCategory.colorValue,
                centerEventTitles:
                    settings.calendarEventTitleAlignment ==
                    CalendarEventTitleAlignment.center,
                use24HourTime: settings.use24HourTime,
                eventSortPriority: settings.calendarEventSortPriority,
                categoryOrder: settings.categories
                    .map((category) => category.id)
                    .toList(),
                manualEventOrders: settings.calendarManualEventOrders,
                showAdjacentMonthDates:
                    !continuous && settings.showAdjacentMonthDates,
                continuous: continuous,
                showWeekdayHeader: showWeekdayHeader,
                onRangeHitTestBoxChanged: onRangeHitTestBoxChanged,
                externalRangeStart: externalRangeStart,
                externalRangeEnd: externalRangeEnd,
                enableRangeGestures: enableRangeGestures,
                onEventDragStateChanged: onEventDragStateChanged,
                onEventDragInteractionStateChanged:
                    onEventDragInteractionStateChanged,
                externalEventDragActive: externalEventDragActive,
                externalEventDragInteractionActive:
                    externalEventDragInteractionActive,
                onDateSelected: (date) {
                  onDateSelected(
                    date,
                    calendarEventsForDay(visibleEvents, date),
                  );
                },
                onDateRangeSelected: (start, end) => _addEventForRange(
                  context,
                  ref,
                  start,
                  end,
                  settings.categories,
                  settings.defaultReminderMinutesList,
                ),
                onEventDropped: (drag, targetDate, targetIndex) =>
                    handleCalendarEventDrop(
                      context,
                      ref,
                      drag,
                      targetDate,
                      targetIndex,
                      shown: (events: displayEvents, settings: settings),
                    ),
              ),
            );
          },
          error: (error, stackTrace) => CalendarLoadError(
            range: calendarMonthRange(month, settings.weekStartsOnMonday),
          ),
          loading: () => CalendarMonthGrid(
            availableWidth: availableWidth,
            month: month,
            selectedDate: selectedDate,
            events: const [],
            weekStartsOnMonday: settings.weekStartsOnMonday,
            showLunarDates: settings.showLunarDates,
            holidayBackgroundEnabled: settings.calendarHolidayBackgroundEnabled,
            holidayColorValue: settings.holidayCategory.colorValue,
            centerEventTitles:
                settings.calendarEventTitleAlignment ==
                CalendarEventTitleAlignment.center,
            use24HourTime: settings.use24HourTime,
            eventSortPriority: settings.calendarEventSortPriority,
            categoryOrder: settings.categories
                .map((category) => category.id)
                .toList(),
            manualEventOrders: settings.calendarManualEventOrders,
            showAdjacentMonthDates:
                !continuous && settings.showAdjacentMonthDates,
            continuous: continuous,
            showWeekdayHeader: showWeekdayHeader,
            onRangeHitTestBoxChanged: onRangeHitTestBoxChanged,
            externalRangeStart: externalRangeStart,
            externalRangeEnd: externalRangeEnd,
            enableRangeGestures: enableRangeGestures,
            externalEventDragActive: externalEventDragActive,
            externalEventDragInteractionActive:
                externalEventDragInteractionActive,
            onEventDragStateChanged: onEventDragStateChanged,
            onEventDragInteractionStateChanged:
                onEventDragInteractionStateChanged,
            onDateSelected: (date) {
              onDateSelected(date, const <CalendarEvent>[]);
            },
            onDateRangeSelected: (start, end) => _addEventForRange(
              context,
              ref,
              start,
              end,
              settings.categories,
              settings.defaultReminderMinutesList,
            ),
          ),
        );
      },
    );
  }

  Future<void> _addEventForRange(
    BuildContext context,
    WidgetRef ref,
    DateTime start,
    DateTime end,
    List<EventCategory> categories,
    List<int> defaultReminderMinutesList,
  ) => _openRangeEventEditor(
    context,
    ref,
    start,
    end,
    categories,
    defaultReminderMinutesList,
  );
}

Future<void> _openRangeEventEditor(
  BuildContext context,
  WidgetRef ref,
  DateTime start,
  DateTime end,
  List<EventCategory> categories,
  List<int> defaultReminderMinutesList, {
  bool allDay = true,
}) async {
  if (blockedByRequiredUpdate(context, ref)) return;
  // The month page that owns [ref] can be removed while the editor is open.
  final container = ProviderScope.containerOf(context, listen: false);
  final analytics = ref.read(productAnalyticsProvider);
  final stopwatch = Stopwatch()..start();
  unawaited(
    analytics
        .record(
          AnalyticsRecord.eventEditorOpened(
            AnalyticsEditorMode.create,
            trigger: AnalyticsTrigger.manual,
          ),
        )
        .catchError((_) {}),
  );
  final sharing = NewEventSharing.of(
    ref.read(friendsServiceProvider),
    ref.read(sharingServiceProvider),
  );
  final templateOptions = eventTemplateEditorOptions(
    context,
    ref,
    sharing: sharing,
  );
  final notice = EventChangeNotice.of(context);
  // A quick add saves the event itself and closes the editor without a draft.
  var quickAdded = false;
  // Read now: the dialog can rebuild after the page that owns [ref] is gone.
  final frequentPlaces = ref.read(settingsRepositoryProvider).frequentPlaces;
  final loadPlaceEvents = ref
      .read(visibleEventRepositoryProvider)
      .allEventsForSync;
  final alarmService = ref.read(alarmServiceProvider);
  final use24HourTime = ref.read(appSettingsProvider).use24HourTime;
  Future<EventDraft?> openEditor([EventDraft? failed]) => showDialog(
    context: context,
    useSafeArea: false,
    builder: (_) => EventEditorDialog(
      failedDraft: failed,
      sharingField: sharing == null
          ? null
          : (category) =>
                NewEventSharingField(sharing: sharing, category: category),
      showAds: true,
      frequentPlaces: frequentPlaces,
      loadPlaceEvents: loadPlaceEvents,
      templates: templateOptions.templates,
      onQuickAdd: (template, date) async {
        await templateOptions.onQuickAdd(template, date);
        quickAdded = true;
      },
      onSaveTemplate: templateOptions.onSaveTemplate,
      initialDate: start,
      initialEndDate: allDay ? end : null,
      initialAllDay: allDay,
      categories: categories,
      defaultReminderMinutesList: defaultReminderMinutesList,
      alarmService: alarmService,
      use24HourTime: use24HourTime,
    ),
  );
  final draft = await openEditor();
  unawaited(
    analytics
        .record(
          AnalyticsRecord.eventEditorCompleted(
            AnalyticsEditorMode.create,
            outcome: draft == null && !quickAdded
                ? AnalyticsOutcome.canceled
                : AnalyticsOutcome.succeeded,
            durationMs: stopwatch.elapsedMilliseconds,
          ),
        )
        .catchError((_) {}),
  );
  if (draft != null) {
    if (container.read(requiredUpdateVersionProvider).value != null) {
      if (context.mounted) showUpdateRequiredNotice(context, ref);
      return;
    }
    final commandService = container.read(eventCommandServiceProvider);
    // One id for every retry: saving again never adds a second event.
    // Only a failed sharing step, before anything is stored, takes a new one.
    var id = const Uuid().v4();
    await saveEditorDraft(
      draft,
      notice: notice,
      canReopen: () => context.mounted,
      save: (draft) async {
        try {
          await sharing?.save(id, draft.category);
        } on Object {
          id = const Uuid().v4();
          rethrow;
        }
        await commandService.create(draft, id: id);
      },
      reopen: openEditor,
    );
  }
}

/// Opens the editor for a new event on [date].
Future<void> openNewEventEditor(
  BuildContext context,
  WidgetRef ref,
  DateTime date,
  AppSettings settings,
) => _openRangeEventEditor(
  context,
  ref,
  date,
  date,
  settings.categories,
  settings.defaultReminderMinutesList,
  allDay: false,
);

@visibleForTesting
Future<void> debugOpenRangeEventEditor(
  BuildContext context,
  WidgetRef ref,
  DateTime start,
  DateTime end,
  List<EventCategory> categories,
) => _openRangeEventEditor(context, ref, start, end, categories, const []);
