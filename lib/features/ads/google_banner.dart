import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'day_list_ad.dart';

// shortcut: Google's test ad units, replace with Daily's own (and the app IDs in
// Info.plist and AndroidManifest.xml) before adsAllowedProvider is connected.
String get _adUnitId => defaultTargetPlatform == TargetPlatform.iOS
    ? 'ca-app-pub-3940256099942544/2934735716'
    : 'ca-app-pub-3940256099942544/6300978111';

/// Loads one banner, or null when there is none. Nothing about the person or
/// their events goes into the request.
Future<LoadedAd?> loadGoogleBanner() async {
  final result = Completer<LoadedAd?>();
  try {
    await MobileAds.instance.initialize();
    final banner = BannerAd(
      size: AdSize.banner,
      adUnitId: _adUnitId,
      request: const AdRequest(nonPersonalizedAds: true),
      listener: BannerAdListener(
        // DayListAdController asks for the next ad, so AdMob's own refresh has
        // to be off for the ad unit. Where it is on, as it may be for the test
        // units, both are also called later on.
        onAdLoaded: (ad) {
          if (result.isCompleted) return;
          result.complete(
            LoadedAd(
              child: AdWidget(ad: ad as BannerAd),
              dispose: () => unawaited(ad.dispose()),
            ),
          );
        },
        onAdFailedToLoad: (ad, error) {
          if (result.isCompleted) return;
          debugPrint('Ad not loaded: ${error.code}');
          unawaited(ad.dispose());
          result.complete(null);
        },
      ),
    );
    await banner.load();
  } catch (error) {
    debugPrint('Ads unavailable: $error');
    if (!result.isCompleted) result.complete(null);
  }
  return result.future;
}
