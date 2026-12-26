"""Production Apple widget queue and optimistic update, in a temporary container."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
ROOT = Path(__file__).resolve().parents[2]


def shared_store_block():
    """Production namespace helper (#388); the namespace comes from DAILY_TEST_NAMESPACE."""
    widget = (ROOT / 'apple_widgets/DailyWidgets.swift').read_text()
    block = widget.split('// BEGIN DAILY SHARED STORE NAMESPACE', 1)[1].split('// END DAILY SHARED STORE NAMESPACE', 1)[0]
    lookup = '(Bundle.main.object(forInfoDictionaryKey: "DailySharedStoreNamespace") as? String)'
    assert lookup in block
    return block.replace(lookup, 'ProcessInfo.processInfo.environment["DAILY_TEST_NAMESPACE"]') + '\n'

class WidgetOccurrenceActionTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_selected_occurrence_only(self):
        source = (ROOT / 'apple_widgets/DailyWidgets.swift').read_text()
        store = source.split('private enum DailyWidgetTodoActionStore {', 1)[1].split('\n@available(iOS 17.0, macOS 14.0, *)\nstruct DailyToggleTodoIntent', 1)[0]
        store = 'private enum DailyWidgetTodoActionStore {' + store
        store = store.replace('FileManager.default.containerURL(\n      forSecurityApplicationGroupIdentifier: appGroup\n    )', 'Optional(testDirectory)')
        store = store[:store.index('  private static func notifyApp()')] + '  private static func notifyApp() {}\n}\n'
        harness = '''import Foundation
let testDirectory = URL(fileURLWithPath: CommandLine.arguments[1])
let snapshotFileName = "snapshot.json"
let todoActionsFileName = "actions.json"
let first = "series@2026-10-15T09:00:00.000"
let second = "series@2026-10-16T09:00:00.000"
let rows: [[String: Any]] = [(first, 1_792_026_000_000), (second, 1_792_112_400_000)].map {
  ["id": $0.0, "eventId": "series", "completed": false, "allDay": false, "startAt": $0.1]
}
let url = testDirectory.appendingPathComponent(snapshotFileName)
try JSONSerialization.data(withJSONObject: ["todayEvents": rows, "scheduleEvents": rows,
  "nextMonth": ["month": "2026-11", "monthDays": [["date": "2026-10-15", "events": rows]]]]).write(to: url)
try DailyWidgetTodoActionStore.append(eventId: "series", completed: true, occurrenceId: first)
let snapshot = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
let events = snapshot["todayEvents"] as! [[String: Any]]
// The completed occurrence moves below the open one (#1270).
assert(events[0]["id"] as? String == second && events[0]["completed"] as? Bool == false)
assert(events[1]["id"] as? String == first && events[1]["completed"] as? Bool == true)
let nextDays = (snapshot["nextMonth"] as! [String: Any])["monthDays"] as! [[String: Any]]
assert((nextDays[0]["events"] as! [[String: Any]]).map { $0["completed"] as! Bool } == [true, false])
let actions = try JSONSerialization.jsonObject(with: Data(contentsOf: testDirectory.appendingPathComponent(todoActionsFileName))) as! [[String: Any]]
assert(actions[0]["eventId"] as? String == "series")
assert(actions[0]["occurrenceId"] as? String == first)
try DailyWidgetTodoActionStore.append(eventId: "series", completed: false, occurrenceId: first)
let undone = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
let reopened = undone["todayEvents"] as! [[String: Any]]
// Reopened, it returns to its start-time place.
assert(reopened[0]["id"] as? String == first && reopened[0]["completed"] as? Bool == false)
print("widget occurrence checks passed")
'''
        with tempfile.TemporaryDirectory() as d:
            path = Path(d)
            (path / 'main.swift').write_text(harness.replace('import Foundation\n', 'import Foundation\n' + shared_store_block(), 1) + store)
            compiled = subprocess.run(['swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(path / 'test'), d], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('widget occurrence checks passed', result.stdout)


class WidgetQueueConcurrencyTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_acknowledge_never_drops_concurrent_appends(self):
        widget = (ROOT / 'apple_widgets/DailyWidgets.swift').read_text()
        store = 'private enum DailyWidgetTodoActionStore {' + widget.split('private enum DailyWidgetTodoActionStore {', 1)[1].split('\n@available(iOS 17.0, macOS 14.0, *)\nstruct DailyToggleTodoIntent', 1)[0]
        store = store.replace('FileManager.default.containerURL(\n      forSecurityApplicationGroupIdentifier: appGroup\n    )', 'Optional(testDirectory)')
        store = store[:store.index('  private static func notifyApp()')] + '  private static func notifyApp() {}\n}\n'
        # The production app-side lock/read/write helpers (iOS and macOS share them).
        app = {}
        for name, marker_end in (('ios/Runner/AppDelegate.swift', '\n}\n\nprivate final class DailySiriLogsBridge'),
                                 ('macos/Runner/MainFlutterWindow.swift', '\n}\n\nprivate final class DailySiriLogsBridge')):
            text = (ROOT / name).read_text()
            body = text.split('  /// Serializes read-modify-write', 1)[1].split(marker_end, 1)[0]
            app[name] = '  /// Serializes read-modify-write' + body
        harness = '''import Foundation
let testDirectory = URL(fileURLWithPath: CommandLine.arguments[1])
let snapshotFileName = "snapshot.json"
let todoActionsFileName = "actions.json"
enum AppAck {
  static func containerURL() throws -> URL { testDirectory }
%s
  static func acknowledgeAll() throws -> [String] {
    var acknowledged: [String] = []
    try withTodoActionsLock(in: try containerURL()) {
      let current = try loadTodoActions()
      acknowledged = current.compactMap { $0["token"] as? String }
      try writeTodoActions([])
    }
    return acknowledged
  }
}
let mode = CommandLine.arguments[2]
if mode == "append" {
  for _ in 0..<40 {
    try DailyWidgetTodoActionStore.append(eventId: "e", completed: true)
  }
} else {
  var acknowledged: [String] = []
  for _ in 0..<400 {
    acknowledged += try AppAck.acknowledgeAll()
    usleep(2000)
  }
  print(acknowledged.joined(separator: ","))
}
''' % app['ios/Runner/AppDelegate.swift']
        with tempfile.TemporaryDirectory() as d:
            path = Path(d)
            (path / 'main.swift').write_text(harness.replace('import Foundation\n', 'import Foundation\n' + shared_store_block(), 1) + store)
            compiled = subprocess.run(['swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            work = path / 'container'
            work.mkdir()
            acker = subprocess.Popen([str(path / 'test'), str(work), 'ack'], stdout=subprocess.PIPE, text=True)
            appenders = [subprocess.Popen([str(path / 'test'), str(work), 'append']) for _ in range(4)]
            for process in appenders:
                self.assertEqual(process.wait(timeout=120), 0)
            out, _ = acker.communicate(timeout=120)
            self.assertEqual(acker.returncode, 0)
            acknowledged = [t for t in out.strip().split(',') if t]
            import json
            remaining = [a['token'] for a in json.loads((work / 'actions.json').read_text() or '[]')] if (work / 'actions.json').exists() else []
            # 4 appenders x 40 requests; every one is either processed or still queued once.
            self.assertEqual(len(acknowledged) + len(remaining), 160)
            self.assertEqual(len(set(acknowledged) | set(remaining)), 160)

    def test_widget_rewrites_the_snapshot_inside_the_queue_lock(self):
        # #920: a toggle's snapshot read-modify-write must not interleave with the app's write.
        widget = (ROOT / 'apple_widgets/DailyWidgets.swift').read_text()
        append = widget.split('  static func append(eventId: String', 1)[1].split('  private static func withTodoActionsLock', 1)[0]
        locked = append.split('    try withTodoActionsLock(in: containerURL) {\n', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('try updateSnapshot(', locked)
        self.assertNotIn('updateSnapshot(', append.replace(locked, ''))

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_app_snapshot_write_waits_for_the_queue_lock(self):
        # #920: while the widget holds the lock, the app must not replace the snapshot.
        import fcntl
        import time
        harness = '''import Foundation
let testDirectory = URL(fileURLWithPath: CommandLine.arguments[1])
let snapshotFileName = "snapshot.json"
enum App {
  static func containerURL() throws -> URL { testDirectory }
%s
}
'''
        for name in ('ios/Runner/AppDelegate.swift', 'macos/Runner/MainFlutterWindow.swift'):
            text = (ROOT / name).read_text()
            body = text.split('  /// The widget rewrites this file', 1)[1].split('\n\n  private static func loadTodoActions', 1)[0]
            # The channel handler must not wait for that lock on the platform thread.
            self.assertIn('snapshotQueue.async {\n          do {\n            try writeSnapshot(snapshot)', text, name)
            with tempfile.TemporaryDirectory() as d:
                path = Path(d)
                (path / 'main.swift').write_text(
                    harness % ('  /// The widget rewrites this file' + body.replace('private static func writeSnapshot', 'static func writeSnapshot'))
                    + 'try App.writeSnapshot(["revision": 2])\n')
                compiled = subprocess.run(['swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], capture_output=True, text=True)
                self.assertEqual(compiled.returncode, 0, compiled.stderr)
                work = path / 'container'
                work.mkdir()
                snapshot = work / 'snapshot.json'
                snapshot.write_text('{"revision": 1}')
                with open(work / 'daily-widget-todo-actions.lock', 'w') as lock:
                    fcntl.flock(lock, fcntl.LOCK_EX)
                    app = subprocess.Popen([str(path / 'test'), str(work)], stderr=subprocess.PIPE, text=True)
                    time.sleep(1)
                    self.assertIsNone(app.poll(), name)
                    self.assertEqual(snapshot.read_text(), '{"revision": 1}', name)
                    fcntl.flock(lock, fcntl.LOCK_UN)
                _, error = app.communicate(timeout=60)
                self.assertEqual(app.returncode, 0, error)
                self.assertEqual(snapshot.read_text(), '{"revision":2}', name)

    @unittest.skipUnless(shutil.which('swiftc'), 'Swift compiler required')
    def test_unreadable_queue_is_set_aside_not_erased(self):
        widget = (ROOT / 'apple_widgets/DailyWidgets.swift').read_text()
        store = 'private enum DailyWidgetTodoActionStore {' + widget.split('private enum DailyWidgetTodoActionStore {', 1)[1].split('\n@available(iOS 17.0, macOS 14.0, *)\nstruct DailyToggleTodoIntent', 1)[0]
        store = store.replace('FileManager.default.containerURL(\n      forSecurityApplicationGroupIdentifier: appGroup\n    )', 'Optional(testDirectory)')
        store = store[:store.index('  private static func notifyApp()')] + '  private static func notifyApp() {}\n}\n'
        harness = '''import Foundation
let testDirectory = URL(fileURLWithPath: CommandLine.arguments[1])
let snapshotFileName = "snapshot.json"
let todoActionsFileName = "actions.json"
try DailyWidgetTodoActionStore.append(eventId: "e", completed: true)
print("done")
'''
        with tempfile.TemporaryDirectory() as d:
            path = Path(d)
            (path / 'main.swift').write_text(harness.replace('import Foundation\n', 'import Foundation\n' + shared_store_block(), 1) + store)
            compiled = subprocess.run(['swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            work = path / 'container'
            work.mkdir()
            (work / 'actions.json').write_text('{not json')
            result = subprocess.run([str(path / 'test'), str(work)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            kept = list(work.glob('daily-widget-todo-actions.corrupt-*.json'))
            self.assertEqual(len(kept), 1)
            self.assertEqual(kept[0].read_text(), '{not json')
