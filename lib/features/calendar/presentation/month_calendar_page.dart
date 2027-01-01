import 'dart:async';
import '../../assistant/presentation/assistant_page.dart';
import '../../../core/notifications/briefing_inbox.dart';
import '../../../core/update/update_required_view.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:intl/intl.dart';

import '../../../core/time/calendar_clock.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/premium/premium_entitlement.dart';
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
import '../../ads/day_list_ad.dart';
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
import '../widgets/moving_selection.dart';
import '../widgets/page_motion.dart';
import '../widgets/schedule_timeline_view.dart';
import '../widgets/semester_rail.dart';
import '../../friends/application/invites.dart';
import '../../friends/application/received_service.dart';
import '../../friends/application/friends_service.dart';
import '../../friends/presentation/friends_page.dart';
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
import 'design_quick_view.dart';
import 'design_agenda_view.dart';
import 'design_search_page.dart';

enum _BottomCenterAction {
  quickAccess,
  calendar,
  timetable,
  imogi,
  friends,
  assistant,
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

  /// The open day sheet's own key; a sheet that is still closing keeps its old
  /// one.
  var _daySheetSurfaceKey = GlobalKey();
  final _calendarDragSurfaceKey = GlobalKey();
  // New for each visit: the page of the last one may still be fading out.
  var _timetableKey = GlobalKey<TimetablePageState>();
  final _eventSidebarSurfaceKey = GlobalKey();
  final _daySheetRevealsCalendar = ValueNotifier(false);
  Timer? _searchDebounce;
  StreamSubscription<void>? _widgetLaunchSubscription;
  Timer? _eventDragEdgeTimer;
  // null once resolved means the lookup failed (an empty list is a real answer).
  Future<List<CalendarEvent>?>? _searchResults;
  var _searchOpen = false;
  var _quickAccessSelected = false;
  var _timetableSelected = false;
  var _imogiSelected = false;
  var _friendsSelected = false;
  var _friendsKey = UniqueKey();
  var _assistantSelected = false;

  /// The page whose scrolling made the bottom bar low.
  final _lowBarOn = ValueNotifier<CalendarLineBarItem?>(null);

  /// Whether the bar was low before a page was swiped sideways.
  CalendarLineBarItem? _lowBeforeSwipe;
  var _swiping = false;

  /// Whether the other page was opened from the quick view.
  var _leftQuickView = false;

  /// The message a tapped notification asked for. A new key opens it there.
  BriefingRef? _assistantAt;
  var _assistantKey = UniqueKey();
  var _showAllDayScheduleEvents = true;
  var _eventDragActive = false;
  var _eventDragVisualActive = false;
  int? _eventDragEdgeDirection;
  ValueNotifier<BriefingRef?>? _tappedBriefing;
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
    ref.listenManual(pendingInviteProvider, (_, invite) {
      if (invite == null) return;
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _openInvite())
        ..scheduleFrame();
    }, fireImmediately: true);
    // So does a tap on a briefing; one may have started the app.
    final settings = ref.read(settingsRepositoryProvider);
    if (settings.digestAvailable) {
      _tappedBriefing = settings.briefingInbox.tapped
        ..addListener(_openTappedBriefing);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _openTappedBriefing(),
      );
    }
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
    _lowBarOn.dispose();
    _tappedBriefing?.removeListener(_openTappedBriefing);
    _searchDebounce?.cancel();
    _eventDragEdgeTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _daySheetRevealsCalendar.dispose();
    _agendaFold.dispose();
    _besideScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final storedSettings = ref.watch(appSettingsProvider);
    final settings = storedSettings;
    final month = ref.watch(visibleMonthProvider);
    final selectedDate = ref.watch(selectedDateProvider);
    final viewMode = ref.watch(calendarViewModeProvider);
    final shownItem = _assistantSelected
        ? CalendarLineBarItem.assistant
        : _friendsSelected
        ? CalendarLineBarItem.friends
        : _imogiSelected
        ? CalendarLineBarItem.imogi
        : _timetableSelected
        ? CalendarLineBarItem.timetable
        : _quickAccessSelected
        ? CalendarLineBarItem.quickView
        : _itemOf(viewMode);
    final onCalendarPage = !_timetableSelected && !_plainPageSelected;
    final repository = ref.watch(settingsRepositoryProvider);
    final assistantInbox = repository.digestAvailable
        ? repository.briefingInbox
        : null;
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
    // The wide layout: navigation at the side of a wide window,
    // and one row of controls above the calendar.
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
        !_plainPageSelected &&
        // The hours of a week need the whole width of a desktop window.
        !(sideBar &&
            !detailsBelow &&
            viewMode == CalendarViewMode.week &&
            settings.weekDayLayoutMode == WeekDayLayoutMode.schedule) &&
        (wide || showScheduleDaySidebar);
    // The month of the scroll design is a list of days itself.
    final agenda =
        DailyDesignTokens.of(context).design == DailyDesign.scroll &&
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

    final twoPaneDesign =
        DailyDesignTokens.of(context).design == DailyDesign.twoPane;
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
        !_plainPageSelected &&
        !ownPane &&
        windowSize.height >= 560;
    // What the views have in common depends on the design.
    final strip =
        usesDesignedDayLists(context) &&
        !twoPane &&
        (agenda ||
            viewMode == CalendarViewMode.day ||
            viewMode == CalendarViewMode.week &&
                settings.weekDayLayoutMode == WeekDayLayoutMode.list);
    final parts = {
      if (shownItem.isView) ...[
        if (strip) PagePart.strip,
        if (strip && agenda) PagePart.smallMonth,
        if (twoPane) PagePart.pane,
        if (twoPaneDesign && ownPane && usesDesignedDayLists(context)) ...[
          PagePart.pane,
          PagePart.fullPane,
        ],
        if (DailyDesignTokens.of(context).design == DailyDesign.rail)
          PagePart.rail,
      ],
    };
    // A view that slides out keeps its pane, so each view has its own keys.
    final paneView = twoPane ? viewMode : null;
    final onMonth =
        viewMode == CalendarViewMode.month &&
        !_quickAccessSelected &&
        !_timetableSelected &&
        !_plainPageSelected;
    if (onMonth) {
      // The month that was left is shown again only if it is still the same,
      // with its day list closed; else it opens as new.
      if (!_onMonth &&
          (month != _keptMonth ||
              agenda && selectedDate != _keptDate ||
              !(_monthPaneKeys.$1.currentState?.closed ?? true))) {
        _monthGeneration++;
        _monthPaneKeys = (GlobalKey(), GlobalKey());
      }
      _keptMonth = month;
      _keptDate = selectedDate;
    }
    _onMonth = onMonth;
    if (paneView != _paneView) {
      _paneView = paneView;
      final keys = paneView == CalendarViewMode.month
          ? _monthPaneKeys
          : (GlobalKey<DesignTwoPaneState>(), GlobalKey());
      _twoPaneKey = keys.$1;
      _dayPaneSurfaceKey = keys.$2;
    }
    // A short or wide window keeps its height for the calendar.
    final topScreen =
        !desktop &&
            viewMode == CalendarViewMode.month &&
            !_quickAccessSelected &&
            !_timetableSelected &&
            !_plainPageSelected &&
            windowSize.width < 600 &&
            windowSize.height >= 700
        ? settings.calendarTopScreen
        : CalendarTopScreen.off;

    final ownTimetable =
        (!desktop || sideBar) &&
        _timetableSelected &&
        timetableAvailable(settings.academicProfile);

    void addToPage() => ownTimetable
        ? _timetableKey.currentState?.addClass()
        : unawaited(openNewEventEditor(context, ref, selectedDate, settings));

    // The timetable has its own title and buttons.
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
      friendsSelected: _friendsSelected,
      assistantSelected: _assistantSelected,
      onSearchPressed: _toggleSearch,
      onTimetablePressed: () =>
          _selectBottomAction(_BottomCenterAction.timetable),
      onImogiPressed: () => _selectBottomAction(_BottomCenterAction.imogi),
      onFriendsPressed: () => _selectBottomAction(_BottomCenterAction.friends),
      onQuickAccessPressed: () {
        _timetableSelected = false;
        _imogiSelected = false;
        _friendsSelected = false;
        _assistantSelected = false;
        _closeSearch();
        setState(() => _quickAccessSelected = true);
      },
      onAssistantPressed: () =>
          _selectBottomAction(_BottomCenterAction.assistant),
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
    final hasFriends = ref.watch(friendsServiceProvider) != null;
    // The day pane has its own add button.
    final hasPane =
        !_quickAccessSelected &&
        onCalendarPage &&
        (twoPane || ownPane && twoPaneDesign);
    final bar = ValueListenableBuilder(
      valueListenable: _lowBarOn,
      builder: (context, lowOn, _) => CalendarLineBar(
        selected: shownItem,
        low: lowOn == shownItem || _eventDragActive,
        view: _quickAccessSelected || !onCalendarPage && _leftQuickView
            ? CalendarLineBarItem.quickView
            : _itemOf(viewMode),
        onSelected: (item) {
          _lowBarOn.value = null;
          item.isView && _leftQuickView
              ? _selectView(CalendarLineBarItem.quickView)
              : _selectPage(item);
        },
        onViewSelected: (view) {
          _lowBarOn.value = null;
          _selectView(view);
        },
        friends: hasFriends,
        assistantInbox: assistantInbox,
        addLabel: ownTimetable ? '수업 추가' : '일정 추가',
        onAdd: hasPane || !ownTimetable && !onCalendarPage
            ? null
            : () {
                _lowBarOn.value = null;
                addToPage();
              },
      ),
    );
    final page = Scaffold(
      key: _scaffoldKey,
      // The friend page is a list of cards on this colour.
      backgroundColor: _friendsSelected
          ? DailyUi.pageBackground(context)
          : null,
      body: Listener(
        key: const ValueKey('calendar-page-pointer-listener'),
        behavior: HitTestBehavior.translucent,
        onPointerMove: _handleEventDragPointerMove,
        onPointerUp: (_) => _finishEventDragPointer(),
        onPointerCancel: (_) => _finishEventDragPointer(),
        child: SafeArea(
          top: topScreen == CalendarTopScreen.off || (!desktop && _searchOpen),
          // The day below an upright tablet's calendar fills the bottom inset.
          bottom: desktop && !(detailsBelow && showStableEventSidebar),
          child: Stack(
            children: [
              _WithSideBar(
                sideBar: sideBar
                    ? CalendarSideBar(
                        selected: shownItem,
                        onSelected: _selectPage,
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
                child: _UnderLineBar(
                  bar: desktop ? null : bar,
                  children: [
                    // Across the side pane too: the buttons at its end must not
                    // move when the pane opens or closes.
                    if (!ownTimetable) header,
                    Expanded(
                      child: _WithoutTopInset(
                        child: Flex(
                          direction: detailsBelow
                              ? Axis.vertical
                              : Axis.horizontal,
                          children: [
                            Expanded(
                              key: _calendarDragSurfaceKey,
                              child: _CalendarBottomInset(
                                // The day below already fills the inset.
                                bottom: !desktop
                                    ? CalendarLineBar.insetOf(context)
                                    : detailsBelow && showStableEventSidebar
                                    ? 0
                                    : null,
                                onScroll: (scroll) =>
                                    _handleCalendarScroll(scroll, shownItem),
                                child: _OrderedCalendarSwitcher(
                                  item: shownItem,
                                  parts: parts,
                                  sideOf: (from, to) => calendarPageSide(
                                    context,
                                    from: from,
                                    to: to,
                                    wide: desktop,
                                  ),
                                  keep: onMonth ? _monthGeneration : null,
                                  child: _assistantSelected
                                      ? AssistantView(
                                          key: _assistantKey,
                                          at: _assistantAt,
                                        )
                                      : _friendsSelected
                                      ? FriendsPage(
                                          key: _friendsKey,
                                          embedded: true,
                                        )
                                      : _imogiSelected
                                      ? const ImogiPage()
                                      : _timetableSelected
                                      ? UpdateRequiredGate(
                                          child: AcademicFeatureGate(
                                            child: TimetablePage(
                                              key: _timetableKey,
                                            ),
                                          ),
                                        )
                                      : _AndroidTabletCalendarFrame(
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
                                                          turnAxis:
                                                              pageTurnAxis(
                                                                settings,
                                                              ),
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
                                                              ) => DesignQuickView(
                                                                settings:
                                                                    settings,
                                                                query:
                                                                    searchQuery,
                                                                month:
                                                                    pageMonth,
                                                              ),
                                                        ),
                                                      ),
                                                      if (_searchOpen &&
                                                          desktop)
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
                                                        _searchOpen && desktop,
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
                                  color: DailyDesignTokens.of(context).group,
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
                                          ? DailyDesignTokens.of(context).group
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
                  ],
                ),
              ),
              if (!desktop && _searchOpen)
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

  /// For the day beside the shown one, which must not move the sheet it is in.
  final _besideScroll = ScrollController();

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
      builder: (_, delta) => week(delta),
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

  /// The month stays while other pages are shown (#1871).
  var _onMonth = false;
  var _monthGeneration = 0;
  DateTime? _keptMonth;
  DateTime? _keptDate;
  var _monthPaneKeys = (GlobalKey<DesignTwoPaneState>(), GlobalKey());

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
    Widget compact({required bool week, DateTime? of, int weeks = 0}) =>
        CalendarCompactMonth(
          month: of ?? month,
          selectedDate: shiftCalendarDateByDays(selectedDate, weeks * 7),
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
              turnAxis: pageTurnAxis(settings),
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
        builder: (_, delta) => compact(week: true, weeks: delta),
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
                builder: (_, delta) {
                  final day = shiftCalendarDateByDays(selectedDate, delta);
                  return EventDetailsPanel(
                    date: day,
                    events: calendarEventsForDay(
                      filterVisibleCalendarEvents(
                        eventsAsync.value ?? const [],
                        settings,
                        searchQuery,
                      ),
                      day,
                    ),
                    scrollController: delta == 0 ? controller : _besideScroll,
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
                  );
                },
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

  void _selectCalendarView(CalendarViewMode viewMode) {
    if (_timetableSelected || _plainPageSelected) {
      setState(
        () => _timetableSelected = _imogiSelected = _friendsSelected =
            _assistantSelected = false,
      );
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
  }

  void _openDateFromSideBar(DateTime date) {
    if (_timetableSelected || _plainPageSelected || _quickAccessSelected) {
      _selectCalendarView(ref.read(calendarViewModeProvider));
    }
    ref.read(selectedDateProvider.notifier).state = date;
    ref.read(visibleMonthProvider.notifier).state = DateTime(
      date.year,
      date.month,
    );
    ref.read(_monthNavigationDayProvider.notifier).forget();
  }

  /// Going on in a page lowers the bottom bar and going back raises it. A swipe
  /// to the side has no way back, so it lowers the bar only while it lasts.
  void _handleCalendarScroll(
    UserScrollNotification scroll,
    CalendarLineBarItem on,
  ) {
    final direction = scroll.direction;
    if (scroll.metrics.axis == Axis.horizontal) {
      final swiping = direction != ScrollDirection.idle;
      if (swiping == _swiping) return;
      _swiping = swiping;
      if (swiping) _lowBeforeSwipe = _lowBarOn.value;
      _lowBarOn.value = swiping ? on : _lowBeforeSwipe;
      return;
    }
    if (direction == ScrollDirection.idle) return;
    final ahead = scroll.metrics.axisDirection == AxisDirection.up
        ? direction == ScrollDirection.forward
        : direction == ScrollDirection.reverse;
    if (!ahead) {
      _lowBarOn.value = null;
    } else if (scroll.metrics.maxScrollExtent >
        scroll.metrics.minScrollExtent) {
      _lowBarOn.value = on;
    }
  }

  static CalendarLineBarItem _itemOf(CalendarViewMode mode) => switch (mode) {
    CalendarViewMode.month => CalendarLineBarItem.month,
    CalendarViewMode.week => CalendarLineBarItem.week,
    CalendarViewMode.day => CalendarLineBarItem.day,
  };

  /// A view picked in the menu of the calendar button.
  void _selectView(CalendarLineBarItem item) => switch (item) {
    CalendarLineBarItem.month => _selectCalendarView(CalendarViewMode.month),
    CalendarLineBarItem.week => _selectCalendarView(CalendarViewMode.week),
    CalendarLineBarItem.day => _selectCalendarView(CalendarViewMode.day),
    _ => _selectPage(item),
  };

  void _selectPage(CalendarLineBarItem item) {
    switch (item) {
      case CalendarLineBarItem.month ||
          CalendarLineBarItem.week ||
          CalendarLineBarItem.day:
        // The calendar opens in the view it was left in.
        _selectCalendarView(ref.read(calendarViewModeProvider));
      case CalendarLineBarItem.quickView:
        _selectBottomAction(_BottomCenterAction.quickAccess);
      case CalendarLineBarItem.timetable:
        _selectBottomAction(_BottomCenterAction.timetable);
      case CalendarLineBarItem.imogi:
        _selectBottomAction(_BottomCenterAction.imogi);
      case CalendarLineBarItem.friends:
        _selectBottomAction(_BottomCenterAction.friends);
      case CalendarLineBarItem.assistant:
        _selectBottomAction(_BottomCenterAction.assistant);
    }
  }

  void _selectBottomAction(_BottomCenterAction action) {
    if (!_timetableSelected && !_plainPageSelected) {
      _leftQuickView = _quickAccessSelected;
    }
    if (action != _BottomCenterAction.timetable && _timetableSelected) {
      setState(() => _timetableSelected = false);
    }
    if (action != _BottomCenterAction.imogi && _imogiSelected) {
      setState(() => _imogiSelected = false);
    }
    if (action != _BottomCenterAction.friends && _friendsSelected) {
      setState(() => _friendsSelected = false);
    }
    if (action != _BottomCenterAction.assistant && _assistantSelected) {
      setState(() => _assistantSelected = false);
    }
    switch (action) {
      case _BottomCenterAction.assistant:
        _closeSearch();
        _dismissDaySheet();
        setState(() {
          if (!_assistantSelected) _assistantAt = null;
          _assistantSelected = true;
          _quickAccessSelected = false;
        });
      case _BottomCenterAction.friends:
        _closeSearch();
        _dismissDaySheet();
        setState(() {
          _friendsSelected = true;
          _quickAccessSelected = false;
        });
      case _BottomCenterAction.imogi:
        _closeSearch();
        _dismissDaySheet();
        setState(() {
          _imogiSelected = true;
          _quickAccessSelected = false;
        });
      case _BottomCenterAction.timetable:
        _closeSearch();
        _dismissDaySheet();
        setState(() {
          if (!_timetableSelected) _timetableKey = GlobalKey();
          _timetableSelected = true;
          _quickAccessSelected = false;
        });
      case _BottomCenterAction.quickAccess:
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

  bool get _plainPageSelected =>
      _imogiSelected || _friendsSelected || _assistantSelected;

  void _openTappedBriefing() {
    final at = _tappedBriefing?.value;
    if (!mounted || at == null) return;
    _tappedBriefing!.value = null;
    _closeRoutesAbove();
    _selectBottomAction(_BottomCenterAction.assistant);
    setState(() {
      _assistantAt = at;
      _assistantKey = UniqueKey();
    });
  }

  /// Closes a page or sheet opened over the calendar (settings, details).
  /// Like a back press, but a route that refuses to pop stays open.
  void _closeRoutesAbove() {
    final calendarRoute = ModalRoute.of(context);
    if (calendarRoute == null || calendarRoute.isCurrent) return;
    Navigator.of(context).popUntil(
      (route) =>
          route == calendarRoute ||
          route.popDisposition == RoutePopDisposition.doNotPop,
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
    _closeRoutesAbove();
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

  /// Shows the friend page anew: it uses the invitation that opened the app.
  void _openInvite() {
    if (!mounted) return;
    _closeRoutesAbove();
    _selectBottomAction(_BottomCenterAction.friends);
    setState(() => _friendsKey = UniqueKey());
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
                  builder: (_, delta) {
                    final day = shiftCalendarDateByDays(shownDate, delta);
                    return EventDetailsPanel(
                      key: delta == 0 ? surfaceKey : null,
                      // The scaffold takes the inset away from its sheets.
                      adBelow: MediaQuery.paddingOf(this.context).bottom,
                      date: day,
                      // Opening events belong to the opening date only; other dates
                      // wait for their own live query instead of showing stale items.
                      events: DateUtils.isSameDay(day, date)
                          ? events
                          : const <CalendarEvent>[],
                      prefetchAdjacentDays: true,
                      scrollController: delta == 0
                          ? scrollController
                          : _besideScroll,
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
                    );
                  },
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
/// to the next day, right swipe to the previous day. The day beside the shown
/// one moves with it.
class _DaySheetSwipeNavigator extends StatefulWidget {
  const _DaySheetSwipeNavigator({
    required this.enabled,
    required this.onDayDelta,
    required this.builder,
  });

  static const minDistance = 56.0;
  static const minVelocity = 320.0;

  final bool Function() enabled;
  final ValueChanged<int> onDayDelta;

  /// Builds what is shown (0), or its neighbour (-1 or 1) during a move.
  final Widget Function(BuildContext context, int delta) builder;

  @override
  State<_DaySheetSwipeNavigator> createState() =>
      _DaySheetSwipeNavigatorState();
}

class _DaySheetSwipeNavigatorState extends State<_DaySheetSwipeNavigator>
    with SingleTickerProviderStateMixin {
  // Horizontal content offset in logical pixels: follows the finger, then
  // goes on until the neighbour is in place.
  late final _offset = AnimationController.unbounded(vsync: this)
    ..addListener(_showBeside);
  // What the days have in common, such as an opened card.
  final _bucket = PageStorageBucket();
  var _beside = 0;
  var _dx = 0.0;
  var _pending = 0;
  var _target = 0.0;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _showBeside() {
    final beside = -_offset.value.sign.toInt();
    if (beside != _beside) setState(() => _beside = beside);
  }

  /// Makes the neighbour the shown day where it is on the screen: at rest once
  /// the move has ended, still off its place when a new gesture cut it short.
  void _commitPending() {
    final delta = _pending;
    if (delta == 0) return;
    _pending = 0;
    _offset.value -= _target;
    widget.onDayDelta(delta);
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
    _pending = delta;
    _target = -delta * width;
    try {
      await _offset
          .animateTo(
            _target,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          )
          .orCancel;
    } on TickerCanceled {
      return;
    }
    _commitPending();
  }

  void _settle() {
    // A canceled gesture during the move (e.g. a vertical scroll won the
    // arena) must not cancel the requested day change; let it finish.
    if (_pending != 0 || _offset.value == 0) return;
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
    _commitPending();
  }

  void _update(DragUpdateDetails details) {
    final delta = details.primaryDelta ?? 0;
    _dx += delta;
    if (widget.enabled() && !MediaQuery.disableAnimationsOf(context)) {
      // There is only one day on each side.
      final width = context.size?.width ?? 0;
      _offset.value = (_offset.value + delta).clamp(-width, width);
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
        child: ClipRect(
          clipBehavior: _beside == 0 ? Clip.none : Clip.hardEdge,
          child: AnimatedBuilder(
            animation: _offset,
            builder: (context, child) => Transform.translate(
              key: const ValueKey('day-sheet-swipe-offset'),
              offset: Offset(_offset.value, 0),
              child: child,
            ),
            child: PageStorage(
              bucket: _bucket,
              child: Stack(
                fit: StackFit.passthrough,
                clipBehavior: Clip.none,
                children: [
                  // Sliding must not repaint the whole schedule list every
                  // frame.
                  RepaintBoundary(child: widget.builder(context, 0)),
                  if (_beside != 0)
                    Positioned.fill(
                      key: ValueKey('day-sheet-swipe-beside-$_beside'),
                      child: FractionalTranslation(
                        translation: Offset(_beside.toDouble(), 0),
                        child: IgnorePointer(
                          child: ExcludeSemantics(
                            child: RepaintBoundary(
                              child: DayListAdScope(
                                inSight: false,
                                child: widget.builder(context, _beside),
                              ),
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
    );
  }
}

/// Slides between the pages, told apart by [item]: the new page comes from the
/// side its button is on, and pushes the old one away. A page with a [keep]
/// token is hidden instead of removed when it leaves, and comes back as it was
/// while the token is the same: building the month again takes several frames
/// (#1871).
class _OrderedCalendarSwitcher extends StatefulWidget {
  const _OrderedCalendarSwitcher({
    required this.item,
    required this.parts,
    required this.sideOf,
    required this.child,
    this.keep,
  });

  final CalendarLineBarItem item;

  /// What the page has in common with some of the others.
  final Set<PagePart> parts;

  /// Where the button of a page is, seen from the button of another.
  final AxisDirection Function(CalendarLineBarItem from, CalendarLineBarItem to)
  sideOf;
  final Object? keep;
  final Widget child;

  @override
  State<_OrderedCalendarSwitcher> createState() =>
      _OrderedCalendarSwitcherState();
}

class _SwitcherPage {
  _SwitcherPage(this.id, _OrderedCalendarSwitcher widget, this.controller)
    : item = widget.item,
      parts = widget.parts,
      keep = widget.keep,
      child = widget.child;

  final int id;
  final CalendarLineBarItem item;
  final Object? keep;
  final AnimationController controller;

  /// Those of the page as last shown, and those that stay during this move.
  Set<PagePart> parts;
  var shared = const <PagePart>{};

  /// See [PageMotion.folds].
  var folds = false;

  /// What the page last showed; a hidden page is not told of changes.
  Widget child;
  var hidden = false;
  var scrolling = false;

  /// The height of the pages and [lowerIn] when it began to move.
  double? _heightBefore;
  var _lowerBefore = 0.0;

  late final progress = controller.drive(
    CurveTween(curve: calendarPageMoveCurve),
  );

  /// How much higher the pages are now, in a space [height] high.
  double grownIn(double height) => height - (_heightBefore ?? height);

  /// A header that gets lower or higher moves the upper end of the pages.
  /// This is how much lower the page was before that.
  double liftIn(double height) => _lowerBefore + grownIn(height);

  double lowerIn(double height) => liftIn(height) * (1 - progress.value);

  /// In parts of the size of the page.
  late Animation<Offset> position = _between(Offset.zero, Offset.zero);

  Animation<Offset> _between(Offset from, Offset to) => controller.drive(
    Tween(begin: from, end: to).chain(CurveTween(curve: calendarPageMoveCurve)),
  );

  void move(Offset from, Offset to, {double? height, double lower = 0}) {
    _heightBefore = height;
    _lowerBefore = lower;
    position = _between(from, to);
    controller.forward(from: 0);
  }
}

class _OrderedCalendarSwitcherState extends State<_OrderedCalendarSwitcher>
    with TickerProviderStateMixin {
  var _nextId = 0;

  /// The page shown is the last one.
  final _pages = <_SwitcherPage>[];

  @override
  void initState() {
    super.initState();
    _pages.add(_newPage());
  }

  @override
  void dispose() {
    for (final page in _pages) {
      page.controller.dispose();
    }
    super.dispose();
  }

  _SwitcherPage _newPage() {
    final page = _SwitcherPage(
      _nextId++,
      widget,
      AnimationController(
        vsync: this,
        duration: calendarPageMoveDuration,
        value: 1,
      ),
    );
    page.controller.addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      if (page != _pages.last) {
        setState(() => _leave(page));
      } else if (page.shared.isNotEmpty) {
        setState(() => page.shared = const {});
      }
    });
    return page;
  }

  void _leave(_SwitcherPage page) {
    page.shared = const {};
    // A page that stops in the middle of a scroll would go on with it.
    if (page.keep != null && !page.scrolling && page.item != _pages.last.item) {
      page.hidden = true;
    } else {
      _remove(page);
    }
  }

  void _remove(_SwitcherPage page) {
    _pages.remove(page);
    // Its animation is still telling its listeners, or the tree is still using
    // it in this frame.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => page.controller.dispose(),
    );
  }

  @override
  void didUpdateWidget(covariant _OrderedCalendarSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    final last = _pages.last;
    final item = widget.item;
    if (item == last.item) {
      last
        ..child = widget.child
        ..parts = widget.parts;
      return;
    }
    for (final page in [..._pages]) {
      if (page.hidden && page.item == item && page.keep != widget.keep) {
        _remove(page);
      }
    }
    final index = _pages.indexWhere(
      (page) => page.item == item && page.keep == widget.keep,
    );
    final next = index < 0 ? _newPage() : _pages.removeAt(index);
    // A page still on its way out turns around where it is.
    final onScreen = index >= 0 && !next.hidden;
    // A page already on its way goes on as a whole or in pieces, as it was.
    final common = last.controller.isAnimating ? last.shared : last.parts;
    if (!last.controller.isAnimating) {
      last.shared = common.intersection(widget.parts);
    }
    if (!onScreen) next.shared = common.intersection(widget.parts);
    last.folds = next.folds =
        last.parts.contains(PagePart.smallMonth) !=
        widget.parts.contains(PagePart.smallMonth);
    _pages.add(
      next
        ..child = widget.child
        ..parts = widget.parts
        ..hidden = false,
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      next
        ..position = const AlwaysStoppedAnimation(Offset.zero)
        ..shared = const {};
      for (final page in [..._pages]) {
        if (page != next && !page.hidden) _leave(page);
      }
      return;
    }
    final side = switch (widget.sideOf(last.item, item)) {
      AxisDirection.left => const Offset(-1, 0),
      AxisDirection.right => const Offset(1, 0),
      AxisDirection.up => const Offset(0, -1),
      AxisDirection.down => const Offset(0, 1),
    };
    double? height;
    var lower = 0.0;
    if (context.findRenderObject() case RenderBox(hasSize: true, :final size)) {
      // Elsewhere the day list below the pages changes their height.
      if (usesDesignedDayLists(context)) {
        height = size.height;
        lower = last.lowerIn(size.height);
      }
    }
    last.move(last.position.value, -side, height: height, lower: lower);
    next.move(
      onScreen ? next.position.value : side,
      Offset.zero,
      height: height,
      lower: lower,
    );
  }

  /// What a leaving page has in common with the new one fades above it. But a
  /// list that grows and a small month that opens are above the leaving page.
  bool get _newestBelow {
    final page = _pages.last;
    return page.shared.isNotEmpty &&
        !(page.folds && page.parts.contains(PagePart.smallMonth)) &&
        !(page.parts.contains(PagePart.fullPane) &&
            !page.shared.contains(PagePart.fullPane));
  }

  @override
  Widget build(BuildContext context) {
    final below = _newestBelow;
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, box) => Stack(
          key: const ValueKey('calendar-content-switcher'),
          fit: StackFit.expand,
          children: [
            if (below) _slide(_pages.last, box.biggest),
            for (final page in _pages)
              if (page != _pages.last || !below) _slide(page, box.biggest),
          ],
        ),
      ),
    );
  }

  Widget _slide(_SwitcherPage page, Size size) {
    final height = size.height;
    final entering = page == _pages.last;
    final inPieces = page.shared.isNotEmpty;
    return Offstage(
      key: ValueKey('calendar-page-${page.id}'),
      offstage: page.hidden,
      child: TickerMode(
        enabled: !page.hidden,
        child: ExcludeFocus(
          excluding: page.hidden,
          child: AnimatedBuilder(
            animation: page.controller,
            builder: (context, child) => Transform.translate(
              offset: Offset(
                0,
                inPieces
                    ? page.lowerIn(height)
                    : entering
                    ? 0
                    : page.liftIn(height),
              ),
              child: child,
            ),
            child: SlideTransition(
              position: inPieces
                  ? const AlwaysStoppedAnimation(Offset.zero)
                  : page.position,
              // Moving the layer must not repaint the complete quick-view or
              // timetable surface at every display tick (120/144 Hz on
              // desktop).
              child: RepaintBoundary(
                key: ValueKey(page.item),
                // Showing or hiding the day sidebar changes the width: only the
                // arriving page takes the new one.
                child: _KeepSizeWhileLeaving(
                  leaving: !entering,
                  child: IgnorePointer(
                    ignoring: !entering,
                    child: PageMotion(
                      offset: page.position,
                      shared: page.shared,
                      leaving: !entering,
                      width: size.width,
                      progress: page.progress,
                      lift: page.liftIn(height),
                      grown: entering ? 0 : page.grownIn(height),
                      folds: page.folds && inPieces,
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (notification) {
                          if (notification is ScrollStartNotification) {
                            page.scrolling = true;
                          } else if (notification is ScrollEndNotification) {
                            page.scrolling = false;
                          }
                          return false;
                        },
                        child: page.child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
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
              final hidden = !widget.visible && _controller.isDismissed;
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
                      offstage: hidden,
                      child: DayListAdScope(
                        inSight: !hidden,
                        child: IgnorePointer(
                          ignoring: !widget.visible,
                          child: Opacity(opacity: factor, child: child),
                        ),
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
/// The page, with the bottom bar of a phone floating over its end.
class _UnderLineBar extends StatelessWidget {
  const _UnderLineBar({required this.bar, required this.children});

  final Widget? bar;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: Column(children: children)),
      if (bar case final bar?)
        Positioned(left: 0, right: 0, bottom: 0, child: bar),
    ],
  );
}

/// Tells the page how much of its end is covered, unless [bottom] is null, and
/// reports its scrolling.
class _CalendarBottomInset extends StatelessWidget {
  const _CalendarBottomInset({
    required this.bottom,
    required this.onScroll,
    required this.child,
  });

  final double? bottom;
  final ValueChanged<UserScrollNotification> onScroll;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(padding: media.padding.copyWith(bottom: bottom)),
      child: NotificationListener<UserScrollNotification>(
        onNotification: (scroll) {
          onScroll(scroll);
          return false;
        },
        child: AdsClearOf(bottom: bottom ?? 0, child: child),
      ),
    );
  }
}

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
    required this.friendsSelected,
    required this.assistantSelected,
    required this.onSearchPressed,
    required this.onQuickAccessPressed,
    required this.onTimetablePressed,
    required this.onImogiPressed,
    required this.onFriendsPressed,
    required this.onAssistantPressed,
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
  final bool friendsSelected;
  final bool assistantSelected;
  final VoidCallback onSearchPressed;
  final VoidCallback onQuickAccessPressed;
  final VoidCallback onTimetablePressed;
  final VoidCallback onImogiPressed;
  final VoidCallback onFriendsPressed;
  final VoidCallback onAssistantPressed;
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
          ref.watch(premiumControllerProvider).allows(PremiumFeature.lms) &&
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
    final assistant = [
      // The side bar and the bottom bar have their own.
      if (desktop &&
          calendarSideBarWidth(context) == 0 &&
          ref.watch(settingsRepositoryProvider).digestAvailable)
        AssistantButton(size: actionSize, onPressed: onAssistantPressed),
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
    void moveVisibleRange(int delta) => _moveVisibleRange(
      ref,
      quickAccessSelected ? CalendarViewMode.month : viewMode,
      month,
      selectedDate,
      delta,
    );
    final listedIds = {for (final item in settings.categories) item.id};
    final unlisted = settings.hiddenCategoryIds.every(listedIds.contains)
        ? const <EventCategory>[]
        : [
            ...?ref.watch(unlistedCategoriesProvider).value,
            ...ref.watch(friendCategoriesProvider),
          ];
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
    final pageSelected =
        timetableSelected ||
        imogiSelected ||
        friendsSelected ||
        assistantSelected;

    if (desktop) {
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
                backgroundColor: DailyDesignTokens.of(context).soft,
                foregroundColor: DailyDesignTokens.of(context).ink,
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
          if (!pageSelected) ...[...lmsActions, ...assistant],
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
                if (ref.watch(friendsServiceProvider) != null)
                  (friendsIcon, '친구', onFriendsPressed),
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
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
          ...utilityActions.take(2),
          ...lmsActions,
        ],
        utilityActions.last,
      ],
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

  /// The month or page name and [actions].
  Widget _lineHeader(
    BuildContext context,
    WidgetRef ref, {
    required String label,
    required String locale,
    required bool fullDay,
    required List<Widget> actions,
  }) {
    final pageSelected =
        timetableSelected ||
        imogiSelected ||
        friendsSelected ||
        assistantSelected;
    final design = DailyDesignTokens.of(context).design;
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
                context.tr(
                  assistantSelected
                      ? 'Daily 비서'
                      : friendsSelected
                      ? '친구'
                      : imogiSelected
                      ? '잊모기'
                      : '시간표',
                ),
                key: ValueKey(
                  assistantSelected
                      ? 'assistant-primary-title'
                      : friendsSelected
                      ? 'friends-primary-title'
                      : imogiSelected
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
          // The pages keep their size when the title is scaled down or changes.
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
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
      DailyDesignTokens.of(context).design,
      Brightness.dark,
    );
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
    final picked = await showDesignMonthPicker(
      context,
      month,
      left: calendarSideBarWidth(context),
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
      backgroundColor: tokens.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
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
              final unlisted = [
                ...?sheetRef.watch(unlistedCategoriesProvider).value,
                ...sheetRef.watch(friendCategoriesProvider),
              ];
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
              return Padding(
                padding: EdgeInsets.only(bottom: viewInsets.bottom),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  child: _DesignFilterList(
                    queryController: queryController,
                    onQueryChanged: setQuery,
                    ddayOnly: shown('dday', live.calendarDdayOnly),
                    onDdayOnlyChanged: setDdayOnly,
                    showHolidays: shown('holidays', live.calendarShowHolidays),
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

/// The display options: every choice is a row with a switch.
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
    final tokens = DailyDesignTokens.of(context);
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
    final tokens = DailyDesignTokens.of(context);
    final radius = height > 40 ? height / 2 : 10.0;
    return Container(
      height: height,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: tokens.field,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: MovingSelection<CalendarViewMode>(
        selected: selected,
        look: (_) => (color: tokens.accent, radius: radius - 2),
        builder: (context, keyOf) => Row(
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
                  key: keyOf(mode),
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(radius - 2),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('design-view-${mode.name}'),
                    onTap: () => onSelected(mode),
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      alignment: Alignment.center,
                      child: AnimatedDefaultTextStyle(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : calendarPageMoveDuration,
                        curve: calendarPageMoveCurve,
                        style: DefaultTextStyle.of(context).style.copyWith(
                          fontSize: 15,
                          fontWeight: mode == selected
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: mode == selected
                              ? tokens.onAccent
                              : tokens.ink,
                        ),
                        child: Text(context.l10n.compactCalendarViewName(mode)),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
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
