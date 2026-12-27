import 'dart:async';
import '../../../core/update/update_required_view.dart';
import 'dart:math' as math;
import 'dart:ui' as ui show ImageFilter, TextDirection;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:intl/intl.dart';

import '../../../core/time/calendar_clock.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/lms/lms_controller.dart';
import '../../../core/lms/lms_sync_service.dart';
import '../../../core/sync/google_drive_auth_service.dart';
import '../../../core/sync/google_drive_sync_service.dart';
import '../../../core/analytics/product_analytics.dart';
import '../../../core/analytics/startup_milestones.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/calendar/calendar_period_label.dart';
import '../../../core/calendar/event_time_label.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/theme/event_completion_style.dart';
import '../../../core/theme/calendar_date_color.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/event_completion_action.dart';
import '../../events/domain/event_category.dart';
import '../../events/presentation/event_details_panel.dart';
import '../../events/presentation/day_sheet_scroll_physics.dart';
import '../../events/presentation/day_sheet_drag_release.dart';
import '../../settings/presentation/settings_page.dart';
import '../../events/data/recurrence_expander.dart';
import '../widgets/calendar_event_drag_layer.dart';
import '../widgets/calendar_line_bar.dart';
import '../widgets/calendar_week_strip.dart';
import '../widgets/design_two_pane.dart';
import '../widgets/calendar_month_grid.dart';
import '../widgets/calendar_side_bar.dart';
import '../widgets/calendar_top_screen.dart';
import '../widgets/schedule_timeline_view.dart';
import '../widgets/semester_rail.dart';
import '../../imogi/presentation/imogi_page.dart';
import '../../imogi/presentation/imogi_tab_icon.dart';
import '../../timetable/presentation/timetable_page.dart';
import '../../settings/presentation/academic_profile_page.dart';
import '../application/calendar_day_events.dart';
import 'calendar_drop_handler.dart';
import 'calendar_load_error.dart';
import 'calendar_month_view.dart';
import 'calendar_page_navigation.dart';
import 'calendar_quick_view.dart';
import 'calendar_week_day_view.dart';
import 'design_month_picker.dart';
import 'design_agenda_view.dart';
import 'design_search_page.dart';

enum _BottomCenterAction { quickAccess, calendar, timetable, imogi }

enum _BottomNavigationItem { quickAccess, week, month, day, timetable, imogi }

int _calendarContentOrder(bool quickAccessSelected, CalendarViewMode viewMode) {
  if (quickAccessSelected) {
    return 0;
  }
  return switch (viewMode) {
    CalendarViewMode.week => 1,
    CalendarViewMode.month => 2,
    CalendarViewMode.day => 3,
  };
}

class _BottomBarUiState {
  const _BottomBarUiState({
    this.selectedAction,
    this.calendarViewControlSelected = false,
  });

  final _BottomCenterAction? selectedAction;
  final bool calendarViewControlSelected;
}

class MonthCalendarPage extends ConsumerStatefulWidget {
  const MonthCalendarPage({super.key});

  @override
  ConsumerState<MonthCalendarPage> createState() => _MonthCalendarPageState();
}

class _MonthCalendarPageState extends ConsumerState<MonthCalendarPage> {
  static const _daySheetReturnHandleHeight = 32.0;

  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _bottomBarKey = GlobalKey();

  /// The open day sheet's own key; a sheet that is still closing keeps its old
  /// one.
  var _daySheetSurfaceKey = GlobalKey();
  final _calendarDragSurfaceKey = GlobalKey();
  // New for each visit: the page of the last one may still be fading out.
  var _timetableKey = GlobalKey<TimetablePageState>();
  final _eventSidebarSurfaceKey = GlobalKey();
  final _daySheetRevealsCalendar = ValueNotifier(false);
  final _bottomBarUiState = ValueNotifier(const _BottomBarUiState());
  Timer? _searchDebounce;
  StreamSubscription<void>? _widgetLaunchSubscription;
  Timer? _eventDragEdgeTimer;
  // null once resolved means the lookup failed (an empty list is a real answer).
  Future<List<CalendarEvent>?>? _searchResults;
  var _searchOpen = false;
  var _quickAccessSelected = false;
  var _timetableSelected = false;
  var _imogiSelected = false;
  var _showAllDayScheduleEvents = true;
  var _eventDragActive = false;
  var _eventDragVisualActive = false;
  int? _eventDragEdgeDirection;
  PersistentBottomSheetController? _daySheetController;
  var _daySheetOpen = false;
  Rect? _daySheetDragBounds;
  Rect? _daySheetDragReturnBounds;
  var _daySheetRevision = 0;

  @override
  void initState() {
    super.initState();
    _quickAccessSelected =
        ref.read(appSettingsProvider).appStartView == AppStartView.quickView;
    recordFirstCalendarFrame(context, ref);
    // A widget tap opens its day or event (#874). Behind the app lock the
    // page is offstage, so the result shows once the app is unlocked.
    _widgetLaunchSubscription = ref
        .read(calendarWidgetServiceProvider)
        .launchTargetChanges
        .listen((_) => unawaited(_openWidgetLaunchTarget()));
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_openWidgetLaunchTarget()),
    );
    Future.microtask(() {
      if (!mounted) return;
      _recordAnalytics(AnalyticsRecord.screenView(AnalyticsScreen.calendar));
      _recordAnalytics(
        AnalyticsRecord.calendarViewChanged(
          _analyticsCalendarView(ref.read(calendarViewModeProvider)),
          trigger: AnalyticsTrigger.startup,
        ),
      );
    });
  }

  @override
  void dispose() {
    unawaited(_widgetLaunchSubscription?.cancel());
    _searchDebounce?.cancel();
    _eventDragEdgeTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _daySheetRevealsCalendar.dispose();
    _bottomBarUiState.dispose();
    _agendaFold.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final storedSettings = ref.watch(appSettingsProvider);
    final settings = storedSettings;
    final month = ref.watch(visibleMonthProvider);
    final selectedDate = ref.watch(selectedDateProvider);
    final viewMode = ref.watch(calendarViewModeProvider);
    final searchQuery = ref.watch(calendarSearchQueryProvider);
    final range = switch (viewMode) {
      CalendarViewMode.week => calendarWeekRange(
        selectedDate,
        settings.weekStartsOnMonday,
      ),
      CalendarViewMode.month => calendarMonthRange(
        month,
        settings.weekStartsOnMonday,
      ),
      CalendarViewMode.day => calendarDayRange(selectedDate),
    };
    final eventsAsync = ref.watch(eventsInRangeProvider(range));
    final windowSize = MediaQuery.sizeOf(context);
    final platform = Theme.of(context).platform;
    final windowClass = dailyWindowClassFor(windowSize);
    final androidMedium =
        platform == TargetPlatform.android &&
        windowClass == DailyWindowClass.medium;
    final usableSize = dailyCalendarUsableSize(context);
    final desktop = dailyUsesWideCalendar(platform, usableSize);
    // The wide layout of the redesign: navigation at the side of a wide window,
    // and one row of controls above the calendar.
    final wideDesign = desktop && DailyDesignTokens.of(context) != null;
    final sideBarWidth = calendarSideBarWidth(context);
    final sideBar = sideBarWidth > 0;
    // An upright tablet has the day below the calendar.
    final detailsBelow =
        sideBar &&
        !usesDesktopCalendarLayout(platform) &&
        usableSize.height >= 900 &&
        usableSize.height > usableSize.width;
    final showWideDetails =
        usableSize.width - sideBarWidth >= dailyCalendarDetailsMinWidth &&
        (usesDesktopCalendarLayout(platform) ||
            usableSize.height >= dailyCalendarDetailsMinHeight);
    final wide = showWideDetails || detailsBelow;
    final showScheduleDaySidebar =
        ((platform == TargetPlatform.macOS || platform == TargetPlatform.linux)
            ? usableSize.width - sideBarWidth >= dailyCalendarWideMinWidth
            : wide) &&
        viewMode == CalendarViewMode.day &&
        settings.weekDayLayoutMode == WeekDayLayoutMode.schedule;
    final showEventSidebar =
        !_timetableSelected &&
        !_imogiSelected &&
        // The hours of a week need the whole width of a desktop window.
        !(sideBar &&
            !detailsBelow &&
            viewMode == CalendarViewMode.week &&
            settings.weekDayLayoutMode == WeekDayLayoutMode.schedule) &&
        (wide || showScheduleDaySidebar);
    // The month of the scroll design is a list of days itself.
    final agenda =
        DailyDesignTokens.of(context)?.design == DailyDesign.scroll &&
        viewMode == CalendarViewMode.month;
    final showStableEventSidebar =
        !_quickAccessSelected &&
        showEventSidebar &&
        !(agenda && detailsBelow) &&
        !(viewMode == CalendarViewMode.day && !showScheduleDaySidebar);
    if (showStableEventSidebar && _daySheetController != null) {
      // A day sheet opened while narrow would repeat the sidebar's day list.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _dismissDaySheet();
      });
    }

    final redesigned = !desktop && DailyDesignTokens.of(context) != null;
    final twoPaneDesign =
        DailyDesignTokens.of(context)?.design == DailyDesign.twoPane;
    // These lists are the pane themselves.
    final ownPane =
        settings.weekDayLayoutMode == WeekDayLayoutMode.list &&
        (viewMode == CalendarViewMode.day ||
            viewMode == CalendarViewMode.week && usesDesignedDayLists(context));
    // A short window has no room for a list below its calendar.
    final twoPane =
        twoPaneDesign &&
        !showStableEventSidebar &&
        !_quickAccessSelected &&
        !_timetableSelected &&
        !_imogiSelected &&
        !ownPane &&
        windowSize.height >= 560;
    // A view that slides out keeps its pane, so each view has its own keys.
    final paneView = twoPane ? viewMode : null;
    if (paneView != _paneView) {
      _paneView = paneView;
      _twoPaneKey = GlobalKey();
      _dayPaneSurfaceKey = GlobalKey();
    }
    // A short or wide window keeps its height for the calendar.
    final topScreen =
        redesigned &&
            viewMode == CalendarViewMode.month &&
            !_quickAccessSelected &&
            !_timetableSelected &&
            !_imogiSelected &&
            windowSize.width < 600 &&
            windowSize.height >= 700
        ? settings.calendarTopScreen
        : CalendarTopScreen.off;

    final ownTimetable =
        (redesigned || sideBar) &&
        _timetableSelected &&
        timetableAvailable(settings.academicProfile);

    void addToPage() => ownTimetable
        ? _timetableKey.currentState?.addClass()
        : unawaited(openNewEventEditor(context, ref, selectedDate, settings));

    // The redesigned timetable has its own title and buttons.
    final header = _CalendarHeader(
      desktop: desktop,
      topScreen: topScreen,
      fold: agenda ? _agendaFold : null,
      month: month,
      selectedDate: selectedDate,
      viewMode: viewMode,
      monthNavigationMode: settings.monthNavigationMode,
      searchQuery: searchQuery,
      searchOpen: _searchOpen,
      quickAccessSelected: _quickAccessSelected,
      timetableSelected: _timetableSelected,
      imogiSelected: _imogiSelected,
      onSearchPressed: _toggleSearch,
      onTimetablePressed: () =>
          _selectBottomAction(_BottomCenterAction.timetable),
      onImogiPressed: () => _selectBottomAction(_BottomCenterAction.imogi),
      onQuickAccessPressed: () {
        _timetableSelected = false;
        _imogiSelected = false;
        _closeSearch();
        setState(() => _quickAccessSelected = true);
      },
      onCalendarViewSelected: _selectCalendarView,
      onAddPressed: addToPage,
      addLabel: ownTimetable ? '수업 추가' : '일정 추가',
    );
    final details = _MonthDetailsPanel(
      split: detailsBelow,
      range: range,
      eventsAsync: eventsAsync,
      settings: settings,
      searchQuery: searchQuery,
      selectedDate: selectedDate,
      onEventDragStateChanged: _setEventDragVisualActive,
      onEventDragInteractionStateChanged: _setEventDragActive,
      onEventDragGlobalPositionChanged: _handleAdaptiveEventDragPosition,
      dragFeedbackSpecListenable: activeCalendarEventDragFeedbackSpec,
    );
    final page = Scaffold(
      key: _scaffoldKey,
      body: Listener(
        key: const ValueKey('calendar-page-pointer-listener'),
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handlePagePointerDown,
        onPointerMove: _handleEventDragPointerMove,
        onPointerUp: (_) => _finishEventDragPointer(),
        onPointerCancel: (_) => _finishEventDragPointer(),
        child: SafeArea(
          top:
              topScreen == CalendarTopScreen.off || (redesigned && _searchOpen),
          // The day below an upright tablet's calendar fills the bottom inset.
          bottom: desktop && !(detailsBelow && showStableEventSidebar),
          child: Stack(
            children: [
              _WithSideBar(
                sideBar: sideBar
                    ? CalendarSideBar(
                        selected: _imogiSelected
                            ? CalendarLineBarItem.imogi
                            : _timetableSelected
                            ? CalendarLineBarItem.timetable
                            : _quickAccessSelected
                            ? CalendarLineBarItem.quickView
                            : CalendarLineBarItem.month,
                        // The calendar opens in the view it was left in.
                        onSelected: (item) => item == CalendarLineBarItem.month
                            ? _selectCalendarView(viewMode)
                            : _selectLineBarItem(item),
                        onAdd: addToPage,
                        addLabel: ownTimetable ? '수업 추가' : '일정 추가',
                        onSettings: () => openSettingsPage(context),
                        month: month,
                        selectedDate: selectedDate,
                        onMonthDelta: (delta) => _moveVisibleRange(
                          ref,
                          CalendarViewMode.month,
                          month,
                          selectedDate,
                          delta,
                        ),
                        onDateSelected: _openDateFromSideBar,
                      )
                    : null,
                child: Column(
                  children: [
                    if (!ownTimetable && !wideDesign) header,
                    Expanded(
                      child: _WithoutTopInset(
                        child: Flex(
                          direction: detailsBelow
                              ? Axis.vertical
                              : Axis.horizontal,
                          children: [
                            Expanded(
                              key: _calendarDragSurfaceKey,
                              child: _WithHeader(
                                header: wideDesign && !ownTimetable
                                    ? header
                                    : null,
                                child: _OrderedCalendarSwitcher(
                                  order: _imogiSelected
                                      ? (desktop ? -2 : 5)
                                      : _timetableSelected
                                      ? (desktop ? -1 : 4)
                                      : _calendarContentOrder(
                                          _quickAccessSelected,
                                          viewMode,
                                        ),
                                  child: _imogiSelected
                                      ? const ImogiPage(key: ValueKey<int>(-2))
                                      : _timetableSelected
                                      ? UpdateRequiredGate(
                                          key: const ValueKey<int>(-1),
                                          child: AcademicFeatureGate(
                                            child: TimetablePage(
                                              key: _timetableKey,
                                            ),
                                          ),
                                        )
                                      : _AndroidTabletCalendarFrame(
                                          key: ValueKey<int>(
                                            _calendarContentOrder(
                                              _quickAccessSelected,
                                              viewMode,
                                            ),
                                          ),
                                          enabled: androidMedium && !desktop,
                                          child: Column(
                                            children: [
                                              if (_quickAccessSelected)
                                                Expanded(
                                                  child: Stack(
                                                    children: [
                                                      Positioned.fill(
                                                        child: QuickMonthPageView(
                                                          month: month,
                                                          onMonthChanged:
                                                              (
                                                                target,
                                                              ) => _setVisibleMonth(
                                                                ref,
                                                                target,
                                                                ref.read(
                                                                  selectedDateProvider,
                                                                ),
                                                              ),
                                                          pageBuilder:
                                                              (
                                                                context,
                                                                pageMonth,
                                                              ) => CalendarQuickView(
                                                                settings:
                                                                    settings,
                                                                query:
                                                                    searchQuery,
                                                                currentMonth:
                                                                    pageMonth,
                                                              ),
                                                        ),
                                                      ),
                                                      if (_searchOpen &&
                                                          !redesigned)
                                                        // The search button also works
                                                        // in quick view. The panel floats
                                                        // over the page and sizes its
                                                        // results to the space left, so a
                                                        // short window cannot overflow.
                                                        Align(
                                                          alignment: Alignment
                                                              .topCenter,
                                                          child: LayoutBuilder(
                                                            builder:
                                                                (
                                                                  context,
                                                                  box,
                                                                ) => _buildInlineSearchPanel(
                                                                  maxResultsHeight:
                                                                      (box.maxHeight -
                                                                              _inlineSearchChromeHeight)
                                                                          .clamp(
                                                                            0.0,
                                                                            260.0,
                                                                          ),
                                                                ),
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                )
                                              else
                                                Expanded(
                                                  child: _PaintOnlySearchLayout(
                                                    searchOpen:
                                                        _searchOpen &&
                                                        !redesigned,
                                                    searchPanel:
                                                        _buildInlineSearchPanel(),
                                                    child: RepaintBoundary(
                                                      key: const ValueKey(
                                                        'calendar-content-repaint-boundary',
                                                      ),
                                                      child: _withDayPane(
                                                        enabled: twoPane,
                                                        range: range,
                                                        eventsAsync:
                                                            eventsAsync,
                                                        month: month,
                                                        selectedDate:
                                                            selectedDate,
                                                        viewMode: viewMode,
                                                        settings: settings,
                                                        searchQuery:
                                                            searchQuery,
                                                        child: agenda
                                                            ? _agenda(
                                                                topScreen:
                                                                    topScreen,
                                                                besides:
                                                                    sideBar &&
                                                                    !calendarSideBarHasMonth(
                                                                      context,
                                                                    ) &&
                                                                    usableSize.width -
                                                                            sideBarWidth -
                                                                            (showStableEventSidebar
                                                                                ? 360
                                                                                : 0) >=
                                                                        760,
                                                                hasMonth:
                                                                    calendarSideBarHasMonth(
                                                                      context,
                                                                    ),
                                                                sheet:
                                                                    !showStableEventSidebar,
                                                                month: month,
                                                                selectedDate:
                                                                    selectedDate,
                                                                settings:
                                                                    settings,
                                                                searchQuery:
                                                                    searchQuery,
                                                              )
                                                            : _CalendarMainContent(
                                                                month: month,
                                                                selectedDate:
                                                                    selectedDate,
                                                                viewMode:
                                                                    viewMode,
                                                                settings:
                                                                    settings,
                                                                searchQuery:
                                                                    searchQuery,
                                                                showAllDayScheduleEvents:
                                                                    _showAllDayScheduleEvents,
                                                                onShowAllDayScheduleEventsChanged:
                                                                    _setShowAllDayScheduleEvents,
                                                                onMonthDelta:
                                                                    (
                                                                      delta,
                                                                    ) => _moveVisibleRange(
                                                                      ref,
                                                                      viewMode,
                                                                      month,
                                                                      selectedDate,
                                                                      delta,
                                                                    ),
                                                                onDateSelected: (date, events) {
                                                                  ref
                                                                          .read(
                                                                            selectedDateProvider.notifier,
                                                                          )
                                                                          .state =
                                                                      date;
                                                                  // A direct pick, even of the shown date, replaces the remembered day.
                                                                  ref
                                                                      .read(
                                                                        _monthNavigationDayProvider
                                                                            .notifier,
                                                                      )
                                                                      .forget();
                                                                  // Week/day taps can cross a month
                                                                  // boundary; keep the month view on
                                                                  // the selected date's month.
                                                                  if (viewMode !=
                                                                      CalendarViewMode
                                                                          .month) {
                                                                    ref
                                                                        .read(
                                                                          visibleMonthProvider
                                                                              .notifier,
                                                                        )
                                                                        .state = DateTime(
                                                                      date.year,
                                                                      date.month,
                                                                    );
                                                                  }
                                                                  if (twoPane) {
                                                                    _twoPaneKey
                                                                        .currentState
                                                                        ?.openList();
                                                                    return;
                                                                  }
                                                                  if (viewMode !=
                                                                          CalendarViewMode
                                                                              .day &&
                                                                      !showStableEventSidebar) {
                                                                    _showDaySheet(
                                                                      context,
                                                                      date,
                                                                      calendarEventsForDay(
                                                                        events,
                                                                        date,
                                                                      ),
                                                                    );
                                                                  }
                                                                },
                                                                externalEventDragActive:
                                                                    _eventDragVisualActive,
                                                                externalEventDragInteractionActive:
                                                                    _eventDragActive,
                                                                onEventDragStateChanged:
                                                                    _setEventDragVisualActive,
                                                                onEventDragInteractionStateChanged:
                                                                    _setEventDragActive,
                                                              ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                ),
                              ),
                            ),
                            if (detailsBelow && showStableEventSidebar)
                              SizedBox(
                                key: _eventSidebarSurfaceKey,
                                height:
                                    usableSize.height * 0.27 +
                                    MediaQuery.paddingOf(context).bottom,
                                child: ColoredBox(
                                  color: DailyDesignTokens.of(context)!.group,
                                  child: SafeArea(
                                    top: false,
                                    left: false,
                                    right: false,
                                    child: details,
                                  ),
                                ),
                              ),
                            if (!detailsBelow)
                              _AnimatedCalendarSidebar(
                                key: const ValueKey(
                                  'calendar-event-sidebar-transition',
                                ),
                                visible: showStableEventSidebar,
                                availableWidth: usableSize.width,
                                surfaceKey: _eventSidebarSurfaceKey,
                                child: KeyedSubtree(
                                  key: const ValueKey('calendar-event-sidebar'),
                                  child: Container(
                                    width: 360,
                                    decoration: BoxDecoration(
                                      color: twoPaneDesign
                                          ? DailyDesignTokens.of(context)!.group
                                          : Theme.of(
                                              context,
                                            ).colorScheme.surface,
                                      border: Border(
                                        left: BorderSide(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.outlineVariant,
                                        ),
                                      ),
                                    ),
                                    child: details,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (!desktop)
                      ValueListenableBuilder<_BottomBarUiState>(
                        valueListenable: _bottomBarUiState,
                        builder: (context, bottomState, _) {
                          if (redesigned) {
                            final onCalendar =
                                !_quickAccessSelected &&
                                !_timetableSelected &&
                                !_imogiSelected;
                            // The day pane goes on behind the bar and has its
                            // own add button.
                            final behind = twoPane || twoPaneDesign && ownPane;
                            return ColoredBox(
                              color: onCalendar && behind
                                  ? DailyDesignTokens.of(context)!.group
                                  : Colors.transparent,
                              child: CalendarLineBar(
                                key: _bottomBarKey,
                                selected: _imogiSelected
                                    ? CalendarLineBarItem.imogi
                                    : _timetableSelected
                                    ? CalendarLineBarItem.timetable
                                    : _quickAccessSelected
                                    ? CalendarLineBarItem.quickView
                                    : switch (viewMode) {
                                        CalendarViewMode.month =>
                                          CalendarLineBarItem.month,
                                        CalendarViewMode.week =>
                                          CalendarLineBarItem.week,
                                        CalendarViewMode.day =>
                                          CalendarLineBarItem.day,
                                      },
                                onSelected: _selectLineBarItem,
                                addLabel: ownTimetable ? '수업 추가' : '일정 추가',
                                onAdd:
                                    onCalendar && behind ||
                                        !ownTimetable &&
                                            (_timetableSelected ||
                                                _imogiSelected)
                                    ? null
                                    : addToPage,
                              ),
                            );
                          }
                          return _CalendarBottomBar(
                            key: _bottomBarKey,
                            viewMode: viewMode,
                            calendarActive:
                                !_quickAccessSelected &&
                                !_timetableSelected &&
                                !_imogiSelected,
                            activeAction: _imogiSelected
                                ? _BottomCenterAction.imogi
                                : _timetableSelected
                                ? _BottomCenterAction.timetable
                                : _quickAccessSelected
                                ? _BottomCenterAction.quickAccess
                                : _BottomCenterAction.calendar,
                            selectedAction: bottomState.selectedAction,
                            calendarViewControlSelected:
                                bottomState.calendarViewControlSelected,
                            onCalendarViewInteractionStarted:
                                _markCalendarViewControlSelected,
                            onCalendarViewSelected: (mode) {
                              _selectCalendarView(mode, fromBottomBar: true);
                              _markCalendarViewControlSelected();
                            },
                            onCenterActionSelected: _selectBottomAction,
                          );
                        },
                      ),
                  ],
                ),
              ),
              if (redesigned && _searchOpen)
                Positioned.fill(
                  child: DesignSearchPage(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    results: _searchResults,
                    onChanged: _handleSearchChanged,
                    onSubmitted: _runSearch,
                    onClose: _closeSearch,
                    onEventSelected: _selectSearchResult,
                  ),
                ),
              if (_daySheetOpen && !_eventDragActive)
                Positioned.fill(
                  child: GestureDetector(
                    key: const ValueKey('day-sheet-outside-dismiss'),
                    behavior: HitTestBehavior.opaque,
                    onTap: _dismissDaySheet,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    // The search panel is state, not a route: without this the system back
    // button pops the root route and leaves the app (#965).
    return PopScope(
      canPop: !_searchOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeSearch();
      },
      child: SemesterScope(child: page),
    );
  }

  final _agendaFold = ValueNotifier<double>(0);

  Widget _agenda({
    required CalendarTopScreen topScreen,
    required bool besides,
    required bool hasMonth,
    required bool sheet,
    required DateTime month,
    required DateTime selectedDate,
    required AppSettings settings,
    required String searchQuery,
  }) => DesignAgendaView(
    month: month,
    selectedDate: selectedDate,
    settings: settings,
    searchQuery: searchQuery,
    calendar: hasMonth
        ? AgendaCalendar.none
        : besides
        ? AgendaCalendar.beside
        : AgendaCalendar.above,
    fold: _agendaFold,
    headerFoldExtent: topScreen == CalendarTopScreen.off ? 0 : 100,
    todayLimit: topScreen == CalendarTopScreen.off ? 3 : 2,
    swipeWeeks: (week) => _DaySheetSwipeNavigator(
      enabled: () => !_eventDragActive,
      onDayDelta: (delta) => _openDateFromSideBar(
        shiftCalendarDateByDays(ref.read(selectedDateProvider), delta * 7),
      ),
      child: week,
    ),
    onMonthChanged: (target) =>
        _setVisibleMonth(ref, target, ref.read(selectedDateProvider)),
    onDatePicked: _openDateFromSideBar,
    onDateShown: _openDateFromSideBar,
    onDayOpened: (date, events) {
      _openDateFromSideBar(date);
      if (sheet) _showDaySheet(context, date, events);
    },
    externalEventDragActive: _eventDragVisualActive,
    onEventDragStateChanged: _setEventDragVisualActive,
    onEventDragInteractionStateChanged: _setEventDragActive,
  );

  CalendarViewMode? _paneView;
  var _twoPaneKey = GlobalKey<DesignTwoPaneState>();
  var _dayPaneSurfaceKey = GlobalKey();

  /// Adds the day list that stays below the calendar of the two-pane design.
  Widget _withDayPane({
    required bool enabled,
    required CalendarRange range,
    required AsyncValue<List<CalendarEvent>> eventsAsync,
    required DateTime month,
    required DateTime selectedDate,
    required CalendarViewMode viewMode,
    required AppSettings settings,
    required String searchQuery,
    required Widget child,
  }) {
    if (!enabled) return child;
    Future<void> dropped(
      CalendarEventDragPayload drag,
      DateTime date,
      int index,
    ) => handleCalendarEventDrop(context, ref, drag, date, index);
    Widget compact({required bool week, DateTime? of}) => CalendarCompactMonth(
      month: of ?? month,
      selectedDate: selectedDate,
      settings: settings,
      searchQuery: searchQuery,
      onlySelectedWeek: week,
      onDateSelected: _openDateFromSideBar,
      onEventDropped: dropped,
    );
    final surfaceKey = _dayPaneSurfaceKey;
    return DesignTwoPane(
      key: _twoPaneKey,
      calendar: child,
      compact: viewMode == CalendarViewMode.month
          ? QuickMonthPageView(
              month: month,
              onMonthChanged: (target) =>
                  _setVisibleMonth(ref, target, ref.read(selectedDateProvider)),
              pageBuilder: (_, target) => compact(week: false, of: target),
            )
          : null,
      compactHeight: CalendarCompactMonth.monthHeight,
      strip: _DaySheetSwipeNavigator(
        enabled: () => !_eventDragActive,
        onDayDelta: (delta) => _openDateFromSideBar(
          shiftCalendarDateByDays(ref.read(selectedDateProvider), delta * 7),
        ),
        child: compact(week: true),
      ),
      stripHeight: CalendarCompactMonth.weekHeight,
      panelBuilder: (context, controller, onHandleTap) => KeyedSubtree(
        key: surfaceKey,
        child: eventsAsync.hasError && !eventsAsync.hasValue
            ? ListView(
                controller: controller,
                padding: const EdgeInsets.all(16),
                children: [CalendarLoadError(range: range)],
              )
            : _DaySheetSwipeNavigator(
                enabled: () => !_eventDragActive,
                onDayDelta: (delta) => _openDateFromSideBar(
                  shiftCalendarDateByDays(
                    ref.read(selectedDateProvider),
                    delta,
                  ),
                ),
                child: EventDetailsPanel(
                  date: selectedDate,
                  events: calendarEventsForDay(
                    filterVisibleCalendarEvents(
                      eventsAsync.value ?? const [],
                      settings,
                      searchQuery,
                    ),
                    selectedDate,
                  ),
                  scrollController: controller,
                  scrollPhysics: const AlwaysScrollableScrollPhysics(
                    parent: ClampingScrollPhysics(),
                  ),
                  onHandleTap: onHandleTap,
                  prefetchAdjacentDays: true,
                  onEventDropped: dropped,
                  onEventDragStateChanged: _setEventDragVisualActive,
                  onEventDragInteractionStateChanged: _setEventDragActive,
                  onEventDragGlobalPositionChanged:
                      _handleAdaptiveEventDragPosition,
                  dragFeedbackSpecListenable:
                      activeCalendarEventDragFeedbackSpec,
                  dragOrigin: CalendarEventDragOrigin.sidebar,
                ),
              ),
      ),
    );
  }

  /// Height the search field, its padding and a loading/empty row need.
  static const _inlineSearchChromeHeight = 110.0;

  _InlineSearchPanel _buildInlineSearchPanel({double maxResultsHeight = 260}) =>
      _InlineSearchPanel(
        maxResultsHeight: maxResultsHeight,
        controller: _searchController,
        focusNode: _searchFocusNode,
        results: _searchResults,
        onChanged: _handleSearchChanged,
        onSubmitted: _runSearch,
        onClose: _closeSearch,
        onEventSelected: _selectSearchResult,
      );

  void _toggleSearch() {
    final opening = !_searchOpen;
    setState(() {
      _searchOpen = opening;
    });
    if (_searchOpen) {
      _recordAnalytics(
        AnalyticsRecord.featureUsed(
          AnalyticsFeature.search,
          outcome: AnalyticsOutcome.succeeded,
        ),
      );
      _recordAnalytics(AnalyticsRecord.screenView(AnalyticsScreen.search));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _searchFocusNode.requestFocus();
        }
      });
    }
  }

  void _setShowAllDayScheduleEvents(bool value) {
    if (_showAllDayScheduleEvents == value) return;
    setState(() => _showAllDayScheduleEvents = value);
  }

  void _setEventDragActive(bool value) {
    if (!mounted) return;
    if (!value) {
      _cancelEventDragEdgeNavigation();
      _daySheetRevealsCalendar.value = false;
      _daySheetDragBounds = null;
      _daySheetDragReturnBounds = null;
      activeCalendarEventDragFeedbackSpec.value =
          const CalendarEventDragFeedbackSpec.source();
    } else if (!_eventDragActive && _daySheetOpen) {
      final bounds = _daySheetBounds;
      final panel = _daySheetSurfaceKey.currentContext?.findRenderObject();
      if (bounds != null && panel is RenderBox && panel.hasSize) {
        _daySheetDragBounds = bounds;
        // Keep a visible return handle when the event list reveals the calendar.
        _daySheetDragReturnBounds = Rect.fromLTRB(
          bounds.left,
          bounds.bottom -
              (bounds.height - panel.size.height) -
              _daySheetReturnHandleHeight,
          bounds.right,
          bounds.bottom,
        );
      }
    }
    if (_eventDragActive == value) return;
    setState(() => _eventDragActive = value);
  }

  void _setEventDragVisualActive(bool value) {
    if (!mounted) return;
    // A slow save can end while the next event is being dragged.
    if (!value && activeCalendarEventDrag.value == null) {
      activeCalendarEventDragFeedbackSpec.value =
          const CalendarEventDragFeedbackSpec.source();
    }
    if (_eventDragVisualActive == value) return;
    setState(() => _eventDragVisualActive = value);
  }

  void _handleEventDragPointerMove(PointerMoveEvent event) {
    _handleAdaptiveEventDragPosition(event.position);
  }

  void _handleEventDragGlobalPosition(Offset globalPosition) {
    if (!_eventDragActive) {
      return;
    }
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return;
    }
    final position = renderObject.globalToLocal(globalPosition);
    // The event sidebar covers the page's right edge, so the calendar's own
    // edges turn the period.
    final surface = _calendarDragSurfaceKey.currentContext?.findRenderObject();
    final calendar = surface is RenderBox && surface.hasSize
        ? surface.localToGlobal(Offset.zero, ancestor: renderObject) &
              surface.size
        : Offset.zero & renderObject.size;
    final viewMode = ref.read(calendarViewModeProvider);
    final settings = ref.read(appSettingsProvider);
    final vertical =
        viewMode == CalendarViewMode.month &&
        settings.monthNavigationMode == MonthNavigationMode.vertical;
    final threshold = usesDesktopCalendarLayout(Theme.of(context).platform)
        ? 64.0
        : 52.0;
    final direction = vertical
        ? position.dy <= threshold
              ? -1
              : position.dy >= renderObject.size.height - threshold
              ? 1
              : null
        : position.dx <= calendar.left + threshold
        ? -1
        : position.dx >= calendar.right - threshold
        ? 1
        : null;
    _setEventDragEdgeDirection(direction);
  }

  void _handleDaySheetEventDragPosition(Offset globalPosition) {
    _handleAdaptiveEventDragPosition(globalPosition);
    if (_eventDragActive &&
        _daySheetDragBounds != null &&
        activeCalendarEventDragFeedbackSpec.value.style ==
            CalendarEventDragFeedbackStyle.month) {
      _daySheetRevealsCalendar.value = true;
    }
  }

  Rect? get _daySheetBounds {
    if (!_daySheetOpen) return null;
    final sheetContext = _daySheetSurfaceKey.currentContext;
    // Include the drag handle and safe area, not just the event list.
    final renderObject = sheetContext
        ?.findAncestorStateOfType<State<BottomSheet>>()
        ?.context
        .findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    return renderObject.localToGlobal(Offset.zero) & renderObject.size;
  }

  bool _isInsideDaySheet(Offset globalPosition) {
    if (!_daySheetOpen) return false;
    // Use the destination bounds during the animation to avoid re-opening the
    // sheet when crossing a date that its disappearing body used to cover.
    final bounds = _daySheetRevealsCalendar.value
        ? _daySheetDragReturnBounds
        : _daySheetDragBounds ?? _daySheetBounds;
    return bounds?.contains(globalPosition) ?? false;
  }

  void _handleAdaptiveEventDragPosition(Offset globalPosition) {
    if (!_eventDragActive) {
      return;
    }
    // The sheet overlays the calendar, so its visible bounds take precedence.
    if (_isInsideDaySheet(globalPosition)) {
      _cancelEventDragEdgeNavigation();
      _daySheetRevealsCalendar.value = false;
      _setActiveDragFeedbackSpec(const CalendarEventDragFeedbackSpec.source());
      return;
    }

    final sidebarRenderObject =
        (_dayPaneSurfaceKey.currentContext ??
                _eventSidebarSurfaceKey.currentContext)
            ?.findRenderObject();
    if (sidebarRenderObject is RenderBox && sidebarRenderObject.hasSize) {
      final sidebarBounds =
          sidebarRenderObject.localToGlobal(Offset.zero) &
          sidebarRenderObject.size;
      if (sidebarBounds.contains(globalPosition)) {
        // Reordering the list must not turn the calendar beside it.
        _cancelEventDragEdgeNavigation();
        final event = activeCalendarEventDrag.value?.event;
        _setActiveDragFeedbackSpec(
          CalendarEventDragFeedbackSpec.target(
            style: CalendarEventDragFeedbackStyle.sidebar,
            width: math.max(160, sidebarRenderObject.size.width - 32),
            height: 76,
            builder: event == null
                ? null
                : (_) => calendarSidebarDragCard(event),
          ),
        );
        return;
      }
    }
    _handleEventDragGlobalPosition(globalPosition);

    final renderObject = _calendarDragSurfaceKey.currentContext
        ?.findRenderObject();
    var nextSpec = const CalendarEventDragFeedbackSpec.source();
    if (renderObject is RenderBox && renderObject.hasSize) {
      final bounds =
          renderObject.localToGlobal(Offset.zero) & renderObject.size;
      if (bounds.contains(globalPosition)) {
        final viewMode = ref.read(calendarViewModeProvider);
        final settings = ref.read(appSettingsProvider);
        final event = activeCalendarEventDrag.value?.event;
        switch (viewMode) {
          case CalendarViewMode.month:
            final compactMonth = MediaQuery.sizeOf(context).width < 720;
            final horizontalChrome = compactMonth ? 14.0 : 40.0;
            final rail = SemesterScope.gutterOf(
              _calendarDragSurfaceKey.currentContext!,
              renderObject.size.width,
            );
            final cellWidth = math.max(
              1,
              (renderObject.size.width - rail - horizontalChrome) / 7,
            );
            nextSpec = CalendarEventDragFeedbackSpec.target(
              style: CalendarEventDragFeedbackStyle.month,
              width: math.max(24, cellWidth - (compactMonth ? 2 : 10)),
              height: compactMonth ? 13 : 19,
              builder: event == null
                  ? null
                  : (_) => calendarMonthDragCard(
                      event,
                      centerTitle:
                          settings.calendarEventTitleAlignment ==
                          CalendarEventTitleAlignment.center,
                      showTime: !compactMonth,
                      use24HourTime: settings.use24HourTime,
                      compact: compactMonth,
                    ),
            );
            break;
          case CalendarViewMode.week:
            if (settings.weekDayLayoutMode == WeekDayLayoutMode.schedule) {
              nextSpec = _scheduleDragFeedbackSpec(
                renderObject.size,
                dayCount: 7,
                event: event,
              );
            } else {
              nextSpec = CalendarEventDragFeedbackSpec.target(
                style: CalendarEventDragFeedbackStyle.week,
                width: math.max(56, (renderObject.size.width - 24) / 7 - 6),
                height: 32,
                builder: event == null
                    ? null
                    : (_) => WeekEventFlag(
                        event: event,
                        centerTitle:
                            settings.calendarEventTitleAlignment ==
                            CalendarEventTitleAlignment.center,
                        use24HourTime: settings.use24HourTime,
                      ),
              );
            }
            break;
          case CalendarViewMode.day:
            if (settings.weekDayLayoutMode == WeekDayLayoutMode.schedule) {
              nextSpec = _scheduleDragFeedbackSpec(
                renderObject.size,
                dayCount: 1,
                event: event,
              );
            } else {
              nextSpec = CalendarEventDragFeedbackSpec.target(
                style: CalendarEventDragFeedbackStyle.day,
                width: math.max(120, renderObject.size.width - 32),
                height: 64,
                builder: event == null
                    ? null
                    : (_) => calendarSidebarDragCard(event),
              );
            }
            break;
        }
      }
    }
    _setActiveDragFeedbackSpec(nextSpec);
  }

  void _setActiveDragFeedbackSpec(CalendarEventDragFeedbackSpec nextSpec) {
    if (activeCalendarEventDragFeedbackSpec.value != nextSpec) {
      activeCalendarEventDragFeedbackSpec.value = nextSpec;
    }
  }

  CalendarEventDragFeedbackSpec _scheduleDragFeedbackSpec(
    Size surfaceSize, {
    required int dayCount,
    required CalendarEvent? event,
  }) {
    final gutter = dayCount > 1 ? 42.0 : 54.0;
    final dayWidth = math.max(1, (surfaceSize.width - gutter) / dayCount);
    final durationMinutes = event?.allDay == true
        ? 30
        : event?.duration.inMinutes ?? 30;
    return CalendarEventDragFeedbackSpec.target(
      style: CalendarEventDragFeedbackStyle.schedule,
      width: math.max(44, dayWidth - 4),
      height: math.max(24, durationMinutes / 60 * 64 - 2),
      builder: event == null
          ? null
          : (context) => calendarScheduleDragCard(
              context,
              event,
              height: math.max(24, durationMinutes / 60 * 64 - 2),
              use24HourTime: ref.read(appSettingsProvider).use24HourTime,
              centerEventTitles:
                  ref.read(appSettingsProvider).calendarEventTitleAlignment ==
                  CalendarEventTitleAlignment.center,
            ),
    );
  }

  void _dismissDaySheet() {
    _daySheetController?.close();
  }

  void _setEventDragEdgeDirection(int? direction) {
    if (_eventDragEdgeDirection == direction &&
        (_eventDragEdgeTimer?.isActive ?? false)) {
      return;
    }
    _eventDragEdgeTimer?.cancel();
    _eventDragEdgeTimer = null;
    _eventDragEdgeDirection = direction;
    if (direction == null || !_eventDragActive) {
      return;
    }
    _eventDragEdgeTimer = Timer.periodic(
      const Duration(milliseconds: 700),
      (_) => _moveDraggedEventViewport(direction),
    );
  }

  void _moveDraggedEventViewport(int direction) {
    if (!mounted || !_eventDragActive) {
      _cancelEventDragEdgeNavigation();
      return;
    }
    _moveVisibleRange(
      ref,
      ref.read(calendarViewModeProvider),
      ref.read(visibleMonthProvider),
      ref.read(selectedDateProvider),
      direction,
    );
  }

  void _cancelEventDragEdgeNavigation() {
    _eventDragEdgeTimer?.cancel();
    _eventDragEdgeTimer = null;
    _eventDragEdgeDirection = null;
  }

  void _finishEventDragPointer() {
    _cancelEventDragEdgeNavigation();
  }

  void _closeSearch() {
    _searchDebounce?.cancel();
    if (_searchOpen || _searchResults != null) {
      setState(() {
        _searchOpen = false;
        _searchResults = null;
      });
    }
    _searchController.clear();
    _searchFocusNode.unfocus();
  }

  void _handleSearchChanged(String value) {
    _searchDebounce?.cancel();
    final query = value.trim();
    if (query.isEmpty) {
      setState(() => _searchResults = null);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 260), () {
      _runSearch();
    });
  }

  void _runSearch() {
    final query = _searchController.text.trim();
    setState(() {
      _searchResults = query.isEmpty
          ? null
          : ref
                .read(visibleEventRepositoryProvider)
                .search(query)
                .then<List<CalendarEvent>?>(
                  (events) => _searchResultsByDate(
                    events.where(
                      ref.read(lmsControllerProvider).isEventVisible,
                    ),
                  ),
                  // Handled here so a failure is shown instead of reported as an
                  // unhandled error; the panel offers a retry.
                  onError: (Object _) => null,
                );
    });
  }

  /// A series is listed, sorted and opened at its next occurrence.
  List<CalendarEvent> _searchResultsByDate(Iterable<CalendarEvent> events) {
    final expander = RecurrenceExpander();
    final now = DateTime.now();
    return [for (final event in events) expander.atNextOccurrence(event, now)]
      ..sort((a, b) => b.startAt.compareTo(a.startAt));
  }

  void _selectSearchResult(CalendarEvent event) {
    ref.read(visibleMonthProvider.notifier).state = DateTime(
      event.startAt.year,
      event.startAt.month,
    );
    ref.read(selectedDateProvider.notifier).state = DateTime(
      event.startAt.year,
      event.startAt.month,
      event.startAt.day,
    );
    _closeSearch();
    // A result picked in quick view is shown on the calendar.
    if (_quickAccessSelected) setState(() => _quickAccessSelected = false);
  }

  void _selectCalendarView(
    CalendarViewMode viewMode, {
    bool fromBottomBar = false,
  }) {
    if (_timetableSelected || _imogiSelected) {
      setState(() => _timetableSelected = _imogiSelected = false);
    }
    ref.read(calendarViewModeProvider.notifier).state = viewMode;
    _recordAnalytics(
      AnalyticsRecord.calendarViewChanged(
        _analyticsCalendarView(viewMode),
        trigger: AnalyticsTrigger.manual,
      ),
    );
    if (_quickAccessSelected) {
      setState(() => _quickAccessSelected = false);
    }
    if (!fromBottomBar) {
      _clearBottomAction();
    }
  }

  void _markBottomAction(_BottomCenterAction action) {
    final current = _bottomBarUiState.value;
    if (current.selectedAction == action &&
        !current.calendarViewControlSelected) {
      return;
    }
    _bottomBarUiState.value = _BottomBarUiState(selectedAction: action);
  }

  void _markCalendarViewControlSelected() {
    final current = _bottomBarUiState.value;
    if (current.calendarViewControlSelected && current.selectedAction == null) {
      return;
    }
    _bottomBarUiState.value = const _BottomBarUiState(
      calendarViewControlSelected: true,
    );
  }

  void _clearBottomAction() {
    final current = _bottomBarUiState.value;
    if (current.selectedAction == null &&
        !current.calendarViewControlSelected) {
      return;
    }
    _bottomBarUiState.value = const _BottomBarUiState();
  }

  void _openDateFromSideBar(DateTime date) {
    if (_timetableSelected || _imogiSelected || _quickAccessSelected) {
      _selectCalendarView(ref.read(calendarViewModeProvider));
    }
    ref.read(selectedDateProvider.notifier).state = date;
    ref.read(visibleMonthProvider.notifier).state = DateTime(
      date.year,
      date.month,
    );
    ref.read(_monthNavigationDayProvider.notifier).forget();
  }

  void _selectLineBarItem(CalendarLineBarItem item) {
    void showView(CalendarViewMode mode) {
      _selectCalendarView(mode, fromBottomBar: true);
      _markCalendarViewControlSelected();
    }

    switch (item) {
      case CalendarLineBarItem.month:
        showView(CalendarViewMode.month);
      case CalendarLineBarItem.week:
        showView(CalendarViewMode.week);
      case CalendarLineBarItem.day:
        showView(CalendarViewMode.day);
      case CalendarLineBarItem.quickView:
        _selectBottomAction(_BottomCenterAction.quickAccess);
      case CalendarLineBarItem.timetable:
        _selectBottomAction(_BottomCenterAction.timetable);
      case CalendarLineBarItem.imogi:
        _selectBottomAction(_BottomCenterAction.imogi);
    }
  }

  void _handlePagePointerDown(PointerDownEvent event) {
    final renderObject = _bottomBarKey.currentContext?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      final localPosition = renderObject.globalToLocal(event.position);
      final bounds = Offset.zero & renderObject.size;
      if (bounds.contains(localPosition)) {
        return;
      }
    }
    _clearBottomAction();
  }

  void _selectBottomAction(_BottomCenterAction action) {
    if (action != _BottomCenterAction.timetable && _timetableSelected) {
      setState(() => _timetableSelected = false);
    }
    if (action != _BottomCenterAction.imogi && _imogiSelected) {
      setState(() => _imogiSelected = false);
    }
    switch (action) {
      case _BottomCenterAction.imogi:
        _closeSearch();
        _dismissDaySheet();
        _markBottomAction(action);
        setState(() {
          _imogiSelected = true;
          _quickAccessSelected = false;
        });
      case _BottomCenterAction.timetable:
        _closeSearch();
        _dismissDaySheet();
        _markBottomAction(action);
        setState(() {
          if (!_timetableSelected) _timetableKey = GlobalKey();
          _timetableSelected = true;
          _quickAccessSelected = false;
        });
      case _BottomCenterAction.quickAccess:
        _markBottomAction(action);
        _closeSearch();
        if (mounted && !_quickAccessSelected) {
          setState(() => _quickAccessSelected = true);
        }
        _recordAnalytics(
          AnalyticsRecord.calendarViewChanged(
            AnalyticsCalendarView.quickView,
            trigger: AnalyticsTrigger.manual,
          ),
        );
        _recordAnalytics(AnalyticsRecord.screenView(AnalyticsScreen.quickView));
      case _BottomCenterAction.calendar:
        _markBottomAction(action);
        if (_quickAccessSelected && mounted) {
          setState(() => _quickAccessSelected = false);
        }
    }
  }

  AnalyticsCalendarView _analyticsCalendarView(CalendarViewMode viewMode) {
    return switch (viewMode) {
      CalendarViewMode.week => AnalyticsCalendarView.week,
      CalendarViewMode.month => AnalyticsCalendarView.month,
      CalendarViewMode.day => AnalyticsCalendarView.day,
    };
  }

  void _recordAnalytics(AnalyticsRecord record) {
    unawaited(
      ref.read(productAnalyticsProvider).record(record).catchError((_) {}),
    );
  }

  Future<void> _openWidgetLaunchTarget() async {
    if (!mounted) return;
    final target = await ref
        .read(calendarWidgetServiceProvider)
        .takeLaunchTarget();
    if (target == null || !mounted) return;
    final eventId = target.eventId;
    final found = eventId == null
        ? null
        : await ref.read(visibleEventRepositoryProvider).findById(eventId);
    if (!mounted) return;
    // findById also returns tombstones; an event deleted or hidden since the
    // widget was drawn opens only its date, like the calendar would show it.
    final stored =
        found == null ||
            found.isDeleted ||
            !ref.read(lmsControllerProvider).isEventVisible(found)
        ? null
        : found;
    final date = target.date ?? stored?.startAt;
    // Details edit and delete the event they are given, so a repeating event
    // must open as the tapped occurrence, never as its first one.
    final event = stored == null || date == null
        ? stored
        : _widgetOccurrence(stored, date);
    // The widget shows the calendar, not the timetable or Imogi tab.
    _selectBottomAction(_BottomCenterAction.calendar);
    // An open day sheet or search keeps its own date and would cover it.
    _closeSearch();
    _dismissDaySheet();
    // So would a page or sheet opened over the calendar (settings, details).
    // Like a back press, but a route that refuses to pop stays open.
    final calendarRoute = ModalRoute.of(context);
    if (calendarRoute != null && !calendarRoute.isCurrent) {
      Navigator.of(context).popUntil(
        (route) =>
            route == calendarRoute ||
            route.popDisposition == RoutePopDisposition.doNotPop,
      );
    }
    if (date != null) {
      ref.read(visibleMonthProvider.notifier).state = DateTime(
        date.year,
        date.month,
      );
      ref.read(selectedDateProvider.notifier).state = DateTime(
        date.year,
        date.month,
        date.day,
      );
    }
    if (event != null && context.mounted) {
      await showQuickEventDetails(context, event);
    }
  }

  /// The occurrence of [event] starting on [date], or null when the series
  /// has none there (deleted or moved since the widget was drawn).
  CalendarEvent? _widgetOccurrence(CalendarEvent event, DateTime date) {
    if (!event.recurrence.isRepeating) return event;
    final day = DateTime(date.year, date.month, date.day);
    final occurrences = RecurrenceExpander().expand(
      event,
      day,
      DateTime(day.year, day.month, day.day + 1),
    );
    for (final occurrence in occurrences) {
      final start = occurrence.startAt;
      if (DateTime(start.year, start.month, start.day) == day) {
        return occurrence;
      }
    }
    return null;
  }

  Future<void> _showDaySheet(
    BuildContext context,
    DateTime date,
    List<CalendarEvent> events,
  ) async {
    final revision = ++_daySheetRevision;
    final previousController = _daySheetController;
    if (previousController != null) {
      if (mounted) {
        setState(() {
          _daySheetController = null;
          _daySheetOpen = false;
        });
      }
      previousController.close();
      await previousController.closed;
    }
    if (!mounted || !context.mounted || revision != _daySheetRevision) {
      return;
    }
    final scaffold = _scaffoldKey.currentState;
    if (scaffold == null) {
      return;
    }
    // The sheet owns its displayed date so swipes can move it without
    // reopening, while drag edge navigation only moves the background range.
    final sheetDate = ValueNotifier(date);
    // The previous sheet stays attached to its own while it animates away.
    final sizeController = DraggableScrollableController();
    final surfaceKey = _daySheetSurfaceKey = GlobalKey();
    final platform = Theme.of(context).platform;
    final dragDismiss =
        platform == TargetPlatform.iOS || platform == TargetPlatform.android;
    final controller = scaffold.showBottomSheet(
      (_) => _DaySheetScope(
        onDispose: () {
          sizeController.dispose();
          sheetDate.dispose();
        },
        child: ValueListenableBuilder<bool>(
          valueListenable: _daySheetRevealsCalendar,
          builder: (context, revealed, child) => IgnorePointer(
            ignoring: revealed,
            child: ClipRect(
              child: TweenAnimationBuilder<double>(
                key: const ValueKey('day-sheet-drag-reveal'),
                tween: Tween(end: revealed ? 0 : 1),
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: child,
                builder: (context, factor, child) => Align(
                  alignment: Alignment.topCenter,
                  heightFactor:
                      factor +
                      (1 - factor) *
                          (_daySheetReturnHandleHeight /
                                  (sizeController.isAttached
                                      ? sizeController.pixels
                                      : _daySheetReturnHandleHeight))
                              .clamp(0.0, 1.0),
                  child: child,
                ),
              ),
            ),
          ),
          child: DaySheetDragDismissListener(
            controller: sizeController,
            smallestStage: 0.4,
            isSuspended: () => !dragDismiss || _eventDragActive,
            child: DraggableScrollableSheet(
              controller: sizeController,
              expand: false,
              initialChildSize: 0.68,
              // Touch platforms close by dragging below the smallest stage.
              minChildSize: dragDismiss ? 0 : 0.4,
              maxChildSize: 0.96,
              snap: true,
              snapSizes: dragDismiss ? const [0.4, 0.68] : const [0.68],
              shouldCloseOnMinExtent: dragDismiss,
              builder: (context, scrollController) => ValueListenableBuilder<DateTime>(
                valueListenable: sheetDate,
                builder: (context, shownDate, _) => _DaySheetSwipeNavigator(
                  enabled: () => !_eventDragActive,
                  onDayDelta: (delta) => _shiftDaySheetDate(sheetDate, delta),
                  child: EventDetailsPanel(
                    key: surfaceKey,
                    date: shownDate,
                    // Opening events belong to the opening date only; other dates
                    // wait for their own live query instead of showing stale items.
                    events: DateUtils.isSameDay(shownDate, date)
                        ? events
                        : const <CalendarEvent>[],
                    prefetchAdjacentDays: true,
                    scrollController: scrollController,
                    scrollPhysics: DaySheetScrollPhysics(
                      isCollapsed: () =>
                          sizeController.isAttached &&
                          sizeController.size <= 0.4001,
                    ),
                    onEventDropped: (drag, targetDate, targetIndex) =>
                        handleCalendarEventDrop(
                          context,
                          ref,
                          drag,
                          targetDate,
                          targetIndex,
                        ),
                    onEventDragStateChanged: _setEventDragVisualActive,
                    onEventDragInteractionStateChanged: _setEventDragActive,
                    onEventDragGlobalPositionChanged:
                        _handleDaySheetEventDragPosition,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      showDragHandle: false,
      backgroundColor: DailyUi.groupedSurface(context),
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: DailyUi.separator(context), width: 0.5),
      ),
      clipBehavior: Clip.antiAlias,
    );
    setState(() {
      _daySheetController = controller;
      _daySheetOpen = true;
      _daySheetRevealsCalendar.value = false;
    });
    await controller.closed;
    if (mounted && identical(_daySheetController, controller)) {
      setState(() {
        _daySheetController = null;
        _daySheetOpen = false;
      });
      _setEventDragActive(false);
    }
  }

  void _shiftDaySheetDate(ValueNotifier<DateTime> sheetDate, int delta) {
    final next = shiftCalendarDateByDays(sheetDate.value, delta);
    sheetDate.value = next;
    ref.read(selectedDateProvider.notifier).state = next;
    ref.read(visibleMonthProvider.notifier).state = DateTime(
      next.year,
      next.month,
    );
  }
}

/// Owns what one day sheet uses until it has animated away, which is later than
/// [PersistentBottomSheetController.closed].
class _DaySheetScope extends StatefulWidget {
  const _DaySheetScope({required this.onDispose, required this.child});

  final VoidCallback onDispose;
  final Widget child;

  @override
  State<_DaySheetScope> createState() => _DaySheetScopeState();
}

class _DaySheetScopeState extends State<_DaySheetScope> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SafeArea(top: false, child: widget.child);
}

/// Moves the day schedule sheet one day per horizontal swipe: left swipe goes
/// to the next day, right swipe to the previous day.
class _DaySheetSwipeNavigator extends StatefulWidget {
  const _DaySheetSwipeNavigator({
    required this.enabled,
    required this.onDayDelta,
    required this.child,
  });

  static const minDistance = 56.0;
  static const minVelocity = 320.0;

  final bool Function() enabled;
  final ValueChanged<int> onDayDelta;
  final Widget child;

  @override
  State<_DaySheetSwipeNavigator> createState() =>
      _DaySheetSwipeNavigatorState();
}

class _DaySheetSwipeNavigatorState extends State<_DaySheetSwipeNavigator>
    with SingleTickerProviderStateMixin {
  // Horizontal content offset in logical pixels: follows the finger, then
  // slides the old day out and the new day in from the opposite edge.
  late final _offset = AnimationController.unbounded(vsync: this);
  var _dx = 0.0;
  var _pending = 0;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  /// Applies a day change whose slide-out was interrupted by a new gesture.
  void _commitPending() {
    final delta = _pending;
    _pending = 0;
    if (delta != 0) widget.onDayDelta(delta);
  }

  Future<void> _go(int delta) async {
    _offset.stop();
    _commitPending();
    final width = context.size?.width ?? 0;
    if (MediaQuery.disableAnimationsOf(context) || width <= 0) {
      _offset.value = 0;
      widget.onDayDelta(delta);
      return;
    }
    // Next day: current content leaves to the left, new day enters from the
    // right; previous day mirrors it.
    _pending = delta;
    try {
      await _offset
          .animateTo(
            -delta * width,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeInCubic,
          )
          .orCancel;
    } on TickerCanceled {
      return;
    }
    _commitPending();
    _offset.value = delta * width;
    try {
      await _offset
          .animateTo(
            0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          )
          .orCancel;
    } on TickerCanceled {
      // A new drag took over the remaining slide-in.
    }
  }

  void _settle() {
    // A canceled gesture during the slide-out (e.g. a vertical scroll won the
    // arena) must not cancel the requested day change; let it finish.
    if (_pending != 0) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _offset.value = 0;
      return;
    }
    _offset.animateTo(
      0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  void _start(DragStartDetails _) {
    _dx = 0;
    _offset.stop();
    if (_pending != 0) {
      _commitPending();
      _offset.value = 0;
    }
  }

  void _update(DragUpdateDetails details) {
    final delta = details.primaryDelta ?? 0;
    _dx += delta;
    if (widget.enabled() && !MediaQuery.disableAnimationsOf(context)) {
      _offset.value += delta;
    }
  }

  void _end(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final dx = _dx;
    _dx = 0;
    if (!widget.enabled()) {
      _settle();
      return;
    }
    final direction = velocity.abs() >= _DaySheetSwipeNavigator.minVelocity
        ? velocity.sign
        : dx.abs() >= _DaySheetSwipeNavigator.minDistance
        ? dx.sign
        : 0.0;
    if (direction != 0) {
      _go(direction < 0 ? 1 : -1);
    } else {
      _settle();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      customSemanticsActions: {
        CustomSemanticsAction(label: context.tr('이전 날')): () => _go(-1),
        CustomSemanticsAction(label: context.tr('다음 날')): () => _go(1),
      },
      child: GestureDetector(
        key: const ValueKey('day-sheet-swipe-navigator'),
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _start,
        onHorizontalDragUpdate: _update,
        onHorizontalDragEnd: _end,
        onHorizontalDragCancel: () {
          _dx = 0;
          _settle();
        },
        child: AnimatedBuilder(
          animation: _offset,
          builder: (context, child) => Transform.translate(
            key: const ValueKey('day-sheet-swipe-offset'),
            offset: Offset(_offset.value, 0),
            child: child,
          ),
          // Sliding must not repaint the whole schedule list every frame.
          child: RepaintBoundary(child: widget.child),
        ),
      ),
    );
  }
}

class _OrderedCalendarSwitcher extends StatefulWidget {
  const _OrderedCalendarSwitcher({required this.order, required this.child});

  final int order;
  final Widget child;

  @override
  State<_OrderedCalendarSwitcher> createState() =>
      _OrderedCalendarSwitcherState();
}

class _OrderedCalendarSwitcherState extends State<_OrderedCalendarSwitcher> {
  var _direction = 1;

  @override
  void didUpdateWidget(covariant _OrderedCalendarSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.order != oldWidget.order) {
      _direction = widget.order > oldWidget.order ? 1 : -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentKey = widget.child.key;
    return ClipRect(
      child: AnimatedSwitcher(
        key: const ValueKey('calendar-content-switcher'),
        duration: const Duration(milliseconds: 260),
        reverseDuration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          fit: StackFit.expand,
          children: [...previousChildren, ?currentChild],
        ),
        transitionBuilder: (child, animation) {
          final entering = child.key == currentKey;
          final offset = Offset(
            (entering ? _direction : -_direction).toDouble(),
            0,
          );
          return SlideTransition(
            position: animation.drive(Tween(begin: offset, end: Offset.zero)),
            // Moving the layer must not repaint the complete quick-view or
            // timetable surface at every display tick (120/144 Hz on desktop).
            child: RepaintBoundary(
              key: child.key,
              // Showing or hiding the day sidebar changes the width: only the
              // arriving page takes the new one.
              child: _KeepSizeWhileLeaving(leaving: !entering, child: child),
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// Lays [child] out once more only when it stays: a page sliding away keeps
/// the size it had.
class _KeepSizeWhileLeaving extends SingleChildRenderObjectWidget {
  const _KeepSizeWhileLeaving({required this.leaving, super.child});

  final bool leaving;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderKeepSizeWhileLeaving(leaving);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderKeepSizeWhileLeaving renderObject,
  ) => renderObject.leaving = leaving;
}

class _RenderKeepSizeWhileLeaving extends RenderProxyBox {
  _RenderKeepSizeWhileLeaving(this._leaving);

  BoxConstraints? _kept;

  bool _leaving;
  set leaving(bool value) {
    if (value == _leaving) return;
    _leaving = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    if (!_leaving || _kept == null) _kept = constraints;
    child!.layout(_kept!);
    size = constraints.biggest;
  }
}

class _AndroidTabletCalendarFrame extends StatelessWidget {
  const _AndroidTabletCalendarFrame({
    super.key,
    required this.enabled,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) {
      return child;
    }
    return ColoredBox(
      color: DailyUi.pageBackground(context),
      child: Padding(
        key: const ValueKey('android-tablet-content-frame'),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Center(
          child: ConstrainedBox(
            key: const ValueKey('android-tablet-content-constraint'),
            constraints: const BoxConstraints(maxWidth: 1120),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _WithSideBar extends StatelessWidget {
  const _WithSideBar({required this.sideBar, required this.child});

  final Widget? sideBar;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (sideBar case final bar?)
        SafeArea(top: false, left: false, right: false, child: bar),
      Expanded(child: child),
    ],
  );
}

class _WithHeader extends StatelessWidget {
  const _WithHeader({required this.header, required this.child});

  final Widget? header;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ?header,
      Expanded(child: child),
    ],
  );
}

class _AnimatedCalendarSidebar extends StatefulWidget {
  const _AnimatedCalendarSidebar({
    super.key,
    required this.visible,
    required this.availableWidth,
    required this.surfaceKey,
    required this.child,
  });

  final bool visible;
  final double availableWidth;
  final GlobalKey surfaceKey;
  final Widget child;

  @override
  State<_AnimatedCalendarSidebar> createState() =>
      _AnimatedCalendarSidebarState();
}

class _AnimatedCalendarSidebarState extends State<_AnimatedCalendarSidebar>
    with SingleTickerProviderStateMixin {
  static const _width = 360.0;
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 210),
      value: widget.visible ? 1 : 0,
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
  }

  @override
  void didUpdateWidget(covariant _AnimatedCalendarSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible) return;
    if (widget.visible) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      // The calendar gets its final width at once and the sidebar slides over
      // it: a width that changes at every tick lays out the whole month and
      // every quick view card again each time (#1867).
      builder: (context, constraints) => SizedBox(
        width: widget.visible ? _width : 0,
        height: constraints.maxHeight,
        child: OverflowBox(
          alignment: AlignmentDirectional.centerEnd,
          minWidth: 0,
          maxWidth: _width,
          child: AnimatedBuilder(
            animation: _animation,
            child: widget.child,
            builder: (context, child) {
              // A resize can remove space faster than the exit animation. Keep
              // at least 400 logical pixels for the calendar during that transition.
              final factor = widget.visible
                  ? _animation.value
                  : math.min(
                      _animation.value,
                      ((widget.availableWidth - 400) / _width).clamp(0.0, 1.0),
                    );
              return SizedBox(
                key: widget.surfaceKey,
                width: _width * factor,
                height: constraints.maxHeight,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: AlignmentDirectional.centerEnd,
                    minWidth: _width,
                    maxWidth: _width,
                    minHeight: constraints.maxHeight,
                    maxHeight: constraints.maxHeight,
                    child: Offstage(
                      offstage: !widget.visible && _controller.isDismissed,
                      child: IgnorePointer(
                        ignoring: !widget.visible,
                        child: Opacity(opacity: factor, child: child),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PaintOnlySearchLayout extends StatefulWidget {
  const _PaintOnlySearchLayout({
    required this.searchOpen,
    required this.searchPanel,
    required this.child,
  });

  final bool searchOpen;
  final Widget searchPanel;
  final Widget child;

  @override
  State<_PaintOnlySearchLayout> createState() => _PaintOnlySearchLayoutState();
}

class _PaintOnlySearchLayoutState extends State<_PaintOnlySearchLayout>
    with SingleTickerProviderStateMixin {
  static const _fallbackPanelExtent = 66.0;

  late final AnimationController _controller;
  late final CurvedAnimation _animation;
  double _panelExtent = _fallbackPanelExtent;
  Widget? _retainedSearchPanel;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 160),
      value: widget.searchOpen ? 1 : 0,
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _retainedSearchPanel = widget.searchOpen ? widget.searchPanel : null;
    _controller.addStatusListener(_handleAnimationStatus);
  }

  @override
  void didUpdateWidget(covariant _PaintOnlySearchLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchOpen) {
      _retainedSearchPanel = widget.searchPanel;
    }
    if (widget.searchOpen == oldWidget.searchOpen) {
      return;
    }
    if (widget.searchOpen) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleAnimationStatus);
    _animation.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        !widget.searchOpen &&
        _retainedSearchPanel != null &&
        mounted) {
      setState(() => _retainedSearchPanel = null);
    }
  }

  void _handlePanelSize(Size size) {
    if (!mounted || size.height <= 0 || size.height == _panelExtent) {
      return;
    }
    setState(() => _panelExtent = size.height);
  }

  @override
  Widget build(BuildContext context) {
    final searchPanel = _retainedSearchPanel;
    final animation = _animation;
    return Stack(
      key: const ValueKey('paint-only-search-layout'),
      fit: StackFit.expand,
      clipBehavior: Clip.hardEdge,
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween(end: _panelExtent),
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: widget.child,
          builder: (context, panelExtent, child) => AnimatedBuilder(
            animation: animation,
            child: child,
            builder: (context, child) => Transform.translate(
              key: const ValueKey('search-calendar-translation'),
              offset: Offset(0, panelExtent * animation.value),
              child: child,
            ),
          ),
        ),
        if (searchPanel != null)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: ClipRect(
              child: AnimatedBuilder(
                animation: animation,
                child: _SizeReporter(
                  onSizeChanged: _handlePanelSize,
                  child: searchPanel,
                ),
                builder: (context, child) => IgnorePointer(
                  ignoring: !widget.searchOpen,
                  child: ExcludeSemantics(
                    excluding: !widget.searchOpen,
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: animation.value,
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _SizeReporter extends SingleChildRenderObjectWidget {
  const _SizeReporter({required this.onSizeChanged, required super.child});

  final ValueChanged<Size> onSizeChanged;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _SizeReporterRenderObject(onSizeChanged);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _SizeReporterRenderObject renderObject,
  ) {
    renderObject.onSizeChanged = onSizeChanged;
  }
}

class _SizeReporterRenderObject extends RenderProxyBox {
  _SizeReporterRenderObject(this.onSizeChanged);

  ValueChanged<Size> onSizeChanged;
  Size? _reportedSize;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _reportedSize) {
      return;
    }
    _reportedSize = size;
    WidgetsBinding.instance.addPostFrameCallback((_) => onSizeChanged(size));
  }
}

class _InlineSearchPanel extends ConsumerWidget {
  const _InlineSearchPanel({
    this.maxResultsHeight = 260,
    required this.controller,
    required this.focusNode,
    required this.results,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClose,
    required this.onEventSelected,
  });

  final double maxResultsHeight;
  final TextEditingController controller;
  final FocusNode focusNode;
  final Future<List<CalendarEvent>?>? results;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;
  final VoidCallback onClose;
  final ValueChanged<CalendarEvent> onEventSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appSettingsProvider);
    final lms = ref.watch(lmsControllerProvider);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      decoration: BoxDecoration(
        color: DailyUi.pageBackground(context),
        border: Border(bottom: BorderSide(color: DailyUi.separator(context))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: controller,
            focusNode: focusNode,
            textInputAction: TextInputAction.search,
            onChanged: onChanged,
            onSubmitted: (_) => onSubmitted(),
            decoration: InputDecoration(
              hintText: context.tr('제목, 메모, 장소 검색'),
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DailyIconAction(
                    tooltip: context.tr('검색'),
                    onPressed: onSubmitted,
                    icon: Icons.arrow_forward_rounded,
                    size: 36,
                  ),
                  DailyIconAction(
                    tooltip: context.tr('닫기'),
                    onPressed: onClose,
                    icon: Icons.close_rounded,
                    size: 36,
                  ),
                ],
              ),
              fillColor: DailyUi.groupedSurface(context),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: DailyUi.separator(context)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: DailyUi.separator(context)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: DailyUi.accent(context),
                  width: 1.5,
                ),
              ),
            ),
          ),
          FutureBuilder<List<CalendarEvent>?>(
            future: results,
            builder: (context, snapshot) {
              if (results == null) {
                return const SizedBox.shrink();
              }
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: LinearProgressIndicator(minHeight: 2),
                );
              }
              if (snapshot.hasError || snapshot.data == null) {
                // A failed lookup is not "no results": say so and allow a retry
                // with the same query. The error text itself is never shown.
                return Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.tr('검색하지 못했어요. 다시 시도해 주세요.'),
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                      TextButton(
                        onPressed: onSubmitted,
                        child: Text(context.tr('다시 시도')),
                      ),
                    ],
                  ),
                );
              }
              final events = (snapshot.data ?? const <CalendarEvent>[])
                  .where(lms.isEventVisible)
                  .toList();
              if (events.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      context.tr('검색 결과가 없어요.'),
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                );
              }
              if (maxResultsHeight <= 0) return const SizedBox.shrink();
              return ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxResultsHeight),
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(top: 10),
                  itemBuilder: (context, index) => _InlineSearchResultTile(
                    event: events[index],
                    onTap: () => onEventSelected(events[index]),
                    onCompletedChanged: onSubmitted,
                  ),
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 8),
                  itemCount: events.length,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _InlineSearchResultTile extends StatelessWidget {
  const _InlineSearchResultTile({
    required this.event,
    required this.onTap,
    required this.onCompletedChanged,
  });

  final CalendarEvent event;
  final VoidCallback onTap;
  final VoidCallback onCompletedChanged;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final date = DateFormat.yMMMMd(locale).format(event.startAt);
    final time = event.allDay
        ? context.tr('종일')
        : eventTimeLabel(context, event.startAt);
    final color = Color(event.colorValue);
    return Material(
      color: DailyUi.groupedSurface(context),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: DailyUi.separator(context)),
      ),
      child: EventCompletionAction(
        event: event,
        onCompletedChanged: (_) => onCompletedChanged(),
        builder: (onDoubleTap) => InkWell(
          onTap: onTap,
          onDoubleTap: onDoubleTap,
          child: ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 2,
            ),
            leading: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(9),
              ),
              alignment: Alignment.center,
              child: Icon(Icons.event_outlined, color: color, size: 19),
            ),
            title: Text(
              context.l10n.eventTitle(event.title, holiday: event.holiday),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: calendarEventCompletionStyle(
                context,
                Theme.of(context).textTheme.titleMedium,
                completed: event.completed,
                eventColor: color,
                backgroundColor: DailyUi.groupedSurface(context),
              ),
            ),
            subtitle: Text('$date  $time'),
            trailing: Icon(
              Icons.chevron_right_rounded,
              color: DailyUi.tertiaryText(context),
              size: 20,
            ),
          ),
        ),
      ),
    );
  }
}

class _MonthDetailsPanel extends ConsumerWidget {
  const _MonthDetailsPanel({
    required this.split,
    required this.range,
    required this.eventsAsync,
    required this.settings,
    required this.searchQuery,
    required this.selectedDate,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
    required this.onEventDragGlobalPositionChanged,
    required this.dragFeedbackSpecListenable,
  });

  final bool split;
  final CalendarRange range;
  final AsyncValue<List<CalendarEvent>> eventsAsync;
  final AppSettings settings;
  final String searchQuery;
  final DateTime selectedDate;
  final ValueChanged<bool> onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;
  final ValueChanged<Offset> onEventDragGlobalPositionChanged;
  final ValueListenable<CalendarEventDragFeedbackSpec>
  dragFeedbackSpecListenable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return eventsAsync.when(
      skipLoadingOnReload: true,
      data: (events) => _buildPanel(context, ref, events),
      error: (error, stackTrace) => CalendarLoadError(range: range),
      loading: () => EventDetailsPanel(
        date: selectedDate,
        events: const <CalendarEvent>[],
        split: split,
      ),
    );
  }

  Widget _buildPanel(
    BuildContext context,
    WidgetRef ref,
    List<CalendarEvent> events,
  ) {
    return EventDetailsPanel(
      date: selectedDate,
      events: calendarEventsForDay(
        filterVisibleCalendarEvents(events, settings, searchQuery),
        selectedDate,
      ),
      onEventDropped: (drag, targetDate, targetIndex) =>
          handleCalendarEventDrop(context, ref, drag, targetDate, targetIndex),
      onEventDragStateChanged: onEventDragStateChanged,
      onEventDragInteractionStateChanged: onEventDragInteractionStateChanged,
      onEventDragGlobalPositionChanged: onEventDragGlobalPositionChanged,
      dragFeedbackSpecListenable: dragFeedbackSpecListenable,
      dragOrigin: CalendarEventDragOrigin.sidebar,
      split: split,
    );
  }
}

class _CalendarMainContent extends StatelessWidget {
  const _CalendarMainContent({
    required this.month,
    required this.selectedDate,
    required this.viewMode,
    required this.settings,
    required this.searchQuery,
    required this.showAllDayScheduleEvents,
    required this.onShowAllDayScheduleEventsChanged,
    required this.onMonthDelta,
    required this.onDateSelected,
    required this.externalEventDragActive,
    required this.externalEventDragInteractionActive,
    required this.onEventDragStateChanged,
    required this.onEventDragInteractionStateChanged,
  });

  final DateTime month;
  final DateTime selectedDate;
  final CalendarViewMode viewMode;
  final AppSettings settings;
  final String searchQuery;
  final bool showAllDayScheduleEvents;
  final ValueChanged<bool> onShowAllDayScheduleEventsChanged;
  final ValueChanged<int> onMonthDelta;
  final void Function(DateTime date, List<CalendarEvent> events) onDateSelected;
  final bool externalEventDragActive;
  final bool externalEventDragInteractionActive;
  final ValueChanged<bool> onEventDragStateChanged;
  final ValueChanged<bool> onEventDragInteractionStateChanged;

  @override
  Widget build(BuildContext context) {
    return switch (viewMode) {
      CalendarViewMode.month => MonthPageView(
        // Each mode keeps its own page position; a new state starts both from
        // the month the header shows.
        key: ValueKey(settings.monthNavigationMode),
        month: month,
        selectedDate: selectedDate,
        settings: settings,
        searchQuery: searchQuery,
        onMonthDelta: onMonthDelta,
        onDateSelected: onDateSelected,
        externalEventDragActive: externalEventDragActive,
        externalEventDragInteractionActive: externalEventDragInteractionActive,
        onEventDragStateChanged: onEventDragStateChanged,
        onEventDragInteractionStateChanged: onEventDragInteractionStateChanged,
      ),
      CalendarViewMode.week => WeekPageView(
        selectedDate: selectedDate,
        settings: settings,
        searchQuery: searchQuery,
        showAllDayScheduleEvents: showAllDayScheduleEvents,
        onShowAllDayScheduleEventsChanged: onShowAllDayScheduleEventsChanged,
        onWeekDelta: onMonthDelta,
        onDateSelected: onDateSelected,
        externalEventDragActive: externalEventDragActive,
        externalEventDragInteractionActive: externalEventDragInteractionActive,
        onEventDragStateChanged: onEventDragStateChanged,
        onEventDragInteractionStateChanged: onEventDragInteractionStateChanged,
      ),
      CalendarViewMode.day => DayPageView(
        selectedDate: selectedDate,
        settings: settings,
        searchQuery: searchQuery,
        showAllDayScheduleEvents: showAllDayScheduleEvents,
        onShowAllDayScheduleEventsChanged: onShowAllDayScheduleEventsChanged,
        onDayDelta: onMonthDelta,
        onDateSelected: (date) => onDateSelected(date, const []),
        externalEventDragActive: externalEventDragActive,
        externalEventDragInteractionActive: externalEventDragInteractionActive,
        onEventDragStateChanged: onEventDragStateChanged,
        onEventDragInteractionStateChanged: onEventDragInteractionStateChanged,
      ),
    };
  }
}

/// The calendar's LMS sync action the user started for this school account
/// ([LmsController.accountKey]) is still running.
final _calendarLmsSyncRequestedProvider = StateProvider.family<bool, String?>(
  (ref, accountKey) => false,
);

/// A top screen draws under the status bar; the page below starts past it.
class _WithoutTopInset extends StatelessWidget {
  const _WithoutTopInset({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      MediaQuery.removePadding(context: context, removeTop: true, child: child);
}

class _CalendarHeader extends ConsumerWidget {
  const _CalendarHeader({
    required this.desktop,
    required this.topScreen,
    this.fold,
    required this.month,
    required this.selectedDate,
    required this.viewMode,
    required this.monthNavigationMode,
    required this.searchQuery,
    required this.searchOpen,
    required this.quickAccessSelected,
    required this.timetableSelected,
    required this.imogiSelected,
    required this.onSearchPressed,
    required this.onQuickAccessPressed,
    required this.onTimetablePressed,
    required this.onImogiPressed,
    required this.onCalendarViewSelected,
    required this.onAddPressed,
    required this.addLabel,
  });

  final DateTime month;
  final DateTime selectedDate;
  final bool desktop;
  final CalendarTopScreen topScreen;

  /// How far the top screen is folded away, from 0 to 1.
  final ValueListenable<double>? fold;
  final CalendarViewMode viewMode;
  final MonthNavigationMode monthNavigationMode;
  final String searchQuery;
  final bool searchOpen;
  final bool quickAccessSelected;
  final bool timetableSelected;
  final bool imogiSelected;
  final VoidCallback onSearchPressed;
  final VoidCallback onQuickAccessPressed;
  final VoidCallback onTimetablePressed;
  final VoidCallback onImogiPressed;
  final ValueChanged<CalendarViewMode> onCalendarViewSelected;
  final VoidCallback onAddPressed;
  final String addLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final windowSize = MediaQuery.sizeOf(context);
    final compact = windowSize.width < 680;
    final platform = Theme.of(context).platform;
    final ios = platform == TargetPlatform.iOS;
    final mobile = ios || platform == TargetPlatform.android;
    final androidTablet =
        platform == TargetPlatform.android &&
        dailyWindowClassFor(windowSize) != DailyWindowClass.compact;
    // The narrowest desktop window (640) holds ten actions, the view switch and
    // a readable month only with smaller buttons.
    final narrowDesktop = desktop && compact;
    final actionSize = androidTablet
        ? 48.0
        : narrowDesktop
        ? 32.0
        : 40.0;
    final lms = ref.watch(lmsControllerProvider);
    // Another account's sync still running must not hold this one's button.
    final lmsSyncRequested = ref.watch(
      _calendarLmsSyncRequestedProvider(lms.accountKey),
    );
    final lmsActions = [
      // Only a lost school login needs this action; while the login holds,
      // LMS refreshes by itself. An automatic recovery still running may yet
      // succeed, so the action waits for it unless the user started it.
      if (lms.supported &&
          (lmsSyncRequested ||
              (lms.needsLogin && !lms.refreshing && !lms.restoring)) &&
          ref
                  .watch(appSettingsProvider)
                  .academicProfile
                  ?.lmsIntegrationEnabled ==
              true)
        DailyIconAction(
          tooltip: context.tr('지금 동기화'),
          onPressed: lmsSyncRequested ? null : () => _syncLms(context, ref),
          icon: Icons.sync_rounded,
          size: actionSize,
          borderless: true,
        ),
    ];
    final locale = Localizations.localeOf(context).toLanguageTag();
    final settings = ref.watch(appSettingsProvider);
    final fullDayLabel =
        viewMode == CalendarViewMode.day &&
        settings.weekDayLayoutMode == WeekDayLayoutMode.schedule &&
        !quickAccessSelected;
    final label = calendarPeriodLabel(
      visibleMonth: month,
      selectedDate: selectedDate,
      viewMode: quickAccessSelected ? CalendarViewMode.month : viewMode,
      navigationMode: quickAccessSelected
          ? MonthNavigationMode.horizontal
          : monthNavigationMode,
      locale: locale,
      weekStartsOnMonday: settings.weekStartsOnMonday,
      showFullDay: fullDayLabel,
    );
    final periodLabelMaxWidth = fullDayLabel && mobile
        ? math.max(
            40.0,
            windowSize.width - 20 - actionSize * (4 + lmsActions.length) - 44,
          )
        : mobile &&
              monthNavigationMode == MonthNavigationMode.vertical &&
              viewMode == CalendarViewMode.week
        ? 164.0
        : 126.0;
    final colorScheme = Theme.of(context).colorScheme;
    final periodColor = fullDayLabel
        ? calendarDateAccent(
            selectedDate,
            isHoliday:
                settings.calendarShowHolidays &&
                ref
                    .read(koreanHolidayServiceProvider)
                    .isPublicHoliday(selectedDate),
            holidayColorValue: settings.holidayCategory.colorValue,
            brightness: colorScheme.brightness,
          )
        : null;
    final weekday = DateFormat.EEEE(locale).format(selectedDate);
    final weekdayIndex = fullDayLabel ? label.indexOf(weekday) : -1;
    final monthButton = TextButton.icon(
      key: const ValueKey('calendar-period-button'),
      onPressed: () => _showMonthPicker(context, ref),
      icon: narrowDesktop
          ? null
          : Icon(
              Icons.date_range_rounded,
              size: 20,
              color: colorScheme.onSurface,
            ),
      label: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: mobile
              ? (compact
                    ? (windowSize.width -
                              20 -
                              actionSize * (4 + lmsActions.length) -
                              44)
                          .clamp(40.0, periodLabelMaxWidth)
                    : periodLabelMaxWidth)
              : double.infinity,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            TextSpan(
              children: [
                if (weekdayIndex >= 0 && periodColor != null) ...[
                  TextSpan(text: label.substring(0, weekdayIndex)),
                  TextSpan(
                    text: weekday,
                    style: TextStyle(color: periodColor),
                  ),
                  TextSpan(
                    text: label.substring(weekdayIndex + weekday.length),
                  ),
                ] else
                  TextSpan(text: label),
              ],
            ),
            maxLines: 1,
            style: compact
                ? Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontSize: 18,
                    color: colorScheme.onSurface,
                  )
                : Theme.of(context).textTheme.headlineMedium?.copyWith(
                    color: colorScheme.onSurface,
                  ),
          ),
        ),
      ),
      style: TextButton.styleFrom(
        foregroundColor: colorScheme.onSurface,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        minimumSize: mobile && !androidTablet
            ? const Size(0, 44)
            : androidTablet
            ? const Size(0, 48)
            : null,
        maximumSize: mobile && !androidTablet
            ? Size(periodLabelMaxWidth + 44, 44)
            : null,
        tapTargetSize: mobile
            ? MaterialTapTargetSize.shrinkWrap
            : MaterialTapTargetSize.padded,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
    void moveVisibleRange(int delta) => _moveVisibleRange(
      ref,
      quickAccessSelected ? CalendarViewMode.month : viewMode,
      month,
      selectedDate,
      delta,
    );
    final navigationActions = [
      DailyIconAction(
        tooltip: context.tr('이전'),
        onPressed: () => moveVisibleRange(-1),
        icon: Icons.arrow_back_ios_new_rounded,
        size: actionSize,
        borderless: true,
      ),
      DailyIconAction(
        tooltip: context.tr('다음'),
        onPressed: () => moveVisibleRange(1),
        icon: Icons.arrow_forward_ios_rounded,
        size: actionSize,
        borderless: true,
      ),
      DailyIconAction(
        tooltip: context.tr('오늘'),
        onPressed: () => _goToday(ref),
        icon: Icons.calendar_today_rounded,
        size: actionSize,
        borderless: true,
      ),
    ];
    final listedIds = {for (final item in settings.categories) item.id};
    final unlisted = settings.hiddenCategoryIds.every(listedIds.contains)
        ? const <EventCategory>[]
        : ref.watch(unlistedCategoriesProvider).value ?? const [];
    final utilityActions = [
      DailyIconAction(
        tooltip: context.tr(searchOpen ? '검색 닫기' : '검색'),
        onPressed: onSearchPressed,
        selected: searchOpen,
        icon: Icons.search_rounded,
        size: actionSize,
        borderless: true,
      ),
      DailyIconAction(
        tooltip: context.tr('검색/필터'),
        onPressed: () => _showFilterSheet(context, ref),
        selected: calendarDisplayFilterActive(
          settings,
          searchQuery,
          unlisted: unlisted,
        ),
        icon: Icons.tune_rounded,
        size: actionSize,
        borderless: true,
      ),
      DailyIconAction(
        tooltip: context.tr('설정'),
        onPressed: () => openSettingsPage(context),
        icon: Icons.settings_rounded,
        size: actionSize,
        borderless: true,
      ),
    ];
    // Timetable and imogi replace the calendar body and its period controls.
    final pageSelected = timetableSelected || imogiSelected;
    final timetableTitle = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Text(
        context.tr(imogiSelected ? '잊모기' : '시간표'),
        key: ValueKey(
          imogiSelected ? 'imogi-primary-title' : 'timetable-primary-title',
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleLarge,
      ),
    );

    if (desktop && DailyDesignTokens.of(context) != null) {
      return _lineHeader(
        context,
        ref,
        label: label,
        locale: locale,
        fullDay: viewMode == CalendarViewMode.day && !quickAccessSelected,
        actions: [
          if (!pageSelected) ...[
            IconButton(
              tooltip: context.tr('이전'),
              onPressed: () => moveVisibleRange(-1),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            FilledButton(
              onPressed: () => _goToday(ref),
              style: FilledButton.styleFrom(
                backgroundColor: DailyDesignTokens.of(context)!.soft,
                foregroundColor: DailyDesignTokens.of(context)!.ink,
                minimumSize: Size(0, mobile ? 44 : 34),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: const StadiumBorder(),
              ),
              child: Text(context.tr('오늘')),
            ),
            IconButton(
              tooltip: context.tr('다음'),
              onPressed: () => moveVisibleRange(1),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
            const SizedBox(width: 4),
          ],
          if (!pageSelected || calendarSideBarWidth(context) == 0)
            _DesignViewSwitch(
              selected: quickAccessSelected || pageSelected ? null : viewMode,
              height: mobile ? 44 : 34,
              onSelected: onCalendarViewSelected,
            ),
          const SizedBox(width: 4),
          if (!pageSelected) ...lmsActions,
          if (calendarSideBarWidth(context) > 0) ...[
            if (!pageSelected) ...utilityActions.take(2),
          ] else
            _NarrowWindowMenu(
              items: [
                (Icons.add_rounded, addLabel, onAddPressed),
                if (!pageSelected) ...[
                  (Icons.search_rounded, '검색', onSearchPressed),
                  (
                    Icons.tune_rounded,
                    '표시 옵션',
                    () => _showFilterSheet(context, ref),
                  ),
                ],
                (Icons.view_agenda_outlined, '빠른 보기', onQuickAccessPressed),
                (Icons.school_outlined, '시간표', onTimetablePressed),
                (imogiIcon, '잊모기', onImogiPressed),
                (
                  Icons.settings_outlined,
                  '설정',
                  () => openSettingsPage(context),
                ),
              ],
            ),
        ],
      );
    }

    if (desktop) {
      final viewSwitch = SegmentedButton<CalendarViewMode>(
        selected: quickAccessSelected || pageSelected ? const {} : {viewMode},
        emptySelectionAllowed: quickAccessSelected || pageSelected,
        showSelectedIcon: false,
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          padding: WidgetStateProperty.all(
            EdgeInsets.symmetric(horizontal: narrowDesktop ? 4 : 8),
          ),
          minimumSize: WidgetStateProperty.all(const Size(38, 34)),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? DailyUi.onAccent(context)
                : colorScheme.onSurfaceVariant,
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? DailyUi.accent(context)
                : DailyUi.groupedSurface(context),
          ),
          side: WidgetStateProperty.all(BorderSide.none),
        ),
        segments: [
          ButtonSegment(
            value: CalendarViewMode.week,
            label: Text(
              context.l10n.compactCalendarViewName(CalendarViewMode.week),
            ),
          ),
          ButtonSegment(
            value: CalendarViewMode.month,
            label: Text(
              context.l10n.compactCalendarViewName(CalendarViewMode.month),
            ),
          ),
          ButtonSegment(
            value: CalendarViewMode.day,
            label: Text(
              context.l10n.compactCalendarViewName(CalendarViewMode.day),
            ),
          ),
        ],
        onSelectionChanged: (selection) {
          if (selection.isNotEmpty) {
            onCalendarViewSelected(selection.first);
          }
        },
      );
      final quickAccessButton = DailyIconAction(
        tooltip: context.tr('빠른 보기'),
        selected: quickAccessSelected,
        onPressed: onQuickAccessPressed,
        icon: Icons.view_agenda_outlined,
        selectedIcon: Icons.view_agenda_rounded,
        size: actionSize,
        borderless: true,
      );

      return Padding(
        key: const ValueKey('macos-calendar-toolbar'),
        padding: EdgeInsets.fromLTRB(
          14,
          windowSize.height < 500 ? 0 : 8,
          14,
          windowSize.height < 500 ? 0 : 8,
        ),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: pageSelected ? timetableTitle : monthButton,
              ),
            ),
            if (!pageSelected) ...[
              ...navigationActions,
              ...utilityActions.take(2),
              ...lmsActions,
            ],
            DailyIconAction(
              tooltip: context.tr('시간표'),
              onPressed: onTimetablePressed,
              selected: timetableSelected,
              icon: Icons.school_outlined,
              selectedIcon: Icons.school_rounded,
              size: actionSize,
              borderless: true,
            ),
            ImogiTabIcon(
              child: DailyIconAction(
                tooltip: context.tr('잊모기'),
                onPressed: onImogiPressed,
                selected: imogiSelected,
                icon: imogiIcon,
                selectedIcon: imogiSelectedIcon,
                size: actionSize,
                borderless: true,
              ),
            ),
            quickAccessButton,
            viewSwitch,
            utilityActions.last,
          ],
        ),
      );
    }

    if (DailyDesignTokens.of(context) != null) {
      return _lineHeader(
        context,
        ref,
        label: label,
        locale: locale,
        fullDay: viewMode == CalendarViewMode.day && !quickAccessSelected,
        actions: [
          if (!pageSelected) ...[
            TextButton(
              onPressed: () => _goToday(ref),
              style: TextButton.styleFrom(
                minimumSize: const Size.square(44),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                context.tr('오늘'),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ...utilityActions.take(2),
            ...lmsActions,
          ],
          utilityActions.last,
        ],
      );
    }

    // iOS safe area already leaves room below the status bar, as a native
    // navigation bar does; extra top padding only pushed the toolbar down.
    if (pageSelected) {
      return Padding(
        key: mobile
            ? ValueKey('${ios ? 'ios' : 'android'}-calendar-toolbar')
            : null,
        padding: EdgeInsets.fromLTRB(14, ios ? 0 : 8, 10, 8),
        child: Row(
          children: [
            Expanded(child: timetableTitle),
            utilityActions.last,
          ],
        ),
      );
    }

    if (compact) {
      return Padding(
        key: mobile
            ? ValueKey('${ios ? 'ios' : 'android'}-calendar-toolbar')
            : null,
        padding: EdgeInsets.fromLTRB(10, ios ? 0 : 8, 10, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (mobile) ...[
              monthButton,
              Expanded(
                child: SizedBox(
                  key: ValueKey(
                    '${ios ? 'ios' : 'android'}-calendar-header-reserved-space',
                  ),
                ),
              ),
            ] else ...[
              Expanded(child: monthButton),
              ...navigationActions.take(2),
            ],
            navigationActions[2],
            utilityActions[0],
            utilityActions[1],
            ...lmsActions,
            utilityActions[2],
          ],
        ),
      );
    }

    return Padding(
      key: mobile
          ? ValueKey('${ios ? 'ios' : 'android'}-calendar-toolbar')
          : null,
      padding: EdgeInsets.fromLTRB(14, ios ? 0 : 10, 14, 10),
      child: Row(
        children: [
          monthButton,
          const Spacer(),
          if (!mobile) ...navigationActions.take(2),
          navigationActions[2],
          const SizedBox(width: 6),
          utilityActions[0],
          utilityActions[1],
          ...lmsActions,
          utilityActions[2],
        ],
      ),
    );
  }

  /// Year and days of the week shown, after the month in a wide header.
  String _weekDetail(WidgetRef ref, String locale) {
    final range = calendarWeekRange(
      selectedDate,
      ref.read(appSettingsProvider).weekStartsOnMonday,
    );
    final last = calendarDayAfter(range.start, 6);
    final day = range.start.month == last.month
        ? DateFormat.d(locale)
        : DateFormat.MMMd(locale);
    return '${month.year} · ${day.format(range.start)} – ${day.format(last)}';
  }

  /// Header of the redesigned appearance.
  Widget _lineHeader(
    BuildContext context,
    WidgetRef ref, {
    required String label,
    required String locale,
    required bool fullDay,
    required List<Widget> actions,
  }) {
    final pageSelected = timetableSelected || imogiSelected;
    final design = DailyDesignTokens.of(context)!.design;
    final season = topScreen == CalendarTopScreen.season;
    final onPicture = topScreen != CalendarTopScreen.off;
    // Week labels and the year of the vertical list stay whole.
    final wholeLabel =
        topScreen == CalendarTopScreen.today ||
        (!fullDay &&
            !quickAccessSelected &&
            !season &&
            design != DailyDesign.scroll &&
            monthNavigationMode == MonthNavigationMode.vertical);
    final (main, detail) = season
        ? (null, '${month.year}')
        : quickAccessSelected
        ? (
            context.tr('빠른 보기'),
            desktop ? DateFormat.yMMMM(locale).format(month) : '',
          )
        : desktop && !pageSelected && viewMode == CalendarViewMode.week
        ? (DateFormat.MMMM(locale).format(month), _weekDetail(ref, locale))
        : !desktop && !fullDay && !pageSelected && design == DailyDesign.twoPane
        ? (null, DateFormat.yMMMM(locale).format(month))
        : wholeLabel
        ? (null, label)
        : fullDay &&
              !(design == DailyDesign.scroll &&
                  !desktop &&
                  ref.watch(appSettingsProvider).weekDayLayoutMode ==
                      WeekDayLayoutMode.list)
        ? (
            DateFormat.MMMd(locale).format(selectedDate),
            [
              if (selectedDate.year != CalendarClock.todayOf(context).year)
                '${selectedDate.year}',
              DateFormat.EEEE(locale).format(selectedDate),
            ].join(' · '),
          )
        : (DateFormat.MMMM(locale).format(month), '${month.year}');
    // No room beside the buttons for the semester.
    final narrow = desktop && MediaQuery.sizeOf(context).width < 720;
    final titleSize = !desktop
        ? 34.0
        : switch (Theme.of(context).platform) {
            TargetPlatform.iOS || TargetPlatform.android => 30.0,
            _ => 24.0,
          };
    final bar = Builder(
      builder: (context) {
        final ink = Theme.of(context).colorScheme.onSurface;
        final title = pageSelected
            ? Text(
                context.tr(imogiSelected ? '잊모기' : '시간표'),
                key: ValueKey(
                  imogiSelected
                      ? 'imogi-primary-title'
                      : 'timetable-primary-title',
                ),
                style: TextStyle(
                  color: ink,
                  fontSize: titleSize,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1,
                ),
              )
            : Semantics(
                button: true,
                label: label,
                excludeSemantics: true,
                onTap: () => _showMonthPicker(context, ref),
                child: InkWell(
                  key: const ValueKey('calendar-period-button'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _showMonthPicker(context, ref),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              if (main != null)
                                TextSpan(
                                  text: '$main ',
                                  style: TextStyle(
                                    fontSize: titleSize,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -1,
                                  ),
                                ),
                              TextSpan(
                                text: detail,
                                style: TextStyle(
                                  fontSize: main == null && !onPicture
                                      ? 24
                                      : 17,
                                  color: main == null
                                      ? ink
                                      : DailyUi.secondaryText(context),
                                  fontWeight: main == null && !onPicture
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          style: TextStyle(color: ink),
                        ),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 22,
                          color: DailyUi.secondaryText(context),
                        ),
                      ],
                    ),
                  ),
                ),
              );
        final buttons = Row(mainAxisSize: MainAxisSize.min, children: actions);
        return Padding(
          key: switch (Theme.of(context).platform) {
            TargetPlatform.iOS => const ValueKey('ios-calendar-toolbar'),
            TargetPlatform.android => const ValueKey(
              'android-calendar-toolbar',
            ),
            _ => const ValueKey('macos-calendar-toolbar'),
          },
          padding: desktop
              ? const EdgeInsets.fromLTRB(12, 8, 8, 8)
              : const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(fit: BoxFit.scaleDown, child: title),
                ),
              ),
              const SizedBox(width: 6),
              if (desktop &&
                  design == DailyDesign.rail &&
                  !pageSelected &&
                  !narrow &&
                  !calendarSideBarHasMonth(context))
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: const SemesterProgress(
                    style: SemesterProgressStyle.chip,
                    margin: EdgeInsets.only(right: 8),
                  ),
                ),
              if (season)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0x33000000),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: const Color(0x40ffffff)),
                  ),
                  child: buttons,
                )
              else
                buttons,
            ],
          ),
        );
      },
    );
    final progress =
        (!desktop || narrow) && design == DailyDesign.rail && !pageSelected;
    if (!onPicture) {
      return !progress
          ? bar
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                bar,
                SemesterProgress(
                  style: narrow || MediaQuery.sizeOf(context).height < 560
                      ? SemesterProgressStyle.thin
                      : SemesterProgressStyle.line,
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                ),
              ],
            );
    }
    // Pictures are dark in both themes, so their buttons are light.
    final tokens = DailyDesignTokens.forDesign(
      DailyDesignTokens.of(context)!.design,
      Brightness.dark,
    )!;
    final theme = Theme.of(context);
    final picture = ValueListenableBuilder<double>(
      valueListenable: fold ?? const AlwaysStoppedAnimation(0),
      builder: (context, fold, toolbar) => CalendarTopScreenHeader(
        fold: fold,
        screen: topScreen,
        month: month,
        title: DateFormat.MMMM(locale).format(month),
        toolbar: toolbar!,
      ),
      child: Theme(
        data: theme.copyWith(
          extensions: [tokens],
          colorScheme: theme.colorScheme.copyWith(
            primary: Colors.white,
            onSurface: Colors.white,
            onSurfaceVariant: Colors.white,
          ),
          textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
          ),
        ),
        child: bar,
      ),
    );
    if (!progress || season) return picture;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        picture,
        const SemesterProgress(margin: EdgeInsets.fromLTRB(16, 8, 16, 4)),
      ],
    );
  }

  /// Same action as "지금 동기화" in the LMS settings: it signs in again with
  /// the saved login when the school session has expired.
  /// Backs up and pulls Google Drive changes and signs in to the school again
  /// in one action. A failure of one does not stop the other.
  Future<void> _syncLms(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(lmsControllerProvider);
    final accountKey = controller.accountKey;
    final requested = ref.read(
      _calendarLmsSyncRequestedProvider(accountKey).notifier,
    );
    if (requested.state) return;
    requested.state = true;
    try {
      await _runLmsSync(context, ref, controller, accountKey);
    } finally {
      // The app can be torn down while the sync is still running.
      if (requested.mounted) requested.state = false;
    }
  }

  Future<void> _runLmsSync(
    BuildContext context,
    WidgetRef ref,
    LmsController controller,
    String? accountKey,
  ) async {
    final driveLinked =
        ref.read(settingsRepositoryProvider).dailyAccount()?.googleAccount !=
        null;
    Object? driveError;
    final drive = driveLinked
        ? ref
              .read(googleDriveSyncServiceProvider)
              .syncPendingChangesNow(
                promptIfNecessary: false,
                restoreAfterBackup: true,
              )
              .then<void>((_) {}, onError: (Object error) => driveError = error)
        : Future<void>.value();
    // A saved login is submitted once on request; without one the refresh
    // only reports that the school asks for a new login.
    final school = controller.localLoginUsername != null
        ? controller.retryAutomaticLogin()
        : controller.refresh(force: true);
    await Future.wait([drive, school]);
    // The refresh can outlast this screen (for example local data was reset).
    if (!context.mounted) return;
    // The controller's state now describes the account switched to meanwhile.
    if (controller.accountKey != accountKey) return;
    final failed =
        controller.needsLogin || controller.sync.state == LmsSyncState.fallback;
    final partial =
        controller.sync.lastResult?.hasUnverifiedInformation == true;
    final driveMessage = switch (driveError) {
      GoogleDriveAuthException(:final message) => message,
      GoogleDriveSyncException(:final message) => message,
      null => null,
      _ => '처리하지 못했어요. 잠시 후 다시 시도해 주세요.',
    };
    final message = failed
        ? (controller.lastLoginFailure?.message ?? '학교에 연결하지 못했어요. 다시 시도해 주세요.')
        : driveMessage ??
              (partial
                  ? '학교 정보를 동기화했어요. 일부는 확인하지 못했어요.'
                  : driveLinked
                  ? '동기화 완료'
                  : '학교 정보를 동기화했어요.');
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(context.l10n.notice(message))));
  }

  Future<void> _showMonthPicker(BuildContext context, WidgetRef ref) async {
    final picked = DailyDesignTokens.of(context) != null
        ? await showDesignMonthPicker(
            context,
            month,
            left: calendarSideBarWidth(context),
          )
        : await Navigator.of(context).push<DateTime>(
            MaterialPageRoute(
              fullscreenDialog: true,
              builder: (_) => _YearOverviewPage(
                initialMonth: month,
                navigationMode: monthNavigationMode,
                weekStartsOnMonday: ref
                    .read(appSettingsProvider)
                    .weekStartsOnMonday,
              ),
            ),
          );
    if (picked == null) {
      return;
    }
    _setVisibleMonth(ref, picked, selectedDate);
  }

  void _goToday(WidgetRef ref) {
    final now = DateTime.now();
    ref.read(_monthNavigationDayProvider.notifier).forget();
    ref.read(visibleMonthProvider.notifier).state = DateTime(
      now.year,
      now.month,
    );
    ref.read(selectedDateProvider.notifier).state = DateTime(
      now.year,
      now.month,
      now.day,
    );
  }

  Future<void> _showFilterSheet(BuildContext context, WidgetRef ref) {
    final settings = ref.read(appSettingsProvider);
    final tokens = DailyDesignTokens.of(context);
    // What the user chose in this sheet, compared on close for analytics only.
    // The sheet shows the live settings so an external change is never masked
    // or written back from this snapshot (#722).
    var hidden = settings.hiddenCategoryIds.toSet();
    var showHolidays = settings.calendarShowHolidays;
    var ddayOnly = settings.calendarDdayOnly;
    // Optimistic values shown until this sheet's own save of that key lands.
    final pending = <String, bool>{};
    final pendingTokens = <String, int>{};
    final initialQuery = ref.read(calendarSearchQueryProvider);
    var query = initialQuery;
    // Taken now: the sheet can outlive this widget's ref.
    final analytics = ref.read(productAnalyticsProvider);
    // The sheet's saves finish after awaits that this header or the sheet can
    // be removed during; the scope's container outlives both.
    final container = ProviderScope.containerOf(context, listen: false);

    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      backgroundColor: tokens?.surface ?? DailyUi.pageBackground(context),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(tokens == null ? 20 : 30),
        ),
        side: DailyUi.popupBorder(context),
      ),
      // The field's controller lives as long as the sheet's widgets, which
      // keep rebuilding during the exit animation after the route pops (#775).
      builder: (context) => _SheetTextController(
        initialText: initialQuery,
        builder: (context, queryController) => StatefulBuilder(
          builder: (context, setState) => Consumer(
            builder: (context, sheetRef, _) {
              final live = sheetRef.watch(appSettingsProvider);
              final liveHidden = live.hiddenCategoryIds.toSet();
              final unlisted =
                  sheetRef.watch(unlistedCategoriesProvider).value ??
                  const <EventCategory>[];
              bool shown(String key, bool liveValue) =>
                  pending[key] ?? liveValue;
              Future<void> savePending(
                String key,
                bool value,
                Future<void> Function() save,
              ) async {
                final token = (pendingTokens[key] ?? 0) + 1;
                pendingTokens[key] = token;
                setState(() => pending[key] = value);
                try {
                  await save();
                } finally {
                  // A failed save falls back to the stored value, not this guess.
                  if (pendingTokens[key] == token && context.mounted) {
                    setState(() => pending.remove(key));
                  }
                }
              }

              Future<void> setDdayOnly(bool value) async {
                ddayOnly = value;
                await savePending('dday', value, () async {
                  final currentSettings = container.read(appSettingsProvider);
                  final updated = currentSettings.copyWith(
                    calendarDdayOnly: value,
                  );
                  final settingsRepository = container.read(
                    settingsRepositoryProvider,
                  );
                  await settingsRepository.save(
                    updated,
                    changedFrom: currentSettings,
                  );
                  container.read(appSettingsProvider.notifier).state =
                      settingsRepository.load();
                });
              }

              Future<void> setShowHolidays(bool value) async {
                showHolidays = value;
                await savePending('holidays', value, () async {
                  final currentSettings = container.read(appSettingsProvider);
                  final updated = currentSettings.copyWith(
                    calendarShowHolidays: value,
                  );
                  final settingsRepository = container.read(
                    settingsRepositoryProvider,
                  );
                  await settingsRepository.save(
                    updated,
                    changedFrom: currentSettings,
                  );
                  container.read(appSettingsProvider.notifier).state =
                      settingsRepository.load();
                });
              }

              Future<void> setCategoryShown(
                EventCategory category,
                bool selected,
              ) async {
                selected ? hidden.remove(category.id) : hidden.add(category.id);
                await savePending(
                  'category:${category.id}',
                  !selected,
                  () async {
                    final settingsRepository = container.read(
                      settingsRepositoryProvider,
                    );
                    // Changes only this id in the latest list,
                    // keeping external and concurrent edits.
                    await settingsRepository.setCategoryHidden(
                      category.id,
                      !selected,
                    );
                    container.read(appSettingsProvider.notifier).state =
                        settingsRepository.load();
                  },
                );
              }

              void setQuery(String value) {
                query = value;
                container.read(calendarSearchQueryProvider.notifier).state =
                    value.trim();
              }

              final viewInsets = MediaQuery.viewInsetsOf(context);
              final maxHeight = MediaQuery.sizeOf(context).height * 0.86;
              if (tokens != null) {
                return Padding(
                  padding: EdgeInsets.only(bottom: viewInsets.bottom),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    child: _DesignFilterList(
                      queryController: queryController,
                      onQueryChanged: setQuery,
                      ddayOnly: shown('dday', live.calendarDdayOnly),
                      onDdayOnlyChanged: setDdayOnly,
                      showHolidays: shown(
                        'holidays',
                        live.calendarShowHolidays,
                      ),
                      onShowHolidaysChanged: setShowHolidays,
                      categories: [...live.categories, ...unlisted],
                      isShown: (category) => !shown(
                        'category:${category.id}',
                        liveHidden.contains(category.id),
                      ),
                      onShownChanged: setCategoryShown,
                    ),
                  ),
                );
              }
              return Padding(
                padding: EdgeInsets.only(bottom: viewInsets.bottom),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      DailyUi.isDesktop ? 24 : 16,
                      10,
                      DailyUi.isDesktop ? 24 : 16,
                      20,
                    ),
                    shrinkWrap: true,
                    children: [
                      const DailySheetHandle(),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          const DailySettingsIcon(
                            icon: Icons.filter_alt_outlined,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              context.tr('검색/필터'),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0,
                              ),
                            ),
                          ),
                          DailyIconAction(
                            tooltip: context.tr('닫기'),
                            onPressed: () {
                              FocusManager.instance.primaryFocus?.unfocus();
                              Navigator.of(context).pop();
                            },
                            icon: Icons.close_rounded,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: queryController,
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText: context.tr('현재 보기에서 검색'),
                          prefixIcon: const Icon(Icons.search_rounded),
                          fillColor: DailyUi.groupedSurface(context),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: DailyUi.separator(context),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: DailyUi.separator(context),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: DailyUi.accent(context),
                              width: 1.5,
                            ),
                          ),
                        ),
                        onChanged: setQuery,
                      ),
                      const SizedBox(height: 4),
                      DailyGroupedSection(
                        label: context.tr('표시 옵션'),
                        children: [
                          SwitchListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                            ),
                            secondary: const Icon(Icons.flag_outlined),
                            value: shown('dday', live.calendarDdayOnly),
                            title: Text(context.tr('D-day 일정만 보기')),
                            onChanged: setDdayOnly,
                          ),
                          SwitchListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                            ),
                            secondary: const Icon(Icons.celebration_outlined),
                            value: shown('holidays', live.calendarShowHolidays),
                            title: Text(context.tr('공휴일 표시')),
                            onChanged: setShowHolidays,
                          ),
                        ],
                      ),
                      DailySectionLabel(context.tr('분류 표시')),
                      Material(
                        color: DailyUi.groupedSurface(context),
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: DailyUi.separator(context)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final category in live.categories.followedBy(
                                unlisted,
                              ))
                                FilterChip(
                                  avatar: CircleAvatar(
                                    radius: _categoryDotRadius,
                                    backgroundColor: Color(category.colorValue),
                                  ),
                                  avatarBorder:
                                      const _CategoryDotAvatarBorder(),
                                  label: Text(
                                    context.l10n.categoryName(
                                      id: category.id,
                                      label: category.label,
                                    ),
                                  ),
                                  selected: !shown(
                                    'category:${category.id}',
                                    liveHidden.contains(category.id),
                                  ),
                                  selectedColor: DailyUi.accent(context)
                                      .withValues(
                                        alpha:
                                            Theme.of(context).brightness ==
                                                Brightness.dark
                                            ? 0.28
                                            : 0.13,
                                      ),
                                  checkmarkColor: DailyUi.primaryForeground(
                                    context,
                                  ),
                                  shape: const StadiumBorder(),
                                  onSelected: (selected) =>
                                      setCategoryShown(category, selected),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () {
                                queryController.clear();
                                setQuery('');
                              },
                              icon: const Icon(Icons.clear_rounded),
                              label: Text(context.tr('검색어 지우기')),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              onPressed: () {
                                FocusManager.instance.primaryFocus?.unfocus();
                                Navigator.of(context).pop();
                              },
                              style: FilledButton.styleFrom(
                                backgroundColor: DailyUi.accent(context),
                                foregroundColor: DailyUi.onAccent(context),
                                minimumSize: const Size.fromHeight(48),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: Text(context.tr('완료')),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ).whenComplete(() {
      // Closing the sheet without changing anything is not a use of the
      // filter, so it is recorded as canceled rather than succeeded (#153).
      // Compared with the sheet's own values, which change the moment a switch
      // is toggled: the settings providers only catch up after the (possibly
      // still queued) save, and a quick dismissal would read the old ones.
      final applied = filterSheetChangedSettings(
        initialQuery: initialQuery,
        finalQuery: query,
        initialHiddenCategoryIds: settings.hiddenCategoryIds,
        finalHiddenCategoryIds: hidden,
        initialShowHolidays: settings.calendarShowHolidays,
        finalShowHolidays: showHolidays,
        initialDdayOnly: settings.calendarDdayOnly,
        finalDdayOnly: ddayOnly,
      );
      unawaited(
        analytics
            .record(
              AnalyticsRecord.featureUsed(
                AnalyticsFeature.filter,
                outcome: applied
                    ? AnalyticsOutcome.succeeded
                    : AnalyticsOutcome.canceled,
              ),
            )
            .catchError((_) {}),
      );
    });
  }
}

/// The redesigned display options: every choice is a row with a switch.
class _DesignFilterList extends StatelessWidget {
  const _DesignFilterList({
    required this.queryController,
    required this.onQueryChanged,
    required this.ddayOnly,
    required this.onDdayOnlyChanged,
    required this.showHolidays,
    required this.onShowHolidaysChanged,
    required this.categories,
    required this.isShown,
    required this.onShownChanged,
  });

  final TextEditingController queryController;
  final ValueChanged<String> onQueryChanged;
  final bool ddayOnly;
  final ValueChanged<bool> onDdayOnlyChanged;
  final bool showHolidays;
  final ValueChanged<bool> onShowHolidaysChanged;
  final List<EventCategory> categories;
  final bool Function(EventCategory) isShown;
  final void Function(EventCategory, bool) onShownChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context)!;
    return ListView(
      shrinkWrap: true,
      padding: EdgeInsets.fromLTRB(
        20,
        10,
        20,
        MediaQuery.paddingOf(context).bottom + 20,
      ),
      children: [
        const DailySheetHandle(),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                context.tr('표시 옵션'),
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                FocusManager.instance.primaryFocus?.unfocus();
                Navigator.of(context).pop();
              },
              style: TextButton.styleFrom(
                foregroundColor: tokens.ink,
                minimumSize: const Size(48, 48),
              ),
              child: Text(
                context.tr('완료'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        DesignSearchField(
          controller: queryController,
          hint: context.tr('현재 보기에서 검색'),
          onChanged: onQueryChanged,
          onClear: () {
            queryController.clear();
            onQueryChanged('');
          },
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: ddayOnly,
          title: Text(context.tr('D-day 일정만 보기')),
          onChanged: onDdayOnlyChanged,
        ),
        const Divider(height: 1),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: showHolidays,
          title: Text(context.tr('공휴일 표시')),
          onChanged: onShowHolidaysChanged,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 4),
          child: Text(
            context.tr('분류 표시'),
            style: TextStyle(fontSize: 13, color: tokens.sub),
          ),
        ),
        for (final category in categories)
          SwitchListTile(
            key: ValueKey('filter-category-${category.id}'),
            contentPadding: EdgeInsets.zero,
            value: isShown(category),
            title: Row(
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(category.colorValue),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.l10n.categoryName(
                      id: category.id,
                      label: category.label,
                    ),
                  ),
                ),
              ],
            ),
            onChanged: (value) => onShownChanged(category, value),
          ),
      ],
    );
  }
}

/// Owns a [TextEditingController] for exactly the lifetime of its subtree.
class _SheetTextController extends StatefulWidget {
  const _SheetTextController({
    required this.initialText,
    required this.builder,
  });

  final String initialText;
  final Widget Function(BuildContext context, TextEditingController controller)
  builder;

  @override
  State<_SheetTextController> createState() => _SheetTextControllerState();
}

class _SheetTextControllerState extends State<_SheetTextController> {
  late final _controller = TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}

/// Whether the filter sheet left any filter different from how it opened.
@visibleForTesting
bool filterSheetChangedSettings({
  required String initialQuery,
  required String finalQuery,
  required Iterable<String> initialHiddenCategoryIds,
  required Iterable<String> finalHiddenCategoryIds,
  required bool initialShowHolidays,
  required bool finalShowHolidays,
  required bool initialDdayOnly,
  required bool finalDdayOnly,
}) {
  return initialQuery.trim() != finalQuery.trim() ||
      initialShowHolidays != finalShowHolidays ||
      initialDdayOnly != finalDdayOnly ||
      !setEquals(
        initialHiddenCategoryIds.toSet(),
        finalHiddenCategoryIds.toSet(),
      );
}

class _CalendarBottomBar extends StatefulWidget {
  const _CalendarBottomBar({
    super.key,
    required this.viewMode,
    required this.calendarActive,
    required this.activeAction,
    required this.selectedAction,
    required this.calendarViewControlSelected,
    required this.onCalendarViewInteractionStarted,
    required this.onCalendarViewSelected,
    required this.onCenterActionSelected,
  });

  final CalendarViewMode viewMode;
  final bool calendarActive;
  final _BottomCenterAction activeAction;
  final _BottomCenterAction? selectedAction;
  final bool calendarViewControlSelected;
  final VoidCallback onCalendarViewInteractionStarted;
  final ValueChanged<CalendarViewMode> onCalendarViewSelected;
  final ValueChanged<_BottomCenterAction> onCenterActionSelected;

  @override
  State<_CalendarBottomBar> createState() => _CalendarBottomBarState();
}

class _CalendarBottomBarState extends State<_CalendarBottomBar> {
  _BottomNavigationItem? _dragItem;
  _BottomNavigationItem? _pressedItem;

  _BottomNavigationItem get _activeItem {
    if (widget.activeAction == _BottomCenterAction.timetable) {
      return _BottomNavigationItem.timetable;
    }
    if (widget.activeAction == _BottomCenterAction.imogi) {
      return _BottomNavigationItem.imogi;
    }
    final selectedAction = widget.selectedAction;
    if (selectedAction == _BottomCenterAction.quickAccess) {
      return _BottomNavigationItem.quickAccess;
    }
    if (!widget.calendarActive ||
        widget.activeAction == _BottomCenterAction.quickAccess) {
      return _BottomNavigationItem.quickAccess;
    }
    return switch (widget.viewMode) {
      CalendarViewMode.week => _BottomNavigationItem.week,
      CalendarViewMode.month => _BottomNavigationItem.month,
      CalendarViewMode.day => _BottomNavigationItem.day,
    };
  }

  _BottomNavigationItem get _visibleItem =>
      _dragItem ?? _pressedItem ?? _activeItem;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final emphasized =
        widget.selectedAction != null || widget.calendarViewControlSelected;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 6),
      child: SizedBox(
        key: const ValueKey('calendar-bottom-bar'),
        height: 62,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final expandedWidth = (constraints.maxWidth - 32).clamp(
              260.0,
              320.0,
            );
            final width = emphasized
                ? expandedWidth
                : (expandedWidth * 0.88).clamp(228.0, 282.0);
            final height = emphasized ? 50.0 : 42.0;
            return Center(
              child: GestureDetector(
                key: const ValueKey('bottom-mode-switcher'),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (details) {
                  setState(() => _pressedItem = null);
                  _updateDrag(details.localPosition.dx, width);
                },
                onHorizontalDragUpdate: (details) =>
                    _updateDrag(details.localPosition.dx, width),
                onHorizontalDragEnd: (_) {
                  final item = _dragItem;
                  setState(() => _dragItem = null);
                  if (item != null) {
                    _select(item);
                  }
                },
                onHorizontalDragCancel: () => setState(() => _dragItem = null),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(25),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: AnimatedContainer(
                      key: const ValueKey('bottom-mode-track'),
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      width: width,
                      height: height,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: DailyUi.elevatedSurface(
                          context,
                        ).withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(25),
                        border: Border.all(
                          color: scheme.onSurface.withValues(alpha: 0.1),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.16),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: LayoutBuilder(
                        builder: (context, innerConstraints) {
                          final segmentWidth =
                              innerConstraints.maxWidth /
                              _BottomNavigationItem.values.length;
                          final visibleItem = _visibleItem;
                          return Stack(
                            key: const ValueKey('bottom-mode-thumb-layer'),
                            children: [
                              AnimatedPositioned(
                                key: const ValueKey('bottom-mode-thumb'),
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutBack,
                                left:
                                    _BottomNavigationItem.values.indexOf(
                                          visibleItem,
                                        ) *
                                        segmentWidth +
                                    2,
                                top: 2,
                                width: segmentWidth - 4,
                                height: innerConstraints.maxHeight - 4,
                                child: AnimatedScale(
                                  duration: const Duration(milliseconds: 110),
                                  curve: Curves.easeOutCubic,
                                  scale: _pressedItem == null ? 1 : 0.92,
                                  child: DecoratedBox(
                                    key: const ValueKey(
                                      'bottom-mode-thumb-circle',
                                    ),
                                    decoration: BoxDecoration(
                                      color: DailyUi.accent(
                                        context,
                                      ).withValues(alpha: 0.94),
                                      borderRadius: BorderRadius.circular(21),
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                          alpha: 0.2,
                                        ),
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: DailyUi.accent(
                                            context,
                                          ).withValues(alpha: 0.28),
                                          blurRadius: 10,
                                          offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Row(
                                children: [
                                  for (final item
                                      in _BottomNavigationItem.values)
                                    _UnifiedBottomNavigationButton(
                                      item: item,
                                      selected: item == visibleItem,
                                      onTapDown: () =>
                                          setState(() => _pressedItem = item),
                                      onPressed: () {
                                        final selected = _pressedItem ?? item;
                                        setState(() => _pressedItem = null);
                                        _select(selected);
                                      },
                                      onTapCancel: () =>
                                          setState(() => _pressedItem = null),
                                    ),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  void _updateDrag(double dx, double width) {
    final index = (dx / (width / _BottomNavigationItem.values.length))
        .floor()
        .clamp(0, _BottomNavigationItem.values.length - 1);
    final item = _BottomNavigationItem.values[index];
    if (_dragItem != item) {
      setState(() => _dragItem = item);
    }
  }

  void _select(_BottomNavigationItem item) {
    switch (item) {
      case _BottomNavigationItem.timetable:
        widget.onCenterActionSelected(_BottomCenterAction.timetable);
      case _BottomNavigationItem.imogi:
        widget.onCenterActionSelected(_BottomCenterAction.imogi);
      case _BottomNavigationItem.quickAccess:
        widget.onCenterActionSelected(_BottomCenterAction.quickAccess);
      case _BottomNavigationItem.week:
        widget.onCalendarViewInteractionStarted();
        widget.onCalendarViewSelected(CalendarViewMode.week);
      case _BottomNavigationItem.month:
        widget.onCalendarViewInteractionStarted();
        widget.onCalendarViewSelected(CalendarViewMode.month);
      case _BottomNavigationItem.day:
        widget.onCalendarViewInteractionStarted();
        widget.onCalendarViewSelected(CalendarViewMode.day);
    }
  }
}

class _UnifiedBottomNavigationButton extends StatelessWidget {
  const _UnifiedBottomNavigationButton({
    required this.item,
    required this.selected,
    required this.onTapDown,
    required this.onPressed,
    required this.onTapCancel,
  });

  final _BottomNavigationItem item;
  final bool selected;
  final VoidCallback onTapDown;
  final VoidCallback onPressed;
  final VoidCallback onTapCancel;

  @override
  Widget build(BuildContext context) {
    final tooltip = switch (item) {
      _BottomNavigationItem.timetable => context.tr('시간표'),
      _BottomNavigationItem.imogi => context.tr('잊모기'),
      _BottomNavigationItem.quickAccess => context.tr('빠른 보기'),
      _BottomNavigationItem.week => context.l10n.calendarViewName(
        CalendarViewMode.week,
      ),
      _BottomNavigationItem.month => context.l10n.calendarViewName(
        CalendarViewMode.month,
      ),
      _BottomNavigationItem.day => context.l10n.calendarViewName(
        CalendarViewMode.day,
      ),
    };
    return Expanded(
      child: Semantics(
        container: true,
        button: true,
        selected: selected,
        label: tooltip,
        child: Tooltip(
          message: tooltip,
          excludeFromSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => onTapDown(),
            onTap: onPressed,
            onTapCancel: onTapCancel,
            child: Center(child: ExcludeSemantics(child: _content(context))),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final color = selected
        ? DailyUi.onAccent(context)
        : DailyUi.secondaryText(context);
    if (item == _BottomNavigationItem.timetable) {
      return Icon(Icons.school_outlined, size: 20, color: color);
    }
    if (item == _BottomNavigationItem.imogi) {
      return ImogiTabIcon(child: Icon(imogiIcon, size: 20, color: color));
    }
    if (item == _BottomNavigationItem.quickAccess) {
      return Icon(Icons.view_agenda_outlined, size: 20, color: color);
    }
    final mode = switch (item) {
      _BottomNavigationItem.week => CalendarViewMode.week,
      _BottomNavigationItem.month => CalendarViewMode.month,
      _BottomNavigationItem.day => CalendarViewMode.day,
      _ => throw StateError('Unsupported calendar navigation item: $item'),
    };
    return Text(
      context.l10n.compactCalendarViewName(mode),
      maxLines: 1,
      overflow: TextOverflow.fade,
      style: TextStyle(
        color: color,
        fontSize: 12,
        fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
      ),
    );
  }
}

class _YearOverviewPage extends StatefulWidget {
  const _YearOverviewPage({
    required this.initialMonth,
    required this.navigationMode,
    required this.weekStartsOnMonday,
  });

  final DateTime initialMonth;
  final MonthNavigationMode navigationMode;
  final bool weekStartsOnMonday;

  @override
  State<_YearOverviewPage> createState() => _YearOverviewPageState();
}

class _YearOverviewPageState extends State<_YearOverviewPage> {
  static const _initialPage = 12000;
  static const _yearBuffer = 200;

  late final PageController _horizontalController;
  late final ScrollController _verticalController;
  final _verticalCenterKey = GlobalKey();
  late final int _anchorYear;
  double _verticalYearExtent = 1;
  DateTime? _lastPointerYearMoveAt;

  @override
  void initState() {
    super.initState();
    _anchorYear = widget.initialMonth.year;
    _horizontalController = PageController(initialPage: _initialPage);
    _verticalController = ScrollController();
  }

  @override
  void dispose() {
    _horizontalController.dispose();
    _verticalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vertical = widget.navigationMode == MonthNavigationMode.vertical;
    final platform = Theme.of(context).platform;
    final desktop = dailyUsesWideCalendar(
      platform,
      dailyCalendarUsableSize(context),
    );
    final androidExpanded =
        platform == TargetPlatform.android &&
        dailyWindowClassFor(MediaQuery.sizeOf(context)) ==
            DailyWindowClass.expanded;
    final spacious = desktop || androidExpanded;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: context.tr('닫기'),
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final columns = spacious && constraints.maxWidth >= 1000 ? 2 : 1;
          final horizontalRows = spacious && constraints.maxHeight >= 1040
              ? 2
              : 1;
          return vertical
              ? _buildVerticalYears(
                  columns: columns,
                  desktop: spacious,
                  viewportHeight: constraints.maxHeight,
                )
              : _buildHorizontalYears(columns: columns, rows: horizontalRows);
        },
      ),
    );
  }

  Widget _buildHorizontalYears({required int columns, required int rows}) {
    return Listener(
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent || !_horizontalController.hasClients) {
          return;
        }
        final primaryDelta =
            event.scrollDelta.dx.abs() >= event.scrollDelta.dy.abs()
            ? event.scrollDelta.dx
            : event.scrollDelta.dy;
        if (primaryDelta.abs() < 8) {
          return;
        }
        final now = DateTime.now();
        if (_lastPointerYearMoveAt != null &&
            now.difference(_lastPointerYearMoveAt!) <
                const Duration(milliseconds: 300)) {
          return;
        }
        _lastPointerYearMoveAt = now;
        final currentPage = _horizontalController.page?.round() ?? _initialPage;
        unawaited(
          _horizontalController.animateToPage(
            currentPage + (primaryDelta > 0 ? 1 : -1),
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          ),
        );
      },
      child: PageView.builder(
        key: const ValueKey('year-overview-page-view'),
        controller: _horizontalController,
        physics: const ResponsiveMonthPagePhysics(),
        itemBuilder: (context, page) => _yearGrid(
          firstYear: _yearForPage(page),
          columns: columns,
          rows: rows,
        ),
      ),
    );
  }

  Widget _buildVerticalYears({
    required int columns,
    required bool desktop,
    required double viewportHeight,
  }) {
    _verticalYearExtent = desktop
        ? math.min(viewportHeight, 680)
        : viewportHeight;
    return CustomScrollView(
      key: const ValueKey('year-overview-continuous-scroll'),
      controller: _verticalController,
      center: _verticalCenterKey,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        SliverList.builder(
          itemCount: _yearBuffer,
          itemBuilder: (context, index) => SizedBox(
            height: _verticalYearExtent,
            child: _yearGrid(
              firstYear: _anchorYear - (index + 1) * columns,
              columns: columns,
              rows: 1,
            ),
          ),
        ),
        SliverList.builder(
          key: _verticalCenterKey,
          itemBuilder: (context, index) => SizedBox(
            height: _verticalYearExtent,
            child: _yearGrid(
              firstYear: _anchorYear + index * columns,
              columns: columns,
              rows: 1,
            ),
          ),
        ),
      ],
    );
  }

  Widget _yearPage(int year) {
    return _YearCalendarPage(
      year: year,
      weekStartsOnMonday: widget.weekStartsOnMonday,
      onMonthSelected: (month) =>
          Navigator.of(context).pop(DateTime(year, month)),
    );
  }

  Widget _yearGrid({
    required int firstYear,
    required int columns,
    required int rows,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        children: [
          for (var row = 0; row < rows; row++) ...[
            if (row > 0) const SizedBox(height: 6),
            Expanded(
              child: Row(
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) const SizedBox(width: 6),
                    Expanded(
                      child: _yearPage(firstYear + row * columns + column),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  int _yearForPage(int page) => _anchorYear + page - _initialPage;
}

class _YearCalendarPage extends StatelessWidget {
  const _YearCalendarPage({
    required this.year,
    required this.weekStartsOnMonday,
    required this.onMonthSelected,
  });

  final int year;
  final bool weekStartsOnMonday;
  final ValueChanged<int> onMonthSelected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 900 ? 4 : 3;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Divider(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Text(
                      context.tr('{year}년', args: {'year': year}),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Divider(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _buildMonthGrid(width, columns)),
          ],
        );
      },
    );
  }

  Widget _buildMonthGrid(double width, int columns) {
    final spacing = width < 500 ? 8.0 : 14.0;
    final rowCount = (12 / columns).ceil();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        width < 500 ? 10 : 20,
        0,
        width < 500 ? 10 : 20,
        18,
      ),
      child: Column(
        children: [
          for (var row = 0; row < rowCount; row++) ...[
            if (row > 0) SizedBox(height: spacing),
            Expanded(
              child: Row(
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) SizedBox(width: spacing),
                    Expanded(
                      child: row * columns + column < 12
                          ? _MiniMonthCalendar(
                              year: year,
                              month: row * columns + column + 1,
                              weekStartsOnMonday: weekStartsOnMonday,
                              onTap: () =>
                                  onMonthSelected(row * columns + column + 1),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniMonthCalendar extends StatelessWidget {
  const _MiniMonthCalendar({
    required this.year,
    required this.month,
    required this.weekStartsOnMonday,
    required this.onTap,
  });

  final int year;
  final int month;
  final bool weekStartsOnMonday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final today = CalendarClock.todayOf(context);
    final theme = Theme.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final monthDate = DateTime(year, month);
    final monthLabel = DateFormat.MMMM(locale).format(monthDate);
    return Semantics(
      label: DateFormat.yMMMM(locale).format(monthDate),
      button: true,
      child: InkWell(
        key: ValueKey('mini-month-$year-$month'),
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: SizedBox.expand(
          child: CustomPaint(
            key: ValueKey('mini-month-canvas-$year-$month'),
            painter: _MiniMonthPainter(
              year: year,
              month: month,
              monthLabel: monthLabel,
              weekdayLabels: _localizedWeekdayLabels(
                context,
                weekStartsOnMonday: weekStartsOnMonday,
              ),
              weekStartsOnMonday: weekStartsOnMonday,
              today: today,
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              monthStyle: (theme.textTheme.labelLarge ?? const TextStyle())
                  .copyWith(fontWeight: FontWeight.w800),
              weekdayStyle: (theme.textTheme.labelSmall ?? const TextStyle())
                  .copyWith(fontSize: 8),
              dayStyle: TextStyle(
                fontSize: 8,
                height: 1,
                color: colorScheme.onSurface,
              ),
              sundayColor: colorScheme.error,
              saturdayColor: colorScheme.primary,
              weekdayColor: colorScheme.onSurfaceVariant,
              todayBackground: colorScheme.primary,
              todayForeground: colorScheme.onPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniMonthPainter extends CustomPainter {
  const _MiniMonthPainter({
    required this.year,
    required this.month,
    required this.monthLabel,
    required this.weekdayLabels,
    required this.weekStartsOnMonday,
    required this.today,
    required this.textDirection,
    required this.textScaler,
    required this.monthStyle,
    required this.weekdayStyle,
    required this.dayStyle,
    required this.sundayColor,
    required this.saturdayColor,
    required this.weekdayColor,
    required this.todayBackground,
    required this.todayForeground,
  });

  final int year;
  final int month;
  final String monthLabel;
  final List<String> weekdayLabels;
  final bool weekStartsOnMonday;
  final DateTime today;
  final ui.TextDirection textDirection;
  final TextScaler textScaler;
  final TextStyle monthStyle;
  final TextStyle weekdayStyle;
  final TextStyle dayStyle;
  final Color sundayColor;
  final Color saturdayColor;
  final Color weekdayColor;
  final Color todayBackground;
  final Color todayForeground;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 4.0;
    final contentWidth = math.max(0.0, size.width - inset * 2);
    final monthPainter = _textPainter(monthLabel, monthStyle);
    monthPainter.paint(canvas, Offset(inset, inset));

    final weekdayTop = inset + monthPainter.height + 3;
    final weekdayHeight = _scaledFontHeight(weekdayStyle);
    final cellWidth = contentWidth / 7;
    for (var column = 0; column < 7; column++) {
      // Colour by the column's actual weekday (0 = Sunday), not its position.
      final weekday = weekStartsOnMonday ? (column + 1) % 7 : column;
      final color = weekday == 0
          ? sundayColor
          : weekday == 6
          ? saturdayColor
          : weekdayColor;
      final painter = _textPainter(
        weekdayLabels[column],
        weekdayStyle.copyWith(color: color),
      );
      painter.paint(
        canvas,
        Offset(
          inset + column * cellWidth + (cellWidth - painter.width) / 2,
          weekdayTop + (weekdayHeight - painter.height) / 2,
        ),
      );
    }

    final gridTop = weekdayTop + weekdayHeight + 2;
    final gridHeight = math.max(0.0, size.height - gridTop - inset);
    final cellHeight = gridHeight / 6;
    final first = DateTime(year, month);
    final leading = weekStartsOnMonday ? first.weekday - 1 : first.weekday % 7;
    final daysInMonth = DateUtils.getDaysInMonth(year, month);
    for (var day = 1; day <= daysInMonth; day++) {
      final index = leading + day - 1;
      final row = index ~/ 7;
      final column = index % 7;
      final center = Offset(
        inset + (column + 0.5) * cellWidth,
        gridTop + (row + 0.5) * cellHeight,
      );
      final isToday =
          today.year == year && today.month == month && today.day == day;
      if (isToday) {
        canvas.drawCircle(
          center,
          math.min(8.5, math.min(cellWidth, cellHeight) / 2),
          Paint()..color = todayBackground,
        );
      }
      final painter = _textPainter(
        '$day',
        dayStyle.copyWith(
          color: isToday ? todayForeground : dayStyle.color,
          fontWeight: isToday ? FontWeight.w700 : FontWeight.w400,
        ),
      );
      painter.paint(
        canvas,
        Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
      );
    }
  }

  TextPainter _textPainter(String text, TextStyle style) {
    return TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
  }

  double _scaledFontHeight(TextStyle style) {
    final painter = _textPainter('월', style);
    return painter.height;
  }

  @override
  bool shouldRepaint(covariant _MiniMonthPainter oldDelegate) {
    return year != oldDelegate.year ||
        month != oldDelegate.month ||
        monthLabel != oldDelegate.monthLabel ||
        !listEquals(weekdayLabels, oldDelegate.weekdayLabels) ||
        weekStartsOnMonday != oldDelegate.weekStartsOnMonday ||
        today != oldDelegate.today ||
        textDirection != oldDelegate.textDirection ||
        textScaler != oldDelegate.textScaler ||
        monthStyle != oldDelegate.monthStyle ||
        weekdayStyle != oldDelegate.weekdayStyle ||
        dayStyle != oldDelegate.dayStyle ||
        sundayColor != oldDelegate.sundayColor ||
        saturdayColor != oldDelegate.saturdayColor ||
        weekdayColor != oldDelegate.weekdayColor ||
        todayBackground != oldDelegate.todayBackground ||
        todayForeground != oldDelegate.todayForeground;
  }
}

List<String> _localizedWeekdayLabels(
  BuildContext context, {
  required bool weekStartsOnMonday,
}) {
  final locale = Localizations.localeOf(context).toLanguageTag();
  final firstDay = weekStartsOnMonday ? DateTime.monday : DateTime.sunday;
  return List.generate(
    DateTime.daysPerWeek,
    (index) => DateFormat.E(
      locale,
    ).format(DateTime(2024, 1, 1 + (firstDay - 1 + index) % 7)),
  );
}

const double _categoryDotRadius = 5;

/// Limits the selected-chip scrim to the category dot. RawChip paints the
/// scrim over the whole avatar box with `BlendMode.srcATop`, so depending on
/// whether the avatar is composited into its own layer it darkened either the
/// dot alone or a gray disc around it, and hovering one chip flipped every
/// chip in the group between the two looks (#724).
class _CategoryDotAvatarBorder extends CircleBorder {
  const _CategoryDotAvatarBorder();

  Rect _dot(Rect rect) =>
      Rect.fromCircle(center: rect.center, radius: _categoryDotRadius);

  @override
  Path getOuterPath(Rect rect, {ui.TextDirection? textDirection}) =>
      super.getOuterPath(_dot(rect), textDirection: textDirection);

  @override
  void paintInterior(
    Canvas canvas,
    Rect rect,
    Paint paint, {
    ui.TextDirection? textDirection,
  }) => super.paintInterior(
    canvas,
    _dot(rect),
    paint,
    textDirection: textDirection,
  );
}

/// The day of month the user picked, kept while month navigation clamps it to
/// shorter months (#963): Jan 31 -> Feb 28 -> Jan 31. `shown` is the date the
/// last month move selected; any other change of the selected date (week/day
/// paging, a search result...) forgets the day, even if it later comes back.
class _MonthNavigationDay extends Notifier<({int day, DateTime shown})?> {
  @override
  ({int day, DateTime shown})? build() {
    ref.listen<DateTime>(selectedDateProvider, (_, next) {
      if (state?.shown != next) state = null;
    });
    return null;
  }

  void remember(int day, DateTime shown) => state = (day: day, shown: shown);

  void forget() => state = null;
}

final _monthNavigationDayProvider =
    NotifierProvider<_MonthNavigationDay, ({int day, DateTime shown})?>(
      _MonthNavigationDay.new,
    );

void _setVisibleMonth(
  WidgetRef ref,
  DateTime nextMonth,
  DateTime selectedDate,
) {
  final month = DateTime(nextMonth.year, nextMonth.month);
  final lastDay = DateUtils.getDaysInMonth(month.year, month.month);
  final remembered = ref.read(_monthNavigationDayProvider);
  final pickedDay = remembered != null && remembered.shown == selectedDate
      ? remembered.day
      : selectedDate.day;
  final selectedDay = pickedDay > lastDay ? lastDay : pickedDay;
  final next = DateTime(month.year, month.month, selectedDay);

  ref.read(visibleMonthProvider.notifier).state = month;
  ref.read(selectedDateProvider.notifier).state = next;
  ref.read(_monthNavigationDayProvider.notifier).remember(pickedDay, next);
}

void _moveVisibleRange(
  WidgetRef ref,
  CalendarViewMode viewMode,
  DateTime currentMonth,
  DateTime selectedDate,
  int delta,
) {
  switch (viewMode) {
    case CalendarViewMode.month:
      _setVisibleMonth(
        ref,
        DateTime(currentMonth.year, currentMonth.month + delta),
        selectedDate,
      );
    case CalendarViewMode.week:
      final next = shiftCalendarDateByDays(selectedDate, delta * 7);
      ref.read(selectedDateProvider.notifier).state = next;
      ref.read(visibleMonthProvider.notifier).state = DateTime(
        next.year,
        next.month,
      );
    case CalendarViewMode.day:
      final next = shiftCalendarDateByDays(selectedDate, delta);
      ref.read(selectedDateProvider.notifier).state = next;
      ref.read(visibleMonthProvider.notifier).state = DateTime(
        next.year,
        next.month,
      );
  }
}

/// Month, week and day in the header of a wide window.
class _DesignViewSwitch extends StatelessWidget {
  const _DesignViewSwitch({
    required this.selected,
    required this.height,
    required this.onSelected,
  });

  final CalendarViewMode? selected;
  final double height;
  final ValueChanged<CalendarViewMode> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context)!;
    final radius = height > 40 ? height / 2 : 10.0;
    return Container(
      height: height,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: tokens.field,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final mode in const [
            CalendarViewMode.month,
            CalendarViewMode.week,
            CalendarViewMode.day,
          ])
            Semantics(
              button: true,
              selected: mode == selected,
              child: Material(
                color: mode == selected ? tokens.accent : Colors.transparent,
                borderRadius: BorderRadius.circular(radius - 2),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('design-view-${mode.name}'),
                  onTap: () => onSelected(mode),
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 44),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    alignment: Alignment.center,
                    child: Text(
                      context.l10n.compactCalendarViewName(mode),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: mode == selected
                            ? FontWeight.w700
                            : FontWeight.w400,
                        color: mode == selected ? tokens.onAccent : tokens.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The other pages and actions of a desktop window too narrow for a side bar.
class _NarrowWindowMenu extends StatelessWidget {
  const _NarrowWindowMenu({required this.items});

  final List<(IconData, String, VoidCallback)> items;

  @override
  Widget build(BuildContext context) => PopupMenuButton<VoidCallback>(
    key: const ValueKey('narrow-window-menu'),
    tooltip: context.tr('더 보기'),
    icon: const Icon(Icons.more_horiz_rounded),
    onSelected: (action) => action(),
    itemBuilder: (context) => [
      for (final (icon, label, action) in items)
        PopupMenuItem(
          value: action,
          child: Row(
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 12),
              Flexible(child: Text(context.tr(label))),
            ],
          ),
        ),
    ],
  );
}
