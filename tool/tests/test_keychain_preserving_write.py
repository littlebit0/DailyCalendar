"""A failed write to Apple's secure storage keeps the value that was there."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (
    ROOT / "third_party/flutter_secure_storage_darwin/darwin/flutter_secure_storage_darwin"
    / "Sources/flutter_secure_storage_darwin/PreservingKeychainWrite.swift"
)


class KeychainPreservingWriteTest(unittest.TestCase):
    # The test adds and removes an item in the login keychain. Only the
    # throwaway CI runner may do that without someone asking for it.
    @unittest.skipUnless(
        os.environ.get("GITHUB_ACTIONS") == "true", "writes to the login keychain"
    )
    def test_write_policy_and_live_update(self):
        with tempfile.TemporaryDirectory(prefix="daily-keychain-write-") as directory:
            executable = Path(directory) / "keychain-test"
            subprocess.run(
                ["swiftc", "-parse-as-library", str(SOURCE),
                 str(ROOT / "tool/tests/keychain_preserving_write_test.swift"),
                 "-o", str(executable)],
                check=True,
            )
            result = subprocess.run(
                [str(executable)], check=True, capture_output=True, text=True
            )
        self.assertIn("13 Keychain write policy cases passed", result.stdout)
        # Without this line the live part was left out.
        self.assertIn("stripped search query passed", result.stdout)


if __name__ == "__main__":
    unittest.main()
