import 'dart:convert';

import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/premium/premium_controller.dart';
import 'package:daily/core/premium/premium_entitlement.dart';
import 'package:daily/core/premium/premium_store.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_premium.dart';

const _monthly = PremiumProduct(id: 'daily_premium_monthly', price: '₩2,900');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences preferences;
  late SettingsRepository settings;
  late FakeBilling billing;
  late FakeStore store;
  late List<List<DateTime>> reminders;
  late DateTime now;
  late bool signedOut;
  final messages = <String>{};

  PremiumController create({String endpoint = 'https://billing.test/'}) {
    final controller = PremiumController(
      settings: settings,
      authorizationHeaders: () async => signedOut
          ? null
          : {
              'Authorization':
                  'Bearer ${settings.dailyAccount()?.googleAccount?.email}',
            },
      remindOfSemesters: (starts) async => reminders.add(starts),
      endpoint: endpoint,
      httpClient: billing.client,
      store: store,
      now: () => now,
    );
    controller.addListener(() {
      if (controller.message case final message?) messages.add(message);
    });
    return controller;
  }

  Future<void> signIn(String email) =>
      settings.saveGoogleAccount(GoogleAccount(email: email));

  Future<void> settle() => pumpEventQueue();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    for (final locale in const [Locale('en'), Locale('ja'), Locale('zh')]) {
      for (final message in messages) {
        expect(
          AppLocalizations(locale).text(message),
          isNot(message),
          reason: '$locale',
        );
      }
    }
    messages.clear();
  });

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    settings = SettingsRepository(preferences: preferences);
    billing = FakeBilling();
    store = FakeStore();
    reminders = [];
    signedOut = false;
    now = DateTime.utc(2027, 4, 10);
    await signIn('a@example.com');
  });

  int? wallpaperLimit() => preferences.getInt('wallpaperPaidUntil');

  test('without an endpoint everything is open and nothing is asked', () async {
    final controller = create(endpoint: '');
    await controller.update();
    await controller.refresh();
    expect(controller.available, isFalse);
    expect(PremiumFeature.values.every(controller.allows), isTrue);
    expect(controller.showAds, isFalse);
    expect(billing.requests, isEmpty);
    expect(store.stream.hasListener, isFalse);
    expect(reminders, isEmpty);
    expect(wallpaperLimit(), isNull);
  });

  test('before the first answer the existing features stay open', () async {
    billing.offline = true;
    final controller = create();
    await controller.update();
    expect(controller.checkFailed, isTrue);
    expect(PremiumFeature.values.where(controller.allows), [
      PremiumFeature.lms,
      PremiumFeature.wallpaper,
    ]);
    expect(controller.showAds, isFalse);
    expect(wallpaperLimit(), isNull);
  });

  test('a free account is locked and may see ads', () async {
    final controller = create();
    await controller.update();
    expect(PremiumFeature.values.where(controller.allows), isEmpty);
    expect(controller.showAds, isTrue);
    expect(wallpaperLimit(), 0);
  });

  test('offline the last answer counts until it expires', () async {
    billing.answers['Bearer a@example.com'] = entitlementJson(
      plan: 'monthly',
      expiresAt: '2027-05-01T00:00:00Z',
    );
    await create().update();
    billing.offline = true;
    final controller = create();
    await controller.update();
    expect(PremiumFeature.values.every(controller.allows), isTrue);
    expect(wallpaperLimit(), DateTime.utc(2027, 5).millisecondsSinceEpoch);
    now = DateTime.utc(2027, 5);
    expect(PremiumFeature.values.where(controller.allows), isEmpty);
    // It may have been renewed.
    expect(controller.showAds, isFalse);
  });

  test('an answer that cannot be read does not replace a good one', () async {
    billing.answers['Bearer a@example.com'] = entitlementJson(founding: true);
    final controller = create();
    await controller.update();
    billing.answers['Bearer a@example.com'] = {'error': 'x'};
    await controller.refresh();
    expect(controller.checkFailed, isTrue);
    expect(controller.allows(PremiumFeature.lms), isTrue);
  });

  test('a founding user keeps LMS and the wallpaper and sees no ads', () async {
    billing.answers['Bearer a@example.com'] = entitlementJson(founding: true);
    final controller = create();
    await controller.update();
    expect(PremiumFeature.values.where(controller.allows).toSet(), {
      PremiumFeature.lms,
      PremiumFeature.wallpaper,
      PremiumFeature.adFree,
    });
    expect(controller.showAds, isFalse);
    expect(wallpaperLimit(), isNull);
  });

  test('another account never uses the answer of the first', () async {
    billing.answers['Bearer a@example.com'] = entitlementJson(
      plan: 'yearly',
      expiresAt: '2028-01-01T00:00:00Z',
    );
    final controller = create();
    await controller.update();
    billing.offline = true;
    await signIn('b@example.com');
    await controller.update();
    expect(controller.entitlement, isNull);
    expect(controller.allows(PremiumFeature.digest), isFalse);
    await signIn('a@example.com');
    await controller.update();
    expect(controller.allows(PremiumFeature.digest), isTrue);
  });

  test('refreshes are paced, faster after a failure', () async {
    final controller = create();
    await controller.update();
    await controller.update();
    expect(billing.requests, hasLength(1));
    now = now.add(const Duration(minutes: 10));
    billing.status = 502;
    await controller.update();
    now = now.add(const Duration(minutes: 1));
    await controller.update();
    expect(billing.requests, hasLength(3));
  });

  test('a purchase is finished only after the server recorded it', () async {
    final controller = create();
    await controller.update();
    await controller.buy(_monthly);
    expect(controller.busy, isTrue);
    final (_, account) = store.bought.single;
    billing.purchaseStatus = 502;
    store.stream.add([store.purchase('1', account: account)]);
    await settle();
    expect(controller.busy, isFalse);
    expect(controller.hasUnverifiedPurchase, isTrue);
    expect(store.finishedIds, isEmpty);
    // It must not be paid twice.
    await controller.buy(_monthly);
    expect(store.bought, hasLength(1));

    billing.purchaseStatus = 200;
    await controller.retryPurchase();
    expect(jsonDecode(billing.requests.last.body), {
      'platform': 'apple',
      'productId': 'daily_premium_monthly',
      'signedTransaction': 'receipt-1',
    });
    expect(store.finishedIds, ['1']);
    expect(controller.hasUnverifiedPurchase, isFalse);
    expect(controller.allows(PremiumFeature.digest), isTrue);
  });

  test(
    'a purchase cut off by closing the app is sent at the next start',
    () async {
      var controller = create();
      await controller.update();
      await controller.buy(_monthly);
      final account = store.bought.single.$2;
      controller.dispose();

      billing = FakeBilling();
      store.unfinishedPurchases = [store.purchase('1', account: account)];
      controller = create();
      await controller.update();
      // The store may also repeat it by itself.
      store.stream.add(store.unfinishedPurchases);
      await settle();
      expect(billing.log.where((r) => r == 'POST /v1/purchases'), hasLength(1));
      expect(store.finishedIds, ['1']);
      expect(controller.entitlement?.plan, 'monthly');
    },
  );

  test('Google Play purchases are looked up at start', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    store.owned = [store.purchase('1', product: 'daily_semester_3')];
    await create().update();
    await settle();
    final sent = billing.requests.singleWhere((r) => r.method == 'POST');
    expect(jsonDecode(sent.body), {
      'platform': 'google',
      'productId': 'daily_semester_3',
      'purchaseToken': 'receipt-1',
    });
    expect(store.finishedIds, ['1']);
  });

  test('a purchase of another account waits until it signs in', () async {
    final controller = create();
    await controller.update();
    await controller.buy(_monthly);
    final account = store.bought.single.$2;
    await signIn('b@example.com');
    await controller.update();
    store.stream.add([store.purchase('1', account: account)]);
    await settle();
    expect(billing.log, isNot(contains('POST /v1/purchases')));
    expect(store.finishedIds, isEmpty);
    await signIn('a@example.com');
    await controller.update();
    expect(store.finishedIds, ['1']);
    expect(controller.entitlement?.plan, 'monthly');
  });

  test('a purchase linked to another account is told and finished', () async {
    final controller = create();
    await controller.update();
    billing.purchaseStatus = 409;
    store.owned = [store.purchase('1')];
    await controller.restore();
    expect(controller.message, contains('다른 Daily 계정'));
    expect(controller.entitlement?.plan, isNull);
    expect(store.finishedIds, ['1']);
  });

  /// The store account of [email], as the store keeps it with a purchase.
  Future<String> storeAccount(
    PremiumController controller,
    String email,
  ) async {
    await signIn(email);
    await controller.update();
    await controller.buy(_monthly);
    store.stream.add([store.purchase('x', status: PurchaseStatus.canceled)]);
    return store.bought.last.$2;
  }

  List<String?> senders() => [
    for (final request in billing.requests)
      if (request.method == 'POST') request.headers['Authorization'],
  ];

  test(
    'a restore does not claim a later purchase of another account',
    () async {
      final controller = create();
      await controller.update();
      await controller.restore();
      final forB = await storeAccount(controller, 'b@example.com');
      await signIn('a@example.com');
      await controller.update();
      // Approved only now.
      store.stream.add([store.purchase('1', account: forB)]);
      await settle();
      await controller.refresh();
      expect(senders(), isEmpty);
      expect(controller.hasUnverifiedPurchase, isFalse);
      await signIn('b@example.com');
      await controller.update();
      expect(senders(), ['Bearer b@example.com']);
      expect(store.finishedIds, ['1']);
    },
  );

  test('a purchase approved during a restore is not restored', () async {
    final controller = create();
    final forB = await storeAccount(controller, 'b@example.com');
    await signIn('a@example.com');
    await controller.update();
    store
      ..owned = [store.purchase('2')]
      ..duringRestore = () =>
          store.stream.add([store.purchase('1', account: forB)]);
    await controller.restore();
    expect(store.finishedIds, ['2']);
    expect(controller.message, '구매를 확인했어요.');
    expect(controller.busy, isFalse);
  });

  test('a restored purchase stays claimed until it is recorded', () async {
    final controller = create();
    final forB = await storeAccount(controller, 'b@example.com');
    await signIn('a@example.com');
    await controller.update();
    store.owned = [store.purchase('1', account: forB)];
    billing.purchaseStatus = 502;
    await controller.restore();
    expect(controller.hasUnverifiedPurchase, isTrue);
    // The store may repeat it meanwhile.
    store.stream.add([store.purchase('1', account: forB)]);
    await settle();
    billing.purchaseStatus = 200;
    await controller.retryPurchase();
    expect(senders().toSet(), {'Bearer a@example.com'});
    expect(store.finishedIds, ['1']);
  });

  test('a purchase without an account is not sent for the next one', () async {
    final controller = create();
    await controller.update();
    billing.purchaseStatus = 502;
    store.stream.add([store.purchase('1')]);
    await settle();
    billing.purchaseStatus = 200;
    await signIn('b@example.com');
    await controller.update();
    expect(senders(), ['Bearer a@example.com']);
    await signIn('a@example.com');
    await controller.update();
    expect(store.finishedIds, ['1']);
  });

  test('the first account of a purchase is known after a restart', () async {
    var controller = create();
    await controller.update();
    billing.purchaseStatus = 502;
    store.stream.add([store.purchase('1')]);
    await settle();
    controller.dispose();

    // Logged out, and another account signed in.
    await settings.resetAll();
    billing = FakeBilling();
    await signIn('b@example.com');
    store.unfinishedPurchases = [store.purchase('1')];
    controller = create();
    await controller.update();
    expect(senders(), isEmpty);
    expect(controller.hasUnverifiedPurchase, isFalse);
    expect(preferences.getString('premiumClaims.v1'), isNot(contains('@')));
    await signIn('a@example.com');
    await controller.update();
    expect(senders(), ['Bearer a@example.com']);
    expect(store.finishedIds, ['1']);
    expect(preferences.getString('premiumClaims.v1'), isNull);
  });

  test('a restored purchase is still allowed after a restart', () async {
    var controller = create();
    final forB = await storeAccount(controller, 'b@example.com');
    await signIn('a@example.com');
    await controller.update();
    store.owned = [store.purchase('1', account: forB)];
    billing.purchaseStatus = 502;
    await controller.restore();
    controller.dispose();

    billing = FakeBilling();
    store.unfinishedPurchases = [store.purchase('1', account: forB)];
    await signIn('c@example.com');
    controller = create();
    await controller.update();
    expect(senders(), isEmpty);
    await signIn('a@example.com');
    await controller.update();
    expect(senders(), ['Bearer a@example.com']);
    expect(store.finishedIds, ['1']);
    expect(preferences.getString('premiumClaims.v1'), isNull);
  });

  test('a purchase the store could not finish keeps its account', () async {
    final controller = create();
    await controller.update();
    store.finishError = StateError('x');
    store.stream.add([store.purchase('1')]);
    await settle();
    expect(senders(), ['Bearer a@example.com']);
    expect(preferences.getString('premiumClaims.v1'), isNotNull);
  });

  test('an expired Google login is told apart from the network', () async {
    final controller = create();
    signedOut = true;
    await controller.update();
    expect(billing.requests, isEmpty);
    expect(controller.checkFailed, isTrue);
    expect(controller.signInNeeded, isTrue);
    await controller.restore();
    expect(controller.message, contains('로그인 상태'));
    signedOut = false;
    billing.offline = true;
    await controller.refresh();
    expect(controller.checkFailed, isTrue);
    expect(controller.signInNeeded, isFalse);
    billing
      ..offline = false
      ..status = 401;
    await controller.refresh();
    expect(controller.signInNeeded, isTrue);
    billing.status = 200;
    await controller.refresh();
    expect(controller.signInNeeded, isFalse);
  });

  test('a payment waiting for approval is not sent', () async {
    final controller = create();
    final forB = await storeAccount(controller, 'b@example.com');
    store.owned = [
      store.purchase('1', account: forB, status: PurchaseStatus.pending),
    ];
    await controller.restore();
    expect(controller.message, contains('승인을 기다리고'));
    await signIn('a@example.com');
    await controller.update();
    await controller.restore();
    expect(controller.message, '복원할 구매가 없어요.');
    expect(senders(), isEmpty);
  });

  test('a refused purchase stays unfinished in the store', () async {
    final controller = create();
    await controller.update();
    billing.purchaseStatus = 400;
    store.stream.add([store.purchase('1')]);
    await settle();
    expect(controller.message, contains('버그 제보'));
    expect(store.finishedIds, isEmpty);
    billing.purchaseStatus = 401;
    store.stream.add([store.purchase('2')]);
    await settle();
    expect(controller.message, contains('로그인 상태'));
    expect(controller.hasUnverifiedPurchase, isTrue);
  });

  test('restoring says what it found', () async {
    final controller = create();
    await controller.update();
    await controller.restore();
    expect(controller.message, '복원할 구매가 없어요.');
    store.owned = [store.purchase('1', status: PurchaseStatus.restored)];
    await controller.restore();
    expect(controller.message, '구매를 확인했어요.');
    expect(controller.busy, isFalse);
  });

  test('every way a payment ends frees the button', () async {
    final controller = create();
    await controller.update();
    for (final status in [
      PurchaseStatus.canceled,
      PurchaseStatus.error,
      PurchaseStatus.pending,
    ]) {
      await controller.buy(_monthly);
      expect(controller.busy, isTrue);
      store.stream.add([store.purchase('1', status: status)]);
      await settle();
      expect(controller.busy, isFalse, reason: '$status');
    }
    store.buyError = PlatformException(code: 'x');
    await controller.buy(_monthly);
    expect(controller.busy, isFalse);
    // An unfinished purchase of the same product is sent instead.
    store
      ..buyError = PlatformException(code: 'storekit_duplicate_product_object')
      ..owned = [store.purchase('2')];
    await controller.buy(_monthly);
    expect(controller.message, '구매를 확인했어요.');
    expect(store.finishedIds, ['2']);
  });

  test('a semester pass is not sold after its period changed', () async {
    final controller = create();
    await controller.update();
    final pass = (await controller.products()).last;
    expect(pass.id, 'daily_semester_3');
    expect(store.trialAllowed, isTrue);
    now = DateTime.utc(2027, 5, 10);
    await controller.buy(pass);
    expect(store.bought, isEmpty);
    expect(controller.message, contains('판매 기간'));
    now = DateTime.utc(2027, 7, 10);
    expect(
      (await controller.products()).map((product) => product.id),
      isNot(contains(startsWith('daily_semester_'))),
    );
  });

  test('only a past semester pass user is reminded', () async {
    final controller = create();
    await controller.update();
    expect(reminders.expand((starts) => starts), isEmpty);
    billing.answers['Bearer a@example.com'] = entitlementJson(
      plan: 'semester',
      expiresAt: '2027-06-30T15:00:00Z',
    );
    await controller.refresh();
    final starts = [DateTime.utc(2027, 9, 1, 1), DateTime.utc(2028, 3, 2, 1)];
    expect(reminders.last, starts);
    // The server no longer says so after it ended.
    now = DateTime.utc(2027, 7, 10);
    billing.answers['Bearer a@example.com'] = entitlementJson();
    await controller.refresh();
    expect(reminders.last, starts);
    billing.answers['Bearer a@example.com'] = entitlementJson(
      plan: 'yearly',
      expiresAt: '2028-07-01T00:00:00Z',
    );
    await controller.refresh();
    expect(reminders.last, isEmpty);
    await signIn('b@example.com');
    await controller.update();
    expect(reminders.last, isEmpty);
  });

  test('the withdrawal deletes with the given headers', () async {
    await create().deleteFromServer({'Authorization': 'Bearer old'});
    expect(billing.log, ['DELETE /v1/entitlement']);
    expect(billing.requests.single.headers['Authorization'], 'Bearer old');
    await create(endpoint: '').deleteFromServer({});
    expect(billing.requests, hasLength(1));
  });
}
