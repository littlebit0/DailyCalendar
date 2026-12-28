"""Runs the script of platform-builds.yml that decides which native apps a pull
request builds, against temporary repositories (#1466)."""

import os
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path

WORKFLOW = Path(__file__).resolve().parents[2] / ".github/workflows/platform-builds.yml"

# One file of every place the script knows, and files that need no native build.
FILES = [
    "ios/Runner/AppDelegate.swift",
    "macos/Runner/MainFlutterWindow.swift",
    "apple_siri/DailySiriIntents.swift",
    "tool/macos_desktop_oauth_define.sh",
    "tool/check_app_extension_libraries.py",
    "linux/runner/main.cc",
    "packaging/linux/update",
    "third_party/plugin/plugin.dart",
    "pubspec.yaml",
    "pubspec.lock",
    ".github/workflows/platform-builds.yml",
    ".github/workflows/release-linux.yml",
    "android/app/build.gradle.kts",
    "windows/runner/main.cpp",
    "lib/main.dart",
    "test/ios/widget_test.dart",
    "docs/pubspec.yaml",
]


def step_script():
    """The `run: |` block of the step with `id: changes`, as GitHub runs it."""
    step = WORKFLOW.read_text(encoding="utf-8").split("        id: changes\n        run: |\n", 1)[1]
    lines = []
    for line in step.splitlines():
        if line.strip() and not line.startswith(" " * 10):
            break
        lines.append(line)
    return textwrap.dedent("\n".join(lines)) + "\n"


class NativeBuildSelectionTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.temp = Path(directory.name)
        self.repo = self.temp / "repo"
        self.repo.mkdir()
        self.git("init", "-q", "-b", "main")
        for name in FILES:
            self.write(name, f"{name}\n" * 20)
        self.commit("base")

    def git(self, *args):
        subprocess.run(
            ["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid",
             "-c", "commit.gpgsign=false", *args],
            cwd=self.repo, check=True, capture_output=True,
        )

    def write(self, name, text):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def commit(self, message):
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", message)

    def pull_request(self, change):
        """Checks out what GitHub does: the merge of [change] into a base that
        has moved on in native code of its own."""
        self.git("checkout", "-q", "-B", "topic", "main")
        change()
        self.commit("change")
        self.git("checkout", "-q", "-B", "base", "main")
        self.write("ios/base_only.swift", "base\n")
        self.write("linux/base_only.cc", "base\n")
        self.commit("base moves on")
        self.git("merge", "-q", "--no-ff", "-m", "merge", "topic")

    def run_step(self, event="pull_request"):
        output = self.temp / "output"
        output.write_text("")
        result = subprocess.run(
            ["bash", "-e", "-c", step_script()],
            cwd=self.repo, capture_output=True, text=True,
            env={**os.environ, "GITHUB_EVENT_NAME": event,
                 "RUNNER_TEMP": str(self.temp), "GITHUB_OUTPUT": str(output)},
        )
        return result, dict(line.split("=", 1) for line in output.read_text().splitlines())

    def assert_builds(self, *expected, event="pull_request"):
        result, outputs = self.run_step(event)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            outputs, {name: str(name in expected).lower() for name in ("apple", "linux")}
        )

    def test_a_changed_file_selects_its_platforms(self):
        both = ("apple", "linux")
        expected = dict(zip(FILES, [("apple",)] * 5 + [("linux",)] * 2 + [both] * 4 + [()] * 6))
        for name, builds in expected.items():
            with self.subTest(name=name):
                self.pull_request(lambda: self.write(name, "changed\n"))
                self.assert_builds(*builds)

    def test_a_file_name_outside_ascii_is_matched(self):
        self.pull_request(lambda: self.write("ios/위젯.swift", "new\n"))
        self.assert_builds("apple")

    def test_a_deletion_builds(self):
        self.pull_request(lambda: self.git("rm", "-q", "linux/runner/main.cc"))
        self.assert_builds("linux")

    def test_a_rename_counts_for_the_old_and_the_new_place(self):
        for old, new, builds in [
            ("ios/Runner/AppDelegate.swift", "docs/AppDelegate.swift", ("apple",)),
            ("lib/main.dart", "linux/main.dart", ("linux",)),
            ("macos/Runner/MainFlutterWindow.swift", "linux/window.swift", ("apple", "linux")),
        ]:
            with self.subTest(old=old, new=new):
                def move():
                    (self.repo / new).parent.mkdir(exist_ok=True)
                    self.git("mv", old, new)
                self.pull_request(move)
                self.assert_builds(*builds)

    def test_main_and_manual_runs_always_build(self):
        self.pull_request(lambda: self.write("lib/main.dart", "changed\n"))
        for event in ("push", "workflow_dispatch"):
            with self.subTest(event=event):
                self.assert_builds("apple", "linux", event=event)

    def test_an_unreadable_base_fails_instead_of_skipping(self):
        # The first commit has no parent, like a checkout that is too shallow.
        result, outputs = self.run_step()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(outputs, {})


if __name__ == "__main__":
    unittest.main()
