import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';

import 'premium_entitlement.dart';

class PremiumProduct {
  const PremiumProduct({
    required this.id,
    required this.price,
    this.freeTrial = false,
    this.details,
  });

  final String id;

  /// The price after any trial, written by the store.
  final String price;

  /// The store gives this customer a free month first.
  final bool freeTrial;
  final ProductDetails? details;
}

/// The App Store or Google Play, reduced to what Daily sells.
class PremiumStore {
  static bool get supported =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.iOS ||
        TargetPlatform.macOS ||
        TargetPlatform.android => true,
        _ => false,
      };

  static bool get isGooglePlay =>
      defaultTargetPlatform == TargetPlatform.android;

  Future<bool> available() => InAppPurchase.instance.isAvailable();

  Stream<List<PurchaseDetails>> get purchases =>
      InAppPurchase.instance.purchaseStream.map(
        (purchases) => [
          for (final purchase in purchases) withPlayState(purchase),
        ],
      );

  /// The plugin calls every purchase it looks up on Google Play restored, also
  /// one that is not paid yet.
  @visibleForTesting
  static PurchaseDetails withPlayState(PurchaseDetails purchase) {
    if (purchase is GooglePlayPurchaseDetails &&
        purchase.billingClientPurchase.purchaseState ==
            PurchaseStateWrapper.pending) {
      purchase.status = PurchaseStatus.pending;
    }
    return purchase;
  }

  /// [trialAllowed] is false when the server says this account had its trial.
  Future<List<PremiumProduct>> products(
    Set<String> ids, {
    required bool trialAllowed,
  }) async {
    final response = await InAppPurchase.instance.queryProductDetails(ids);
    if (response.error case final error?) throw error;
    final found = response.productDetails;
    if (isGooglePlay) {
      return [
        for (final id in ids)
          ?playProduct(
            found.whereType<GooglePlayProductDetails>().where(
              (details) => details.id == id,
            ),
            trialAllowed: trialAllowed,
          ),
      ];
    }
    final trials = trialAllowed ? await _appleTrials(ids) : const <String>{};
    return [
      for (final details in found)
        PremiumProduct(
          id: details.id,
          price: details.price,
          freeTrial: trials.contains(details.id),
          details: details,
        ),
    ];
  }

  /// Google Play lists one entry per offer, and only offers the customer may
  /// still use.
  @visibleForTesting
  static PremiumProduct? playProduct(
    Iterable<GooglePlayProductDetails> entries, {
    required bool trialAllowed,
  }) {
    SubscriptionOfferDetailsWrapper? offer(GooglePlayProductDetails entry) =>
        entry.subscriptionIndex == null
        ? null
        : entry.productDetails.subscriptionOfferDetails![entry
              .subscriptionIndex!];
    final plain = entries
        .where((entry) => offer(entry)?.offerId == null)
        .firstOrNull;
    if (plain == null) return null;
    final trial = !trialAllowed
        ? null
        : entries.where((entry) {
            final first = offer(entry)?.pricingPhases.first;
            return first != null &&
                first.priceAmountMicros == 0 &&
                first.billingPeriod == 'P1M';
          }).firstOrNull;
    return PremiumProduct(
      id: plain.id,
      price: plain.price,
      freeTrial: trial != null,
      details: trial ?? plain,
    );
  }

  static const _trials = MethodChannel('daily/store_trials');

  /// Products with a free first month this Apple account may still use. The
  /// plugin does not tell it (apple_store/DailyStoreTrials.swift).
  static Future<Set<String>> _appleTrials(Set<String> ids) async {
    try {
      final found = await _trials.invokeListMethod<String>('freeMonths', [
        ...ids,
      ]);
      return {...?found};
    } on Object catch (error) {
      // Unknown is not a promise: the price is shown without a trial.
      debugPrint('Trials not read: ${error.runtimeType}');
      return const {};
    }
  }

  /// Opens the store's payment sheet; the result comes through [purchases].
  /// False when the sheet could not be opened.
  Future<bool> buy(PremiumProduct product, {required String account}) {
    final details = product.details!;
    final param = isGooglePlay
        ? GooglePlayPurchaseParam(
            productDetails: details,
            applicationUserName: account,
          )
        : PurchaseParam(productDetails: details, applicationUserName: account);
    return InAppPurchase.instance.buyNonConsumable(purchaseParam: param);
  }

  /// Sends everything the customer owns to [purchases], or an empty list.
  Future<void> restore() => InAppPurchase.instance.restorePurchases();

  /// What was paid but not [finish]ed when the app last closed. Google Play
  /// sends it to [purchases] instead; the App Store does not reliably repeat it
  /// there.
  Future<List<PurchaseDetails>> unfinished() async {
    if (isGooglePlay) {
      await restore();
      return const [];
    }
    return [
      for (final transaction in await SK2Transaction.unfinishedTransactions())
        SK2PurchaseDetails(
          productID: transaction.productId,
          purchaseID: transaction.id,
          verificationData: PurchaseVerificationData(
            localVerificationData: transaction.jsonRepresentation ?? '',
            serverVerificationData: transaction.receiptData ?? '',
            source: 'app_store',
          ),
          transactionDate: transaction.purchaseDate,
          status: PurchaseStatus.purchased,
          appAccountToken: transaction.appAccountToken,
          sk2Transaction: transaction,
        ),
    ];
  }

  /// The [buy] account of a purchase, if the store kept it.
  String? accountOf(PurchaseDetails purchase) => switch (purchase) {
    SK2PurchaseDetails() => purchase.appAccountToken,
    GooglePlayPurchaseDetails() =>
      purchase.billingClientPurchase.obfuscatedAccountId,
    _ => null,
  };

  /// Whether [finish] was already done. Google Play lists every owned purchase.
  bool finished(PurchaseDetails purchase) =>
      purchase is GooglePlayPurchaseDetails &&
      purchase.billingClientPurchase.isAcknowledged &&
      !_isSemester(purchase);

  /// Only after the server recorded the purchase.
  Future<void> finish(PurchaseDetails purchase) async {
    if (isGooglePlay && _isSemester(purchase)) {
      // Otherwise the same pass cannot be bought again next semester.
      final result = await InAppPurchase.instance
          .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>()
          .consumePurchase(purchase);
      if (result.responseCode != BillingResponse.ok) {
        throw StateError('consume ${result.responseCode}');
      }
      return;
    }
    await InAppPurchase.instance.completePurchase(purchase);
  }

  static bool _isSemester(PurchaseDetails purchase) =>
      purchase.productID.startsWith(SemesterPass.productPrefix);
}
