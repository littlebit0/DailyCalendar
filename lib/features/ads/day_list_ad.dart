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
/// has it, and gives it back when it goes.
class DayListAdController extends ChangeNotifier {
  DayListAdController(this._load);

  static const _retryAfter = Duration(minutes: 1);

  final AdLoader _load;
  final _slots = <Object>[];
  // Moves the platform view along instead of having it twice for a frame.
  final _adKey = GlobalKey();
  LoadedAd? _ad;
  var _loading = false;
  var _disposed = false;
  DateTime? _failedAt;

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
    unawaited(_loadOnce());
  }

  void release(Object slot) {
    if (_disposed || !_slots.remove(slot)) return;
    notifyListeners();
  }

  Future<void> _loadOnce() async {
    final failedAt = _failedAt;
    if (_ad != null ||
        _loading ||
        failedAt != null &&
            DateTime.now().difference(failedAt).abs() < _retryAfter) {
      return;
    }
    _loading = true;
    final ad = await _load();
    _loading = false;
    if (_disposed) {
      ad?.dispose();
      return;
    }
    _failedAt = ad == null ? DateTime.now() : null;
    _ad = ad;
    if (ad != null) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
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

/// The ad at the end of a day's list. Takes no space until an ad is there.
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

class _Slot extends StatefulWidget {
  const _Slot({super.key, required this.controller});

  final DayListAdController controller;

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
        // Away from the buttons above, so that nobody taps the ad by mistake.
        padding: const EdgeInsets.only(top: 32),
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
