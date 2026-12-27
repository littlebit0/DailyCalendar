import CryptoKit
import Foundation

// Fake AlarmKit state: the production plan runs against it with an injected
// schedule failure (#924).
final class FakeAlarms {
  var alarms: [UUID: String] = [:]  // id -> fingerprint
  var stored = Set<UUID>()
  var failing = false
  var failAfter: Int?  // schedules that succeed before one fails
  struct Failure: Error {}

  func id(_ value: String) -> UUID {
    var bytes = [UInt8](repeating: 0, count: 16)
    for (index, byte) in value.utf8.enumerated() { bytes[index % 16] = bytes[index % 16] &* 31 &+ byte }
    return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                       bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
  }

  @discardableResult
  func run(_ times: [Int64], text: String, reconcile: Bool = false) async -> Bool {
    let plan = DailyAlarmPlan.make(
      eventID: "event", fireTimes: times, reconcile: reconcile,
      existing: Set(alarms.keys), stored: stored, now: Date(timeIntervalSince1970: 0),
      alarmID: id, fingerprint: { "\($0)|\(text)" }, storedFingerprint: { self.alarms[$0] }
    )
    do {
      _ = try await plan.apply(
        schedule: { alarm in
          if self.failing { throw Failure() }
          if let remaining = self.failAfter {
            if remaining == 0 { throw Failure() }
            self.failAfter = remaining - 1
          }
          precondition(self.alarms[alarm.id] == nil, "AlarmKit IDs are unique")
          self.alarms[alarm.id] = alarm.fingerprint
        },
        cancel: { self.alarms[$0] = nil },
        store: { self.stored = $0 }
      )
      return true
    } catch {
      return false
    }
  }

  var fingerprints: [String] { alarms.values.sorted() }
}

func check(_ condition: Bool, _ message: String) {
  if !condition { fatalError(message) }
}

/// Cancelling every alarm removes the records, unless an alarm is left (#1424).
func checkCancelAll() {
  let suite = "daily.alarm.records.test.\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let (first, second) = (UUID(), UUID())
  let records = ["daily.alarm.ids.event", "daily.alarm.source.\(first.uuidString)"]
  func fill() {
    defaults.set([first.uuidString], forKey: records[0])
    defaults.set("1000|a", forKey: records[1])
    defaults.set("kept", forKey: "daily.other")
  }
  func left() -> Int { records.filter { defaults.object(forKey: $0) != nil }.count }

  for alarms in [[first, second], []] {
    fill()
    var cancelled: [UUID] = []
    DailyAlarmRecords.cancelAll(alarms, cancel: { cancelled.append($0) }, in: defaults)
    check(cancelled == alarms, "every alarm is cancelled")
    check(left() == 0, "records are removed: \(alarms.count) alarms")
    check(defaults.string(forKey: "daily.other") == "kept", "other settings stay")
  }

  fill()
  var cancelled: [UUID] = []
  DailyAlarmRecords.cancelAll([first, second], cancel: {
    if $0 == first { throw FakeAlarms.Failure() }
    cancelled.append($0)
  }, in: defaults)
  check(cancelled == [second], "a failure does not stop the others")
  check(left() == 2, "records stay while an alarm is left")
  check(defaults.string(forKey: "daily.other") == "kept", "other settings stay after a failure")
}

/// Completing an event from the widget cancels that event's alarms only (#1351).
func checkCancelEvent() {
  let suite = "daily.alarm.records.test.\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let (first, second, other) = (UUID(), UUID(), UUID())
  DailyAlarmRecords.setStoredIDs([first, second], for: "done", in: defaults)
  DailyAlarmRecords.setStoredIDs([other], for: "other", in: defaults)
  for id in [first, second, other] {
    defaults.set("1000|a", forKey: DailyAlarmRecords.fingerprintKey(id))
  }

  var cancelled = Set<UUID>()
  DailyAlarmRecords.cancel(eventID: "done", cancel: {
    cancelled.insert($0)
    // AlarmKit throws for an alarm that has already fired.
    if $0 == first { throw FakeAlarms.Failure() }
  }, in: defaults)

  check(cancelled == [first, second, DailyAlarmRecords.alarmID(for: "done")], "every alarm of the event, 4.1.0 included")
  check(DailyAlarmRecords.storedIDs(for: "done", in: defaults).isEmpty, "the event's IDs are forgotten")
  check(defaults.string(forKey: DailyAlarmRecords.fingerprintKey(second)) == nil, "its fingerprints are forgotten")
  check(DailyAlarmRecords.storedIDs(for: "other", in: defaults) == [other], "another event keeps its alarm")
  check(defaults.string(forKey: DailyAlarmRecords.fingerprintKey(other)) != nil, "and its fingerprint")
}

@main
struct Main {
  static func main() async {
    checkCancelAll()
    checkCancelEvent()
    let fake = FakeAlarms()
    await fake.run([1000], text: "a")
    check(fake.fingerprints == ["1000|a"], "first schedule")

    // Changed time: a failed schedule keeps the previous alarm.
    fake.failing = true
    check(!(await fake.run([2000], text: "a")), "failure is reported")
    check(fake.fingerprints == ["1000|a"], "edit failure keeps the previous alarm")
    check(!(await fake.run([2000], text: "a", reconcile: true)), "reconcile failure is reported")
    check(fake.fingerprints == ["1000|a"], "reconcile failure keeps the previous alarm")

    // The next reconciliation schedules it again and removes the previous one.
    fake.failing = false
    await fake.run([2000], text: "a", reconcile: true)
    check(fake.fingerprints == ["2000|a"], "success cancels the previous alarm")
    check(fake.stored == Set(fake.alarms.keys), "stored IDs match")

    // Same time, changed text: the previous configuration survives a failure.
    fake.failing = true
    await fake.run([2000], text: "b")
    check(fake.fingerprints == ["2000|a"], "same-time failure keeps the previous alarm")
    fake.failing = false
    await fake.run([2000], text: "b")
    check(fake.fingerprints == ["2000|b"], "same-time success replaces the alarm")

    // Reconcile keeps an unchanged alarm under either ID (#104).
    fake.failing = true
    check(await fake.run([2000], text: "b", reconcile: true), "unchanged alarm is kept without scheduling")
    check(fake.fingerprints == ["2000|b"], "kept alarm remains")

    // A removed time is cancelled; a repeated schedule alternates the two IDs.
    fake.failing = false
    await fake.run([2000, 3000], text: "b", reconcile: true)
    check(fake.fingerprints == ["2000|b", "3000|b"], "second time added")
    await fake.run([2000], text: "b")
    await fake.run([2000], text: "b")
    check(fake.fingerprints == ["2000|b"], "repeated schedule leaves one alarm")

    // Several times: a later failure removes what this call added, so no
    // time has both its previous and its new alarm.
    await fake.run([2000, 3000], text: "b", reconcile: true)
    fake.failAfter = 1
    check(!(await fake.run([4000, 5000], text: "b")), "partial failure is reported")
    check(fake.fingerprints == ["2000|b", "3000|b"], "partial failure restores the previous set")
    check(fake.stored.isSuperset(of: fake.alarms.keys), "every remaining alarm stays stored after rollback")
    fake.failAfter = 1
    await fake.run([2000, 3000], text: "c")
    check(fake.fingerprints.count == 2 && Set(fake.fingerprints.map { $0.prefix(4) }).count == 2,
          "same-time partial failure leaves one alarm per time: \(fake.fingerprints)")
    fake.failAfter = nil
    await fake.run([2000, 3000], text: "c", reconcile: true)
    check(fake.fingerprints == ["2000|c", "3000|c"], "next reconciliation completes the change")

    // No future time: the previous alarms are removed.
    await fake.run([-1], text: "b")
    check(fake.alarms.isEmpty && fake.stored.isEmpty, "passed time clears alarms")
    print("iOS alarm replacement checks passed")
  }
}
