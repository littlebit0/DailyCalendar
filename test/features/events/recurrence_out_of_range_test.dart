import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/calendar_import/calendar_import_service.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/data/recurrence_expander.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_deletion.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';

class _Notifications extends Fake implements NotificationService {}

CalendarEvent _event(
  String id, {
  RecurrenceRule recurrence = const RecurrenceRule(),
}) => CalendarEvent(
  id: id,
  title: id,
  startAt: DateTime(2027, 1, 1, 9),
  endAt: DateTime(2027, 1, 1, 10),
  allDay: false,
  colorValue: 0xff2563eb,
  category: EventCategory.basic,
  createdAt: DateTime.utc(2026, 12),
  updatedAt: DateTime.utc(2026, 12),
  syncStatus: 'pending',
  recurrence: recurrence,
);

const _sizes = [1000000, 50000000, 100000000, 1000000000, 0x7fffffffffffffff];
const _repeating = [
  RecurrenceFrequency.daily,
  RecurrenceFrequency.weekly,
  RecurrenceFrequency.monthly,
  RecurrenceFrequency.yearly,
];

/// #1372, #1503: repeats whose next or last date is past year 9999.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a huge interval keeps every month readable', () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final events = DriftEventRepository(database);
    await events.save(_event('normal'));
    for (final frequency in _repeating) {
      for (final interval in _sizes) {
        for (final byMonthDay in [
          const <int>[],
          const [1],
        ]) {
          await events.save(
            _event(
              '${frequency.name}/$interval/$byMonthDay',
              recurrence: RecurrenceRule(
                frequency: frequency,
                interval: interval,
                byMonthDay: byMonthDay,
              ),
            ),
          );
        }
      }
    }
    final first = await events.eventsInRange(DateTime(2027), DateTime(2027, 2));
    expect(first, hasLength(1 + 4 * _sizes.length * 2));
    expect(
      // A yearly rule's month day repeats in every month of its first year.
      await events.eventsInRange(DateTime(2028), DateTime(2030)),
      isEmpty,
    );
  });

  test('an imported huge interval is kept and shows its first day', () {
    final rule = CalendarImportService.recurrenceFromRrule(
      'FREQ=DAILY;INTERVAL=100000000',
    );
    expect(rule.interval, 100000000);
    expect(
      RecurrenceExpander().expand(
        _event('imported', recurrence: rule),
        DateTime(2027),
        DateTime(2028),
      ),
      hasLength(1),
    );
  });

  test('a deleted series that reaches past year 9999 is not over yet', () {
    for (final frequency in _repeating) {
      for (final (interval, count) in [
        (1, 99999999),
        (1, 200000000),
        (1, 0x7fffffffffffffff),
        (50000000, 3),
        (0x7fffffffffffffff, 0x7fffffffffffffff),
      ]) {
        final event = _event(
          'x',
          recurrence: RecurrenceRule(
            frequency: frequency,
            interval: interval,
            count: count,
          ),
        ).copyWith(deletedAt: DateTime.utc(2027, 2));
        expect(
          canCompactDeletedEvent(event, DateTime(2030)),
          isFalse,
          reason: '$frequency $interval $count',
        );
      }
    }
    // The same with detail conditions, whose dates are worked out one by one.
    for (final (interval, end) in [(1000000, isFalse), (1, isTrue)]) {
      final event = _event(
        'x',
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.yearly,
          interval: interval,
          count: 3,
          byMonth: const [1],
          byMonthDay: const [1],
        ),
      ).copyWith(deletedAt: DateTime.utc(2027, 2));
      expect(canCompactDeletedEvent(event, DateTime(2030)), end);
    }
    final finished = _event(
      'x',
      recurrence: const RecurrenceRule(
        frequency: RecurrenceFrequency.daily,
        count: 10,
      ),
    ).copyWith(deletedAt: DateTime.utc(2027, 2));
    expect(canCompactDeletedEvent(finished, DateTime(2027, 1, 10)), isFalse);
    expect(canCompactDeletedEvent(finished, DateTime(2027, 1, 11)), isTrue);
  });

  test('a deleted 99,999,999-day series does not stop uploads', () async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final events = DriftEventRepository(database);
    final drive = FakeAppDataDrive();
    final service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth('a@example.com'),
      eventRepository: events,
      notificationService: _Notifications(),
      settingsRepository: settings,
      httpClient: MockClient(drive.handle),
      changeSyncDelay: const Duration(days: 1),
      automaticRetryDelays: const [],
    );
    addTearDown(() async {
      await service.stop();
      service.dispose();
      await database.close();
    });
    await settings.saveGoogleAccount(
      const GoogleAccount(email: 'a@example.com'),
    );
    await events.save(
      _event(
        'long',
        recurrence: const RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          count: 99999999,
        ),
      ).copyWith(
        deletedAt: DateTime.utc(2026, 12, 2),
        syncStatus: 'pending_delete',
      ),
    );
    await events.save(_event('normal'));

    await service.syncPendingChangesNow();

    expect(
      drive.names,
      containsAll([eventDriveFile('long'), eventDriveFile('normal')]),
    );
    expect(await service.hasPendingChanges(), isFalse);
  });

  // The window is left open: closing it is #1369.
  for (final (field, value, limit) in [
    (find.byIcon(Icons.repeat), '1000', '999'),
    (find.text('20000회'), '10000', '9999'),
  ]) {
    testWidgets('the number window refuses $value and says why', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: EventEditorDialog(
            initialDate: DateTime(2027),
            event: _event(
              'edit',
              recurrence: const RecurrenceRule(
                frequency: RecurrenceFrequency.daily,
                interval: 2,
                // Saved before there was a limit.
                count: 20000,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog).last,
          matching: find.byType(TextField),
        ),
        value,
      );
      await tester.tap(find.text('적용'));
      await tester.pumpAndSettle();
      expect(find.text('$limit 이하의 숫자를 입력해 주세요.'), findsOneWidget);
    });
  }
}
