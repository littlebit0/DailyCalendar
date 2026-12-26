import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

const _batchKey = #dailyLinuxReminderBatch;

/// Runs [body] with one helper process for every reminder it schedules or
/// cancels, instead of one process each (#1481). It starts with the first of
/// them, and each still gets its own answer.
Future<T> runLinuxReminderBatch<T>(Future<T> Function() body) async {
  final batch = _LinuxReminderBatch();
  try {
    return await runZoned(body, zoneValues: {_batchKey: batch});
  } finally {
    await batch.close();
  }
}

class _LinuxReminderBatch {
  Future<Process>? _process;
  final _waiting = Queue<Completer<bool>>();

  /// The batch is over or its helper has ended: what still comes runs alone.
  var _done = false;

  /// False when the request may not have been carried out: the helper is gone.
  Future<bool> send(String helper, Map<String, Object> request) async {
    if (_done) return false;
    final Process process;
    try {
      process = await (_process ??= _start(helper));
    } on ProcessException {
      _done = true;
      return false;
    }
    if (_done) return false;
    final answer = Completer<bool>();
    _waiting.add(answer);
    process.stdin.writeln(jsonEncode(request));
    return answer.future;
  }

  Future<Process> _start(String helper) async {
    final process = await Process.start(helper, ['batch']);
    unawaited(process.stderr.drain<void>());
    // A broken pipe shows as the end of the output below.
    unawaited(process.stdin.done.then((_) {}, onError: (Object _) {}));
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (_waiting.isEmpty) return;
            final answer = _waiting.removeFirst();
            if (line == 'ok') {
              answer.complete(true);
            } else {
              answer.completeError(
                StateError('Linux notification service refused a reminder.'),
              );
            }
          },
          onDone: () {
            _done = true;
            // Carrying one of these out twice changes nothing.
            while (_waiting.isNotEmpty) {
              _waiting.removeFirst().complete(false);
            }
          },
        );
    return process;
  }

  Future<void> close() async {
    _done = true;
    try {
      final process = await _process;
      await process?.stdin.close();
      await process?.exitCode;
    } on Object {
      // It never started, or ended on its own.
    }
  }
}

/// The .deb's per-user systemd timer delivers reminders even after Daily exits.
/// Calendar content never enters command-line arguments or system journal logs.
class LinuxNotificationScheduler {
  LinuxNotificationScheduler({
    String helper = '/usr/lib/dailycalendar/reminders',
  }) : _helper = helper;

  final String _helper;

  Future<String> _run(List<String> arguments, {String? input}) async {
    final process = await Process.start(_helper, arguments);
    final output = process.stdout.transform(utf8.decoder).join();
    final errors = process.stderr.drain<void>();
    if (input != null) process.stdin.write(input);
    await process.stdin.close();
    final result = await process.exitCode;
    await errors;
    final text = await output;
    if (result != 0) {
      throw StateError('Linux notification service is unavailable ($result).');
    }
    return text;
  }

  Future<void> initialize() async => _run(['initialize']);

  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime scheduled,
    required bool repeatsDaily,
  }) async {
    final record = {
      'id': id,
      'title': title,
      'body': body,
      'scheduledAt': scheduled.millisecondsSinceEpoch ~/ 1000,
      'repeatsDaily': repeatsDaily,
    };
    if (await _inBatch({'schedule': record})) return;
    await _run(['schedule'], input: jsonEncode(record));
  }

  Future<void> cancel(int id) async {
    if (await _inBatch({'cancel': id})) return;
    await _run(['cancel', '$id']);
  }

  /// False when no batch is running here, or its helper is gone.
  Future<bool> _inBatch(Map<String, Object> request) async {
    final batch = Zone.current[_batchKey] as _LinuxReminderBatch?;
    return batch != null && await batch.send(_helper, request);
  }

  Future<void> cancelAll() async => _run(['cancel-all']);

  Future<int> pendingCount() async => int.parse((await _run(['count'])).trim());
}
