"""tool/flutter.sh keeps the build results of each checkout apart (#1570)."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "flutter.sh"

FAKE_FLUTTER = """#!/bin/sh
case "$1" in
  clean) rm build ;;
  build) echo "$2" >> build/result ;;
esac
"""


class FlutterBuildFolderTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        sdk = self.root / "sdk/bin"
        sdk.mkdir(parents=True)
        (sdk / "flutter").write_text(FAKE_FLUTTER)
        (sdk / "flutter").chmod(0o755)

    def checkout(self, name):
        tool = self.root / name / "tool"
        tool.mkdir(parents=True)
        shutil.copy(SCRIPT, tool / "flutter.sh")
        self.addCleanup(self.remove_link_target, self.root / name / "build")
        return self.root / name

    def remove_link_target(self, build):
        if build.is_symlink():
            shutil.rmtree(os.path.realpath(build), ignore_errors=True)

    def flutter(self, checkout, *arguments, **environment):
        env = {**os.environ, "FLUTTER_ROOT": str(self.root / "sdk"), **environment}
        if not environment:
            env.pop("DAILY_FLUTTER_BUILD_DIR", None)
        subprocess.run(
            ["bash", str(checkout / "tool/flutter.sh"), *arguments], env=env, check=True
        )

    def result(self, checkout):
        return (checkout / "build/result").read_text().split()

    def test_two_checkouts_keep_their_own_results(self):
        first, second = self.checkout("first"), self.checkout("second")
        self.flutter(first, "build", "a")
        self.flutter(second, "build", "b")
        self.assertEqual(self.result(first), ["a"])
        self.assertEqual(self.result(second), ["b"])

    def test_clean_leaves_nothing_for_the_next_build(self):
        checkout = self.checkout("first")
        self.flutter(checkout, "build", "old")
        self.flutter(checkout, "clean")
        self.flutter(checkout, "build", "new")
        self.assertEqual(self.result(checkout), ["new"])

    def test_a_link_to_the_shared_folder_is_replaced(self):
        checkout = self.checkout("first")
        (checkout / "build").symlink_to("/tmp/daily-flutter-build")
        self.flutter(checkout, "build", "a")
        self.assertNotEqual(
            os.readlink(checkout / "build"), "/tmp/daily-flutter-build"
        )
        self.assertEqual(self.result(checkout), ["a"])

    def test_a_link_whose_folder_is_gone_is_made_again(self):
        checkout = self.checkout("first")
        self.flutter(checkout, "build", "a")
        shutil.rmtree(os.path.realpath(checkout / "build"))
        self.flutter(checkout, "build", "b")
        self.assertEqual(self.result(checkout), ["b"])

    def test_a_real_folder_and_a_chosen_folder_are_kept(self):
        checkout = self.checkout("first")
        (checkout / "build").mkdir()
        (checkout / "build/result").write_text("mine\n")
        self.flutter(checkout, "build", "a")
        self.assertEqual(self.result(checkout), ["mine", "a"])

        other, chosen = self.checkout("second"), self.root / "chosen"
        chosen.mkdir()
        (chosen / "result").write_text("kept\n")
        self.flutter(other, "build", "b", DAILY_FLUTTER_BUILD_DIR=str(chosen))
        self.assertEqual(os.readlink(other / "build"), str(chosen))
        self.assertEqual(self.result(other), ["kept", "b"])


if __name__ == "__main__":
    unittest.main()
