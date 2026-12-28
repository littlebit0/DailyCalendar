import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_event_movement.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/daily_design.dart';
import 'page_turn.dart';

/// How far a list is pulled past its end before letting go moves on.
const edgePullDistance = 110.0;

/// Room of an [EdgePullParts.start] or [EdgePullParts.end] line.
const edgeLineHeight = 38.0;

/// A wheel that stood still this long starts a new turn (#1883).
const _wheelRest = Duration(milliseconds: 180);

/// What the wheel turns within this time counts as one notch, between
/// [_notchLeast] and [_notchMost] of a pull. Some mice send a notch in many
/// parts, some send hardly anything for a slow one.
const _notchTime = Duration(milliseconds: 100);
const _notchLeast = 30.0;
const _notchMost = 44.0;

/// How long a pull by the wheel waits for the next notch, and how long it
/// shows that it is complete before it moves on.
const _wheelWait = Duration(milliseconds: 700);
const _wheelDone = Duration(milliseconds: 360);

/// The gap a pull opens: it follows the finger less and less.
double _gapOf(double pull) => 84 * (1 - math.exp(-pull.abs() / 48));

/// What a page covers, for the words at its ends and while it is pulled.
class EdgePullPeriod {
  const EdgePullPeriod._(this._start, this._days);

  /// A day or a week.
  EdgePullPeriod.days(List<DateTime> days) : this._(days.first, days.length);

  EdgePullPeriod.month(DateTime month)
    : this._(DateTime(month.year, month.month), 0);

  final DateTime _start;

  /// 0 for a month.
  final int _days;

  DateTime get _last => calendarDayAfter(_start, _days - 1);

  EdgePullPeriod _beside(int direction) => _days == 0
      ? EdgePullPeriod.month(DateTime(_start.year, _start.month + direction))
      : EdgePullPeriod._(calendarDayAfter(_start, _days * direction), _days);

  String _name(String locale) {
    if (_days == 0) return DateFormat.yMMMM(locale).format(_start);
    if (_days == 1) return DateFormat.MMMEd(locale).format(_start);
    final date = DateFormat.MMMd(locale);
    return '${date.format(_start)} – ${date.format(_last)}';
  }

  String _edgeName(String locale, {required bool end}) => _days == 0
      ? DateFormat.LLLL(locale).format(_start)
      : DateFormat.MMMd(locale).format(end ? _last : _start);

  String _hint(
    BuildContext context, {
    required bool next,
    required bool ready,
    required bool byWheel,
  }) {
    // A wheel is not let go: it moves on by itself.
    if (byWheel) {
      return context.tr(switch ((_days, next, ready)) {
        (0, true, false) => '더 굴리면 다음 달로 이동',
        (0, true, true) => '다음 달로 이동',
        (0, false, false) => '더 굴리면 이전 달로 이동',
        (0, false, true) => '이전 달로 이동',
        (1, true, false) => '더 굴리면 다음 날로 이동',
        (1, true, true) => '다음 날로 이동',
        (1, false, false) => '더 굴리면 이전 날로 이동',
        (1, false, true) => '이전 날로 이동',
        (_, true, false) => '더 굴리면 다음 주로 이동',
        (_, true, true) => '다음 주로 이동',
        (_, false, false) => '더 굴리면 이전 주로 이동',
        (_, false, true) => '이전 주로 이동',
      });
    }
    return context.tr(switch ((_days, next, ready)) {
      (0, true, false) => '더 당기면 다음 달로 이동',
      (0, true, true) => '놓으면 다음 달로 이동',
      (0, false, false) => '더 당기면 이전 달로 이동',
      (0, false, true) => '놓으면 이전 달로 이동',
      (1, true, false) => '더 당기면 다음 날로 이동',
      (1, true, true) => '놓으면 다음 날로 이동',
      (1, false, false) => '더 당기면 이전 날로 이동',
      (1, false, true) => '놓으면 이전 날로 이동',
      (_, true, false) => '더 당기면 다음 주로 이동',
      (_, true, true) => '놓으면 다음 주로 이동',
      (_, false, false) => '더 당기면 이전 주로 이동',
      (_, false, true) => '놓으면 이전 주로 이동',
    });
  }
}

typedef _Arrival = ({int page, int direction, ui.Image? leaving});

/// Moves a calendar pager by one page from the ends of the list in its page.
class EdgePullController {
  EdgePullController({
    required this.currentPage,
    required this.turnAxis,
    required this.jump,
  });

  final int Function() currentPage;

  /// The way the next page comes in once the pull is let go.
  final Axis Function() turnAxis;

  /// Shows the page beside the current one at once.
  final void Function(int direction) jump;

  final _views = <int, _EdgePullState>{};
  _Arrival? _arrival;
  PointerEvent? _lastWheel;
  var _wheelRested = false;
  var _notchStart = Duration.zero;
  var _notch = 0.0;

  void move(int direction) {
    final page = currentPage();
    _arrival?.leaving?.dispose();
    _arrival = (
      page: page + direction,
      direction: direction,
      leaving: switch (_views[page]) {
        final view? => PictureBoundary.take(view._boundary),
        null => null,
      },
    );
    _views[page + direction]?._takeArrival();
    jump(direction);
  }

  /// Whether [event] is a vertical wheel over a page with an [EdgePull]. The
  /// list stops at its end; once the wheel has rested, it pulls there.
  bool handleWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return false;
    if (event.scrollDelta.dy.abs() <= event.scrollDelta.dx.abs()) {
      if (event.scrollDelta.dx != 0) _views[currentPage()]?._dropWheel();
      return false;
    }
    // More than one listener may hand over the same event.
    final source = event.original ?? event;
    if (!identical(source, _lastWheel)) {
      final last = _lastWheel;
      _wheelRested =
          last == null || source.timeStamp - last.timeStamp > _wheelRest;
      _lastWheel = source;
    }
    void take([VoidCallback? action]) =>
        GestureBinding.instance.pointerSignalResolver.register(event, (_) {
          event.respond(allowPlatformDefault: false);
          action?.call();
        });
    final view = _views[currentPage()];
    if (view == null) {
      // The wheel that led here still turns while the page is being built.
      if (_arrival == null || _wheelRested) return false;
      take();
      return true;
    }
    final dy = event.scrollDelta.dy;
    final direction = dy > 0 ? 1 : -1;
    if (view._arriving != 0) {
      take();
    } else if (view._wheelTarget != 0 && view._wheelTarget.sign != direction) {
      view._endWheel();
    } else if (view._wheelTarget != 0 ||
        _wheelRested && view._restsAt(direction)) {
      take(() => view._turnWheel(direction * _pullOf(source.timeStamp, dy)));
    }
    return true;
  }

  double _pullOf(Duration time, double dy) {
    var pull = dy.abs();
    if (time - _notchStart >= _notchTime || _notch == 0) {
      _notchStart = time;
      _notch = 0;
      pull = math.max(pull, _notchLeast);
    }
    pull = math.min(pull, _notchMost - _notch);
    _notch += pull;
    return pull;
  }

  void dispose() {
    _arrival?.leaving?.dispose();
    _arrival = null;
  }
}

/// Tells the [EdgePull] below which page of the pager it is in.
class EdgePullPage extends InheritedWidget {
  const EdgePullPage({
    super.key,
    required this.controller,
    required this.page,
    required super.child,
  });

  final EdgePullController controller;
  final int page;

  static EdgePullPage? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EdgePullPage>();

  @override
  bool updateShouldNotify(EdgePullPage oldWidget) =>
      controller != oldWidget.controller || page != oldWidget.page;
}

/// What the list in an [EdgePull] is made with.
class EdgePullParts {
  const EdgePullParts._(this._state, this.start, this.end);

  final _EdgePullState _state;

  /// The lines before the first and after the last item of the list.
  final Widget start;
  final Widget end;

  ScrollController get controller => _state._scroll;

  ScrollPhysics physics([ScrollPhysics? parent]) => _EdgePullPhysics(
    pull: _state,
    parent: AlwaysScrollableScrollPhysics(parent: parent),
  );
}

/// Lets a vertical list be pulled past its ends to the previous or next page.
/// Outside an [EdgePullPage] it is only its child, built with null.
class EdgePull extends StatefulWidget {
  const EdgePull({
    super.key,
    required this.period,
    required this.builder,
    this.controller,
  });

  final EdgePullPeriod period;
  final Widget Function(BuildContext context, EdgePullParts? parts) builder;

  /// The controller of the list, if it has its own.
  final ScrollController? controller;

  @override
  State<EdgePull> createState() => _EdgePullState();
}

class _EdgePullState extends State<EdgePull> with TickerProviderStateMixin {
  final _boundary = GlobalKey();
  late final _ownScroll = ScrollController();

  /// Past the last item above 0, before the first below 0.
  final _pull = ValueNotifier<double>(0);
  final _atStart = ValueNotifier(false);
  final _atEnd = ValueNotifier(false);
  late final AnimationController _back;
  late final AnimationController _slide;

  EdgePullController? _controller;
  int? _page;
  var _dragFromStart = false;
  var _dragFromEnd = false;

  /// How far the wheel has pulled; 0 when it does not.
  var _wheelTarget = 0.0;
  var _byWheel = false;
  Timer? _wheelTimer;

  /// Direction of the page change this page slides in for; 0 at rest.
  var _arriving = 0;
  var _turnAxis = Axis.vertical;
  ui.Image? _leaving;

  ScrollController get _scroll => widget.controller ?? _ownScroll;

  @override
  void initState() {
    super.initState();
    _back = AnimationController.unbounded(vsync: this)
      ..addListener(() => _pull.value = _back.value);
    _slide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = EdgePullPage.maybeOf(context);
    if (scope?.controller == _controller && scope?.page == _page) return;
    _unregister();
    _controller = scope?.controller;
    _page = scope?.page;
    if (scope == null) return;
    scope.controller._views[scope.page] = this;
    _takeArrival();
  }

  void _unregister() {
    if (_controller?._views[_page] == this) _controller!._views.remove(_page);
  }

  @override
  void dispose() {
    _unregister();
    _wheelTimer?.cancel();
    _leaving?.dispose();
    _back.dispose();
    _slide.dispose();
    _pull.dispose();
    _atStart.dispose();
    _atEnd.dispose();
    _ownScroll.dispose();
    super.dispose();
  }

  // --- Where the list is. A list that opens at its end is laid out upward.

  static bool _upward(ScrollMetrics metrics) =>
      metrics.axisDirection == AxisDirection.up;

  static double _edge(ScrollMetrics metrics, {required bool end}) =>
      end == _upward(metrics)
      ? metrics.minScrollExtent
      : metrics.maxScrollExtent;

  static bool _isAt(
    ScrollMetrics metrics, {
    required bool end,
    double within = 0.5,
  }) {
    final past = metrics.pixels - _edge(metrics, end: end);
    return (end == _upward(metrics) ? past : -past) <= within;
  }

  bool _restsAt(int direction) =>
      _arriving == 0 &&
      (_pull.value == 0 || _byWheel && _pull.value.sign == direction) &&
      _scroll.hasClients &&
      _isAt(_scroll.positions.last, end: direction > 0);

  void _follow(ScrollMetrics metrics) {
    final start = _isAt(metrics, end: false, within: 12);
    final end = _isAt(metrics, end: true, within: 12);
    _atStart.value = start;
    _atEnd.value = end;
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    _follow(notification.metrics);
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      // Only a drag that begins at an end pulls: scrolling there stops. The
      // last bit of a fling to the end may still be on its way.
      _dragFromStart = _isAt(notification.metrics, end: false, within: 24);
      _dragFromEnd = _isAt(notification.metrics, end: true, within: 24);
      _wheelTimer?.cancel();
      _wheelTarget = 0;
      _byWheel = false;
    }
    return false;
  }

  bool _onMetrics(ScrollMetricsNotification notification) {
    if (notification.depth == 0 && notification.metrics.axis == Axis.vertical) {
      _follow(notification.metrics);
    }
    return false;
  }

  // --- Pulling

  /// Takes what the pull needs of a drag and returns the rest for the list.
  double _consume(ScrollMetrics metrics, double offset) {
    if (_arriving != 0) return 0;
    final down = _upward(metrics) ? -offset : offset;
    final pull = _pull.value;
    if (pull == 0) {
      final pulls = down > 0
          ? _dragFromStart && _isAt(metrics, end: false)
          : _dragFromEnd && _isAt(metrics, end: true);
      if (!pulls) return offset;
      _pull.value = -down;
      return 0;
    }
    _back.stop();
    final next = pull - down;
    if (next.sign == pull.sign) {
      _pull.value = next;
      return 0;
    }
    _pull.value = 0;
    return _upward(metrics) ? next : -next;
  }

  void _release() {
    final pull = _pull.value;
    if (pull == 0 || _back.isAnimating || _byWheel) return;
    if (pull.abs() >= edgePullDistance) {
      _controller?.move(pull.sign.toInt());
      _pull.value = 0;
      return;
    }
    _giveBack();
  }

  void _giveBack() {
    final pull = _pull.value;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pull.value = 0;
      return;
    }
    _back.value = pull;
    _back.animateTo(
      0,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  void _turnWheel(double by) {
    if (_wheelTarget.abs() >= edgePullDistance) return;
    if (_wheelTarget == 0) _wheelTarget = _pull.value;
    _byWheel = true;
    _wheelTarget = (_wheelTarget + by).clamp(
      -edgePullDistance,
      edgePullDistance,
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      _pull.value = _wheelTarget;
    } else {
      _back.value = _pull.value;
      _back.animateTo(
        _wheelTarget,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
      );
    }
    final done = _wheelTarget.abs() >= edgePullDistance;
    _wheelTimer?.cancel();
    _wheelTimer = Timer(done ? _wheelDone : _wheelWait, () {
      // A button may have led elsewhere since; this page is kept beside it.
      if (!done || _controller?.currentPage() != _page) return _endWheel();
      final direction = _wheelTarget.sign.toInt();
      _wheelTarget = 0;
      _controller?.move(direction);
      _back.stop();
      _pull.value = 0;
    });
  }

  /// Another way to move takes over from the wheel.
  void _dropWheel() {
    if (_wheelTarget != 0) _endWheel();
  }

  void _endWheel() {
    _wheelTimer?.cancel();
    _wheelTarget = 0;
    _back.stop();
    _giveBack();
  }

  // --- Changing the page

  void _takeArrival() {
    final arrival = _controller?._arrival;
    if (arrival == null || arrival.page != _page) return;
    _controller!._arrival = null;
    _leaving?.dispose();
    _leaving = arrival.leaving;
    _arriving = arrival.direction;
    _turnAxis = _controller!.turnAxis();
    _wheelTimer?.cancel();
    _wheelTarget = 0;
    _back.stop();
    _pull.value = 0;
    // The page waits outside until its list is at the right end.
    _slide.value = 0;
    if (_boundary.currentContext != null) setState(() {});
    _afterFrame(() => _land(8));
  }

  void _afterFrame(VoidCallback action) => WidgetsBinding.instance
    ..addPostFrameCallback((_) {
      if (mounted) action();
    })
    ..ensureVisualUpdate();

  /// Goes on at the top of the next page or at the bottom of the previous one.
  /// A long list knows where its end is only after going there.
  void _land(int tries) {
    if (_scroll.hasClients && tries > 0) {
      final position = _scroll.positions.last;
      final target = _edge(position, end: _arriving < 0);
      if ((position.pixels - target).abs() > 0.5) {
        position.jumpTo(target);
        _afterFrame(() => _land(tries - 1));
        return;
      }
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _slide.value = 1;
      _arrived();
    } else {
      unawaited(_slide.forward().whenComplete(_arrived));
    }
  }

  void _arrived() {
    if (!mounted) return;
    setState(() {
      _arriving = 0;
      _leaving?.dispose();
      _leaving = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_controller == null) return widget.builder(context, null);
    final locale = Localizations.localeOf(context).toLanguageTag();
    String line(String text, {required bool end}) => context.tr(
      text,
      args: {'date': widget.period._edgeName(locale, end: end)},
    );
    final list = widget.builder(
      context,
      EdgePullParts._(
        this,
        _EdgeLine(shown: _atStart, label: line('{date} 시작', end: false)),
        _EdgeLine(shown: _atEnd, label: line('{date} 끝', end: true)),
      ),
    );
    return Listener(
      onPointerDown: (_) => _dropWheel(),
      onPointerPanZoomStart: (_) => _dropWheel(),
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      onPointerPanZoomEnd: (_) => _release(),
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: _onMetrics,
          child: PictureBoundary(
            key: _boundary,
            child: LayoutBuilder(
              builder: (context, box) => ClipRect(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_pull, _slide]),
                  child: list,
                  builder: (context, list) => _frame(box.biggest, list!),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _frame(Size size, Widget list) {
    final pull = _pull.value;
    final gap = _gapOf(pull);
    final arrived = Curves.easeOutCubic.transform(_slide.value);
    final way = switch (_turnAxis) {
      Axis.horizontal => Offset(size.width, 0),
      Axis.vertical => Offset(0, size.height),
    };
    final left = way * -(_arriving * arrived);
    return Stack(
      fit: StackFit.expand,
      children: [
        Transform.translate(
          offset:
              left + way * _arriving.toDouble() - Offset(0, pull.sign * gap),
          child: IgnorePointer(ignoring: _arriving != 0, child: list),
        ),
        if (_leaving case final image?)
          Transform.translate(
            offset: left,
            child: RawImage(image: image, fit: BoxFit.fill),
          ),
        if (pull != 0)
          Positioned(
            left: 0,
            right: 0,
            top: pull < 0 ? 0 : null,
            // Above the space that the list keeps free for the bottom bar.
            bottom: pull > 0 ? MediaQuery.paddingOf(context).bottom : null,
            height: gap,
            child: _PullCue(
              period: widget.period,
              next: pull > 0,
              byWheel: _byWheel,
              progress: math.min(1, pull.abs() / edgePullDistance),
              opacity: ((gap - 38) / 14).clamp(0, 1),
            ),
          ),
      ],
    );
  }
}

/// Gives a pull at the end of the list to [pull] before the list moves.
class _EdgePullPhysics extends ScrollPhysics {
  const _EdgePullPhysics({required this.pull, super.parent});

  final _EdgePullState pull;

  @override
  _EdgePullPhysics applyTo(ScrollPhysics? ancestor) =>
      _EdgePullPhysics(pull: pull, parent: buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    final rest = pull._consume(position, offset);
    return rest == 0 ? 0 : super.applyPhysicsToUserOffset(position, rest);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) => pull._pull.value != 0 && !position.outOfRange
      ? null
      : super.createBallisticSimulation(position, velocity);
}

/// The line at an end of the list. It spreads from its words when the list
/// gets there.
class _EdgeLine extends StatelessWidget {
  const _EdgeLine({required this.shown, required this.label});

  final ValueNotifier<bool> shown;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = DailyDesignTokens.of(context).accentText;
    Widget half({required bool left, required double spread}) => Expanded(
      child: Transform.scale(
        scaleX: spread,
        alignment: left ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          height: 2,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(2),
            gradient: LinearGradient(
              begin: left ? Alignment.centerLeft : Alignment.centerRight,
              end: left ? Alignment.centerRight : Alignment.centerLeft,
              colors: [color.withValues(alpha: 0), color],
            ),
          ),
        ),
      ),
    );
    return SizedBox(
      height: edgeLineHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.4,
          child: ValueListenableBuilder(
            valueListenable: shown,
            builder: (context, shown, child) => TweenAnimationBuilder<double>(
              tween: Tween(end: shown ? 1 : 0),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              builder: (context, spread, child) => Opacity(
                opacity: spread,
                child: Row(
                  children: [
                    half(left: true, spread: spread),
                    child!,
                    half(left: false, spread: spread),
                  ],
                ),
              ),
              child: child,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                  color: color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the pull leads, and how much of it is left.
class _PullCue extends StatelessWidget {
  const _PullCue({
    required this.period,
    required this.next,
    required this.byWheel,
    required this.progress,
    required this.opacity,
  });

  final EdgePullPeriod period;
  final bool next;
  final bool byWheel;
  final double progress;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final ready = progress >= 1;
    return ClipRect(
      child: OverflowBox(
        minHeight: 0,
        maxHeight: 84,
        child: Opacity(
          opacity: opacity,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.4,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(width: 16),
                TweenAnimationBuilder<double>(
                  tween: Tween(end: ready ? 1 : 0),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutBack,
                  builder: (context, filled, child) => CustomPaint(
                    key: const ValueKey('edge-pull-ring'),
                    painter: _RingPainter(
                      progress: progress,
                      filled: filled,
                      track: tokens.line,
                      color: tokens.accentText,
                      disc: tokens.mark,
                    ),
                    child: child,
                  ),
                  child: SizedBox.square(
                    dimension: 44,
                    child: Icon(
                      ready
                          ? Icons.check_rounded
                          : next
                          ? Icons.arrow_downward_rounded
                          : Icons.arrow_upward_rounded,
                      size: 24,
                      color: ready ? tokens.onMark : tokens.accentText,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        period._beside(next ? 1 : -1)._name(locale),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          height: 1.3,
                          letterSpacing: -0.3,
                          fontWeight: FontWeight.w700,
                          color: tokens.ink,
                        ),
                      ),
                      Text(
                        period._hint(
                          context,
                          next: next,
                          ready: ready,
                          byWheel: byWheel,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          fontWeight: ready ? FontWeight.w600 : null,
                          color: ready ? tokens.accentText : tokens.sub,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.filled,
    required this.track,
    required this.color,
    required this.disc,
  });

  final double progress;
  final double filled;
  final Color track;
  final Color color;
  final Color disc;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    canvas
      ..drawCircle(center, 19, stroke..color = track)
      ..drawArc(
        Rect.fromCircle(center: center, radius: 19),
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        stroke..color = color,
      )
      ..drawCircle(center, math.max(0, 20.5 * filled), Paint()..color = disc);
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      progress != oldDelegate.progress ||
      filled != oldDelegate.filled ||
      track != oldDelegate.track ||
      color != oldDelegate.color ||
      disc != oldDelegate.disc;
}
