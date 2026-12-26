import 'dart:convert';
import 'dart:io';

import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Notifications extends Fake implements NotificationService {
  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {}
}

class _Alarms extends Fake implements AlarmService {}

class _Sync extends Fake implements SyncService {}

/// duet-mcp/test/lms.test.ts checks that the Claude connector writes `after`.
void main() {
  final cases =
      jsonDecode(
            File(
              'test/fixtures/mcp_lms_completion_cases.json',
            ).readAsStringSync(),
          )
          as List;
  for (final item in cases) {
    test('LMS refresh keeps the state: ${item['name']}', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'student@example.com'),
      );
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = DriftEventRepository(database);
      final start = DateTime(2026, 12, 30, 23, 59);
      CalendarEvent event(Map<String, Object?> state) => CalendarEvent(
        id: 'lms:abc',
        title: '[수업] 과제',
        startAt: start,
        endAt: start,
        allDay: false,
        category: EventCategory.basic,
        colorValue: 1,
        completed: state['completed']! as bool,
        lms: LmsEventMetadata.fromJson(
          Map<String, Object?>.from(state['lms']! as Map),
        ),
        createdAt: start,
        updatedAt: start,
      );
      await repository.save(event(Map.from(item['after'] as Map)));

      // The school still reports the assignment as not submitted.
      final school = event(Map.from(item['after'] as Map)).copyWith(
        completed: false,
        lms: LmsEventMetadata.fromJson(
          Map.from((item['after'] as Map)['lms'] as Map)
            ..remove('manuallyCompleted'),
        ),
      );
      await EventCommandService(
        repository: repository,
        settingsRepository: settings,
        notificationService: _Notifications(),
        alarmService: _Alarms(),
        syncService: _Sync(),
      ).importBatch([school]);

      final stored = (await repository.findById('lms:abc'))!;
      expect(stored.completed, item['completed']);
      expect(stored.lms!.manuallyCompleted, item['completed']);
    });
  }
}
