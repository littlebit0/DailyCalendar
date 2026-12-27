import 'package:daily/core/calendar/detached_occurrence_id.dart';
import 'package:daily/core/calendar/recurring_event_edit.dart';
import 'package:daily/core/sync/event_merge.dart';
import 'package:daily/core/sync/sync_version.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/event_schedule.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:http/http.dart' as http;

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

/// #1578: one device moves or deletes '이후 일정' and another changes the
/// series before it receives that.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final month = DateTime(2026, 12);
  DateTime day(int day) => DateTime(2026, 12, day, 10);
  // Mondays: 7, 14, 21, 28.
  final series = harnessEvent(
    'series',
    day(7),
    title: '회의',
    recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.weekly),
  );

  late FakeAppDataDrive drive;
  late SyncDevice a;
  late SyncDevice b;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    drive = FakeAppDataDrive();
    a = await SyncDevice.create('A', drive);
    b = await SyncDevice.create('B', drive);
    await a.commands.save(series);
    await settle([a, b]);
  });

  Future<void> move(
    SyncDevice device,
    int from,
    int to, {
    RecurringMoveScope scope = RecurringMoveScope.future,
  }) async {
    await device.commands.moveRecurringOccurrence(
      occurrence: await device.occurrence('series', day(from)),
      targetStart: day(to),
      scope: scope,
    );
  }

  Future<void> memo(SyncDevice device) async => device.commands.save(
    (await device.event('series')).copyWith(memo: '자료 챙기기'),
  );

  Future<void> editFuture(
    SyncDevice device,
    int from, {
    bool repeats = true,
  }) async {
    final occurrence = await device.occurrence('series', day(from));
    await device.commands.editRecurringOccurrence(
      occurrence: occurrence,
      draft: EventDraft(
        title: '새 회의',
        startAt: day(from).add(const Duration(hours: 5)),
        endAt: day(from).add(const Duration(hours: 6)),
        recurrence: repeats ? occurrence.recurrence : const RecurrenceRule(),
      ),
      scope: RecurringEditScope.future,
    );
  }

  final orders = {
    'A syncs first': () => settle([a, b]),
    'B syncs first': () => settle([b, a]),
    // An open app uploads a change before it receives the others.
    'both upload before they receive': () async {
      await a.upload();
      await b.upload();
      await settle([a, b]);
    },
    'both upload, B first': () async {
      await b.upload();
      await a.upload();
      await settle([a, b]);
    },
  };

  /// Runs [act] and checks the result for every sync order.
  void scenario(
    String name,
    Future<void> Function() act,
    List<String> expected, {
    Future<void> Function()? check,
  }) {
    for (final MapEntry(key: order, value: sync) in orders.entries) {
      test('$name, $order', () async {
        await act();
        await sync();
        await expectSettled([a, b], month, expected);
        expect(
          eventVersionValues(await a.event('series')),
          eventVersionValues(await b.event('series')),
        );
        await check?.call();
      });
    }
  }

  scenario(
    "A moves '이 일정과 이후 일정', then B completes a day",
    () async {
      await move(a, 21, 22);
      await b.complete('series', day(7));
    },
    ['7 회의*', '14 회의', '22 회의', '29 회의'],
  );
  // #1355: the day that the split had excluded comes back with the later end.
  Future<void> splitThenExtend({required bool completedFirst}) async {
    await move(a, 21, 22);
    await settle([a, b]);
    if (completedFirst) await b.complete('series', day(7));
    final shown = await a.occurrence('series', day(7));
    await a.commands.editRecurringOccurrence(
      occurrence: shown,
      draft: EventDraft(
        title: shown.title,
        startAt: shown.startAt,
        endAt: shown.endAt,
        recurrence: shown.recurrence.copyWith(until: DateTime(2026, 12, 28)),
      ),
      scope: RecurringEditScope.all,
    );
    expect(await a.shown(month), contains('21 회의'));
    if (!completedFirst) await b.complete('series', day(7));
  }

  for (final completedFirst in [true, false]) {
    scenario(
      'A gives a split series a later end while B completes a day '
      '(completed first: $completedFirst)',
      () => splitThenExtend(completedFirst: completedFirst),
      ['7 회의*', '14 회의', '21 회의', '22 회의', '28 회의', '29 회의'],
    );
  }
  scenario("A deletes '이 일정과 이후 일정', then B completes a day", () async {
    await a.deleteFrom('series', day(21));
    await b.complete('series', day(7));
  }, ['7 회의*', '14 회의']);
  scenario(
    "A deletes '이 일정과 이후 일정', then B edits the memo",
    () async {
      await a.deleteFrom('series', day(21));
      await memo(b);
    },
    ['7 회의', '14 회의'],
    check: () async => expect((await a.event('series')).memo, '자료 챙기기'),
  );
  scenario(
    "B completes a day, then A moves '이 일정과 이후 일정'",
    () async {
      await b.complete('series', day(7));
      await move(a, 21, 22);
    },
    ['7 회의*', '14 회의', '22 회의', '29 회의'],
  );
  scenario(
    "A edits '이 일정과 이후 일정', then B completes a day",
    () async {
      await editFuture(a, 21);
      await b.complete('series', day(7));
    },
    ['7 회의*', '14 회의', '21 새 회의', '28 새 회의'],
  );
  scenario(
    'A moves the whole series to another time, then B completes a day',
    () async {
      final base = await a.event('series');
      await a.commands.save(
        base.copyWith(
          startAt: day(7).add(const Duration(hours: 1)),
          endAt: day(7).add(const Duration(hours: 3)),
        ),
      );
      await b.complete('series', day(14));
    },
    ['7 회의', '14 회의*', '21 회의', '28 회의'],
    check: () async {
      final result = await b.event('series');
      expect(result.startAt.hour, 11);
      expect(result.duration, const Duration(hours: 2));
    },
  );
  scenario(
    'A moves the whole series to another day, then B completes a day',
    () async {
      final base = await a.event('series');
      await a.commands.save(
        base.copyWith(
          startAt: day(8),
          endAt: day(8).add(const Duration(hours: 1)),
        ),
      );
      await b.complete('series', day(14));
    },
    // The occurrence of the 14th is done, so it is not shown on the 15th.
    ['8 회의', '14 회의*', '22 회의', '29 회의'],
  );

  group("the same occurrence moved with '이 일정만' and '이 일정과 이후 일정'", () {
    scenario(
      "B '이 일정과 이후 일정', then A '이 일정만'",
      () async {
        await move(b, 14, 15);
        await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      },
      // A's single event took the place of B's series: the rest stays.
      ['7 회의', '16 회의', '21 회의', '28 회의'],
    );
    scenario("A '이 일정만', then B '이 일정과 이후 일정'", () async {
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      await move(b, 14, 15);
    }, ['7 회의', '15 회의', '22 회의', '29 회의']);
  });

  group('an occurrence that came back to a day detached before (#1355)', () {
    /// 14 was moved to 10 on its own, then its day was put back.
    Future<void> bringBack({int to = 10}) async {
      await move(a, 14, to, scope: RecurringMoveScope.onlyThis);
      final series = await a.event('series');
      await a.commands.save(
        series.copyWith(
          recurrence: series.recurrence.copyWith(excludedDates: const []),
        ),
      );
      await settle([a, b]);
    }

    scenario("B '이 일정과 이후 일정', then A '이 일정만'", () async {
      await bringBack();
      await move(b, 14, 15);
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
    }, ['7 회의', '10 회의', '16 회의', '21 회의', '28 회의']);
    scenario("A '이 일정만', then B '이 일정과 이후 일정'", () async {
      await bringBack();
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      await move(b, 14, 15);
    }, ['7 회의', '10 회의', '15 회의', '22 회의', '29 회의']);

    /// 14 was moved away twice, then the series starts an hour later and 14 is
    /// back: its next detach has the first number of another start time.
    Future<void> bringBackLater() async {
      for (final to in [10, 11]) {
        await bringBack(to: to);
      }
      final series = await a.event('series');
      await a.commands.save(
        series.copyWith(
          startAt: series.startAt.add(const Duration(hours: 1)),
          endAt: series.endAt.add(const Duration(hours: 1)),
        ),
      );
      await settle([a, b]);
    }

    DateTime later(int date) => day(date).add(const Duration(hours: 1));
    Future<void> moveLater(
      SyncDevice device,
      int to,
      RecurringMoveScope scope,
    ) async => device.commands.moveRecurringOccurrence(
      occurrence: await device.occurrence('series', day(14)),
      targetStart: later(to),
      scope: scope,
    );
    scenario(
      "at another time: B '이 일정과 이후 일정', then A '이 일정만'",
      () async {
        await bringBackLater();
        await moveLater(b, 15, RecurringMoveScope.future);
        await moveLater(a, 16, RecurringMoveScope.onlyThis);
      },
      ['7 회의', '10 회의', '11 회의', '16 회의', '21 회의', '28 회의'],
    );
    scenario(
      "at another time: A '이 일정만', then B '이 일정과 이후 일정'",
      () async {
        await bringBackLater();
        await moveLater(a, 16, RecurringMoveScope.onlyThis);
        await moveLater(b, 15, RecurringMoveScope.future);
      },
      ['7 회의', '10 회의', '11 회의', '15 회의', '22 회의', '29 회의'],
    );

    test('and the single event arrives after its series', () async {
      await bringBack();
      await move(b, 14, 15);
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      final detached = eventDriveFile(
        detachedOccurrenceId('series', day(14), number: 2),
      );
      drive.intercept = (request) =>
          request.method == 'POST' && request.body.contains(detached)
          ? http.Response('', 400)
          : null;
      await expectLater(a.upload(), throwsA(anything));
      drive.intercept = null;
      await b.sync();
      await settle([a, b]);
      await expectSettled(
        [a, b],
        month,
        ['7 회의', '10 회의', '16 회의', '21 회의', '28 회의'],
      );
    });
  });

  group(
    "'이 일정과 이후 일정' from the first occurrence deletes the old series (#1347)",
    () {
      final moved = ['8 회의', '15 회의', '22 회의', '29 회의'];
      Future<void> deleted() async {
        for (final device in [a, b]) {
          final series = await device.repository.findById('series');
          expect(series?.isDeleted ?? true, isTrue, reason: device.name);
        }
      }

      for (final MapEntry(key: order, value: sync) in orders.entries) {
        test('A moves it, then B edits the memo, $order', () async {
          await move(a, 7, 8);
          await memo(b);
          await sync();
          await expectSettled([a, b], month, moved);
          await deleted();
        });
        test('B edits the memo, then A moves it, $order', () async {
          await memo(b);
          await move(a, 7, 8);
          await sync();
          await expectSettled([a, b], month, moved);
          await deleted();
        });
        test("A moves it, then B moves a later '이 일정만', $order", () async {
          await move(a, 7, 8);
          await move(b, 21, 23, scope: RecurringMoveScope.onlyThis);
          await sync();
          await expectSettled(
            [a, b],
            month,
            [...moved, '23 회의']..sort(
              (x, y) =>
                  int.parse(x.split(' ').first) - int.parse(y.split(' ').first),
            ),
          );
          await deleted();
        });
        test("A moves it, then B moves the first '이 일정만', $order", () async {
          await move(a, 7, 8);
          await move(b, 7, 9, scope: RecurringMoveScope.onlyThis);
          await sync();
          // B's single event took the place of A's series: the rest stays.
          await expectSettled(
            [a, b],
            month,
            ['9 회의', '14 회의', '21 회의', '28 회의'],
          );
        });
        test("B moves the first '이 일정만', then A moves it, $order", () async {
          await move(b, 7, 9, scope: RecurringMoveScope.onlyThis);
          await move(a, 7, 8);
          await sync();
          await expectSettled([a, b], month, moved);
          await deleted();
        });
      }

      for (final MapEntry(key: order, value: sync) in orders.entries) {
        test(
          "A makes it a single event, then B edits the memo, $order",
          () async {
            await editFuture(a, 7, repeats: false);
            await memo(b);
            await sync();
            await expectSettled([a, b], month, ['7 새 회의']);
            await deleted();
          },
        );
        test("A moves the first '이 일정만' and deletes the rest, then B edits the "
            'memo, $order', () async {
          await move(a, 7, 9, scope: RecurringMoveScope.onlyThis);
          await a.commands.delete('series');
          await memo(b);
          await sync();
          // An ordinary deletion: the later change of B brings the series back.
          await expectSettled(
            [a, b],
            month,
            ['7 회의', '9 회의', '14 회의', '21 회의', '28 회의'],
          );
        });
      }

      for (final MapEntry(key: order, value: sync) in orders.entries) {
        test(
          "A deletes two days and moves the third '이 일정과 이후 일정', then B edits the "
          'memo, $order',
          () async {
            await a.deleteOnly('series', day(7));
            await a.deleteOnly('series', day(14));
            await move(a, 21, 22);
            await memo(b);
            await sync();
            await expectSettled([a, b], month, ['22 회의', '29 회의']);
            await deleted();
          },
        );
      }

      test('nor in a series whose days have all passed', () async {
        final past = harnessEvent(
          'past',
          DateTime(2026, 1, 5, 10),
          title: '지난 회의',
          recurrence: RecurrenceRule(
            frequency: RecurrenceFrequency.weekly,
            until: DateTime(2026, 1, 19),
          ),
        );
        final c = await SyncDevice.create('C', drive);
        await a.commands.save(past);
        await settle([a, b, c]);
        final first = await a.occurrence('past', DateTime(2026, 1, 5));
        await a.commands.editRecurringOccurrence(
          occurrence: first,
          draft: EventDraft(
            title: '새 회의',
            startAt: first.startAt,
            endAt: first.endAt,
            recurrence: const RecurrenceRule(),
          ),
          scope: RecurringEditScope.future,
        );
        for (final device in [b, c]) {
          await device.commands.save(
            (await device.event('past')).copyWith(memo: '자료 챙기기'),
          );
        }
        await settle([a, b]);
        await settle([a, b, c]);
        await expectSettled([a, b, c], DateTime(2026), ['5 새 회의']);
      });

      test('a later change on a third device does not bring it back', () async {
        final c = await SyncDevice.create('C', drive);
        await c.sync();
        await editFuture(a, 7, repeats: false);
        await memo(b);
        await settle([a, b]);
        await memo(c);
        await settle([a, b, c]);
        await expectSettled([a, b, c], month, ['7 새 회의']);
      });

      test('a series deleted without a new one still comes back', () async {
        await a.commands.delete('series');
        await memo(b);
        await settle([a, b]);
        await expectSettled([a, b], month, ['7 회의', '14 회의', '21 회의', '28 회의']);
      });
    },
  );

  group('the detached event arrives after its series', () {
    final detached = detachedOccurrenceId('series', day(14));

    /// [device] uploads its series, but not the [detached] event.
    Future<void> uploadSeriesOnly(SyncDevice device, [String? id]) async {
      final file = eventDriveFile(id ?? detached);
      drive.intercept = (request) =>
          request.method == 'POST' && request.body.contains(file)
          ? http.Response('', 400)
          : null;
      await expectLater(device.upload(), throwsA(anything));
      drive.intercept = null;
      expect(drive.names, contains(eventDriveFile('series')));
      expect(drive.names, isNot(contains(file)));
    }

    test("B '이 일정과 이후 일정', then A '이 일정만'", () async {
      await move(b, 14, 15);
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      await uploadSeriesOnly(a);
      await b.sync();
      // B still has its own series after the end.
      expect(await b.shown(month), ['7 회의', '15 회의', '22 회의', '29 회의']);
      await settle([a, b]);
      await expectSettled([a, b], month, ['7 회의', '16 회의', '21 회의', '28 회의']);
    });

    test("A '이 일정만', then B '이 일정과 이후 일정'", () async {
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      await move(b, 14, 15);
      await uploadSeriesOnly(b);
      await a.sync();
      expect(await a.shown(month), ['7 회의', '16 회의', '21 회의', '28 회의']);
      await settle([b, a]);
      await expectSettled([a, b], month, ['7 회의', '15 회의', '22 회의', '29 회의']);
    });

    test("A '이 일정만' on the first occurrence, then B '이 일정과 이후 일정'", () async {
      await move(a, 7, 9, scope: RecurringMoveScope.onlyThis);
      await move(b, 7, 8);
      await uploadSeriesOnly(b, detachedOccurrenceId('series', day(7)));
      await a.sync();
      expect(await a.shown(month), ['9 회의', '14 회의', '21 회의', '28 회의']);
      await settle([b, a]);
      await expectSettled([a, b], month, ['8 회의', '15 회의', '22 회의', '29 회의']);
      for (final device in [a, b]) {
        final series = await device.repository.findById('series');
        expect(series?.isDeleted ?? true, isTrue, reason: device.name);
      }
    });

    test('a later change of the kept event is not taken for it', () async {
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      await move(b, 14, 15);
      await uploadSeriesOnly(a);
      await b.sync();
      await settle([a, b]);
      await expectSettled([a, b], month, ['7 회의', '15 회의', '22 회의', '29 회의']);
      await a.commands.save(
        (await a.event(detached)).copyWith(recurrence: const RecurrenceRule()),
      );
      await settle([a, b]);
      await expectSettled([a, b], month, ['7 회의', '15 회의']);
    });

    scenario(
      "B '이 일정과 이후 일정', A '이 일정만', then B completes a day",
      () async {
        await move(b, 14, 15);
        await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
        await b.complete('series', day(7));
      },
      ['7 회의*', '16 회의', '21 회의', '28 회의'],
    );
  });

  group('the part that was left is used up (#1501)', () {
    final rest = ['16 회의', '21 회의', '28 회의'];
    final uses = <String, (Future<void> Function(), List<String>)>{
      'completes': (() => b.complete('series', day(7)), ['7 회의*']),
      'moves': (
        () => move(b, 7, 8, scope: RecurringMoveScope.onlyThis),
        ['8 회의'],
      ),
      'deletes': (() => b.deleteOnly('series', day(7)), []),
    };
    for (final MapEntry(key: verb, value: (use, left)) in uses.entries) {
      scenario("B '이 일정과 이후 일정' and $verb the 7th, then A '이 일정만'", () async {
        await move(b, 14, 15);
        await use();
        await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      }, [...left, ...rest]);
      scenario(
        "A '이 일정만', then B '이 일정과 이후 일정' and $verb the 7th",
        () async {
          await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
          await move(b, 14, 15);
          await use();
        },
        [...left, '15 회의', '22 회의', '29 회의'],
      );
      scenario(
        "B '이 일정과 이후 일정' and $verb the 7th, then A edits the memo",
        () async {
          await move(b, 14, 15);
          await use();
          await memo(a);
        },
        [...left, '15 회의', '22 회의', '29 회의'],
      );
    }

    for (final MapEntry(key: order, value: sync) in orders.entries) {
      for (final extended in [false, true]) {
        test('B completes a series to the end, then A edits it, '
            'extended: $extended, $order', () async {
          await a.endAfter('series', day(14));
          await settle([a, b]);
          await b.complete('series', day(7));
          await b.complete('series', day(14));
          extended ? await a.endAfter('series', day(21)) : await memo(a);
          await sync();
          await expectSettled(
            [a, b],
            month,
            ['7 회의*', '14 회의*', if (extended) '21 회의'],
          );
        });
      }
    }

    for (final (name, start, rule, expected) in [
      ('to another day', day(8), null, ['7 회의*', '14 회의*']),
      (
        'to another day and longer',
        day(8),
        day(22),
        ['7 회의*', '14 회의*', '22 회의'],
      ),
    ]) {
      for (final completesLast in [false, true]) {
        for (final MapEntry(key: order, value: sync) in orders.entries) {
          test('B completes a series to the end, A moves it $name, '
              'B last: $completesLast, $order', () async {
            await a.endAfter('series', day(14));
            await settle([a, b]);
            Future<void> complete() async {
              await b.complete('series', day(7));
              await b.complete('series', day(14));
            }

            Future<void> moveAll() async {
              final base = await a.event('series');
              await a.commands.save(
                base.copyWith(
                  startAt: start,
                  endAt: start.add(const Duration(hours: 1)),
                  recurrence: base.recurrence.copyWith(until: rule ?? day(15)),
                ),
              );
            }

            for (final act
                in completesLast ? [moveAll, complete] : [complete, moveAll]) {
              await act();
            }
            await sync();
            await expectSettled([a, b], month, expected);
          });
        }
      }
    }

    test('deleting all that was left is an ordinary deletion', () async {
      await move(b, 14, 15);
      await b.commands.delete('series');
      await settle([a, b]);
      await expectSettled([a, b], month, ['15 회의', '22 회의', '29 회의']);
    });
  });

  group("'이 일정과 이후 일정' that no longer repeats", () {
    final detached = detachedOccurrenceId('series', day(14));

    /// Turns the new series of A into a single event.
    Future<void> stopRepeating() async => a.commands.save(
      (await a.event(detached)).copyWith(recurrence: const RecurrenceRule()),
    );

    scenario('A edits it so, then B deletes the same day', () async {
      await editFuture(a, 14, repeats: false);
      await b.deleteOnly('series', day(14));
    }, ['7 회의', '14 새 회의']);
    scenario('B deletes the same day, then A edits it so', () async {
      await b.deleteOnly('series', day(14));
      await editFuture(a, 14, repeats: false);
    }, ['7 회의', '14 새 회의']);
    scenario("A edits it so, then B '이 일정만'", () async {
      await editFuture(a, 14, repeats: false);
      await move(b, 14, 16, scope: RecurringMoveScope.onlyThis);
    }, ['7 회의', '16 회의']);
    scenario('A moves and then edits it so, B deletes the same day', () async {
      await move(a, 14, 15);
      await stopRepeating();
      await b.deleteOnly('series', day(14));
    }, ['7 회의', '15 회의']);
    scenario('B deletes the same day, A moves and then edits it so', () async {
      await b.deleteOnly('series', day(14));
      await move(a, 14, 15);
      await stopRepeating();
    }, ['7 회의', '15 회의']);

    test('and arrives after its series', () async {
      await b.deleteOnly('series', day(14));
      await move(a, 14, 15);
      await stopRepeating();
      drive.intercept = (request) =>
          request.method == 'POST' &&
              request.body.contains(eventDriveFile(detached))
          ? http.Response('', 400)
          : null;
      await expectLater(a.upload(), throwsA(anything));
      drive.intercept = null;
      await b.sync();
      expect(await b.shown(month), ['7 회의']);
      await settle([a, b]);
      await expectSettled([a, b], month, ['7 회의', '15 회의']);
    });
  });

  group('detached before the time zone of the device changed', () {
    final here = detachedOccurrenceId('series', day(14));
    // Where the same start was 5 hours and 45 minutes later.
    final there = detachedOccurrenceId(
      'series',
      day(14).add(const Duration(hours: 5, minutes: 45)),
    );

    /// Gives the event [device] detached the ID it had in that zone.
    Future<void> elsewhere(SyncDevice device) async {
      final event = await device.event(here);
      await device.database.customStatement(
        'DELETE FROM event_records WHERE id = ?',
        [here],
      );
      await device.repository.save(event.copyWith(id: there));
    }

    test('every zone and any time of day is looked for', () {
      for (final start in [day(14), DateTime(2026, 12, 14)]) {
        final ids = detachedOccurrenceIds(
          'series',
          start,
          seriesStart: start.subtract(const Duration(days: 7)),
        ).toSet();
        for (var quarter = 0; quarter < 96; quarter++) {
          final other = DateTime(2026, 12, 14, 0, start.minute + quarter * 15);
          expect(ids, contains(detachedOccurrenceId('series', other)));
        }
        expect(ids, isNot(contains(detachedOccurrenceId('series', day(15)))));
      }
    });

    scenario("B '이 일정과 이후 일정', then A '이 일정만'", () async {
      await move(b, 14, 15);
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      await elsewhere(a);
      await elsewhere(b);
    }, ['7 회의', '16 회의', '21 회의', '28 회의']);
    scenario("A '이 일정만', then B '이 일정과 이후 일정'", () async {
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      await move(b, 14, 15);
      await elsewhere(a);
      await elsewhere(b);
    }, ['7 회의', '15 회의', '22 회의', '29 회의']);

    test('also when it arrives after its series', () async {
      await move(b, 14, 15);
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      await elsewhere(a);
      await elsewhere(b);
      drive.intercept = (request) =>
          request.method == 'POST' &&
              request.body.contains(eventDriveFile(there))
          ? http.Response('', 400)
          : null;
      await expectLater(a.upload(), throwsA(anything));
      drive.intercept = null;
      // Neither detached event is here yet.
      final c = await SyncDevice.create('C', drive);
      await c.sync();
      await b.sync();
      expect(await b.shown(month), ['7 회의', '15 회의', '22 회의', '29 회의']);
      await settle([a, b, c]);
      await expectSettled(
        [a, b, c],
        month,
        ['7 회의', '16 회의', '21 회의', '28 회의'],
      );
    });
  });

  group("the same occurrence moved with '이 일정만' and '이 일정과 이후 일정' deleted", () {
    // The single event replaced no new series, so the deletion stays.
    scenario("A '이 일정만', then B deletes '이 일정과 이후 일정'", () async {
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
      await b.deleteFrom('series', day(14));
    }, ['7 회의', '16 회의']);
    scenario("B deletes '이 일정과 이후 일정', then A '이 일정만'", () async {
      await b.deleteFrom('series', day(14));
      await move(a, 14, 16, scope: RecurringMoveScope.onlyThis);
    }, ['7 회의', '16 회의']);
  });

  group('the same occurrence completed and moved (#1580)', () {
    scenario("A completes, then B '이 일정만'", () async {
      await a.complete('series', day(14));
      await move(b, 14, 15, scope: RecurringMoveScope.onlyThis);
    }, ['7 회의', '15 회의', '21 회의', '28 회의']);
    scenario("B '이 일정만', then A completes", () async {
      await move(b, 14, 15, scope: RecurringMoveScope.onlyThis);
      await a.complete('series', day(14));
    }, ['7 회의', '14 회의*', '21 회의', '28 회의']);
    scenario("A completes, then B '이 일정과 이후 일정'", () async {
      await a.complete('series', day(14));
      await move(b, 14, 15);
    }, ['7 회의', '15 회의', '22 회의', '29 회의']);
    scenario(
      "B '이 일정과 이후 일정', then A completes",
      () async {
        await move(b, 14, 15);
        await a.complete('series', day(14));
      },
      // A's completed event took the place of B's series: the rest stays.
      ['7 회의', '14 회의*', '21 회의', '28 회의'],
    );
    scenario(
      "A deletes '이 일정과 이후 일정', then B completes its first day",
      () async {
        await a.deleteFrom('series', day(14));
        await b.complete('series', day(14));
      },
      ['7 회의', '14 회의*'],
    );
  });

  test('an extended end is not cut back by an old end', () async {
    await a.endAfter('series', DateTime(2026, 12, 15));
    await settle([a, b]);
    expect(await b.shown(month), ['7 회의', '14 회의']);
    await a.endAfter('series', DateTime(2026, 12, 29));
    await b.complete('series', day(7));
    await settle([b, a]);
    await expectSettled([a, b], month, ['7 회의*', '14 회의', '21 회의', '28 회의']);
  });

  test(
    'deleting the whole series follows the later change as before',
    () async {
      await move(a, 21, 22);
      await b.commands.delete('series');
      await settle([a, b]);
      await expectSettled([a, b], month, ['22 회의', '29 회의']);
    },
  );

  group('documented limits', () {
    scenario(
      "both moved '이 일정과 이후 일정', B later",
      () async {
        await move(a, 21, 22);
        await move(b, 14, 16);
      },
      ['7 회의', '16 회의', '22 회의', '23 회의', '29 회의', '30 회의'],
    );
    scenario(
      "both moved '이 일정과 이후 일정', A later",
      () async {
        await move(b, 14, 16);
        await move(a, 21, 22);
      },
      // The 14th went to the 16th, so it is not shown twice.
      ['7 회의', '16 회의', '22 회의', '23 회의', '29 회의', '30 회의'],
    );
    scenario('B completes a day after the split', () async {
      await move(a, 21, 22);
      await b.complete('series', day(28));
    }, ['7 회의', '14 회의', '22 회의', '28 회의*', '29 회의']);
    scenario('B completes a day after the deleted part began', () async {
      await a.deleteFrom('series', day(21));
      await b.complete('series', day(28));
    }, ['7 회의', '14 회의', '28 회의*']);
  });

  test('three devices agree', () async {
    final c = await SyncDevice.create('C', drive);
    await c.sync();
    await move(a, 21, 22);
    await b.complete('series', day(7));
    await c.deleteOnly('series', day(14));
    await settle([c, b, a]);
    await expectSettled([a, b, c], month, ['7 회의*', '22 회의', '29 회의']);
  });

  group('the common base', () {
    Future<SeriesBase?> baseOf(SyncDevice device, {String? account}) async =>
        (await device.repository.seriesBases([
          'series',
        ], account ?? 'a@example.com'))['series'];

    test('is what Drive holds, not a waiting edit', () async {
      await a.complete('series', day(7));
      expect((await baseOf(a))!.schedule.recurrence.excludedDates, isEmpty);
      await a.upload();
      expect((await baseOf(a))!.schedule.recurrence.excludedDates, [
        DateTime(2026, 12, 7),
      ]);
      expect((await baseOf(b))!.schedule.recurrence.excludedDates, isEmpty);
      await b.sync();
      expect((await baseOf(b))!.schedule.recurrence.excludedDates, [
        DateTime(2026, 12, 7),
      ]);
    });

    test('is made at the first sync after the update', () async {
      for (final device in [a, b]) {
        await device.database.customStatement('DELETE FROM sync_series_bases');
        await device.sync();
        expect(await baseOf(device), isNotNull);
      }
    });

    test('without it the later version wins as before', () async {
      for (final device in [a, b]) {
        await device.database.customStatement('DELETE FROM sync_series_bases');
      }
      await a.deleteFrom('series', day(21));
      await b.complete('series', day(7));
      await a.upload();
      await settle([b, a]);
      await expectSettled([a, b], month, ['7 회의*', '14 회의', '21 회의', '28 회의']);
    });

    test('belongs to one account and goes with the event', () async {
      expect(await baseOf(a), isNotNull);
      expect(await baseOf(a, account: 'b@example.com'), isNull);
      await a.repository.hardDelete('series');
      expect(await baseOf(a), isNull);
      await b.repository.clearAll();
      expect(await baseOf(b), isNull);
    });

    test('an unreadable one is left out', () async {
      await a.database.customStatement(
        "UPDATE sync_series_bases SET schedule = '{'",
      );
      expect(await baseOf(a), isNull);
    });

    test('is not used for a version older than it', () {
      final old = series.copyWith(updatedAt: DateTime.utc(2026, 2));
      final current = series.copyWith(
        updatedAt: DateTime.utc(2026, 4),
        recurrence: series.recurrence.copyWith(until: DateTime(2026, 12, 20)),
      );
      final base = (
        schedule: EventSchedule.of(current),
        changedAt: DateTime.utc(2026, 4),
      );
      expect(mergeEventVersions(current, old, base: base), same(current));
    });

    test('survives storage', () {
      for (final event in [
        series.copyWith(
          recurrence: series.recurrence.copyWith(
            interval: 2,
            until: DateTime(2027, 1, 31),
            byDay: ['MO', 'WE'],
            weekStart: DateTime.sunday,
            excludedDates: [DateTime(2026, 12, 14)],
          ),
        ),
        series.copyWith(
          allDay: true,
          startAt: DateTime(2026, 12, 7),
          endAt: DateTime(2026, 12, 9),
          recurrence: const RecurrenceRule(
            frequency: RecurrenceFrequency.monthly,
            count: 3,
            anchorDay: 7,
          ),
        ),
      ]) {
        final schedule = EventSchedule.of(event);
        final read = EventSchedule.tryFromJson(schedule.toJson())!;
        expect(read.startAt, event.startAt);
        expect(read.endAt, event.endAt);
        expect(read.toJson(), schedule.toJson());
      }
    });
  });
}
