"""Published releases are never rewritten, and a draft's checksums stay true."""

import hashlib
import json
import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parents[1]

# Stands in for `gh api`: answers from files, and fails like an API error when
# the file for the request is missing.
FAKE_GH = """#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  "api --paginate repos/owner/repo/releases?per_page=100 --jq "*)
    [[ -f "$FAKE_GH_DIR/releases.json" ]] || { echo "gh: HTTP 502" >&2; exit 1; }
    jq -r "$5" "$FAKE_GH_DIR/releases.json" ;;
  "api -H Accept: application/octet-stream repos/owner/repo/releases/assets/"*)
    cat "$FAKE_GH_DIR/asset-${4##*/}" ;;
  *) echo "unexpected request: $*" >&2; exit 2 ;;
esac
"""


def release(tag, draft, assets=()):
    return {
        "tag_name": tag,
        "draft": draft,
        "html_url": f"https://example.invalid/{tag}",
        "assets": [{"id": id, "name": name} for id, name in assets],
    }


def line(content, name):
    return f"{hashlib.sha256(content).hexdigest()}  {name}"


class ReleasePublishGuardTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        gh = self.root / "gh"
        gh.write_text(FAKE_GH, encoding="utf-8")
        gh.chmod(gh.stat().st_mode | stat.S_IXUSR)
        self.dist = self.root / "dist"
        self.dist.mkdir()

    def run_script(self, script, releases, *arguments):
        if releases is not None:
            (self.root / "releases.json").write_text(json.dumps(releases))
        return subprocess.run(
            ["bash", str(TOOL / script), "owner/repo", "v1.2.3", *arguments],
            env={
                **os.environ,
                "PATH": f"{self.root}{os.pathsep}{os.environ['PATH']}",
                "FAKE_GH_DIR": str(self.root),
            },
            capture_output=True,
            text=True,
        )

    def guard(self, releases):
        return self.run_script("require_unpublished_release.sh", releases)

    def test_a_published_release_blocks_and_says_what_to_do(self):
        result = self.guard([release("v1.2.4", True), release("v1.2.3", False)])
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("v1.2.3 is already published", result.stderr)
        self.assertIn("Raise the patch version", result.stderr)

    def test_a_draft_or_a_missing_release_passes(self):
        for releases in (
            [],
            [release("v1.2.3", True)],
            [release("v1.2.2", False), release("v1.2.30", False)],
        ):
            with self.subTest(releases=releases):
                result = self.guard(releases)
                self.assertEqual(result.returncode, 0, result.stderr)

    def test_an_unanswered_lookup_blocks(self):
        self.assertNotEqual(self.guard(None).returncode, 0)

    def refresh(self, releases):
        return self.run_script(
            "refresh_draft_checksums.sh", releases, str(self.dist)
        )

    def test_a_draft_keeps_other_lines_and_gets_the_new_values(self):
        (self.dist / "daily.ipa").write_bytes(b"new ipa")
        (self.dist / "daily.dmg").write_bytes(b"new dmg")
        (self.root / "asset-7").write_text(
            "\n".join(
                [
                    line(b"old ipa", "daily.ipa"),
                    line(b"old dmg", "daily.dmg"),
                    line(b"apk", "daily.apk"),
                ]
            )
            + "\n"
        )
        result = self.refresh(
            [
                release("v1.2.2", False, [(6, "SHA256SUMS")]),
                release("v1.2.3", True, [(5, "daily.apk"), (7, "SHA256SUMS")]),
            ]
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            sorted((self.dist / "SHA256SUMS").read_text().splitlines()),
            sorted(
                [
                    line(b"new ipa", "daily.ipa"),
                    line(b"new dmg", "daily.dmg"),
                    line(b"apk", "daily.apk"),
                ]
            ),
        )

    def test_without_listed_checksums_nothing_is_added(self):
        (self.dist / "daily.ipa").write_bytes(b"ipa")
        for releases in ([], [release("v1.2.3", True, [(5, "daily.apk")])]):
            with self.subTest(releases=releases):
                result = self.refresh(releases)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertFalse((self.dist / "SHA256SUMS").exists())

    def test_an_unreadable_draft_stops_before_the_upload(self):
        (self.dist / "daily.ipa").write_bytes(b"ipa")
        self.assertNotEqual(self.refresh(None).returncode, 0)
        self.assertNotEqual(
            self.refresh([release("v1.2.3", True, [(7, "SHA256SUMS")])]).returncode,
            0,
        )


if __name__ == "__main__":
    unittest.main()
