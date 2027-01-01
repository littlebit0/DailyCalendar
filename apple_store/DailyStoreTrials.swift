import StoreKit
#if os(iOS)
import Flutter
#elseif os(macOS)
import FlutterMacOS
#endif

/// Tells which subscriptions start with a free month this Apple account may
/// still use. The purchase plugin cannot tell it through StoreKit 2.
enum DailyStoreTrials {
  static func register(with messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "daily/store_trials", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "freeMonths", let ids = call.arguments as? [String] else {
          return result(FlutterMethodNotImplemented)
        }
        guard #available(iOS 15.0, macOS 12.0, *) else { return result([String]()) }
        Task { @MainActor in
          do {
            result(try await freeMonths(ids))
          } catch {
            result(FlutterError(code: "store", message: error.localizedDescription, details: nil))
          }
        }
      }
  }

  @available(iOS 15.0, macOS 12.0, *)
  private static func freeMonths(_ ids: [String]) async throws -> [String] {
    var found = [String]()
    for product in try await Product.products(for: ids) {
      guard let subscription = product.subscription,
        let offer = subscription.introductoryOffer,
        offer.paymentMode == .freeTrial,
        offer.period.unit == .month, offer.period.value * offer.periodCount == 1,
        await subscription.isEligibleForIntroOffer
      else { continue }
      found.append(product.id)
    }
    return found
  }
}
