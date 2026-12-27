"""#1493: Siri's and the wallpaper's Korean holidays are the app's, 2000-2051."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
STUBS = """
struct DailySiriEvent {
  let id: String; let title: String; let memo: String?; let location: String?
  let startAt: Date; let endAt: Date; let allDay: Bool; let categoryID: String
  let colorValue: Int64; let showDday: Bool; let isHoliday: Bool
}
enum DailySiriText {
  static func holidayTitle(_ title: String) -> String { title }
  static func holidayMatches(_ title: String, query: String) -> Bool { title.contains(query) }
}
"""
MAIN = """
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = .current
func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
  calendar.date(from: DateComponents(year: year, month: month, day: day))!
}
for event in DailyKoreanHolidayService.events(from: date(2000, 1, 1), to: date(2052, 1, 1)) {
  let parts = calendar.dateComponents([.year, .month, .day], from: event.startAt)
  print(String(format: "%04d-%02d-%02d ", parts.year!, parts.month!, parts.day!) + event.title)
}
// The wallpaper draws the days of the same events.
let month = DailyWallpaperMonth(now: date(2027, 2, 15), mondayFirst: false)
let bars = DailyKoreanHolidayService.events(from: month.start, to: month.end).map {
  DailyWallpaperEvent(id: $0.id, title: $0.title, start: $0.startAt, end: $0.endAt,
                      color: $0.colorValue, completed: false, holiday: true)
}
let days = (0..<month.rows).flatMap { row in
  month.segments(events: bars, row: row).map { calendar.component(.day, from: month.days[row * 7 + $0.startColumn]) }
}
print("wallpaper", days.sorted())
"""


class SiriKoreanHolidaysTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which("swiftc"), "Swift compiler required")
    def test_same_holidays_as_the_app(self):
        source = (ROOT / "apple_siri/DailySiriIntents.swift").read_text(encoding="utf-8")
        start = source.index("enum DailyKoreanHolidayService {")
        service = source[start : source.index("\n}\n", start) + 3]
        expected = (ROOT / "tool/tests/fixtures/korean-holidays-2000-2051.txt").read_text(encoding="utf-8")
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            # Linux has no CoreGraphics; its Foundation has the same types.
            model = (ROOT / "ios/Runner/DailyWallpaperModel.swift").read_text(encoding="utf-8")
            (tmp / "model.swift").write_text(model.replace(
                "import CoreGraphics\n", "#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n"
            ), encoding="utf-8")
            (tmp / "main.swift").write_text("import Foundation\n" + STUBS + service + MAIN, encoding="utf-8")
            build = subprocess.run(
                ["swiftc", "main.swift", "model.swift", "-o", "t"],
                cwd=tmp, capture_output=True, text=True,
            )
            self.assertEqual(build.returncode, 0, build.stderr)
            run = subprocess.run([str(tmp / "t")], capture_output=True, text=True, encoding="utf-8")
        self.assertEqual(run.returncode, 0, run.stderr)
        *holidays, wallpaper = run.stdout.splitlines()
        self.assertEqual(holidays, expected.splitlines())
        self.assertEqual(wallpaper, "wallpaper [6, 7, 8, 9]")


if __name__ == "__main__":
    unittest.main()
