"""Every macOS build path must carry the Desktop OAuth client secret."""
import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "tool/macos_desktop_oauth_define.sh"
PROJECT = (ROOT / "macos/Runner.xcodeproj/project.pbxproj").read_text()


def encode(value):
    return base64.b64encode(value.encode()).decode()


class MacosDesktopOauthDefineTest(unittest.TestCase):
    def test_assemble_phase_sources_the_script_first(self):
        phase = next(
            line
            for line in PROJECT.splitlines()
            if "macos_assemble.sh" in line and "embed" not in line
        )
        self.assertIn("tool/macos_desktop_oauth_define.sh", phase)
        self.assertLess(
            phase.index("macos_desktop_oauth_define.sh"),
            phase.index("macos_assemble.sh"),
        )

    @unittest.skipUnless(sys.platform == "darwin", "uses macOS plutil and base64")
    def test_adds_the_local_secret_only_when_missing(self):
        long_secret = "file-" + "s" * 90
        for config, defines, expected in [
            ({"installed": {"client_secret": "file"}}, "", ["SECRET=file"]),
            ({"client_secret": long_secret}, "", [f"SECRET={long_secret}"]),
            (
                {"installed": {"client_secret": "file"}},
                encode("OTHER=1"),
                ["OTHER=1", "SECRET=file"],
            ),
            (
                {"installed": {"client_secret": "file"}},
                encode("GOOGLE_DESKTOP_CLIENT_SECRET=given"),
                ["SECRET=given"],
            ),
            (None, encode("OTHER=1"), ["OTHER=1"]),
        ]:
            with self.subTest(expected=expected), tempfile.TemporaryDirectory() as home:
                path = Path(home) / "Library/Application Support/Daily"
                path.mkdir(parents=True)
                if config is not None:
                    (path / "google_desktop_oauth.json").write_text(json.dumps(config))
                result = subprocess.run(
                    ["/bin/sh", "-ec", f'. "{SCRIPT}"; printf "RESULT:%s" "$DART_DEFINES"'],
                    env={"HOME": home, "PATH": os.environ["PATH"], "DART_DEFINES": defines},
                    capture_output=True,
                    text=True,
                    check=True,
                )
                log, value = result.stdout.split("RESULT:")
                actual = [
                    base64.b64decode(item).decode().replace("GOOGLE_DESKTOP_CLIENT_", "")
                    for item in value.split(",")
                ]
                self.assertEqual(actual, expected)
                self.assertEqual("warning:" in log, config is None)
                self.assertNotIn("file", log + result.stderr)


if __name__ == "__main__":
    unittest.main()
