import 'dart:math' as math;
import 'dart:ui' as ui show ImageFilter;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/notifications/briefing_inbox.dart';
import '../../../core/theme/daily_design.dart';
import '../../assistant/presentation/assistant_page.dart';
import '../../friends/presentation/friends_page.dart';
import '../../imogi/presentation/imogi_tab_icon.dart';
import 'moving_selection.dart';

/// The pages, in the order of their buttons in the bottom bar. The views and the
/// quick view share the calendar button, in the order of its menu.
enum CalendarLineBarItem {
  timetable,
  imogi,
  month,
  week,
  day,
  quickView,
  friends,
  assistant;

  bool get isView => this == month || this == week || this == day;

  /// The button of the page in the side bar: every calendar view is the
  /// calendar.
  CalendarLineBarItem get page => isView ? month : this;
}

const _views = [
  (CalendarLineBarItem.month, '월간'),
  (CalendarLineBarItem.week, '주간'),
  (CalendarLineBarItem.day, '일간'),
  (CalendarLineBarItem.quickView, '빠른 보기'),
];

/// Bottom navigation of a phone: the calendar and the other pages in one floating
/// bar, and a separate button that adds an event.
class CalendarLineBar extends StatefulWidget {
  const CalendarLineBar({
    super.key,
    required this.selected,
    required this.view,
    required this.onSelected,
    this.friends = false,
    required this.onViewSelected,
    this.low = false,
    this.assistantInbox,
    this.onAdd,
    this.addLabel = '일정 추가',
  });

  /// The page shown.
  final CalendarLineBarItem selected;

  /// The view of the calendar, also while another page is shown: its button
  /// has the name.
  final CalendarLineBarItem view;

  /// Another page was picked; for the calendar, the view it was left in.
  final ValueChanged<CalendarLineBarItem> onSelected;

  /// Whether this build has friends.
  final bool friends;

  /// Picked in the menu of the calendar button.
  final ValueChanged<CalendarLineBarItem> onViewSelected;

  /// Only the icons, in less height, while the page under it is in use.
  final bool low;

  /// Null in a build without the assistant.
  final BriefingInbox? assistantInbox;

  /// Null on pages that have their own add button.
  final VoidCallback? onAdd;
  final String addLabel;

  static const _height = 62.0;
  static const _lowHeight = 48.0;
  static const _margin = EdgeInsets.fromLTRB(12, 4, 12, 0);
  static const _safeArea = EdgeInsets.only(bottom: 10);

  /// How much of the end of the page the bar covers.
  static double insetOf(BuildContext context) =>
      _height +
      _margin.vertical +
      math.max(_safeArea.bottom, MediaQuery.paddingOf(context).bottom);

  @override
  State<CalendarLineBar> createState() => _CalendarLineBarState();
}

class _CalendarLineBarState extends State<CalendarLineBar> {
  List<(CalendarLineBarItem, IconData, String)> get _pages => [
    (CalendarLineBarItem.timetable, Icons.school_outlined, '시간표'),
    (CalendarLineBarItem.imogi, imogiIcon, '잊모기'),
    (CalendarLineBarItem.month, Icons.calendar_month_outlined, '캘린더'),
    if (widget.friends) (CalendarLineBarItem.friends, friendsIcon, '친구'),
    if (widget.assistantInbox != null)
      (CalendarLineBarItem.assistant, assistantIcon, 'AI'),
  ];

  final _calendarButton = GlobalKey();

  /// The button of the page shown.
  CalendarLineBarItem get _current =>
      widget.selected == CalendarLineBarItem.quickView
      ? CalendarLineBarItem.month
      : widget.selected.page;

  Future<void> _openViews() async {
    final box =
        _calendarButton.currentContext!.findRenderObject()! as RenderBox;
    final shown = box.localToGlobal(Offset.zero) & box.size;
    // The menu stays above the bar at its full height.
    final button = Rect.fromLTRB(
      shown.left,
      math.min(shown.top, shown.bottom - (CalendarLineBar._height - 8)),
      shown.right,
      shown.bottom,
    );
    final view = await showGeneralDialog<CalendarLineBarItem>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      transitionBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (_, _, _) =>
          _ViewMenu(button: button, selected: widget.view),
    );
    if (view == null || !mounted) return;
    if (view != widget.view || _current != CalendarLineBarItem.month) {
      widget.onViewSelected(view);
    }
  }

  /// Item under a finger that slides along the bar.
  CalendarLineBarItem? _dragItem;

  void _drag(double dx, double width) {
    final pages = _pages;
    final page = (width - 12) / pages.length;
    final item = pages[((dx - 6) / page).floor().clamp(0, pages.length - 1)].$1;
    if (item != _dragItem) setState(() => _dragItem = item);
  }

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: widget.low ? 0 : 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200),
    curve: Curves.easeOutCubic,
    builder: (context, names, _) => _bar(context, names),
  );

  /// [names] is how much of the names below the icons is shown.
  Widget _bar(BuildContext context, double names) {
    final tokens = DailyDesignTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final height = lerpDouble(
      CalendarLineBar._lowHeight,
      CalendarLineBar._height,
      names,
    )!;
    final round = BorderRadius.circular(height / 2);
    final shown = _dragItem ?? _current;
    final shadow = [
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? 0.5 : 0.16),
        blurRadius: 20,
        offset: const Offset(0, 6),
      ),
    ];
    return SafeArea(
      top: false,
      minimum: CalendarLineBar._safeArea,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: CalendarLineBar._margin,
            child: Row(
              children: [
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: round,
                      boxShadow: shadow,
                    ),
                    child: ClipRRect(
                      borderRadius: round,
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: Container(
                          key: const ValueKey('calendar-bottom-bar'),
                          height: height,
                          decoration: BoxDecoration(
                            color: tokens.surface.withValues(alpha: 0.86),
                            borderRadius: round,
                            border: Border.all(
                              color: dark
                                  ? const Color(0x33ffffff)
                                  : const Color(0xf2ffffff),
                            ),
                          ),
                          child: LayoutBuilder(
                            builder: (context, constraints) => GestureDetector(
                              key: const ValueKey('bottom-mode-switcher'),
                              behavior: HitTestBehavior.opaque,
                              onHorizontalDragStart: (details) => _drag(
                                details.localPosition.dx,
                                constraints.maxWidth,
                              ),
                              onHorizontalDragUpdate: (details) => _drag(
                                details.localPosition.dx,
                                constraints.maxWidth,
                              ),
                              onHorizontalDragCancel: () =>
                                  setState(() => _dragItem = null),
                              onHorizontalDragEnd: (_) {
                                final item = _dragItem;
                                setState(() => _dragItem = null);
                                if (item != null && item != _current) {
                                  widget.onSelected(item);
                                }
                              },
                              child: _items(context, tokens, shown, names),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.onAdd != null) ...[
                  const SizedBox(width: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: round,
                      boxShadow: shadow,
                    ),
                    child: IconButton.filled(
                      key: const ValueKey('calendar-add-event'),
                      tooltip: context.tr(widget.addLabel),
                      onPressed: widget.onAdd,
                      style: IconButton.styleFrom(
                        backgroundColor: tokens.accent,
                        foregroundColor: tokens.onAccent,
                        fixedSize: Size(CalendarLineBar._height, height),
                        minimumSize: Size.zero,
                        padding: EdgeInsets.zero,
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.add_rounded, size: 28),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _items(
    BuildContext context,
    DailyDesignTokens tokens,
    CalendarLineBarItem shown,
    double names,
  ) => MovingSelection<CalendarLineBarItem>(
    selected: shown,
    look: (_) => (color: tokens.soft, radius: 27),
    builder: (context, keyOf) => Row(
      children: [
        const SizedBox(width: 5),
        for (final page in _pages)
          if (page.$1 == CalendarLineBarItem.assistant)
            Expanded(
              child: ListenableBuilder(
                listenable: widget.assistantInbox!,
                builder: (context, _) => _page(
                  context,
                  tokens,
                  shown,
                  page,
                  keyOf(page.$1),
                  names,
                  unread: widget.assistantInbox!.hasUnread,
                ),
              ),
            )
          else
            Expanded(
              child: _page(context, tokens, shown, page, keyOf(page.$1), names),
            ),
        const SizedBox(width: 5),
      ],
    ),
  );

  Widget _page(
    BuildContext context,
    DailyDesignTokens tokens,
    CalendarLineBarItem shown,
    (CalendarLineBarItem, IconData, String) page,
    Key markKey,
    double names, {
    bool unread = false,
  }) {
    final (item, icon, name) = page;
    final label = context.tr(name);
    final picture = Icon(icon, size: 24, color: tokens.ink);
    final calendar = item == CalendarLineBarItem.month;
    final view = _views.firstWhere((view) => view.$1 == widget.view).$2;
    return Semantics(
      container: true,
      button: true,
      selected: item == shown,
      label: label,
      value: calendar
          ? context.tr(view)
          : unread
          ? context.tr('안 읽은 정리 있음')
          : null,
      child: Tooltip(
        key: calendar ? _calendarButton : null,
        message: label,
        // Holding the calendar button opens its menu instead.
        triggerMode: calendar ? TooltipTriggerMode.manual : null,
        excludeFromSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: calendar && _current == item
              ? _openViews
              : () => widget.onSelected(item),
          onLongPress: calendar ? _openViews : null,
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: Container(
                key: markKey,
                height: lerpDouble(
                  CalendarLineBar._lowHeight - 8,
                  CalendarLineBar._height - 8,
                  names,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (unread)
                      AssistantUnreadDot(child: picture)
                    else
                      ImogiTabIcon(
                        enabled: item == CalendarLineBarItem.imogi,
                        child: picture,
                      ),
                    if (names > 0)
                      Flexible(
                        child: Opacity(
                          opacity: names,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              children: [
                                Text(
                                  calendar ? context.tr(view) : label,
                                  maxLines: 1,
                                  style: TextStyle(
                                    color: tokens.ink,
                                    fontSize: 11,
                                    height: 1.3,
                                    letterSpacing: -0.3,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                // The button opens a menu.
                                if (calendar)
                                  Icon(
                                    Icons.keyboard_arrow_up_rounded,
                                    size: 13,
                                    color: tokens.ink,
                                  ),
                              ],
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
      ),
    );
  }
}

/// The views, above the calendar button at [button].
class _ViewMenu extends StatelessWidget {
  const _ViewMenu({required this.button, required this.selected});

  static const _width = 184.0;

  final Rect button;
  final CalendarLineBarItem selected;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context);
    final window = MediaQuery.sizeOf(context);
    final top = MediaQuery.paddingOf(context).top + 8;
    return Stack(
      children: [
        Positioned(
          left: (button.center.dx - _width / 2).clamp(
            8.0,
            math.max(8.0, window.width - _width - 8),
          ),
          bottom: math.max(8.0, window.height - button.top + 10),
          width: _width,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(48.0, button.top - 10 - top),
            ),
            child: Material(
              key: const ValueKey('calendar-view-menu'),
              color: tokens.surface,
              elevation: 12,
              shadowColor: Colors.black45,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (view, name) in _views)
                      Semantics(
                        button: true,
                        selected: view == selected,
                        child: InkWell(
                          key: ValueKey('calendar-view-${view.name}'),
                          onTap: () => Navigator.pop(context, view),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      context.tr(name),
                                      style: TextStyle(
                                        color: tokens.ink,
                                        fontSize: 16,
                                        fontWeight: view == selected
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                  if (view == selected)
                                    Icon(
                                      Icons.check_rounded,
                                      size: 20,
                                      color: tokens.ink,
                                    ),
                                ],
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
      ],
    );
  }
}
