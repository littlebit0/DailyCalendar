import Foundation
import UserNotifications

enum DailyWidgetReminderCanceller {}

func check(_ condition: Bool, _ message: String) {
  if !condition {
    FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
    exit(1)
  }
}

@main
struct WidgetReminderMatchTest {
  static func main() throws {
    // nextTriggerDate() is nil for a past time, so use a future whole second.
    let at = (Int64(Date().timeIntervalSince1970) + 86_400) * 1000
    let atDate = Date(timeIntervalSince1970: Double(at) / 1000)
    // Same shape the app writes into the snapshot's pendingReminders.
    let json = "[[-34, \(at)], [-35, \(at + 3_600_000)]]"
    let targets = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [[Any]]

    // Matching id and time is cancelled.
    check(DailyWidgetReminderCanceller.matchingIdentifiers(
      targets: targets, pending: [("-34", atDate)]) == ["-34"], "matching request")
    // Within the 2-second tolerance still matches.
    check(DailyWidgetReminderCanceller.matchingIdentifiers(
      targets: targets, pending: [("-34", atDate.addingTimeInterval(1.5))]) == ["-34"], "tolerance")
    // Reused id now scheduled at another time belongs to another occurrence.
    check(DailyWidgetReminderCanceller.matchingIdentifiers(
      targets: targets, pending: [("-34", atDate.addingTimeInterval(86_400))]).isEmpty, "reused id")
    // Unrelated requests and requests without a date stay.
    check(DailyWidgetReminderCanceller.matchingIdentifiers(
      targets: targets, pending: [("-99", atDate), ("-34", nil), ("morning", atDate)]).isEmpty, "unrelated")
    // Only the snapshot's own targets go, from a mixed list.
    let mixed = DailyWidgetReminderCanceller.matchingIdentifiers(
      targets: targets,
      pending: [("-34", atDate), ("-35", atDate.addingTimeInterval(3_600)), ("-36", atDate)])
    check(mixed == ["-34", "-35"], "mixed list \(mixed)")
    // Malformed targets are ignored.
    check(DailyWidgetReminderCanceller.matchingIdentifiers(
      targets: [["x", at], [-34]], pending: [("-34", atDate)]).isEmpty, "malformed")

    // macOS: time-interval trigger with scheduledAtMillis in userInfo.
    let macContent = UNMutableNotificationContent()
    macContent.userInfo = ["scheduledAtMillis": NSNumber(value: at)]
    let macRequest = UNNotificationRequest(
      identifier: "-34", content: macContent,
      trigger: UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false))
    check(DailyWidgetReminderCanceller.fireDate(macRequest) == atDate, "macOS scheduledAtMillis")
    // A time-interval trigger without the stored time has no reliable date.
    let bare = UNNotificationRequest(
      identifier: "-34", content: UNMutableNotificationContent(),
      trigger: UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false))
    check(DailyWidgetReminderCanceller.fireDate(bare) == nil, "time interval without stored time")

    // iOS: calendar trigger built the way flutter_local_notifications does.
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
    var components = calendar.dateComponents(
      [.year, .month, .day, .hour, .minute, .second], from: atDate)
    components.timeZone = calendar.timeZone
    let iosRequest = UNNotificationRequest(
      identifier: "-34", content: UNMutableNotificationContent(),
      trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
    let iosDate = DailyWidgetReminderCanceller.fireDate(iosRequest)
    check(iosDate == atDate, "iOS calendar trigger \(String(describing: iosDate))")
    check(DailyWidgetReminderCanceller.matchingIdentifiers(
      targets: targets, pending: [(iosRequest.identifier, iosDate)]) == ["-34"], "iOS end to end")

    // Alarms of the completed event only, with the 4.1.0 name as well (#1351).
    let alarms = DailyWidgetReminderCanceller.alarmIdentifiers(eventId: "a", requests: [
      ("daily-event-alarm-a", nil), ("daily-event-alarm-a#\(at)", "a"),
      ("daily-event-alarm-ab", "ab"), ("daily-event-alarm-b#\(at)", "b"),
      ("-34", nil), ("other", "a"),
    ])
    check(alarms == ["daily-event-alarm-a", "daily-event-alarm-a#\(at)"], "alarms \(alarms)")
    print("widget reminder match: ok")
  }
}
