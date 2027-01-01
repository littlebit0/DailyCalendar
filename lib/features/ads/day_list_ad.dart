import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/localization/app_localizations.dart';
import '../../core/theme/daily_design.dart';
import 'ads_allowed.dart';
import 'ads_consent.dart';
import 'google_banner.dart';

class LoadedAd {
  const LoadedAd({required this.child, required this.dispose});

  final Widget child;
  final VoidCallback dispose;
}

typedef AdLoader = Future<LoadedAd?> Function();

final adLoaderProvider = Provider<AdLoader>((ref) {
  final consent = ref.watch(adsConsentProvider);
  return () async =>
      await consent.mayRequestAds() ? await loadGoogleBanner() : null;
});

/// Null where there are no ads: not allowed, or a platform AdMob does not have.
final dayListAdProvider = Provider<DayListAdController?>((ref) {
  final supported =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  if (!supported || !ref.watch(adsAllowedProvider)) return null;
  final controller = DayListAdController(ref.watch(adLoaderProvider));
  ref.onDispose(controller.dispose);
  return controller;
});

/// How much right a place has to the ad.
enum _Rank {
  /// Below a dialog or a sheet: keeps the ad only while nobody else wants it,
  /// and requests no new one.
  covered,

  /// The end of a list, for a screen with no other place in sight.
  spare,

  /// At the edge of a scrolled view.
  partly,
  inSight,
}

/// The one ad all places share, so that turning pages does not request a new
/// one each time. It is where the user looks: in the place of the highest
/// [_Rank], and of those in the last one that came up. While it is in sight, a
/// new ad replaces it every minute.
class DayListAdController extends ChangeNotifier {
  DayListAdController(this._load) {
    _lifecycle = AppLifecycleListener(onResume: _request);
  }

  static const _requestEvery = Duration(minutes: 1);

  final AdLoader _load;
  final _places = <Object, _Rank>{};
  late final AppLifecycleListener _lifecycle;
  // Moves the platform view along instead of having it twice for a frame.
  var _adKey = GlobalKey();
  LoadedAd? _ad;
  final _loaded = ValueNotifier(false);
  var _loading = false;
  var _disposed = false;
  // Runs from an answer to the next request, also when there was no ad.
  Timer? _wait;

  /// Once there is an ad, there always is one.
  ValueListenable<bool> get loaded => _loaded;

  Object? get _owner {
    MapEntry<Object, _Rank>? best;
    for (final place in _places.entries) {
      if (best == null || place.value.index >= best.value.index) best = place;
    }
    return best?.key;
  }

  Widget? _adFor(Object place) {
    final ad = _ad;
    if (ad == null || _owner != place) return null;
    return KeyedSubtree(key: _adKey, child: ad.child);
  }

  /// Null takes [place] out.
  void _setRank(Object place, _Rank? rank) {
    if (_disposed || _places[place] == rank) return;
    final before = _owner;
    _places.remove(place);
    if (rank != null) _places[place] = rank;
    if (_owner != before) notifyListeners();
    _request();
  }

  void _request() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (_disposed ||
        _loading ||
        (_places[_owner] ?? _Rank.covered) == _Rank.covered ||
        (_wait?.isActive ?? false) ||
        state != null && state != AppLifecycleState.resumed) {
      return;
    }
    unawaited(_replace());
  }

  Future<void> _replace() async {
    _loading = true;
    final ad = await _load();
    _loading = false;
    if (_disposed) {
      ad?.dispose();
      return;
    }
    _wait = Timer(_requestEvery, _request);
    // Without a new ad the old one stays.
    if (ad == null) return;
    final old = _ad;
    _ad = ad;
    _adKey = GlobalKey();
    _loaded.value = true;
    notifyListeners();
    if (old == null) return;
    // It is on screen until the next frame.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => old.dispose())
      ..ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    _wait?.cancel();
    _lifecycle.dispose();
    _ad?.dispose();
    _loaded.dispose();
    super.dispose();
  }
}

/// Tells the day lists below whether they are in sight. For lists that are
/// built ahead: a [TickerMode] would also pause the providers they load from.
class DayListAdScope extends InheritedWidget {
  const DayListAdScope({
    super.key,
    required this.inSight,
    required super.child,
  });

  final bool inSight;

  static bool _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DayListAdScope>()?.inSight ??
      true;

  @override
  bool updateShouldNotify(DayListAdScope oldWidget) =>
      inSight != oldWidget.inSight;
}

/// Tells the ads below how much of the screen's end the bar of a phone is over.
/// An ad must not be under it: hidden, and tapped in place of a button.
class AdsClearOf extends InheritedWidget {
  const AdsClearOf({super.key, required this.bottom, required super.child});

  final double bottom;

  static double _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AdsClearOf>()?.bottom ?? 0;

  @override
  bool updateShouldNotify(AdsClearOf oldWidget) => bottom != oldWidget.bottom;
}

/// The ad in a fixed place above a page, or between the parts of a scrolled
/// one. Takes no space until an ad is there, and then keeps it.
class AdBanner extends ConsumerWidget {
  /// For a page that scrolls the banner along.
  const AdBanner({super.key, this.width}) : _fixed = false;

  /// For the top of a page, which a low window needs for itself.
  const AdBanner.fixed({super.key, this.width}) : _fixed = true;

  static const height = 88.0;
  static const _minWindowHeight = 600.0;

  /// The space there is, where a [LayoutBuilder] cannot be.
  final double? width;
  final bool _fixed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(dayListAdProvider);
    if (controller == null ||
        _fixed && MediaQuery.sizeOf(context).height < _minWindowHeight) {
      return const SizedBox.shrink();
    }
    Widget slot(double width) => width < DayListAd.size.width
        ? const SizedBox.shrink()
        : _Slot(
            key: ObjectKey(controller),
            controller: controller,
            padding: const EdgeInsets.only(top: 8, bottom: 12),
          );
    if (width case final width?) return slot(width);
    return LayoutBuilder(builder: (context, box) => slot(box.maxWidth));
  }
}

/// Tells how much space an [AdBanner] takes, for a page that has to count with
/// it: 0 until there is an ad, null where there are none.
class AdBannerSpace extends ConsumerWidget {
  const AdBannerSpace({super.key, required this.builder});

  final Widget Function(BuildContext context, double? height) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(dayListAdProvider);
    if (controller == null) return builder(context, null);
    return LayoutBuilder(
      builder: (context, box) => ValueListenableBuilder(
        valueListenable: controller.loaded,
        builder: (context, loaded, _) => builder(
          context,
          box.maxWidth < DayListAd.size.width
              ? null
              : loaded
              ? AdBanner.height
              : 0,
        ),
      ),
    );
  }
}

/// The ad at the end of a list, on a screen that shows no other. Takes no space
/// without it.
class DayListAd extends ConsumerWidget {
  const DayListAd({super.key});

  static const size = Size(320, 50);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(dayListAdProvider);
    if (controller == null) return const SizedBox.shrink();
    return LayoutBuilder(
      // An ad must not be cut off or scaled.
      builder: (context, box) => box.maxWidth < size.width
          ? const SizedBox.shrink()
          : _Slot(
              key: ObjectKey(controller),
              controller: controller,
              spare: true,
              // Away from the buttons above, so that nobody taps the ad by
              // mistake.
              padding: const EdgeInsets.only(top: 32),
            ),
    );
  }
}

/// [list] with the ad below it, in sight without scrolling. Only for a list
/// with nothing to tap below: an ad must not be between buttons.
class DayListWithAdBelow extends ConsumerWidget {
  const DayListWithAdBelow({
    super.key,
    required this.inset,
    required this.bottom,
    required this.list,
  });

  /// A lower one is on its way out, or has no room for both.
  static const _minHeight = 240.0;

  /// What the ad keeps clear at the screen's edge.
  final double inset;

  /// The same for the list, where there is no ad.
  final double bottom;
  final Widget Function(double bottom) list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(dayListAdProvider);
    if (controller == null) return list(bottom);
    return ValueListenableBuilder(
      valueListenable: controller.loaded,
      builder: (context, loaded, _) {
        // Made here, so that dragging the sheet does not build them again.
        final alone = list(bottom);
        final aboveAd = list(0);
        return LayoutBuilder(
          builder: (context, box) {
            final fits =
                box.maxWidth >= DayListAd.size.width &&
                box.maxHeight >= _minHeight;
            return Column(
              children: [
                Expanded(child: fits && loaded ? aboveAd : alone),
                if (fits)
                  _Slot(
                    key: ObjectKey(controller),
                    controller: controller,
                    padding: EdgeInsets.only(top: 12, bottom: 8 + inset),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _Slot extends StatefulWidget {
  const _Slot({
    super.key,
    required this.controller,
    required this.padding,
    this.spare = false,
  });

  final DayListAdController controller;
  final EdgeInsets padding;
  final bool spare;

  @override
  State<_Slot> createState() => _SlotState();
}

class _SlotState extends State<_Slot> {
  static const _labelHeight = 18.0;

  /// Not in a page that is kept but hidden, nor in one built ahead.
  var _shown = false;
  var _covered = false;

  /// The ad would be under the bar of a phone.
  var _underBar = false;

  /// Where the bar over the end of the screen starts.
  var _end = double.infinity;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown =
        TickerMode.valuesOf(context).enabled && DayListAdScope._of(context);
    _covered = !(ModalRoute.isCurrentOf(context) ?? true);
    final bar = AdsClearOf._of(context);
    _end = bar == 0 ? double.infinity : MediaQuery.sizeOf(context).height - bar;
  }

  @override
  void dispose() {
    final controller = widget.controller;
    // Others cannot be built again while this is taken out.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => controller._setRank(this, null),
    );
    super.dispose();
  }

  /// Looks after each frame where the place is now. Asks for no frames itself.
  void _follow() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final rank = _rank();
    final underBar = rank != null && _reachesBar();
    if (underBar != _underBar) setState(() => _underBar = underBar);
    // The place asks for the first ad all the same: it is seen by scrolling.
    widget.controller._setRank(
      this,
      underBar && widget.controller.loaded.value ? null : rank,
    );
    _follow();
  });

  _Rank? _rank() {
    if (!_shown) return null;
    final sight = _sight();
    return sight == null
        ? null
        : _covered
        ? _Rank.covered
        : widget.spare
        ? _Rank.spare
        : sight;
  }

  /// Counts with the ad also while there is none, so that putting it there does
  /// not change the answer.
  bool _reachesBar() {
    final box = context.findRenderObject()! as RenderBox;
    final ad = widget.padding.top + _labelHeight + DayListAd.size.height;
    return box.localToGlobal(Offset(0, ad)).dy > _end;
  }

  /// Whether the views it is scrolled in show it, and its middle.
  _Rank? _sight() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    if (box.localToGlobal(Offset.zero).dy > _end) return null;
    var middle = true;
    for (RenderObject? node = box.parent; node != null; node = node.parent) {
      if (node is! RenderAbstractViewport || node is! RenderBox) continue;
      final view = (node as RenderBox).size;
      final transform = box.getTransformTo(node);
      // A child that is only kept has no place.
      if (transform.entry(0, 0) == 0) return null;
      final place = MatrixUtils.transformRect(
        transform,
        Offset.zero & box.size,
      );
      // Before there is an ad the place is a line without height.
      final seen =
          place.left < view.width &&
          place.right >= 0 &&
          (place.height == 0
              ? place.top >= 0 && place.top <= view.height
              : place.top < view.height && place.bottom > 0);
      if (!seen) return null;
      middle = middle && (Offset.zero & view).contains(place.center);
    }
    return middle ? _Rank.inSight : _Rank.partly;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final ad = _underBar ? null : controller._adFor(this);
      // The end of a list keeps the space under the bar, to be scrolled up.
      final kept = _underBar && controller._owner == null;
      if (!controller.loaded.value || widget.spare && ad == null && !kept) {
        return const SizedBox.shrink();
      }
      return Padding(
        padding: widget.padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: _labelHeight,
              child: ad == null
                  ? null
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.topCenter,
                      child: Text(
                        context.tr('광고'),
                        key: const ValueKey('day-list-ad-label'),
                        style: TextStyle(
                          fontSize: 12,
                          color: DailyDesignTokens.of(context).sub,
                        ),
                      ),
                    ),
            ),
            SizedBox.fromSize(size: DayListAd.size, child: ad),
          ],
        ),
      );
    },
  );
}
