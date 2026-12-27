import importlib.util
import json
import pathlib
import tempfile
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("reminders", ROOT / "packaging/linux/reminders.py")
reminders = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reminders)


class ReminderTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.directory = pathlib.Path(self.temporary.name)
        self.addCleanup(self.temporary.cleanup)

    def write(self, identifier=1, due=100, **old):
        record = dict(id=identifier, title="Meeting", body="Details", scheduledAt=due, **old)
        reminders.save(self.directory / f"{identifier}.json", record)

    def test_future_not_delivered(self):
        self.write(due=200)
        reminders.deliver(self.directory, 100, lambda _: self.fail("Early delivery"))
        self.assertTrue((self.directory / "1.json").exists())

    def test_due_delivered_once(self):
        self.write()
        sent = []
        reminders.deliver(self.directory, 120, lambda r: sent.append(r) or True)
        reminders.deliver(self.directory, 121, lambda r: sent.append(r) or True)
        self.assertEqual(len(sent), 1)

    def test_failed_delivery_retained_then_expires(self):
        self.write()
        reminders.deliver(self.directory, 120, lambda _: False)
        self.assertTrue((self.directory / "1.json").exists())
        reminders.deliver(self.directory, 401, lambda _: self.fail("Stale reminder"))
        self.assertFalse((self.directory / "1.json").exists())

    def test_record_of_an_older_version_is_delivered_once(self):
        # Older versions also stored a repeat flag.
        self.write(identifier=1, repeatsDaily=True)
        self.write(identifier=2, repeatsDaily=False)
        self.write(identifier=3)
        sent = []
        for now in (120, 121):
            reminders.deliver(self.directory, now, lambda r: sent.append(r["id"]) or True)
        self.assertEqual(sent, [1, 2, 3])
        self.assertEqual(list(self.directory.glob("*.json")), [])

    def test_update_replaces_same_id_not_same_title(self):
        self.write(identifier=1)
        self.write(identifier=2)
        self.write(identifier=1, due=500)
        sent = []
        reminders.deliver(self.directory, 120, lambda r: sent.append(r["id"]) or True)
        self.assertEqual(sent, [2])

    def test_cancel_all_removes_every_reminder(self):
        self.write(identifier=1)
        self.write(identifier=-2)
        (self.directory / "3.invalid").write_text("kept for investigation")
        with mock.patch.object(reminders.sys, "argv", ["reminders", "cancel-all"]), \
                mock.patch.object(reminders.os, "geteuid", return_value=1000), \
                mock.patch.object(reminders, "data_directory", return_value=self.directory):
            reminders.main()
            reminders.main()
        self.assertEqual(list(self.directory.glob("*.json")), [])
        self.assertTrue((self.directory / "3.invalid").exists())

    def test_batch_answers_each_request_and_one_bad_one_changes_nothing_else(self):
        self.write(identifier=1)
        good = dict(id=2, title="Meeting", body="Details", scheduledAt=200, repeatsDaily=False)
        answers = []
        reminders.batch(self.directory, [
            json.dumps({"schedule": good}),
            "not json",
            json.dumps([]),
            json.dumps({"schedule": dict(good, id=3, title=None)}),
            json.dumps({"cancel": "../4"}),
            json.dumps({"schedule": dict(good, id=5)}),
            json.dumps({"cancel": 5}),
        ], answers.append)
        self.assertEqual(answers, ["ok", "error", "error", "error", "error", "ok", "ok"])
        self.assertEqual(sorted(path.name for path in self.directory.glob("*.json")), ["1.json", "2.json"])
        self.assertEqual(json.loads((self.directory / "2.json").read_text()), good)

    def test_corrupt_record_preserved_without_blocking_others(self):
        (self.directory / "1.json").write_text("broken")
        self.write(identifier=2)
        reminders.deliver(self.directory, 120, lambda _: True)
        self.assertTrue((self.directory / "1.invalid").exists())
        self.assertFalse((self.directory / "2.json").exists())

    def test_reject_path_or_command_as_id(self):
        with self.assertRaises(ValueError):
            reminders.validate(dict(id="../bad", title="", body="", scheduledAt=0))


if __name__ == "__main__":
    unittest.main()
