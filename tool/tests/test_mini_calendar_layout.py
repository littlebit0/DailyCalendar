"""Compiles and runs the sizes of the Windows mini calendar (#1497)."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class MiniCalendarLayoutTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which("clang++") or shutil.which("g++"), "a C++ compiler is required")
    def test_layout(self):
        compiler = shutil.which("clang++") or shutil.which("g++")
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "layout"
            build = subprocess.run(
                [compiler, "-std=c++17", "-Wall", "-Werror", "-UNDEBUG",
                 str(ROOT / "tool/tests/mini_calendar_layout_test.cpp"), "-o", str(executable)],
                capture_output=True, text=True,
            )
            self.assertEqual(build.returncode, 0, build.stderr)
            run = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stderr)
            self.assertIn("checks passed", run.stdout)


if __name__ == "__main__":
    unittest.main()
