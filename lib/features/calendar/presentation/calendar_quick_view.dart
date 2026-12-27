import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../events/domain/calendar_event.dart';
import '../../events/presentation/event_details_panel.dart';
import '../widgets/edge_pull.dart';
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
    required this.onMonthChanged,
    required this.pageBuilder,
  });

  final DateTime month;
  final ValueChanged<DateTime> onMonthChanged;
  final Widget Function(BuildContext, DateTime) pageBuilder;

  @override
  State<QuickMonthPageView> createState() => _QuickMonthPageViewState();
}

class _QuickMonthPageViewState extends State<QuickMonthPageView> {
  static const _initialPage = 12000;
  late final DateTime _anchorMonth;
  late final PageController _controller;
  final _wheelNavigation = MouseWheelPageNavigation();
  late final _edgePull = EdgePullController(
    currentPage: () => _currentPage,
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
    unawaited(
      _controller
          .animateToPage(
            target,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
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
  );
}
