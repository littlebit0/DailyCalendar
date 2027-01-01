import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/daily_design.dart';
import '../presentation/calendar_page_navigation.dart';
import 'page_motion.dart';

/// Height of the closed day list: the handle and one line with the date and
/// the add button.
const twoPaneClosedHeight = 72.0;

/// A calendar with a day list that stays below it. Pulling the list up folds
/// the calendar: the whole of it, then [compact], then the week in [strip].
/// Without [compact], the list first covers a part of the calendar.
class DesignTwoPane extends StatefulWidget {
  const DesignTwoPane({
    super.key,
    required this.calendar,
    this.compact,
    this.compactHeight = 0,
    required this.strip,
    required this.stripHeight,
    required this.panelBuilder,
  });

  final Widget calendar;

  /// Null where the calendar has no middle height, such as an hour schedule.
  final Widget? compact;
  final double compactHeight;
  final Widget strip;
  final double stripHeight;

  /// [onHandleTap] opens the list one step further, or closes it at the top.
  final Widget Function(
    BuildContext context,
    ScrollController controller,
    VoidCallback onHandleTap,
  )
  panelBuilder;

  @override
  State<DesignTwoPane> createState() => DesignTwoPaneState();
}

enum _Stage { calendar, partial, compact, strip }

class DesignTwoPaneState extends State<DesignTwoPane>
    with SingleTickerProviderStateMixin {
  /// The height the day sheet of the other designs opens at.
  static const _partialSize = 0.68;

  /// Material's width for a bottom sheet, which the other designs open.
  static const _sheetWidth = 640.0;

  final _sheet = DraggableScrollableController();

  // The sheet's own animation ends with the list it was started on, which is
  // replaced when the date changes.
  late final AnimationController _motion;
  _Stage _stage = _Stage.calendar;
  Map<_Stage, double> _sizes = const {};

  /// Kept while equal: the sheet snaps, and stops moving, for a new list.
  List<double> _snapSizes = const [];

  @override
  void initState() {
    super.initState();
    _sheet.addListener(_followSheet);
    _motion = AnimationController.unbounded(vsync: this);
    _motion.addListener(() {
      if (_sheet.isAttached) _sheet.jumpTo(_motion.value);
    });
  }

  @override
  void dispose() {
    _motion.dispose();
    _sheet.dispose();
    super.dispose();
  }

  void _followSheet() {
    if (!_sheet.isAttached || _sizes.isEmpty) return;
    final nearest = _sizes.entries.reduce(
      (a, b) => (a.value - _sheet.size).abs() <= (b.value - _sheet.size).abs()
          ? a
          : b,
    );
    if (nearest.key != _stage) setState(() => _stage = nearest.key);
  }

  void _show(_Stage stage) {
    final size = _sizes[stage];
    if (size == null || !_sheet.isAttached) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheet.jumpTo(size);
      return;
    }
    _motion.value = _sheet.size;
    _motion.animateTo(
      size,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  bool get closed => _stage == _Stage.calendar;

  /// Opens the list for a date picked in the whole calendar.
  void openList() {
    if (_stage != _Stage.calendar) return;
    _step();
  }

  void _drag(DragUpdateDetails details, double height) {
    if (!_sheet.isAttached) return;
    _sheet.jumpTo(
      (_sheet.size - details.primaryDelta! / height).clamp(
        _sizes[_Stage.calendar]!,
        _sizes[_Stage.strip]!,
      ),
    );
  }

  /// A fling goes on to the next stage, a slow drag ends at the nearest one.
  void _endDrag(DragEndDetails details) {
    if (!_sheet.isAttached) return;
    final velocity = details.primaryVelocity ?? 0;
    final size = _sheet.size;
    final ahead = velocity.abs() < kMinFlingVelocity
        ? const <_Stage>[]
        : [
            for (final MapEntry(:key, :value) in _sizes.entries)
              if (velocity > 0 ? value < size : value > size) key,
          ];
    _show(
      ahead.isEmpty
          ? _stage
          : velocity > 0
          ? ahead.last
          : ahead.first,
    );
  }

  void _step() {
    final stages = _sizes.keys.toList();
    _show(stages[(stages.indexOf(_stage) + 1) % stages.length]);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final height = box.maxHeight;
        // The bar over the end covers this much of the list.
        final inset = MediaQuery.paddingOf(context).bottom;
        final peek = (twoPaneClosedHeight + inset).clamp(0.0, height);
        final partial = inset + _partialSize * (height - inset);
        final half = height - widget.compactHeight;
        final list = (height - widget.stripHeight).clamp(peek, height);
        _sizes = {
          _Stage.calendar: peek / height,
          if (widget.compact != null && half > peek + 60 && half < list)
            _Stage.compact: half / height,
          if (widget.compact == null &&
              partial > peek + 60 &&
              partial < list - 60)
            _Stage.partial: partial / height,
          _Stage.strip: list / height,
        };
        // On desktop, a wide schedule stays in sight at both sides of the list.
        final card =
            widget.compact == null &&
            box.maxWidth > _sheetWidth &&
            usesDesktopCalendarLayout(Theme.of(context).platform);
        final shown = _stage == _Stage.partial || card
            ? _Stage.calendar
            : _stage;
        final snapSizes = [?_sizes[_Stage.compact], ?_sizes[_Stage.partial]];
        if (!listEquals(snapSizes, _snapSizes)) _snapSizes = snapSizes;
        return Stack(
          children: [
            Positioned.fill(
              bottom: peek,
              child: MediaQuery.removePadding(
                context: context,
                removeBottom: true,
                child: PagePiece(
                  child: AnimatedSwitcher(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 150),
                    layoutBuilder: (current, previous) => Stack(
                      fit: StackFit.expand,
                      children: [...previous, ?current],
                    ),
                    child: KeyedSubtree(
                      // The schedule keeps its scroll position under the list.
                      key: ValueKey(shown),
                      child: switch (shown) {
                        _Stage.calendar || _Stage.partial => widget.calendar,
                        _Stage.compact => Align(
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            height: widget.compactHeight,
                            child: widget.compact,
                          ),
                        ),
                        _Stage.strip => Align(
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            height: widget.stripHeight,
                            child: widget.strip,
                          ),
                        ),
                      },
                    ),
                  ),
                ),
              ),
            ),
            PagePiece(
              part: PagePart.pane,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: card ? _sheetWidth : double.infinity,
                  ),
                  child: DraggableScrollableSheet(
                    controller: _sheet,
                    initialChildSize: _sizes[_Stage.calendar]!,
                    minChildSize: _sizes[_Stage.calendar]!,
                    maxChildSize: _sizes[_Stage.strip]!,
                    snap: true,
                    snapSizes: _snapSizes,
                    builder: (context, controller) => Listener(
                      onPointerDown: (_) => _motion.stop(),
                      child: Material(
                        key: const ValueKey('design-day-panel'),
                        color: tokens.group,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(24),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        // The scrolling list moves the sheet for touch and
                        // trackpads, but takes no mouse drags.
                        child: GestureDetector(
                          supportedDevices: const {PointerDeviceKind.mouse},
                          excludeFromSemantics: true,
                          onVerticalDragUpdate: (details) =>
                              _drag(details, height),
                          onVerticalDragEnd: _endDrag,
                          child: widget.panelBuilder(
                            context,
                            controller,
                            _step,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
