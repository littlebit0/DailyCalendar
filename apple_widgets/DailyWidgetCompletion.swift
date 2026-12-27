import AppIntents
import Foundation
import UserNotifications
import WidgetKit
#if os(iOS)
import AlarmKit
#endif

// Completing an event from a widget. The widget extensions compile this file, and
// so does the iOS app, which runs `DailyCompleteAlarmEventIntent`.

#if os(macOS)
let appGroup = "A6Y73X2ZLS.com.littlebit0.daily.widgets"
#else
let appGroup = "group.com.littlebit0.daily.widgets"
#endif
let snapshotFileName = "daily-widget-snapshot.json"
let todoActionsFileName = "daily-widget-todo-actions.json"
let todoActionsChangedNotification = dailySharedStoreNotificationName(
  "com.littlebit0.daily.widgetTodoActionsChanged"
)

// BEGIN DAILY SHARED STORE NAMESPACE
// The App Store and test builds share one App Group. Each build passes its own
// DailySharedStoreNamespace (empty for the App Store build, which keeps the
// group root) so snapshots, queues, locks and notifications never cross (#388).
let dailySharedStoreNamespace =
  (Bundle.main.object(forInfoDictionaryKey: "DailySharedStoreNamespace") as? String)?
    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

func dailySharedStoreDirectory(_ groupURL: URL?) -> URL? {
  guard let groupURL else { return nil }
  guard !dailySharedStoreNamespace.isEmpty else { return groupURL }
  let directory = groupURL.appendingPathComponent(dailySharedStoreNamespace, isDirectory: true)
  try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  return directory
}

func dailySharedStoreNotificationName(_ base: String) -> String {
  dailySharedStoreNamespace.isEmpty ? base : "\(base).\(dailySharedStoreNamespace)"
}
// END DAILY SHARED STORE NAMESPACE

func reloadDailyWidgetTimelines() {
  WidgetCenter.shared.reloadAllTimelines()
}

enum DailyWidgetTodoActionStore {
  static func append(eventId: String, completed: Bool, occurrenceId: String? = nil) throws {
    guard let containerURL = dailySharedStoreDirectory(FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    )) else {
      throw NSError(
        domain: "DailyWidgets",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "위젯 데이터를 열지 못했어요."]
      )
    }
    let actionsURL = containerURL.appendingPathComponent(todoActionsFileName)
    try withTodoActionsLock(in: containerURL) {
      var actions: [[String: Any]] = []
      if FileManager.default.fileExists(atPath: actionsURL.path) {
        let existing = try Data(contentsOf: actionsURL)
        if let decoded = try? JSONSerialization.jsonObject(with: existing) as? [[String: Any]] {
          actions = decoded
        } else {
          // Never replace an unreadable queue with an empty one: keep it aside.
          let aside = containerURL.appendingPathComponent(
            "daily-widget-todo-actions.corrupt-\(Int(Date().timeIntervalSince1970)).json"
          )
          try? FileManager.default.removeItem(at: aside)
          try FileManager.default.moveItem(at: actionsURL, to: aside)
        }
      }
      actions.append([
        "token": UUID().uuidString,
        "eventId": eventId,
        "completed": completed,
        "occurrenceId": occurrenceId ?? "",
      ])
      let data = try JSONSerialization.data(withJSONObject: actions)
      try data.write(to: actionsURL, options: .atomic)
      // Still under the lock the app takes for its own snapshot write, so this
      // read-modify-write can never put back a snapshot the app replaced (#920).
      try updateSnapshot(
        at: containerURL.appendingPathComponent(snapshotFileName),
        eventId: eventId,
        completed: completed,
        occurrenceId: occurrenceId
      )
    }
    notifyApp()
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

  private static func updateSnapshot(at url: URL, eventId: String, completed: Bool, occurrenceId: String?) throws {
    guard let data = try? Data(contentsOf: url),
          var snapshot = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return
    }
    for key in ["todayEvents", "scheduleEvents", "ddays"] {
      guard var events = snapshot[key] as? [[String: Any]] else { continue }
      update(&events, eventId: eventId, completed: completed, occurrenceId: occurrenceId)
      if key == "todayEvents" { sortCompletedLast(&events) }
      snapshot[key] = events
    }
    func updateMonthDays(_ month: inout [String: Any]) {
      guard var days = month["monthDays"] as? [[String: Any]] else { return }
      for index in days.indices {
        guard var events = days[index]["events"] as? [[String: Any]] else { continue }
        update(&events, eventId: eventId, completed: completed, occurrenceId: occurrenceId)
        days[index]["events"] = events
      }
      month["monthDays"] = days
    }
    updateMonthDays(&snapshot)
    if var nextMonth = snapshot["nextMonth"] as? [String: Any] {
      updateMonthDays(&nextMonth)
      snapshot["nextMonth"] = nextMonth
    }
    if var views = snapshot["dailyViews"] as? [[String: Any]] {
      for index in views.indices {
        for key in ["todayEvents", "ddays"] {
          guard var events = views[index][key] as? [[String: Any]] else { continue }
          update(&events, eventId: eventId, completed: completed, occurrenceId: occurrenceId)
          if key == "todayEvents" { sortCompletedLast(&events) }
          views[index][key] = events
        }
      }
      snapshot["dailyViews"] = views
    }
    snapshot["generatedAt"] = Int64(Date().timeIntervalSince1970 * 1000)
    let updated = try JSONSerialization.data(withJSONObject: snapshot)
    try updated.write(to: url, options: .atomic)
  }

  private static func update(
    _ events: inout [[String: Any]],
    eventId: String,
    completed: Bool,
    occurrenceId: String?
  ) {
    let target = occurrenceId.flatMap { $0.isEmpty ? nil : $0 } ?? eventId
    for index in events.indices where
      (events[index]["id"] as? String ?? events[index]["eventId"] as? String) == target {
      events[index]["completed"] = completed
    }
  }

  // Same order as Flutter's widget snapshot: holidays first, open before
  // completed, then all-day first, then start time, so a toggle moves the row
  // at once.
  private static func sortCompletedLast(_ events: inout [[String: Any]]) {
    func key(_ event: [String: Any]) -> (Int, Int, Int, Int64) {
      (
        event["holiday"] as? Bool == true ? 0 : 1,
        event["completed"] as? Bool == true ? 1 : 0,
        event["allDay"] as? Bool == true ? 0 : 1,
        (event["startAt"] as? NSNumber)?.int64Value ?? 0
      )
    }
    events = events.enumerated().sorted { left, right in
      let leftKey = key(left.element)
      let rightKey = key(right.element)
      return leftKey != rightKey ? leftKey < rightKey : left.offset < right.offset
    }.map(\.element)
  }

  private static func notifyApp() {
    #if os(macOS)
    DistributedNotificationCenter.default().postNotificationName(
      Notification.Name(todoActionsChangedNotification),
      object: nil,
      deliverImmediately: true
    )
    #else
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(todoActionsChangedNotification as CFString),
      nil,
      nil,
      true
    )
    #endif
  }
}

#if os(iOS)
/// Completes an event that has a system alarm (#1351). AlarmKit alarms belong to
/// the app, not to its widget extension, and a `LiveActivityIntent` runs in the
/// app's process, which the system launches in the background when needed. Both
/// targets must compile this type. Other rows keep `DailyToggleTodoIntent`, so
/// they do not start the app.
@available(iOS 26.0, *)
struct DailyCompleteAlarmEventIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "Complete Daily Event"
  static var isDiscoverable = false

  @Parameter(title: "Event ID") var eventId: String

  init() {}

  init(eventId: String) {
    self.eventId = eventId
  }

  func perform() async throws -> some IntentResult {
    try DailyWidgetTodoActionStore.append(eventId: eventId, completed: true, occurrenceId: eventId)
    await DailyWidgetReminderCanceller.cancel(eventId: eventId, occurrenceId: eventId)
    DailyAlarmRecords.cancel(
      eventID: eventId,
      cancel: { try AlarmManager.shared.cancel(id: $0) },
      in: .standard
    )
    reloadDailyWidgetTimelines()
    return .result()
  }
}
#endif

/// Cancels the pending reminders of an occurrence completed from the widget
/// while the app is not running (#1266). The app lists `[id, fireAtMs]` per
/// occurrence in the snapshot's `pendingReminders`; a request is removed only
/// while it is still pending for that same time, so a stale snapshot never
/// removes a reminder that now belongs to another occurrence. The app
/// schedules them again when the completion is undone.
enum DailyWidgetReminderCanceller {
  static func cancel(eventId: String, occurrenceId: String?) async {
    #if os(macOS)
    await cancelAlarms(eventId: eventId)
    #endif
    guard let containerURL = dailySharedStoreDirectory(FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    )),
      let data = try? Data(contentsOf: containerURL.appendingPathComponent(snapshotFileName)),
      let snapshot = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let reminders = snapshot["pendingReminders"] as? [String: Any] else { return }
    let key = occurrenceId.flatMap { $0.isEmpty ? nil : $0 } ?? eventId
    let targets = reminders[key] as? [[Any]] ?? []
    let center = UNUserNotificationCenter.current()
    let pending = await center.pendingNotificationRequests()
    let identifiers = matchingIdentifiers(targets: targets, pending: pending.map {
      ($0.identifier, fireDate($0))
    })
    if !identifiers.isEmpty {
      center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }
  }

  #if os(macOS)
  /// A macOS event alarm is a notification request of its own, snoozed ones
  /// included (#1351). iOS alarms belong to AlarmKit; see
  /// `DailyCompleteAlarmEventIntent`.
  private static func cancelAlarms(eventId: String) async {
    let center = UNUserNotificationCenter.current()
    let pending = await center.pendingNotificationRequests()
    let delivered = await center.deliveredNotifications().map(\.request)
    let identifiers = alarmIdentifiers(eventId: eventId, requests: (pending + delivered).map {
      ($0.identifier, $0.content.userInfo["dailyAlarmEventId"] as? String)
    })
    guard !identifiers.isEmpty else { return }
    center.removePendingNotificationRequests(withIdentifiers: identifiers)
    center.removeDeliveredNotifications(withIdentifiers: identifiers)
  }
  #endif
}

// BEGIN WIDGET REMINDER MATCH
extension DailyWidgetReminderCanceller {
  /// The alarm requests of an event, as `DailyMacAlarms` in the app names them:
  /// one per fire time, or one named after the event alone (4.1.0).
  static func alarmIdentifiers(eventId: String, requests: [(String, String?)]) -> [String] {
    let prefix = "daily-event-alarm-"
    return requests.filter { identifier, owner in
      identifier == prefix + eventId || (identifier.hasPrefix(prefix) && owner == eventId)
    }.map(\.0)
  }

  static func matchingIdentifiers(targets: [[Any]], pending: [(String, Date?)]) -> [String] {
    var expected: [String: Double] = [:]
    for pair in targets where pair.count == 2 {
      guard let id = (pair[0] as? NSNumber)?.int64Value,
            let at = (pair[1] as? NSNumber)?.doubleValue else { continue }
      expected[String(id)] = at / 1000
    }
    return pending.compactMap { identifier, date in
      guard let at = expected[identifier], let date,
            abs(date.timeIntervalSince1970 - at) < 2 else { return nil }
      return identifier
    }
  }

  /// iOS schedules with a calendar trigger; macOS uses a time-interval
  /// trigger and records the time in `scheduledAtMillis`.
  static func fireDate(_ request: UNNotificationRequest) -> Date? {
    if let millis = (request.content.userInfo["scheduledAtMillis"] as? NSNumber)?.doubleValue {
      return Date(timeIntervalSince1970: millis / 1000)
    }
    return (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
  }
}
// END WIDGET REMINDER MATCH
