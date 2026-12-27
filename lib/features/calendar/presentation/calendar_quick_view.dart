import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../events/domain/calendar_event.dart';
import '../../events/presentation/event_details_panel.dart';
import '../widgets/edge_pull.dart';
import '../widgets/page_turn.dart';
import 'calendar_page_navigation.dart';

Future<void> showQuickEventDetails(BuildContext context, CalendarEvent event) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => EventDetailsPanel(
      date: event.startAt,
      events: [event],
      initialEvent: event,
    ),
  );
}

class QuickMonthPageView extends StatefulWidget {
  const QuickMonthPageView({
    super.key,
    required this.month,
    required this.turnAxis,
    required this.onMonthChanged,
    required this.pageBuilder,
  });

  final DateTime month;

  /// The way months change when no finger moves them.
  final Axis turnAxis;
  final ValueChanged<DateTime> onMonthChanged;
  final Widget Function(BuildContext, DateTime) pageBuilder;

  @override
  State<QuickMonthPageView> createState() => _QuickMonthPageViewState();
}

class _QuickMonthPageViewState extends State<QuickMonthPageView> {
  static const _initialPage = 12000;
  late final DateTime _anchorMonth;
  late final PageController _controller;
  final _turn = GlobalKey<PageTurnState>();
  late final _wheelNavigation = MouseWheelPageNavigation(_showPage);
  late final _edgePull = EdgePullController(
    currentPage: () => _currentPage,
    turnAxis: () => widget.turnAxis,
    jump: (direction) {
      _wheelNavigation.reset();
      _currentPage += direction;
      _controller.jumpToPage(_currentPage);
      widget.onMonthChanged(_monthForPage(_currentPage));
    },
  );
  int _currentPage = _initialPage;
  bool _applyingExternalMonth = false;
  int _externalRevision = 0;
  DateTime? _lastTrackpadMove;

  @override
  void initState() {
    super.initState();
    _anchorMonth = DateTime(widget.month.year, widget.month.month);
    _controller = PageController(initialPage: _initialPage);
  }

  Future<void> _showPage(int page, Duration duration) => _turn.currentState!
      .show(_controller, page, axis: widget.turnAxis, duration: duration);

  DateTime _monthForPage(int page) =>
      DateTime(_anchorMonth.year, _anchorMonth.month + page - _initialPage);

  @override
  void didUpdateWidget(covariant QuickMonthPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target =
        _initialPage +
        (widget.month.year - _anchorMonth.year) * 12 +
        widget.month.month -
        _anchorMonth.month;
    if (target == _currentPage || !_controller.hasClients) return;
    _wheelNavigation.reset();
    _currentPage = target;
    _applyingExternalMonth = true;
    final revision = ++_externalRevision;
    final shown = _showPage(target, const Duration(milliseconds: 220));
    if (widget.turnAxis == Axis.vertical) {
      // The pager is there already, only its picture still moves: whatever
      // changes the page from now on is to be reported.
      _applyingExternalMonth = false;
      return;
    }
    unawaited(
      shown.whenComplete(() {
        if (mounted && revision == _externalRevision) {
          _applyingExternalMonth = false;
        }
      }),
    );
  }

  @override
  void dispose() {
    _edgePull.dispose();
    _wheelNavigation.reset();
    _controller.dispose();
    super.dispose();
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (_edgePull.handleWheel(event)) return;
    final delta = primaryPointerPageNavigationDelta(context, event);
    if (delta == null || !_controller.hasClients) return;
    final scroll = event as PointerScrollEvent;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted || !_controller.hasClients) return;
      event.respond(allowPlatformDefault: false);
      if (isWindowsMouseWheel(context, scroll)) {
        _wheelNavigation.scheduleWindowsBurst(
          controller: _controller,
          currentPage: _currentPage,
          axis: primaryMouseWheelAxis(scroll),
          direction: delta.sign.toInt(),
        );
      } else {
        if (event.kind != PointerDeviceKind.mouse) {
          final now = DateTime.now();
          if (_lastTrackpadMove != null &&
              now.difference(_lastTrackpadMove!) <
                  const Duration(milliseconds: 280)) {
            return;
          }
          _lastTrackpadMove = now;
        }
        _wheelNavigation.animateUncoalesced(
          controller: _controller,
          currentPage: _currentPage,
          direction: delta.sign.toInt(),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    key: const ValueKey('quick-view-pointer-navigation'),
    behavior: HitTestBehavior.opaque,
    onPointerSignal: _handlePointerSignal,
    onPointerPanZoomStart: (_) => _wheelNavigation.reset(),
    child: PageTurn(
      key: _turn,
      child: PageView.builder(
        key: const ValueKey('quick-view-month-pages'),
        controller: _controller,
        scrollDirection: Axis.horizontal,
        physics: calendarPagePhysics(context),
        onPageChanged: (index) {
          if (_applyingExternalMonth || index == _currentPage) return;
          _currentPage = index;
          widget.onMonthChanged(_monthForPage(index));
        },
        itemBuilder: (context, index) => Listener(
          behavior: HitTestBehavior.opaque,
          onPointerSignal: _handlePointerSignal,
          child: EdgePullPage(
            controller: _edgePull,
            page: index,
            child: Builder(
              builder: (context) =>
                  widget.pageBuilder(context, _monthForPage(index)),
            ),
          ),
        ),
      ),
    ),
  );
}
