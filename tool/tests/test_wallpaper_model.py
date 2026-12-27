"""Lock screen calendar model (ios/Runner/DailyWallpaperModel.swift), compiled as is."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class WallpaperModelTest(unittest.TestCase):
    @unittest.skipUnless(sys.platform == 'darwin' and shutil.which('swiftc'), 'CoreGraphics required')
    def test_model(self):
        with tempfile.TemporaryDirectory() as d:
            executable = Path(d) / 'test'
            compiled = subprocess.run([
                'swiftc', '-parse-as-library',
                str(ROOT / 'ios/Runner/DailyWallpaperModel.swift'),
                str(ROOT / 'ios/Runner/DailyWallpaperText.swift'),
                str(ROOT / 'tool/tests/wallpaper_model_test.swift'),
                '-o', str(executable),
            ], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('checks passed', result.stdout)


if __name__ == '__main__':
    unittest.main()
