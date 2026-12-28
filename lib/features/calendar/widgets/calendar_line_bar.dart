import 'dart:ui' as ui show ImageFilter;

import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../imogi/presentation/imogi_tab_icon.dart';
import 'moving_selection.dart';

/// The pages, in the order of their buttons: first the views in one row, then
/// the others. Only the bar of the two-pane design has its own order.
enum CalendarLineBarItem {
  month,
  week,
  day,
  quickView,
  timetable,
  imogi,

  /// Only in the side bar.
  assistant;

  bool get isView => index <= day.index;
}

/// The order of the buttons in [CalendarLineBar].
List<CalendarLineBarItem> calendarLineBarItems(DailyDesign design) =>
    design == DailyDesign.twoPane
    ? const [
        CalendarLineBarItem.quickView,
        CalendarLineBarItem.week,
        CalendarLineBarItem.month,
        CalendarLineBarItem.day,
        CalendarLineBarItem.timetable,
        CalendarLineBarItem.imogi,
      ]
    : const [
        CalendarLineBarItem.month,
        CalendarLineBarItem.week,
        CalendarLineBarItem.day,
        CalendarLineBarItem.quickView,
        CalendarLineBarItem.timetable,
        CalendarLineBarItem.imogi,
      ];

/// Bottom navigation of the line design: the calendar views and the other pages
/// in one floating bar, and a separate button that adds an event.
class CalendarLineBar extends StatefulWidget {
  const CalendarLineBar({
    super.key,
    required this.selected,
    required this.onSelected,
    this.onAdd,
    this.addLabel = '일정 추가',
  });

  final CalendarLineBarItem selected;
  final ValueChanged<CalendarLineBarItem> onSelected;

  /// Null on pages that have their own add button.
  final VoidCallback? onAdd;
  final String addLabel;

  @override
  State<CalendarLineBar> createState() => _CalendarLineBarState();
}

class _CalendarLineBarState extends State<CalendarLineBar> {
  static const _height = 62.0;
  static const _viewWidth = 44.0;
  static const _viewCount = 3;

  List<CalendarLineBarItem> get _order =>
      calendarLineBarItems(DailyDesignTokens.of(context).design);

  int get _pagesBeforeViews => _order.indexWhere((item) => item.isView);

  List<(CalendarLineBarItem, CalendarViewMode)> get _views => [
    for (final item in _order)
      if (item.isView)
        (
          item,
          switch (item) {
            CalendarLineBarItem.week => CalendarViewMode.week,
            CalendarLineBarItem.day => CalendarViewMode.day,
            _ => CalendarViewMode.month,
          },
        ),
  ];

  static const _pages = [
    (CalendarLineBarItem.quickView, Icons.view_agenda_outlined, '빠른 보기'),
    (CalendarLineBarItem.timetable, Icons.school_outlined, '시간표'),
    (CalendarLineBarItem.imogi, imogiIcon, '잊모기'),
  ];

  /// Item under a finger that slides along the bar.
  CalendarLineBarItem? _dragItem;

  void _drag(double dx, double width) {
    const views = _viewWidth * _viewCount;
    final page = (width - views - 12) / _pages.length;
    // The views follow this many pages.
    final before = page * _pagesBeforeViews;
    final x = dx - 6;
    final item = x >= before && x < before + views
        ? _views[((x - before) / _viewWidth).floor()].$1
        : _pages[((x < before ? x : x - views) / page).floor().clamp(
                0,
                _pages.length - 1,
              )]
              .$1;
    if (item != _dragItem) setState(() => _dragItem = item);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final shown = _dragItem ?? widget.selected;
    final shadow = [
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? 0.5 : 0.16),
        blurRadius: 20,
        offset: const Offset(0, 6),
      ),
    ];
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 10),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(_height / 2),
                      boxShadow: shadow,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(_height / 2),
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: Container(
                          key: const ValueKey('calendar-bottom-bar'),
                          height: _height,
                          decoration: BoxDecoration(
                            color: tokens.surface.withValues(alpha: 0.86),
                            borderRadius: BorderRadius.circular(_height / 2),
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
                                if (item != null) widget.onSelected(item);
                              },
                              child: _items(context, tokens, shown),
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
                      shape: BoxShape.circle,
                      boxShadow: shadow,
                    ),
                    child: IconButton.filled(
                      key: const ValueKey('calendar-add-event'),
                      tooltip: context.tr(widget.addLabel),
                      onPressed: widget.onAdd,
                      style: IconButton.styleFrom(
                        backgroundColor: tokens.accent,
                        foregroundColor: tokens.onAccent,
                        fixedSize: const Size.square(_height),
                        shape: const CircleBorder(),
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
  ) => Stack(
    alignment: Alignment.center,
    children: [
      // The field of the views is below the mark, which crosses its edge.
      Row(
        children: [
          const SizedBox(width: 5),
          if (_pagesBeforeViews > 0) Spacer(flex: _pagesBeforeViews),
          Container(
            width: _viewWidth * _viewCount,
            height: _viewWidth + 6,
            decoration: BoxDecoration(
              color: tokens.field,
              borderRadius: BorderRadius.circular(26),
            ),
          ),
          Spacer(flex: _pages.length - _pagesBeforeViews),
          const SizedBox(width: 5),
        ],
      ),
      MovingSelection<CalendarLineBarItem>(
        selected: shown,
        look: (item) => item.isView
            ? (color: tokens.accent, radius: _viewWidth / 2)
            : (color: tokens.soft, radius: 27),
        builder: (context, keyOf) => Row(
          children: [
            const SizedBox(width: 5),
            for (final page in _pages.take(_pagesBeforeViews))
              _page(context, tokens, shown, page, keyOf(page.$1)),
            for (final (item, mode) in _views)
              _button(
                item: item,
                shown: shown,
                label: context.l10n.calendarViewName(mode),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Container(
                    key: keyOf(item),
                    width: _viewWidth,
                    height: _viewWidth,
                    alignment: Alignment.center,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: AnimatedDefaultTextStyle(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : calendarPageMoveDuration,
                        curve: calendarPageMoveCurve,
                        style: DefaultTextStyle.of(context).style.copyWith(
                          color: item == shown ? tokens.onAccent : tokens.ink,
                          fontSize: 17,
                          fontWeight: item == shown
                              ? FontWeight.w700
                              : FontWeight.w600,
                        ),
                        child: Text(
                          context.l10n.compactCalendarViewName(mode),
                          maxLines: 1,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            for (final page in _pages.skip(_pagesBeforeViews))
              _page(context, tokens, shown, page, keyOf(page.$1)),
            const SizedBox(width: 5),
          ],
        ),
      ),
    ],
  );

  Widget _page(
    BuildContext context,
    DailyDesignTokens tokens,
    CalendarLineBarItem shown,
    (CalendarLineBarItem, IconData, String) page,
    Key markKey,
  ) {
    final (item, icon, label) = page;
    return Expanded(
      child: _button(
        item: item,
        shown: shown,
        label: context.tr(label),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Container(
            key: markKey,
            height: 54,
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ImogiTabIcon(
                  enabled: item == CalendarLineBarItem.imogi,
                  child: Icon(icon, size: 24, color: tokens.ink),
                ),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      context.tr(label),
                      maxLines: 1,
                      style: TextStyle(
                        color: tokens.ink,
                        fontSize: 11,
                        height: 1.3,
                        letterSpacing: -0.3,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _button({
    required CalendarLineBarItem item,
    required CalendarLineBarItem shown,
    required String label,
    required Widget child,
  }) => Semantics(
    container: true,
    button: true,
    selected: item == shown,
    label: label,
    child: Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onSelected(item),
        child: ExcludeSemantics(child: child),
      ),
    ),
  );
}
