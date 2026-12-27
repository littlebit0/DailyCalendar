import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/settings/app_settings.dart';
import '../widgets/page_turn.dart';

/// The way a page changes when no finger moves it.
Axis pageTurnAxis(AppSettings settings) =>
    switch (settings.monthNavigationMode) {
      MonthNavigationMode.horizontal => Axis.horizontal,
      MonthNavigationMode.vertical => Axis.vertical,
    };

bool supportsCalendarPointerNavigation(TargetPlatform platform) {
  return platform == TargetPlatform.android ||
      platform == TargetPlatform.iOS ||
      platform == TargetPlatform.macOS ||
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux;
}

enum MouseWheelAxis { horizontal, vertical }

class MouseWheelPageNavigation {
  MouseWheelPageNavigation(this._show);

  final Future<void> Function(int page, Duration duration) _show;

  // Windows can split one physical wheel detent into a short burst of pointer
  // signals. Let that burst settle before starting one adjacent-page animation.
  static const _burstQuietPeriod = Duration(milliseconds: 48);
  static const _animationDuration = Duration(milliseconds: 240);

  Timer? _burstTimer;
  int? _burstDirection;
  MouseWheelAxis? _burstAxis;
  final List<int> _pendingDirections = [];
  var _animationActive = false;
  var _revision = 0;
  int? _uncoalescedTargetPage;
  var _uncoalescedAnimationRevision = 0;

  void scheduleWindowsBurst({
    required PageController controller,
    required int currentPage,
    required MouseWheelAxis axis,
    required int direction,
  }) {
    if (!controller.hasClients || direction == 0) {
      return;
    }
    if (_burstDirection != null &&
        (_burstAxis != axis || _burstDirection != direction.sign)) {
      _commitBurst(
        controller: controller,
        fallbackPage: currentPage,
        revision: _revision,
      );
    }
    _burstAxis = axis;
    _burstDirection = direction.sign;
    _burstTimer?.cancel();
    final revision = _revision;
    _burstTimer = Timer(_burstQuietPeriod, () {
      if (revision != _revision) {
        return;
      }
      _commitBurst(
        controller: controller,
        fallbackPage: currentPage,
        revision: revision,
      );
    });
  }

  void _commitBurst({
    required PageController controller,
    required int fallbackPage,
    required int revision,
  }) {
    final burstDirection = _burstDirection;
    _burstTimer?.cancel();
    _burstTimer = null;
    _burstDirection = null;
    _burstAxis = null;
    if (revision != _revision || burstDirection == null) {
      return;
    }
    _pendingDirections.add(burstDirection);
    _animateNext(
      controller: controller,
      fallbackPage: fallbackPage,
      revision: revision,
    );
  }

  void _animateNext({
    required PageController controller,
    required int fallbackPage,
    required int revision,
  }) {
    if (revision != _revision ||
        _animationActive ||
        _pendingDirections.isEmpty) {
      return;
    }
    if (!controller.hasClients) {
      _pendingDirections.clear();
      return;
    }
    _animationActive = true;
    final direction = _pendingDirections.removeAt(0);
    final visiblePage = controller.page ?? fallbackPage.toDouble();
    final targetPage = visiblePage.round() + direction;
    unawaited(
      _show(targetPage, _animationDuration).whenComplete(() {
        if (revision != _revision) {
          return;
        }
        _animationActive = false;
        _animateNext(
          controller: controller,
          fallbackPage: targetPage,
          revision: revision,
        );
      }),
    );
  }

  void animateUncoalesced({
    required PageController controller,
    required int currentPage,
    required int direction,
  }) {
    if (!controller.hasClients || direction == 0) {
      return;
    }
    final visiblePage = controller.page ?? currentPage.toDouble();
    final targetPage =
        (_uncoalescedTargetPage ?? visiblePage.round()) + direction.sign;
    _uncoalescedTargetPage = targetPage;
    final revision = ++_uncoalescedAnimationRevision;
    final pendingDistance = (targetPage - visiblePage).abs();
    final duration = Duration(
      milliseconds: (140 + math.min(pendingDistance, 4) * 20).round(),
    );
    unawaited(
      _show(targetPage, duration).whenComplete(() {
        if (revision == _uncoalescedAnimationRevision) {
          _uncoalescedTargetPage = null;
        }
      }),
    );
    // Driven paging normally hides its children from pointer hit testing.
    // Keep the inner wheel receiver reachable for the next physical detent.
    controller.position.context.setIgnorePointer(false);
  }

  void reset() {
    _revision += 1;
    _burstTimer?.cancel();
    _burstTimer = null;
    _burstDirection = null;
    _burstAxis = null;
    _pendingDirections.clear();
    _animationActive = false;
    _uncoalescedAnimationRevision += 1;
    _uncoalescedTargetPage = null;
  }
}

ScrollPhysics calendarPagePhysics(BuildContext context) {
  return const ResponsiveMonthPagePhysics();
}

class ResponsiveMonthPagePhysics extends PageScrollPhysics {
  const ResponsiveMonthPagePhysics({super.parent});

  @override
  ResponsiveMonthPagePhysics applyTo(ScrollPhysics? ancestor) {
    return ResponsiveMonthPagePhysics(parent: buildParent(ancestor));
  }

  @override
  SpringDescription get spring => SpringDescription.withDampingRatio(
    mass: 0.75,
    stiffness: 520,
    ratio: 1.05,
  );
}

Widget _desktopMouseWheelSignalRegion(
  BuildContext context, {
  required void Function(PointerSignalEvent) onPointerSignal,
  required Widget child,
}) {
  final platform = Theme.of(context).platform;
  if (!usesDesktopCalendarLayout(platform)) {
    return child;
  }
  // This Listener is inside PageView's Scrollable, so it wins pointer-signal
  // resolution before PageView can also apply horizontal pixel scrolling.
  return Listener(
    behavior: HitTestBehavior.translucent,
    onPointerSignal: (event) {
      if (event.kind == PointerDeviceKind.mouse) {
        onPointerSignal(event);
      }
    },
    child: child,
  );
}

bool isWindowsMouseWheel(BuildContext context, PointerScrollEvent event) {
  return Theme.of(context).platform == TargetPlatform.windows &&
      event.kind == PointerDeviceKind.mouse;
}

bool _defersPageStateCommitUntilScrollEnd(BuildContext context) {
  return Theme.of(context).platform == TargetPlatform.windows;
}

MouseWheelAxis primaryMouseWheelAxis(PointerScrollEvent event) {
  return event.scrollDelta.dx.abs() >= event.scrollDelta.dy.abs()
      ? MouseWheelAxis.horizontal
      : MouseWheelAxis.vertical;
}

const calendarInitialPage = 12000;

/// 주·일·월간 [PageView] 넘김의 공통 상태: 외부 날짜 반영, Windows 정착 커밋,
/// 포인터 신호 처리와 트랙패드 간격 제한.
mixin CalendarPageNavigation<T extends StatefulWidget> on State<T> {
  late final PageController controller;
  var currentPage = calendarInitialPage;
  var reportedPage = calendarInitialPage;
  var applyingExternalPage = false;
  var _externalAnimationRevision = 0;
  var _settleCommitRevision = 0;
  DateTime? _lastTrackpadMoveAt;
  late final _mouseWheelNavigation = MouseWheelPageNavigation(_showPage);
  final _turn = GlobalKey<PageTurnState>();

  /// The way pages change when no finger moves them.
  Axis get turnAxis => Axis.horizontal;

  Future<void> _showPage(int page, Duration duration) => _turn.currentState!
      .show(controller, page, axis: turnAxis, duration: duration);

  /// 사용자가 넘긴 페이지 수를 상위에 알린다.
  void reportPageDelta(int delta);

  void handlePointerSignal(PointerSignalEvent event);

  @override
  void initState() {
    super.initState();
    controller = PageController(initialPage: calendarInitialPage);
  }

  @override
  void dispose() {
    _mouseWheelNavigation.reset();
    controller.dispose();
    super.dispose();
  }

  Widget buildCalendarPager({
    required Key key,
    required IndexedWidgetBuilder pageBuilder,
  }) {
    return Listener(
      key: key,
      behavior: HitTestBehavior.opaque,
      onPointerSignal: handlePointerSignal,
      onPointerPanZoomStart: (_) => _mouseWheelNavigation.reset(),
      child: NotificationListener<ScrollEndNotification>(
        onNotification: _handlePageScrollEnd,
        child: PageTurn(
          key: _turn,
          child: PageView.builder(
            controller: controller,
            allowImplicitScrolling: true,
            physics: calendarPagePhysics(context),
            onPageChanged: _handlePageChanged,
            itemBuilder: (context, index) => _desktopMouseWheelSignalRegion(
              context,
              onPointerSignal: handlePointerSignal,
              child: pageBuilder(context, index),
            ),
          ),
        ),
      ),
    );
  }

  void _handlePageChanged(int index) {
    if (applyingExternalPage || index == currentPage) {
      return;
    }
    final delta = index - currentPage;
    currentPage = index;
    if (!_defersPageStateCommitUntilScrollEnd(context)) {
      reportedPage = index;
      reportPageDelta(delta);
    }
  }

  bool _handlePageScrollEnd(ScrollEndNotification notification) {
    if (notification.depth != 0 ||
        !_defersPageStateCommitUntilScrollEnd(context)) {
      return false;
    }
    final revision = ++_settleCommitRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          revision != _settleCommitRevision ||
          applyingExternalPage ||
          !controller.hasClients ||
          controller.position.isScrollingNotifier.value) {
        return;
      }
      final page = controller.page;
      if (page == null || (page - page.round()).abs() > 0.001) {
        return;
      }
      currentPage = page.round();
      if (reportedPage == currentPage) {
        return;
      }
      final delta = currentPage - reportedPage;
      reportedPage = currentPage;
      reportPageDelta(delta);
    });
    return false;
  }

  /// [navigationDelta]는 보기별 축 판정 결과다. null이면 넘기지 않는다.
  void navigateFromPointerDelta(
    PointerSignalEvent event,
    double? navigationDelta,
  ) {
    if (navigationDelta == null || !controller.hasClients) {
      return;
    }
    final scroll = event as PointerScrollEvent;
    final direction = navigationDelta > 0 ? 1 : -1;
    if (scroll.kind == PointerDeviceKind.mouse) {
      GestureBinding.instance.pointerSignalResolver.register(event, (_) {
        if (!mounted || !controller.hasClients) {
          return;
        }
        event.respond(allowPlatformDefault: false);
        if (isWindowsMouseWheel(context, scroll)) {
          _mouseWheelNavigation.scheduleWindowsBurst(
            controller: controller,
            currentPage: currentPage,
            axis: primaryMouseWheelAxis(scroll),
            direction: direction,
          );
        } else {
          _mouseWheelNavigation.animateUncoalesced(
            controller: controller,
            currentPage: currentPage,
            direction: direction,
          );
        }
      });
      return;
    }
    _navigateFromTrackpad(direction);
  }

  /// Shows the page beside the current one at once and reports it. The lists
  /// in the pages slide themselves (#1883).
  void jumpByPage(int direction) {
    _mouseWheelNavigation.reset();
    _settleCommitRevision += 1;
    currentPage += direction;
    controller.jumpToPage(currentPage);
    final delta = currentPage - reportedPage;
    reportedPage = currentPage;
    reportPageDelta(delta);
  }

  void _navigateFromTrackpad(int direction) {
    final now = DateTime.now();
    final lastMoveAt = _lastTrackpadMoveAt;
    if (lastMoveAt != null &&
        now.difference(lastMoveAt) < const Duration(milliseconds: 280)) {
      return;
    }
    _lastTrackpadMoveAt = now;
    final nextPage = currentPage + direction;
    unawaited(_showPage(nextPage, const Duration(milliseconds: 260)));
  }

  /// 오늘 이동·날짜 선택 같은 외부 요청으로 [targetPage]로 이동한다.
  /// [animate]가 없으면 [PageView]를 [turnAxis] 방향으로 넘긴다.
  void startExternalPageAnimation(
    int targetPage, {
    Future<void> Function()? animate,
  }) {
    _mouseWheelNavigation.reset();
    _settleCommitRevision += 1;
    final revision = ++_externalAnimationRevision;
    applyingExternalPage = true;
    currentPage = targetPage;
    reportedPage = targetPage;
    final animation =
        animate?.call() ??
        _showPage(targetPage, const Duration(milliseconds: 220));
    if (animate == null && turnAxis == Axis.vertical) {
      // The pager is there already, only its picture still moves: whatever
      // changes the page from now on is to be reported.
      applyingExternalPage = false;
      return;
    }
    unawaited(
      animation.whenComplete(() {
        if (mounted && revision == _externalAnimationRevision) {
          applyingExternalPage = false;
        }
      }),
    );
  }
}

/// 월간 계열의 축 판정: 장치와 상관없이 가로·세로 중 큰 쪽을 쓴다.
double? primaryPointerPageNavigationDelta(
  BuildContext context,
  PointerSignalEvent event,
) {
  if (!supportsCalendarPointerNavigation(Theme.of(context).platform) ||
      event is! PointerScrollEvent) {
    return null;
  }
  final primaryDelta = event.scrollDelta.dx.abs() >= event.scrollDelta.dy.abs()
      ? event.scrollDelta.dx
      : event.scrollDelta.dy;
  final minimumDelta = event.kind == PointerDeviceKind.mouse ? 0.0 : 18.0;
  return primaryDelta.abs() > minimumDelta ? primaryDelta : null;
}

double? pointerPageNavigationDelta(
  BuildContext context,
  PointerSignalEvent event, {
  required bool allowVerticalMouseWheel,
}) {
  if (!supportsCalendarPointerNavigation(Theme.of(context).platform) ||
      event is! PointerScrollEvent) {
    return null;
  }
  final horizontal = event.scrollDelta.dx.abs();
  final vertical = event.scrollDelta.dy.abs();
  final minimumDelta = event.kind == PointerDeviceKind.mouse ? 0.0 : 18.0;
  if (horizontal > minimumDelta && horizontal > vertical) {
    return event.scrollDelta.dx;
  }
  if (allowVerticalMouseWheel &&
      event.kind == PointerDeviceKind.mouse &&
      vertical > minimumDelta &&
      vertical > horizontal) {
    return event.scrollDelta.dy;
  }
  return null;
}

bool usesDesktopCalendarLayout(TargetPlatform platform) {
  return platform == TargetPlatform.macOS ||
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux;
}
