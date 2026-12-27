import Foundation

@main
struct IosImportFirstOccurrencesTest {
  struct Occurrence {
    let id: String
    let start: Date
    var movedFrom: Date? = nil
  }

  static func main() {
    func at(_ day: Double) -> Date { Date(timeIntervalSince1970: day * 86_400) }
    func ms(_ day: Double) -> Int64 { Int64(day * 86_400_000) }
    // Window 1: a daily series from day 0, a single event, and an item without an id.
    // Window 2: the series again, the single event's id again, a new event.
    // Days 5 and 1200 of the series were deleted. Day 1300 moved to day 1300.5 and
    // has the id of its series; day 1400 moved and has its own.
    let windows: [[Occurrence]] = [
      (0..<1095).reversed().filter { $0 != 5 }.map { Occurrence(id: "daily", start: at(Double($0))) }
        + [Occurrence(id: "single", start: at(10)), Occurrence(id: "", start: at(1))],
      // Day 1094 crosses the window border, so both windows return it.
      (1094..<2190).filter { ![1200, 1300, 1400].contains($0) }
        .map { Occurrence(id: "daily", start: at(Double($0))) }
        + [
          Occurrence(id: "later", start: at(1100)),
          Occurrence(id: "daily", start: at(1300.5), movedFrom: at(1300)),
          Occurrence(id: "own", start: at(1450), movedFrom: at(1400)),
        ],
    ]
    var seen: [String: Int] = [:]
    var collected: [DailyAppleCalendarImport.ImportedItem<Occurrence>] = []
    for window in windows {
      DailyAppleCalendarImport.appendOccurrences(
        of: window, into: &collected, seen: &seen,
        id: { $0.id }, start: { $0.start }, movedFrom: { $0.movedFrom }
      )
    }
    // One entry per calendar item at its first occurrence, plus the moved ones.
    precondition(collected.map { $0.first.start } == [at(0), at(10), at(1100), at(1300.5), at(1450)])
    precondition(collected.map { $0.sourceId } == [
      "daily", "single", "later", "daily#\(ms(1300))", "own#\(ms(1400))",
    ])
    // Before, "own" was imported under its EventKit id and "daily" was the series.
    precondition(DailyAppleCalendarImport.previousSourceIds(collected) == [nil, nil, nil, nil, "own"])
    // Two moved occurrences share an id: without one, or without the series, the
    // other keeps its own. Only the earliest can have been imported before.
    let moved = [1, 2].map { Occurrence(id: "s", start: at($0 + 0.5), movedFrom: at($0)) }
    let before: [[String?]] = [[nil, nil, nil], ["s", nil, nil], ["s", nil], ["s"]]
    let groups = [
      [Occurrence(id: "s", start: at(0))] + moved,
      // The series begins after both.
      moved + [Occurrence(id: "s", start: at(3))],
      moved,
      [moved[1]],
    ]
    for (window, previous) in zip(groups, before) {
      var seen: [String: Int] = [:]
      var items: [DailyAppleCalendarImport.ImportedItem<Occurrence>] = []
      DailyAppleCalendarImport.appendOccurrences(
        of: window, into: &items, seen: &seen,
        id: { $0.id }, start: { $0.start }, movedFrom: { $0.movedFrom }
      )
      precondition(items.last { $0.movedFrom != nil }!.sourceId == "s#\(ms(2))")
      precondition(DailyAppleCalendarImport.previousSourceIds(items) == previous)
    }
    // The series' times skip what was deleted or moved, in a few numbers.
    let day = ms(1)
    precondition(collected[0].occurrences.values == [
      ms(0), day, 5,
      ms(6), day, 1194,
      ms(1201), day, 99,
      ms(1301), day, 99,
      ms(1401), day, 789,
    ], "\(collected[0].occurrences.values)")
    precondition(collected[1].occurrences.values == [ms(10), 0, 1])
    print("ios import first occurrence checks passed")
  }
}
