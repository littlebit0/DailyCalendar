import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/localization/app_localizations.dart';
import '../../core/theme/daily_design.dart';
import 'ads_allowed.dart';
import 'google_banner.dart';

class LoadedAd {
  const LoadedAd({required this.child, required this.dispose});

  final Widget child;
  final VoidCallback dispose;
}

typedef AdLoader = Future<LoadedAd?> Function();

final adLoaderProvider = Provider<AdLoader>((ref) => loadGoogleBanner);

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

/// The one ad all day lists share, so that turning days does not request a new
/// one each time. An ad can only be in one place: the last list that came up
/// has it, and gives it back when it goes. While a list has it, a new ad
/// replaces it every minute.
class DayListAdController extends ChangeNotifier {
  DayListAdController(this._load) {
    _lifecycle = AppLifecycleListener(onResume: _request);
  }

  static const _requestEvery = Duration(minutes: 1);

  final AdLoader _load;
  final _slots = <Object>[];
  late final AppLifecycleListener _lifecycle;
  // Moves the platform view along instead of having it twice for a frame.
  var _adKey = GlobalKey();
  LoadedAd? _ad;
  var _loading = false;
  var _disposed = false;
  // Runs from an answer to the next request, also when there was no ad.
  Timer? _wait;

  bool get loaded => _ad != null;

  Widget? adFor(Object slot) {
    final ad = _ad;
    if (ad == null || _slots.lastOrNull != slot) return null;
    return KeyedSubtree(key: _adKey, child: ad.child);
  }

  void claim(Object slot) {
    if (_disposed || _slots.lastOrNull == slot) return;
    _slots
      ..remove(slot)
      ..add(slot);
    notifyListeners();
    _request();
  }

  void release(Object slot) {
    if (_disposed || !_slots.remove(slot)) return;
    notifyListeners();
  }

  void _request() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (_disposed ||
        _loading ||
        _slots.isEmpty ||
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

/// The ad at the end of a list. Takes no space until an ad is there.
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
          : _Slot(key: ObjectKey(controller), controller: controller),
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
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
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
                Expanded(child: fits && controller.loaded ? aboveAd : alone),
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
    // Away from the buttons above, so that nobody taps the ad by mistake.
    this.padding = const EdgeInsets.only(top: 32),
  });

  final DayListAdController controller;
  final EdgeInsets padding;

  @override
  State<_Slot> createState() => _SlotState();
}

class _SlotState extends State<_Slot> {
  var _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A calendar page that is kept but hidden has its tickers off.
    _shown =
        TickerMode.valuesOf(context).enabled && DayListAdScope._of(context);
    _update();
  }

  @override
  void dispose() {
    _shown = false;
    _update();
    super.dispose();
  }

  /// After the frame: the lists that have to give the ad up may already be
  /// built in this one.
  void _update() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_shown) {
      widget.controller.claim(this);
    } else {
      widget.controller.release(this);
    }
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      if (!widget.controller.loaded) return const SizedBox.shrink();
      final ad = widget.controller.adFor(this);
      return Padding(
        padding: widget.padding,
        child: Column(
          children: [
            Text(
              context.tr('광고'),
              key: const ValueKey('day-list-ad-label'),
              style: TextStyle(
                fontSize: 12,
                color: DailyDesignTokens.of(context).sub,
              ),
            ),
            const SizedBox(height: 4),
            SizedBox.fromSize(size: DayListAd.size, child: ad),
          ],
        ),
      );
    },
  );
}
