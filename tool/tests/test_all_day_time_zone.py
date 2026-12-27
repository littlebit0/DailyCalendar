"""One calendar database opened in several time zones, each in its own process (#1350)."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
TEST = 'test/features/events/all_day_time_zone_test.dart'


@unittest.skipUnless(shutil.which('flutter'), 'Flutter required')
class AllDayTimeZoneTest(unittest.TestCase):
    def run_step(self, database, step, zone):
        result = subprocess.run(
            ['flutter', 'test', '--no-pub', '--reporter', 'expanded', TEST],
            cwd=ROOT,
            env={**os.environ, 'TZ': zone, 'DAILY_ZONE_DB': str(database), 'DAILY_ZONE_STEP': step},
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, f'{step} in {zone}:\n{result.stdout[-6000:]}{result.stderr[-2000:]}')
        self.assertIn('+1', result.stdout, f'{step} in {zone} ran no test')

    def check(self, saved_in, opened_in):
        """Reads in every zone, edits in the last one, and reads back home."""
        with tempfile.TemporaryDirectory() as folder:
            database = Path(folder) / 'daily.sqlite'
            self.run_step(database, 'write', saved_in)
            for zone in opened_in:
                self.run_step(database, 'read', zone)
            self.run_step(database, 'edit', opened_in[-1])
            for zone in [opened_in[-1], saved_in]:
                self.run_step(database, 'read-edited', zone)

    def test_saved_in_seoul(self):
        self.check('Asia/Seoul', ['America/New_York', 'Pacific/Honolulu', 'Europe/London'])

    def test_saved_in_new_york(self):
        self.check('America/New_York', ['Pacific/Auckland', 'Asia/Seoul'])

    def test_same_winter_offset_without_daylight_saving(self):
        self.check('Europe/London', ['Atlantic/Reykjavik'])

    def test_across_the_date_line(self):
        # Midnight in Samoa and in American Samoa is the same instant, a day apart.
        self.check('Pacific/Apia', ['Pacific/Pago_Pago'])


if __name__ == '__main__':
    unittest.main()
