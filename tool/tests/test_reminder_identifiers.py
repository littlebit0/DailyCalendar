"""Runs the production Swift filter that picks the reminders signing out cancels (#1573)."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SOURCES = ("ios/Runner/AppDelegate.swift", "macos/Runner/MainFlutterWindow.swift")
CHECK = """
let kept = ["daily.wallpaper.result.1", "daily-event-alarm-a", "daily-event-alarm-7#1700000000000", "", "1.5"]
let reminders = ["800000", "-34", "0", "2147483647"]
precondition(Reminders.reminderIdentifiers(kept + reminders) == reminders)
"""


def block(path):
    source = (ROOT / path).read_text()
    return source.split("// BEGIN REMINDER IDENTIFIERS", 1)[1].split("// END REMINDER IDENTIFIERS", 1)[0]


class ReminderIdentifiersTest(unittest.TestCase):
    def test_both_platforms_use_the_same_rule(self):
        self.assertEqual(block(SOURCES[0]), block(SOURCES[1]))

    @unittest.skipUnless(shutil.which("swiftc"), "Swift compiler required")
    def test_alarms_and_wallpaper_results_stay(self):
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / "main.swift"
            main.write_text("enum Reminders {" + block(SOURCES[0]) + "}" + CHECK)
            executable = Path(directory) / "test"
            compiled = subprocess.run(["swiftc", str(main), "-o", str(executable)], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            self.assertEqual(subprocess.run([str(executable)]).returncode, 0)


if __name__ == "__main__":
    unittest.main()
