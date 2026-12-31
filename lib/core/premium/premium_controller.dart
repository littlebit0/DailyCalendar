import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:uuid/uuid.dart';

import '../settings/settings_repository.dart';
import 'premium_entitlement.dart';
import 'premium_store.dart';

/// The billing server refused or could not be reached.
class _BillingException implements Exception {
  const _BillingException(this.status);

  /// Null without a usable answer.
  final int? status;
}

/// What the signed-in Google account may use, and its purchases.
///
/// Without a billing server in the build everything is allowed and nothing here
/// runs. The server decides; the last answer is kept per account on this device
/// and counts until it expires.
class PremiumController extends ChangeNotifier {
  PremiumController({
    required SettingsRepository settings,
    required Future<Map<String, String>?> Function() authorizationHeaders,
    Future<void> Function(List<DateTime> starts)? remindOfSemesters,
    String endpoint = configuredEndpoint,
    http.Client? httpClient,
    PremiumStore? store,
    @visibleForTesting DateTime Function()? now,
  }) : _settings = settings,
       _authorizationHeaders = authorizationHeaders,
       _remindOfSemesters = remindOfSemesters,
       _endpoint = endpoint.replaceAll(RegExp(r'/+$'), ''),
       _http = httpClient ?? http.Client(),
       _store = store ?? (PremiumStore.supported ? PremiumStore() : null),
       _now = now ?? DateTime.now;

  /// Empty while billing is off in this build.
  static const configuredEndpoint = String.fromEnvironment(
    'DAILY_BILLING_ENDPOINT',
  );

  static const _timeout = Duration(seconds: 30);
  static const _refreshInterval = Duration(minutes: 10);
  static const _retryInterval = Duration(minutes: 1);
  static const _linkedElsewhere = '다른 Daily 계정에 연결된 구매예요. 그 계정으로 로그인해 주세요.';
  static const _signInAgain = 'Google 로그인 상태를 확인한 뒤 다시 시도해 주세요.';
  static const _semesterUsedKey = 'semesterUsed';

  final SettingsRepository _settings;
  final Future<Map<String, String>?> Function() _authorizationHeaders;
  final Future<void> Function(List<DateTime> starts)? _remindOfSemesters;
  final String _endpoint;
  final http.Client _http;
  final PremiumStore? _store;
  final DateTime Function() _now;

  StreamSubscription<List<PurchaseDetails>>? _purchases;

  /// The restore that is running, and the account that asked for it. Completes
  /// with a message about the found purchases, if any.
  ({String? account, Completer<String?> done})? _restore;

  /// Paid for, but not recorded by the server or not finished in the store.
  final _waiting = <String, PurchaseDetails>{};

  /// Finished in this run. The App Store may hand one over twice at start.
  final _finished = <String>{};

  String? _shownAccount;
  DateTime? _checkedAt;
  Future<void> _tail = Future.value();
  var _disposed = false;

  /// A purchase or restore the user started is running.
  bool get busy => _busy;
  var _busy = false;

  bool get checking => _checking > 0;
  var _checking = 0;

  /// The last check of this account failed.
  bool get checkFailed => _checkFailed;
  var _checkFailed = false;

  /// The last check failed because Google has to be connected again.
  bool get signInNeeded => _checkFailed && _signInNeeded;
  var _signInNeeded = false;

  /// The Korean text about the last purchase or restore.
  String? get message => _message;
  String? _message;

  bool get available => _endpoint.isNotEmpty;

  /// Whether this platform can sell anything.
  bool get canPurchase => _store != null;

  String? get account =>
      _settings.dailyAccount()?.googleAccount?.email.trim().toLowerCase();

  /// The last answer for the signed-in account, or null before the first one.
  PremiumEntitlement? get entitlement {
    final json = _stored(account);
    if (json == null) return null;
    try {
      return PremiumEntitlement.fromJson(json);
    } on Object {
      return null;
    }
  }

  bool allows(PremiumFeature feature) {
    if (!available) return true;
    final current = entitlement;
    // LMS and the wallpaper existed before billing, so not knowing never takes
    // them away.
    return current == null
        ? feature == PremiumFeature.lms || feature == PremiumFeature.wallpaper
        : current.activeFeatures(_now()).contains(feature);
  }

  /// Ads only for an account the server said has to see them. An answer that
  /// ran out may have been renewed, so it shows none either.
  bool get showAds {
    if (!available) return false;
    final current = entitlement;
    return current != null &&
        !current.expired(_now()) &&
        !current.features.contains(PremiumFeature.adFree);
  }

  bool get hasUnverifiedPurchase =>
      _waiting.entries.any((entry) => _isMine(entry.key, entry.value));

  /// Runs at start, on resume, and whenever the settings may hold another
  /// account.
  Future<void> update() async {
    if (_disposed) return;
    if (!available) {
      // A build with billing may have run here before.
      return _settings.saveWallpaperPaidUntil(null);
    }
    final current = account;
    if (_shownAccount != current) {
      _shownAccount = current;
      _checkedAt = null;
      _checkFailed = false;
      _message = null;
      _notify();
      await _applyOnDevice();
    }
    await _listenToStore();
    if (current == null) return;
    final checkedAt = _checkedAt;
    final unsettled =
        _checkFailed ||
        hasUnverifiedPurchase ||
        entitlement?.expired(_now()) == true;
    if (checkedAt != null &&
        _now().difference(checkedAt).abs() <
            (unsettled ? _retryInterval : _refreshInterval)) {
      return;
    }
    // Several callers ask at start; one request answers them all.
    _checkedAt = _now();
    await refresh();
  }

  /// Asks the server, and sends it the purchases it has not recorded.
  Future<void> refresh() async {
    if (!available || account == null) return;
    _checking++;
    _notify();
    try {
      await _serialize(() async {
        final owner = account;
        if (owner == null) return;
        try {
          await _save(owner, await _call('GET', '/v1/entitlement', owner));
          _checkFailed = false;
        } on Object catch (error) {
          _checkFailed = true;
          _signInNeeded = error is _BillingException && error.status == 401;
          debugPrint('Entitlement check failed: ${error.runtimeType}');
        }
        _checkedAt = _now();
        await _sendPurchases();
      });
    } finally {
      _checking--;
      _notify();
    }
  }

  Future<List<PremiumProduct>> products() async {
    final store = _store;
    if (store == null || !await store.available()) return const [];
    final semester = SemesterPass.at(_now());
    return store.products({
      'daily_premium_monthly',
      'daily_premium_yearly',
      ?semester?.productId,
    }, trialAllowed: entitlement?.trialAvailable ?? false);
  }

  Future<void> buy(PremiumProduct product) async {
    final owner = account;
    final store = _store;
    if (store == null || owner == null || _busy || hasUnverifiedPurchase) {
      return;
    }
    _begin();
    if (product.id.startsWith(SemesterPass.productPrefix) &&
        product.id != SemesterPass.at(_now())?.productId) {
      return _end('판매 기간이 바뀌었어요. 화면을 다시 열어 주세요.');
    }
    try {
      if (!await store.buy(product, account: _storeAccount(owner))) {
        _end('결제를 시작하지 못했어요. 잠시 후 다시 시도해 주세요.');
      }
      // The purchase stream ends it.
    } on PlatformException catch (error) {
      if (error.code == 'storekit_duplicate_product_object') {
        // Paid earlier and not finished: send that one instead.
        await _restoreFrom(store);
        return;
      }
      _end('결제를 시작하지 못했어요. 잠시 후 다시 시도해 주세요.');
    } on Object {
      _end('결제를 시작하지 못했어요. 잠시 후 다시 시도해 주세요.');
    }
  }

  Future<void> restore() async {
    final store = _store;
    if (store == null || account == null || _busy) return;
    _begin();
    await _restoreFrom(store, askedBy: account);
  }

  Future<void> _restoreFrom(PremiumStore store, {String? askedBy}) async {
    final String? found;
    try {
      final done = Completer<String?>();
      _restore = (account: askedBy, done: done);
      await store.restore();
      found = await done.future.timeout(const Duration(seconds: 15));
    } on Object {
      return _end('구매를 복원하지 못했어요. 잠시 후 다시 시도해 주세요.');
    } finally {
      _restore = null;
    }
    // A problem found while sending the purchases is told instead.
    _message = found;
    await refresh();
    _end(
      _message ??
          (signInNeeded
              ? _signInAgain
              : _checkFailed
              ? '이용권을 확인하지 못했어요. 네트워크를 확인한 뒤 다시 시도해 주세요.'
              : entitlement?.plan == null
              ? _waiting.isEmpty
                    ? '복원할 구매가 없어요.'
                    : _linkedElsewhere
              : '구매를 확인했어요.'),
    );
  }

  /// Sends a paid purchase again after the server could not be reached.
  Future<void> retryPurchase() async {
    if (_busy) return;
    _begin();
    await refresh();
    _end(_message);
  }

  /// Deletes what the server keeps about the account of [headers].
  Future<void> deleteFromServer(Map<String, String> headers) async {
    if (!available) return;
    await _send('DELETE', '/v1/entitlement', headers);
  }

  Future<void> _listenToStore() async {
    final store = _store;
    if (store == null || _purchases != null) return;
    try {
      if (!await store.available() || _disposed || _purchases != null) return;
      _purchases = store.purchases.listen(
        _onPurchases,
        onError: (Object error) =>
            debugPrint('Purchase stream failed: ${error.runtimeType}'),
      );
      await _onPurchases(await store.unfinished());
    } on Object catch (error) {
      debugPrint('Store not available: ${error.runtimeType}');
    }
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    // A payment may be approved while the restored ones are awaited.
    final restore =
        purchases.any((purchase) => purchase.status == PurchaseStatus.purchased)
        ? null
        : _restore;
    final asked = _busy && _restore == null;
    String? found;
    final claims = _claims;
    final paid = <(String, PurchaseDetails)>[];
    for (final purchase in purchases) {
      final key = '${purchase.productID}/${purchase.purchaseID}';
      switch (purchase.status) {
        case PurchaseStatus.pending:
          if (!_isMine(key, purchase)) continue;
          const message = '결제 승인을 기다리고 있어요. 승인되면 자동으로 적용돼요.';
          restore == null ? _end(message) : found = message;
        case PurchaseStatus.canceled:
          _end(null);
        case PurchaseStatus.error:
          _end('결제를 마치지 못했어요. 결제됐다면 구매 복원을 눌러 주세요.');
        case PurchaseStatus.purchased || PurchaseStatus.restored:
          if (purchase.productID.isEmpty) continue;
          // Everything is sent when the user asked for it.
          if (restore == null &&
              (_store!.finished(purchase) || _finished.contains(key))) {
            continue;
          }
          _waiting[key] = purchase;
          if (restore?.account case final asker?) {
            claims[key] = _storeAccount(asker);
          } else if (account case final owner?
              when _store!.accountOf(purchase) == null) {
            claims.putIfAbsent(key, () => _storeAccount(owner));
          }
          paid.add((key, purchase));
      }
    }
    await _saveClaims(claims);
    if (restore != null) {
      // [_restoreFrom] goes on from here.
      if (!restore.done.isCompleted) restore.done.complete(found);
      return;
    }
    if (!paid.any((entry) => _isMine(entry.$1, entry.$2))) return _notify();
    await _serialize(_sendPurchases);
    if (asked && _busy) {
      _end(hasUnverifiedPurchase || _message != null ? _message : '구매를 확인했어요.');
    }
  }

  /// Purchases made for another Daily account wait until it signs in, unless
  /// the user restored them here; the server then refuses a linked one.
  bool _isMine(String key, PurchaseDetails purchase) {
    final owner = account;
    if (owner == null) return false;
    final mine = _storeAccount(owner);
    final claim = _claims[key];
    final boughtFor = _store?.accountOf(purchase);
    return claim == mine ||
        (boughtFor == null ? claim == null : boughtFor.toLowerCase() == mine);
  }

  /// The [_storeAccount] that may link a purchase besides the one the store kept
  /// for it: who restored it, or who was signed in when one without an account
  /// first came. Kept on this device until the purchase is finished.
  Map<String, String> get _claims {
    try {
      return Map<String, String>.from(
        jsonDecode(_settings.premiumClaims ?? '{}') as Map,
      );
    } on Object {
      return {};
    }
  }

  Future<void> _saveClaims(Map<String, String> claims) async {
    final value = claims.isEmpty ? null : jsonEncode(claims);
    if (value == _settings.premiumClaims) return;
    try {
      await _settings.savePremiumClaims(value);
    } on Object catch (error) {
      debugPrint('Purchase claims not saved: ${error.runtimeType}');
    }
  }

  /// A purchase is finished only after the server recorded it, so one that is
  /// cut off comes back from the store at the next start.
  Future<void> _sendPurchases() async {
    for (final MapEntry(:key, value: purchase) in _waiting.entries.toList()) {
      final owner = account;
      if (owner == null || !_isMine(key, purchase)) continue;
      try {
        final receipt = purchase.verificationData.serverVerificationData;
        await _save(
          owner,
          await _call('POST', '/v1/purchases', owner, {
            'platform': PremiumStore.isGooglePlay ? 'google' : 'apple',
            'productId': purchase.productID,
            PremiumStore.isGooglePlay ? 'purchaseToken' : 'signedTransaction':
                receipt,
          }),
        );
        _checkedAt = _now();
        _checkFailed = false;
      } on _BillingException catch (error) {
        switch (error.status) {
          case 409:
            // Recorded already, for the other account.
            _message = _linkedElsewhere;
          case 400:
            // Not finished: the store sends it again at the next start.
            _waiting.remove(key);
            _message = '구매를 확인하지 못했어요. 앱을 다시 켜도 그대로면 버그 제보로 알려 주세요.';
            continue;
          case 401:
            _message = _signInAgain;
            continue;
          default:
            _message = '결제는 됐지만 아직 확인하지 못했어요. 다시 결제하지 말고 ‘결제 다시 확인’을 눌러 주세요.';
            continue;
        }
      } on Object {
        _message = '결제는 됐지만 아직 확인하지 못했어요. 다시 결제하지 말고 ‘결제 다시 확인’을 눌러 주세요.';
        continue;
      }
      _waiting.remove(key);
      try {
        await _store!.finish(purchase);
        _finished.add(key);
        await _saveClaims(_claims..remove(key));
      } on Object catch (error) {
        // Recorded; the store repeats it at the next start.
        debugPrint('Purchase not finished: ${error.runtimeType}');
      }
    }
  }

  /// The answer for [owner]; throws when another account signed in meanwhile.
  Future<Map<String, Object?>> _call(
    String method,
    String path,
    String owner, [
    Map<String, Object?>? body,
  ]) async {
    final headers = await _authorizationHeaders();
    if (account != owner) throw const _BillingException(null);
    if (headers == null) throw const _BillingException(401);
    final response = await _send(method, path, headers, body);
    if (account != owner) throw const _BillingException(null);
    final json = Map<String, Object?>.from(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map,
    );
    // Never replace a good answer by one that cannot be read.
    PremiumEntitlement.fromJson(json);
    return json;
  }

  Future<http.Response> _send(
    String method,
    String path,
    Map<String, String> headers, [
    Map<String, Object?>? body,
  ]) async {
    final authorization = headers['Authorization'] ?? headers['authorization'];
    if (authorization == null) throw const _BillingException(401);
    final request = http.Request(method, Uri.parse('$_endpoint$path'))
      ..headers['Authorization'] = authorization;
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await _http
        .send(request)
        .then(http.Response.fromStream)
        .timeout(_timeout);
    if (response.statusCode < 200 || response.statusCode > 299) {
      throw _BillingException(response.statusCode);
    }
    return response;
  }

  Map<String, Object?> _accounts() {
    try {
      return Map<String, Object?>.from(
        jsonDecode(_settings.premiumState ?? '{}') as Map,
      );
    } on Object {
      return {};
    }
  }

  Map<String, Object?>? _stored(String? owner) =>
      switch (owner == null ? null : _accounts()[owner]) {
        final Map<Object?, Object?> json => Map<String, Object?>.from(json),
        _ => null,
      };

  Future<void> _save(String owner, Map<String, Object?> json) async {
    if (_disposed) return;
    final usedSemester =
        json['plan'] == 'semester' || _stored(owner)?[_semesterUsedKey] == true;
    await _settings.savePremiumState(
      jsonEncode({
        ..._accounts(),
        owner: {...json, if (usedSemester) _semesterUsedKey: true},
      }),
    );
    await _applyOnDevice();
    _notify();
  }

  /// Passes the current state to what runs without this class: the iOS
  /// wallpaper shortcut and the semester notifications.
  Future<void> _applyOnDevice() async {
    final current = entitlement;
    final now = _now();
    final wallpaperForLife =
        current == null ||
        (current.founding &&
            current.features.contains(PremiumFeature.wallpaper));
    await _settings.saveWallpaperPaidUntil(
      wallpaperForLife
          ? null
          : allows(PremiumFeature.wallpaper)
          ? current.expiresAt
          : DateTime.fromMillisecondsSinceEpoch(0),
    );
    try {
      await _remindOfSemesters?.call([
        if (_stored(account)?[_semesterUsedKey] == true &&
            current?.renews == false)
          for (final start in SemesterPass.nextStarts(now))
            if (current?.expiresAt?.isAfter(start) != true) start,
      ]);
    } on Object catch (error) {
      // Scheduled again at the next start.
      debugPrint('Semester reminder failed: ${error.runtimeType}');
    }
  }

  static String _storeAccount(String owner) =>
      const Uuid().v5(Namespace.url.value, 'daily-account:$owner');

  Future<void> _serialize(Future<void> Function() action) {
    final operation = _tail.then((_) => action());
    _tail = operation.catchError((Object _) {});
    return operation;
  }

  void _begin() {
    _busy = true;
    _message = null;
    _notify();
  }

  void _end(String? message) {
    _busy = false;
    _message = message;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_purchases?.cancel());
    _http.close();
    super.dispose();
  }
}
