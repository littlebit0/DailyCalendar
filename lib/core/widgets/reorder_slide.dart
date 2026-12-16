import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Slides a list row from where it was drawn to its new slot when its [index]
/// changes, so a re-sort (such as completing an event, #1270) reads as motion
/// instead of a jump. Give it a key that follows the item, not the index.
///
/// It animates only when both [index] and [trigger] change, so scrolling,
/// resizing, drag-and-drop or a rebuild for another reason never does. Pass
/// what should cause motion as [trigger] (for example the list's completed
/// keys). "Reduce motion" turns it off.
class ReorderSlide extends StatefulWidget {
  const ReorderSlide({
    super.key,
    required this.index,
    required this.trigger,
    required this.child,
    this.duration = const Duration(milliseconds: 280),
  });

  final int index;
  final Object? trigger;
  final Widget child;
  final Duration duration;

  @override
  State<ReorderSlide> createState() => _ReorderSlideState();
}

class _ReorderSlideState extends State<ReorderSlide>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  late final Animation<double> _progress = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  Offset _from = Offset.zero;

  Offset get _shift => _from * (1 - _progress.value);

  @override
  void didUpdateWidget(covariant ReorderSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = widget.duration;
    if (oldWidget.index == widget.index ||
        oldWidget.trigger == widget.trigger ||
        MediaQuery.maybeDisableAnimationsOf(context) == true) {
      return;
    }
    final box = context.findRenderObject();
    if (box is! _RenderReorderSlide) return;
    // Positions are only safe to read after layout, so the render object
    // compares the slot it painted last with the new one at the next paint.
    box.slideOnNextPaint((delta) {
      // Called during paint: start the run after this frame, not now.
      _from = delta;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _controller.forward(from: 0);
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _progress,
      child: widget.child,
      builder: (context, child) => _ReorderSlideBox(
        shift: _shift,
        scrollPosition: Scrollable.maybeOf(context)?.position,
        child: child,
      ),
    );
  }
}

class _ReorderSlideBox extends SingleChildRenderObjectWidget {
  const _ReorderSlideBox({
    required this.shift,
    required this.scrollPosition,
    super.child,
  });

  final Offset shift;
  final ScrollPosition? scrollPosition;

  @override
  _RenderReorderSlide createRenderObject(BuildContext context) =>
      _RenderReorderSlide(shift)..scrollPosition = scrollPosition;

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReorderSlide renderObject,
  ) {
    renderObject
      ..shift = shift
      ..scrollPosition = scrollPosition;
  }
}

class _RenderReorderSlide extends RenderProxyBox {
  _RenderReorderSlide(this._shift);

  Offset _shift;
  Offset get shift => _shift;
  set shift(Offset value) {
    if (value == _shift) return;
    _shift = value;
    markNeedsPaint();
  }

  // The enclosing scroll view: its offset is added so that scrolling between
  // two paints is not mistaken for a move.
  ScrollPosition? scrollPosition;

  // Where the row was last seen, in scroll content coordinates.
  Offset? _lastVisible;
  ValueChanged<Offset>? _onMeasured;

  void slideOnNextPaint(ValueChanged<Offset> onMeasured) {
    _onMeasured = onMeasured;
    markNeedsPaint();
  }

  Offset _contentPosition() {
    final global = localToGlobal(Offset.zero);
    final position = scrollPosition;
    if (position == null || !position.hasPixels) return global;
    return position.axis == Axis.vertical
        ? global.translate(0, position.pixels)
        : global.translate(position.pixels, 0);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // Layout is done here, so reading positions is safe.
    final slot = _contentPosition();
    final onMeasured = _onMeasured;
    _onMeasured = null;
    final before = _lastVisible;
    if (onMeasured != null && before != null) {
      final delta = before - slot;
      if (delta.distanceSquared >= 0.25) {
        // Paint this very frame at the old spot, so the row never flashes at
        // its destination first.
        _shift = delta;
        onMeasured(delta);
      }
    }
    _lastVisible = slot + _shift;
    super.paint(context, offset + _shift);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return result.addWithPaintOffset(
      offset: _shift,
      position: position,
      hitTest: (result, transformed) =>
          super.hitTestChildren(result, position: transformed),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(_shift.dx, _shift.dy, 0, 1);
  }
}
