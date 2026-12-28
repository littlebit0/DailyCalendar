import 'package:flutter/material.dart';

/// What two calendar pages can have in common, which then stays in its place
/// while the rest of the page changes.
enum PagePart {
  /// The week or small month above the days.
  strip,

  /// Where that is the small month, which folds to the week of the others.
  smallMonth,

  /// The day list below the calendar of the two-pane design.
  pane,

  /// That list where it takes the whole page below the strip.
  fullPane,

  /// The academic periods beside the days.
  rail,
}

/// How the page below it moves when another page is opened.
class PageMotion extends InheritedWidget {
  const PageMotion({
    super.key,
    required this.offset,
    required this.shared,
    required this.leaving,
    required this.width,
    this.progress = kAlwaysCompleteAnimation,
    this.lift = 0,
    this.grown = 0,
    this.folds = false,
    required super.child,
  });

  /// In parts of the size of the page.
  final Animation<Offset> offset;

  /// What stays. When empty, the page moves as a whole, not in pieces.
  final Set<PagePart> shared;
  final bool leaving;
  final double width;

  /// From 0 to 1, together with [offset].
  final Animation<double> progress;

  /// How much lower the page starts than it ends, where the header above the
  /// pages changes its height with them.
  final double lift;

  /// How much higher the space of the pages is now than this page.
  final double grown;

  /// The small month of one page folds to the week of the other, or opens from
  /// it.
  final bool folds;

  static PageMotion? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageMotion>();

  /// A leaving page is above the new one, whose own background shows.
  static bool hidesBackground(BuildContext context) {
    final motion = maybeOf(context);
    return motion != null && motion.leaving && motion.shared.isNotEmpty;
  }

  /// How far the page is from its place, from 0 to 1.
  double get away => offset.value.distance.clamp(0.0, 1.0);

  /// How much lower than in its place the page is.
  double get lower => lift * (1 - progress.value);

  /// 1 in the place of the page, 0 from [_nearby] on.
  double get _nearPlace => (1 - away / _nearby).clamp(0.0, 1.0);

  /// 1 until the page is almost gone, then down to 0.
  double get _nearEnd => ((1 - away) / _nearby).clamp(0.0, 1.0);

  /// Keeps what is at the lower end of the page there.
  double get _toLowerEnd => grown - lower;

  @override
  bool updateShouldNotify(PageMotion oldWidget) =>
      offset != oldWidget.offset ||
      shared != oldWidget.shared ||
      leaving != oldWidget.leaving ||
      width != oldWidget.width ||
      progress != oldWidget.progress ||
      lift != oldWidget.lift ||
      grown != oldWidget.grown ||
      folds != oldWidget.folds;
}

/// A piece of a page that moves in pieces. It slides within its own box, or
/// stays when the other page has [part] too: the leaving one then fades.
class PagePiece extends StatelessWidget {
  const PagePiece({
    super.key,
    this.part,
    this.smallMonth = false,
    required this.child,
  });

  final PagePart? part;

  /// Whether this is the month that [PageMotion.folds].
  final bool smallMonth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = PageMotion.maybeOf(context);
    final active = motion != null && motion.shared.isNotEmpty;
    final stays = active && motion.shared.contains(part);
    return ClipRect(
      clipBehavior: active && !stays ? Clip.hardEdge : Clip.none,
      child: _Moved(
        motion: active ? motion : null,
        place: (motion) => stays
            ? Offset(0, part == PagePart.pane ? motion._toLowerEnd : 0)
            : Offset(motion.offset.value.dx, 0) * motion.width,
        opacity: (motion) => !stays
            ? 1
            : part == PagePart.strip && motion.folds
            ? (smallMonth ? motion._nearEnd : motion._nearPlace)
            // The leaving calendar must not show through its list.
            : part == PagePart.pane
            ? motion._nearEnd
            : motion.leaving
            ? 1 - motion.away
            : 1,
        child: child,
      ),
    );
  }
}

/// The page-high day list of the two-pane design. It grows from the closed
/// list of the other page, or shrinks to it.
class GrowingPane extends StatelessWidget {
  const GrowingPane({
    super.key,
    required this.closedHeight,
    required this.child,
  });

  final double closedHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = PageMotion.maybeOf(context);
    final grows =
        motion != null &&
        motion.shared.contains(PagePart.pane) &&
        !motion.shared.contains(PagePart.fullPane);
    return LayoutBuilder(
      builder: (context, box) => _Moved(
        motion: grows ? motion : null,
        place: (motion) => Offset(
          0,
          motion.away * (box.maxHeight - closedHeight) + motion._toLowerEnd,
        ),
        opacity: (motion) => motion._nearEnd,
        child: child,
      ),
    );
  }
}

class _Moved extends StatelessWidget {
  const _Moved({
    required this.motion,
    required this.place,
    required this.opacity,
    required this.child,
  });

  /// Null leaves [child] alone.
  final PageMotion? motion;
  final Offset Function(PageMotion motion) place;
  final double Function(PageMotion motion) opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = this.motion;
    return AnimatedBuilder(
      animation: motion?.offset ?? kAlwaysCompleteAnimation,
      builder: (context, child) => Transform.translate(
        offset: motion == null ? Offset.zero : place(motion),
        child: Opacity(
          opacity: motion == null ? 1 : opacity(motion),
          child: child,
        ),
      ),
      child: RepaintBoundary(
        child: _Inside(moved: motion != null, child: child),
      ),
    );
  }
}

/// Keeps the pieces below a piece that moves from moving once more.
class _Inside extends StatelessWidget {
  const _Inside({required this.moved, required this.child});

  final bool moved;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = PageMotion.maybeOf(context);
    return PageMotion(
      offset: motion?.offset ?? _inPlace,
      shared: moved ? const {} : motion?.shared ?? const {},
      leaving: motion?.leaving ?? false,
      width: motion?.width ?? 0,
      child: child,
    );
  }
}

/// The part of a move in which one piece turns into the other.
const _nearby = 0.3;

const _inPlace = AlwaysStoppedAnimation(Offset.zero);
