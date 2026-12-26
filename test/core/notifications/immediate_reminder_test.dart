import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/notifications/local_notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/notification_app_harness.dart';

const _native = MethodChannel('daily/native_notifications');
// Far ahead: the plugin refuses a time before the real clock.
final _now = DateTime(2100, 5, 4, 13);
const _daily = RecurrenceRule(frequency: RecurrenceFrequency.daily);

/// Saves through the real command and notification services (#1502).
class _Phone {
  static Future<_Phone> create() async {
    SharedPreferences.setMockInitialValues({
      'language': 'korean',
      'morningBriefingEnabled': false,
    });
    final phone = _Phone();
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
      now: () => _now,
    );
    phone.service = LocalNotificationService(
      settingsRepository: settings,
      eventRepository: phone.repository,
      now: () => _now,
    );
    phone.commands = EventCommandService(
      repository: phone.repository,
      settingsRepository: settings,
      notificationService: phone.service,
      syncService: _NoSync(),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_native, (call) async {
          if (call.method == 'initialize') return true;
          final args = call.arguments as Map;
          switch (call.method) {
            case 'schedule':
              phone.pending[args['id']
                  as int] = DateTime.fromMillisecondsSinceEpoch(
                args['scheduledAtMillis'] as int,
              );
            case 'show':
              phone.shown.add(args['body'] as String);
            default:
              phone.pending.remove(args['id']);
          }
          return null;
        });
    return phone;
  }

  final repository = MemoryEventRepository();
  late final LocalNotificationService service;
  late final EventCommandService commands;
  final pending = <int, DateTime>{};
  final shown = <String>[];

  CalendarEvent get saved => repository.events['a']!;
}

class _NoSync implements SyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_native, null);
  });

  CalendarEvent event(
    DateTime start,
    List<int> reminders, {
    Duration length = const Duration(hours: 4),
    bool allDay = false,
    RecurrenceRule recurrence = const RecurrenceRule(),
  }) => harnessEvent(
    'a',
    start: start,
    reminders: reminders,
  ).copyWith(endAt: start.add(length), allDay: allDay, recurrence: recurrence);

  for (final (name, start, reminder, allDay, body) in [
    ('started', DateTime(2100, 5, 4, 11), 10, false, '이미 시작한 일정이에요.'),
    ('started, on time', DateTime(2100, 5, 4, 11), 0, false, '이미 시작한 일정이에요.'),
    ('starting now', _now, 10, false, '일정이 시작돼요.'),
    ('in 5 minutes', DateTime(2100, 5, 4, 13, 5), 60, false, '일정 시작 5분 전이에요.'),
    (
      'in 90 minutes',
      DateTime(2100, 5, 4, 14, 30),
      1440,
      false,
      '일정 시작 1시간 30분 전이에요.',
    ),
    (
      'in 26 hours',
      DateTime(2100, 5, 5, 15),
      2880,
      false,
      '일정 시작 1일 2시간 전이에요.',
    ),
    ('all day today', DateTime(2100, 5, 4), 1440, true, '오늘 종일 일정이에요.'),
    ('all day tomorrow', DateTime(2100, 5, 5), 1440, true, '일정 시작 1일 전이에요.'),
  ]) {
    for (final recurrence in [const RecurrenceRule(), _daily]) {
      // An all-day series always has an occurrence today.
      if (recurrence.isRepeating && name == 'all day tomorrow') continue;
      test('$name, ${recurrence.frequency.name}: shown once', () async {
        final phone = await _Phone.create();
        await phone.commands.save(
          event(
            start,
            [reminder],
            allDay: allDay,
            length: allDay
                ? const Duration(hours: 23, minutes: 59, seconds: 59)
                : const Duration(hours: 4),
            recurrence: recurrence,
          ),
        );
        expect(phone.shown, [body]);
        final pending = phone.pending.values.toSet();
        await phone.commands.save(phone.saved.copyWith(title: 'title'));
        await phone.commands.save(phone.saved.copyWith(memo: 'memo'));
        // Not even when the caller cannot tell what changed, as after Siri.
        await phone.service.scheduleEventReminder(
          phone.saved,
          allowImmediate: true,
        );
        expect(phone.shown, [body]);
        // A series gets one more later day in place of the one just shown.
        expect(
          phone.pending.values.toSet(),
          recurrence.isRepeating ? containsAll(pending) : pending,
        );
        // Another day of a series may be reminded at that very time.
        if (!recurrence.isRepeating) expect(pending, isNot(contains(start)));
      });
    }
  }

  test('a title edit keeps the reminders still ahead', () async {
    final phone = await _Phone.create();
    final start = DateTime(2100, 5, 4, 13, 45);
    await phone.commands.save(event(start, [60, 30]));
    expect(phone.shown, ['일정 시작 45분 전이에요.']);
    await phone.commands.save(phone.saved.copyWith(title: 'title'));
    expect(phone.shown, hasLength(1));
    expect(phone.pending.values, [DateTime(2100, 5, 4, 13, 15)]);
  });

  test('a new start or reminder is announced again', () async {
    final phone = await _Phone.create();
    await phone.commands.save(event(DateTime(2100, 5, 4, 13, 5), [60]));
    await phone.commands.save(
      phone.saved.copyWith(startAt: DateTime(2100, 5, 4, 13, 20)),
    );
    await phone.commands.save(
      phone.saved.copyWith(reminderMinutesBeforeList: [60, 30]),
    );
    expect(phone.shown, [
      '일정 시작 5분 전이에요.',
      '일정 시작 20분 전이에요.',
      '일정 시작 20분 전이에요.',
    ]);
  });

  test('an ended event stays silent', () async {
    final phone = await _Phone.create();
    await phone.commands.save(
      event(DateTime(2100, 5, 4, 9), [10], length: const Duration(hours: 1)),
    );
    expect(phone.shown, isEmpty);
    expect(phone.pending, isEmpty);
  });

  test('the wording is translated', () {
    for (final locale in AppLocalizations.supportedLocales.skip(1)) {
      final l10n = AppLocalizations(locale);
      for (final key in [
        '이미 시작한 일정이에요.',
        '오늘 종일 일정이에요.',
        '{hours}시간 {minutes}분 전',
        '{days}일 {hours}시간 전',
      ]) {
        expect(l10n.text(key), isNot(key), reason: '$locale');
      }
    }
  });
}
