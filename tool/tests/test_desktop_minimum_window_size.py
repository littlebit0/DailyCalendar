"""The Windows and Linux windows must not shrink below the calendar toolbar.

The runners cannot be built on the machines that run this check, so it verifies
the wiring in the source; their CI jobs compile the code. The toolbar at this
width is covered by test/features/calendar/calendar_header_test.dart.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
MAIN = (ROOT / "windows/runner/main.cpp").read_text()
WINDOW = (ROOT / "windows/runner/win32_window.cpp").read_text()
LINUX = (ROOT / "linux/runner/my_application.cc").read_text()


class DesktopMinimumWindowSizeTest(unittest.TestCase):
    def test_windows_sets_the_minimum_before_creating_the_window(self):
        call = "window.SetMinimumSize(Win32Window::Size(640, 480));"
        self.assertLess(MAIN.index(call), MAIN.index("window.Create("))

    def test_windows_scales_the_minimum_to_the_monitor(self):
        handler = re.search(r"case WM_GETMINMAXINFO: \{(.*?)\n    \}", WINDOW, re.S).group(1)
        self.assertIn("FlutterDesktopGetDpiForHWND(hwnd) / 96.0", handler)
        for side in ("width", "height"):
            self.assertIn(f"Scale(minimum_size_.{side}, scale_factor)", handler)

    def test_linux_uses_the_same_minimum(self):
        self.assertIn("geometry.min_width = 640;", LINUX)
        self.assertIn("geometry.min_height = 480;", LINUX)
        self.assertLess(
            LINUX.index("gtk_window_set_geometry_hints(window, nullptr, &geometry, GDK_HINT_MIN_SIZE)"),
            LINUX.index("FlView* view = fl_view_new"),
        )


if __name__ == "__main__":
    unittest.main()
