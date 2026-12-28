#!/usr/bin/env python3
"""Fails when an app extension cannot load an @rpath library from inside the app.

Run on macOS with a built app:

    python3 tool/check_app_extension_libraries.py build/ios/iphoneos/Runner.app

Such an extension is killed by dyld before its first line runs, while the app
itself builds and works (#1918).
"""

import plistlib
import re
import subprocess
import sys
from pathlib import Path


def otool(option, binary):
    return subprocess.run(
        ["otool", option, str(binary)], check=True, capture_output=True, text=True
    ).stdout


def missing_libraries(app, binary, libraries, load_commands):
    """The @rpath entries of `otool -L` that no rpath of `otool -l` finds in [app]."""
    app = Path(app).resolve()
    folders = []
    for rpath in re.findall(r"cmd LC_RPATH\n.*\n\s*path (.+) \(offset", load_commands):
        # For the main executable both names mean its own folder.
        path = re.sub(r"^@(executable|loader)_path", lambda _: str(Path(binary).parent), rpath)
        folder = Path(path).resolve()
        # A folder outside the app, such as Xcode's, does not exist for users.
        if folder == app or app in folder.parents:
            folders.append(folder)
    missing = []
    for name, details in re.findall(r"^\s+@rpath/(\S+) \((.*)\)$", libraries, re.M):
        # dyld ignores a missing weak library.
        if details.endswith(", weak"):
            continue
        if not any((folder / name).is_file() for folder in folders) and name not in missing:
            missing.append(name)
    return missing


def extension_binaries(app):
    for extension in sorted(Path(app).rglob("*.appex")):
        contents = extension / "Contents"
        info = contents / "Info.plist" if contents.is_dir() else extension / "Info.plist"
        name = plistlib.loads(info.read_bytes())["CFBundleExecutable"]
        yield contents / "MacOS" / name if contents.is_dir() else extension / name


def main(app):
    binaries = list(extension_binaries(app))
    if not binaries:
        print(f"error: no app extension in {app}", file=sys.stderr)
        return 1
    failed = False
    for binary in binaries:
        missing = missing_libraries(app, binary, otool("-L", binary), otool("-l", binary))
        for name in missing:
            print(f"error: {binary}: no rpath finds {name} in the app", file=sys.stderr)
        if missing:
            failed = True
        else:
            print(f"ok: {binary}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
