import Foundation
import SQLite3
let dailySQLiteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
let testURL = URL(fileURLWithPath: CommandLine.arguments[1])
var deviceCalendarID: Calendar.Identifier?
var deviceCalendar: Calendar { deviceCalendarID.map { Calendar(identifier: $0) } ?? Calendar.current }
enum DailySiriError: Error { case databaseUnavailable, eventNotFound, ambiguousEvent, occurrenceRequired, invalidTime, invalidReminder, lmsOriginalReadOnly, updateRequired }
struct DailySiriCategory { let id: String; var label = "label"; let colorValue: Int64; var locked = false }
enum DailySiriUpdateRequirement { static var isActive = false }
enum DailySiriText {
  static func recurrenceScope(title: String, start: Date, entireSeries: Bool) -> String { "scope" }
}
var testHolidays: [DailySiriEvent] = []
enum DailyKoreanHolidayService {
  static func events(from: Date, to: Date) -> [DailySiriEvent] { testHolidays }
  static func search(_ text: String, from: Date, to: Date) -> [DailySiriEvent] { [] }
}
enum DailySiriSearchIndexer { static func scheduleRefresh() {} }
enum DailySiriEventChangeSignal {
  static var changes: [(String, String)] = []
  static func post(eventID: String, action: String, reminderMinutesBefore: [Int]) { changes.append((eventID, action)) }
}
func sql(_ text: String) throws {
  var db: OpaquePointer?
  assert(sqlite3_open(testURL.path, &db) == SQLITE_OK)
  defer { sqlite3_close(db) }
  guard sqlite3_exec(db, text, nil, nil, nil) == SQLITE_OK else {
    fatalError(String(cString: sqlite3_errmsg(db)))
  }
}
func verify(_ condition: @autoclosure () throws -> Bool) {
  do { let value = try condition(); assert(value) } catch { fatalError("unexpected error: \(error)") }
}
func rejected(_ operation: () throws -> Void) {
  do { try operation(); fatalError("mutation must fail") } catch {}
}
try sql("""
CREATE TABLE event_records (
 id TEXT PRIMARY KEY, title TEXT, memo TEXT, location TEXT, url TEXT, weather TEXT,
 lms_metadata TEXT, start_at INTEGER, end_at INTEGER, all_day INTEGER,
 category TEXT, color_value INTEGER, reminder_minutes_before INTEGER,
 reminder_minutes_before_list TEXT DEFAULT '[]', recurrence_frequency TEXT DEFAULT 'none',
 recurrence_interval INTEGER DEFAULT 1, recurrence_until INTEGER, recurrence_count INTEGER,
 recurrence_excluded_dates TEXT DEFAULT '[]', created_at INTEGER, updated_at INTEGER,
 deleted_at INTEGER, sync_timestamp_details TEXT, device_id TEXT, sync_status TEXT,
 show_dday INTEGER DEFAULT 0, completed INTEGER DEFAULT 0, alarm_enabled INTEGER DEFAULT 0,
 all_day_alarm_minutes INTEGER DEFAULT 540
);
""")
let start = Date(timeIntervalSince1970: 1792195200)
let base = try DailySiriDatabase.add(title: "same title", startAt: start, endAt: start.addingTimeInterval(3600),
  allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: "room", memo: "keep")
try sql("UPDATE event_records SET recurrence_frequency='daily', recurrence_count=5, completed=1 WHERE id='\(base.id)'")
let second = Calendar.current.date(byAdding: .day, value: 1, to: start)!
let third = Calendar.current.date(byAdding: .day, value: 2, to: start)!
let secondID = DailySiriOccurrenceIdentity.make(sourceID: base.id, start: second)
let thirdID = DailySiriOccurrenceIdentity.make(sourceID: base.id, start: third)
assert(secondID != thirdID)
verify(try DailySiriDatabase.events(withIDs: [secondID]).first!.startAt == second)
let allEdited = try DailySiriDatabase.update(id: secondID, newTitle: "same title", newStartAt: nil, newEndAt: nil, entireSeries: true)
assert(allEdited.startAt == start)
verify(try DailySiriDatabase.events(withIDs: [base.id]).first!.startAt == start)
let updated = try DailySiriDatabase.update(id: secondID, newTitle: "detached", newStartAt: second.addingTimeInterval(1800), newEndAt: nil)
assert(updated.id != base.id && updated.recurrenceFrequency == "none")
verify(try DailySiriDatabase.events(withIDs: [secondID]).isEmpty)
verify(try DailySiriDatabase.events(withIDs: [thirdID]).count == 1)
verify(try DailySiriDatabase.events(withIDs: [base.id]).first!.title == "same title")
verify(try DailySiriDatabase.events(withIDs: [updated.id]).first!.memo == "keep")
// #387: wallpaper completion resolves expanded occurrence ids to their stored source row.
let openSeries = try DailySiriDatabase.add(title: "open series", startAt: start, endAt: start.addingTimeInterval(3600),
  allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
try sql("UPDATE event_records SET recurrence_frequency='daily', recurrence_count=5 WHERE id='\(openSeries.id)'")
let openSingle = try DailySiriDatabase.add(title: "open single", startAt: start, endAt: start.addingTimeInterval(3600),
  allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
let doneSingle = try DailySiriDatabase.add(title: "done single", startAt: start, endAt: start.addingTimeInterval(3600),
  allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
try sql("UPDATE event_records SET completed=1 WHERE id='\(doneSingle.id)'")
let completedIDs = try DailySiriDatabase.completedSourceIDs()
let window = try DailySiriDatabase.events(from: start, to: start.addingTimeInterval(5 * 86400))
func occurrences(of id: String) -> [DailySiriEvent] {
  window.filter { DailySiriOccurrenceIdentity.parse($0.id)?.sourceID == id || $0.id == id }
}
func done(_ event: DailySiriEvent) -> Bool { DailySiriDatabase.isCompleted(event.id, completedSourceIDs: completedIDs) }
let doneSeries = occurrences(of: base.id)
assert(doneSeries.count == 4 && doneSeries.allSatisfy(done), "completed series: \(doneSeries.map(done))")
assert(occurrences(of: updated.id).count == 1 && occurrences(of: updated.id).allSatisfy(done))
assert(occurrences(of: openSeries.id).count == 5 && !occurrences(of: openSeries.id).contains(where: done))
assert(occurrences(of: openSingle.id).count == 1 && !occurrences(of: openSingle.id).contains(where: done))
assert(occurrences(of: doneSingle.id).count == 1 && occurrences(of: doneSingle.id).allSatisfy(done))
// Completing only the detached occurrence must not complete the open series it came from.
assert(!DailySiriDatabase.isCompleted(DailySiriOccurrenceIdentity.make(sourceID: openSeries.id, start: second), completedSourceIDs: [updated.id]))
rejected { _ = try DailySiriDatabase.delete(id: secondID) }
let countBefore = DailySiriEventChangeSignal.changes.count
try sql("CREATE TRIGGER fail_clone BEFORE INSERT ON event_records BEGIN SELECT RAISE(ABORT, 'fail clone'); END")
rejected { _ = try DailySiriDatabase.update(id: thirdID, newTitle: "failed", newStartAt: nil, newEndAt: nil) }
verify(try DailySiriDatabase.events(withIDs: [thirdID]).count == 1)
assert(DailySiriEventChangeSignal.changes.count == countBefore)
try sql("DROP TRIGGER fail_clone")
// #927: a series found by name is its stored row; "this occurrence only" must
// not fall back to the first occurrence.
let named = try DailySiriDatabase.events(withIDs: [base.id]).first!
func needsOccurrence(_ operation: () throws -> Void) {
  do { try operation(); fatalError("series row must need an occurrence") } catch DailySiriError.occurrenceRequired {} catch { fatalError("unexpected error: \(error)") }
}
let rowsBefore = try DailySiriDatabase.searchEditable("").count
needsOccurrence { _ = try DailySiriDatabase.delete(id: named.id) }
needsOccurrence { _ = try DailySiriDatabase.update(id: named.id, newTitle: "first", newStartAt: nil, newEndAt: nil) }
needsOccurrence { _ = try DailySiriDatabase.mutationScopeLabel(id: named.id, entireSeries: false) }
verify(try DailySiriDatabase.mutationScopeLabel(id: named.id, entireSeries: true) == "scope")
verify(try DailySiriDatabase.mutationScopeLabel(id: thirdID, entireSeries: false) == "scope")
verify(try DailySiriDatabase.events(withIDs: [base.id]).first!.recurrenceExcludedDates.count == 1)
verify(try DailySiriDatabase.searchEditable("").count == rowsBefore)
assert(DailySiriEventChangeSignal.changes.count == countBefore)
_ = try DailySiriDatabase.delete(id: thirdID)
verify(try DailySiriDatabase.events(withIDs: [thirdID]).isEmpty)
verify(try DailySiriDatabase.events(withIDs: [base.id]).count == 1)
_ = try DailySiriDatabase.delete(id: base.id, entireSeries: true)
verify(try DailySiriDatabase.events(withIDs: [base.id]).isEmpty)
verify(try DailySiriDatabase.events(withIDs: [updated.id]).count == 1)
assert(DailySiriOccurrenceIdentity.parse("daily-occurrence:bad:not-a-number") == nil)
print("Siri occurrence mutation checks passed")

try sql("ALTER TABLE event_records ADD COLUMN recurrence_anchor_day INTEGER")
let fixtures = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))) as! [[String: Any]]
let formatter = DateFormatter()
formatter.locale = Locale(identifier: "en_US_POSIX")
formatter.dateFormat = "yyyy-MM-dd"
func fixtureDate(_ value: String) -> Date { Calendar.current.date(byAdding: .hour, value: 9, to: formatter.date(from: value)!)! }
for item in fixtures {
  let name = item["name"] as! String
  let date = fixtureDate(item["start"] as! String)
  let event = try DailySiriDatabase.add(title: name, startAt: date, endAt: date.addingTimeInterval(3600), allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
  let until = (item["until"] as? String).map { String(Int64(fixtureDate($0).timeIntervalSince1970)) } ?? "NULL"
  let anchor = (item["anchorDay"] as? Int).map(String.init) ?? "NULL"
  let exclusions = String(data: try JSONSerialization.data(withJSONObject: item["excluded"] as? [String] ?? []), encoding: .utf8)!
  try sql("UPDATE event_records SET recurrence_frequency='\(item["frequency"]!)', recurrence_interval=\(item["interval"]!), recurrence_count=\(item["count"]!), recurrence_until=\(until), recurrence_anchor_day=\(anchor), recurrence_excluded_dates='\(exclusions)' WHERE id='\(event.id)'")
  let from = Calendar.current.startOfDay(for: fixtureDate(item["rangeStart"] as? String ?? item["start"] as! String))
  let to = fixtureDate(item["rangeEnd"] as? String ?? "2030-01-01")
  let actual = try DailySiriDatabase.events(from: from, to: to).filter { DailySiriOccurrenceIdentity.parse($0.id)?.sourceID == event.id || $0.id == event.id }.map { formatter.string(from: $0.startAt) }
  assert(actual == item["expected"] as! [String], "fixture \(name): \(actual)")
  if name == "split" {
    _ = try DailySiriDatabase.update(id: event.id, newTitle: nil, newStartAt: fixtureDate("2025-02-27"), newEndAt: nil, entireSeries: true)
    verify(try DailySiriDatabase.events(withIDs: [event.id]).first!.recurrenceAnchorDay == nil)
  }
}
print("Shared recurrence anchor fixtures passed")

// #100: weekday / month-position conditions, from the same fixture the Dart tests use.
try sql("ALTER TABLE event_records ADD COLUMN recurrence_details TEXT")
let detailFixtures = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]))) as! [[String: Any]]
for item in detailFixtures {
  let name = item["name"] as! String
  let date = fixtureDate(item["start"] as! String)
  let event = try DailySiriDatabase.add(title: name, startAt: date, endAt: date.addingTimeInterval(3600), allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
  let until = (item["until"] as? String).map { String(Int64(fixtureDate($0).timeIntervalSince1970)) } ?? "NULL"
  let count = (item["count"] as? Int).map(String.init) ?? "NULL"
  var details: [String: Any] = [:]
  for key in ["byDay", "byMonthDay", "byMonth", "bySetPos", "weekStart"] where item[key] != nil { details[key] = item[key] }
  let detailsJSON = String(data: try JSONSerialization.data(withJSONObject: details), encoding: .utf8)!
  let exclusions = String(data: try JSONSerialization.data(withJSONObject: item["excluded"] as? [String] ?? []), encoding: .utf8)!
  try sql("UPDATE event_records SET recurrence_frequency='\(item["frequency"]!)', recurrence_interval=\(item["interval"]!), recurrence_count=\(count), recurrence_until=\(until), recurrence_details='\(detailsJSON)', recurrence_excluded_dates='\(exclusions)' WHERE id='\(event.id)'")
  let from = Calendar.current.startOfDay(for: fixtureDate(item["rangeStart"] as! String))
  let to = fixtureDate(item["rangeEnd"] as! String)
  let actual = try DailySiriDatabase.events(from: from, to: to)
    .filter { DailySiriOccurrenceIdentity.parse($0.id)?.sourceID == event.id || $0.id == event.id }
    .map { formatter.string(from: $0.startAt) }
  if actual != item["expected"] as! [String] { fatalError("detail fixture \(name): expected \(item["expected"]!), got \(actual)") }
}
print("Siri recurrence detail fixtures passed")

// #930: "entire series" edits, from the same fixture as the Dart all-occurrences edit.
let seriesFixtures = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[4]))) as! [[String: Any]]
let stamp = DateFormatter()
stamp.locale = Locale(identifier: "en_US_POSIX")
stamp.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
for item in seriesFixtures {
  let name = item["name"] as! String
  let seriesStart = stamp.date(from: item["start"] as! String)!
  let event = try DailySiriDatabase.add(title: name, startAt: seriesStart, endAt: seriesStart.addingTimeInterval(3600), allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
  var details: [String: Any] = [:]
  for key in ["byDay", "byMonthDay", "byMonth", "bySetPos", "weekStart"] where item[key] != nil { details[key] = item[key] }
  let detailsSQL = details.isEmpty ? "NULL" : "'" + String(data: try JSONSerialization.data(withJSONObject: details), encoding: .utf8)! + "'"
  let until = (item["until"] as? String).map { String(Int64(formatter.date(from: $0)!.timeIntervalSince1970)) } ?? "NULL"
  let anchor = (item["anchorDay"] as? Int).map(String.init) ?? "NULL"
  let exclusions = String(data: try JSONSerialization.data(withJSONObject: item["excluded"] as? [String] ?? []), encoding: .utf8)!
  try sql("UPDATE event_records SET recurrence_frequency='\(item["frequency"]!)', recurrence_interval=\(item["interval"]!), recurrence_until=\(until), recurrence_anchor_day=\(anchor), recurrence_details=\(detailsSQL), recurrence_excluded_dates='\(exclusions)' WHERE id='\(event.id)'")
  let occurrence = stamp.date(from: item["occurrence"] as! String)!
  let target = occurrence == seriesStart ? event.id : DailySiriOccurrenceIdentity.make(sourceID: event.id, start: occurrence)
  guard try DailySiriDatabase.events(withIDs: [target]).count == 1 else { fatalError("series fixture \(name): occurrence not found") }
  let returned = try DailySiriDatabase.update(
    id: target, newTitle: nil, newStartAt: stamp.date(from: item["newStart"] as! String)!,
    newEndAt: stamp.date(from: item["newEnd"] as! String)!, entireSeries: true
  )
  let stored = try DailySiriDatabase.events(withIDs: [event.id]).first!
  let expected = item["expected"] as! [String: Any]
  for (label, saved) in [("stored", stored), ("returned", returned)] {
    let savedDetails = (saved.recurrenceDetails?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    var actual: [String: Any] = [
      "start": stamp.string(from: saved.startAt), "end": stamp.string(from: saved.endAt),
    ]
    if let until = saved.recurrenceUntil { actual["until"] = formatter.string(from: until) }
    if let anchorDay = saved.recurrenceAnchorDay { actual["anchorDay"] = anchorDay }
    if !saved.recurrenceExcludedDates.isEmpty { actual["excluded"] = saved.recurrenceExcludedDates.sorted() }
    for key in ["byDay", "byMonthDay", "byMonth", "bySetPos", "weekStart"] { actual[key] = savedDetails[key] }
    if !NSDictionary(dictionary: actual).isEqual(to: expected) {
      fatalError("series fixture \(name) \(label): expected \(expected), got \(actual)")
    }
    if saved.recurrenceFrequency != item["frequency"] as! String { fatalError("series fixture \(name): frequency changed") }
  }
}

// An all-day series keeps its calendar days when the edited occurrence
// crosses a daylight-saving change that the series start does not.
let savedZone = NSTimeZone.default
NSTimeZone.default = TimeZone(identifier: "America/New_York")!
do {
  let zoned = Calendar.current
  func day(_ month: Int, _ day: Int) -> Date { zoned.date(from: DateComponents(year: 2026, month: month, day: day))! }
  assert(day(3, 10).timeIntervalSince(day(3, 8)) == 47 * 3600, "the occurrence must cross the DST change")
  let allDay = try DailySiriDatabase.add(title: "all-day dst", startAt: day(2, 1), endAt: day(2, 3), allDay: true, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
  try sql("UPDATE event_records SET recurrence_frequency='weekly' WHERE id='\(allDay.id)'")
  let crossing = DailySiriOccurrenceIdentity.make(sourceID: allDay.id, start: day(3, 8))
  guard try DailySiriDatabase.events(withIDs: [crossing]).count == 1 else { fatalError("all-day occurrence not found") }
  _ = try DailySiriDatabase.update(id: crossing, newTitle: nil, newStartAt: day(3, 8), newEndAt: day(3, 10), entireSeries: true)
  let saved = try DailySiriDatabase.events(withIDs: [allDay.id]).first!
  if saved.startAt != day(2, 1) || saved.endAt != day(2, 3) { fatalError("all-day DST span: \(saved.startAt) ... \(saved.endAt)") }

  // #1349: editing or moving only that occurrence keeps its two days too.
  let moving = DailySiriOccurrenceIdentity.make(sourceID: allDay.id, start: day(3, 8))
  let shown = try DailySiriDatabase.events(withIDs: [moving]).first!
  if shown.endAt != day(3, 10) { fatalError("all-day DST occurrence: \(shown.startAt) ... \(shown.endAt)") }
  let detached = try DailySiriDatabase.update(id: moving, newTitle: nil, newStartAt: day(3, 11), newEndAt: nil)
  let storedDetached = try DailySiriDatabase.events(withIDs: [detached.id]).first!
  for event in [detached, storedDetached] where event.startAt != day(3, 11) || event.endAt != day(3, 13) {
    fatalError("moved all-day DST occurrence: \(event.startAt) ... \(event.endAt)")
  }

  // A timed series turned into an all-day one: the start still has its time
  // of day, and the span is counted between dates, not from 09:00.
  let nine = day(2, 1).addingTimeInterval(9 * 3600)
  let timed = try DailySiriDatabase.add(title: "timed to all-day", startAt: nine, endAt: nine.addingTimeInterval(3600), allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
  try sql("UPDATE event_records SET recurrence_frequency='weekly' WHERE id='\(timed.id)'")
  let converted = try DailySiriDatabase.update(id: timed.id, newTitle: nil, newStartAt: nine, newEndAt: day(2, 3), newAllDay: true, entireSeries: true)
  let storedConverted = try DailySiriDatabase.events(withIDs: [timed.id]).first!
  for event in [converted, storedConverted] where event.endAt != day(2, 3) || !event.allDay {
    fatalError("timed to all-day span: \(event.startAt) ... \(event.endAt)")
  }
}
NSTimeZone.default = savedZone
print("Siri entire-series edit fixtures passed")

// #1478: an all-day occurrence ends at the midnight after its last day, however
// long its days or the first occurrence's days are.
func checkAllDaySeries(_ zone: String, first: (Int, Int, Int), length: Int = 1, _ days: [(Int, Int, Int)]) throws {
  NSTimeZone.default = TimeZone(identifier: zone)!
  defer { NSTimeZone.default = savedZone }
  let calendar = DailySiriCalendar.gregorian
  func day(_ value: (Int, Int, Int), plus offset: Int = 0) -> Date {
    calendar.startOfDay(for: calendar.date(from: DateComponents(year: value.0, month: value.1, day: value.2 + offset, hour: 12))!)
  }
  let event = try DailySiriDatabase.add(title: "all-day \(zone)", startAt: day(first), endAt: day(first, plus: length), allDay: true,
    category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
  try sql("UPDATE event_records SET recurrence_frequency='weekly' WHERE id='\(event.id)'")
  func shown(_ from: Date, _ to: Date) throws -> [DailySiriEvent] {
    try DailySiriDatabase.events(from: from, to: to).filter { DailySiriOccurrenceIdentity.parse($0.id)?.sourceID == event.id }
  }
  for value in days {
    let found = try shown(day(value), day(value, plus: length))
    guard found.count == 1, found[0].startAt == day(value), found[0].endAt == day(value, plus: length) else {
      fatalError("\(zone) \(value): \(found.map { ($0.startAt, $0.endAt) })")
    }
    if try !shown(day(value, plus: length), day(value, plus: length + 1)).isEmpty { fatalError("\(zone) \(value): shown the day after") }
  }
  try sql("DELETE FROM event_records WHERE id='\(event.id)'")
}
try checkAllDaySeries("America/New_York", first: (2026, 3, 1), [(2026, 3, 8), (2026, 3, 15), (2026, 11, 1)])
try checkAllDaySeries("America/New_York", first: (2026, 3, 8), [(2026, 3, 8), (2026, 3, 15), (2026, 11, 1)])
try checkAllDaySeries("America/New_York", first: (2026, 11, 1), [(2026, 11, 1), (2026, 11, 8), (2026, 11, 15), (2027, 3, 14)])
try checkAllDaySeries("America/New_York", first: (2026, 10, 31), length: 3, [(2026, 10, 31), (2026, 11, 7), (2027, 3, 13)])
try checkAllDaySeries("Asia/Seoul", first: (2026, 3, 1), length: 2, [(2026, 3, 8), (2026, 11, 1)])
// Daylight saving starts at midnight there, so that Sunday begins at 01:00.
try checkAllDaySeries("America/Santiago", first: (2027, 8, 29), [(2027, 9, 5), (2027, 9, 12)])
print("Siri all-day daylight saving checks passed")

// #1496: in Chile 2027-09-05 begins at 01:00. A whole series moved by a day from
// or to that date moves by a day, and keeps its length.
do {
  NSTimeZone.default = TimeZone(identifier: "America/Santiago")!
  defer { NSTimeZone.default = savedZone }
  let calendar = DailySiriCalendar.gregorian
  func day(_ month: Int, _ day: Int) -> Date {
    calendar.startOfDay(for: calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: 12))!)
  }
  func moved(first: Date, length: Int, from: Date, to: Date) throws -> (Date, Date) {
    let event = try DailySiriDatabase.add(title: "santiago", startAt: first, endAt: DailySiriCalendar.shift(first, days: length), allDay: true,
      category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
    try sql("UPDATE event_records SET recurrence_frequency='weekly' WHERE id='\(event.id)'")
    let id = DailySiriOccurrenceIdentity.make(sourceID: event.id, start: from)
    _ = try DailySiriDatabase.update(id: id, newTitle: nil, newStartAt: to, newEndAt: nil, entireSeries: true)
    let saved = try DailySiriDatabase.events(withIDs: [event.id]).first!
    try sql("DELETE FROM event_records WHERE id='\(event.id)'")
    return (saved.startAt, saved.endAt)
  }
  for (first, length, from, to, expected) in [
    (day(8, 29), 1, day(9, 5), day(9, 6), day(8, 30)),
    (day(8, 29), 1, day(9, 12), day(9, 13), day(8, 30)),
    (day(8, 29), 1, day(9, 12), day(9, 5), day(8, 22)),
    (day(9, 5), 2, day(9, 5), day(9, 6), day(9, 6)),
    (day(9, 6), 2, day(9, 6), day(9, 5), day(9, 5)),
  ] {
    let result = try moved(first: first, length: length, from: from, to: to)
    if result != (expected, DailySiriCalendar.shift(expected, days: length)) {
      fatalError("\(first) moved from \(from) to \(to): \(result)")
    }
  }
}
print("Siri midnight daylight saving checks passed")

// #1343: the end date picked in Shortcuts is the last day of an all-day event.
do {
  func picked(_ day: Int, _ hour: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
  }
  let category = DailySiriCategory(id: "basic", colorValue: 1)
  let other = try DailySiriDatabase.add(title: "picked end update", startAt: picked(1, 9), endAt: picked(1, 10),
    allDay: false, category: category, location: nil, memo: nil)
  for (from, to, end) in [
    (picked(25, 9), picked(27, 9), picked(28, 0)), (picked(25, 0), picked(27, 0), picked(28, 0)),
    (picked(25, 0), picked(25, 0), picked(26, 0)), (picked(25, 9), picked(25, 18), picked(26, 0)),
  ] {
    let start = Calendar.current.startOfDay(for: from)
    let added = try DailySiriDatabase.add(title: "picked end", startAt: start,
      endAt: DailySiriDatabase.allDayEnd(including: to), allDay: true, category: category, location: nil, memo: nil)
    let updated = try DailySiriDatabase.update(id: other.id, newTitle: nil, newStartAt: start,
      newEndAt: DailySiriDatabase.allDayEnd(including: to), newAllDay: true)
    for id in [added.id, updated.id] {
      let stored = try DailySiriDatabase.events(withIDs: [id]).first!
      if stored.startAt != picked(25, 0) || stored.endAt != end { fatalError("picked all-day end: \(stored.startAt) ... \(stored.endAt)") }
    }
  }
  rejected {
    _ = try DailySiriDatabase.add(title: "end before start", startAt: picked(25, 0),
      endAt: DailySiriDatabase.allDayEnd(including: picked(24, 9)), allDay: true, category: category, location: nil, memo: nil)
  }
}

// #1495: a device calendar that counts other years must not change stored days.
for identifier in [nil, .buddhist, .japanese, .republicOfChina, .islamicUmmAlQura] as [Calendar.Identifier?] {
  deviceCalendarID = identifier
  let gregorian = Calendar(identifier: .gregorian)
  func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: 9))!
  }
  func series(_ start: Date, _ frequency: String, excluded: String) throws -> String {
    let event = try DailySiriDatabase.add(title: "device calendar", startAt: start, endAt: start.addingTimeInterval(3600),
      allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
    try sql("UPDATE event_records SET recurrence_frequency='\(frequency)', recurrence_count=4, recurrence_excluded_dates='\(excluded)' WHERE id='\(event.id)'")
    return event.id
  }
  func shown(_ id: String) throws -> [Date] {
    try DailySiriDatabase.events(from: day(2027, 2, 1), to: day(2027, 5, 1))
      .filter { DailySiriOccurrenceIdentity.parse($0.id)?.sourceID == id }.map(\.startAt)
  }
  // The app deleted the 3rd; Siri deletes the 2nd and edits the 4th.
  let daily = try series(day(2027, 3, 1), "daily", excluded: "[\"2027-03-03\"]")
  verify(try shown(daily) == [day(2027, 3, 1), day(2027, 3, 2), day(2027, 3, 4)])
  _ = try DailySiriDatabase.delete(id: DailySiriOccurrenceIdentity.make(sourceID: daily, start: day(2027, 3, 2)))
  _ = try DailySiriDatabase.update(id: DailySiriOccurrenceIdentity.make(sourceID: daily, start: day(2027, 3, 4)),
    newTitle: "edited", newStartAt: nil, newEndAt: nil)
  verify(try shown(daily) == [day(2027, 3, 1)])
  let stored = try DailySiriDatabase.events(withIDs: [daily]).first!.recurrenceExcludedDates.sorted()
  if stored != ["2027-03-02", "2027-03-03", "2027-03-04"] { fatalError("\(String(describing: identifier)): \(stored)") }
  let leap = try series(day(2028, 2, 26), "daily", excluded: "[\"2028-02-28\"]")
  _ = try DailySiriDatabase.update(id: leap, newTitle: nil, newStartAt: day(2028, 2, 27), newEndAt: nil, entireSeries: true)
  let moved = try DailySiriDatabase.events(withIDs: [leap]).first!.recurrenceExcludedDates
  if moved != ["2028-02-29"] { fatalError("\(String(describing: identifier)): \(moved)") }
}
deviceCalendarID = nil
print("Siri device calendar checks passed")

// #1475: D-days are the occurrences nearest to today, not the oldest rows.
do {
  func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
    Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
  }
  let category = DailySiriCategory(id: "basic", colorValue: 1)
  func dday(_ title: String, _ start: Date, repeats: String? = nil, until: Date? = nil) throws {
    let event = try DailySiriDatabase.add(title: title, startAt: start, endAt: start.addingTimeInterval(3600),
      allDay: false, category: category, location: nil, memo: nil, showDday: true)
    if let repeats {
      let limit = until.map { String(Int64($0.timeIntervalSince1970)) } ?? "NULL"
      try sql("UPDATE event_records SET recurrence_frequency='\(repeats)', recurrence_until=\(limit) WHERE id='\(event.id)'")
    }
  }
  let now = day(2026, 12, 25, 15)
  verify(try DailySiriDatabase.ddayEvents(now: now).isEmpty)
  try dday("birthday", day(2024, 1, 5, 9), repeats: "yearly")
  try dday("ended", day(2026, 12, 1, 9), repeats: "daily", until: day(2026, 12, 20))
  for index in 1...10 { try dday("past \(index)", day(2026, 11, index, 9)) }
  try dday("exam", day(2027, 1, 1, 9))
  try dday("today", day(2026, 12, 25, 9))
  let shown = try DailySiriDatabase.ddayEvents(now: now)
  assert(shown.count == 10)
  if shown.prefix(5).map(\.title) != ["today", "ended", "exam", "birthday", "past 10"] { fatalError("\(shown.map(\.title))") }
  assert(shown[1].startAt == day(2026, 12, 20, 9) && shown[3].startAt == day(2027, 1, 5, 9))
}
print("Siri D-day checks passed")

// #1476: search and suggestions start with today, not with the oldest event.
do {
  func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9) -> Date {
    Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
  }
  func add(_ title: String, _ start: Date, daily: Bool = false) throws -> String {
    let event = try DailySiriDatabase.add(title: title, startAt: start, endAt: start.addingTimeInterval(3600),
      allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
    if daily { try sql("UPDATE event_records SET recurrence_frequency='daily' WHERE id='\(event.id)'") }
    return event.id
  }
  // Without the endless series of the earlier checks.
  try sql("UPDATE event_records SET deleted_at = 1 WHERE deleted_at IS NULL")
  let now = day(2045, 12, 25, 15)
  for index in 1...12 { _ = try add("sync meeting", day(2045, 11, index)) }
  let tomorrow = try add("sync meeting tomorrow", day(2045, 12, 26))
  let laterToday = try add("sync meeting today", day(2045, 12, 25))
  let found = try DailySiriDatabase.searchEditable("sync meeting", now: now)
  assert(found.count == 10 && found.prefix(2).map(\.id) == [laterToday, tomorrow])
  assert(found[2].startAt == day(2045, 11, 12) && found[9].startAt == day(2045, 11, 5))

  let standup = try add("standup", day(2045, 11, 1), daily: true)
  let other = try add("other daily", day(2045, 11, 1), daily: true)
  let review = try add("yearly review", day(2046, 3, 2))
  let suggested = try DailySiriDatabase.suggestedEvents(now: now)
  assert(suggested.allSatisfy { $0.endAt > day(2045, 12, 25, 0) })
  assert(suggested.contains { $0.id == review } && suggested.contains { $0.id == tomorrow })
  for series in [standup, other] {
    assert(suggested.filter { DailySiriOccurrenceIdentity.parse($0.id)?.sourceID == series }.count == 3)
  }

  // A series is found as its next occurrence, and only that one changes.
  let match = try DailySiriDatabase.uniqueMatch("standup", now: now)!
  assert(match.startAt == day(2045, 12, 25) && DailySiriOccurrenceIdentity.parse(match.id)?.sourceID == standup)
  _ = try DailySiriDatabase.update(id: match.id, newTitle: "standup moved", newStartAt: day(2045, 12, 25, 11), newEndAt: nil)
  verify(try DailySiriDatabase.events(withIDs: [standup]).first!.recurrenceExcludedDates == ["2045-12-25"])
  verify(try DailySiriDatabase.uniqueMatch("standup", now: now)!.startAt == day(2045, 12, 26))

  // The old "counsel" is not chosen while another one lies past the tenth match.
  _ = try add("counsel", day(2045, 6, 1))
  for index in 1...9 { _ = try add("counsel prep", day(2045, 7, index)) }
  _ = try add("counsel", day(2045, 12, 26))
  verify(try DailySiriDatabase.uniqueMatch("counsel", now: now) == nil)
  verify(try DailySiriDatabase.uniqueMatch("yearly review", now: now)?.id == review)
}
print("Siri search checks passed")

// #1418: an assignment due at 00:00 starts and ends then. It belongs to its due
// day only, and an event that ends at 00:00 stays on the day before.
do {
  let calendar = Calendar.current
  let due = calendar.date(from: DateComponents(year: 2031, month: 3, day: 5))!
  func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: due)! }
  let category = DailySiriCategory(id: "basic", colorValue: 1)
  let evening = try DailySiriDatabase.add(title: "evening", startAt: due.addingTimeInterval(-7200), endAt: due,
    allDay: false, category: category, location: nil, memo: nil)
  let assignment = try DailySiriDatabase.add(title: "assignment", startAt: due, endAt: due.addingTimeInterval(60),
    allDay: false, category: category, location: nil, memo: nil)
  var database: OpaquePointer?
  assert(sqlite3_open(testURL.path, &database) == SQLITE_OK)
  assert(sqlite3_exec(database, "UPDATE event_records SET end_at = start_at WHERE id = '\(assignment.id)'", nil, nil, nil) == SQLITE_OK)
  sqlite3_close(database)
  func ids(_ offset: Int) throws -> [String] {
    try DailySiriDatabase.events(from: day(offset), to: day(offset + 1)).map { $0.id }
      .filter { [evening.id, assignment.id].contains($0) }
  }
  verify(try ids(-1) == [evening.id])
  verify(try ids(0) == [assignment.id])
  verify(try ids(1).isEmpty)
}
print("Siri midnight deadline checks passed")

// #1342: "next" is the first event still to start, not one already running or a holiday.
do {
  func day(_ day: Int, _ hour: Int = 0) -> Date {
    Calendar.current.date(from: DateComponents(year: 2055, month: 6, day: day, hour: hour))!
  }
  func add(_ title: String, _ start: Date, _ end: Date, allDay: Bool = false, repeats: String = "none", count: String = "NULL") throws {
    let event = try DailySiriDatabase.add(title: title, startAt: start, endAt: end, allDay: allDay,
      category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
    try sql("UPDATE event_records SET recurrence_frequency='\(repeats)', recurrence_count=\(count) WHERE id='\(event.id)'")
  }
  try sql("UPDATE event_records SET deleted_at = 1 WHERE deleted_at IS NULL")
  let now = day(10, 9)
  testHolidays = [DailySiriEvent(id: "holiday", title: "holiday", memo: nil, location: nil,
    startAt: day(11), endAt: day(12), allDay: true, showDday: false, isHoliday: true)]
  try add("trip", day(9), day(13), allDay: true)
  verify(try DailySiriDatabase.nextEvent(after: now) == nil)
  try add("exam", day(9, 9).addingTimeInterval(400 * 86400), day(9, 10).addingTimeInterval(400 * 86400))
  verify(try DailySiriDatabase.nextEvent(after: now)?.title == "exam")
  try add("class", day(8, 9), day(8, 11), repeats: "daily", count: "10")
  verify(try DailySiriDatabase.nextEvent(after: day(10, 10))?.startAt == day(11, 9))
  verify(try DailySiriDatabase.nextEvent(after: now)?.startAt == day(11, 9))
  try add("meeting", day(10, 10), day(10, 11))
  verify(try DailySiriDatabase.nextEvent(after: now)?.title == "meeting")
  verify(try DailySiriDatabase.events(from: day(11), to: day(12)).contains { $0.isHoliday })
  testHolidays = []
}
print("Siri next event checks passed")

// #1558: a reminder out of range is refused, and one the app stored survives an edit.
do {
  let at = Date(timeIntervalSince1970: 1900000000)
  func add(_ minutes: Int?) throws -> DailySiriEvent {
    try DailySiriDatabase.add(title: "reminder", startAt: at, endAt: at.addingTimeInterval(3600), allDay: false,
      category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil, reminderMinutesBefore: minutes)
  }
  func refused(_ operation: () throws -> Void) {
    do { try operation(); fatalError("reminder must be refused") }
    catch DailySiriError.invalidReminder {} catch { fatalError("unexpected error: \(error)") }
  }
  let rows = try DailySiriDatabase.events(from: at, to: at.addingTimeInterval(1)).count
  for minutes in [-1, Int(Int32.max) + 1, Int.max] { refused { _ = try add(minutes) } }
  verify(try DailySiriDatabase.events(from: at, to: at.addingTimeInterval(1)).count == rows)
  let event = try add(Int(Int32.max))
  refused {
    _ = try DailySiriDatabase.update(id: event.id, newTitle: nil, newStartAt: nil, newEndAt: nil, reminderMinutesBefore: -1)
  }
  let long = 3_000_000_000
  try sql("UPDATE event_records SET reminder_minutes_before=\(long), reminder_minutes_before_list='[\(long)]' WHERE id='\(event.id)'")
  _ = try DailySiriDatabase.update(id: event.id, newTitle: "renamed", newStartAt: nil, newEndAt: nil)
  let saved = try DailySiriDatabase.events(withIDs: [event.id]).first!
  assert(saved.title == "renamed" && saved.reminderMinutesBefore == [long])
}
print("Siri reminder range checks passed")

// #1534: the category is stored the way the app stores it, so that an imported
// one keeps its id and name.
do {
  func identity(_ id: String) throws -> NSDictionary? {
    var database: OpaquePointer?
    assert(sqlite3_open(testURL.path, &database) == SQLITE_OK)
    defer { sqlite3_close(database) }
    var statement: OpaquePointer?
    sqlite3_prepare_v2(database, "SELECT sync_timestamp_details FROM event_records WHERE id = '\(id)'", -1, &statement, nil)
    defer { sqlite3_finalize(statement) }
    assert(sqlite3_step(statement) == SQLITE_ROW)
    guard let text = sqlite3_column_text(statement, 0) else { return nil }
    let value = try JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as! [String: Any]
    assert(value.count == 1, "a stale fingerprint must not stay")
    return (value["categoryIdentity"] as! [String: Any]) as NSDictionary
  }
  let imported = DailySiriCategory(id: "import_0123456789abcdef", label: "가족 \"캘린더\"", colorValue: 0xff112233)
  let expected: NSDictionary = ["id": imported.id, "label": imported.label, "colorValue": 0xff112233, "locked": false]
  let added = try DailySiriDatabase.add(title: "imported", startAt: start, endAt: start.addingTimeInterval(3600),
    allDay: false, category: imported, location: nil, memo: nil)
  verify(try identity(added.id) == expected)
  let moved = try DailySiriDatabase.add(title: "moved", startAt: start, endAt: start.addingTimeInterval(3600),
    allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
  _ = try DailySiriDatabase.update(id: moved.id, newTitle: nil, newStartAt: nil, newEndAt: nil, newCategory: imported)
  verify(try identity(moved.id) == expected)
  // Without a new category the column stays as it is.
  _ = try DailySiriDatabase.update(id: moved.id, newTitle: "renamed", newStartAt: nil, newEndAt: nil)
  verify(try identity(moved.id) == expected)
}
print("Siri category identity checks passed")

// #123: the until day is inclusive and a last occurrence may run past it.
func localDate(_ day: Int, _ hour: Int) -> Date {
  Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: day, hour: hour))!
}
func addUntilSeries(_ id: String, hours: Int) throws {
  let first = localDate(24, 9)
  try sql("""
  INSERT INTO event_records (id, title, start_at, end_at, all_day, category, color_value, recurrence_frequency,
    recurrence_interval, recurrence_until, created_at, updated_at)
  VALUES ('\(id)', '\(id)', \(Int64(first.timeIntervalSince1970)), \(Int64(first.addingTimeInterval(Double(hours) * 3600).timeIntervalSince1970)),
    0, 'basic', 1, 'daily', 1, \(Int64(localDate(26, 0).timeIntervalSince1970)), 0, 0)
  """)
}
func untilStarts(_ id: String, _ from: Date, _ to: Date) throws -> [Int] {
  try DailySiriDatabase.events(from: from, to: to)
    .filter { DailySiriOccurrenceIdentity.parse($0.id)?.sourceID == id || $0.id == id }
    .map { Calendar.current.component(.day, from: $0.startAt) }
}
func expectDays(_ id: String, _ from: Date, _ to: Date, _ expected: [Int]) throws {
  let actual = try untilStarts(id, from, to)
  if actual != expected { fatalError("\(id) \(from)...\(to): expected \(expected), got \(actual)") }
}
try addUntilSeries("until-short", hours: 1)
try expectDays("until-short", localDate(26, 8), localDate(26, 18), [26])
try expectDays("until-short", localDate(24, 0), localDate(30, 0), [24, 25, 26])
try expectDays("until-short", localDate(27, 8), localDate(27, 18), [])
try addUntilSeries("until-long", hours: 48)
// 48h occurrences: the 25th and the last one (26th, the until day) still run on the 27th.
try expectDays("until-long", localDate(27, 0), localDate(27, 12), [25, 26])
try expectDays("until-long", localDate(29, 0), localDate(29, 12), [])
print("Siri until-day inclusion checks passed")

// #127: a failed read is an error, never an empty or "column missing" result.
let probeStart = Date(timeIntervalSince1970: 1900000000)
let probe = try DailySiriDatabase.add(title: "read failure probe", startAt: probeStart, endAt: probeStart.addingTimeInterval(3600),
  allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
let probeFrom = probeStart.addingTimeInterval(-3600)
let probeTo = probeStart.addingTimeInterval(7200)
verify(try DailySiriDatabase.events(withIDs: [probe.id]).count == 1)
func blockedByUpdate(_ operation: () throws -> Void) {
  do {
    try operation()
    fatalError("a mutation ran during a required update")
  } catch DailySiriError.updateRequired {
  } catch {
    fatalError("unexpected error: \(error)")
  }
}
DailySiriUpdateRequirement.isActive = true
let changesBeforeBlock = DailySiriEventChangeSignal.changes.count
blockedByUpdate {
  _ = try DailySiriDatabase.add(title: "blocked", startAt: probeStart, endAt: probeStart.addingTimeInterval(3600),
    allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
}
blockedByUpdate { try DailySiriDatabase.requireEditable(id: probe.id) }
blockedByUpdate { _ = try DailySiriDatabase.update(id: probe.id, newTitle: "blocked", newStartAt: nil, newEndAt: nil) }
blockedByUpdate { _ = try DailySiriDatabase.delete(id: probe.id) }
verify(try DailySiriDatabase.events(withIDs: [probe.id]).first!.title == probe.title)
verify(try DailySiriDatabase.search("blocked").isEmpty)
assert(DailySiriEventChangeSignal.changes.count == changesBeforeBlock)
DailySiriUpdateRequirement.isActive = false
print("Siri update requirement checks passed")
var lockHolder: OpaquePointer?
assert(sqlite3_open(testURL.path, &lockHolder) == SQLITE_OK)
assert(sqlite3_exec(lockHolder, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
rejected { _ = try DailySiriDatabase.events(from: probeFrom, to: probeTo) }
rejected { _ = try DailySiriDatabase.events(withIDs: [probe.id]) }
sqlite3_exec(lockHolder, "ROLLBACK", nil, nil, nil)
sqlite3_close(lockHolder)
verify(try DailySiriDatabase.events(withIDs: [probe.id]).count == 1)
verify(try DailySiriDatabase.events(from: probeFrom, to: probeTo).contains { $0.id == probe.id })
// #1433: a row received from a device whose clock is ahead must still get a
// later change time than the one it had.
do {
  func changedAt(_ id: String) -> Int64 {
    var db: OpaquePointer?
    var statement: OpaquePointer?
    assert(sqlite3_open(testURL.path, &db) == SQLITE_OK)
    defer { sqlite3_finalize(statement); sqlite3_close(db) }
    assert(sqlite3_prepare_v2(db, "SELECT updated_at FROM event_records WHERE id = '\(id)'", -1, &statement, nil) == SQLITE_OK)
    assert(sqlite3_step(statement) == SQLITE_ROW)
    return sqlite3_column_int64(statement, 0)
  }
  let ahead = Int64(Date().timeIntervalSince1970) + 300
  let received = try DailySiriDatabase.add(title: "ahead", startAt: start, endAt: start.addingTimeInterval(3600),
    allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
  for column in ["updated_at", "created_at"] {
    func receive() throws {
      try sql("UPDATE event_records SET created_at = 1, updated_at = 1, deleted_at = NULL, recurrence_frequency='daily', recurrence_count=5, recurrence_excluded_dates='[]' WHERE id='\(received.id)'")
      try sql("UPDATE event_records SET \(column) = \(ahead) WHERE id='\(received.id)'")
    }
    try receive()
    _ = try DailySiriDatabase.update(id: secondIDOf(received.id), newTitle: "ahead edited", newStartAt: nil, newEndAt: nil, entireSeries: true)
    assert(changedAt(received.id) > ahead)
    try receive()
    _ = try DailySiriDatabase.delete(id: secondIDOf(received.id))
    assert(changedAt(received.id) > ahead)
    try receive()
    _ = try DailySiriDatabase.delete(id: secondIDOf(received.id), entireSeries: true)
    assert(changedAt(received.id) > ahead)
  }
}
func secondIDOf(_ id: String) -> String { DailySiriOccurrenceIdentity.make(sourceID: id, start: second) }
// #1501: the change that takes the last occurrence away deletes the series.
do {
  for detaching in [false, true] {
    let short = try DailySiriDatabase.add(title: "short \(detaching)", startAt: start, endAt: start.addingTimeInterval(3600),
      allDay: false, category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil)
    try sql("UPDATE event_records SET recurrence_frequency='daily', recurrence_until=\(Int64(third.timeIntervalSince1970)) WHERE id='\(short.id)'")
    for (index, day) in [start, second, third].enumerated() {
      verify(try DailySiriDatabase.events(withIDs: [short.id]).count == 1)
      let id = DailySiriOccurrenceIdentity.make(sourceID: short.id, start: day)
      if detaching && index == 2 {
        let moved = try DailySiriDatabase.update(id: id, newTitle: "short moved", newStartAt: nil, newEndAt: nil)
        verify(try DailySiriDatabase.events(withIDs: [moved.id]).count == 1)
      } else {
        _ = try DailySiriDatabase.delete(id: id)
      }
    }
    verify(try DailySiriDatabase.events(withIDs: [short.id]).isEmpty)
    verify(try !DailySiriDatabase.searchEditable("short \(detaching)").contains { $0.id == short.id })
  }
}
// #1350: an all-day row saved in one time zone keeps its dates in another.
do {
  defer { NSTimeZone.default = savedZone }
  func use(_ zone: String) { NSTimeZone.default = TimeZone(identifier: zone)! }
  func day(_ month: Int, _ day: Int) -> Date {
    let calendar = DailySiriCalendar.gregorian
    return calendar.startOfDay(for: calendar.date(from: DateComponents(year: 2028, month: month, day: day, hour: 12))!)
  }
  func shown(_ id: String, _ month: Int, _ days: ClosedRange<Int>) throws -> [Int] {
    try days.filter { value in
      try DailySiriDatabase.events(from: day(month, value), to: day(month, value + 1))
        .contains { (DailySiriOccurrenceIdentity.parse($0.id)?.sourceID ?? $0.id) == id }
    }
  }
  func add(_ title: String, _ start: Date, _ end: Date) throws -> String {
    try DailySiriDatabase.add(title: title, startAt: start, endAt: end, allDay: true,
      category: DailySiriCategory(id: "basic", colorValue: 1), location: nil, memo: nil).id
  }
  for (home, away) in [
    ("Asia/Seoul", "America/New_York"), ("Asia/Seoul", "Europe/London"), ("America/New_York", "Asia/Seoul"),
    ("Pacific/Auckland", "Pacific/Honolulu"), ("Pacific/Honolulu", "Pacific/Auckland"),
    ("Europe/London", "Atlantic/Reykjavik"), ("America/Santiago", "Asia/Seoul"),
  ] {
    use(home)
    let single = try add("zone single", day(12, 25), day(12, 26))
    let spring = try add("zone spring", day(3, 11), day(3, 28))
    let series = try add("zone series", day(12, 20), day(12, 21))
    try sql("""
      UPDATE event_records SET recurrence_frequency='daily', recurrence_until=\(Int64(day(12, 24).timeIntervalSince1970)),
        recurrence_excluded_dates='["2028-12-22T00:00:00.000"]' WHERE id='\(series)'
      """)
    let homeID = DailySiriOccurrenceIdentity.make(sourceID: series, start: day(12, 21))
    use(away)
    let label = "\(home) to \(away)"
    if try shown(single, 12, 22...28) != [25] { fatalError("\(label): single") }
    if try shown(spring, 3, 8...30) != Array(11...27) { fatalError("\(label): spring") }
    if try shown(series, 12, 17...27) != [20, 21, 23, 24] { fatalError("\(label): series") }
    if try DailySiriDatabase.events(withIDs: [homeID]).first?.startAt != day(12, 21) { fatalError("\(label): id") }
    // A change made away keeps the dates for both places.
    _ = try DailySiriDatabase.update(id: single, newTitle: "zone renamed", newStartAt: nil, newEndAt: nil)
    _ = try DailySiriDatabase.update(id: series, newTitle: "zone series", newStartAt: nil, newEndAt: nil, entireSeries: true)
    _ = try DailySiriDatabase.delete(id: DailySiriOccurrenceIdentity.make(sourceID: series, start: day(12, 23)))
    for zone in [away, home] {
      use(zone)
      if try shown(single, 12, 22...28) != [25] { fatalError("\(label): renamed in \(zone)") }
      if try shown(series, 12, 17...27) != [20, 21, 24] { fatalError("\(label): changed series in \(zone)") }
    }
    for id in [single, spring, series] { try sql("DELETE FROM event_records WHERE id='\(id)'") }
  }
  // Changes made with Siri up to 4.3.1 stored an all-day start with its time.
  use("America/New_York")
  let afternoon = try add("zone afternoon", day(12, 25).addingTimeInterval(14 * 3600), day(12, 26))
  if try shown(afternoon, 12, 22...28) != [25] { fatalError("all-day start with a time") }
  try sql("DELETE FROM event_records WHERE id='\(afternoon)'")
  let late = try add("zone late end", day(12, 25), day(12, 27).addingTimeInterval(23 * 3600))
  guard try DailySiriDatabase.events(withIDs: [late]).first?.endAt == day(12, 27).addingTimeInterval(23 * 3600) else {
    fatalError("all-day end with a time")
  }
  try sql("DELETE FROM event_records WHERE id='\(late)'")
}
print("Siri all-day time zone checks passed")
// The schema page is intact, so preparing succeeds and only stepping reports the
// damaged table page: that must be an error, not "no events".
var rootPage: Int32 = 0
var pageSize: Int32 = 0
var inspector: OpaquePointer?
assert(sqlite3_open(testURL.path, &inspector) == SQLITE_OK)
var inspect: OpaquePointer?
sqlite3_prepare_v2(inspector, "SELECT (SELECT rootpage FROM sqlite_master WHERE name='event_records'), (SELECT page_size FROM pragma_page_size)", -1, &inspect, nil)
assert(sqlite3_step(inspect) == SQLITE_ROW)
rootPage = sqlite3_column_int(inspect, 0)
pageSize = sqlite3_column_int(inspect, 1)
sqlite3_finalize(inspect)
sqlite3_close(inspector)
let handle = try FileHandle(forUpdating: testURL)
try handle.seek(toOffset: UInt64(rootPage - 1) * UInt64(pageSize))
handle.write(Data(repeating: 0xFF, count: 8))
try handle.close()
rejected { _ = try DailySiriDatabase.events(from: probeFrom, to: probeTo) }
print("Siri read failure checks passed")
