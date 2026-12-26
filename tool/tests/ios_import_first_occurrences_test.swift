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
    precondition(DailyAppleCalendarImport.sourceIds(collected) == [
      "daily", "single", "later", "daily#\(ms(1300))", "own",
    ])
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
