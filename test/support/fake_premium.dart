import 'dart:async';
import 'dart:convert';

import 'package:daily/core/premium/premium_entitlement.dart';
import 'package:daily/core/premium/premium_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

Map<String, Object?> entitlementJson({
  String? plan,
  String? expiresAt,
  bool founding = false,
  bool trialAvailable = false,
  List<String>? features,
}) => {
  'plan': plan,
  'trial': false,
  'expiresAt': expiresAt,
  'founding': founding,
  'features':
      features ??
      [
        if (plan != null)
          for (final feature in PremiumFeature.values) feature.name
        else if (founding)
          for (final feature in PremiumEntitlement.foundingFeatures)
            feature.name,
      ],
  'trialAvailable': trialAvailable,
};

/// The billing server: one answer per bearer token.
class FakeBilling {
  final requests = <http.Request>[];
  final answers = <String, Map<String, Object?>>{};

  /// The status of the next purchases; 200 records [purchased].
  var purchaseStatus = 200;
  var status = 200;
  var offline = false;
  Map<String, Object?> purchased = entitlementJson(
    plan: 'monthly',
    expiresAt: '2027-05-01T00:00:00Z',
  );

  List<String> get log => [
    for (final request in requests) '${request.method} ${request.url.path}',
  ];

  late final http.Client client = MockClient((request) async {
    if (offline) throw http.ClientException('offline');
    requests.add(request);
    final token = request.headers['Authorization']!;
    var code = status;
    if (request.method == 'POST') {
      code = purchaseStatus;
      if (code == 200) answers[token] = purchased;
    }
    return http.Response(
      jsonEncode(answers[token] ?? entitlementJson(trialAvailable: true)),
      code,
    );
  });
}

class FakeStore implements PremiumStore {
  final stream = StreamController<List<PurchaseDetails>>.broadcast(sync: true);
  final accounts = <PurchaseDetails, String?>{};
  final bought = <(String, String)>[];
  final finishedIds = <String?>[];
  var owned = <PurchaseDetails>[];
  var trial = true;
  bool? trialAllowed;
  Object? buyError;
  Object? finishError;

  PurchaseDetails purchase(
    String id, {
    String product = 'daily_premium_monthly',
    String? account,
    PurchaseStatus status = PurchaseStatus.purchased,
  }) {
    final details = PurchaseDetails(
      purchaseID: id,
      productID: product,
      verificationData: PurchaseVerificationData(
        localVerificationData: '',
        serverVerificationData: 'receipt-$id',
        source: 'test',
      ),
      transactionDate: null,
      status: status,
    );
    accounts[details] = account;
    return details;
  }

  @override
  Future<bool> available() async => true;

  @override
  Stream<List<PurchaseDetails>> get purchases => stream.stream;

  @override
  Future<List<PremiumProduct>> products(
    Set<String> ids, {
    required bool trialAllowed,
  }) async {
    this.trialAllowed = trialAllowed;
    return [
      for (final id in ids)
        PremiumProduct(
          id: id,
          price: '₩${id.hashCode % 90 + 10},000',
          freeTrial:
              trial &&
              trialAllowed &&
              !id.startsWith(SemesterPass.productPrefix),
        ),
    ];
  }

  @override
  Future<bool> buy(PremiumProduct product, {required String account}) async {
    if (buyError case final error?) throw error;
    bought.add((product.id, account));
    return true;
  }

  /// Runs between the request and its answer.
  void Function()? duringRestore;

  /// Like the plugins, which mark what they look up as restored.
  @override
  Future<void> restore() async {
    duringRestore?.call();
    stream.add([
      for (final details in owned)
        details.status == PurchaseStatus.pending
            ? details
            : (details..status = PurchaseStatus.restored),
    ]);
  }

  /// The App Store hands these over at start; Google Play sends [owned].
  var unfinishedPurchases = <PurchaseDetails>[];

  @override
  Future<List<PurchaseDetails>> unfinished() async {
    if (!PremiumStore.isGooglePlay) return unfinishedPurchases;
    await restore();
    return const [];
  }

  @override
  String? accountOf(PurchaseDetails purchase) => accounts[purchase];

  @override
  bool finished(PurchaseDetails purchase) =>
      finishedIds.contains(purchase.purchaseID);

  @override
  Future<void> finish(PurchaseDetails purchase) async {
    if (finishError case final error?) throw error;
    finishedIds.add(purchase.purchaseID);
  }
}
