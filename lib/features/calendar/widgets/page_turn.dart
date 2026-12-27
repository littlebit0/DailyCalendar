import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Keeps what [child] last showed, to let it slide out after it has changed.
class PictureBoundary extends RepaintBoundary {
  const PictureBoundary({super.key, super.child});

  /// The picture of the boundary with [key], or null when nothing is to move.
  static ui.Image? take(GlobalKey key) {
    final context = key.currentContext;
    if (context == null || MediaQuery.disableAnimationsOf(context)) return null;
    final box = context.findRenderObject();
    return box is _RenderPicture
        ? box.take(MediaQuery.devicePixelRatioOf(context))
        : null;
  }

  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) =>
      _RenderPicture();
}

class _RenderPicture extends RenderRepaintBoundary {
  /// Reads the layer: [toImageSync] refuses once a change waits for painting,
  /// and a page is changed right then.
  ui.Image? take(double pixelRatio) {
    final painted = layer;
    if (painted is! OffsetLayer || !hasSize || size.isEmpty) return null;
    return painted.toImageSync(Offset.zero & size, pixelRatio: pixelRatio);
  }
}

/// A pager that a finger moves sideways, and that changes its page up and down
/// where the settings ask for it (#1883).
class PageTurn extends StatefulWidget {
  const PageTurn({super.key, required this.child});

  final Widget child;

  @override
  State<PageTurn> createState() => PageTurnState();
}

class PageTurnState extends State<PageTurn>
    with SingleTickerProviderStateMixin {
  final _picture = GlobalKey();
  late final _slide = AnimationController(vsync: this, value: 1);
  ui.Image? _leaving;
  var _direction = 1;

  /// Shows [page] of [controller], the pager below, along [axis].
  Future<void> show(
    PageController controller,
    int page, {
    required Axis axis,
    required Duration duration,
  }) {
    const curve = Curves.easeOutCubic;
    if (axis == Axis.horizontal) {
      return controller.animateToPage(page, duration: duration, curve: curve);
    }
    final from = controller.page ?? page.toDouble();
    if (from == page) return Future.value();
    final leaving = PictureBoundary.take(_picture);
    controller.jumpToPage(page);
    _leaving?.dispose();
    _leaving = leaving;
    _direction = page > from ? 1 : -1;
    if (leaving == null) {
      _slide.value = 1;
      return Future.value();
    }
    _slide.value = 0;
    // Like the pager's own animation, this is done too when a later page change
    // takes over. The picture is then no longer this one.
    final done = Completer<void>();
    _slide.animateTo(1, duration: duration, curve: curve).whenCompleteOrCancel(
      () {
        if (mounted && identical(_leaving, leaving)) {
          setState(() => _leaving = null);
          leaving.dispose();
        }
        done.complete();
      },
    );
    return done.future;
  }

  @override
  void dispose() {
    _leaving?.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PictureBoundary(
    key: _picture,
    child: ClipRect(
      child: AnimatedBuilder(
        animation: _slide,
        child: widget.child,
        builder: (context, child) => Stack(
          fit: StackFit.expand,
          children: [
            FractionalTranslation(
              translation: Offset(0, _direction * (1 - _slide.value)),
              child: child,
            ),
            if (_leaving case final image?)
              FractionalTranslation(
                translation: Offset(0, -_direction * _slide.value),
                child: IgnorePointer(
                  child: RawImage(image: image, fit: BoxFit.fill),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
