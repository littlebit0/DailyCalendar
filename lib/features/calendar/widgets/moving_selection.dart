import 'package:flutter/material.dart';

/// How long a page and the mark of its button take to move.
const calendarPageMoveDuration = Duration(milliseconds: 260);
const calendarPageMoveCurve = Curves.easeOutCubic;

/// Paints the mark behind the selected one of the buttons in [builder], and
/// moves it from button to button. Each button gives the box to mark the key
/// it is handed.
class MovingSelection<T extends Object> extends StatefulWidget {
  const MovingSelection({
    super.key,
    required this.selected,
    required this.look,
    required this.builder,
  });

  final T? selected;
  final ({Color color, double radius}) Function(T item) look;
  final Widget Function(BuildContext context, Key Function(T item) keyOf)
  builder;

  @override
  State<MovingSelection<T>> createState() => _MovingSelectionState<T>();
}

class _MovingSelectionState<T extends Object> extends State<MovingSelection<T>>
    with SingleTickerProviderStateMixin {
  final _keys = <T, GlobalKey>{};
  late final _move = AnimationController(
    vsync: this,
    duration: calendarPageMoveDuration,
    value: 1,
  );

  /// Where the mark set off, and where it was painted last.
  (RRect, Color)? _from;
  (RRect, Color)? _painted;

  @override
  void didUpdateWidget(covariant MovingSelection<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected == oldWidget.selected) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _move.value = 1;
      return;
    }
    _from = _painted;
    _move.forward(from: 0);
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  void _paint(Canvas canvas) {
    _painted = _mark();
    if (_painted case (final shape, final color)?) {
      canvas.drawRRect(shape, Paint()..color = color);
    }
  }

  /// The button is measured now: it can change its size or place at any time.
  (RRect, Color)? _mark() {
    final item = widget.selected;
    final box = _keys[item]?.currentContext?.findRenderObject();
    if (item == null || box is! RenderBox) return null;
    final (:color, :radius) = widget.look(item);
    final shape = RRect.fromRectAndRadius(
      box.localToGlobal(Offset.zero, ancestor: context.findRenderObject()) &
          box.size,
      Radius.circular(radius),
    );
    final t = calendarPageMoveCurve.transform(_move.value);
    return switch (_from) {
      (final from, final fromColor) when t < 1 => (
        RRect.lerp(from, shape, t)!,
        Color.lerp(fromColor, color, t)!,
      ),
      _ => (shape, color),
    };
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _SelectionPainter(_paint, _move),
      child: widget.builder(
        context,
        (item) => _keys.putIfAbsent(item, GlobalKey.new),
      ),
    ),
  );
}

class _SelectionPainter extends CustomPainter {
  _SelectionPainter(this.onPaint, Listenable move) : super(repaint: move);

  final void Function(Canvas canvas) onPaint;

  @override
  void paint(Canvas canvas, Size size) => onPaint(canvas);

  @override
  bool shouldRepaint(_SelectionPainter oldDelegate) => true;
}
