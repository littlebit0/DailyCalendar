"""Widget and Siri colours match the Dart palette and stay readable (#81)."""

from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class EventPaletteTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which("swiftc"), "Swift compiler is required")
    def test_swift_palette(self):
        with tempfile.TemporaryDirectory(prefix="daily-event-palette-") as directory:
            executable = Path(directory) / "palette-test"
            subprocess.run(
                ["swiftc", "-O", str(ROOT / "apple_widgets/DailyEventPalette.swift"),
                 str(ROOT / "tool/tests/event_palette_test.swift"), "-o", str(executable)],
                check=True,
            )
            subprocess.run(
                [str(executable), str(ROOT / "tool/tests/fixtures/event_palette.json")],
                check=True,
            )


if __name__ == "__main__":
    unittest.main()
