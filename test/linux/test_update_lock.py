"""The updater blocks Daily only while files are replaced, not while downloading."""

import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]

# Records each step and whether the launcher could start Daily during it.
FAKE_APT_GET = """#!/bin/sh
case " $* " in
  *" update "*) step=update ;;
  *" --download-only "*) step=download ;;
  *) step=install ;;
esac
if flock --shared --nonblock "$FAKE/lock" true 9>&-; then state=free; else state=blocked; fi
printf '%s %s %s\\n' "$step" "$state" "$*" >> "$FAKE/log"
if [ "$step" = download ] && [ -e "$FAKE/start-during-download" ]; then
  touch "$FAKE/running"
fi
"""


class UpdateLockTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = pathlib.Path(directory.name)
        script = (ROOT / "packaging/linux/update").read_text()
        for real, fake in (
            ("PATH=/usr/sbin:", f"PATH={self.root}:/usr/sbin:"),
            ("/run/dailycalendar/runtime.lock", str(self.root / "lock")),
            ("/etc/apt/sources.list.d/dailycalendar.sources", str(self.root / "lock")),
            ("/usr/share/keyrings/dailycalendar-archive-keyring.asc", str(self.root / "lock")),
        ):
            self.assertIn(real, script)
            script = script.replace(real, fake)
        (self.root / "lock").touch()
        self.tool("update", script)
        self.tool("apt-get", FAKE_APT_GET)
        self.tool("apt-mark", '#!/bin/sh\ncat "$FAKE/held" 2>/dev/null || true\n')
        self.tool("pgrep", '#!/bin/sh\n[ -e "$FAKE/running" ]\n')

    def tool(self, name, text):
        path = self.root / name
        path.write_text(text)
        path.chmod(0o755)

    def update(self):
        subprocess.run(
            [str(self.root / "update")],
            env={**os.environ, "FAKE": str(self.root)},
            check=True,
            timeout=30,
            capture_output=True,
        )
        log = self.root / "log"
        lines = log.read_text().splitlines() if log.exists() else []
        log.unlink(missing_ok=True)
        return [line.split(" ", 2) for line in lines]

    def test_daily_can_start_until_files_are_replaced(self):
        steps = self.update()
        self.assertEqual(
            [step[:2] for step in steps],
            [["update", "free"], ["download", "free"], ["install", "blocked"]],
        )
        for _, _, arguments in steps[1:]:
            self.assertIn("--only-upgrade --no-remove", arguments)
        self.assertIn("--no-download", steps[2][2])

    def test_daily_started_during_the_download_defers_the_install(self):
        (self.root / "start-during-download").touch()
        self.assertEqual([step[0] for step in self.update()], ["update", "download"])
        # Closed again: the next check installs.
        (self.root / "start-during-download").unlink()
        (self.root / "running").unlink()
        self.assertEqual(self.update()[-1][0], "install")

    def test_a_running_or_held_daily_downloads_nothing(self):
        (self.root / "running").touch()
        self.assertEqual(self.update(), [])
        (self.root / "running").unlink()
        with subprocess.Popen(
            ["flock", "--shared", str(self.root / "lock"), "sh", "-c", "echo held; read _"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
        ) as launcher:
            launcher.stdout.readline()
            self.assertEqual(self.update(), [])
            launcher.communicate(b"\n")
        (self.root / "held").write_text("dailycalendar\n")
        self.assertEqual(self.update(), [])


if __name__ == "__main__":
    unittest.main()
