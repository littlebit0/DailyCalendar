"""Sungshin and Ulsan fetches stop on a response that was cut off (#1486)."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

TOOLS = Path(__file__).resolve().parents[2] / "tool/timetable"

# Answers the queue server, and gives the prepared body and exit code to every
# other request. Writes to -o and prints the status like `-w %{http_code}`.
FAKE_CURL = f"""#!{sys.executable}
import json, os, sys
args = sys.argv[1:]
plan = json.load(open(os.environ["FAKE_CURL"]))
url = next(a for a in args if a.startswith("https://") and args[args.index(a) - 1] != "-e")
with open(os.environ["FAKE_CURL"] + ".log", "a") as log:
    log.write(url + "\\n")
if "nfn.sungshin" in url:
    sys.stdout.write("result='5001:200:key=K&nwait=0'")
    sys.exit(0)
if "-o" in args:
    open(args[args.index("-o") + 1], "w").write(plan["body"])
    sys.stdout.write("200")
else:
    sys.stdout.write(plan["body"])
sys.exit(plan["exit"])
"""

PLAN = "<html><body>9/1 9/2 9/3</body></html>"


class FetchTruncatedResponseTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        (self.root / "bin").mkdir()
        curl = self.root / "bin/curl"
        curl.write_text(FAKE_CURL)
        curl.chmod(0o755)
        self.out = self.root / "out"
        self.out.mkdir()
        (self.out / "ua.txt").write_text("test")

    def fetch(self, tool, *arguments, body, code):
        plan = self.root / "plan.json"
        plan.write_text(json.dumps({"body": body, "exit": code}))
        return subprocess.run(
            [sys.executable, str(TOOLS / tool), str(self.out), *arguments],
            env={
                **os.environ,
                "PATH": f"{self.root / 'bin'}{os.pathsep}{os.environ['PATH']}",
                "FAKE_CURL": str(plan),
            },
            capture_output=True,
            text=True,
        )

    def syllabus(self, body, code):
        return self.fetch(
            "fetch_sungshin.py", "syllabus", "2026:S:O:D:123:01:E", body=body, code=code
        )

    def test_a_whole_sungshin_syllabus_is_saved(self):
        result = self.syllabus(PLAN, 0)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.out / "plan_123_01.html").read_text(), PLAN)

    def test_a_cut_off_sungshin_syllabus_is_not_saved(self):
        for body, code in ((PLAN[:20], 28), (PLAN[:20], 18), ("", 28), (PLAN[:20], 0), ("", 0)):
            with self.subTest(body=body, code=code):
                self.assertNotEqual(self.syllabus(body, code).returncode, 0)
                self.assertFalse((self.out / "plan_123_01.html").exists())
                # The place in the queue is given back even then.
                log = (self.root / "plan.json.log").read_text().split()
                self.assertIn("opcode=5004", log[-1])

    def test_a_cut_off_ulsan_page_stops_the_crawl(self):
        result = self.fetch("fetch_ulsan.py", body=PLAN, code=18)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("curl exit code 18", result.stderr)
        self.assertFalse((self.out / "colleges.json").exists())


if __name__ == "__main__":
    unittest.main()
