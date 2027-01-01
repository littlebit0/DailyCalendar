import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'day_list_ad.dart';

/// The calls to Google's consent tool. They throw when Google reports an error.
class ConsentTool {
  const ConsentTool();

  /// Has to run once per app start, before the others say anything of use.
  Future<void> update() {
    final result = Completer<void>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(
        // Works on simulators and emulators only.
        consentDebugSettings: const bool.fromEnvironment('DAILY_TEST_ADS_EEA')
            ? ConsentDebugSettings(
                debugGeography: DebugGeography.debugGeographyEea,
              )
            : null,
      ),
      result.complete,
      result.completeError,
    );
    return result.future;
  }

  /// Returns when the person is done with the form, or none was needed.
  Future<void> showFormIfRequired() =>
      _shown(ConsentForm.loadAndShowConsentFormIfRequired);

  Future<bool> canRequestAds() => ConsentInformation.instance.canRequestAds();

  /// Whether the law where the person is asks for a way to change the choice.
  Future<bool> optionsRequired() async =>
      await ConsentInformation.instance.getPrivacyOptionsRequirementStatus() ==
      PrivacyOptionsRequirementStatus.required;

  Future<void> showOptions() => _shown(ConsentForm.showPrivacyOptionsForm);

  static Future<void> _shown(
    Future<void> Function(OnConsentFormDismissedListener) show,
  ) async {
    FormError? failure;
    await show((error) => failure = error);
    if (failure case final error?) throw error;
  }
}

/// Asks for consent where the law needs it, before the first ad request.
class AdsConsent {
  AdsConsent(this._tool);

  final ConsentTool _tool;
  Future<void>? _updated;
  var _asked = false;

  Future<void> _update() async {
    final running = _updated ??= _tool.update();
    try {
      await running;
    } catch (_) {
      // The next request tries again.
      if (identical(_updated, running)) _updated = null;
      rethrow;
    }
  }

  /// False until Google's tool allows it, also when that could not be checked.
  Future<bool> mayRequestAds() async {
    try {
      await _update();
      if (!_asked) {
        await _tool.showFormIfRequired();
        // Whoever closed the form is not asked again until the next start.
        _asked = true;
      }
      return await _tool.canRequestAds();
    } catch (error) {
      debugPrint('Ad consent unknown: $error');
      return false;
    }
  }

  Future<bool> optionsRequired() async {
    try {
      await _update();
      return await _tool.optionsRequired();
    } catch (error) {
      debugPrint('Ad consent unknown: $error');
      return false;
    }
  }

  Future<void> showOptions() => _tool.showOptions();
}

final adsConsentProvider = Provider<AdsConsent>(
  (ref) => AdsConsent(const ConsentTool()),
);

/// Whether the settings offer to change the choice. Does not ask Google about
/// people who see no ads.
final adOptionsRequiredProvider = FutureProvider.autoDispose<bool>(
  (ref) async =>
      ref.watch(dayListAdProvider) != null &&
      await ref.watch(adsConsentProvider).optionsRequired(),
);
