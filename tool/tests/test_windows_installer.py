"""The Windows installer removes old files only after the new ones are in place (#1568).

Inno Setup runs only on Windows, so this checks the script's wiring.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = (ROOT / "tool/windows/installer.iss").read_text(encoding="utf-8")


def section(name):
    return re.search(rf"^\[{name}\]\n(.*?)(?=^\[|\Z)", SCRIPT, re.S | re.M).group(1)


class WindowsInstallerTest(unittest.TestCase):
    def test_app_files_are_never_deleted_before_the_copy(self):
        # [InstallDelete] runs first: a failed copy would leave the old app
        # without its files.
        self.assertNotIn("flutter_assets", section("InstallDelete"))
        cleanup = SCRIPT[SCRIPT.index("procedure CurStepChanged"):]
        self.assertIn("CurStep = ssPostInstall", cleanup)
        self.assertIn(r"DeleteOldAssets(ExpandConstant('{app}\data\flutter_assets'))", cleanup)
        self.assertEqual(SCRIPT.count("DeleteOldAssets(ExpandConstant"), 1)

    def test_every_copied_asset_is_remembered(self):
        everything, assets = [
            line for line in section("Files").splitlines() if line.startswith("Source:")
        ]
        self.assertIn(r'Excludes: "\data\flutter_assets\*"', everything)
        self.assertIn(r'Release\data\flutter_assets\*"', assets)
        self.assertIn("AfterInstall: RememberAsset", assets)

    def test_only_the_apps_updater_stops_while_the_app_runs(self):
        header = (ROOT / "windows/runner/app_identity.h").read_text(encoding="utf-8")
        name = re.search(r"AppRunningMutex = '([^']+)'", SCRIPT).group(1)
        self.assertIn(f'L"{name}"', header)
        self.assertIn("StartedByAppUpdate() and CheckForMutexes(AppRunningMutex)", SCRIPT)
        updater = (ROOT / "lib/core/update/app_update_service.dart").read_text(encoding="utf-8")
        self.assertIn("/NOCLOSEAPPLICATIONS", updater)
        # AppMutex would ask everyone to close the app by hand.
        self.assertNotIn("AppMutex", section("Setup"))
        self.assertIn("CloseApplications=yes", section("Setup"))


if __name__ == "__main__":
    unittest.main()
