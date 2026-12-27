"""Spoken dates and times read by Siri and Signal, and the reply after adding (#1341)."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (ROOT / 'apple_siri/DailySiriIntents.swift').read_text()

PARSER_CHECKS = '''
var deviceCalendar = Calendar.current
let calendar = Calendar.current
func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
  calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}
let now = at(2026, 12, 23, 10)
func expect(_ text: String, _ start: Date?, _ end: Date? = nil, allDay: Bool = false, now: Date = now) {
  let parsed = DailySpokenTemporalParser.parse(text, now: now)
  if parsed?.startAt != start || parsed?.endAt != end || (parsed?.allDay ?? allDay) != allDay {
    fatalError("\\(text): got \\(String(describing: parsed))")
  }
}
// The table of the issue; 24 December is "내일".
expect("내일 오전 9시부터 6시까지 근무", at(2026, 12, 24, 9), at(2026, 12, 24, 18))
expect("내일 오전 10시부터 1시까지 회의 추가", at(2026, 12, 24, 10), at(2026, 12, 24, 13))
expect("내일 오전 11시~12시 회의", at(2026, 12, 24, 11), at(2026, 12, 24, 12))
expect("내일 오후 11시부터 1시까지", at(2026, 12, 24, 23), at(2026, 12, 25, 1))
expect("내일 오후 3시 반", at(2026, 12, 24, 15, 30))
expect("내일 저녁 7시", at(2026, 12, 24, 19))
expect("내일 밤 9시", at(2026, 12, 24, 21))
expect("1월 3일 오후 3시 회의 추가", at(2027, 1, 3, 15))
expect("12월 30일부터 1월 2일까지 종일 여행 추가", at(2026, 12, 30), at(2027, 1, 3), allDay: true)
expect("12월 30일부터 1월 2일까지 여행 추가", at(2026, 12, 30), at(2027, 1, 3), allDay: true)
// What was already right stays right.
expect("내일 오전 11시부터 오후 1시", at(2026, 12, 24, 11), at(2026, 12, 24, 13))
expect("내일 오후 1시부터 3시", at(2026, 12, 24, 13), at(2026, 12, 24, 15))
expect("내일 10시부터 13시", at(2026, 12, 24, 10), at(2026, 12, 24, 13))
expect("내일 23시부터 0시", at(2026, 12, 24, 23), at(2026, 12, 25))
expect("2026년 1월 3일 오후 3시", at(2026, 1, 3, 15))
expect("2027년 3월 2일부터 3월 4일까지", at(2027, 3, 2), at(2027, 3, 5), allDay: true)
expect("내일 종일 휴가", at(2026, 12, 24), at(2026, 12, 25), allDay: true)
// A date that passed recently is this year's.
expect("12월 20일 오후 3시", at(2026, 12, 20, 15))
expect("10월 1일 오후 3시", at(2026, 10, 1, 15))
expect("9월 1일 오후 3시", at(2027, 9, 1, 15))
expect("12월 31일 오후 3시", at(2026, 12, 31, 15), now: at(2026, 1, 2))
expect("1월 30일부터 2일까지 여행", at(2027, 1, 30), at(2027, 2, 3), allDay: true)
expect("12월 30일부터 2일까지 여행", at(2026, 12, 30), at(2027, 1, 3), allDay: true)
expect("2026년 12월 30일부터 2027년 2일까지 여행", at(2026, 12, 30), at(2027, 1, 3), allDay: true)
expect("2월 29일 오후 3시", at(2028, 2, 29, 15), now: at(2027, 12, 23))
// Half past, day periods, noon and midnight.
expect("내일 오후 3시 반상회", at(2026, 12, 24, 15))
expect("내일 오후 3시반에 미팅", at(2026, 12, 24, 15, 30))
expect("내일 오전 9시 반부터 11시 반까지", at(2026, 12, 24, 9, 30), at(2026, 12, 24, 11, 30))
expect("내일 오후 3:30 회의", at(2026, 12, 24, 15, 30))
expect("내일 오후 3시부터 1시간 반 회의", at(2026, 12, 24, 15), at(2026, 12, 24, 16, 30))
expect("내일 새벽 2시", at(2026, 12, 24, 2))
expect("내일 새벽 12시 반", at(2026, 12, 24, 0, 30))
expect("내일 아침 8시", at(2026, 12, 24, 8))
expect("내일 낮 12시", at(2026, 12, 24, 12))
expect("내일 낮 2시", at(2026, 12, 24, 14))
expect("내일 점심 11시 반", at(2026, 12, 24, 11, 30))
expect("내일 정오부터 2시까지", at(2026, 12, 24, 12), at(2026, 12, 24, 14))
expect("내일 정오표 검토", nil)
expect("오늘 밤 12시 마감", at(2026, 12, 24))
expect("오늘 자정 마감", at(2026, 12, 24))
expect("오늘 오후 9시부터 밤 12시까지", at(2026, 12, 23, 21), at(2026, 12, 24))
expect("오늘 밤 12시부터 2시까지", at(2026, 12, 24), at(2026, 12, 24, 2))
expect("오늘 밤 11시부터 새벽 1시까지", at(2026, 12, 23, 23), at(2026, 12, 24, 1))
expect("오늘 밤 1시", at(2026, 12, 24, 1))
// A word that starts like a date unit does not cut the minutes off.
expect("내일 오전 9시부터 오후 6시 30분 일정 추가", at(2026, 12, 24, 9), at(2026, 12, 24, 18, 30))
expect("내일 오전 9시부터 오후 6시 반 일정 추가", at(2026, 12, 24, 9), at(2026, 12, 24, 18, 30))
expect("내일 오전 9시부터 10시 월례 회의", at(2026, 12, 24, 9), at(2026, 12, 24, 10))
expect("내일 09:00~10:30 일정 추가", at(2026, 12, 24, 9), at(2026, 12, 24, 10, 30))
expect("내일 오후 3~5시 일정", at(2026, 12, 24, 15), at(2026, 12, 24, 17))
// The month of a second date is not an end hour: Siri asks for the end instead.
expect("12월 30일 오후 3시부터 1월 2일까지", at(2026, 12, 30, 15))
if !DailySpokenTemporalParser.containsInvalidExplicitDate("2월 30일 오후 3시", now: now) { fatalError("2월 30일") }
// A device calendar that counts other years still means the Gregorian year (#1495).
for identifier in [.buddhist, .japanese, .republicOfChina, .islamicUmmAlQura] as [Calendar.Identifier] {
  deviceCalendar = Calendar(identifier: identifier)
  expect("2027년 3월 2일 오후 3시", at(2027, 3, 2, 15))
  expect("1월 3일 오후 3시", at(2027, 1, 3, 15))
}
print("Siri spoken time checks passed")
'''

REPLY_CHECKS = '''
enum DailySiriPreferences { static var uses24HourTime = false; static let usableCategories: [(id: String, label: String)] = [] }
var testLanguage = DailySiriLanguage.korean
let calendar = Calendar.current
let start = calendar.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 15))!
let timed = DailySiriEvent(id: "a", title: "회의", memo: nil, location: nil, startAt: start,
  endAt: start.addingTimeInterval(3600), allDay: false, showDday: false)
let day = calendar.startOfDay(for: start)
let allDay = DailySiriEvent(id: "b", title: "여행", memo: nil, location: nil, startAt: day,
  endAt: calendar.date(byAdding: .day, value: 2, to: day)!, allDay: true, showDday: false)
for (language, date) in [
  (DailySiriLanguage.korean, "2027년 1월 3일"), (.english, "Jan 3, 2027"),
  (.japanese, "2027年1月3日"), (.traditionalChinese, "2027年1月3日"),
] {
  testLanguage = language
  let reply = DailySiriText.added(timed)
  guard reply.contains(date), reply.contains("3:00"), reply.contains("4:00"), reply.contains("회의") else { fatalError(reply) }
  let whole = DailySiriText.added(allDay)
  guard whole.contains(date), whole.contains("여행"), !whole.contains(":") else { fatalError(whole) }
}
testLanguage = .korean
func event(_ title: String, _ start: Date, holiday: Bool = false) -> DailySiriEvent {
  DailySiriEvent(id: title, title: title, memo: nil, location: nil, startAt: start,
    endAt: calendar.date(byAdding: .day, value: 1, to: start)!, allDay: true, showDday: false, isHoliday: holiday)
}
let today = calendar.startOfDay(for: Date())
let free = DailySiriText.scheduleSummary(for: today, events: [])
guard free.hasSuffix("오늘 일정이에요.\\n\\n오늘은 일정이 없어요.") else { fatalError(free) }
let holiday = DailySiriText.scheduleSummary(for: today, events: [event("성탄절", today, holiday: true)])
guard holiday.contains("오늘은 성탄절, 공휴일이에요."), holiday.hasSuffix("등록된 일정은 없어요.") else { fatalError(holiday) }
let otherDay = DailySiriText.scheduleSummary(for: calendar.date(byAdding: .day, value: 40, to: today)!, events: [])
guard otherDay.hasSuffix("이날은 일정이 없어요.") else { fatalError(otherDay) }
let next = [DailySiriText.nextEvent(event("회의", today)), DailySiriText.nextEvent(event("수업", today))]
guard next[0].hasSuffix("회의예요."), next[1].hasSuffix("수업이에요.") else { fatalError(next.joined()) }
print("Siri added reply checks passed")
'''


def between(start, end):
    return start + SOURCE.split(start, 1)[1].split(end, 1)[0]


@unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
class SiriSpokenTimesTest(unittest.TestCase):
    def run_swift(self, code, message):
        with tempfile.TemporaryDirectory() as d:
            main = Path(d) / 'main.swift'
            main.write_text('import Foundation\n' + code)
            executable = Path(d) / 'test'
            compiled = subprocess.run(['swiftc', str(main), '-o', str(executable)], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(message, result.stdout)

    def test_spoken_dates_and_times(self):
        # The shared helper reads the device calendar too, so it gets the test value as well.
        self.run_swift(PARSER_CHECKS + (between('// BEGIN SIRI CALENDAR', '// END SIRI CALENDAR')
                       + between('struct DailySpokenTemporalValues', 'enum DailySiriLanguage')).replace(
                           'Calendar.current', 'deviceCalendar'),
                       'Siri spoken time checks passed')

    def test_added_reply_says_date_and_time(self):
        text = between('private enum DailySiriText {', '\nprivate func siriEventDetails').replace(
            'language: DailySiriLanguage { .system }', 'language: DailySiriLanguage { testLanguage }', 1)
        self.run_swift(
            REPLY_CHECKS + between('enum DailySiriLanguage', '\nprivate struct DailySiriCategory')
            + between('struct DailySiriEvent: Sendable {', '\n#if os(iOS)') + text,
            'Siri added reply checks passed')


if __name__ == '__main__':
    unittest.main()
