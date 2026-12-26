"""Compiles and runs the pure C++ rollover helpers used by the Windows mini calendar."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class WidgetDateRolloverCppTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which("clang++") or shutil.which("g++"), "a C++ compiler is required")
    def test_rollover_helpers(self):
        compiler = shutil.which("clang++") or shutil.which("g++")
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "rollover"
            build = subprocess.run(
                [compiler, "-std=c++17", "-Wall", "-Werror", "-UNDEBUG",
                 str(ROOT / "tool/tests/widget_date_rollover_test.cpp"), "-o", str(executable)],
                capture_output=True, text=True,
            )
            self.assertEqual(build.returncode, 0, build.stderr)
            run = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stderr)
            self.assertIn("checks passed", run.stdout)

    def test_windows_reads_the_time_zone_again(self):
        # #1482: localtime_s alone keeps the zone the process started with.
        header = (ROOT / "windows/runner/widget_date_rollover.h").read_text()
        self.assertLess(header.index("_tzset();"), header.index("return localtime_s("))
        for path in (ROOT / "windows/runner").glob("*.cpp"):
            self.assertNotIn("localtime_s(", path.read_text(), path.name)


if __name__ == "__main__":
    unittest.main()
