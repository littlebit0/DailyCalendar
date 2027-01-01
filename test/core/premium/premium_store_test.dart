import 'package:daily/core/premium/premium_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

const _monthly = PricingPhaseWrapper(
  billingCycleCount: 0,
  billingPeriod: 'P1M',
  formattedPrice: '₩2,000',
  priceAmountMicros: 2000000000,
  priceCurrencyCode: 'KRW',
  recurrenceMode: RecurrenceMode.infiniteRecurring,
);

PricingPhaseWrapper _first(String period, int micros) => PricingPhaseWrapper(
  billingCycleCount: 1,
  billingPeriod: period,
  formattedPrice: micros == 0 ? '무료' : '₩1,000',
  priceAmountMicros: micros,
  priceCurrencyCode: 'KRW',
  recurrenceMode: RecurrenceMode.finiteRecurring,
);

SubscriptionOfferDetailsWrapper _offer(
  String? id, [
  PricingPhaseWrapper? first,
]) => SubscriptionOfferDetailsWrapper(
  basePlanId: 'monthly',
  offerId: id,
  offerTags: const [],
  offerIdToken: 'token-$id',
  pricingPhases: [?first, _monthly],
);

/// The entries the plugin makes out of what Google Play answers.
List<GooglePlayProductDetails> _subscription(
  List<SubscriptionOfferDetailsWrapper> offers,
) => GooglePlayProductDetails.fromProductDetails(
  ProductDetailsWrapper(
    description: '',
    name: '',
    title: '',
    productId: 'daily_premium_monthly',
    productType: ProductType.subs,
    subscriptionOfferDetails: offers,
  ),
);

GooglePlayPurchaseDetails _purchase(PurchaseStateWrapper state) =>
    GooglePlayPurchaseDetails.fromPurchase(
      PurchaseWrapper(
        orderId: '',
        packageName: '',
        purchaseTime: 0,
        purchaseToken: 'token',
        signature: '',
        products: const ['daily_premium_monthly'],
        isAutoRenewing: true,
        originalJson: '',
        isAcknowledged: false,
        purchaseState: state,
      ),
    ).single..status = PurchaseStatus.restored;

void main() {
  test('an unpaid Google Play purchase is not taken as restored', () {
    PurchaseStatus status(PurchaseStateWrapper state) =>
        PremiumStore.withPlayState(_purchase(state)).status;
    expect(status(PurchaseStateWrapper.pending), PurchaseStatus.pending);
    expect(status(PurchaseStateWrapper.purchased), PurchaseStatus.restored);
  });

  String? token(PremiumProduct? product) =>
      (product?.details as GooglePlayProductDetails?)?.offerToken;

  // Google Play does not promise an order.
  for (final offers in [
    [_offer(null), _offer('trial', _first('P1M', 0))],
    [_offer('trial', _first('P1M', 0)), _offer(null)],
  ]) {
    test('the free month is bought but the later price is shown', () {
      final product = PremiumStore.playProduct(
        _subscription(offers),
        trialAllowed: true,
      );
      expect(product?.freeTrial, isTrue);
      expect(token(product), 'token-trial');
      expect(product?.price, '₩2,000');
    });

    test('an account that had its trial buys the plain plan', () {
      final product = PremiumStore.playProduct(
        _subscription(offers),
        trialAllowed: false,
      );
      expect(product?.freeTrial, isFalse);
      expect(token(product), 'token-null');
    });
  }

  test('without a free month the plain plan is bought', () {
    for (final offers in [
      [_offer(null)],
      [_offer('discount', _first('P1M', 1000000000)), _offer(null)],
      [_offer('week', _first('P1W', 0)), _offer(null)],
    ]) {
      final product = PremiumStore.playProduct(
        _subscription(offers),
        trialAllowed: true,
      );
      expect(product?.freeTrial, isFalse);
      expect(token(product), 'token-null');
      expect(product?.price, '₩2,000');
    }
  });

  test('a semester pass is a one-time product without a trial', () {
    final product = PremiumStore.playProduct(
      GooglePlayProductDetails.fromProductDetails(
        const ProductDetailsWrapper(
          description: '',
          name: '',
          title: '',
          productId: 'daily_semester_4',
          productType: ProductType.inapp,
          oneTimePurchaseOfferDetails: OneTimePurchaseOfferDetailsWrapper(
            formattedPrice: '₩3,000',
            priceAmountMicros: 3000000000,
            priceCurrencyCode: 'KRW',
          ),
        ),
      ),
      trialAllowed: true,
    );
    expect(product?.id, 'daily_semester_4');
    expect(product?.price, '₩3,000');
    expect(product?.freeTrial, isFalse);
    expect(token(product), isNull);
  });

  test('a product the store does not sell is left out', () {
    expect(PremiumStore.playProduct(const [], trialAllowed: true), isNull);
  });
}
