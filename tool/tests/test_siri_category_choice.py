"""Siri never puts an event into the locked holiday category (#1535)."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
CHECK = r'''
import Foundation
%s
func set(_ value: String?) {
  UserDefaults.standard.set(value, forKey: "flutter.eventCategories")
}
@main struct Check {
  static func main() {
    let defaults = UserDefaults.standard
    defer { defaults.removeObject(forKey: "flutter.eventCategories") }
    defaults.removeObject(forKey: "flutter.eventCategories")
    precondition(DailySiriPreferences.category(matching: "default")?.id == "basic")
    for name in ["holiday", "Holidays", "공휴일", "祝日", "國定假日"] {
      precondition(DailySiriPreferences.category(matching: name) == nil, name)
    }
    set(#"[{"id":"holiday","label":"쉬는 날"},{"id":"work","label":"업무"}]"#)
    precondition(DailySiriPreferences.category(matching: "쉬는 날") == nil)
    precondition(DailySiriPreferences.category(matching: "업무")?.id == "work")
    precondition(DailySiriPreferences.usableCategories.map(\.id) == ["work"])
    // Holidays keep their colour from the full list.
    precondition(DailySiriPreferences.categories.count == 2)
    print("Siri category checks passed")
  }
}
'''


class SiriCategoryChoiceTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_holiday_is_not_a_choice(self):
        source = (ROOT / 'apple_siri/DailySiriIntents.swift').read_text()
        start = source.index('private struct DailySiriCategory')
        end = source.index('private enum DailySiriText', start)
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / 'check.swift'
            main.write_text(CHECK % source[start:end])
            executable = Path(directory) / 'check'
            compiled = subprocess.run(
                ['swiftc', '-parse-as-library', str(main), '-o', str(executable)],
                capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('Siri category checks passed', result.stdout)


if __name__ == '__main__':
    unittest.main()
