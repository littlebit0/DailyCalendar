import Flutter
import AuthenticationServices
import UIKit
import UserNotifications
import flutter_local_notifications
import AlarmKit
import SwiftUI
import CryptoKit
import EventKit
import AppIntents

// BEGIN ALARM TEXT
/// AlarmKit button and countdown wording in the app's four languages (#921).
struct DailyAlarmText {
  let language: DailySiriLanguage

  private func localized(_ ko: String, _ en: String, _ ja: String, _ zh: String) -> String {
    switch language {
    case .korean: return ko
    case .english: return en
    case .japanese: return ja
    case .traditionalChinese: return zh
    }
  }

  /// Passed to the Live Activity so it uses the same language.
  var localeTag: String { localized("ko", "en", "ja", "zh-Hant") }
  var stop: String { localized("중지", "Stop", "停止", "停止") }
  var untilSnoozeEnds: String { localized("다시 알림까지", "Until the next alert", "再通知まで", "距離再次提醒") }
  func snoozeAfter(_ minutes: Int) -> String {
    localized("\(minutes)분 후 다시 알림", "Snooze for \(minutes) min", "\(minutes)分後に再通知", "\(minutes) 分鐘後再次提醒")
  }
}
// END ALARM TEXT

private final class DailyCalendarImport {
  static let channelName = "daily/calendar_import"
  private static let store = EKEventStore()

  static func register(with binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "listCalendars":
        withAccess(result) { result(calendars()) }
      case "loadEvents":
        guard let arguments = call.arguments as? [String: Any],
              let calendarIds = arguments["calendarIds"] as? [String] else {
          result(FlutterError(code: "bad_arguments", message: "가져올 캘린더를 선택해 주세요.", details: nil))
          return
        }
        withAccess(result) {
          // Many EventKit windows are read; keep them off the main thread.
          DispatchQueue.global(qos: .userInitiated).async {
            let values = events(calendarIds: Set(calendarIds))
            DispatchQueue.main.async { result(values) }
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func withAccess(
    _ result: @escaping FlutterResult,
    operation: @escaping () -> Void
  ) {
    let status = EKEventStore.authorizationStatus(for: .event)
    if status == .authorized {
      operation()
      return
    }
    if #available(iOS 17.0, *), status == .fullAccess {
      operation()
      return
    }
    let hasInsufficientAccess: Bool
    if #available(iOS 17.0, *) {
      hasInsufficientAccess = status == .denied || status == .restricted || status == .writeOnly
    } else {
      hasInsufficientAccess = status == .denied || status == .restricted
    }
    if hasInsufficientAccess {
      result(FlutterError(
        code: "calendar_permission_denied",
        message: "설정에서 Daily의 캘린더 전체 접근을 허용해 주세요.",
        details: nil
      ))
      return
    }
    if #available(iOS 17.0, *) {
      store.requestFullAccessToEvents { granted, error in
        DispatchQueue.main.async {
          finishAccess(granted: granted, error: error, result: result, operation: operation)
        }
      }
    } else {
      store.requestAccess(to: .event) { granted, error in
        DispatchQueue.main.async {
          finishAccess(granted: granted, error: error, result: result, operation: operation)
        }
      }
    }
  }

  private static func finishAccess(
    granted: Bool,
    error: Error?,
    result: @escaping FlutterResult,
    operation: @escaping () -> Void
  ) {
    if let error = error {
      result(FlutterError(code: "calendar_permission_failed", message: error.localizedDescription, details: nil))
    } else if granted {
      operation()
    } else {
      result(FlutterError(code: "calendar_permission_denied", message: "캘린더 접근이 허용되지 않았습니다.", details: nil))
    }
  }

  private static func calendars() -> [[String: Any]] {
    store.calendars(for: .event)
      .filter { calendar in
        calendar.type != .birthday && !isGoogleSource(calendar.source)
      }
      .map { calendar in
        [
          "id": calendar.calendarIdentifier,
          "title": calendar.title,
          "accountName": calendar.source.title,
          "colorValue": colorValue(calendar.cgColor),
        ]
      }
  }

  private static func events(calendarIds: Set<String>) -> [[String: Any]] {
    let selected = store.calendars(for: .event).filter {
      calendarIds.contains($0.calendarIdentifier) && !isGoogleSource($0.source)
    }
    guard !selected.isEmpty else { return [] }
    var values: [[String: Any]] = []
    let items = eventsInChunks(calendars: selected)
    for (item, previousSourceId) in zip(items, previousSourceIds(items)) {
      let event = item.first
      var value: [String: Any] = [
        "sourceId": item.sourceId,
        "calendarId": event.calendar.calendarIdentifier,
        "title": event.title ?? "",
        "startMilliseconds": Int64(event.startDate.timeIntervalSince1970 * 1000),
        "endMilliseconds": Int64(event.endDate.timeIntervalSince1970 * 1000),
        "allDay": event.isAllDay,
      ]
      if let previousSourceId = previousSourceId { value["previousSourceId"] = previousSourceId }
      if let notes = event.notes, !notes.isEmpty { value["memo"] = notes }
      if let location = event.location, !location.isEmpty { value["location"] = location }
      if let url = event.url?.absoluteString { value["url"] = url }
      if item.movedFrom == nil, let rule = event.recurrenceRules?.first, let rrule = recurrenceValue(rule) {
        value["recurrenceRule"] = rrule
        // Dart leaves out what the rule produces but the calendar no longer has.
        value["occurrenceRuns"] = item.occurrences.values
        // The rule's weekdays are dates of the event's own zone.
        if !event.isAllDay, let zone = event.timeZone { value["timeZone"] = zone.identifier }
      }
      let reminderMinutes = Set((event.alarms ?? []).compactMap { alarm -> Int? in
        let secondsBefore: TimeInterval
        if let absoluteDate = alarm.absoluteDate {
          secondsBefore = event.startDate.timeIntervalSince(absoluteDate)
        } else {
          secondsBefore = -alarm.relativeOffset
        }
        // An all-day event starts at 00:00, so "9 AM on the day" is negative;
        // Dart converts it to Daily's all-day reminder time.
        guard secondsBefore >= 0 || event.isAllDay else { return nil }
        return Int((secondsBefore / 60).rounded())
      }).sorted()
      if !reminderMinutes.isEmpty {
        value["reminderMinutesBeforeList"] = reminderMinutes
      }
      values.append(value)
    }
    return values
  }

  /// EventKit truncates a predicate longer than four years to its first four, so
  /// the full 1970-2100 range is read in three-year windows, oldest first.
  /// EventKit returns every occurrence of a repeating event. Each window is
  /// reduced to one entry per calendar item and the times it occurs at before the
  /// next is read, instead of holding every occurrence up to 2100 (#923, #1420).
  private static func eventsInChunks(calendars: [EKCalendar]) -> [ImportedItem<EKEvent>] {
    let gregorian = Calendar(identifier: .gregorian)
    let rangeEnd = gregorian.date(from: DateComponents(year: 2101, month: 1, day: 1))!
    var windowStart = gregorian.date(from: DateComponents(year: 1970, month: 1, day: 1))!
    var seen: [String: Int] = [:]
    var collected: [ImportedItem<EKEvent>] = []
    while windowStart < rangeEnd {
      let windowEnd = min(gregorian.date(byAdding: .year, value: 3, to: windowStart)!, rangeEnd)
      let predicate = store.predicateForEvents(withStart: windowStart, end: windowEnd, calendars: calendars)
      autoreleasepool {
        appendOccurrences(
          of: store.events(matching: predicate),
          into: &collected,
          seen: &seen,
          id: { $0.calendarItemIdentifier },
          start: { $0.startDate },
          movedFrom: { $0.isDetached ? $0.occurrenceDate : nil }
        )
      }
      windowStart = windowEnd
    }
    return collected
  }

  // BEGIN FIRST OCCURRENCES
  /// Increasing times as (first, step, count) runs of milliseconds, so an
  /// unbroken daily series takes three numbers however long it is.
  struct OccurrenceRuns {
    private(set) var values: [Int64] = []
    private var last: Int64?

    mutating func append(_ time: Int64) {
      guard let last = last else {
        values = [time, 0, 1]
        self.last = time
        return
      }
      // An occurrence across a window border is returned by both windows.
      guard time > last else { return }
      let step = time - last
      let count = values.count - 1
      if values[count] == 1 || values[count - 1] == step {
        values[count - 1] = step
        values[count] += 1
      } else {
        values += [time, 0, 1]
      }
      self.last = time
    }
  }

  /// A calendar item at its first occurrence, or one occurrence that was edited
  /// or moved away from its series ([movedFrom] is its original time).
  struct ImportedItem<Item> {
    let first: Item
    let id: String
    let movedFrom: Date?
    var occurrences = OccurrenceRuns()

    /// Named by the occurrence alone: EventKit may give a moved occurrence the
    /// id of its series, and what else is in the calendar must not change it.
    var sourceId: String { movedFrom.map { "\(id)#\(milliseconds($0))" } ?? id }
  }

  static func milliseconds(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

  /// Adds one window. A deleted occurrence is absent from [occurrences], and so
  /// is the original time of a moved one.
  static func appendOccurrences<Item>(
    of window: [Item],
    into collected: inout [ImportedItem<Item>],
    seen: inout [String: Int],
    id: (Item) -> String,
    start: (Item) -> Date,
    movedFrom: (Item) -> Date?
  ) {
    for item in window.sorted(by: { start($0) < start($1) }) {
      let itemId = id(item)
      guard !itemId.isEmpty else { continue }
      let original = movedFrom(item)
      let imported = ImportedItem(first: item, id: itemId, movedFrom: original)
      let index: Int
      if let known = seen[imported.sourceId] {
        index = known
      } else {
        index = collected.count
        seen[imported.sourceId] = index
        collected.append(imported)
      }
      collected[index].occurrences.append(milliseconds(start(item)))
    }
  }

  /// The id a moved occurrence had before #1420, when only the earliest item of an
  /// EventKit id was imported and under that id. Nil for all others. [items] are
  /// oldest first; a moved occurrence can come before its series.
  static func previousSourceIds<Item>(_ items: [ImportedItem<Item>]) -> [String?] {
    var used = Set<String>()
    return items.map { item in
      used.insert(item.id).inserted && item.movedFrom != nil ? item.id : nil
    }
  }
  // END FIRST OCCURRENCES

  private static func recurrenceValue(_ rule: EKRecurrenceRule) -> String? {
    let frequency: String
    switch rule.frequency {
    case .daily: frequency = "DAILY"
    case .weekly: frequency = "WEEKLY"
    case .monthly: frequency = "MONTHLY"
    case .yearly: frequency = "YEARLY"
    @unknown default: return nil
    }
    var fields = ["FREQ=\(frequency)", "INTERVAL=\(max(rule.interval, 1))"]
    // Keep the conditions that decide which dates repeat (BYDAY etc.); dropping
    // them would turn "Mon and Wed" or "2nd Tuesday" into a plain repeat.
    let weekdayCodes: [EKWeekday: String] = [
      .sunday: "SU", .monday: "MO", .tuesday: "TU", .wednesday: "WE",
      .thursday: "TH", .friday: "FR", .saturday: "SA",
    ]
    if let days = rule.daysOfTheWeek, !days.isEmpty {
      let tokens = days.compactMap { day -> String? in
        guard let code = weekdayCodes[day.dayOfTheWeek] else { return nil }
        return day.weekNumber == 0 ? code : "\(day.weekNumber)\(code)"
      }
      if !tokens.isEmpty { fields.append("BYDAY=" + tokens.joined(separator: ",")) }
    }
    func list(_ name: String, _ values: [NSNumber]?) {
      guard let values = values, !values.isEmpty else { return }
      fields.append(name + "=" + values.map { String($0.intValue) }.joined(separator: ","))
    }
    list("BYMONTHDAY", rule.daysOfTheMonth)
    list("BYMONTH", rule.monthsOfTheYear)
    list("BYSETPOS", rule.setPositions)
    // Not representable in the app: flagged so the importer can say so.
    list("BYWEEKNO", rule.weeksOfTheYear)
    list("BYYEARDAY", rule.daysOfTheYear)
    if rule.firstDayOfTheWeek != 0 && rule.firstDayOfTheWeek != 2 {
      if let code = weekdayCodes[EKWeekday(rawValue: rule.firstDayOfTheWeek) ?? .monday] {
        fields.append("WKST=\(code)")
      }
    }
    if let count = rule.recurrenceEnd?.occurrenceCount, count > 0 {
      fields.append("COUNT=\(count)")
    } else if let date = rule.recurrenceEnd?.endDate {
      let formatter = DateFormatter()
      formatter.calendar = Calendar(identifier: .gregorian)
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
      fields.append("UNTIL=\(formatter.string(from: date))")
    }
    return "RRULE:" + fields.joined(separator: ";")
  }

  private static func isGoogleSource(_ source: EKSource) -> Bool {
    let title = source.title.lowercased()
    return title.contains("google") || title.contains("gmail")
  }

  private static func colorValue(_ color: CGColor) -> Int64 {
    let uiColor = UIColor(cgColor: color)
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    guard uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
      return Int64(0xff2563eb)
    }
    return Int64(round(alpha * 255)) << 24 |
      Int64(round(red * 255)) << 16 |
      Int64(round(green * 255)) << 8 |
      Int64(round(blue * 255))
  }
}

private final class DailyGoogleOAuthSession: NSObject, ASWebAuthenticationPresentationContextProviding {
  static let channelName = "daily/google_oauth"

  private var session: ASWebAuthenticationSession?
  private var flutterResult: FlutterResult?
  private var fallbackPresentationWindow: UIWindow?

  func register(with binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "authorize":
        self?.authorize(call, result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func authorize(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard flutterResult == nil else {
      result(FlutterError(code: "busy", message: nil, details: nil))
      return
    }
    guard let arguments = call.arguments as? [String: Any],
          let urlValue = arguments["authorizationUrl"] as? String,
          let url = URL(string: urlValue),
          let callbackUrlScheme = arguments["callbackUrlScheme"] as? String,
          !callbackUrlScheme.isEmpty else {
      result(FlutterError(code: "bad_arguments", message: "Invalid Google OAuth arguments", details: nil))
      return
    }

    flutterResult = result
    startAuthorizationSession(
      url: url,
      callbackUrlScheme: callbackUrlScheme,
      allowPresentationRetry: true
    )
  }

  private func startAuthorizationSession(
    url: URL,
    callbackUrlScheme: String,
    allowPresentationRetry: Bool
  ) {
    let authSession = ASWebAuthenticationSession(
      url: url,
      callbackURLScheme: callbackUrlScheme
    ) { [weak self] callbackURL, error in
      guard let self = self else { return }
      if self.shouldRetryPresentation(error, allowPresentationRetry) {
        self.session = nil
        self.fallbackPresentationWindow?.isHidden = true
        self.fallbackPresentationWindow = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
          guard let self = self, self.flutterResult != nil else { return }
          self.startAuthorizationSession(
            url: url,
            callbackUrlScheme: callbackUrlScheme,
            allowPresentationRetry: false
          )
        }
        return
      }

      let pendingResult = self.flutterResult
      self.flutterResult = nil
      self.session = nil
      self.fallbackPresentationWindow?.isHidden = true
      self.fallbackPresentationWindow = nil

      if let callbackURL = callbackURL {
        pendingResult?(callbackURL.absoluteString)
        return
      }
      if let authError = error as? ASWebAuthenticationSessionError,
         authError.code == .canceledLogin {
        pendingResult?(FlutterError(code: "canceled", message: nil, details: nil))
        return
      }
      // Dart words the notice from the code, in the app language.
      pendingResult?(FlutterError(code: "failed", message: nil, details: nil))
    }
    authSession.presentationContextProvider = self
    authSession.prefersEphemeralWebBrowserSession = false
    session = authSession
    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.session === authSession else { return }
      if authSession.start() {
        return
      }
      // Take the callback before clearing it, so the failure reaches Dart now.
      let pendingResult = self.flutterResult
      self.flutterResult = nil
      self.session = nil
      self.fallbackPresentationWindow?.isHidden = true
      self.fallbackPresentationWindow = nil
      pendingResult?(
        FlutterError(code: "presentation_failed", message: nil, details: nil)
      )
    }
  }

  private func shouldRetryPresentation(_ error: Error?, _ allowPresentationRetry: Bool) -> Bool {
    guard allowPresentationRetry,
          let authError = error as? ASWebAuthenticationSessionError else {
      return false
    }
    return authError.code.rawValue == 3
  }

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    if let window = Self.activePresentationWindow() {
      return window
    }

    let foregroundScenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { scene in
        scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive
      }

    guard let windowScene = foregroundScenes.first else {
      return ASPresentationAnchor()
    }

    let window = UIWindow(windowScene: windowScene)
    window.rootViewController = UIViewController()
    window.windowLevel = .normal
    window.backgroundColor = .clear
    window.isHidden = false
    fallbackPresentationWindow = window
    return window
  }

  private static func activePresentationWindow() -> UIWindow? {
    let foregroundWindows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { scene in
        scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive
      }
      .flatMap(\.windows)

    return foregroundWindows.first { $0.isKeyWindow }
      ?? foregroundWindows.first {
        !$0.isHidden && $0.alpha > 0 && $0.windowLevel == .normal
      }
      ?? foregroundWindows.first
  }
}

private final class DailyNativeNotifications {
  static let channelName = "daily/native_notifications"

  static func register(with binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "cancelPending":
        cancelPending(call, result)
      case "cancelReminders":
        cancelReminders(result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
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
        DispatchQueue.main.async { result(nil) }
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

  private static func intValue(_ value: Any?) -> Int? {
    if let value = value as? Int {
      return value
    }
    if let value = value as? NSNumber {
      return value.intValue
    }
    return nil
  }
}

/// Replacement of one event's alarms. New alarms are scheduled before the
/// previous ones are cancelled, so a failed schedule keeps them (#924).
struct DailyAlarmPlan {
  struct Pending {
    let id: UUID
    let fireDate: Date
    let fingerprint: String
    /// The chosen ID still has an alarm and must be cancelled first.
    let occupied: Bool
  }

  var keep = Set<UUID>()
  var pending: [Pending] = []
  /// Previous alarms, cancelled only after every pending one is scheduled.
  var stale = Set<UUID>()

  static func make(
    eventID: String,
    fireTimes: [Int64],
    reconcile: Bool,
    existing: Set<UUID>,
    stored: Set<UUID>,
    now: Date,
    alarmID: (String) -> UUID,
    fingerprint: (Int64) -> String,
    storedFingerprint: (UUID) -> String?
  ) -> DailyAlarmPlan {
    var plan = DailyAlarmPlan()
    // One AlarmKit alarm per fire time (#784). A 4.1.0 alarm keeps the
    // event-id UUID and may satisfy one of the times on reconcile.
    let legacyID = alarmID(eventID)
    var legacyUsed = false
    var seen = Set<Int64>()
    for fireAtMilliseconds in fireTimes where seen.insert(fireAtMilliseconds).inserted {
      let fireDate = Date(timeIntervalSince1970: Double(fireAtMilliseconds) / 1000)
      let source = fingerprint(fireAtMilliseconds)
      if reconcile, !legacyUsed, existing.contains(legacyID) {
        let previous = storedFingerprint(legacyID)
        if previous == source || (previous == nil && fireDate <= now) {
          // Legacy countdowns have no source fingerprint. Preserve them on
          // first reconciliation; explicit mutation still replaces them.
          legacyUsed = true
          plan.keep.insert(legacyID)
          continue
        }
      }
      // The second ID lets a changed alarm of the same time be scheduled
      // while the previous one still exists.
      let ids = [
        alarmID("\(eventID)#\(fireAtMilliseconds)"),
        alarmID("\(eventID)#\(fireAtMilliseconds)#\(source)"),
      ]
      if reconcile,
         let kept = ids.first(where: { existing.contains($0) && storedFingerprint($0) == source }) {
        plan.keep.insert(kept)
        continue
      }
      guard fireDate > now else { continue }
      let free = ids.first { !existing.contains($0) }
      plan.pending.append(Pending(
        id: free ?? ids[1], fireDate: fireDate, fingerprint: source, occupied: free == nil
      ))
    }
    plan.stale = stored.union([legacyID])
      .subtracting(plan.keep)
      .subtracting(plan.pending.map(\.id))
    return plan
  }

  /// Returns the IDs that remain scheduled. A thrown error leaves [stale]
  /// scheduled and stored for the next reconciliation, and removes the alarms
  /// this call added so no time rings twice.
  func apply(
    schedule: (Pending) async throws -> Void,
    cancel: (UUID) -> Void,
    store: (Set<UUID>) -> Void
  ) async throws -> Set<UUID> {
    var scheduled = keep
    var added = Set<UUID>()
    do {
      for alarm in pending {
        if alarm.occupied { cancel(alarm.id) }
        try await schedule(alarm)
        scheduled.insert(alarm.id)
        // An occupied ID replaced its own previous alarm and has no other copy.
        if !alarm.occupied { added.insert(alarm.id) }
        store(scheduled.union(stale))
      }
    } catch {
      added.forEach(cancel)
      store(scheduled.subtracting(added).union(stale))
      throw error
    }
    stale.forEach(cancel)
    store(scheduled)
    return scheduled
  }
}

/// What the app remembers about the alarms it scheduled.
enum DailyAlarmRecords {
  static let idsPrefix = "daily.alarm.ids."
  static let fingerprintPrefix = "daily.alarm.source."

  /// Cancels [alarms] and then removes every record (#1424). The records stay
  /// while an alarm is left, so it can still be found and cancelled.
  static func cancelAll(_ alarms: [UUID], cancel: (UUID) throws -> Void, in defaults: UserDefaults) {
    var cancelled = true
    for id in alarms {
      do { try cancel(id) } catch { cancelled = false }
    }
    guard cancelled else { return }
    for key in defaults.dictionaryRepresentation().keys
    where key.hasPrefix(idsPrefix) || key.hasPrefix(fingerprintPrefix) {
      defaults.removeObject(forKey: key)
    }
  }
}

private final class DailyAlarmKit {
  static let channelName = "daily/alarm_kit"

  static func register(with binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "authorizationState":
        result(authorizationStateName())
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

  private static func authorizationStateName() -> String {
    guard #available(iOS 26.0, *) else { return "unsupported" }
    return stateName(AlarmManager.shared.authorizationState)
  }

  private static func requestAuthorization(_ result: @escaping FlutterResult) {
    guard #available(iOS 26.0, *) else {
      result("unsupported")
      return
    }
    let current = AlarmManager.shared.authorizationState
    guard current == .notDetermined else {
      result(stateName(current))
      return
    }
    Task { @MainActor in
      do {
        result(stateName(try await AlarmManager.shared.requestAuthorization()))
      } catch {
        result(FlutterError(code: "alarm_authorization_failed", message: error.localizedDescription, details: nil))
      }
    }
  }

  private static func schedule(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard #available(iOS 26.0, *) else {
      result(FlutterError(code: "unsupported", message: "이 iOS 버전에서는 일정 알람을 쓸 수 없어요.", details: nil))
      return
    }
    guard let arguments = call.arguments as? [String: Any],
          let eventID = arguments["eventId"] as? String,
          !eventID.isEmpty,
          let title = arguments["title"] as? String,
          let rawFireTimes = arguments["fireAtMillisecondsList"] as? [Any],
          let snoozeMinutes = intValue(arguments["snoozeMinutes"]) else {
      result(FlutterError(code: "bad_arguments", message: "일정 알람 정보를 확인해 주세요.", details: nil))
      return
    }
    let fireTimes = rawFireTimes.compactMap { int64Value($0) }
    guard fireTimes.count == rawFireTimes.count else {
      result(FlutterError(code: "bad_arguments", message: "일정 알람 정보를 확인해 주세요.", details: nil))
      return
    }
    guard AlarmManager.shared.authorizationState == .authorized else {
      result(FlutterError(code: "alarm_permission_denied", message: "Daily의 알람 권한이 허용되지 않았어요.", details: nil))
      return
    }

    let memo = (arguments["memo"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let visibleMemo = memo.flatMap { $0.isEmpty ? nil : String($0.prefix(80)) }
    // The app language; without it the alarm wording follows the device language.
    let language = DailySiriLanguage.resolve(
      (arguments["localeTag"] as? String) ?? Locale.preferredLanguages.first
    )
    let reconcile = call.method == "reconcile"
    Task { @MainActor in
      do {
        let plan = DailyAlarmPlan.make(
          eventID: eventID,
          fireTimes: fireTimes,
          reconcile: reconcile,
          existing: Set(try AlarmManager.shared.alarms.map(\.id)),
          stored: storedIDs(for: eventID),
          now: Date(),
          alarmID: alarmID(for:),
          fingerprint: { sourceFingerprint($0, title, memo, snoozeMinutes) },
          storedFingerprint: { UserDefaults.standard.string(forKey: fingerprintKey($0)) }
        )
        let scheduled = try await plan.apply(
          schedule: { alarm in
            _ = try await AlarmManager.shared.schedule(
              id: alarm.id,
              configuration: configuration(title: title, memo: visibleMemo, snoozeMinutes: snoozeMinutes, language: language, fireDate: alarm.fireDate)
            )
            UserDefaults.standard.set(alarm.fingerprint, forKey: fingerprintKey(alarm.id))
          },
          cancel: { id in
            try? AlarmManager.shared.cancel(id: id)
            UserDefaults.standard.removeObject(forKey: fingerprintKey(id))
          },
          store: { setStoredIDs($0, for: eventID) }
        )
        result(!scheduled.isEmpty)
      } catch {
        result(FlutterError(code: "alarm_schedule_failed", message: error.localizedDescription, details: nil))
      }
    }
  }

  @available(iOS 26.0, *)
  private static func configuration(
    title: String,
    memo visibleMemo: String?,
    snoozeMinutes: Int,
    language: DailySiriLanguage,
    fireDate: Date
  ) -> AlarmManager.AlarmConfiguration<DailyAlarmMetadata> {
    let displayTitle = visibleMemo.map { "\(title)\n\($0)" } ?? title
    let text = DailyAlarmText(language: language)
    let secondaryButton = AlarmButton(
      text: LocalizedStringResource(stringLiteral: text.snoozeAfter(snoozeMinutes)),
      textColor: .white,
      systemImageName: "clock.arrow.circlepath"
    )
    let alert: AlarmPresentation.Alert
    if #available(iOS 26.1, *) {
      alert = AlarmPresentation.Alert(
        title: LocalizedStringResource(stringLiteral: displayTitle),
        secondaryButton: secondaryButton,
        secondaryButtonBehavior: .countdown
      )
    } else {
      let stopButton = AlarmButton(
        text: LocalizedStringResource(stringLiteral: text.stop),
        textColor: .white,
        systemImageName: "stop.circle"
      )
      alert = AlarmPresentation.Alert(
        title: LocalizedStringResource(stringLiteral: displayTitle),
        stopButton: stopButton,
        secondaryButton: secondaryButton,
        secondaryButtonBehavior: .countdown
      )
    }
    let countdown = AlarmPresentation.Countdown(
      title: LocalizedStringResource(stringLiteral: text.untilSnoozeEnds),
      pauseButton: nil
    )
    let metadata = DailyAlarmMetadata(
      title: title, memo: visibleMemo, snoozeMinutes: snoozeMinutes, localeTag: text.localeTag
    )
    let attributes = AlarmAttributes(
      presentation: AlarmPresentation(alert: alert, countdown: countdown),
      metadata: metadata,
      tintColor: Color(red: 0.15, green: 0.39, blue: 0.92)
    )
    return AlarmManager.AlarmConfiguration(
      countdownDuration: Alarm.CountdownDuration(
        preAlert: nil,
        postAlert: TimeInterval(snoozeMinutes * 60)
      ),
      schedule: .fixed(fireDate),
      attributes: attributes,
      sound: .default
    )
  }

  /// The app language is deliberately not part of the fingerprint: a wording
  /// change alone must not replace an alarm, or reconcile would cancel one that
  /// is ringing or snoozed. New wording applies when the alarm is next scheduled.
  private static func sourceFingerprint(_ fireAtMilliseconds: Int64, _ title: String, _ memo: String?, _ snoozeMinutes: Int) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: [fireAtMilliseconds, title, memo ?? "", snoozeMinutes])) ?? Data()
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private static func fingerprintKey(_ id: UUID) -> String { DailyAlarmRecords.fingerprintPrefix + id.uuidString }

  private static func idsKey(_ eventID: String) -> String { DailyAlarmRecords.idsPrefix + eventID }

  /// The per-time alarm IDs of an event (the legacy event-id UUID is implied).
  private static func storedIDs(for eventID: String) -> Set<UUID> {
    Set((UserDefaults.standard.stringArray(forKey: idsKey(eventID)) ?? []).compactMap(UUID.init(uuidString:)))
  }

  private static func setStoredIDs(_ ids: Set<UUID>, for eventID: String) {
    if ids.isEmpty {
      UserDefaults.standard.removeObject(forKey: idsKey(eventID))
    } else {
      UserDefaults.standard.set(ids.map(\.uuidString).sorted(), forKey: idsKey(eventID))
    }
  }

  private static func cancel(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard #available(iOS 26.0, *) else {
      result(nil)
      return
    }
    guard let arguments = call.arguments as? [String: Any],
          let eventID = arguments["eventId"] as? String,
          !eventID.isEmpty else {
      result(FlutterError(code: "bad_arguments", message: "일정 알람을 찾지 못했어요.", details: nil))
      return
    }
    // AlarmKit removes completed one-shot alarms, so an absent ID is already cancelled.
    for id in storedIDs(for: eventID).union([alarmID(for: eventID)]) {
      try? AlarmManager.shared.cancel(id: id)
      UserDefaults.standard.removeObject(forKey: fingerprintKey(id))
    }
    setStoredIDs([], for: eventID)
    result(nil)
  }

  private static func cancelAll(_ result: @escaping FlutterResult) {
    guard #available(iOS 26.0, *) else {
      result(nil)
      return
    }
    do {
      DailyAlarmRecords.cancelAll(
        try AlarmManager.shared.alarms.map(\.id),
        cancel: { try AlarmManager.shared.cancel(id: $0) },
        in: .standard
      )
      result(nil)
    } catch {
      result(FlutterError(code: "alarm_cancel_failed", message: error.localizedDescription, details: nil))
    }
  }

  @available(iOS 26.0, *)
  private static func stateName(_ state: AlarmManager.AuthorizationState) -> String {
    switch state {
    case .authorized: return "authorized"
    case .denied: return "denied"
    case .notDetermined: return "notDetermined"
    @unknown default: return "unsupported"
    }
  }

  private static func intValue(_ value: Any?) -> Int? {
    if let value = value as? Int { return value }
    if let value = value as? NSNumber { return value.intValue }
    return nil
  }

  private static func alarmID(for eventID: String) -> UUID {
    if let id = UUID(uuidString: eventID) {
      return id
    }
    var bytes = Array(SHA256.hash(data: Data(eventID.utf8)).prefix(16))
    bytes[6] = (bytes[6] & 0x0f) | 0x50
    bytes[8] = (bytes[8] & 0x3f) | 0x80
    return UUID(uuid: (
      bytes[0], bytes[1], bytes[2], bytes[3],
      bytes[4], bytes[5], bytes[6], bytes[7],
      bytes[8], bytes[9], bytes[10], bytes[11],
      bytes[12], bytes[13], bytes[14], bytes[15]
    ))
  }

  private static func int64Value(_ value: Any?) -> Int64? {
    if let value = value as? Int64 { return value }
    if let value = value as? Int { return Int64(value) }
    if let value = value as? NSNumber { return value.int64Value }
    return nil
  }
}

private final class DailyMapLauncher {
  static let channelName = "daily/map_launcher"

  static func register(with binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "openLocation",
            let arguments = call.arguments as? [String: Any],
            let location = arguments["location"] as? String,
            !location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        result(FlutterMethodNotImplemented)
        return
      }
      let labels = arguments["labels"] as? [String: String] ?? [:]
      DispatchQueue.main.async {
        open(location: location, labels: labels, result: result)
      }
    }
  }

  /// [labels] is the wording in the app language, sent by Dart.
  private static func open(
    location: String, labels: [String: String], result: @escaping FlutterResult
  ) {
    let candidates = installedCandidates(for: location, labels: labels)
    if candidates.count == 1, let candidate = candidates.first {
      open(candidate.url, fallbackLocation: location, result: result)
      return
    }
    guard candidates.count > 1, let presenter = topViewController() else {
      UIApplication.shared.open(webFallback(for: location), options: [:]) { success in
        result(success ? "handled" : "failed")
      }
      return
    }

    let alert = UIAlertController(title: labels["title"], message: location, preferredStyle: .actionSheet)
    for candidate in candidates {
      alert.addAction(UIAlertAction(title: candidate.title, style: .default) { _ in
        open(candidate.url, fallbackLocation: location, result: result)
      })
    }
    alert.addAction(UIAlertAction(title: labels["cancel"] ?? "OK", style: .cancel) { _ in result("handled") })
    if let popover = alert.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
      popover.permittedArrowDirections = []
    }
    presenter.present(alert, animated: true)
  }

  private static func open(_ url: URL, fallbackLocation: String, result: @escaping FlutterResult) {
    UIApplication.shared.open(url, options: [:]) { success in
      guard !success else {
        result("handled")
        return
      }
      UIApplication.shared.open(webFallback(for: fallbackLocation), options: [:]) { opened in
        result(opened ? "handled" : "failed")
      }
    }
  }

  private static func installedCandidates(
    for location: String, labels: [String: String]
  ) -> [(title: String, url: URL)] {
    [
      (labels["kakao"] ?? "KakaoMap", url("kakaomap", host: "search", queryName: "q", location: location)),
      (labels["naver"] ?? "NAVER Map", naverURL(for: location)),
      (labels["apple"] ?? "Apple Maps", url("maps", host: "", queryName: "q", location: location)),
    ].compactMap { title, url in
      guard let url = url, UIApplication.shared.canOpenURL(url) else { return nil }
      return (title, url)
    }
  }

  private static func url(_ scheme: String, host: String, queryName: String, location: String) -> URL? {
    var components = URLComponents()
    components.scheme = scheme
    components.host = host
    components.queryItems = [URLQueryItem(name: queryName, value: location)]
    return components.url
  }

  private static func naverURL(for location: String) -> URL? {
    var components = URLComponents()
    components.scheme = "nmap"
    components.host = "search"
    components.queryItems = [
      URLQueryItem(name: "query", value: location),
      URLQueryItem(name: "appname", value: "com.littlebit0.daily"),
    ]
    return components.url
  }

  private static func webFallback(for location: String) -> URL {
    var components = URLComponents(string: "https://maps.apple.com/")!
    components.queryItems = [URLQueryItem(name: "q", value: location)]
    return components.url!
  }

  private static func topViewController() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first { $0.isKeyWindow }
    var controller = window?.rootViewController
    while let presented = controller?.presentedViewController {
      controller = presented
    }
    return controller
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let googleOAuthSession = DailyGoogleOAuthSession()
  private var siriEventChangesBridge: DailySiriEventChangesBridge?
  private var wallpaperBridge: DailyWallpaperBridge?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    if #available(iOS 16.0, *) {
      DailyAppShortcuts.updateAppShortcutParameters()
    }
    if #available(iOS 18.0, *) {
      DailySiriSearchIndexer.scheduleRefresh()
    }
    let launched = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    if let registrar = registrar(forPlugin: "DailyNativeNotifications") {
      DailyNativeNotifications.register(with: registrar.messenger())
    }
    if let registrar = registrar(forPlugin: "DailyAlarmKit") {
      DailyAlarmKit.register(with: registrar.messenger())
    }
    if let registrar = registrar(forPlugin: "DailyGoogleOAuthSession") {
      googleOAuthSession.register(with: registrar.messenger())
    }
    if let registrar = registrar(forPlugin: "DailyMapLauncher") {
      DailyMapLauncher.register(with: registrar.messenger())
    }
    if let registrar = registrar(forPlugin: "DailyAppleWidgets") {
      DailyAppleWidgets.register(with: registrar.messenger())
    }
    if let registrar = registrar(forPlugin: "DailyWallpaper") {
      let bridge = DailyWallpaperBridge(binaryMessenger: registrar.messenger())
      wallpaperBridge = bridge
      registrar.addSceneDelegate(bridge)
    }
    if let registrar = registrar(forPlugin: "DailyCalendarImport") {
      DailyCalendarImport.register(with: registrar.messenger())
    }
    if let registrar = registrar(forPlugin: "DailySiriLogsBridge") {
      DailySiriLogsBridge.register(with: registrar.messenger())
    }
    if let registrar = registrar(forPlugin: "DailySiriEventChangesBridge") {
      siriEventChangesBridge = DailySiriEventChangesBridge(
        binaryMessenger: registrar.messenger()
      )
    }
    return launched
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    DailyLmsCookieStore.register(with: engineBridge.applicationRegistrar.messenger())
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }

  override func userNotificationCenter(_ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    if notification.request.identifier.hasPrefix(DailyWallpaperUpdateMonitor.notificationPrefix) {
      completionHandler([.banner, .list, .sound])
    } else {
      super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
    }
  }
}
