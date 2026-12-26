import WebKit
#if os(iOS)
import Flutter
import UIKit
#elseif os(macOS)
import Cocoa
import FlutterMacOS
#endif

// BEGIN LMS COOKIE BIND REGISTRY
// A bind answered after Daily gave up on it (a newer bind or a clear came
// first) must not replace the current store.
struct DailyLmsBindRegistry<Store> {
  private var generation = 0
  private var stores: [String: Store] = [:]
  mutating func begin() -> Int {
    generation += 1
    return generation
  }
  /// Registers the store only for the latest bind.
  mutating func finish(_ bind: Int, store: Store, host: String) -> Bool {
    guard bind == generation else { return false }
    stores[host] = store
    return true
  }
  mutating func supersedeBinds() { generation += 1 }
  func store(host: String) -> Store? { stores[host] }
  mutating func remove(host: String) { stores.removeValue(forKey: host) }
}
// END LMS COOKIE BIND REGISTRY

// The school browser uses a nonpersistent WKWebsiteDataStore. This channel is
// callable only by Daily, never exposed as a JavaScript message handler.
final class DailyLmsCookieStore {
  private static var registry = DailyLmsBindRegistry<WKWebsiteDataStore>()
  // BEGIN LMS COOKIE READ POLICY
  private static let hosts: Set<String> = [
    "ecampus.smu.ac.kr", "sel.jnu.ac.kr", "ecampus.changwon.ac.kr", "lms.jnue.kr",
    "lms.kyonggi.ac.kr", "lms.mokpo.ac.kr", "cyber.gachon.ac.kr",
  ]
  private static func sessionName(_ name: String) -> Bool {
    name == "MoodleSession" || name.hasPrefix("MoodleSession_")
  }
  static func permitsSessionCookie(_ cookie: HTTPCookie, host: String) -> Bool {
    // Issuance flags are not authentication evidence: the official school can
    // omit Secure/HttpOnly on a valid session. Only read the bound private store.
    hosts.contains(host) && sessionName(cookie.name) &&
      cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")) == host
  }
  // END LMS COOKIE READ POLICY
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "daily/lms_cookie_store", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard let args = call.arguments as? [String: Any],
            let host = args["host"] as? String, hosts.contains(host) else {
        result(FlutterError(code: "invalid_school", message: nil, details: nil)); return
      }
      if call.method == "canStartHeadless" {
        #if os(macOS)
        // flutter_inappwebview 1.1.2 attaches a new headless wrapper to this
        // exact parent. Its registry is internal, so an unattached view cannot
        // be safely found by a public API. Defer without activating a window.
        result(NSApplication.shared.mainWindow?.contentView != nil)
        #else
        // Match the attachment parent used by flutter_inappwebview 1.1.2.
        // Keep the check scene-aware, but require the plugin's actual keyWindow
        // to exist instead of silently creating an unreachable private store.
        let windows = UIApplication.shared.connectedScenes
          .compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        result(UIApplication.shared.keyWindow.map { key in
          windows.contains { $0 === key }
        } ?? false)
        #endif
        return
      }
      if call.method == "bind" {
        guard let marker = args["marker"] as? String, marker.count >= 32,
              marker.count <= 160 else {
          result(FlutterError(code: "invalid_marker", message: nil, details: nil)); return
        }
        let candidates = schoolViews(host: host)
        guard !candidates.isEmpty else {
          result(FlutterError(code: "school_view_missing", message: nil, details: nil)); return
        }
        let bind = registry.begin()
        let group = DispatchGroup()
        var matches: [WKWebsiteDataStore] = []
        var scriptFailures = 0
        for view in candidates {
          group.enter()
          view.evaluateJavaScript("window.name") { name, error in
            if error != nil { scriptFailures += 1 }
            if error == nil, name as? String == marker,
               view.url?.host == host, !view.configuration.websiteDataStore.isPersistent {
              matches.append(view.configuration.websiteDataStore)
            }
            group.leave()
          }
        }
        group.notify(queue: .main) {
          guard matches.count == 1, let store = matches.first else {
            let code = matches.count > 1 ? "school_view_ambiguous"
              : scriptFailures > 0 ? "school_script_unavailable" : "school_marker_missing"
            result(FlutterError(code: code, message: nil, details: nil)); return
          }
          guard registry.finish(bind, store: store, host: host) else {
            result(FlutterError(code: "school_bind_superseded", message: nil, details: nil)); return
          }
          result(true)
        }
        return
      }
      if call.method == "clear" { registry.supersedeBinds() }
      guard let store = registry.store(host: host), !store.isPersistent else {
        if call.method == "clear" { result(true) }
        else { result(FlutterError(code: "school_view_missing", message: nil, details: nil)) }
        return
      }
      switch call.method {
      case "read":
        store.httpCookieStore.getAllCookies { cookies in
          result(cookies.filter { cookie in
            permitsSessionCookie(cookie, host: host)
          }.map { cookie -> [String: Any] in
            var value: [String: Any] = ["name": cookie.name, "value": cookie.value]
            if let expiry = cookie.expiresDate {
              value["expires"] = Int64(expiry.timeIntervalSince1970 * 1000)
            }
            return value
          })
        }
      case "write":
        guard let values = args["cookies"] as? [[String: Any]], values.count <= 16 else {
          result(FlutterError(code: "invalid_cookies", message: nil, details: nil)); return
        }
        var cookies: [HTTPCookie] = []
        for value in values {
          guard let name = value["name"] as? String, sessionName(name),
                let content = value["value"] as? String, content.utf8.count <= 8192 else {
            result(FlutterError(code: "invalid_cookies", message: nil, details: nil)); return
          }
          var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name, .value: content, .domain: host, .path: "/",
            .secure: "TRUE", HTTPCookiePropertyKey("HttpOnly"): "TRUE"
          ]
          if let milliseconds = value["expires"] as? NSNumber {
            let expiry = Date(timeIntervalSince1970: milliseconds.doubleValue / 1000)
            if expiry <= Date() { continue }
            properties[.expires] = expiry
          }
          guard let cookie = HTTPCookie(properties: properties) else {
            result(FlutterError(code: "invalid_cookies", message: nil, details: nil)); return
          }
          cookies.append(cookie)
        }
        let group = DispatchGroup()
        for cookie in cookies {
          group.enter()
          store.httpCookieStore.setCookie(cookie) { group.leave() }
        }
        group.notify(queue: .main) { result(true) }
      case "clear":
        registry.remove(host: host)
        // This store belongs exclusively to the bound private school WebView.
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                         modifiedSince: .distantPast) { result(true) }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
  private static func schoolViews(host: String) -> [WKWebView] {
    #if os(macOS)
    typealias View = NSView
    #else
    typealias View = UIView
    #endif
    func walk(_ view: View) -> [WKWebView] {
      var result = view.subviews.flatMap(walk)
      if let web = view as? WKWebView, web.url?.host == host,
         !web.configuration.websiteDataStore.isPersistent { result.append(web) }
      return result
    }
    #if os(macOS)
    return NSApplication.shared.windows.compactMap(\.contentView).flatMap(walk)
    #else
    return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows).flatMap(walk)
    #endif
  }
}
