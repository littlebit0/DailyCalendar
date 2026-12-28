"""The check that an extension's @rpath libraries are inside the app (#1918)."""
from pathlib import Path
import tempfile
import unittest

from tool.check_app_extension_libraries import missing_libraries

LIBRARY = "OrderedSet.framework/Versions/A/OrderedSet"
LINKED = f"""Widgets:
\t@rpath/{LIBRARY} (compatibility version 1.0.0, current version 1.0.0)
\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1359.40.3)
"""


def rpaths(*paths):
    return "".join(
        f"Load command {index}\n          cmd LC_RPATH\n      cmdsize 48\n"
        f"         path {path} (offset 12)\n"
        for index, path in enumerate(paths)
    )


class AppExtensionLibrariesTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.app = self.root / "Daily.app"
        self.binary = self.app / "Contents/PlugIns/Widgets.appex/Contents/MacOS/Widgets"
        for path in [self.binary, self.app / "Contents/Frameworks" / LIBRARY]:
            path.parent.mkdir(parents=True)
            path.touch()

    def missing(self, libraries, *paths):
        return missing_libraries(self.app, self.binary, libraries, rpaths(*paths))

    def test_library_no_rpath_reaches_is_missing(self):
        # The rpaths of the widget in the released 4.3.1 app.
        self.assertEqual(
            self.missing(
                LINKED,
                "/usr/lib/swift",
                "@executable_path/../Frameworks",
                "@loader_path/Frameworks",
                "@executable_path/../../Frameworks",
            ),
            [LIBRARY],
        )

    def test_library_in_the_app_is_found(self):
        for start in ["@executable_path", "@loader_path"]:
            self.assertEqual(self.missing(LINKED, f"{start}/../../../../Frameworks"), [])

    def test_library_outside_the_app_does_not_count(self):
        outside = self.root / "Products" / LIBRARY
        outside.parent.mkdir(parents=True)
        outside.touch()
        self.assertEqual(self.missing(LINKED, self.root / "Products"), [LIBRARY])

    def test_weak_and_system_libraries_are_ignored(self):
        self.assertEqual(self.missing(LINKED.replace("1.0.0)", "1.0.0, weak)")), [])
        self.assertEqual(self.missing("Widgets:\n\t/usr/lib/libobjc.A.dylib (current version 1)\n"), [])


if __name__ == "__main__":
    unittest.main()
