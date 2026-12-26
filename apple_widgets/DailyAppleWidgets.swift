import Foundation
import WidgetKit
#if os(iOS)
import Flutter
#elseif os(macOS)
import FlutterMacOS
#endif

/// The app side of the widget snapshot and to-do queue, compiled by the iOS and
/// macOS apps. The widget side is DailyWidgets.swift.
final class DailyAppleWidgets {
  static let channelName = "daily/apple_widgets"
  #if os(macOS)
  static let appGroup = "A6Y73X2ZLS.com.littlebit0.daily.widgets"
  #else
  static let appGroup = "group.com.littlebit0.daily.widgets"
  #endif
  static let snapshotFileName = "daily-widget-snapshot.json"
  static let todoActionsFileName = "daily-widget-todo-actions.json"
  static let todoActionsChangedNotification =
    DailySharedStore.notificationName("com.littlebit0.daily.widgetTodoActionsChanged")
  private static var channel: FlutterMethodChannel?
  /// Snapshot writes wait for the shared file lock off the platform thread, in order.
  private static let snapshotQueue = DispatchQueue(label: "com.littlebit0.daily.widgets.snapshot")
  #if os(macOS)
  private static var todoActionsObserver: NSObjectProtocol?
  #else
  private static var observesTodoActions = false
  private static let todoActionsCallback: CFNotificationCallback = {
    _, _, _, _, _ in
    DispatchQueue.main.async {
      DailyAppleWidgets.channel?.invokeMethod("todoActionsChanged", arguments: nil)
    }
  }
  #endif

  static func register(with binaryMessenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: channelName, binaryMessenger: binaryMessenger)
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
              if #available(iOS 18.0, macOS 15.0, *) {
                DailySiriSearchIndexer.scheduleRefresh()
              }
              result(nil)
            }
          } catch {
            #if os(macOS)
            NSLog("[DailyWidgets] Snapshot update failed: \(error.localizedDescription)")
            #endif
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
    #if os(macOS)
    if todoActionsObserver == nil {
      todoActionsObserver = DistributedNotificationCenter.default().addObserver(
        forName: Notification.Name(todoActionsChangedNotification),
        object: nil,
        queue: .main
      ) { _ in
        DailyAppleWidgets.channel?.invokeMethod("todoActionsChanged", arguments: nil)
      }
    }
    #else
    if !observesTodoActions {
      observesTodoActions = true
      CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(),
        nil,
        todoActionsCallback,
        todoActionsChangedNotification as CFString,
        nil,
        .deliverImmediately
      )
    }
    #endif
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
