import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/alarms/native_alarm_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('daily/alarm_kit_test');

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'startup reconciliation reaches native state for past source without cancel',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final methods = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            methods.add(call.method);
            if (call.method == 'authorizationState') return 'authorized';
            if (call.method == 'reconcile') return true;
            return null;
          });
      final service = NativeAlarmService(channel: channel);
      final source = _event(
        startAt: DateTime.now().subtract(const Duration(minutes: 5)),
        alarmEnabled: true,
      );
      await reconcileEventAlarm(service, source);
      expect(methods, ['authorizationState', 'reconcile']);
      methods.clear();
      await reconcileEventAlarm(service, source.copyWith(completed: true));
      expect(methods, ['cancel']);
      methods.clear();
      await reconcileEventAlarm(service, source.copyWith(alarmEnabled: false));
      expect(methods, ['cancel']);
    },
  );

  for (final state in [
    'unsupported',
    'denied',
    'notDetermined',
    'authorized',
  ]) {
    for (final outcome in ['success', 'no-op', 'failure']) {
      test(
        'only confirmed alarm suppresses fallback $state $outcome',
        () async {
          debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
          var replaced = 0;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, (call) async {
                if (call.method == 'authorizationState') return state;
                if (call.method == 'schedule') {
                  if (outcome == 'failure') {
                    throw PlatformException(code: 'schedule_failed');
                  }
                  return outcome == 'success';
                }
                return null;
              });
          final service = NativeAlarmService(
            channel: channel,
            onAlarmScheduled: (_) async => replaced++,
          );
          final action = service.scheduleEventAlarm(
            _event(
              startAt: DateTime.now().add(const Duration(hours: 2)),
              alarmEnabled: true,
            ),
          );
          if (state == 'authorized' && outcome == 'failure') {
            await expectLater(action, throwsA(isA<PlatformException>()));
          } else {
            await action;
          }
          expect(
            replaced,
            state == 'authorized' && outcome == 'success' ? 1 : 0,
          );
        },
      );
    }
  }

  test('without only the full-screen permission an edit still reaches the '
      'native side, and the state still asks for permission', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    var hasAlarm = true;
    var replaced = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'authorizationState' => 'fullScreenOff',
            'schedule' || 'reconcile' => hasAlarm,
            _ => null,
          };
        });
    final service = NativeAlarmService(
      channel: channel,
      onAlarmScheduled: (_) async => replaced++,
    );
    final event = _event(
      startAt: DateTime.now().add(const Duration(hours: 2)),
      alarmEnabled: true,
    );

    await service.scheduleEventAlarm(event);
    await service.reconcileEventAlarm(event);
    expect(
      [for (final call in calls) call.method],
      ['authorizationState', 'schedule', 'authorizationState', 'reconcile'],
    );
    expect(replaced, 2);

    // Native refuses an event without an alarm; its reminder stays.
    hasAlarm = false;
    await service.scheduleEventAlarm(event);
    expect(replaced, 2);
    expect(
      await service.authorizationState(),
      AlarmAuthorizationState.notDetermined,
    );

    calls.clear();
    await service.scheduleEventAlarm(event.copyWith(alarmEnabled: false));
    expect(calls.single.method, 'cancel');
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    group('$platform', () {
      setUp(() => debugDefaultTargetPlatformOverride = platform);
      test(
        'schedules a single event with its title, memo, and fire time',
        () async {
          MethodCall? call;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, (methodCall) async {
                if (methodCall.method == 'authorizationState') {
                  return 'authorized';
                }
                call = methodCall;
                return null;
              });
          final start = DateTime.now().add(const Duration(hours: 2));
          final event = _event(startAt: start, alarmEnabled: true);

          await NativeAlarmService(channel: channel).scheduleEventAlarm(event);

          expect(call?.method, 'schedule');
          expect(call?.arguments, {
            'eventId': event.id,
            'title': '회의',
            'memo': '자료 지참',
            'fireAtMillisecondsList': [start.millisecondsSinceEpoch],
            'snoozeMinutes': 10,
          });
        },
      );

      test('passes the app language tag for the alarm wording', () async {
        MethodCall? call;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (methodCall) async {
              if (methodCall.method == 'authorizationState') {
                return 'authorized';
              }
              call = methodCall;
              return null;
            });
        final event = _event(
          startAt: DateTime.now().add(const Duration(hours: 2)),
          alarmEnabled: true,
        );

        await NativeAlarmService(
          channel: channel,
          localeTag: () => 'ja',
        ).scheduleEventAlarm(event);

        expect((call?.arguments as Map)['localeTag'], 'ja');
      });

      test(
        'removes instead of schedules alarms of a recurring event',
        () async {
          final methods = <String>[];
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, (methodCall) async {
                methods.add(methodCall.method);
                return null;
              });

          await NativeAlarmService(channel: channel).scheduleEventAlarm(
            _event(
              startAt: DateTime.now().add(const Duration(hours: 2)),
              alarmEnabled: true,
              recurring: true,
            ),
          );

          expect(methods, ['cancel']);
        },
      );

      test('schedules without cancelling the previous alarms first', () async {
        final methods = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (methodCall) async {
              methods.add(methodCall.method);
              if (methodCall.method == 'authorizationState') {
                return 'authorized';
              }
              if (methodCall.method == 'schedule') {
                throw PlatformException(code: 'alarm_schedule_failed');
              }
              return null;
            });
        final service = NativeAlarmService(channel: channel);

        await expectLater(
          service.scheduleEventAlarm(
            _event(
              startAt: DateTime.now().add(const Duration(hours: 2)),
              alarmEnabled: true,
            ),
          ),
          throwsA(isA<PlatformException>()),
        );
        expect(methods, ['authorizationState', 'schedule']);

        methods.clear();
        await service.scheduleEventAlarm(
          _event(
            startAt: DateTime.now().subtract(const Duration(hours: 2)),
            alarmEnabled: true,
          ),
        );
        expect(methods, ['authorizationState', 'cancel']);
      });

      test('uses the selected alarm time for an all-day event', () async {
        MethodCall? scheduleCall;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (methodCall) async {
              if (methodCall.method == 'authorizationState') {
                return 'authorized';
              }
              scheduleCall = methodCall;
              return null;
            });
        final tomorrow = DateTime.now().add(const Duration(days: 1));
        final start = DateTime(tomorrow.year, tomorrow.month, tomorrow.day);

        await NativeAlarmService(channel: channel).scheduleEventAlarm(
          _event(
            startAt: start,
            alarmEnabled: true,
            allDay: true,
            allDayAlarmMinutes: 7 * 60 + 30,
          ),
        );

        final expected = DateTime(start.year, start.month, start.day, 7, 30);
        expect(
          (scheduleCall?.arguments
              as Map<Object?, Object?>)['fireAtMillisecondsList'],
          [expected.millisecondsSinceEpoch],
        );
      });
    });
  }

  test('only Android receives the settings flag of a user request', () async {
    final arguments = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (methodCall) async {
          arguments.add(methodCall.arguments);
          return 'denied';
        });
    final service = NativeAlarmService(channel: channel);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await service.requestAuthorization(openSettings: true);
    await service.requestAuthorization();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await service.requestAuthorization(openSettings: true);

    expect(arguments, [
      {'openSettings': true},
      {'openSettings': false},
      null,
    ]);
  });

  test('uses the native alarm channel on macOS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final methods = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (methodCall) async {
          methods.add(methodCall.method);
          if (methodCall.method == 'authorizationState') {
            return 'authorized';
          }
          return null;
        });

    await NativeAlarmService(channel: channel).scheduleEventAlarm(
      _event(
        startAt: DateTime.now().add(const Duration(hours: 2)),
        alarmEnabled: true,
      ),
    );

    expect(methods, ['authorizationState', 'schedule']);
  });
}

CalendarEvent _event({
  required DateTime startAt,
  required bool alarmEnabled,
  bool recurring = false,
  bool allDay = false,
  int allDayAlarmMinutes = 9 * 60,
}) {
  return CalendarEvent(
    id: '11111111-1111-4111-8111-111111111111',
    title: '회의',
    memo: '자료 지참',
    startAt: startAt,
    endAt: startAt.add(const Duration(hours: 1)),
    allDay: allDay,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    createdAt: startAt,
    updatedAt: startAt,
    alarmEnabled: alarmEnabled,
    allDayAlarmMinutes: allDayAlarmMinutes,
    recurrence: recurring
        ? const RecurrenceRule(frequency: RecurrenceFrequency.weekly)
        : const RecurrenceRule(),
  );
}
