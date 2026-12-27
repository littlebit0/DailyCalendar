"""Runs the production Swift matcher that lets a widget cancel a completed event's reminders (#1266)."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SWIFT = (ROOT / "apple_widgets/DailyWidgetCompletion.swift").read_text()
WIDGETS = (ROOT / "apple_widgets/DailyWidgets.swift").read_text()


class WidgetReminderMatchTest(unittest.TestCase):
    def test_toggle_cancels_reminders_only_when_completing(self):
        self.assertIn("if targetCompleted", WIDGETS)
        self.assertIn("await DailyWidgetReminderCanceller.cancel(", WIDGETS)
        self.assertIn("removePendingNotificationRequests(withIdentifiers: identifiers)", SWIFT)

    def test_macos_alarms_are_cancelled_even_without_a_reminder_list(self):
        body = SWIFT[SWIFT.index("  static func cancel(eventId: String, occurrenceId: String?) async {") :]
        self.assertLess(body.index("await cancelAlarms(eventId: eventId)"), body.index('snapshot["pendingReminders"]'))
        app = (ROOT / "macos/Runner/MainFlutterWindow.swift").read_text()
        self.assertIn('requestIdentifierPrefix = "daily-event-alarm-"', app)
        self.assertIn('eventIdKey = "dailyAlarmEventId"', app)

    def test_ios_alarm_completion_runs_in_the_app_process(self):
        # AlarmKit alarms belong to the app; only a LiveActivityIntent runs there (#1351).
        intent = SWIFT[SWIFT.index("struct DailyCompleteAlarmEventIntent: LiveActivityIntent {") :]
        order = [intent.index(call) for call in (
            "try DailyWidgetTodoActionStore.append(",
            "await DailyWidgetReminderCanceller.cancel(",
            "DailyAlarmRecords.cancel(",
            "reloadDailyWidgetTimelines()",
        )]
        self.assertEqual(order, sorted(order))
        self.assertIn(
            "if #available(iOS 26.0, *), event.alarm == true, event.completed != true {\n"
            "      Button(intent: DailyCompleteAlarmEventIntent(", WIDGETS)

    @unittest.skipUnless(shutil.which("swiftc"), "Swift compiler required")
    def test_matching_rules(self):
        block = SWIFT[SWIFT.index("// BEGIN WIDGET REMINDER MATCH") : SWIFT.index("// END WIDGET REMINDER MATCH")]
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            (tmp / "match.swift").write_text("import Foundation\nimport UserNotifications\n" + block)
            (tmp / "main_test.swift").write_text((ROOT / "tool/tests/widget_reminder_match_test.swift").read_text())
            build = subprocess.run(
                ["swiftc", "-parse-as-library", "match.swift", "main_test.swift", "-o", "rt"],
                cwd=tmp, capture_output=True, text=True,
            )
            self.assertEqual(build.returncode, 0, build.stderr)
            run = subprocess.run([str(tmp / "rt")], capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stderr)


if __name__ == "__main__":
    unittest.main()
