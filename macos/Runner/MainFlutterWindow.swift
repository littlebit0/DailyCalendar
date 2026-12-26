import Cocoa
import FlutterMacOS
import LocalAuthentication
import UserNotifications
import WidgetKit
import WebKit

private final class DailyAppleWidgets {
  static let channelName = "daily/apple_widgets"
  static let appGroup = "A6Y73X2ZLS.com.littlebit0.daily.widgets"
  static let snapshotFileName = "daily-widget-snapshot.json"
  static let todoActionsFileName = "daily-widget-todo-actions.json"
  static let todoActionsChangedNotification = Notification.Name(
    DailySharedStore.notificationName("com.littlebit0.daily.widgetTodoActionsChanged")
  )
  private static var channel: FlutterMethodChannel?
  /// Snapshot writes wait for the shared file lock off the platform thread, in order.
  private static let snapshotQueue = DispatchQueue(label: "com.littlebit0.daily.widgets.snapshot")
  private static var todoActionsObserver: NSObjectProtocol?

  static func register(with flutterViewController: FlutterViewController) {
    channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel?.setMethodCallHandler { call, result in
      switch call.method {
      case "updateSnapshot":
        guard let snapshot = call.arguments as? [String: Any],
              JSONSerialization.isValidJSONObject(snapshot) else {
          result(FlutterError(code: "invalid_widget_snapshot", message: "위젯 데이터를 읽지 못했어요.", details: nil))
          return
        }
        snapshotQueue.async {
          do {
            try writeSnapshot(snapshot)
            DispatchQueue.main.async {
              if #available(macOS 11.0, *) {
                reloadTimelines()
              }
              if #available(macOS 15.0, *) {
                DailySiriSearchIndexer.scheduleRefresh()
              }
              result(nil)
            }
          } catch {
            NSLog("[DailyWidgets] Snapshot update failed: \(error.localizedDescription)")
            DispatchQueue.main.async {
              result(FlutterError(code: "widget_snapshot_failed", message: error.localizedDescription, details: nil))
            }
          }
        }
      case "pendingTodoActions":
        do {
          result(try loadTodoActions())
        } catch {
          result(FlutterError(code: "widget_todo_read_failed", message: error.localizedDescription, details: nil))
        }
      case "acknowledgeTodoActions":
        let arguments = call.arguments as? [String: Any]
        let tokens = Set(arguments?["tokens"] as? [String] ?? [])
        do {
          // Remove only the acknowledged tokens, re-reading under the lock so a
          // request the widget appended meanwhile stays queued.
          try withTodoActionsLock(in: try containerURL()) {
            let remaining = try loadTodoActions().filter {
              guard let token = $0["token"] as? String else { return false }
              return !tokens.contains(token)
            }
            try writeTodoActions(remaining)
          }
          result(nil)
        } catch {
          result(FlutterError(code: "widget_todo_ack_failed", message: error.localizedDescription, details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    if todoActionsObserver == nil {
      todoActionsObserver = DistributedNotificationCenter.default().addObserver(
        forName: todoActionsChangedNotification,
        object: nil,
        queue: .main
      ) { _ in
        DailyAppleWidgets.channel?.invokeMethod("todoActionsChanged", arguments: nil)
      }
    }
  }

  @available(macOS 11.0, *)
  private static func reloadTimelines() {
    WidgetCenter.shared.reloadAllTimelines()
  }

  private static func containerURL() throws -> URL {
    guard let url = DailySharedStore.directory(FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    )) else {
      throw NSError(
        domain: "DailyWidgets",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "위젯 데이터를 열지 못했어요."]
      )
    }
    return url
  }

  /// The widget rewrites this file when a to-do is toggled. Both writers hold
  /// the action queue lock, so neither overwrites the other's snapshot (#920).
  private static func writeSnapshot(_ snapshot: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: snapshot)
    let containerURL = try containerURL()
    try withTodoActionsLock(in: containerURL) {
      try data.write(
        to: containerURL.appendingPathComponent(snapshotFileName),
        options: .atomic
      )
    }
  }

  /// Serializes read-modify-write of the shared action queue across the app and
  /// widget processes. An in-process queue cannot protect another process.
  private static func withTodoActionsLock<T>(
    in containerURL: URL,
    _ body: () throws -> T
  ) throws -> T {
    let lockPath = containerURL.appendingPathComponent("daily-widget-todo-actions.lock").path
    let descriptor = open(lockPath, O_CREAT | O_RDWR, 0o600)
    guard descriptor >= 0 else {
      throw NSError(
        domain: "DailyWidgets",
        code: 2,
        userInfo: [NSLocalizedDescriptionKey: "위젯 작업을 시작하지 못했어요."]
      )
    }
    defer { close(descriptor) }
    var attempts = 0
    while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
      attempts += 1
      guard errno == EWOULDBLOCK, attempts <= 300 else {
        throw NSError(
          domain: "DailyWidgets",
          code: 3,
          userInfo: [NSLocalizedDescriptionKey: "위젯 작업을 시작하지 못했어요."]
        )
      }
      usleep(10_000)
    }
    defer { flock(descriptor, LOCK_UN) }
    return try body()
  }

  private static func loadTodoActions() throws -> [[String: Any]] {
    let url = try containerURL().appendingPathComponent(todoActionsFileName)
    guard FileManager.default.fileExists(atPath: url.path) else { return [] }
    let data = try Data(contentsOf: url)
    return try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
  }

  private static func writeTodoActions(_ actions: [[String: Any]]) throws {
    let data = try JSONSerialization.data(withJSONObject: actions)
    try data.write(
      to: try containerURL().appendingPathComponent(todoActionsFileName),
      options: .atomic
    )
  }
}

private final class DailySiriLogsBridge {
  static func register(with flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "daily/siri_logs",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "listLogs":
        do {
          result(
            try DailySiriLogStore.load().map { record in
              [
                "id": record.id,
                "occurredAt": Int64(record.occurredAt.timeIntervalSince1970 * 1000),
                "action": record.action,
                "summary": record.summary,
                "result": record.result,
                "success": record.success,
                "details": record.details ?? [:],
              ] as [String: Any]
            })
        } catch {
          result(
            FlutterError(code: "siri_log_read_failed", message: nil, details: nil))
        }
      case "clearLogs":
        do {
          try DailySiriLogStore.clear()
          result(nil)
        } catch {
          result(
            FlutterError(code: "siri_log_clear_failed", message: nil, details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

private final class DailySiriEventChangesBridge {
  private let channel: FlutterMethodChannel

  init(flutterViewController: FlutterViewController) {
    channel = FlutterMethodChannel(
      name: "daily/siri_event_changes",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "pendingChanges":
        result(DailySiriEventChangeSignal.pending().map {
          [
            "token": $0.token,
            "eventId": $0.eventID,
            "action": $0.action,
            "reminderMinutesBefore": $0.reminderMinutesBefore,
          ]
        })
      case "acknowledgeChanges":
        let arguments = call.arguments as? [String: Any]
        DailySiriEventChangeSignal.acknowledge(tokens: arguments?["tokens"] as? [String] ?? [])
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque(),
      { _, observer, _, _, _ in
        guard let observer else { return }
        let bridge = Unmanaged<DailySiriEventChangesBridge>
          .fromOpaque(observer)
          .takeUnretainedValue()
        DispatchQueue.main.async {
          bridge.channel.invokeMethod("eventsChanged", arguments: nil)
        }
      },
      DailySiriEventChangeSignal.notificationName as CFString,
      nil,
      .deliverImmediately
    )
  }

  deinit {
    CFNotificationCenterRemoveObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque(),
      CFNotificationName(DailySiriEventChangeSignal.notificationName as CFString),
      nil
    )
  }
}

/// The text macOS draws itself, in the app language Dart last sent.
private enum DailyMacText {
  private static let localeTagKey = "dailyAppLocaleTag"

  private static var language: DailySiriLanguage {
    DailySiriLanguage.resolve(
      UserDefaults.standard.string(forKey: localeTagKey) ?? Locale.preferredLanguages.first)
  }

  private static func localized(_ ko: String, _ en: String, _ ja: String, _ zh: String) -> String {
    switch language {
    case .korean: return ko
    case .english: return en
    case .japanese: return ja
    case .traditionalChinese: return zh
    }
  }

  static var stop: String { localized("중지", "Stop", "停止", "停止") }
  static var snooze: String {
    localized("10분 후 다시 알림", "Snooze for 10 min", "10分後に再通知", "10 分鐘後再次提醒")
  }
  static var locked: String { localized("잠겨 있어요.", "Daily is locked.", "ロックされています。", "目前已鎖定。") }
  static var lockedWithoutPin: String {
    localized(
      "잠금 상태에서는 화면을 볼 수 없어요.", "You can't see the screen while Daily is locked.",
      "ロック中は画面を表示できません。", "鎖定時無法查看畫面。")
  }

  static func register(with flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "daily/app_language",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "setLanguage",
            let localeTag = (call.arguments as? [String: Any])?["localeTag"] as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      if UserDefaults.standard.string(forKey: localeTagKey) != localeTag {
        UserDefaults.standard.set(localeTag, forKey: localeTagKey)
        DailyMacAlarms.registerCategory()
        DailyAppLockPrivacy.languageChanged()
      }
      result(nil)
    }
  }
}

/// Replacement of one event's alarm requests. The previous requests are
/// removed only after every new one is added, so a failed add keeps them (#924).
enum DailyMacAlarmReplacement {
  static func run(
    additions: [String],
    previous: Set<String>,
    stale: Set<String>,
    add: (String, @escaping (Error?) -> Void) -> Void,
    remove: @escaping ([String]) -> Void,
    completion: @escaping (Error?) -> Void
  ) {
    let lock = NSLock()
    var failure: Error?
    var added: [String] = []
    let group = DispatchGroup()
    for identifier in additions {
      group.enter()
      add(identifier) { error in
        lock.lock()
        if let error = error { failure = failure ?? error } else { added.append(identifier) }
        lock.unlock()
        group.leave()
      }
    }
    group.notify(queue: .global()) {
      if failure == nil {
        // A new request already replaced the pending one of its identifier.
        remove(Array(stale.subtracting(additions)))
      } else {
        // Keep the previous requests and drop the ones only this call added.
        remove(added.filter { !previous.contains($0) })
      }
      completion(failure)
    }
  }
}

/// An alarm shows the memo, or only the title when there is none: it may ring
/// long before the event starts (#1419).
enum DailyMacAlarmBody {
  /// What versions up to 4.3.1 showed instead of an empty memo.
  static let previousDefault = "일정이 시작됐어요."

  static func text(memo: String?) -> String {
    String((memo ?? "").prefix(160))
  }

  /// A pending alarm made with the old text is scheduled again. One whose time
  /// has passed is ringing or snoozed and must stay.
  static func isOutdated(_ body: String, memo: String?, fireAt: Date, now: Date) -> Bool {
    (memo ?? "").isEmpty && body == previousDefault && fireAt > now
  }
}

private final class DailyMacAlarms {
  static let channelName = "daily/alarm_kit"
  static let categoryIdentifier = "daily.event.alarm"
  static let snoozeActionIdentifier = "daily.event.alarm.snooze"
  static let stopActionIdentifier = "daily.event.alarm.stop"
  static let requestIdentifierPrefix = "daily-event-alarm-"

  private static let eventIdKey = "dailyAlarmEventId"
  private static let snoozeMinutesKey = "dailyAlarmSnoozeMinutes"

  static func register(with flutterViewController: FlutterViewController) {
    registerCategory()
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "authorizationState":
        authorizationState(result)
      case "requestAuthorization":
        requestAuthorization(result)
      case "schedule", "reconcile":
        schedule(call, result)
      case "cancel":
        cancel(call, result)
      case "cancelAll":
        cancelAll(result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  static func registerCategory() {
    let center = UNUserNotificationCenter.current()
    center.getNotificationCategories { categories in
      let snooze = UNNotificationAction(
        identifier: snoozeActionIdentifier,
        title: DailyMacText.snooze,
        options: []
      )
      let stop = UNNotificationAction(
        identifier: stopActionIdentifier,
        title: DailyMacText.stop,
        options: [.destructive]
      )
      let alarmCategory = UNNotificationCategory(
        identifier: categoryIdentifier,
        actions: [snooze, stop],
        intentIdentifiers: [],
        options: [.customDismissAction]
      )
      var updated = categories.filter { $0.identifier != categoryIdentifier }
      updated.insert(alarmCategory)
      center.setNotificationCategories(updated)
    }
  }

  static func handle(
    _ response: UNNotificationResponse,
    completionHandler: @escaping () -> Void
  ) -> Bool {
    guard response.notification.request.content.categoryIdentifier == categoryIdentifier else {
      return false
    }

    let center = UNUserNotificationCenter.current()
    let identifier = response.notification.request.identifier
    switch response.actionIdentifier {
    case snoozeActionIdentifier:
      let content = response.notification.request.content.mutableCopy() as! UNMutableNotificationContent
      let rawMinutes = content.userInfo[snoozeMinutesKey] as? NSNumber
      let snoozeMinutes = max(rawMinutes?.intValue ?? 10, 1)
      let request = UNNotificationRequest(
        identifier: identifier,
        content: content,
        trigger: UNTimeIntervalNotificationTrigger(
          timeInterval: TimeInterval(snoozeMinutes * 60),
          repeats: false
        )
      )
      center.removePendingNotificationRequests(withIdentifiers: [identifier])
      center.removeDeliveredNotifications(withIdentifiers: [identifier])
      center.add(request) { error in
        if let error = error {
          NSLog("[DailyAlarm] Snooze failed: \(error.localizedDescription)")
        }
        completionHandler()
      }
    default:
      center.removePendingNotificationRequests(withIdentifiers: [identifier])
      center.removeDeliveredNotifications(withIdentifiers: [identifier])
      completionHandler()
    }
    return true
  }

  private static func authorizationState(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      finish(result, value: stateName(settings.authorizationStatus))
    }
  }

  private static func requestAuthorization(_ result: @escaping FlutterResult) {
    registerCategory()
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, error in
      if let error = error {
        finish(result, error: error)
        return
      }
      authorizationState(result)
    }
  }

  private static func schedule(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any],
          let eventId = arguments["eventId"] as? String,
          !eventId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let title = arguments["title"] as? String,
          let rawFireTimes = arguments["fireAtMillisecondsList"] as? [Any] else {
      result(FlutterError(code: "bad_arguments", message: "Invalid macOS alarm arguments", details: nil))
      return
    }
    let fireTimes = rawFireTimes.compactMap { int64Value($0) }
    guard fireTimes.count == rawFireTimes.count else {
      result(FlutterError(code: "bad_arguments", message: "Invalid macOS alarm arguments", details: nil))
      return
    }

    let snoozeMinutes = max(intValue(arguments["snoozeMinutes"]) ?? 10, 1)
    let memo = (arguments["memo"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let reconcile = call.method == "reconcile"
    let center = UNUserNotificationCenter.current()
    eventRequests(eventId) { existing in
      let now = Date()
      // One request per fire time (#784). A 4.1.0 request keeps the
      // event-id identifier and may satisfy one of the times on reconcile.
      let legacyIdentifier = requestIdentifier(eventId)
      var keep = Set<String>()
      var additions: [UNNotificationRequest] = []
      var seen = Set<Int64>()
      for fireAtMilliseconds in fireTimes where seen.insert(fireAtMilliseconds).inserted {
        let fireAt = Date(timeIntervalSince1970: TimeInterval(fireAtMilliseconds) / 1000.0)
        let sourceData = (try? JSONSerialization.data(withJSONObject: [fireAtMilliseconds, title, memo ?? "", snoozeMinutes])) ?? Data()
        let sourceFingerprint = sourceData.base64EncodedString()
        if reconcile, let match = existing.first(where: { request in
          guard !keep.contains(request.identifier) else { return false }
          let previous = request.content.userInfo["dailyAlarmSource"] as? String
          return previous == sourceFingerprint ||
            (previous == nil && request.identifier == legacyIdentifier && fireAt <= now)
        }) {
          if !DailyMacAlarmBody.isOutdated(match.content.body, memo: memo, fireAt: fireAt, now: now) {
            keep.insert(match.identifier)
            continue
          }
        }
        guard fireAt > now else { continue }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = DailyMacAlarmBody.text(memo: memo)
        content.sound = .default
        content.categoryIdentifier = categoryIdentifier
        content.threadIdentifier = "daily-event-alarms"
        content.userInfo = [
          eventIdKey: eventId,
          snoozeMinutesKey: snoozeMinutes,
          "dailyAlarmSource": sourceFingerprint,
        ]
        if #available(macOS 12.0, *) {
          content.interruptionLevel = .timeSensitive
        }
        additions.append(UNNotificationRequest(
          identifier: requestIdentifier(eventId) + "#\(fireAtMilliseconds)",
          content: content,
          trigger: UNTimeIntervalNotificationTrigger(
            timeInterval: max(fireAt.timeIntervalSinceNow, 1.0),
            repeats: false
          )
        ))
      }
      let previous = Set(existing.map(\.identifier))
      DailyMacAlarmReplacement.run(
        additions: additions.map(\.identifier),
        previous: previous,
        stale: previous.union([legacyIdentifier]).subtracting(keep),
        add: { identifier, done in
          center.add(additions.first { $0.identifier == identifier }!, withCompletionHandler: done)
        },
        remove: { identifiers in
          center.removePendingNotificationRequests(withIdentifiers: identifiers)
          center.removeDeliveredNotifications(withIdentifiers: identifiers)
        },
        completion: { failure in
          finish(result, error: failure, value: !keep.isEmpty || !additions.isEmpty)
        }
      )
    }
  }

  /// Pending and delivered alarm requests of [eventId], including a 4.1.0
  /// request that has the event-id identifier.
  private static func eventRequests(
    _ eventId: String,
    _ completion: @escaping ([UNNotificationRequest]) -> Void
  ) {
    let legacyIdentifier = requestIdentifier(eventId)
    let belongs: (UNNotificationRequest) -> Bool = { request in
      request.identifier == legacyIdentifier ||
        (request.identifier.hasPrefix(requestIdentifierPrefix) &&
          request.content.userInfo[eventIdKey] as? String == eventId)
    }
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { pending in
      center.getDeliveredNotifications { delivered in
        completion(pending.filter(belongs) + delivered.map(\.request).filter(belongs))
      }
    }
  }

  private static func cancel(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any],
          let eventId = arguments["eventId"] as? String,
          !eventId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      result(FlutterError(code: "bad_arguments", message: "Invalid macOS alarm event id", details: nil))
      return
    }
    eventRequests(eventId) { existing in
      let identifiers = Array(Set(existing.map(\.identifier) + [requestIdentifier(eventId)]))
      let center = UNUserNotificationCenter.current()
      center.removePendingNotificationRequests(withIdentifiers: identifiers)
      center.removeDeliveredNotifications(withIdentifiers: identifiers)
      finish(result)
    }
  }

  private static func cancelAll(_ result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { requests in
      let pending = requests
        .map(\.identifier)
        .filter { $0.hasPrefix(requestIdentifierPrefix) }
      center.removePendingNotificationRequests(withIdentifiers: pending)
      center.getDeliveredNotifications { notifications in
        let delivered = notifications
          .map { $0.request.identifier }
          .filter { $0.hasPrefix(requestIdentifierPrefix) }
        center.removeDeliveredNotifications(withIdentifiers: delivered)
        finish(result)
      }
    }
  }

  private static func requestIdentifier(_ eventId: String) -> String {
    return requestIdentifierPrefix + eventId
  }

  private static func stateName(_ status: UNAuthorizationStatus) -> String {
    switch status {
    case .notDetermined:
      return "notDetermined"
    case .denied:
      return "denied"
    case .authorized, .provisional:
      return "authorized"
    @unknown default:
      return "unsupported"
    }
  }

  private static func intValue(_ value: Any?) -> Int? {
    if let value = value as? Int {
      return value
    }
    return (value as? NSNumber)?.intValue
  }

  private static func int64Value(_ value: Any?) -> Int64? {
    if let value = value as? Int64 {
      return value
    }
    if let value = value as? Int {
      return Int64(value)
    }
    return (value as? NSNumber)?.int64Value
  }

  private static func finish(
    _ result: @escaping FlutterResult,
    error: Error? = nil,
    value: Any? = nil
  ) {
    DispatchQueue.main.async {
      if let error = error {
        result(FlutterError(
          code: "macos_alarm_error",
          message: error.localizedDescription,
          details: "\(error)"
        ))
      } else {
        result(value)
      }
    }
  }
}

private final class DailyNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate {
  static let shared = DailyNotificationCenterDelegate()

  static func install() {
    UNUserNotificationCenter.current().delegate = shared
    DailyMacAlarms.registerCategory()
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(macOS 11.0, *) {
      completionHandler([.banner, .list, .sound, .badge])
    } else {
      completionHandler([.alert, .sound, .badge])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if DailyMacAlarms.handle(response, completionHandler: completionHandler) {
      return
    }
    completionHandler()
  }
}

private final class DailyNativeNotifications {
  static let channelName = "daily/native_notifications"

  static func register(with flutterViewController: FlutterViewController) {
    // At launch, after the plugins: asking for the permission may come much later.
    DailyNotificationCenterDelegate.install()
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "initialize":
        initialize(result)
      case "checkPermissions":
        checkPermissions(result)
      case "show":
        show(call, result)
      case "schedule":
        schedule(call, result)
      case "cancel":
        cancel(call, result)
      case "cancelPending":
        cancelPending(call, result)
      case "cancelReminders":
        cancelReminders(result)
      case "pendingCount":
        pendingCount(result)
      case "deliveredCount":
        deliveredCount(result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func initialize(_ result: @escaping FlutterResult) {
    DailyNotificationCenterDelegate.install()
    let options: UNAuthorizationOptions = [.alert, .sound, .badge]
    UNUserNotificationCenter.current().requestAuthorization(options: options) { granted, error in
      finish(result, error: error, value: granted)
    }
  }

  private static func checkPermissions(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let value: [String: Any] = [
        "isEnabled": settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional,
        "isSoundEnabled": settings.soundSetting == .enabled,
        "isAlertEnabled": settings.alertSetting == .enabled,
        "isBadgeEnabled": settings.badgeSetting == .enabled,
        "notificationCenterEnabled": settings.notificationCenterSetting == .enabled,
        "alertStyle": settings.alertStyle.rawValue,
        "scheduledDeliveryEnabled": scheduledDeliveryEnabled(settings),
      ]
      finish(result, value: value)
    }
  }

  private static func scheduledDeliveryEnabled(_ settings: UNNotificationSettings) -> Bool {
    if #available(macOS 12.0, *) {
      return settings.scheduledDeliverySetting == .enabled
    }
    return true
  }

  private static func show(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any] else {
      result(FlutterError(code: "bad_arguments", message: "Invalid notification arguments", details: nil))
      return
    }
    DailyNotificationCenterDelegate.install()
    addNotification(from: arguments, trigger: nil, result)
  }

  private static func schedule(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any],
          let scheduledAtMillis = int64Value(arguments["scheduledAtMillis"]) else {
      result(FlutterError(code: "bad_arguments", message: "Invalid notification schedule arguments", details: nil))
      return
    }

    let scheduledDate = Date(timeIntervalSince1970: TimeInterval(scheduledAtMillis) / 1000.0)
    let repeatsDaily = arguments["repeatsDaily"] as? Bool == true
    let trigger: UNNotificationTrigger
    var calendar = Calendar.current
    calendar.timeZone = TimeZone.current
    if repeatsDaily {
      let components = calendar.dateComponents([.hour, .minute, .second, .timeZone], from: scheduledDate)
      trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
    } else {
      trigger = UNTimeIntervalNotificationTrigger(
        timeInterval: max(scheduledDate.timeIntervalSinceNow, 1.0),
        repeats: false
      )
    }
    DailyNotificationCenterDelegate.install()
    addNotification(from: arguments, trigger: trigger, result)
  }

  private static func cancel(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any],
          let id = intValue(arguments["id"]) else {
      result(FlutterError(code: "bad_arguments", message: "Invalid notification id", details: nil))
      return
    }
    let identifiers = [String(id)]
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: identifiers)
    center.removeDeliveredNotifications(withIdentifiers: identifiers)
    result(nil)
  }

  /// Removes every event and briefing notification, delivered ones included.
  private static func cancelReminders(_ result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { pending in
      center.getDeliveredNotifications { delivered in
        center.removePendingNotificationRequests(
          withIdentifiers: reminderIdentifiers(pending.map(\.identifier))
        )
        center.removeDeliveredNotifications(
          withIdentifiers: reminderIdentifiers(delivered.map(\.request.identifier))
        )
        finish(result, value: nil)
      }
    }
  }

  // BEGIN REMINDER IDENTIFIERS
  /// Event and briefing requests are named by a whole number. Wallpaper results
  /// and event alarms have names of their own and stay (#1573).
  static func reminderIdentifiers(_ identifiers: [String]) -> [String] {
    identifiers.filter { Int32($0) != nil }
  }
  // END REMINDER IDENTIFIERS

  private static func cancelPending(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard let arguments = call.arguments as? [String: Any],
          let id = intValue(arguments["id"]) else {
      result(FlutterError(code: "bad_arguments", message: "Invalid notification id", details: nil))
      return
    }
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [String(id)])
    result(nil)
  }

  private static func pendingCount(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
      finish(result, value: requests.count)
    }
  }

  private static func deliveredCount(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
      finish(result, value: notifications.count)
    }
  }

  private static func notificationRequest(
    from arguments: [String: Any],
    trigger: UNNotificationTrigger?,
    settings: UNNotificationSettings
  ) -> UNNotificationRequest? {
    guard let id = intValue(arguments["id"]) else {
      return nil
    }
    let content = UNMutableNotificationContent()
    content.title = arguments["title"] as? String ?? "Daily"
    content.body = arguments["body"] as? String ?? ""
    content.sound = .default
    var userInfo: [String: Any] = ["payload": arguments["payload"] as? String ?? ""]
    // A time-interval trigger cannot report its original time; the widget
    // matches pending reminders by it before cancelling them (#1266).
    if let scheduledAtMillis = int64Value(arguments["scheduledAtMillis"]) {
      userInfo["scheduledAtMillis"] = scheduledAtMillis
    }
    content.userInfo = userInfo
    if #available(macOS 12.0, *) {
      content.interruptionLevel = .active
    }
    return UNNotificationRequest(
      identifier: String(id),
      content: content,
      trigger: trigger
    )
  }

  private static func addNotification(
    from arguments: [String: Any],
    trigger: UNNotificationTrigger?,
    _ result: @escaping FlutterResult
  ) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      guard let request = notificationRequest(from: arguments, trigger: trigger, settings: settings) else {
        DispatchQueue.main.async {
          result(FlutterError(
            code: "bad_arguments",
            message: "Invalid notification request arguments",
            details: nil
          ))
        }
        return
      }
      add(request, result)
    }
  }

  private static func add(_ request: UNNotificationRequest, _ result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
    center.add(request) { error in
      finish(result, error: error, value: nil)
    }
  }

  private static func intValue(_ value: Any?) -> Int? {
    if let value = value as? Int {
      return value
    }
    if let value = value as? NSNumber {
      return value.intValue
    }
    return nil
  }

  private static func int64Value(_ value: Any?) -> Int64? {
    if let value = value as? Int64 {
      return value
    }
    if let value = value as? Int {
      return Int64(value)
    }
    if let value = value as? NSNumber {
      return value.int64Value
    }
    return nil
  }

  private static func finish(
    _ result: @escaping FlutterResult,
    error: Error? = nil,
    value: Any?
  ) {
    DispatchQueue.main.async {
      if let error = error {
        result(FlutterError(
          code: "notification_error",
          message: error.localizedDescription,
          details: "\(error)"
        ))
        return
      }
      result(value)
    }
  }
}

private final class DailyMapLauncher {
  static let channelName = "daily/map_launcher"

  static func register(with flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "openLocation",
            let arguments = call.arguments as? [String: Any],
            let location = arguments["location"] as? String,
            !location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        result(FlutterMethodNotImplemented)
        return
      }
      // The wording in the app language, sent by Dart.
      let labels = arguments["labels"] as? [String: String] ?? [:]
      DispatchQueue.main.async {
        let alert = NSAlert()
        alert.messageText = labels["title"] ?? ""
        alert.informativeText = location
        alert.addButton(withTitle: labels["kakao"] ?? "KakaoMap")
        alert.addButton(withTitle: labels["naver"] ?? "NAVER Map")
        alert.addButton(withTitle: labels["apple"] ?? "Apple Maps")
        alert.addButton(withTitle: labels["cancel"] ?? "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
          result("kakao")
        case .alertSecondButtonReturn:
          result("naver")
        case .alertThirdButtonReturn:
          result("apple")
        default:
          result("handled")
        }
      }
    }
  }
}

private final class DailyMacAuthentication {
  static let channelName = "daily/apple_authentication"

  static func register(with flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "isBiometricsOrCompanionAvailable" {
        let context = LAContext()
        var error: NSError?
        result(context.canEvaluatePolicy(companionPolicy, error: &error))
        return
      }
      guard call.method == "authenticateBiometricsOrCompanion" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let arguments = call.arguments as? [String: Any]
      let reason = arguments?["localizedReason"] as? String
        ?? "Daily 잠금을 해제하려면 인증이 필요합니다."
      authenticate(reason: reason, result: result)
    }
  }

  private static func authenticate(
    reason: String,
    result: @escaping FlutterResult
  ) {
    let context = LAContext()
    let policy = companionPolicy
    var error: NSError?
    guard context.canEvaluatePolicy(policy, error: &error) else {
      result(false)
      return
    }
    context.evaluatePolicy(policy, localizedReason: reason) { success, _ in
      DispatchQueue.main.async {
        result(success)
      }
    }
  }

  private static var companionPolicy: LAPolicy {
    if #available(macOS 15.0, *) {
      return .deviceOwnerAuthenticationWithBiometricsOrCompanion
    } else {
      return .deviceOwnerAuthenticationWithBiometricsOrWatch
    }
  }
}

private final class DailyAppLockPrivacy {
  static let channelName = "daily/app_lock_privacy"
  private static var retainedInstance: DailyAppLockPrivacy?

  private weak var window: NSWindow?
  private var enabled = false
  private var method = "noPin"
  private var authenticationSuppressed = false
  private var overlay: NSView?
  private var resignObserver: NSObjectProtocol?
  private var activeObserver: NSObjectProtocol?

  static func register(
    with flutterViewController: FlutterViewController,
    window: NSWindow
  ) {
    let instance = DailyAppLockPrivacy(window: window)
    retainedInstance = instance
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak instance] call, result in
      if call.method == "setAuthenticationSuppressed",
         let arguments = call.arguments as? [String: Any],
         let suppressed = arguments["suppressed"] as? Bool {
        DispatchQueue.main.async {
          instance?.authenticationSuppressed = suppressed
          if suppressed {
            instance?.hideOverlay()
          }
          result(nil)
        }
        return
      }
      guard call.method == "setEnabled",
            let arguments = call.arguments as? [String: Any],
            let enabled = arguments["enabled"] as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.main.async {
        instance?.enabled = enabled
        if let method = arguments["method"] as? String {
          instance?.method = method
        }
        if enabled && !NSApp.isActive && instance?.authenticationSuppressed != true {
          instance?.showOverlay()
        } else if !enabled {
          instance?.hideOverlay()
        } else {
          instance?.updateOverlayText()
        }
        result(nil)
      }
    }
  }

  private init(window: NSWindow) {
    self.window = window
    resignObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didResignActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      if self?.enabled == true && self?.authenticationSuppressed != true {
        self?.showOverlay()
      }
    }
    activeObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.hideOverlay()
    }
  }

  deinit {
    if let resignObserver {
      NotificationCenter.default.removeObserver(resignObserver)
    }
    if let activeObserver {
      NotificationCenter.default.removeObserver(activeObserver)
    }
  }

  private func showOverlay() {
    guard overlay == nil, let contentView = window?.contentView else { return }
    let view = NSView(frame: contentView.bounds)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

    let imageView = NSImageView()
    imageView.translatesAutoresizingMaskIntoConstraints = false
    if #available(macOS 11.0, *) {
      imageView.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: DailyMacText.locked)
      imageView.contentTintColor = .secondaryLabelColor
    }

    let label = NSTextField(labelWithString: overlayText)
    label.identifier = NSUserInterfaceItemIdentifier("daily-lock-overlay-label")
    label.translatesAutoresizingMaskIntoConstraints = false
    label.alignment = .center
    label.font = .systemFont(ofSize: 20, weight: .semibold)
    label.textColor = .labelColor

    view.addSubview(imageView)
    view.addSubview(label)
    contentView.addSubview(view, positioned: .above, relativeTo: nil)
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      view.topAnchor.constraint(equalTo: contentView.topAnchor),
      view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
      imageView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      imageView.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -26),
      imageView.widthAnchor.constraint(equalToConstant: 32),
      imageView.heightAnchor.constraint(equalToConstant: 32),
      label.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 14),
      label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
      label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
      label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
    ])
    overlay = view
  }

  private func hideOverlay() {
    overlay?.removeFromSuperview()
    overlay = nil
  }

  static func languageChanged() {
    retainedInstance?.updateOverlayText()
  }

  private func updateOverlayText() {
    guard let label = overlay?.subviews.compactMap({ $0 as? NSTextField }).first else {
      return
    }
    label.stringValue = overlayText
  }

  private var overlayText: String {
    method == "noPin" ? DailyMacText.lockedWithoutPin : DailyMacText.locked
  }
}

class MainFlutterWindow: NSWindow {
  private var siriEventChangesBridge: DailySiriEventChangesBridge?
  private var signalVoiceBridge: DailySignalVoiceBridge?
  private var passwordInputBridge: DailyPasswordInputBridge?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.minSize = NSSize(width: 800, height: 600)
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    passwordInputBridge = DailyPasswordInputBridge(
      messenger: flutterViewController.engine.binaryMessenger, window: self
    )
    DailyMacMenu.register(with: flutterViewController.engine.binaryMessenger)
    DailyNativeNotifications.register(with: flutterViewController)
    DailyMacAlarms.register(with: flutterViewController)
    DailyMapLauncher.register(with: flutterViewController)
    DailyMacText.register(with: flutterViewController)
    DailyAppleWidgets.register(with: flutterViewController)
    DailyLmsCookieStore.register(with: flutterViewController.engine.binaryMessenger)
    DailySiriLogsBridge.register(with: flutterViewController)
    siriEventChangesBridge = DailySiriEventChangesBridge(
      flutterViewController: flutterViewController
    )
    signalVoiceBridge = DailySignalVoiceBridge(
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    DailyMacAuthentication.register(with: flutterViewController)
    DailyAppLockPrivacy.register(with: flutterViewController, window: self)
    DailyNotificationCenterDelegate.install()

    super.awakeFromNib()
  }
}

/// The menu bar in the language chosen in the app (#1483). MainMenu.xib holds
/// English titles; a system or plug-in item without a row here is left alone.
enum DailyMacMenu {
  private static var channel: FlutterMethodChannel?
  /// Which row each item shows, kept because its title is replaced.
  private static let rows = NSMapTable<NSMenuItem, NSString>.weakToStrongObjects()

  static func register(with messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "daily/mac_menu", binaryMessenger: messenger)
    channel?.setMethodCallHandler { call, result in
      guard call.method == "setLanguage", let language = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      translate(NSApp.mainMenu, column: ["ko": 0, "ja": 2, "zh": 3][language] ?? 1)
      result(nil)
    }
  }

  /// The app answers false while it is locked and does not answer before its
  /// home screen is there; the settings stay closed then.
  static func openSettings() {
    guard let channel else {
      NSSound.beep()
      return
    }
    channel.invokeMethod("openSettings", arguments: nil) { opened in
      guard opened as? Bool == true else {
        NSSound.beep()
        return
      }
      NSApp.windows.first { $0 is MainFlutterWindow }?.makeKeyAndOrderFront(nil)
    }
  }

  private static func translate(_ menu: NSMenu?, column: Int) {
    // Flutter has already replaced APP_NAME in the titles.
    let info = Bundle.main.infoDictionary
    let name = (info?["CFBundleDisplayName"] ?? info?["CFBundleName"]) as? String ?? "Daily"
    for item in menu?.items ?? [] {
      let row = (rows.object(forKey: item) as String?)
        ?? item.title.replacingOccurrences(of: name, with: "APP_NAME")
      if let translations = titles[row] {
        rows.setObject(row as NSString, forKey: item)
        let title = translations[column].replacingOccurrences(of: "APP_NAME", with: name)
        item.title = title
        item.submenu?.title = title
      }
      translate(item.submenu, column: column)
    }
  }

  // BEGIN MAC MENU TITLES (Korean, English, Japanese, Traditional Chinese)
  private static let titles: [String: [String]] = [
    "About APP_NAME": ["APP_NAME에 관하여", "About APP_NAME", "APP_NAMEについて", "關於 APP_NAME"],
    "Preferences…": ["설정…", "Settings…", "設定…", "設定…"],
    "Settings…": ["설정…", "Settings…", "設定…", "設定…"],
    "Services": ["서비스", "Services", "サービス", "服務"],
    "Hide APP_NAME": ["APP_NAME 가리기", "Hide APP_NAME", "APP_NAMEを非表示", "隱藏 APP_NAME"],
    "Hide Others": ["기타 가리기", "Hide Others", "ほかを非表示", "隱藏其他"],
    "Show All": ["모두 보기", "Show All", "すべてを表示", "顯示全部"],
    "Quit APP_NAME": ["APP_NAME 종료", "Quit APP_NAME", "APP_NAMEを終了", "結束 APP_NAME"],
    "Edit": ["편집", "Edit", "編集", "編輯"],
    "Undo": ["실행 취소", "Undo", "取り消す", "還原"],
    "Redo": ["실행 복귀", "Redo", "やり直す", "重做"],
    "Cut": ["오려두기", "Cut", "カット", "剪下"],
    "Copy": ["복사하기", "Copy", "コピー", "拷貝"],
    "Paste": ["붙여넣기", "Paste", "ペースト", "貼上"],
    "Paste and Match Style": ["스타일에 맞춰 붙여넣기", "Paste and Match Style", "ペーストしてスタイルを合わせる", "貼上並符合樣式"],
    "Delete": ["삭제", "Delete", "削除", "刪除"],
    "Select All": ["전체 선택", "Select All", "すべてを選択", "全選"],
    "Find": ["찾기", "Find", "検索", "尋找"],
    "Find…": ["찾기…", "Find…", "検索…", "尋找…"],
    "Find and Replace…": ["찾기 및 대치…", "Find and Replace…", "検索と置換…", "尋找與取代…"],
    "Find Next": ["다음 찾기", "Find Next", "次を検索", "尋找下一個"],
    "Find Previous": ["이전 찾기", "Find Previous", "前を検索", "尋找上一個"],
    "Use Selection for Find": ["선택 부분으로 찾기", "Use Selection for Find", "選択部分を検索に使用", "使用所選範圍來尋找"],
    "Jump to Selection": ["선택 부분으로 이동", "Jump to Selection", "選択部分へジャンプ", "跳至所選範圍"],
    "Spelling and Grammar": ["맞춤법 및 문법", "Spelling and Grammar", "スペルと文法", "拼字和文法檢查"],
    "Spelling": ["맞춤법", "Spelling", "スペル", "拼字檢查"],
    "Show Spelling and Grammar": ["맞춤법 및 문법 보기", "Show Spelling and Grammar", "スペルと文法を表示", "顯示拼字和文法檢查"],
    "Check Document Now": ["지금 문서 검사", "Check Document Now", "今すぐ書類をチェック", "立即檢查文件"],
    "Check Spelling While Typing": ["입력하는 동안 맞춤법 검사", "Check Spelling While Typing", "入力中にスペルをチェック", "輸入時同步檢查拼字"],
    "Check Grammar With Spelling": ["맞춤법과 함께 문법 검사", "Check Grammar With Spelling", "スペルと一緒に文法もチェック", "檢查拼字時一併檢查文法"],
    "Correct Spelling Automatically": ["자동으로 맞춤법 수정", "Correct Spelling Automatically", "スペルを自動的に修正", "自動修正拼字"],
    "Substitutions": ["대치", "Substitutions", "自動置換", "替代項目"],
    "Show Substitutions": ["대치 보기", "Show Substitutions", "自動置換を表示", "顯示替代項目"],
    "Smart Copy/Paste": ["스마트 복사/붙여넣기", "Smart Copy/Paste", "スマートコピー/ペースト", "智慧型拷貝/貼上"],
    "Smart Quotes": ["스마트 인용 부호", "Smart Quotes", "スマート引用符", "智慧型引號"],
    "Smart Dashes": ["스마트 대시", "Smart Dashes", "スマートダッシュ記号", "智慧型破折號"],
    "Smart Links": ["스마트 링크", "Smart Links", "スマートリンク", "智慧型連結"],
    "Data Detectors": ["데이터 감지", "Data Detectors", "データ検出", "資料偵測"],
    "Text Replacement": ["텍스트 대치", "Text Replacement", "テキストの置き換え", "取代文字"],
    "Transformations": ["변환", "Transformations", "変換", "轉換"],
    "Make Upper Case": ["대문자로 바꾸기", "Make Upper Case", "大文字にする", "轉為大寫"],
    "Make Lower Case": ["소문자로 바꾸기", "Make Lower Case", "小文字にする", "轉為小寫"],
    "Capitalize": ["첫 글자를 대문자로 바꾸기", "Capitalize", "語頭を大文字にする", "字首大寫"],
    "Speech": ["말하기", "Speech", "スピーチ", "語音"],
    "Start Speaking": ["말하기 시작", "Start Speaking", "読み上げを開始", "開始朗讀"],
    "Stop Speaking": ["말하기 중단", "Stop Speaking", "読み上げを停止", "停止朗讀"],
    "View": ["보기", "View", "表示", "顯示方式"],
    "Enter Full Screen": ["전체 화면 시작", "Enter Full Screen", "フルスクリーンにする", "進入全螢幕"],
    "Exit Full Screen": ["전체 화면 종료", "Exit Full Screen", "フルスクリーンを解除", "結束全螢幕"],
    "Window": ["윈도우", "Window", "ウインドウ", "視窗"],
    "Minimize": ["최소화", "Minimize", "しまう", "縮到最小"],
    "Zoom": ["확대/축소", "Zoom", "拡大/縮小", "縮放"],
    "Bring All to Front": ["모두 앞으로 가져오기", "Bring All to Front", "すべてを手前に移動", "將此程式所有視窗移至最前"],
    "Help": ["도움말", "Help", "ヘルプ", "輔助說明"],
  ]
  // END MAC MENU TITLES
}

// Restricts only the focused Daily password editor, not global keyboard settings.
private final class DailyPasswordInputBridge {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private var requested = false
  private var context: NSTextInputContext?
  private var previousLocales: [String]?
  private var previousSource: NSTextInputSourceIdentifier?
  private var observers: [NSObjectProtocol] = []

  init(messenger: FlutterBinaryMessenger, window: NSWindow) {
    self.window = window
    channel = FlutterMethodChannel(name: "daily/password_input", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(false); return }
      guard call.method == "setEnglishInput" else {
        result(FlutterMethodNotImplemented); return
      }
      guard let enabled = call.arguments as? Bool else {
        result(FlutterError(code: "invalid_password_input_mode", message: nil, details: nil)); return
      }
      requested = enabled
      if enabled {
        result(apply())
      } else {
        restore()
        result(true)
      }
    }
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
      self?.restore()
    })
    observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
      guard let self, requested else { return }
      _ = apply()
    })
    observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
      self?.requested = false
      self?.restore()
    })
  }

  private func apply() -> Bool {
    guard requested, let window, window.isKeyWindow,
          let editor = window.firstResponder as? NSTextView,
          let active = editor.inputContext else { return false }
    if context === active { return true }
    restore()
    context = active
    previousLocales = active.allowedInputSourceLocales
    previousSource = active.selectedKeyboardInputSource
    active.allowedInputSourceLocales = ["en"]
    // English layouts are selected from those offered by this input context.
    // The locale restriction remains active when a language-toggle key is used.
    if let source = active.keyboardInputSources?.first(where: {
      $0 == "com.apple.keylayout.ABC" || $0 == "com.apple.keylayout.US"
    }) {
      active.selectedKeyboardInputSource = source
    }
    return true
  }

  private func restore() {
    guard let active = context else { return }
    active.allowedInputSourceLocales = previousLocales
    if let source = previousSource { active.selectedKeyboardInputSource = source }
    context = nil
    previousLocales = nil
    previousSource = nil
  }

  deinit {
    observers.forEach(NotificationCenter.default.removeObserver)
    restore()
  }
}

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
private final class DailyLmsCookieStore {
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
        // flutter_inappwebview 1.1.2 attaches a new headless wrapper to this
        // exact parent. Its registry is internal, so an unattached view cannot
        // be safely found by a public API. Defer without activating a window.
        result(NSApplication.shared.mainWindow?.contentView != nil)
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
    func walk(_ view: NSView) -> [WKWebView] {
      var result = view.subviews.flatMap(walk)
      if let web = view as? WKWebView, web.url?.host == host,
         !web.configuration.websiteDataStore.isPersistent { result.append(web) }
      return result
    }
    return NSApplication.shared.windows.compactMap(\.contentView).flatMap(walk)
  }
}
