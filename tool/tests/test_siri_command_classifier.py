"""Rule-based Signal/Siri command classification, compiled from the production source."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]

CHECKS = '''import Foundation
enum DailySiriAction: String { case yesterday, today, tomorrow, date, next, search, dday, add, update, delete }
func expect(_ text: String, _ action: DailySiriAction?) {
  let actual = DailySiriCommandClassifier.classify(text)
  if actual != action { fatalError("\\(text): expected \\(String(describing: action)), got \\(String(describing: actual))") }
}
expect("Show today's schedule", .today)
expect("What's my schedule tomorrow?", .tomorrow)
expect("Reschedule my meeting to tomorrow", .update)
expect("Show today's events", .today)
expect("Add an event tomorrow", .add)
expect("내일 일정 삭제", .delete)
expect("Schedule a meeting with Kim", .add)
expect("schedule lunch at noon", .add)
expect("내일 일정 추가", .add)
expect("Delete tomorrow's schedule", .delete)
expect("Change my schedule", .update)
expect("Please schedule lunch at noon", .add)
expect("Could you schedule lunch tomorrow", .add)
expect("can you schedule dinner with Kim", .add)
expect("I need to schedule a dentist visit", .add)
expect("Please show today's schedule", .today)
expect("Could you show my schedule tomorrow", .tomorrow)
expect("Can you tell me my schedule for tomorrow", .tomorrow)
expect("   ", nil)
expect("내일 일정 삭제하지 마", nil)
expect("내일 회의 취소하지 말아줘", nil)
expect("Don\\u{2019}t delete tomorrow's meeting", nil)
expect("삭제하지 말고 수정해줘", .update)
expect("등록금 납부 일정 검색", .search)
expect("휴강 취소된 수업 찾아줘", .search)
expect("등록금 납부 내일 3시 추가", .add)
expect("내일 회의 등록", .add)
expect("내일 회의 취소", .delete)
// #1494: a question about events is not a request to change them.
expect("내일 생성형 AI 세미나 있어?", .tomorrow)
expect("내일 추가 근무 있어?", .tomorrow)
expect("내일 추가 근무 있어", .tomorrow)
expect("내일 등록 마감 일정 있어?", .tomorrow)
expect("오늘 만들기 수업 있어?", .today)
expect("오늘 수정이랑 약속 있어?", .today)
expect("이번 주 취소 수수료 내는 날 언제야", nil)
expect("추가 근무 언제 시작해?", nil)
expect("내일 추가 근무 몇 시야", .tomorrow)
expect("오늘 등록해 둔 일정 뭐 있어요?", .today)
expect("Show today's events at the new address", .today)
expect("Show tomorrow's credit card payment", .tomorrow)
expect("Is there a foreign exchange class tomorrow", .tomorrow)
expect("Is the film editing class today", .today)
// Asking for a change politely still is one.
expect("내일 회의 추가해 줄 수 있어?", .add)
expect("내일 회의 추가해줄 수 있나요?", .add)
expect("내일 회의 추가할 수 있어?", .add)
expect("내일 회의 만들 수 있어?", .add)
expect("내일 회의 잡아 줄 수 있어?", .add)
expect("회의 시간 바꿔 줄 수 있어?", .update)
expect("내일 회의 지워 줄 수 있을까요?", .delete)
expect("회의 추가해 줘, 그리고 내일 뭐 있어?", .add)
expect("내일 회의 추가하고 싶어", .add)
expect("회의 삭제 부탁해", .delete)
expect("내일 회의 삭제 부탁해. 오늘 뭐 있어?", .delete)
expect("내일 회의 추가 부탁해. 오늘 뭐 있어?", .add)
expect("내일 회의 삭제. 오늘 뭐 있어?", .delete)
expect("내일 회의 삭제 부탁해 오늘 뭐 있어", .delete)
expect("오늘 뭐 있어? 내일 회의 추가", .add)
// Each sentence is read on its own, so a question stays one.
expect("내일 추가 근무 있어? 알려줘", .tomorrow)
expect("내일 추가 근무... 있어?", .tomorrow)
expect("오늘 등록 부탁한 일정 뭐 있어?", .today)
expect("내일 일정 삭제하지 마. 오늘 뭐 있어?", nil)
// A line break inside a refusal keeps it a refusal.
expect("Don't\\ndelete tomorrow's meeting", nil)
expect("내일 회의 삭제\\n하지 마", nil)
expect("내일 회의\\n삭제해 줘.\\n오늘 뭐 있어?", .delete)
expect("Can you add a meeting tomorrow?", .add)
expect("Please edit my meeting.", .update)
// #1498: Japanese and Traditional Chinese queries without the language model.
for (text, action) in [
  ("今日の予定", DailySiriAction.today), ("明日の予定", .tomorrow), ("次の予定", .next), ("予定の検索", .search), ("昨日の予定", .yesterday),
  ("今天的行程", .today), ("明天的行程", .tomorrow), ("下一個行程", .next), ("搜尋", .search), ("昨天的行程", .yesterday),
  ("明日の予定を教えて", .tomorrow), ("今日の次の予定は？", .next), ("告訴我今天的行程", .today),
] { expect(text, action) }
for text in ["今日の予定を削除", "昨日の予定を削除", "明日の予定を変更", "明日の会議を追加", "予定を検索して削除",
             "刪除今天的行程", "刪除昨天的行程", "修改明天的行程", "新增明天的會議",
             "明日の会議を変更希望", "会議追加明日の10時", "明日の登録説明会を削除", "今日の予定の変更のお願い", "キャンセルして今日の予定",
             "取消今天的行程", "明天新增會議", "請幫我更新明天的行程", "把今天的取消掉", "搜尋牙醫並刪除今天的行程", "搜尋牙醫然後取消"] { expect(text, nil) }
// The same words inside a name ask for nothing.
for (text, action) in [
  ("昨日の登録説明会", DailySiriAction.yesterday), ("明日の免許更新の予定", .tomorrow), ("キャンセル料の予定を検索", .search),
  ("今日の変更点レビュー", .today), ("搜尋取消費的行程", .search), ("明天的更新會議", .tomorrow),
] { expect(text, action) }
func expectQuery(_ text: String, _ query: String?) {
  let actual = DailySiriCommandClassifier.searchQuery(from: text)
  if actual != query { fatalError("\\(text): expected query \\(String(describing: query)), got \\(String(describing: actual))") }
}
expectQuery("予定の検索", nil)
expectQuery("歯医者の予定を検索", "歯医者")
expectQuery("歯医者を検索して", "歯医者")
expectQuery("予定から歯医者を探してください", "歯医者")
expectQuery("歯医者 検索", "歯医者")
expectQuery("搜尋", nil)
expectQuery("搜尋牙醫", "牙醫")
expectQuery("搜尋牙醫。", "牙醫")
expectQuery("搜尋牙醫？", "牙醫")
expectQuery("搜尋牙醫的行程。", "牙醫")
expectQuery("キャンセル料の予定を検索", "キャンセル料")
expectQuery("請幫我搜尋牙醫的行程", "牙醫")
expectQuery("在行程中尋找牙醫", "牙醫")
expectQuery("치과 일정 검색해줘", "치과")
expectQuery("Search dentist please", "dentist")
expectQuery("  ", nil)
print("Siri command classifier checks passed")
'''

DURATION_CHECKS = '''import Foundation
let calendar = Calendar.current
let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
func at(_ hour: Int, _ minute: Int = 0) -> Date {
  calendar.date(bySettingHour: hour, minute: minute, second: 0, of: tomorrow)!
}
func expect(_ text: String, _ start: Date?, _ end: Date?) {
  let parsed = DailySpokenTemporalParser.parse(text)
  if parsed?.startAt != start || parsed?.endAt != end {
    fatalError("\\(text): got \\(String(describing: parsed?.startAt)) ~ \\(String(describing: parsed?.endAt))")
  }
}
expect("내일 오후 3시부터 2시간 회의 추가", at(15), at(17))
expect("내일 오후 3시부터 1시간 30분 회의 추가", at(15), at(16, 30))
expect("내일 오전 10시부터 45분 동안 회의", at(10), at(10, 45))
expect("내일 오후 3시부터 5시 회의", at(15), at(17))
expect("내일 오후 3시 30분 동안 회의", at(15, 30), nil)
expect("내일 오후 3시 회의", at(15), nil)
// A reminder offset ("2시간 전에") is not the event's length.
expect("내일 오후 3시 회의 2시간 전에 알림, 회의는 30분간", at(15), at(15, 30))
expect("내일 2시간 전에 알림 오후 3시 회의 1시간", at(15), at(16))
// A length without a clock time must not be read as 2 o'clock.
if DailySpokenTemporalParser.parse("내일 2시간 회의 추가") != nil { fatalError("length read as a clock time") }
print("Siri spoken duration checks passed")
'''


class SiriCommandClassifierTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_schedule_noun_verb_and_reschedule(self):
        source = (ROOT / 'apple_siri/DailySiriIntents.swift').read_text()
        block = source.split('// BEGIN SIRI COMMAND CLASSIFIER\n', 1)[1].split('// END SIRI COMMAND CLASSIFIER', 1)[0]
        with tempfile.TemporaryDirectory() as d:
            main = Path(d) / 'main.swift'
            main.write_text(CHECKS + '\n' + block)
            executable = Path(d) / 'test'
            compiled = subprocess.run(['swiftc', str(main), '-o', str(executable)], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('Siri command classifier checks passed', result.stdout)

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_spoken_duration_is_not_an_end_time(self):
        source = (ROOT / 'apple_siri/DailySiriIntents.swift').read_text()
        block = source.split('// BEGIN SIRI CALENDAR\n', 1)[1].split('// END SIRI CALENDAR', 1)[0] + 'struct DailySpokenTemporalValues' + source.split('struct DailySpokenTemporalValues', 1)[1].split('enum DailySiriLanguage', 1)[0]
        with tempfile.TemporaryDirectory() as d:
            main = Path(d) / 'main.swift'
            main.write_text(DURATION_CHECKS + '\n' + block)
            executable = Path(d) / 'test'
            compiled = subprocess.run(['swiftc', str(main), '-o', str(executable)], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('Siri spoken duration checks passed', result.stdout)



if __name__ == '__main__':
    unittest.main()
