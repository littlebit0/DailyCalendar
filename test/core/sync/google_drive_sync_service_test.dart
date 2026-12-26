import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';

import 'package:daily/core/analytics/product_analytics.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/auth/apple_account.dart';
import 'package:daily/core/auth/daily_account.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/sync/paced_http_client.dart';
import 'package:daily/core/sync/settings_sync_document.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:drift/native.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_deletion.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';
import '../../support/full_restore.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _latestMergeTests();

  for (final appleLinked in [false, true]) {
    test('a Google login without a linked Drive account uploads nothing '
        '(${appleLinked ? 'Apple account' : 'local start'}, #1428)', () async {
      SharedPreferences.setMockInitialValues({
        if (appleLinked)
          'dailyAccount': jsonEncode(
            const DailyAccount(
              id: 'apple',
              appleAccount: AppleAccount(userIdentifier: 'apple-user'),
            ).toJson(),
          ),
      });
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      await repository.save(
        _event(
          id: 'private',
          title: 'private',
          startAt: DateTime(2026, 9, 14),
          endAt: DateTime(2026, 9, 15),
          updatedAt: DateTime(2026, 9, 14),
          syncStatus: 'pending',
        ),
      );
      var requests = 0;
      final service = _service(
        repository: repository,
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        linkAccount: false,
        httpClient: MockClient((_) async {
          requests++;
          return _driveFiles([]);
        }),
      );
      addTearDown(service.dispose);
      for (final sync in [
        service.backupNow,
        service.syncPendingChangesNow,
        () => service.syncPendingChangesNow(restoreAfterBackup: true),
        service.checkForRemoteChangesNow,
      ]) {
        await expectLater(sync(), throwsA(isA<GoogleDriveAuthException>()));
      }
      expect(requests, 0);
      expect((await repository.findById('private'))?.syncStatus, 'pending');
      expect(service.statusNotifier.value.lastSyncedAt, isNull);
    });
  }

  for (final reason in ['rateLimitExceeded', 'userRateLimitExceeded']) {
    test(
      '403 $reason remains retryable without account reconnection',
      () async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        var requests = 0;
        final service = _service(
          repository: _MemoryEventRepository(),
          notificationService: _FakeNotificationService(),
          preferences: preferences,
          automaticRetryDelays: const [Duration(milliseconds: 10)],
          httpClient: _versionedClient((request) async {
            if (++requests == 1) {
              return http.Response(
                jsonEncode({
                  'error': {
                    'errors': [
                      {'reason': reason},
                    ],
                    'code': 403,
                  },
                }),
                403,
              );
            }
            return _driveFiles([]);
          }),
        );
        addTearDown(service.dispose);
        final completed = Completer<void>();
        service.statusNotifier.addListener(() {
          if (service.statusNotifier.value.lastSyncedAt != null &&
              !completed.isCompleted) {
            completed.complete();
          }
        });
        await expectLater(
          service.checkForRemoteChangesNow(),
          throwsA(
            isA<GoogleDriveSyncException>().having(
              (error) => error.message,
              'message',
              contains('요청이 너무 많아요'),
            ),
          ),
        );
        await completed.future.timeout(const Duration(seconds: 2));
        expect(requests, greaterThan(1));
        expect(service.statusNotifier.value.error, isNull);
      },
    );
  }

  test(
    'startup propagates failure without backing up pending local changes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      await repository.save(
        _event(
          id: 'pending',
          title: 'local',
          startAt: DateTime(2026, 9, 14),
          endAt: DateTime(2026, 9, 15),
          updatedAt: DateTime(2026, 9, 14),
          syncStatus: 'pending',
        ),
      );
      final requests = <http.Request>[];
      final service = _service(
        repository: repository,
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient((request) async {
          requests.add(request);
          return http.Response('offline', 503);
        }),
      );
      addTearDown(service.dispose);
      await expectLater(
        service.start(),
        throwsA(isA<GoogleDriveSyncException>()),
      );
      expect((await repository.findById('pending'))?.syncStatus, 'pending');
      expect(requests.every((request) => request.method == 'GET'), isTrue);
      expect(service.statusNotifier.value.lastSyncedAt, isNull);
    },
  );

  test(
    'startup retry checks changes first and unchanged data avoids full download',
    () async {
      SharedPreferences.setMockInitialValues({
        'driveDocumentsBootstrapped': ['tester@example.com'],
      });
      final preferences = await SharedPreferences.getInstance();
      await SettingsRepository(
        preferences: preferences,
      ).saveDriveChangePageToken(
        accountEmail: 'tester@example.com',
        pageToken: 'baseline',
      );
      var calls = 0;
      final service = _service(
        repository: _MemoryEventRepository(),
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient((request) async {
          expect(request.url.path, '/drive/v3/changes');
          if (++calls == 1) return http.Response('offline', 503);
          return _jsonResponse({'changes': [], 'newStartPageToken': 'next'});
        }),
      );
      addTearDown(service.dispose);
      await expectLater(
        service.start(),
        throwsA(isA<GoogleDriveSyncException>()),
      );
      await service.start().timeout(const Duration(seconds: 1));
      expect(calls, 2);
      expect(service.statusNotifier.value.message, '최신 상태');
    },
  );

  test(
    'account change during startup download never applies old account events',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settings = SettingsRepository(preferences: preferences);
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'tester@example.com'),
      );
      final repository = _MemoryEventRepository();
      final downloading = Completer<void>();
      final response = Completer<http.Response>();
      final service = _service(
        repository: repository,
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient((request) async {
          if (request.url.path == '/drive/v3/changes/startPageToken') {
            return _jsonResponse({'startPageToken': 'baseline'});
          }
          if (request.url.path == '/drive/v3/files') {
            if ((request.url.queryParameters['q'] ?? '').contains(
              'daily-sync-v2-event-',
            )) {
              return _driveFiles([
                {
                  'id': 'old-event-file',
                  'name': 'daily-sync-v2-event-old-event.json',
                },
              ]);
            }
            return _driveFiles([]);
          }
          downloading.complete();
          return response.future;
        }, answersStartToken: true),
      );
      addTearDown(service.dispose);
      final operation = service.start();
      final expectation = expectLater(
        operation,
        throwsA(isA<GoogleDriveAuthException>()),
      );
      await downloading.future;
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'other@example.com'),
      );
      response.complete(
        _jsonResponse(
          _eventFileJson(
            id: 'old-event',
            title: 'old account data',
            startAt: '2026-09-14T09:00:00',
            endAt: '2026-09-14T10:00:00',
          ),
        ),
      );
      await expectation;
      expect(repository.events, isEmpty);
      expect(settings.driveChangePageToken('tester@example.com'), isNull);
    },
  );

  for (final count in [1, 20, 100]) {
    test(
      'default pacing restores $count events concurrently within the cap without missing requests',
      () async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final repository = _MemoryEventRepository();
        final notifications = _FakeNotificationService();
        var active = 0;
        var peak = 0;
        final downloaded = <String>[];
        final client = _versionedClient((request) async {
          active++;
          if (active > peak) peak = active;
          try {
            await Future<void>.delayed(const Duration(milliseconds: 1));
            expect(request.method, 'GET');
            if (request.url.path == '/drive/v3/files') {
              if ((request.url.queryParameters['q'] ?? '').contains(
                'daily-sync-v2-event-',
              )) {
                return _driveFiles(
                  List.generate(
                    count,
                    (i) => {
                      'id': 'sample-$i',
                      'name': 'daily-sync-v2-event-sample-$i.json',
                    },
                  ),
                );
              }
              return _driveFiles([]);
            }
            final id = request.url.pathSegments.last;
            if (id.startsWith('sample-')) {
              downloaded.add(id);
              return _jsonResponse(
                _eventFileJson(
                  id: id,
                  title: 'fixture',
                  startAt: '2026-06-01T00:00:00.000Z',
                  endAt: '2026-06-02T00:00:00.000Z',
                ),
              );
            }
            return http.Response('fixture unexpected request', 500);
          } finally {
            active--;
          }
        });
        final service = _service(
          repository: repository,
          notificationService: notifications,
          preferences: preferences,
          httpClient: client,
          driveRequestDelay: null,
        );
        addTearDown(service.dispose);
        await service.checkForRemoteChangesNow();
        expect(
          peak,
          count < GoogleDriveSyncService.defaultDriveConcurrency
              ? lessThanOrEqualTo(
                  GoogleDriveSyncService.defaultDriveConcurrency,
                )
              : GoogleDriveSyncService.defaultDriveConcurrency,
        );
        expect(downloaded.toSet(), {
          for (var i = 0; i < count; i++) 'sample-$i',
        });
        expect(downloaded.length, count);
        expect(repository.events.map((e) => e.id).toSet(), downloaded.toSet());
        expect(notifications.scheduled.length, count);
      },
    );
  }

  group('per-event following-day display (#791)', () {
    final uploads = <Map<String, Object?>>[];
    late GoogleDriveSyncService lastService;
    late _MemoryEventRepository lastRepository;
    Future<CalendarEvent?> restore({
      CalendarEvent? local,
      bool? remoteValue,
      String remoteUpdatedAt = '2026-06-10T00:00:00.000Z',
    }) async {
      uploads.clear();
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      if (local != null) await repository.save(local);
      final client = _versionedClient((request) async {
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          if ((request.url.queryParameters['q'] ?? '').contains(
            'daily-sync-v2-event-',
          )) {
            return _driveFiles([
              {'id': 'night-file', 'name': 'daily-sync-v2-event-night.json'},
            ]);
          }
          return _driveFiles([]);
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/night-file') {
          return _jsonResponse(
            _eventFileJson(
              id: 'night',
              title: '구버전에서 고친 제목',
              startAt: '2026-06-01T00:00:00.000Z',
              endAt: '2026-06-02T00:00:00.000Z',
              updatedAt: remoteUpdatedAt,
              showOvernightOnFollowingDays: remoteValue,
            ),
          );
        }
        if (request.method == 'PUT' &&
            request.url.path == '/upload/drive/v2/files/night-file') {
          uploads.add(jsonDecode(request.body) as Map<String, Object?>);
          return _jsonResponse({'id': 'night-file'});
        }
        return http.Response('unexpected ${request.method}', 500);
      });
      final service = _service(
        repository: repository,
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: client,
      );
      addTearDown(service.dispose);
      lastService = service;
      lastRepository = repository;
      await service.checkForRemoteChangesNow();
      return repository.findById('night');
    }

    CalendarEvent local() => _event(
      id: 'night',
      title: '로컬 제목',
      startAt: DateTime(2026, 6, 1),
      endAt: DateTime(2026, 6, 2),
      updatedAt: DateTime.utc(2026, 6, 1),
    ).copyWith(showOvernightOnFollowingDays: false);

    test('a file without the key reads as on', () async {
      final restored = await restore();
      expect(restored!.showOvernightOnFollowingDays, isTrue);
    });

    test('an explicit value round-trips from the file', () async {
      final restored = await restore(remoteValue: false);
      expect(restored!.showOvernightOnFollowingDays, isFalse);
    });

    test(
      'a newer edit from an older app keeps this device\'s value and re-uploads',
      () async {
        final restored = await restore(local: local());
        expect(restored!.title, '구버전에서 고친 제목');
        expect(restored.showOvernightOnFollowingDays, isFalse);
        expect(restored.syncStatus, 'pending');

        // The repaired event then uploads instead of reporting a conflict.
        await lastService.backupNow(eventIds: {'night'});
        final uploaded = uploads.single['event'] as Map<String, Object?>;
        expect(uploaded['showOvernightOnFollowingDays'], isFalse);
        expect(uploaded['title'], '구버전에서 고친 제목');
        final synced = (await lastRepository.findById('night'))!;
        expect(synced.syncStatus, 'synced');
        expect(synced.showOvernightOnFollowingDays, isFalse);
      },
    );

    test('a newer file from 4.1.1 still replaces the value', () async {
      final restored = await restore(local: local(), remoteValue: true);
      expect(restored!.showOvernightOnFollowingDays, isTrue);
      expect(restored.syncStatus, 'synced');
    });
  });

  group('alarm lists across a 4.1.0 edit (#819)', () {
    final uploads = <Map<String, Object?>>[];
    late GoogleDriveSyncService lastService;
    late _MemoryEventRepository lastRepository;
    Future<CalendarEvent?> restore({
      required CalendarEvent local,
      required Map<String, Object?> remoteAlarm,
      bool? remoteOvernight,
    }) async {
      uploads.clear();
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      await repository.save(local);
      final base = _eventFileJson(
        id: 'alarms',
        title: '구버전에서 고친 제목',
        startAt: '2026-06-01T00:00:00.000Z',
        endAt: '2026-06-02T00:00:00.000Z',
        updatedAt: '2026-06-10T00:00:00.000Z',
        showOvernightOnFollowingDays: remoteOvernight,
      );
      final file = {
        ...base,
        'event': {...base['event'] as Map<String, Object?>, ...remoteAlarm},
      };
      final client = _versionedClient((request) async {
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          if ((request.url.queryParameters['q'] ?? '').contains(
            'daily-sync-v2-event-',
          )) {
            return _driveFiles([
              {'id': 'alarms-file', 'name': 'daily-sync-v2-event-alarms.json'},
            ]);
          }
          return _driveFiles([]);
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/alarms-file') {
          return _jsonResponse(file);
        }
        if (request.method == 'PUT' &&
            request.url.path == '/upload/drive/v2/files/alarms-file') {
          uploads.add(jsonDecode(request.body) as Map<String, Object?>);
          return _jsonResponse({'id': 'alarms-file'});
        }
        return http.Response('unexpected ${request.method}', 500);
      });
      final service = _service(
        repository: repository,
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: client,
      );
      addTearDown(service.dispose);
      lastService = service;
      lastRepository = repository;
      await service.checkForRemoteChangesNow();
      return repository.findById('alarms');
    }

    final customAt = DateTime(2026, 5, 31, 20);
    // Earliest trigger is the custom time, so 4.1.0 keeps only that one.
    CalendarEvent local({bool enabled = true}) =>
        _event(
          id: 'alarms',
          title: '로컬 제목',
          startAt: DateTime(2026, 6, 1),
          endAt: DateTime(2026, 6, 2),
          updatedAt: DateTime.utc(2026, 6, 1),
        ).copyWith(
          alarmEnabled: enabled,
          alarmMinutesBeforeList: const [0, 10, 60],
          alarmCustomAtList: [customAt],
        );
    Map<String, Object?> legacyAlarm({
      bool enabled = true,
      int minutes = 0,
      DateTime? custom,
    }) => {
      'alarmEnabled': enabled,
      'allDayAlarmMinutes': 9 * 60,
      'alarmMinutesBefore': minutes,
      'alarmCustomAt': custom?.toUtc().toIso8601String(),
    };

    test(
      'a 4.1.0 title edit keeps this device\'s alarm list and re-uploads',
      () async {
        final before = local();
        expect(before.alarmCustomAt, customAt);
        final restored = await restore(
          local: before,
          remoteAlarm: legacyAlarm(custom: customAt),
        );
        expect(restored!.title, '구버전에서 고친 제목');
        expect(restored.alarmMinutesBeforeList, [0, 10, 60]);
        expect(restored.alarmCustomAtList, [customAt]);
        expect(restored.alarmFireTimes, before.alarmFireTimes);
        expect(restored.syncStatus, 'pending');

        await lastService.backupNow(eventIds: {'alarms'});
        final uploaded = uploads.single['event'] as Map<String, Object?>;
        expect(uploaded['title'], '구버전에서 고친 제목');
        expect(uploaded['alarmMinutesBeforeList'], [0, 10, 60]);
        expect(uploaded['alarmCustomAtList'], [
          customAt.toUtc().toIso8601String(),
        ]);
        expect(uploaded['alarmCustomAt'], customAt.toUtc().toIso8601String());
        final synced = (await lastRepository.findById('alarms'))!;
        expect(synced.syncStatus, 'synced');
        expect(synced.alarmFireTimes, before.alarmFireTimes);
      },
    );

    test('a 4.1.0 edit of the single alarm still replaces the list', () async {
      final restored = await restore(
        local: local(),
        remoteAlarm: legacyAlarm(minutes: 30),
      );
      expect(restored!.alarmMinutesBeforeList, [30]);
      expect(restored.alarmCustomAtList, isEmpty);
      expect(restored.syncStatus, 'synced');
    });

    test('a 4.1.0 edit that turns the alarm off is kept as-is', () async {
      final restored = await restore(
        local: local(),
        remoteAlarm: legacyAlarm(enabled: false, custom: customAt),
      );
      expect(restored!.alarmEnabled, isFalse);
      expect(restored.hasMultipleAlarmTimes, isFalse);
      expect(restored.syncStatus, 'synced');
    });

    test('a 4.1.1 file reduced to one alarm is not refilled', () async {
      final restored = await restore(
        local: local(),
        remoteAlarm: legacyAlarm(custom: customAt),
        remoteOvernight: true,
      );
      expect(restored!.alarmFireTimes, [customAt]);
      expect(restored.syncStatus, 'synced');
    });
  });

  test('restore sync downloads v2 event files without uploading', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final requests = <http.Request>[];
    final httpClient = _versionedClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('daily-sync-v2-settings.json')) {
          return _driveFiles([]);
        }
        if (query.contains('daily-sync-v2-event-')) {
          return _driveFiles([
            {
              'id': 'remote-event-1',
              'name': 'daily-sync-v2-event-iphone-all-day.json',
            },
            {
              'id': 'remote-event-2',
              'name': 'daily-sync-v2-event-iphone-all-day-offset.json',
            },
          ]);
        }
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/remote-event-1') {
        final payload = _eventFileJson(
          id: 'iphone-all-day',
          title: '6.1 평일외출',
          startAt: '2026-06-01T00:00:00.000Z',
          endAt: '2026-06-02T00:00:00.000Z',
        );
        (payload['event'] as Map)['recurrenceFrequency'] = 'monthly';
        (payload['event'] as Map)['recurrenceAnchorDay'] = 31;
        (payload['event'] as Map)['recurrenceDetails'] =
            '{"byDay":["2TU"],"bySetPos":[1]}';
        return _jsonResponse(payload);
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/remote-event-2') {
        return _jsonResponse(
          _eventFileJson(
            id: 'iphone-all-day-offset',
            title: '6.5 평일외출',
            startAt: '2026-06-05T00:00:00.000+14:00',
            endAt: '2026-06-06T00:00:00.000+14:00',
          ),
        );
      }
      if (request.url.path.startsWith('/upload/drive/v3/files')) {
        fail('restore sync must not upload Google Drive files');
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.checkForRemoteChangesNow();

    final saved = {for (final event in repository.events) event.id: event};
    expect(saved['iphone-all-day']!.allDay, isTrue);
    expect(saved['iphone-all-day']!.recurrence.anchorDay, 31);
    expect(saved['iphone-all-day']!.recurrence.byDay, ['2TU']);
    expect(saved['iphone-all-day']!.recurrence.bySetPos, [1]);
    expect(saved['iphone-all-day']!.startAt, DateTime(2026, 6, 1));
    expect(saved['iphone-all-day']!.endAt, DateTime(2026, 6, 2));
    expect(saved['iphone-all-day-offset']!.allDay, isTrue);
    expect(saved['iphone-all-day-offset']!.startAt, DateTime(2026, 6, 5));
    expect(saved['iphone-all-day-offset']!.endAt, DateTime(2026, 6, 6));
    expect(notificationService.scheduled.length, 2);
    expect(notificationService.scheduled.first.startAt, DateTime(2026, 6, 1));
    expect(
      requests.any(
        (request) => request.url.toString().contains('daily-sync-v1'),
      ),
      isFalse,
    );
  });

  test('a scheduled backup waits until a running restore completes', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final pending = _event(
      id: 'pending-before-restore',
      title: '복원 전 로컬 변경',
      startAt: DateTime.utc(2026, 8, 21, 9),
      endAt: DateTime.utc(2026, 8, 21, 10),
      updatedAt: DateTime.utc(2026, 8, 21, 8),
      syncStatus: 'pending',
    );
    await repository.save(pending);

    final restoreStarted = Completer<void>();
    final releaseRestore = Completer<void>();
    final drive = FakeAppDataDrive()
      ..intercept = (request) async {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('daily-sync-v2-settings.json') &&
            !restoreStarted.isCompleted) {
          restoreStarted.complete();
          await releaseRestore.future;
        }
        return null;
      };

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: MockClient(drive.handle),
      changeSyncDelay: const Duration(milliseconds: 50),
    );
    addTearDown(service.dispose);

    await service.queueEventUpsert(pending);
    final restore = service.checkForRemoteChangesNow();
    await restoreStarted.future;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(drive.writes, isEmpty);

    releaseRestore.complete();
    await restore;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(
      drive.writes.where((name) => name.startsWith('daily-sync-v2-event-')),
      [eventDriveFile(pending.id)],
    );
  });

  test(
    'manual restore leaves local settings and events unchanged on partial download failure',
    () async {
      SharedPreferences.setMockInitialValues({'weekStartsOnMonday': false});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final local = _event(
        id: 'local-before-failure',
        title: '로컬 보존 일정',
        startAt: DateTime.utc(2026, 8, 21, 9),
        endAt: DateTime.utc(2026, 8, 21, 10),
        updatedAt: DateTime.utc(2026, 8, 21, 8),
        syncStatus: 'pending',
      );
      await repository.save(local);
      final requests = <http.Request>[];
      final httpClient = _versionedClient((request) async {
        requests.add(request);
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('daily-sync-v2-settings.json')) {
            return _driveFiles([
              {'id': 'settings-file', 'name': 'daily-sync-v2-settings.json'},
            ]);
          }
          if (query.contains('daily-sync-v2-event-')) {
            return _driveFiles([
              {
                'id': 'valid-event-file',
                'name': 'daily-sync-v2-event-valid-event.json',
              },
              {
                'id': 'broken-event-file',
                'name': 'daily-sync-v2-event-broken-event.json',
              },
            ]);
          }
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/settings-file') {
          return _jsonResponse({
            'schemaVersion': 2,
            'type': 'settings',
            'settings': {'weekStartsOnMonday': true},
          });
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/valid-event-file') {
          return _jsonResponse(
            _eventFileJson(
              id: 'valid-event',
              title: '원격 일정',
              startAt: '2026-08-22T09:00:00.000Z',
              endAt: '2026-08-22T10:00:00.000Z',
            ),
          );
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/broken-event-file') {
          return http.Response('server unavailable', 500);
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });
      final service = _service(
        repository: repository,
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      await expectLater(
        service.checkForRemoteChangesNow(),
        throwsA(isA<GoogleDriveSyncException>()),
      );

      expect(
        SettingsRepository(preferences: preferences).load().weekStartsOnMonday,
        isFalse,
      );
      expect(repository.events, hasLength(1));
      final preserved = await repository.findById(local.id);
      expect(preserved?.title, local.title);
      expect(preserved?.updatedAt, local.updatedAt);
      expect(preserved?.syncStatus, local.syncStatus);
      expect(await repository.findById('valid-event'), isNull);
      expect(requests.where((request) => request.method != 'GET'), isEmpty);
      expect(service.statusNotifier.value.message, '동기화 실패');
    },
  );

  test(
    'manual restore rolls settings back when atomic event merge fails',
    () async {
      SharedPreferences.setMockInitialValues({'weekStartsOnMonday': false});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository()..failAtomicRestore = true;
      final local = _event(
        id: 'local-before-transaction-failure',
        title: '트랜잭션 전 일정',
        startAt: DateTime.utc(2026, 8, 21, 9),
        endAt: DateTime.utc(2026, 8, 21, 10),
        updatedAt: DateTime.utc(2026, 8, 21, 8),
      );
      await repository.save(local);
      final requests = <http.Request>[];
      final httpClient = _versionedClient((request) async {
        requests.add(request);
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('daily-sync-v2-settings.json')) {
            return _driveFiles([
              {'id': 'settings-file', 'name': 'daily-sync-v2-settings.json'},
            ]);
          }
          if (query.contains('daily-sync-v2-event-')) {
            return _driveFiles([
              {
                'id': 'remote-event-file',
                'name': 'daily-sync-v2-event-remote-event.json',
              },
            ]);
          }
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/settings-file') {
          return _jsonResponse({
            'schemaVersion': 2,
            'type': 'settings',
            'settings': {'weekStartsOnMonday': true},
          });
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/remote-event-file') {
          return _jsonResponse(
            _eventFileJson(
              id: 'remote-event',
              title: '원격 일정',
              startAt: '2026-08-22T09:00:00.000Z',
              endAt: '2026-08-22T10:00:00.000Z',
            ),
          );
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });
      final service = _service(
        repository: repository,
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      await expectLater(
        service.checkForRemoteChangesNow(),
        throwsA(isA<StateError>()),
      );

      expect(
        SettingsRepository(preferences: preferences).load().weekStartsOnMonday,
        isFalse,
      );
      expect(repository.events, hasLength(1));
      final preserved = await repository.findById(local.id);
      expect(preserved?.title, local.title);
      expect(preserved?.updatedAt, local.updatedAt);
      expect(service.settingsRevisionNotifier.value, 0);
      expect(requests.where((request) => request.method != 'GET'), isEmpty);
    },
  );

  test(
    'backup-only event sync uploads only the changed v2 event file',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      final changed =
          _event(
            id: 'queued-event',
            title: '6.20~21 캠핑 약속',
            startAt: DateTime(2026, 6, 20),
            endAt: DateTime(2026, 6, 22),
            updatedAt: DateTime(2026, 5, 30, 18),
            syncStatus: 'pending',
          ).copyWith(
            completed: true,
            alarmMinutesBefore: 30,
            alarmCustomAt: DateTime.utc(2026, 6, 19, 22),
            showOvernightOnFollowingDays: false,
            recurrence: const RecurrenceRule(
              frequency: RecurrenceFrequency.monthly,
              anchorDay: 31,
              byDay: ['MO', 'WE'],
            ),
          );
      await repository.save(changed);

      final uploadedEventBodies = <Map<String, Object?>>[];
      final requests = <http.Request>[];
      final httpClient = _versionedClient((request) async {
        requests.add(request);
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('daily-sync-v2-settings.json')) {
            fail('queued event sync must not touch the settings file');
          }
          if (query.contains('daily-sync-v2-event-queued-event.json')) {
            return _driveFiles([
              {
                'id': 'remote-queued-event',
                'name': 'daily-sync-v2-event-queued-event.json',
              },
            ]);
          }
          if (query.contains('name contains')) {
            fail('queued event sync must not list every event file');
          }
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/remote-queued-event') {
          return _jsonResponse(
            _eventFileJson(
              id: changed.id,
              title: '이전 일정',
              startAt: changed.startAt.toIso8601String(),
              endAt: changed.endAt.toIso8601String(),
              updatedAt: '2025-05-30T17:00:00.000Z',
              sourceDeviceId: 'remote-device',
            ),
          );
        }
        if (request.method == 'PUT' &&
            request.url.path == '/upload/drive/v2/files/remote-queued-event') {
          uploadedEventBodies.add(
            jsonDecode(request.body) as Map<String, Object?>,
          );
          return _jsonResponse({'id': 'remote-queued-event'});
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });

      final service = _service(
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      await service.backupNow(eventIds: {changed.id});

      expect(uploadedEventBodies, hasLength(1));
      final event = uploadedEventBodies.single['event'] as Map<String, Object?>;
      expect(event['id'], 'queued-event');
      expect(event['startDate'], '2026-06-20');
      expect(event['endDate'], '2026-06-22');
      expect(event['title'], '6.20~21 캠핑 약속');
      expect(event['completed'], isTrue);
      expect(event['recurrenceAnchorDay'], 31);
      expect(event['recurrenceDetails'], '{"byDay":["MO","WE"]}');
      expect(event['alarmMinutesBefore'], 30);
      expect(event['alarmCustomAt'], '2026-06-19T22:00:00.000Z');
      expect(event['showOvernightOnFollowingDays'], isFalse);
      expect((await repository.findById('queued-event'))!.syncStatus, 'synced');
      expect(
        requests.any(
          (request) => request.url.toString().contains('daily-sync-v1'),
        ),
        isFalse,
      );
    },
  );

  test('several alarm times round-trip through the v2 event file and older '
      'clients keep the earliest one', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final start = DateTime(2026, 12, 3, 14);
    final customAt = DateTime(2026, 12, 2, 21, 30);
    final changed = CalendarEvent(
      id: 'multi-alarm',
      title: '발표',
      startAt: start,
      endAt: start.add(const Duration(hours: 1)),
      allDay: false,
      category: EventCategory.basic,
      colorValue: EventCategory.basic.colorValue,
      createdAt: DateTime.utc(2026, 11, 1),
      updatedAt: DateTime.utc(2026, 11, 8),
      syncStatus: 'pending',
      alarmEnabled: true,
      alarmMinutesBeforeList: const [0, 10, 30],
      alarmCustomAtList: [customAt],
    );
    await repository.save(changed);

    Map<String, Object?>? uploaded;
    var serve = <String, Map<String, Object?>>{};
    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('daily-sync-v2-event-multi-alarm.json')) {
          return _driveFiles([
            {'id': 'remote', 'name': 'daily-sync-v2-event-multi-alarm.json'},
          ]);
        }
        return _driveFiles([
          for (final id in serve.keys)
            {'id': id, 'name': 'daily-sync-v2-event-$id.json'},
        ]);
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/remote') {
        return _jsonResponse(
          _eventFileJson(
            id: changed.id,
            title: '이전',
            startAt: changed.startAt.toIso8601String(),
            endAt: changed.endAt.toIso8601String(),
            updatedAt: '2025-01-01T00:00:00.000Z',
          ),
        );
      }
      if (request.method == 'GET' &&
          request.url.path.startsWith('/drive/v3/files/')) {
        final id = request.url.pathSegments.last;
        return _jsonResponse({
          'schemaVersion': 2,
          'type': 'event',
          'event': serve[id],
        });
      }
      if (request.method == 'PUT') {
        uploaded =
            (jsonDecode(request.body) as Map<String, Object?>)['event']
                as Map<String, Object?>;
        return _jsonResponse({'id': 'remote'});
      }
      return http.Response('unexpected ${request.url}', 500);
    });
    final service = _service(
      repository: repository,
      notificationService: _FakeNotificationService(),
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.backupNow(eventIds: {changed.id});
    final body = uploaded!;
    // The legacy keys hold the earliest trigger (the custom time).
    expect(body['alarmCustomAt'], customAt.toUtc().toIso8601String());
    expect(body['alarmMinutesBefore'], 0);
    expect(body['alarmMinutesBeforeList'], [0, 10, 30]);
    expect(body['alarmCustomAtList'], [customAt.toUtc().toIso8601String()]);

    // A 4.1.0 rewrite has no lists; one that kept the lists but changed
    // only the legacy keys also wins with its single alarm.
    final olderRewrite = Map<String, Object?>.from(body)
      ..remove('alarmMinutesBeforeList')
      ..remove('alarmCustomAtList')
      ..['id'] = 'older';
    final legacyEdit = Map<String, Object?>.from(body)
      ..['id'] = 'edited'
      ..['alarmCustomAt'] = null
      ..['alarmMinutesBefore'] = 60;
    serve = {'multi-alarm': body, 'older': olderRewrite, 'edited': legacyEdit};
    final events = {
      for (final event in (await service.downloadEventsForMigration())!)
        event.id: event,
    };

    final restored = events['multi-alarm']!;
    expect(restored.alarmMinutesBeforeList, [0, 10, 30]);
    expect(restored.alarmCustomAtList, [customAt]);
    expect(restored.alarmFireTimes, changed.alarmFireTimes);
    expect(events['older']!.alarmFireTimes, [customAt]);
    expect(events['edited']!.alarmMinutesBeforeList, [60]);
    expect(events['edited']!.alarmCustomAtList, isEmpty);
  });

  test(
    'migration download reads Todo completion without mutating local data',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      final httpClient = _versionedClient((request) async {
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          return _driveFiles([
            {
              'id': 'migration-event-file',
              'name': 'daily-sync-v2-event-migration-event.json',
            },
          ]);
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/migration-event-file') {
          return _jsonResponse(
            _eventFileJson(
              id: 'migration-event',
              title: '완료한 일정',
              startAt: '2026-08-21T09:00:00.000Z',
              endAt: '2026-08-21T10:00:00.000Z',
              completed: true,
            ),
          );
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });
      final service = _service(
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      final events = await service.downloadEventsForMigration();

      expect(events, hasLength(1));
      expect(events!.single.completed, isTrue);
      expect(await repository.allEventsForSync(), isEmpty);
    },
  );

  test(
    'queued settings change uploads the settings file without an event',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      await settingsRepository.save(
        settingsRepository.load().copyWith(
          calendarManualEventOrders: {
            '2026-08-21': CalendarManualEventOrder(
              eventKeys: const ['second', 'first'],
              updatedAt: DateTime.utc(2026, 8, 21, 3),
              deviceId: 'local-device',
            ),
          },
        ),
      );
      final uploaded = <String>[];
      final httpClient = _versionedClient((request) async {
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('daily-sync-v2-settings.json')) {
            return _driveFiles([]);
          }
        }
        if (request.method == 'POST' &&
            request.url.path == '/upload/drive/v3/files') {
          uploaded.add(request.body);
          return _jsonResponse({'id': 'settings-file'});
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });
      final service = _service(
        repository: _MemoryEventRepository(),
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: httpClient,
        changeSyncDelay: const Duration(milliseconds: 20),
      );
      addTearDown(service.dispose);

      await service.syncPendingChangesNow();

      expect(uploaded, hasLength(1));
      expect(uploaded.single, contains('calendarManualEventOrders'));
      expect(uploaded.single, contains('2026-08-21'));
      expect(uploaded.single, contains('second'));
      expect(settingsRepository.hasPendingSettingsSync, isFalse);
    },
  );

  test('settings backup does not upload unchanged event files', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    await repository.save(
      _event(
        id: 'unchanged-event',
        title: '변경 없는 일정',
        startAt: DateTime(2026, 6, 10),
        endAt: DateTime(2026, 6, 11),
        updatedAt: DateTime(2026, 6, 1, 9),
      ),
    );
    final requests = <http.Request>[];
    final httpClient = _versionedClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('daily-sync-v2-settings.json')) {
          return _driveFiles([]);
        }
        fail('settings backup must not list event files');
      }
      if (request.method == 'POST' &&
          request.url.path == '/upload/drive/v3/files') {
        return _jsonResponse({'id': 'settings-file'});
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.backupNow();

    expect(requests.where((request) => request.method == 'POST'), hasLength(1));
    expect(
      requests.any((request) => request.body.contains('unchanged-event')),
      isFalse,
    );
  });

  test(
    'pending category color sync uploads matching event and settings snapshots',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settingsRepository = SettingsRepository(preferences: preferences);
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      final category = EventCategory.custom(
        label: '업무',
        colorValue: 0xff7c3aed,
      );
      await settingsRepository.save(
        AppSettings(categories: [EventCategory.basic, category]),
      );
      await repository.save(
        _event(
          id: 'category-color-event',
          title: '최종 색상 일정',
          startAt: DateTime(2026, 7, 30, 10),
          endAt: DateTime(2026, 7, 30, 11),
          updatedAt: DateTime(2026, 7, 29, 12),
          syncStatus: 'pending',
        ).copyWith(category: category, colorValue: category.colorValue),
      );

      final uploadOrder = <String>[];
      Map<String, Object?>? uploadedEvent;
      Map<String, Object?>? uploadedSettings;
      final httpClient = _versionedClient((request) async {
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('daily-sync-v2-event-category-color-event.json')) {
            return _driveFiles([
              {
                'id': 'category-color-event-file',
                'name': 'daily-sync-v2-event-category-color-event.json',
              },
            ]);
          }
          if (query.contains('daily-sync-v2-settings.json')) {
            return _driveFiles([
              {'id': 'settings-file', 'name': 'daily-sync-v2-settings.json'},
            ]);
          }
        }
        if (request.method == 'PUT' &&
            request.url.path ==
                '/upload/drive/v2/files/category-color-event-file') {
          uploadOrder.add('event');
          uploadedEvent =
              (jsonDecode(request.body) as Map<String, Object?>)['event']
                  as Map<String, Object?>;
          return _jsonResponse({'id': 'category-color-event-file'});
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/category-color-event-file') {
          return _jsonResponse(
            _eventFileJson(
              id: 'category-color-event',
              title: '이전 색상 일정',
              startAt: '2026-07-30T10:00:00.000',
              endAt: '2026-07-30T11:00:00.000',
              updatedAt: '2025-07-29T11:00:00.000Z',
              sourceDeviceId: 'remote-device',
            ),
          );
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/settings-file') {
          return _jsonResponse({'settings': {}});
        }
        if (request.method == 'PUT' &&
            request.url.path == '/upload/drive/v2/files/settings-file') {
          uploadOrder.add('settings');
          uploadedSettings =
              (jsonDecode(request.body) as Map<String, Object?>)['settings']
                  as Map<String, Object?>;
          return _jsonResponse({'id': 'settings-file'});
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });

      final service = _service(
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      await service.syncPendingChangesNow();

      expect(uploadOrder, ['event', 'settings']);
      expect(uploadedEvent?['colorValue'], category.colorValue);
      final categories = uploadedSettings?['categories'] as List<Object?>;
      final uploadedCategory = categories
          .whereType<Map>()
          .map((item) => Map<String, Object?>.from(item))
          .singleWhere((item) => item['id'] == category.id);
      expect(uploadedCategory['colorValue'], category.colorValue);
      expect(settingsRepository.hasPendingSettingsSync, isFalse);
      expect(
        (await repository.findById('category-color-event'))?.syncStatus,
        'synced',
      );
    },
  );

  test('restore keeps a locally pending category color', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final settingsRepository = SettingsRepository(preferences: preferences);
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final localCategory = EventCategory.custom(
      label: '업무',
      colorValue: 0xffec4899,
    );
    await settingsRepository.save(
      AppSettings(categories: [EventCategory.basic, localCategory]),
    );

    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('daily-sync-v2-settings.json')) {
          return _driveFiles([
            {'id': 'old-settings', 'name': 'daily-sync-v2-settings.json'},
          ]);
        }
        if (query.contains('daily-sync-v2-event-')) {
          return _driveFiles([]);
        }
      }
      if (request.url.path == '/drive/v3/files/old-settings') {
        return _jsonResponse({
          'settings': {
            'categories': [
              EventCategory.basic.toJson(),
              localCategory.copyWith(colorValue: 0xff000000).toJson(),
            ],
          },
        });
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.checkForRemoteChangesNow();

    final savedCategory = settingsRepository.load().categories.singleWhere(
      (category) => category.id == localCategory.id,
    );
    expect(savedCategory.colorValue, localCategory.colorValue);
    expect(settingsRepository.hasPendingSettingsSync, isTrue);
    expect(service.settingsRevisionNotifier.value, 0);
  });

  test('start flushes locally pending v2 event files after restore', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final pending = _event(
      id: 'restart-pending',
      title: '6.30 전역',
      startAt: DateTime(2026, 6, 30),
      endAt: DateTime(2026, 7, 1),
      updatedAt: DateTime(2026, 6, 1, 8),
      syncStatus: 'pending',
    );
    await repository.save(pending);

    final uploadedEventBodies = <Map<String, Object?>>[];
    final httpClient = _versionedClient((request) async {
      if (request.url.path == '/drive/v3/changes/startPageToken') {
        return _jsonResponse({'startPageToken': 'startup-baseline'});
      }
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('daily-sync-v2-settings.json')) {
          return _driveFiles([]);
        }
        if (query.contains(
          "name = 'daily-sync-v2-event-restart-pending.json'",
        )) {
          return _driveFiles([
            {
              'id': 'restart-pending-file',
              'name': 'daily-sync-v2-event-restart-pending.json',
            },
          ]);
        }
        if (query.contains('daily-sync-v2-event-')) {
          return _driveFiles([]);
        }
      }
      if (request.method == 'PUT' &&
          request.url.path == '/upload/drive/v2/files/restart-pending-file') {
        uploadedEventBodies.add(
          jsonDecode(request.body) as Map<String, Object?>,
        );
        return _jsonResponse({'id': 'restart-pending-file'});
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/restart-pending-file') {
        return _jsonResponse(
          _eventFileJson(
            id: pending.id,
            title: '이전 일정',
            startAt: pending.startAt.toIso8601String(),
            endAt: pending.endAt.toIso8601String(),
            updatedAt: '2025-06-01T07:00:00.000Z',
            sourceDeviceId: 'remote-device',
          ),
        );
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    }, answersStartToken: true);

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.start();

    expect(uploadedEventBodies, hasLength(1));
    final event = uploadedEventBodies.single['event'] as Map<String, Object?>;
    expect(event['id'], 'restart-pending');
    expect(event['startDate'], '2026-06-30');
    expect(
      (await repository.findById('restart-pending'))!.syncStatus,
      'synced',
    );
  });

  test('pending change flush cancels the delayed event timer', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final changed = _event(
      id: 'queued-before-exit',
      title: '6.6 면회외출',
      startAt: DateTime(2026, 6, 6),
      endAt: DateTime(2026, 6, 7),
      updatedAt: DateTime(2026, 6, 1, 9),
      syncStatus: 'pending',
    );
    await repository.save(changed);

    final uploadedEventBodies = <Map<String, Object?>>[];
    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('daily-sync-v2-settings.json')) {
          fail('pending event flush must not touch the settings file');
        }
        if (query.contains(
          "name = 'daily-sync-v2-event-queued-before-exit.json'",
        )) {
          return _driveFiles([
            {
              'id': 'queued-before-exit-file',
              'name': 'daily-sync-v2-event-queued-before-exit.json',
            },
          ]);
        }
        if (query.contains('name contains')) {
          fail('pending event flush must not list every event file');
        }
      }
      if (request.method == 'PUT' &&
          request.url.path ==
              '/upload/drive/v2/files/queued-before-exit-file') {
        uploadedEventBodies.add(
          jsonDecode(request.body) as Map<String, Object?>,
        );
        return _jsonResponse({'id': 'queued-before-exit-file'});
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/queued-before-exit-file') {
        return _jsonResponse(
          _eventFileJson(
            id: changed.id,
            title: '이전 일정',
            startAt: changed.startAt.toIso8601String(),
            endAt: changed.endAt.toIso8601String(),
            updatedAt: '2025-06-01T08:00:00.000Z',
            sourceDeviceId: 'remote-device',
          ),
        );
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
      changeSyncDelay: const Duration(hours: 1),
    );
    addTearDown(service.dispose);

    await service.queueEventUpsert(changed);
    await service.syncPendingChangesNow();
    await Future<void>.delayed(Duration.zero);

    expect(uploadedEventBodies, hasLength(1));
    final event = uploadedEventBodies.single['event'] as Map<String, Object?>;
    expect(event['id'], 'queued-before-exit');
    expect(event['startDate'], '2026-06-06');
    expect(
      (await repository.findById('queued-before-exit'))!.syncStatus,
      'synced',
    );
  });

  test('full sync backs up before restore after the configured gap', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final localEvent = _event(
      id: 'local-event',
      title: 'local first',
      startAt: DateTime(2026, 6, 10),
      endAt: DateTime(2026, 6, 11),
      updatedAt: DateTime(2026, 6, 1, 9),
      syncStatus: 'pending',
    );
    await repository.save(localEvent);
    await repository.save(
      _event(
        id: 'already-synced',
        title: 'unchanged local event',
        startAt: DateTime(2026, 6, 8),
        endAt: DateTime(2026, 6, 9),
        updatedAt: DateTime(2026, 6, 1, 8),
      ),
    );

    final requests = <http.Request>[];
    final httpClient = _versionedClient((request) async {
      requests.add(request);
      if (request.url.path == '/drive/v3/changes/startPageToken') {
        return _jsonResponse({'startPageToken': 'baseline'});
      }
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('daily-sync-v2-settings.json')) {
          return _driveFiles([]);
        }
        if (query.contains('daily-sync-v2-event-')) {
          return _driveFiles([
            {
              'id': 'local-file',
              'name': 'daily-sync-v2-event-local-event.json',
            },
            {
              'id': 'remote-file',
              'name': 'daily-sync-v2-event-remote-event.json',
            },
          ]);
        }
      }
      if (request.method == 'POST' &&
          request.url.path == '/upload/drive/v3/files') {
        return _jsonResponse({'id': 'settings-file'});
      }
      if (request.method == 'PUT' &&
          request.url.path == '/upload/drive/v2/files/local-file') {
        return _jsonResponse({'id': 'local-file'});
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/local-file') {
        return _jsonResponse(
          _eventFileJson(
            id: 'local-event',
            title: 'local first',
            startAt: '2026-06-10T00:00:00.000',
            endAt: '2026-06-11T00:00:00.000',
            updatedAt: '2025-06-01T09:00:00.000Z',
          ),
        );
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/remote-file') {
        return _jsonResponse(
          _eventFileJson(
            id: 'remote-event',
            title: 'remote after',
            startAt: '2026-06-12T00:00:00.000',
            endAt: '2026-06-13T00:00:00.000',
          ),
        );
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    }, answersStartToken: true);

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.syncPendingChangesNow(restoreAfterBackup: true);

    final uploadIndex = requests.indexWhere(
      (request) =>
          request.method == 'PUT' &&
          request.url.path == '/upload/drive/v2/files/local-file',
    );
    final restoreDownloadIndex = requests.indexWhere(
      (request) =>
          request.method == 'GET' &&
          request.url.path == '/drive/v3/files/remote-file',
    );
    expect(uploadIndex, isNonNegative);
    expect(restoreDownloadIndex, isNonNegative);
    expect(uploadIndex, lessThan(restoreDownloadIndex));
    expect(await repository.findById('remote-event'), isNotNull);
    expect((await repository.findById('local-event'))!.syncStatus, 'synced');
    // #347: an event Drive has no file for is added even if marked synced.
    await service.syncPendingChangesNow();
    expect(
      requests
          .where((request) => request.method == 'POST')
          .any((request) => request.body.contains('already-synced')),
      isTrue,
    );
  });

  test('queued sync callers wait for their own request to finish', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final firstStarted = Completer<void>();
    final secondStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    final releaseSecond = Completer<void>();
    var settingsRequestCount = 0;
    var changeRequestCount = 0;
    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('daily-sync-v2-settings.json')) {
          settingsRequestCount += 1;
          if (settingsRequestCount == 1) {
            firstStarted.complete();
            await releaseFirst.future;
          }
          return _driveFiles([]);
        }
        if (query.contains('daily-sync-v2-event-')) {
          return _driveFiles([]);
        }
      }
      if (request.url.path == '/drive/v3/changes') {
        changeRequestCount += 1;
        secondStarted.complete();
        await releaseSecond.future;
        return _jsonResponse({'changes': [], 'newStartPageToken': 'next'});
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    final first = service.checkForRemoteChangesNow();
    await firstStarted.future;
    final second = service.checkForRemoteChangesNow();
    final third = service.checkForRemoteChangesNow();
    var secondCompleted = false;
    var thirdCompleted = false;
    unawaited(second.then((_) => secondCompleted = true));
    unawaited(third.then((_) => thirdCompleted = true));

    releaseFirst.complete();
    await first;
    await secondStarted.future;
    expect(secondCompleted, isFalse);
    expect(thirdCompleted, isFalse);

    releaseSecond.complete();
    await second;
    await third;
    expect(secondCompleted, isTrue);
    expect(thirdCompleted, isTrue);
    expect(settingsRequestCount, 1);
    expect(changeRequestCount, 1);
  });

  test(
    'unchanged restored event skips database and notification work',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      final unchanged = _event(
        id: 'unchanged-remote',
        title: '같은 일정',
        startAt: DateTime.utc(2026, 6, 20),
        endAt: DateTime.utc(2026, 6, 21),
        updatedAt: DateTime.utc(2026, 5, 29),
      );
      await repository.save(unchanged);
      final beforeRestore = await repository.findById(unchanged.id);

      final httpClient = _versionedClient((request) async {
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('daily-sync-v2-settings.json')) {
            return _driveFiles([]);
          }
          if (query.contains('daily-sync-v2-event-')) {
            return _driveFiles([
              {
                'id': 'unchanged-remote-file',
                'name': 'daily-sync-v2-event-unchanged-remote.json',
              },
            ]);
          }
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/unchanged-remote-file') {
          return _jsonResponse(
            _eventFileJson(
              id: unchanged.id,
              title: unchanged.title,
              startAt: unchanged.startAt.toIso8601String(),
              endAt: unchanged.endAt.toIso8601String(),
              updatedAt: unchanged.updatedAt.toIso8601String(),
            ),
          );
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });

      final service = _service(
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      await service.checkForRemoteChangesNow();

      expect(notificationService.scheduled, isEmpty);
      expect(
        identical(await repository.findById(unchanged.id), beforeRestore),
        isTrue,
      );
    },
  );

  test('startListeningOnly does not run an initial restore', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final requests = <http.Request>[];
    final httpClient = _versionedClient((request) async {
      requests.add(request);
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.startListeningOnly();

    expect(requests, isEmpty);
  });

  test(
    'sync asks for Google Drive connection when auth headers are missing',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      final requests = <http.Request>[];
      final httpClient = _versionedClient((request) async {
        requests.add(request);
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });

      final service = _service(
        authService: _MissingHeaderGoogleDriveAuthService(),
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      await expectLater(
        service.syncPendingChangesNow(restoreAfterBackup: true),
        throwsA(
          isA<GoogleDriveAuthException>().having(
            (error) => error.message,
            'message',
            'Google Drive 연결이 필요합니다.',
          ),
        ),
      );

      expect(service.statusNotifier.value.message, '동기화 실패');
      expect(service.statusNotifier.value.error, 'Google Drive 연결이 필요합니다.');
      expect(requests, isEmpty);
    },
  );

  test(
    'restore settings updates category colors and notifies listeners',
    () async {
      SharedPreferences.setMockInitialValues({
        'appTextSize': AppTextSize.large.name,
        'appStartView': AppStartView.quickView.name,
        'weekDayLayoutMode': WeekDayLayoutMode.schedule.name,
        'categories': jsonEncode([
          {
            'id': 'basic',
            'label': '기본',
            'colorValue': EventCategory.basic.colorValue,
            'locked': false,
          },
          {
            'id': 'custom-work',
            'label': '업무',
            'colorValue': 0xff2563eb,
            'locked': false,
          },
          {
            'id': 'holiday',
            'label': '공휴일',
            'colorValue': EventCategory.holiday.colorValue,
            'locked': true,
          },
        ]),
      });
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      final requests = <http.Request>[];
      final httpClient = _versionedClient((request) async {
        requests.add(request);
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('daily-sync-v2-settings.json')) {
            return _driveFiles([
              {'id': 'settings-file', 'name': 'daily-sync-v2-settings.json'},
            ]);
          }
          if (query.contains('daily-sync-v2-event-')) {
            return _driveFiles([]);
          }
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/settings-file') {
          return _jsonResponse({
            'schemaVersion': 2,
            'type': 'settings',
            'settings': {
              'defaultReminderMinutesList': [0, 10, 60],
              'dDayReminderOffsets': <int>[],
              'categories': [
                {
                  'id': 'basic',
                  'label': '기본',
                  'colorValue': EventCategory.basic.colorValue,
                  'locked': false,
                },
                {
                  'id': 'custom-work',
                  'label': '업무',
                  'colorValue': 0xff10b981,
                  'locked': false,
                },
                {
                  'id': 'holiday',
                  'label': '공휴일',
                  'colorValue': 0xffa855f7,
                  'locked': true,
                },
              ],
              'calendarHolidayBackgroundEnabled': false,
              'calendarShowOvernightEventsOnFollowingDays': false,
              'calendarEventTitleAlignment':
                  CalendarEventTitleAlignment.center.name,
              'calendarEventSortPriority':
                  CalendarEventSortPriority.category.name,
            },
          });
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });

      final service = _service(
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      expect(service.settingsRevisionNotifier.value, 0);
      await service.checkForRemoteChangesNow();

      final restored = SettingsRepository(preferences: preferences).load();
      final work = restored.categories.singleWhere(
        (category) => category.id == 'custom-work',
      );
      final holiday = restored.categories.singleWhere(
        (category) => category.id == EventCategory.holiday.id,
      );
      expect(work.colorValue, 0xff10b981);
      expect(holiday.colorValue, 0xffa855f7);
      expect(holiday.locked, isTrue);
      expect(restored.calendarHolidayBackgroundEnabled, isFalse);
      expect(
        restored.calendarEventTitleAlignment,
        CalendarEventTitleAlignment.center,
      );
      expect(
        restored.calendarEventSortPriority,
        CalendarEventSortPriority.category,
      );
      expect(restored.defaultReminderMinutesList, [0, 10, 60]);
      // Switching every D-day reminder off is a choice, not a missing field.
      expect(restored.dDayReminderOffsets, isEmpty);
      expect(restored.appTextSize, AppTextSize.large);
      expect(restored.appStartView, AppStartView.quickView);
      expect(restored.weekDayLayoutMode, WeekDayLayoutMode.schedule);
      expect(service.settingsRevisionNotifier.value, 1);
    },
  );

  test('restore settings applies an explicitly synced app text size', () async {
    SharedPreferences.setMockInitialValues({
      'appTextSize': AppTextSize.large.name,
      'appStartView': AppStartView.quickView.name,
      'weekDayLayoutMode': WeekDayLayoutMode.list.name,
      'calendarHolidayBackgroundEnabled': false,
      'calendarEventTitleAlignment': CalendarEventTitleAlignment.center.name,
      'calendarEventSortPriority': CalendarEventSortPriority.category.name,
    });
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('daily-sync-v2-settings.json')) {
          return _driveFiles([
            {'id': 'settings-file', 'name': 'daily-sync-v2-settings.json'},
          ]);
        }
        if (query.contains('daily-sync-v2-event-')) {
          return _driveFiles([]);
        }
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/settings-file') {
        return _jsonResponse({
          'schemaVersion': 2,
          'type': 'settings',
          'settings': {
            'appTextSize': AppTextSize.basic.name,
            'appStartView': AppStartView.calendar.name,
            'weekDayLayoutMode': WeekDayLayoutMode.schedule.name,
          },
        });
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.checkForRemoteChangesNow();

    final restored = SettingsRepository(preferences: preferences).load();
    expect(restored.appTextSize, AppTextSize.basic);
    expect(restored.appStartView, AppStartView.calendar);
    expect(restored.weekDayLayoutMode, WeekDayLayoutMode.schedule);
    expect(restored.calendarHolidayBackgroundEnabled, isFalse);
    expect(
      restored.calendarEventTitleAlignment,
      CalendarEventTitleAlignment.center,
    );
    expect(
      restored.calendarEventSortPriority,
      CalendarEventSortPriority.category,
    );
  });

  test(
    'completed upload does not overwrite a newer local event edit',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      final uploaded = _event(
        id: 'editing-event',
        title: '회의',
        startAt: DateTime(2026, 7, 17, 10),
        endAt: DateTime(2026, 7, 17, 11),
        updatedAt: DateTime(2026, 7, 17, 9),
        syncStatus: 'pending',
      );
      await repository.save(uploaded);

      final newer = uploaded.copyWith(
        memo: '최신 메모',
        url: 'https://example.com/latest',
        weather: '맑음',
        updatedAt: DateTime(2026, 7, 17, 9, 1),
        syncStatus: 'pending',
      );
      final httpClient = _versionedClient((request) async {
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          return _driveFiles([
            {
              'id': 'editing-event-file',
              'name': 'daily-sync-v2-event-editing-event.json',
            },
          ]);
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/editing-event-file') {
          return _jsonResponse(
            _eventFileJson(
              id: uploaded.id,
              title: '이전 회의',
              startAt: uploaded.startAt.toIso8601String(),
              endAt: uploaded.endAt.toIso8601String(),
              updatedAt: '2025-07-17T08:59:00.000Z',
              sourceDeviceId: 'remote-device',
            ),
          );
        }
        if (request.method == 'PUT' &&
            request.url.path == '/upload/drive/v2/files/editing-event-file') {
          await repository.save(newer);
          return _jsonResponse({'id': 'editing-event-file'});
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });

      final service = _service(
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      await service.backupNow(eventIds: {'editing-event'});

      final saved = await repository.findById('editing-event');
      expect(saved?.memo, '최신 메모');
      expect(saved?.url, 'https://example.com/latest');
      expect(saved?.weather, '맑음');
      expect(saved?.syncStatus, 'pending');
    },
  );

  test(
    'restore snapshot does not overwrite a newer local category color',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      final original = _event(
        id: 'category-race',
        title: '분류 색상 변경 일정',
        startAt: DateTime(2026, 7, 29, 10),
        endAt: DateTime(2026, 7, 29, 11),
        updatedAt: DateTime(2026, 7, 29, 9),
      );
      await repository.save(original);

      final latestCategory = EventCategory.custom(
        label: '업무',
        colorValue: 0xff10b981,
      );
      final latest = original.copyWith(
        category: latestCategory,
        colorValue: latestCategory.colorValue,
        updatedAt: DateTime(2026, 7, 29, 9, 2),
        syncStatus: 'pending',
      );
      repository.beforeAtomicRestore = () async {
        repository.beforeAtomicRestore = null;
        await repository.save(latest);
      };

      final httpClient = _versionedClient((request) async {
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('daily-sync-v2-settings.json')) {
            return _driveFiles([]);
          }
          if (query.contains('daily-sync-v2-event-')) {
            return _driveFiles([
              {
                'id': 'category-race-file',
                'name': 'daily-sync-v2-event-category-race.json',
              },
            ]);
          }
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/category-race-file') {
          return _jsonResponse(
            _eventFileJson(
              id: original.id,
              title: original.title,
              startAt: original.startAt.toIso8601String(),
              endAt: original.endAt.toIso8601String(),
              updatedAt: DateTime(2026, 7, 29, 9, 1).toIso8601String(),
            ),
          );
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });

      final service = _service(
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
        changeSyncDelay: const Duration(hours: 1),
      );
      addTearDown(service.dispose);

      await service.checkForRemoteChangesNow();

      final saved = await repository.findById(original.id);
      expect(saved?.category.id, latestCategory.id);
      expect(saved?.colorValue, latestCategory.colorValue);
      expect(saved?.syncStatus, 'pending');
      expect(notificationService.scheduled, isEmpty);
    },
  );

  test('change detection restores only another device event', () async {
    SharedPreferences.setMockInitialValues({
      'deviceId': 'local-device',
      'driveChangeAccount': 'tester@example.com',
      'driveChangePageToken': 'token-1',
      'driveDocumentsBootstrapped': ['tester@example.com'],
    });
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final requests = <http.Request>[];
    final httpClient = _versionedClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        return _driveFiles([
          {
            'id': 'external-event-file',
            'name': 'daily-sync-v2-event-external-event.json',
          },
        ]);
      }
      if (request.method == 'GET' && request.url.path == '/drive/v3/changes') {
        expect(request.url.queryParameters['pageToken'], 'token-1');
        expect(request.url.queryParameters['spaces'], 'appDataFolder');
        return _jsonResponse({
          'newStartPageToken': 'token-2',
          'changes': [
            {
              'fileId': 'external-event-file',
              'removed': false,
              'file': {
                'id': 'external-event-file',
                'name': 'daily-sync-v2-event-external-event.json',
              },
            },
          ],
        });
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/external-event-file') {
        return _jsonResponse(
          _eventFileJson(
            id: 'external-event',
            title: '다른 기기 일정',
            startAt: '2026-07-30T00:00:00.000Z',
            endAt: '2026-07-31T00:00:00.000Z',
            sourceDeviceId: 'remote-device',
          ),
        );
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.checkForRemoteChangesNow();

    expect((await repository.findById('external-event'))?.title, '다른 기기 일정');
    expect(notificationService.scheduled, hasLength(1));
    expect(
      SettingsRepository(
        preferences: preferences,
      ).driveChangePageToken('tester@example.com'),
      'token-2',
    );
    expect(
      requests.any(
        (request) => request.url.path == '/drive/v3/changes/startPageToken',
      ),
      isFalse,
    );
  });

  group('unreadable Drive event file (#845)', () {
    // One readable file and one whose body cannot be parsed.
    MockClient client(String corruptBody, {bool networkError = false}) {
      return _versionedClient((request) async {
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('daily-sync-v2-settings.json')) {
            return _driveFiles([]);
          }
          return _driveFiles([
            {'id': 'good-file', 'name': 'daily-sync-v2-event-good.json'},
            {'id': 'bad-file', 'name': 'daily-sync-v2-event-bad.json'},
          ]);
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/changes/startPageToken') {
          return _jsonResponse({'startPageToken': 'token-1'});
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/changes') {
          return _jsonResponse({
            'newStartPageToken': 'token-2',
            'changes': [
              for (final name in ['good', 'bad'])
                {
                  'fileId': '$name-file',
                  'removed': false,
                  'file': {
                    'id': '$name-file',
                    'name': 'daily-sync-v2-event-$name.json',
                  },
                },
            ],
          });
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/good-file') {
          return _jsonResponse(
            _eventFileJson(
              id: 'good',
              title: '다른 기기 수정',
              startAt: '2026-07-30T00:00:00.000Z',
              endAt: '2026-07-31T00:00:00.000Z',
              updatedAt: '2026-06-02T00:00:00.000Z',
              sourceDeviceId: 'remote-device',
            ),
          );
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/bad-file') {
          if (networkError) return http.Response('unavailable', 503);
          return http.Response(corruptBody, 200);
        }
        if (request.url.path.startsWith('/upload/drive/v3/files')) {
          fail('an unreadable file must not be overwritten');
        }
        return http.Response('unexpected ${request.method}', 500);
      }, answersStartToken: true);
    }

    Future<(GoogleDriveSyncService, _MemoryEventRepository, SharedPreferences)>
    setUpService(MockClient httpClient, {required bool savedToken}) async {
      SharedPreferences.setMockInitialValues({
        'deviceId': 'local-device',
        if (savedToken) 'driveChangeAccount': 'tester@example.com',
        if (savedToken) 'driveChangePageToken': 'token-1',
      });
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      // The local copy of the event whose Drive file is unreadable.
      await repository.save(
        _event(
          id: 'bad',
          title: '로컬 원본',
          startAt: DateTime(2026, 7, 1),
          endAt: DateTime(2026, 7, 2),
          updatedAt: DateTime.utc(2026, 6, 1),
        ),
      );
      final service = _service(
        repository: repository,
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);
      return (service, repository, preferences);
    }

    for (final corruptBody in ['{"event": "text"', '{"event": "text"}', '[]']) {
      test('restore skips it and keeps the others: $corruptBody', () async {
        final (service, repository, _) = await setUpService(
          client(corruptBody),
          savedToken: false,
        );

        await service.checkForRemoteChangesNow();

        expect((await repository.findById('good'))?.title, '다른 기기 수정');
        final local = await repository.findById('bad');
        expect(local?.title, '로컬 원본');
        expect(local?.syncStatus, 'synced');
        expect(service.statusNotifier.value.message, contains('1개는 건너뛰었어요'));
        expect(service.statusNotifier.value.error, isNull);
      });
    }

    test('change detection skips it and advances the cursor', () async {
      final (service, repository, preferences) = await setUpService(
        client('{"compacted": true, "deletion": 3}'),
        savedToken: true,
      );

      await service.checkForRemoteChangesNow();

      expect((await repository.findById('good'))?.title, '다른 기기 수정');
      expect((await repository.findById('bad'))?.title, '로컬 원본');
      expect(service.statusNotifier.value.message, contains('1개는 건너뛰었어요'));
      expect(
        SettingsRepository(
          preferences: preferences,
        ).driveChangePageToken('tester@example.com'),
        'token-2',
      );
    });

    test('a network error on one file still fails the whole run', () async {
      final (service, _, preferences) = await setUpService(
        client('', networkError: true),
        savedToken: true,
      );

      await expectLater(
        service.checkForRemoteChangesNow(),
        throwsA(isA<GoogleDriveSyncException>()),
      );
      expect(
        SettingsRepository(
          preferences: preferences,
        ).driveChangePageToken('tester@example.com'),
        'token-1',
      );
    });
  });

  test('change detection ignores the current device upload', () async {
    SharedPreferences.setMockInitialValues({
      'deviceId': 'local-device',
      'driveChangeAccount': 'tester@example.com',
      'driveChangePageToken': 'token-1',
      'driveDocumentsBootstrapped': ['tester@example.com'],
    });
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final local = _event(
      id: 'own-event',
      title: '현재 기기 최신 일정',
      startAt: DateTime(2026, 7, 30),
      endAt: DateTime(2026, 7, 31),
      updatedAt: DateTime(2026, 7, 29, 15),
    );
    await repository.save(local);
    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        return _driveFiles([
          {
            'id': 'own-event-file',
            'name': 'daily-sync-v2-event-own-event.json',
          },
        ]);
      }
      if (request.method == 'GET' && request.url.path == '/drive/v3/changes') {
        return _jsonResponse({
          'newStartPageToken': 'token-2',
          'changes': [
            {
              'fileId': 'own-event-file',
              'removed': false,
              'file': {
                'id': 'own-event-file',
                'name': 'daily-sync-v2-event-own-event.json',
              },
            },
          ],
        });
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/own-event-file') {
        return _jsonResponse(
          _eventFileJson(
            id: 'own-event',
            title: '원격에 기록된 동일 기기 파일',
            startAt: '2026-07-30T00:00:00.000Z',
            endAt: '2026-07-31T00:00:00.000Z',
            sourceDeviceId: 'local-device',
          ),
        );
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.checkForRemoteChangesNow();

    expect((await repository.findById('own-event'))?.title, local.title);
    expect(notificationService.scheduled, isEmpty);
    expect(service.statusNotifier.value.message, '최신 상태');
  });

  test(
    'initial change detection restores once and stores a baseline',
    () async {
      SharedPreferences.setMockInitialValues({'deviceId': 'local-device'});
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      var startTokenRequests = 0;
      final httpClient = _versionedClient((request) async {
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/changes/startPageToken') {
          startTokenRequests += 1;
          return _jsonResponse({'startPageToken': 'baseline-token'});
        }
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('daily-sync-v2-settings.json')) {
            return _driveFiles([]);
          }
          if (query.contains('daily-sync-v2-event-')) {
            return _driveFiles([]);
          }
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      }, answersStartToken: true);

      final service = _service(
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      await service.checkForRemoteChangesNow();

      expect(startTokenRequests, 1);
      expect(
        SettingsRepository(
          preferences: preferences,
        ).driveChangePageToken('tester@example.com'),
        'baseline-token',
      );
    },
  );

  test(
    'resume restores external settings without uploading unchanged settings',
    () async {
      SharedPreferences.setMockInitialValues({
        'deviceId': 'local-device',
        'driveChangeAccount': 'tester@example.com',
        'driveChangePageToken': 'token-1',
      });
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      final requests = <http.Request>[];
      final httpClient = _versionedClient((request) async {
        requests.add(request);
        if (request.url.path == '/drive/v3/files') {
          return _driveFiles([
            {'id': 'settings-file', 'name': 'daily-sync-v2-settings.json'},
          ]);
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/changes') {
          return _jsonResponse({
            'newStartPageToken': 'token-2',
            'changes': [
              {
                'fileId': 'settings-file',
                'removed': false,
                'file': {
                  'id': 'settings-file',
                  'name': 'daily-sync-v2-settings.json',
                },
              },
            ],
          });
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/files/settings-file') {
          return _jsonResponse({
            'schemaVersion': 2,
            'type': 'settings',
            'sourceDeviceId': 'remote-device',
            'settings': {'appTextSize': AppTextSize.large.name},
          });
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });

      final service = _service(
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
      );
      addTearDown(service.dispose);

      await service.syncPendingChangesNow(restoreAfterBackup: true);

      expect(
        SettingsRepository(preferences: preferences).load().appTextSize,
        AppTextSize.large,
      );
      expect(
        requests.any(
          (request) => request.method == 'POST' || request.method == 'PUT',
        ),
        isFalse,
      );
    },
  );

  test('resume backs up before restoring external changes', () async {
    SharedPreferences.setMockInitialValues({
      'deviceId': 'local-device',
      'driveChangeAccount': 'tester@example.com',
      'driveChangePageToken': 'token-1',
    });
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final pending = _event(
      id: 'local-pending',
      title: '로컬 변경',
      startAt: DateTime(2026, 7, 30),
      endAt: DateTime(2026, 7, 31),
      updatedAt: DateTime(2026, 7, 29, 17),
      syncStatus: 'pending',
    );
    await repository.save(pending);
    final requestOrder = <String>[];
    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        return _driveFiles(
          request.url.queryParameters['q']!.contains('external-event')
              ? [
                  {
                    'id': 'external-event-file',
                    'name': 'daily-sync-v2-event-external-event.json',
                  },
                ]
              : [],
        );
      }
      if (request.method == 'POST' &&
          request.url.path == '/upload/drive/v3/files') {
        requestOrder.add('backup');
        return _jsonResponse({'id': 'local-pending-file'});
      }
      if (request.method == 'GET' && request.url.path == '/drive/v3/changes') {
        requestOrder.add('detect');
        return _jsonResponse({
          'newStartPageToken': 'token-2',
          'changes': [
            {
              'fileId': 'external-event-file',
              'removed': false,
              'file': {
                'id': 'external-event-file',
                'name': 'daily-sync-v2-event-external-event.json',
              },
            },
          ],
        });
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/external-event-file') {
        return _jsonResponse(
          _eventFileJson(
            id: 'external-event',
            title: '다른 기기 변경',
            startAt: '2026-07-31T00:00:00.000Z',
            endAt: '2026-08-01T00:00:00.000Z',
            sourceDeviceId: 'remote-device',
          ),
        );
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await service.syncPendingChangesNow(restoreAfterBackup: true);

    expect(requestOrder, ['backup', 'detect']);
    expect((await repository.findById(pending.id))?.syncStatus, 'synced');
    expect((await repository.findById('external-event'))?.title, '다른 기기 변경');
  });

  test('backup keeps a pending local event when remote is newer', () async {
    SharedPreferences.setMockInitialValues({'deviceId': 'local-device'});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final local = _event(
      id: 'conflict-event',
      title: '오래된 로컬 수정',
      startAt: DateTime(2026, 7, 30),
      endAt: DateTime(2026, 7, 31),
      updatedAt: DateTime(2026, 7, 29, 17),
      syncStatus: 'pending',
    );
    await repository.save(local);
    var uploadCount = 0;
    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        return _driveFiles([
          {
            'id': 'conflict-event-file',
            'name': 'daily-sync-v2-event-conflict-event.json',
          },
        ]);
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/conflict-event-file') {
        return _jsonResponse(
          _eventFileJson(
            id: local.id,
            title: '더 최신인 다른 기기 수정',
            startAt: local.startAt.toIso8601String(),
            endAt: local.endAt.toIso8601String(),
            updatedAt: '2027-07-29T17:00:00.000Z',
            sourceDeviceId: 'remote-device',
          ),
        );
      }
      if (request.method == 'PUT') {
        uploadCount += 1;
        return _jsonResponse({'id': 'conflict-event-file'});
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await expectLater(
      service.backupNow(eventIds: {local.id}),
      throwsA(isA<GoogleDriveSyncException>()),
    );

    expect(uploadCount, 0);
    expect((await repository.findById(local.id))?.title, '오래된 로컬 수정');
    expect((await repository.findById(local.id))?.syncStatus, 'pending');
    expect(service.statusNotifier.value.lastSyncedAt, isNull);
    expect(service.statusNotifier.value.message, '동기화 실패');
  });

  test('backup never applies a newer remote tombstone to local data', () async {
    SharedPreferences.setMockInitialValues({'deviceId': 'local-device'});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final local = _event(
      id: 'protected-event',
      title: '보존할 일정',
      startAt: DateTime(2026, 7, 30),
      endAt: DateTime(2026, 7, 31),
      updatedAt: DateTime(2026, 7, 29, 17),
      syncStatus: 'pending',
    );
    await repository.save(local);

    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        return _driveFiles([
          {
            'id': 'protected-event-file',
            'name': 'daily-sync-v2-event-protected-event.json',
          },
        ]);
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/protected-event-file') {
        return _jsonResponse(
          _eventFileJson(
            id: local.id,
            title: local.title,
            startAt: local.startAt.toIso8601String(),
            endAt: local.endAt.toIso8601String(),
            updatedAt: local.updatedAt.toIso8601String(),
            deletedAt: DateTime(2026, 7, 29, 18).toIso8601String(),
            sourceDeviceId: 'remote-device',
          ),
        );
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
    );
    addTearDown(service.dispose);

    await expectLater(
      service.backupNow(eventIds: {local.id}),
      throwsA(isA<GoogleDriveSyncException>()),
    );

    final saved = await repository.findById(local.id);
    expect(saved?.deletedAt, isNull);
    expect(saved?.syncStatus, 'pending');
    expect(notificationService.cancelled, isEmpty);
    expect(service.statusNotifier.value.lastSyncedAt, isNull);
    expect(service.statusNotifier.value.message, '동기화 실패');
  });

  test('failed automatic backup keeps pending data and retries', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final pending = _event(
      id: 'retry-event',
      title: '재시도 일정',
      startAt: DateTime(2026, 7, 30),
      endAt: DateTime(2026, 7, 31),
      updatedAt: DateTime(2026, 7, 29, 16),
      syncStatus: 'pending',
    );
    await repository.save(pending);
    var uploadAttempts = 0;
    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        return _driveFiles([
          {
            'id': 'retry-event-file',
            'name': 'daily-sync-v2-event-retry-event.json',
          },
        ]);
      }
      if (request.method == 'PUT' &&
          request.url.path == '/upload/drive/v2/files/retry-event-file') {
        uploadAttempts += 1;
        if (uploadAttempts == 1) {
          return http.Response('temporary server error', 503);
        }
        return _jsonResponse({'id': 'retry-event-file'});
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/retry-event-file') {
        return _jsonResponse(
          _eventFileJson(
            id: pending.id,
            title: '이전 일정',
            startAt: pending.startAt.toIso8601String(),
            endAt: pending.endAt.toIso8601String(),
            updatedAt: '2025-07-29T15:00:00.000Z',
            sourceDeviceId: 'remote-device',
          ),
        );
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
      automaticRetryDelays: const [Duration(milliseconds: 1)],
    );
    addTearDown(service.dispose);
    final reported = <Object>[];
    service.onSyncFailure = (error, _) => reported.add(error);

    await expectLater(
      service.syncPendingChangesNow(),
      throwsA(isA<GoogleDriveSyncException>()),
    );
    // Failures of every sync run reach the error report hook.
    expect(reported, [isA<GoogleDriveSyncException>()]);
    expect((await repository.findById(pending.id))?.syncStatus, 'pending');

    for (var attempt = 0; attempt < 20 && uploadAttempts < 2; attempt += 1) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(uploadAttempts, 2);
    expect((await repository.findById(pending.id))?.syncStatus, 'synced');
  });

  test(
    'successful change detection does not cancel a pending backup retry',
    () async {
      SharedPreferences.setMockInitialValues({
        'deviceId': 'local-device',
        'driveChangeAccount': 'tester@example.com',
        'driveChangePageToken': 'token-1',
      });
      final preferences = await SharedPreferences.getInstance();
      final repository = _MemoryEventRepository();
      final notificationService = _FakeNotificationService();
      final pending = _event(
        id: 'independent-retry',
        title: '독립 재시도',
        startAt: DateTime(2026, 7, 30),
        endAt: DateTime(2026, 7, 31),
        updatedAt: DateTime(2026, 7, 29, 18),
        syncStatus: 'pending',
      );
      await repository.save(pending);
      var uploadAttempts = 0;
      final httpClient = _versionedClient((request) async {
        if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
          return _driveFiles([]);
        }
        if (request.method == 'POST' &&
            request.url.path == '/upload/drive/v3/files') {
          uploadAttempts += 1;
          if (uploadAttempts == 1) {
            return http.Response('temporary server error', 503);
          }
          return _jsonResponse({'id': 'independent-retry-file'});
        }
        if (request.method == 'GET' &&
            request.url.path == '/drive/v3/changes') {
          return _jsonResponse({
            'newStartPageToken': 'token-2',
            'changes': <Object?>[],
          });
        }
        return http.Response(
          'unexpected ${request.method} ${request.url}',
          500,
        );
      });

      final service = _service(
        repository: repository,
        notificationService: notificationService,
        preferences: preferences,
        httpClient: httpClient,
        automaticRetryDelays: const [Duration(milliseconds: 20)],
      );
      addTearDown(service.dispose);

      await expectLater(
        service.syncPendingChangesNow(),
        throwsA(isA<GoogleDriveSyncException>()),
      );
      await service.checkForRemoteChangesNow();
      // The status is saved after the upload, so wait for both. A stalled
      // machine only makes this take longer; it ends as soon as both are true.
      Future<String?> status() async =>
          (await repository.findById(pending.id))?.syncStatus;
      final waited = Stopwatch()..start();
      while ((uploadAttempts < 2 || await status() != 'synced') &&
          waited.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      expect(uploadAttempts, 2);
      expect(await status(), 'synced');
    },
  );

  test('partial batch failure retries only the remaining event', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final first = _event(
      id: 'partial-success',
      title: '먼저 완료',
      startAt: DateTime(2026, 7, 30),
      endAt: DateTime(2026, 7, 31),
      updatedAt: DateTime(2026, 7, 29, 16),
      syncStatus: 'pending',
    );
    final second = _event(
      id: 'partial-retry',
      title: '재시도 필요',
      startAt: DateTime(2026, 7, 31),
      endAt: DateTime(2026, 8, 1),
      updatedAt: DateTime(2026, 7, 29, 16),
      syncStatus: 'pending',
    );
    await repository.save(first);
    await repository.save(second);
    var firstUploads = 0;
    var secondUploads = 0;
    final httpClient = _versionedClient((request) async {
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final query = request.url.queryParameters['q'] ?? '';
        return _driveFiles([
          if (query.contains('partial-success'))
            {
              'id': 'partial-success-file',
              'name': 'daily-sync-v2-event-partial-success.json',
            },
          if (query.contains('partial-retry'))
            {
              'id': 'partial-retry-file',
              'name': 'daily-sync-v2-event-partial-retry.json',
            },
        ]);
      }
      if (request.method == 'PUT' &&
          request.url.path == '/upload/drive/v2/files/partial-success-file') {
        firstUploads += 1;
        return _jsonResponse({'id': 'partial-success-file'});
      }
      if (request.method == 'PUT' &&
          request.url.path == '/upload/drive/v2/files/partial-retry-file') {
        secondUploads += 1;
        if (secondUploads == 1) {
          return http.Response('temporary server error', 503);
        }
        return _jsonResponse({'id': 'partial-retry-file'});
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/partial-success-file') {
        return _jsonResponse(
          _eventFileJson(
            id: first.id,
            title: '이전 일정',
            startAt: first.startAt.toIso8601String(),
            endAt: first.endAt.toIso8601String(),
            updatedAt: '2025-07-29T15:00:00.000Z',
            sourceDeviceId: 'remote-device',
          ),
        );
      }
      if (request.method == 'GET' &&
          request.url.path == '/drive/v3/files/partial-retry-file') {
        return _jsonResponse(
          _eventFileJson(
            id: second.id,
            title: '이전 일정',
            startAt: second.startAt.toIso8601String(),
            endAt: second.endAt.toIso8601String(),
            updatedAt: '2025-07-29T15:00:00.000Z',
            sourceDeviceId: 'remote-device',
          ),
        );
      }
      return http.Response('unexpected ${request.method} ${request.url}', 500);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
      automaticRetryDelays: const [Duration(milliseconds: 1)],
    );
    addTearDown(service.dispose);

    await expectLater(
      service.syncPendingChangesNow(),
      throwsA(isA<GoogleDriveSyncException>()),
    );
    for (var attempt = 0; attempt < 20 && secondUploads < 2; attempt += 1) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    expect(firstUploads, 1);
    expect(secondUploads, 2);
    expect((await repository.findById(first.id))?.syncStatus, 'synced');
    expect((await repository.findById(second.id))?.syncStatus, 'synced');
  });

  test(
    'concurrent backup matches sequential results, caps requests and never overlaps one event',
    () async {
      const count = 12;
      Future<
        ({
          Duration elapsed,
          int peak,
          Set<String> uploaded,
          List<String?> statuses,
        })
      >
      runBackup(int concurrency) async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final repository = _MemoryEventRepository();
        for (var i = 0; i < count; i++) {
          await repository.save(
            _event(
              id: 'bulk-$i',
              title: '로컬 $i',
              startAt: DateTime(2026, 8, 1 + i),
              endAt: DateTime(2026, 8, 2 + i),
              updatedAt: DateTime(2026, 7, 29, 16),
              syncStatus: 'pending',
            ),
          );
        }
        var active = 0;
        var peak = 0;
        final activeById = <String, int>{};
        final uploaded = <String>{};
        final client = _versionedClient((request) async {
          final match = RegExp(r'bulk-\d+').firstMatch(request.url.path);
          final eventId = match?.group(0);
          active++;
          if (active > peak) peak = active;
          if (eventId != null) {
            activeById[eventId] = (activeById[eventId] ?? 0) + 1;
            expect(activeById[eventId], 1, reason: 'overlap on $eventId');
          }
          try {
            // Fake network round trip.
            await Future<void>.delayed(const Duration(milliseconds: 20));
            if (request.method == 'GET' &&
                request.url.path == '/drive/v3/files') {
              final query = request.url.queryParameters['q'] ?? '';
              return _driveFiles([
                for (var i = 0; i < count; i++)
                  if (query.contains("'daily-sync-v2-event-bulk-$i.json'"))
                    {
                      'id': 'bulk-$i-file',
                      'name': 'daily-sync-v2-event-bulk-$i.json',
                    },
              ]);
            }
            if (eventId != null && request.method == 'GET') {
              return _jsonResponse(
                _eventFileJson(
                  id: eventId,
                  title: '이전',
                  startAt: '2026-08-01T00:00:00.000',
                  endAt: '2026-08-02T00:00:00.000',
                  updatedAt: '2025-07-29T15:00:00.000Z',
                  sourceDeviceId: 'remote-device',
                ),
              );
            }
            if (eventId != null && request.method == 'PUT') {
              uploaded.add(eventId);
              return _jsonResponse({'id': '$eventId-file'});
            }
            return http.Response('unexpected ${request.url}', 500);
          } finally {
            active--;
            if (eventId != null) activeById[eventId] = activeById[eventId]! - 1;
          }
        });
        final service = _service(
          repository: repository,
          notificationService: _FakeNotificationService(),
          preferences: preferences,
          httpClient: client,
          driveConcurrency: concurrency,
        );
        addTearDown(service.dispose);
        final clock = Stopwatch()..start();
        await service.syncPendingChangesNow();
        clock.stop();
        return (
          elapsed: clock.elapsed,
          peak: peak,
          uploaded: uploaded,
          statuses: [
            for (var i = 0; i < count; i++)
              (await repository.findById('bulk-$i'))?.syncStatus,
          ],
        );
      }

      final sequential = await runBackup(1);
      final concurrent = await runBackup(6);
      // ignore: avoid_print
      print(
        'backup of $count events with 20ms fake latency: '
        'sequential ${sequential.elapsed.inMilliseconds}ms, '
        'concurrent(6) ${concurrent.elapsed.inMilliseconds}ms',
      );
      expect(sequential.peak, 1);
      expect(concurrent.peak, 6);
      expect(concurrent.uploaded, sequential.uploaded);
      expect(concurrent.uploaded.length, count);
      expect(concurrent.statuses, sequential.statuses);
      expect(concurrent.statuses, everyElement('synced'));
      expect(concurrent.elapsed, lessThan(sequential.elapsed));
    },
  );

  test(
    'concurrent restore keeps the newest of duplicate files like sequential',
    () async {
      Future<CalendarEvent?> runRestore(int concurrency) async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final repository = _MemoryEventRepository();
        final client = _versionedClient((request) async {
          if (request.url.path == '/drive/v3/files') {
            if ((request.url.queryParameters['q'] ?? '').contains(
              'daily-sync-v2-event-',
            )) {
              return _driveFiles([
                {'id': 'dup-new', 'name': 'daily-sync-v2-event-dup.json'},
                for (var i = 0; i < 8; i++)
                  {
                    'id': 'other-$i',
                    'name': 'daily-sync-v2-event-other-$i.json',
                  },
                {'id': 'dup-old', 'name': 'daily-sync-v2-event-dup.json'},
              ]);
            }
            return _driveFiles([]);
          }
          final fileId = request.url.pathSegments.last;
          // The newer copy answers last, so completion order differs from
          // listing order.
          await Future<void>.delayed(
            Duration(milliseconds: fileId == 'dup-new' ? 30 : 1),
          );
          return _jsonResponse(
            _eventFileJson(
              id: fileId.startsWith('dup') ? 'dup' : fileId,
              title: fileId,
              startAt: '2026-06-01T00:00:00.000Z',
              endAt: '2026-06-02T00:00:00.000Z',
              updatedAt: fileId == 'dup-new'
                  ? '2026-06-01T00:00:00.000Z'
                  : '2026-05-01T00:00:00.000Z',
            ),
          );
        });
        final service = _service(
          repository: repository,
          notificationService: _FakeNotificationService(),
          preferences: preferences,
          httpClient: client,
          driveConcurrency: concurrency,
        );
        addTearDown(service.dispose);
        await service.checkForRemoteChangesNow();
        expect(repository.events.length, 9);
        return repository.findById('dup');
      }

      final sequential = await runRestore(1);
      final concurrent = await runRestore(6);
      expect(sequential?.title, 'dup-new');
      expect(concurrent?.title, sequential?.title);
    },
  );

  test(
    'account change during concurrent download stops all in-flight events',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final settings = SettingsRepository(preferences: preferences);
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'tester@example.com'),
      );
      final repository = _MemoryEventRepository();
      final responses = <Completer<http.Response>>[];
      final inFlight = Completer<void>();
      var started = 0;
      final service = _service(
        repository: repository,
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient((request) async {
          if (request.url.path == '/drive/v3/changes/startPageToken') {
            return _jsonResponse({'startPageToken': 'baseline'});
          }
          if (request.url.path == '/drive/v3/files') {
            if ((request.url.queryParameters['q'] ?? '').contains(
              'daily-sync-v2-event-',
            )) {
              return _driveFiles([
                for (var i = 0; i < 10; i++)
                  {'id': 'old-$i', 'name': 'daily-sync-v2-event-old-$i.json'},
              ]);
            }
            return _driveFiles([]);
          }
          final response = Completer<http.Response>();
          responses.add(response);
          if (++started == 3 && !inFlight.isCompleted) inFlight.complete();
          return response.future;
        }, answersStartToken: true),
      );
      addTearDown(service.dispose);
      final expectation = expectLater(
        service.start(),
        throwsA(isA<GoogleDriveAuthException>()),
      );
      await inFlight.future;
      await settings.saveGoogleAccount(
        const GoogleAccount(email: 'other@example.com'),
      );
      for (var i = 0; i < responses.length; i++) {
        responses[i].complete(
          _jsonResponse(
            _eventFileJson(
              id: 'old-$i',
              title: 'old account data',
              startAt: '2026-09-14T09:00:00',
              endAt: '2026-09-14T10:00:00',
            ),
          ),
        );
      }
      await expectation;
      expect(started, lessThanOrEqualTo(6));
      expect(repository.events, isEmpty);
    },
  );

  test('offline automatic backup retries a bounded number of times', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final repository = _MemoryEventRepository();
    final notificationService = _FakeNotificationService();
    final pending = _event(
      id: 'offline-event',
      title: '오프라인 일정',
      startAt: DateTime(2026, 7, 30),
      endAt: DateTime(2026, 7, 31),
      updatedAt: DateTime(2026, 7, 29, 16),
      syncStatus: 'pending',
    );
    await repository.save(pending);
    var attempts = 0;
    final httpClient = _versionedClient((request) async {
      attempts += 1;
      throw http.ClientException('network unavailable', request.url);
    });

    final service = _service(
      repository: repository,
      notificationService: notificationService,
      preferences: preferences,
      httpClient: httpClient,
      automaticRetryDelays: const [
        Duration(milliseconds: 1),
        Duration(milliseconds: 1),
      ],
    );
    addTearDown(service.dispose);

    await expectLater(
      service.syncPendingChangesNow(),
      throwsA(isA<http.ClientException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    expect(attempts, 3);
    expect((await repository.findById(pending.id))?.syncStatus, 'pending');
    expect(service.statusNotifier.value.message, '동기화 실패');
  });

  test('a rejected token is discarded and asks to reconnect until a sync '
      'succeeds', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final authService = _FakeGoogleDriveAuthService();
    var answer = http.Response('{"error":{"code":401}}', 401);
    final service = _service(
      authService: authService,
      repository: _MemoryEventRepository(),
      notificationService: _FakeNotificationService(),
      preferences: preferences,
      httpClient: _versionedClient((_) async => answer),
    );
    addTearDown(service.dispose);

    await expectLater(
      service.checkForRemoteChangesNow(),
      throwsA(isA<GoogleDriveSyncException>()),
    );
    expect(service.statusNotifier.value.reconnectRequired, isTrue);
    expect(authService.discarded, ['Bearer test-token']);

    answer = http.Response('', 503);
    await expectLater(
      service.checkForRemoteChangesNow(),
      throwsA(isA<GoogleDriveSyncException>()),
    );
    expect(service.statusNotifier.value.reconnectRequired, isTrue);
    expect(authService.discarded, hasLength(1));

    answer = _driveFiles([]);
    await service.checkForRemoteChangesNow();
    expect(service.statusNotifier.value.reconnectRequired, isFalse);
  });

  for (final timedOut in [true, false]) {
    test('an auth failure is retried automatically only when it is '
        'transient (#852): timedOut=$timedOut', () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final authService = _FailingGoogleDriveAuthService(timedOut);
      final service = _service(
        authService: authService,
        repository: _MemoryEventRepository(),
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient(
          (request) async => fail('no Drive request without headers'),
        ),
        automaticRetryDelays: const [
          Duration(milliseconds: 1),
          Duration(milliseconds: 1),
        ],
      );
      addTearDown(service.dispose);

      await expectLater(
        service.checkForRemoteChangesNow(),
        throwsA(isA<GoogleDriveAuthException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(authService.calls, timedOut ? 3 : 1);
    });
  }

  test(
    'whenIdle waits for the running sync and the ones queued behind it',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final reached = Completer<void>();
      final release = Completer<void>();
      final service = _service(
        repository: _MemoryEventRepository(),
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient((request) async {
          if (!reached.isCompleted) reached.complete();
          await release.future;
          return http.Response('', 500);
        }),
      );
      addTearDown(service.dispose);
      await service.whenIdle(); // idle already: returns immediately

      final running = service.checkForRemoteChangesNow().catchError(
        (Object _) {},
      );
      await reached.future;
      var idle = false;
      final waiting = service.whenIdle().then((_) => idle = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(idle, isFalse, reason: 'sync still in flight');
      release.complete();
      await Future.wait([running, waiting]);
      expect(idle, isTrue);
    },
  );

  test(
    'sync analytics records categorized failure without changing the error',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final analytics = _RecordingAnalytics();
      final service = _service(
        authService: _MissingHeaderGoogleDriveAuthService(),
        repository: _MemoryEventRepository(),
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient((request) async => http.Response('', 500)),
        analytics: analytics,
      );
      addTearDown(service.dispose);

      await expectLater(
        service.checkForRemoteChangesNow(),
        throwsA(isA<GoogleDriveAuthException>()),
      );
      await Future<void>.delayed(Duration.zero);

      expect(analytics.records.map((record) => record.name), [
        AnalyticsEventName.syncStarted,
        AnalyticsEventName.syncFailed,
      ]);
      expect(
        analytics.records.last.attributes['errorCode'],
        AnalyticsErrorCode.authenticationRequired.name,
      );
    },
  );

  test(
    'issue152 a sync cut off by a session change reports abandoned, not failed',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final analytics = _RecordingAnalytics();
      final reached = Completer<void>();
      final release = Completer<void>();
      final service = _service(
        repository: _MemoryEventRepository(),
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient((request) async {
          if (!reached.isCompleted) reached.complete();
          await release.future;
          return http.Response('', 500);
        }),
        analytics: analytics,
      );
      addTearDown(service.dispose);

      final running = service.checkForRemoteChangesNow().catchError(
        (Object _) {},
      );
      await reached.future;
      final stopping = service.stop();
      release.complete();
      await Future.wait([running, stopping]);
      await Future<void>.delayed(Duration.zero);

      expect(analytics.records.map((record) => record.name), [
        AnalyticsEventName.syncStarted,
        AnalyticsEventName.syncAbandoned,
      ]);
      expect(analytics.records.last.attributes['reason'], 'sessionChanged');
      expect(
        analytics.records.last.attributes.containsKey('errorCode'),
        isFalse,
      );
    },
  );

  test(
    'issue152 later independent syncs are never labelled as retries',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final analytics = _RecordingAnalytics();
      final service = _service(
        repository: _MemoryEventRepository(),
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient((request) async => http.Response('', 503)),
        // The retry stays pending for the whole test.
        automaticRetryDelays: const [Duration(hours: 1)],
        analytics: analytics,
      );
      addTearDown(service.dispose);

      await service.checkForRemoteChangesNow().catchError((Object _) {});
      // A retry is scheduled, but this is a new, independent sync.
      await service.checkForRemoteChangesNow().catchError((Object _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final started = analytics.records
          .where((record) => record.name == AnalyticsEventName.syncStarted)
          .toList();
      expect(started, hasLength(2));
      expect(
        started.every((record) => !record.attributes.containsKey('attempt')),
        isTrue,
      );
    },
  );

  test(
    'issue152 after the retry budget is spent new syncs stay first attempts',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final analytics = _RecordingAnalytics();
      final service = _service(
        repository: _MemoryEventRepository(),
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient((request) async => http.Response('', 503)),
        automaticRetryDelays: const [Duration(milliseconds: 5)],
        analytics: analytics,
      );
      addTearDown(service.dispose);

      await service.checkForRemoteChangesNow().catchError((Object _) {});
      await Future<void>.delayed(
        const Duration(milliseconds: 80),
      ); // the one retry runs and fails
      analytics.records.clear();
      await service.checkForRemoteChangesNow().catchError((Object _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final started = analytics.records
          .where((record) => record.name == AnalyticsEventName.syncStarted)
          .single;
      expect(started.attributes.containsKey('attempt'), isFalse);
    },
  );

  test(
    'issue152 automatic retries are numbered and the first attempt is not',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final analytics = _RecordingAnalytics();
      final service = _service(
        repository: _MemoryEventRepository(),
        notificationService: _FakeNotificationService(),
        preferences: preferences,
        httpClient: _versionedClient((request) async => http.Response('', 503)),
        automaticRetryDelays: const [Duration(milliseconds: 5)],
        analytics: analytics,
      );
      addTearDown(service.dispose);

      await service.checkForRemoteChangesNow().catchError((Object _) {});
      await Future<void>.delayed(const Duration(milliseconds: 80));

      final started = analytics.records
          .where((record) => record.name == AnalyticsEventName.syncStarted)
          .toList();
      expect(started.length, greaterThanOrEqualTo(2));
      expect(started.first.attributes.containsKey('attempt'), isFalse);
      expect(started[1].attributes['attempt'], 2);
      final failed = analytics.records
          .where((record) => record.name == AnalyticsEventName.syncFailed)
          .toList();
      expect(failed[1].attributes['attempt'], 2);
    },
  );
}

/// Links the account [_FakeGoogleDriveAuthService] signs in with, unless the
/// test linked one itself.
void _linkTester(SharedPreferences preferences) {
  if (preferences.containsKey('dailyAccount')) return;
  unawaited(
    preferences.setString(
      'dailyAccount',
      jsonEncode(
        const DailyAccount(
          id: 'tester',
          googleAccount: GoogleAccount(email: 'tester@example.com'),
        ).toJson(),
      ),
    ),
  );
}

GoogleDriveSyncService _service({
  GoogleDriveAuthService? authService,
  required EventRepository repository,
  required _FakeNotificationService notificationService,
  required SharedPreferences preferences,
  required http.Client httpClient,
  Duration changeSyncDelay = Duration.zero,
  Duration? driveRequestDelay = Duration.zero,
  List<Duration> automaticRetryDelays = const [],
  int driveConcurrency = GoogleDriveSyncService.defaultDriveConcurrency,
  List<Duration> driveRateLimitRetryDelays = const [],
  ProductAnalytics analytics = const NoopProductAnalytics(),
  bool linkAccount = true,
}) {
  if (linkAccount) _linkTester(preferences);
  return GoogleDriveSyncService(
    driveRequestDelay: driveRequestDelay ?? PacedHttpClient.defaultDelay,
    driveConcurrency: driveConcurrency,
    driveRateLimitRetryDelays: driveRateLimitRetryDelays,
    authService: authService ?? _FakeGoogleDriveAuthService(),
    eventRepository: repository,
    notificationService: notificationService,
    settingsRepository: SettingsRepository(preferences: preferences),
    httpClient: httpClient,
    changeSyncDelay: changeSyncDelay,
    automaticRetryDelays: automaticRetryDelays,
    analytics: analytics,
  );
}

http.Response _driveFiles(List<Map<String, Object?>> files) {
  return _jsonResponse({'files': files});
}

MockClient _versionedClient(
  Future<http.Response> Function(http.Request) handler, {
  bool answersStartToken = false,
}) {
  final bodies = <String, http.Response>{};
  return MockClient((request) async {
    if (!answersStartToken &&
        request.url.path == '/drive/v3/changes/startPageToken') {
      return _jsonResponse({'startPageToken': 'baseline'});
    }
    // These event/settings fixtures predate timetable, template and imogi
    // storage. Model empty namespaces; their transport and bootstrap have
    // dedicated tests.
    final query = request.url.queryParameters['q'] ?? '';
    if (request.method == 'GET' &&
        request.url.path == '/drive/v3/files' &&
        (query.contains("name = 'daily-sync-v2-timetable.json'") ||
            query.contains("name = 'daily-sync-v2-templates.json'") ||
            query.contains("name = 'daily-sync-v2-imogi.json'"))) {
      return _driveFiles([]);
    }
    if (request.url.path.startsWith('/drive/v2/files/')) {
      final body = bodies[request.url.pathSegments.last];
      if (body == null) {
        throw StateError('Metadata without downloaded snapshot');
      }
      return _jsonResponse({
        'etag': '"metadata-version"',
        'md5Checksum': md5.convert(body.bodyBytes).toString(),
      });
    }
    final response = await handler(request);
    if (request.method == 'GET' &&
        request.url.queryParameters['alt'] == 'media' &&
        response.statusCode == 200) {
      bodies[request.url.pathSegments.last] = response;
    }
    return response;
  });
}

http.Response _jsonResponse(Map<String, Object?> body) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

Map<String, Object?> _eventFileJson({
  required String id,
  required String title,
  required String startAt,
  required String endAt,
  String updatedAt = '2026-05-29T00:00:00.000Z',
  String? deletedAt,
  String? sourceDeviceId,
  bool completed = false,
  bool? showOvernightOnFollowingDays,
}) {
  return {
    'schemaVersion': 2,
    'type': 'event',
    'sourceDeviceId': ?sourceDeviceId,
    'event': {
      'id': id,
      'title': title,
      'startAt': startAt,
      'endAt': endAt,
      'allDay': true,
      'category': 'basic',
      'colorValue': EventCategory.basic.colorValue,
      'createdAt': '2026-05-29T00:00:00.000Z',
      'updatedAt': updatedAt,
      'deletedAt': ?deletedAt,
      'completed': completed,
      'showOvernightOnFollowingDays': ?showOvernightOnFollowingDays,
    },
  };
}

CalendarEvent _event({
  required String id,
  required String title,
  required DateTime startAt,
  required DateTime endAt,
  required DateTime updatedAt,
  String syncStatus = 'synced',
}) {
  return CalendarEvent(
    id: id,
    title: title,
    startAt: startAt,
    endAt: endAt,
    allDay: true,
    category: EventCategory.basic,
    colorValue: EventCategory.basic.colorValue,
    createdAt: updatedAt,
    updatedAt: updatedAt,
    syncStatus: syncStatus,
  );
}

class _FakeGoogleDriveAuthService extends GoogleDriveAuthService {
  final _accountChanges = StreamController<GoogleDriveAccount?>.broadcast();

  @override
  Stream<GoogleDriveAccount?> get accountChanges => _accountChanges.stream;

  @override
  GoogleDriveAccount? get currentAccount =>
      const GoogleDriveAccount(email: 'tester@example.com');

  @override
  Future<void> initialize() async {}

  @override
  Future<Map<String, String>?> authorizationHeaders({
    bool promptIfNecessary = false,
  }) async {
    return const {'Authorization': 'Bearer test-token'};
  }

  final discarded = <String?>[];

  @override
  Future<void> discardRejectedToken(Map<String, String> headers) async =>
      discarded.add(headers['Authorization']);
}

class _RecordingAnalytics extends NoopProductAnalytics {
  final records = <AnalyticsRecord>[];

  @override
  Future<void> record(AnalyticsRecord record) async => records.add(record);
}

class _FailingGoogleDriveAuthService extends _FakeGoogleDriveAuthService {
  _FailingGoogleDriveAuthService(this.timedOut);

  final bool timedOut;
  var calls = 0;

  @override
  Future<Map<String, String>?> authorizationHeaders({
    bool promptIfNecessary = false,
  }) async {
    calls++;
    throw GoogleDriveAuthException('인증 실패', timedOut: timedOut);
  }
}

class _MissingHeaderGoogleDriveAuthService extends _FakeGoogleDriveAuthService {
  @override
  Future<Map<String, String>?> authorizationHeaders({
    bool promptIfNecessary = false,
  }) async {
    return null;
  }
}

class _FakeNotificationService implements NotificationService {
  final scheduled = <CalendarEvent>[];
  final cancelled = <String>[];

  @override
  Future<void> cancelEventReminder(
    String eventId, {
    List<int> reminderMinutesBeforeList = const [],
  }) async {
    cancelled.add(eventId);
  }

  @override
  Future<void> cancelMorningBriefing() async {}

  @override
  Future<void> initialize() async {}

  @override
  Future<int> pendingNotificationCount() async => scheduled.length;

  @override
  Future<String> permissionSummary() async => 'test';

  @override
  Future<void> scheduleEventReminder(
    CalendarEvent event, {
    bool allowImmediate = false,
  }) async {
    scheduled.add(event);
  }

  @override
  Future<void> scheduleMorningBriefing({
    required int hour,
    required int minute,
  }) async {}
}

class _MemoryEventRepository implements EventRepository {
  final _events = <String, CalendarEvent>{};
  Future<void> Function(String id)? onFindById;
  Future<void> Function()? beforeAtomicRestore;
  bool failAtomicRestore = false;

  List<CalendarEvent> get events => _events.values.toList();

  @override
  Future<List<CalendarEvent>> allEventsForSync() async => events;

  @override
  Future<List<CalendarEvent>> updateCategoryReferences({
    required EventCategory previous,
    required EventCategory updated,
    required DateTime updatedAt,
    void Function()? beforeWrite,
    bool matchLegacyLabel = true,
  }) async {
    final affected = <CalendarEvent>[];
    for (final entry in _events.entries.toList()) {
      final event = entry.value;
      if (event.deletedAt != null || event.category.id != previous.id) {
        continue;
      }
      final next = event.copyWith(
        category: updated,
        colorValue: updated.colorValue,
        updatedAt: updatedAt,
        syncStatus: 'pending',
        holiday: updated.id == EventCategory.holiday.id,
      );
      _events[entry.key] = next;
      affected.add(next);
    }
    return affected;
  }

  @override
  Future<List<CalendarEvent>> eventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) async {
    return events
        .where(
          (event) =>
              event.deletedAt == null &&
              event.startAt.isBefore(rangeEnd) &&
              event.endAt.isAfter(rangeStart),
        )
        .toList();
  }

  @override
  Future<void> clearAll() async {
    _events.clear();
  }

  @override
  Future<void> delete(String eventId, {void Function()? beforeWrite}) async {
    final event = _events[eventId];
    if (event != null) {
      _events[eventId] = event.copyWith(
        deletedAt: DateTime.now(),
        syncStatus: 'pending_delete',
      );
    }
  }

  @override
  Future<CalendarEvent?> findById(String id) async {
    await onFindById?.call(id);
    return _events[id];
  }

  @override
  Future<void> hardDelete(String eventId) async {
    _events.remove(eventId);
  }

  @override
  Future<void> markSynced(String eventId) async {
    final event = _events[eventId];
    if (event != null) {
      _events[eventId] = event.copyWith(syncStatus: 'synced');
    }
  }

  @override
  Future<List<EventRestoreMutation>> mergeRestoredEventsAtomically(
    Iterable<CalendarEvent> remoteEvents, {
    required RestoredEventResolver resolve,
  }) async {
    await beforeAtomicRestore?.call();
    if (failAtomicRestore) {
      throw StateError('atomic restore failed');
    }
    final workingCopy = Map<String, CalendarEvent>.from(_events);
    final mutations = <EventRestoreMutation>[];
    for (final remote in remoteEvents) {
      final normalizedRemote = remote.normalizeAllDayBounds();
      final previous = workingCopy[normalizedRemote.id];
      final current = resolve(
        previous,
        normalizedRemote,
      ).normalizeAllDayBounds();
      if (!identical(previous, current)) {
        workingCopy[current.id] = current;
        mutations.add(
          EventRestoreMutation(previous: previous, current: current),
        );
      }
    }
    _events
      ..clear()
      ..addAll(workingCopy);
    return mutations;
  }

  @override
  Future<List<CalendarEvent>> pendingSyncEvents() async {
    return _events.values
        .where((event) => event.syncStatus != 'synced')
        .toList();
  }

  @override
  Future<void> save(CalendarEvent event) async {
    _events[event.id] = event.normalizeAllDayBounds();
  }

  @override
  Future<void> saveAllAtomically(Iterable<CalendarEvent> events) async {
    for (final event in events) {
      _events[event.id] = event.normalizeAllDayBounds();
    }
  }

  @override
  Future<List<CalendarEvent>> search(String query) async => const [];

  @override
  Stream<List<CalendarEvent>> watchEventsInRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    return Stream.value(events);
  }
}

void _latestMergeTests() {
  group('latest mutation merge with versioned Drive', () {
    late _VersionedDrive drive;
    late AppDatabase database;
    late DriftEventRepository repository;
    late SettingsRepository settings;
    late GoogleDriveSyncService service;
    late int widgetRefreshes;
    setUp(() async {
      SharedPreferences.setMockInitialValues({'deviceId': 'local'});
      final prefs = await SharedPreferences.getInstance();
      _linkTester(prefs);
      settings = SettingsRepository(
        preferences: prefs,
        now: () => DateTime.utc(2026, 9, 15),
      );
      database = AppDatabase.forTesting(NativeDatabase.memory());
      repository = DriftEventRepository(database);
      drive = _VersionedDrive();
      widgetRefreshes = 0;
      service = GoogleDriveSyncService(
        driveRequestDelay: Duration.zero,
        authService: _FakeGoogleDriveAuthService(),
        eventRepository: repository,
        notificationService: _FakeNotificationService(),
        settingsRepository: settings,
        httpClient: MockClient(drive.handle),
        changeSyncDelay: const Duration(hours: 1),
        automaticRetryDelays: const [],
        now: () => DateTime(2026, 9, 16),
        onEventsChanged: () async => widgetRefreshes++,
      );
    });
    tearDown(() async {
      service.dispose();
      await database.close();
    });

    CalendarEvent local() => _event(
      id: 'merge',
      title: 'Local',
      startAt: DateTime(2026, 9, 17),
      endAt: DateTime(2026, 9, 18),
      updatedAt: DateTime.utc(2026, 9, 15),
      syncStatus: 'pending',
    );

    Map<String, Object?> remote({
      String title = 'Remote',
      String updated = '2026-09-15T01:00:00Z',
      String? deleted,
    }) => _eventFileJson(
      id: 'merge',
      title: title,
      startAt: '2026-09-17',
      endAt: '2026-09-18',
      updatedAt: updated,
      deletedAt: deleted,
    );

    LmsEventMetadata metadata([String owner = 'tester@example.com']) =>
        LmsEventMetadata(
          schoolId: 'smu',
          ownerId: owner,
          lmsUserId: '42',
          courseId: '123',
          courseTitle: '자료구조',
          activityType: 'assignment',
          activityId: '456',
          sourceUrl: 'https://ecampus.smu.ac.kr/mod/assign/view.php?id=456',
          dueAt: DateTime.utc(2026, 9, 17),
          submissionStatus: '제출 완료',
          progressPercent: 100,
        );

    test(
      'full restore compares every event with Drive and adds local-only ones (#347)',
      () async {
        CalendarEvent synced(String id, String title, DateTime updatedAt) =>
            _event(
              id: id,
              title: title,
              startAt: DateTime(2026, 9, 17),
              endAt: DateTime(2026, 9, 18),
              updatedAt: updatedAt,
            ).copyWith(createdAt: DateTime.utc(2026, 5, 29));
        Map<String, Object?> file(String id, String title, String updated) =>
            _eventFileJson(
              id: id,
              title: title,
              startAt: '2026-09-17',
              endAt: '2026-09-18',
              updatedAt: updated,
            );
        final older = DateTime.utc(2026, 9, 10);
        final newer = DateTime.utc(2026, 9, 15);
        await repository.save(synced('a', 'Local A', older));
        await repository.save(synced('b', 'Local B', newer));
        await repository.save(synced('c', 'Same C', older));
        await repository.save(synced('d', 'Local D', older));
        await repository.save(synced('e', 'Only local E', older));
        drive.seed(
          'file-a',
          'daily-sync-v2-event-a.json',
          file('a', 'Drive A', '2026-09-15T00:00:00.000Z'),
        );
        drive.seed(
          'file-b',
          'daily-sync-v2-event-b.json',
          file('b', 'Drive B', '2026-09-10T00:00:00.000Z'),
        );
        drive.seed(
          'file-c',
          'daily-sync-v2-event-c.json',
          file('c', 'Same C', '2026-09-10T00:00:00.000Z'),
        );
        drive.seed('file-d', 'daily-sync-v2-event-d.json', {
          'schemaVersion': 2,
          'type': 'event',
          'compacted': true,
          'deletion': EventDeletion(
            id: 'd',
            deletedAt: DateTime.utc(2026, 9, 15),
          ).toJson(),
        });
        final writesBefore = drive.writes;

        await service.checkForRemoteChangesNow();
        await service.syncPendingChangesNow();

        expect((await repository.findById('a'))!.title, 'Drive A');
        expect((await repository.findById('b'))!.title, 'Local B');
        expect((drive.payload('file-b')['event'] as Map)['title'], 'Local B');
        expect((await repository.findById('c'))!.title, 'Same C');
        expect(drive.payload('file-c')['event'], isNotNull);
        final d = await repository.findById('d');
        expect(d == null || d.isDeleted, isTrue);
        final uploaded = {for (final f in drive.files.values) f.name: f.data};
        expect(
          (uploaded['daily-sync-v2-event-e.json']!['event'] as Map)['title'],
          'Only local E',
        );
        // Only B (local newer) and E (missing on Drive) were written.
        expect(drive.writes - writesBefore, 2);
      },
    );

    test(
      'a failed upload of a local-only event is retried later (#347)',
      () async {
        await repository.save(
          _event(
            id: 'only-local',
            title: 'Only local',
            startAt: DateTime(2026, 9, 17),
            endAt: DateTime(2026, 9, 18),
            updatedAt: DateTime.utc(2026, 9, 10),
          ),
        );
        var failures = 1;
        drive.requestOverride = (request) {
          if (request.method == 'POST' && failures-- > 0) {
            return http.Response('unavailable', 503);
          }
          return null;
        };

        await service.checkForRemoteChangesNow();
        expect(
          (await repository.findById('only-local'))!.syncStatus,
          'pending',
        );
        await service.syncPendingChangesNow().catchError((Object _) {});
        expect(
          drive.files.values.any(
            (f) => f.name == 'daily-sync-v2-event-only-local.json',
          ),
          isFalse,
        );
        expect(
          (await repository.findById('only-local'))!.syncStatus,
          'pending',
        );

        await service.syncPendingChangesNow();
        expect(
          drive.files.values.any(
            (f) => f.name == 'daily-sync-v2-event-only-local.json',
          ),
          isTrue,
        );
        expect((await repository.findById('only-local'))!.syncStatus, 'synced');
      },
    );

    group('Drive file cache (#786)', () {
      setUp(() => drive.listChecksums = true);

      int mediaDownloads() => drive.requests
          .where(
            (r) =>
                r.method == 'GET' &&
                r.url.path.startsWith('/drive/v3/files/') &&
                r.url.queryParameters['alt'] == 'media',
          )
          .length;
      int metadataReads() => drive.requests
          .where(
            (r) => r.method == 'GET' && r.url.path.startsWith('/drive/v2/'),
          )
          .length;
      Map<String, Object?> file(String id, String title, String updated) =>
          _eventFileJson(
            id: id,
            title: title,
            startAt: '2026-09-17',
            endAt: '2026-09-18',
            updatedAt: updated,
          );
      Future<void> editLocally(String title, DateTime updatedAt) async {
        final current = (await repository.findById('merge'))!;
        await repository.save(
          current.copyWith(
            title: title,
            updatedAt: updatedAt,
            syncStatus: 'pending',
          ),
        );
      }

      test(
        'full restore downloads only files whose listed md5 is not cached',
        () async {
          drive.seed(
            'file-a',
            'daily-sync-v2-event-a.json',
            file('a', 'Drive A', '2026-09-15T00:00:00.000Z'),
          );
          drive.seed(
            'file-b',
            'daily-sync-v2-event-b.json',
            file('b', 'Drive B', '2026-09-15T00:00:00.000Z'),
          );
          drive.seed('file-d', 'daily-sync-v2-event-d.json', {
            'schemaVersion': 2,
            'type': 'event',
            'compacted': true,
            'deletion': EventDeletion(
              id: 'd',
              deletedAt: DateTime.utc(2026, 9, 15),
            ).toJson(),
          });
          await service.checkForRemoteChangesNow();
          expect(mediaDownloads(), 3);

          // Another device rewrites B; A and the tombstone D are unchanged.
          drive.seed(
            'file-b',
            'daily-sync-v2-event-b.json',
            file('b', 'Other device B', '2026-09-16T00:00:00.000Z'),
          );
          await service.restoreAll(settings);

          expect(mediaDownloads(), 4);
          expect(
            drive.requests
                .where((r) => r.url.queryParameters['alt'] == 'media')
                .last
                .url
                .pathSegments
                .last,
            'file-b',
          );
          expect((await repository.findById('a'))!.title, 'Drive A');
          expect((await repository.findById('b'))!.title, 'Other device B');
          final d = await repository.findById('d');
          expect(d == null || d.isDeleted, isTrue);
        },
      );

      test(
        'startup migration downloads neither read nor write the cache',
        () async {
          drive.seed(
            'file-a',
            'daily-sync-v2-event-a.json',
            file('a', 'Drive A', '2026-09-15T00:00:00.000Z'),
          );
          Future<int> cachedRows() async =>
              (await database
                      .customSelect(
                        'SELECT file_id FROM sync_remote_event_files',
                      )
                      .get())
                  .length;

          expect(await service.downloadEventsForMigration(), hasLength(1));
          expect(mediaDownloads(), 1);
          expect(await cachedRows(), 0);

          await service.checkForRemoteChangesNow();
          expect(await cachedRows(), 1);
          expect(await service.downloadEventsForMigration(), hasLength(1));
          expect(mediaDownloads(), 3);
        },
      );

      test('a listing without md5 downloads every file as before', () async {
        drive.seed(
          'file-a',
          'daily-sync-v2-event-a.json',
          file('a', 'Drive A', '2026-09-15T00:00:00.000Z'),
        );
        await service.checkForRemoteChangesNow();
        drive.listChecksums = false;
        await service.restoreAll(settings);
        expect(mediaDownloads(), 2);
        expect((await repository.findById('a'))!.title, 'Drive A');
      });

      test(
        'an interrupted restore applies the cached files on retry',
        () async {
          drive.seed(
            'file-a',
            'daily-sync-v2-event-a.json',
            file('a', 'Drive A', '2026-09-15T00:00:00.000Z'),
          );
          var failures = 1;
          drive.requestOverride = (request) {
            final q = request.url.queryParameters['q'] ?? '';
            if (q.contains('daily-sync-v2-timetable.json') && failures-- > 0) {
              return http.Response('bad request', 400);
            }
            return null;
          };
          await service.checkForRemoteChangesNow().catchError((Object _) {});
          expect(mediaDownloads(), 1);
          expect(await repository.findById('a'), isNull);

          await service.checkForRemoteChangesNow();
          expect(mediaDownloads(), 1);
          expect((await repository.findById('a'))!.title, 'Drive A');
        },
      );

      test(
        'backup over the cached revision skips the compare download',
        () async {
          drive.seed('file-m', 'daily-sync-v2-event-merge.json', remote());
          await service.checkForRemoteChangesNow();
          final downloads = mediaDownloads();

          await editLocally('Edited', DateTime.utc(2026, 10, 12));
          await service.backupNow(eventIds: {'merge'}, includeSettings: false);
          expect(mediaDownloads(), downloads);
          expect((drive.payload('file-m')['event'] as Map)['title'], 'Edited');
          expect((await repository.findById('merge'))!.syncStatus, 'synced');

          // The uploaded revision is cached from the upload response.
          final reads = metadataReads();
          await editLocally('Edited again', DateTime.utc(2026, 10, 13));
          await service.backupNow(eventIds: {'merge'}, includeSettings: false);
          expect(mediaDownloads(), downloads);
          expect(metadataReads(), reads + 1);
          expect(
            (drive.payload('file-m')['event'] as Map)['title'],
            'Edited again',
          );
        },
      );

      test(
        'a skewed local clock still loses to the newer cached revision',
        () async {
          drive.seed('file-m', 'daily-sync-v2-event-merge.json', remote());
          await service.checkForRemoteChangesNow();
          final downloads = mediaDownloads();
          final writes = drive.writes;

          // Local edit stamped before the remote revision it was made on.
          await editLocally('Behind clock', DateTime.utc(2026, 9, 14));
          // A newer remote revision holds the upload back as a conflict.
          await expectLater(
            service.backupNow(eventIds: {'merge'}, includeSettings: false),
            throwsA(isA<GoogleDriveSyncException>()),
          );

          expect(mediaDownloads(), downloads);
          expect(drive.writes, writes);
          expect((drive.payload('file-m')['event'] as Map)['title'], 'Remote');
        },
      );

      test(
        'another device rewrite after caching is downloaded and wins if newer',
        () async {
          drive.seed('file-m', 'daily-sync-v2-event-merge.json', remote());
          await service.checkForRemoteChangesNow();
          final downloads = mediaDownloads();
          final writes = drive.writes;
          drive.seed(
            'file-m',
            'daily-sync-v2-event-merge.json',
            remote(title: 'Other device', updated: '2026-10-20T00:00:00Z'),
          );

          await editLocally('Edited', DateTime.utc(2026, 10, 12));
          // A newer remote revision holds the upload back as a conflict.
          await expectLater(
            service.backupNow(eventIds: {'merge'}, includeSettings: false),
            throwsA(isA<GoogleDriveSyncException>()),
          );

          expect(mediaDownloads(), downloads + 1);
          expect(drive.writes, writes);
          expect(
            (drive.payload('file-m')['event'] as Map)['title'],
            'Other device',
          );
        },
      );

      test(
        'a Drive change between listing and write is re-read, not overwritten',
        () async {
          drive.seed('file-m', 'daily-sync-v2-event-merge.json', remote());
          await service.checkForRemoteChangesNow();
          final downloads = mediaDownloads();
          await editLocally('Edited', DateTime.utc(2026, 10, 12));
          var raced = false;
          drive.requestOverride = (request) {
            if (!raced && request.url.path.startsWith('/drive/v2/files/')) {
              raced = true;
              drive.seed(
                'file-m',
                'daily-sync-v2-event-merge.json',
                remote(title: 'Raced', updated: '2026-10-25T00:00:00Z'),
              );
            }
            return null;
          };

          // A newer remote revision holds the upload back as a conflict.
          await expectLater(
            service.backupNow(eventIds: {'merge'}, includeSettings: false),
            throwsA(isA<GoogleDriveSyncException>()),
          );

          expect(raced, isTrue);
          expect(drive.preconditionFailures, 0);
          expect(mediaDownloads(), downloads + 1);
          expect((drive.payload('file-m')['event'] as Map)['title'], 'Raced');
        },
      );
    });

    test(
      'issue89 restored renamed category retains stable identity through SQLite edit',
      () async {
        await settings.saveGoogleAccount(
          const GoogleAccount(email: 'tester@example.com'),
        );
        const category = EventCategory(
          id: 'custom_original_id',
          label: 'Renamed LMS',
          colorValue: 0xff335577,
        );
        final before = settings.load();
        await settings.save(
          before.copyWith(categories: [...before.categories, category]),
          changedFrom: before,
        );
        final data = remote();
        final payload = data['event'] as Map;
        payload['lms'] = metadata().toJson();
        payload['category'] = category.id;
        payload['categoryLabel'] = category.label;
        payload['colorValue'] = category.colorValue;
        drive.seed('remote-category', 'daily-sync-v2-event-merge.json', data);
        await service.checkForRemoteChangesNow();
        final restored = (await repository.findById('merge'))!;
        expect(restored.category.id, category.id);
        expect(restored.category.label, category.label);
        await repository.save(
          restored.copyWith(
            memo: 'Other device edit',
            updatedAt: DateTime.utc(2026, 10, 12),
          ),
        );
        await service.backupNow(eventIds: {'merge'}, includeSettings: false);
        expect(
          (drive.payload('remote-category')['event'] as Map)['category'],
          category.id,
        );
      },
    );

    test(
      'issue121 large backups split the name query and lose no event',
      () async {
        await settings.saveGoogleAccount(
          const GoogleAccount(email: 'tester@example.com'),
        );
        const count = 150;
        final ids = [
          for (var i = 0; i < count; i++) 'bulk-event-$i-${'x' * 20}',
        ];
        await repository.saveAllAtomically([
          for (final id in ids)
            _event(
              id: id,
              title: 'Local $id',
              startAt: DateTime(2026, 9, 17),
              endAt: DateTime(2026, 9, 18),
              updatedAt: DateTime.utc(2026, 9, 15, 2),
              syncStatus: 'pending',
            ),
        ]);
        // Every second event already exists remotely with an older version.
        for (var i = 0; i < count; i += 2) {
          drive.seed(
            'remote-$i',
            'daily-sync-v2-event-${ids[i]}.json',
            _eventFileJson(
              id: ids[i],
              title: 'Old $i',
              startAt: '2026-09-17',
              endAt: '2026-09-18',
              updatedAt: '2026-09-15T01:00:00Z',
            ),
          );
        }

        await service.backupNow(eventIds: ids.toSet(), includeSettings: false);

        final listQueries = [
          for (final request in drive.requests)
            if (request.method == 'GET' &&
                request.url.path == '/drive/v3/files')
              request.url.queryParameters['q'] ?? '',
        ];
        expect(listQueries.length, greaterThan(1));
        expect(listQueries.every((q) => q.length <= 4100), isTrue);
        for (var i = 0; i < count; i += 2) {
          expect(
            (drive.payload('remote-$i')['event'] as Map)['title'],
            'Local ${ids[i]}',
          );
        }
        final uploadedNames = {
          for (final file in drive.files.values) file.name,
        };
        for (final id in ids) {
          expect(uploadedNames, contains('daily-sync-v2-event-$id.json'));
        }
        expect(drive.files.length, count);
      },
    );

    test(
      'LMS upload and compact deletions stay with owner while personal events still upload',
      () async {
        final own = local().copyWith(
          id: 'lms:own',
          lms: metadata(),
          memo: '개인 메모',
          completed: false,
        );
        final other = local().copyWith(
          id: 'lms:other',
          lms: metadata('other@example.com'),
        );
        await repository.saveAllAtomically([own, other, local()]);
        await repository.mergeDeletionRecords([
          EventDeletion(
            id: 'lms:own-deleted',
            deletedAt: DateTime.utc(2026, 9, 15),
            lmsOwnerId: 'tester@example.com',
          ),
          EventDeletion(
            id: 'lms:other-deleted',
            deletedAt: DateTime.utc(2026, 9, 15),
            lmsOwnerId: 'other@example.com',
          ),
        ]);
        await service.backupNow(
          eventIds: {own.id, other.id, 'merge', 'lms:other-deleted'},
          includeSettings: false,
        );
        expect(drive.files.values.map((file) => file.name).toSet(), {
          'daily-sync-v2-event-lms:own.json',
          'daily-sync-v2-event-merge.json',
          'daily-sync-v2-event-lms:own-deleted.json',
        });
        final uploaded =
            drive.files.values
                    .singleWhere((file) => file.name.endsWith('lms:own.json'))
                    .data['event']
                as Map;
        expect(uploaded['lms'], own.lms!.toJson());
        expect(uploaded['completed'], false);
        expect(uploaded['memo'], '개인 메모');
        expect((await repository.findById(other.id))!.syncStatus, 'pending');
        expect(
          (await repository.deletionRecords(
            pendingOnly: true,
          )).single.lmsOwnerId,
          'other@example.com',
        );
        expect(await service.hasPendingChanges(), isFalse);
        drive.requests.clear();
        await service.syncPendingChangesNow();
        expect(drive.requests, isEmpty);
      },
    );

    test(
      'LMS restore keeps metadata and ignores other owner data and deletions',
      () async {
        final ownData = remote();
        (ownData['event'] as Map)['lms'] = metadata().toJson();
        drive.seed('own', 'daily-sync-v2-event-merge.json', ownData);
        final otherData = _eventFileJson(
          id: 'lms:other',
          title: '다른 계정',
          startAt: '2026-09-17',
          endAt: '2026-09-18',
        );
        (otherData['event'] as Map)['lms'] = metadata(
          'other@example.com',
        ).toJson();
        drive.seed('other', 'daily-sync-v2-event-lms:other.json', otherData);
        drive.seed('other-deletion', 'daily-sync-v2-event-lms:deleted.json', {
          'schemaVersion': 2,
          'type': 'event',
          'compacted': true,
          'deletion': EventDeletion(
            id: 'lms:deleted',
            deletedAt: DateTime.utc(2026, 10),
            lmsOwnerId: 'other@example.com',
          ).toJson(),
        });
        await service.checkForRemoteChangesNow();
        expect((await repository.findById('merge'))!.lms, metadata());
        expect((await repository.findById('merge'))!.completed, isFalse);
        expect(await repository.findById('lms:other'), isNull);
        expect(await repository.deletionRecords(), isEmpty);
      },
    );

    test(
      'legacy metadata-stripped LMS edit preserves source and repairs Drive extension',
      () async {
        await repository.save(
          local().copyWith(lms: metadata(), syncStatus: 'synced'),
        );
        final oldClient = remote();
        (oldClient['event'] as Map)['memo'] = '다른 기기의 개인 메모';
        drive.seed('legacy', 'daily-sync-v2-event-merge.json', oldClient);
        await service.checkForRemoteChangesNow();
        final restored = (await repository.findById('merge'))!;
        expect(restored.title, 'Remote');
        expect(restored.memo, '다른 기기의 개인 메모');
        expect(restored.lms, metadata());
        expect(restored.syncStatus, 'pending');
        await service.syncPendingChangesNow();
        expect(
          (drive.payload('legacy')['event'] as Map)['lms'],
          metadata().toJson(),
        );
        expect((await repository.findById('merge'))!.syncStatus, 'synced');
      },
    );

    test(
      'legacy deletion is scoped before compaction and cannot delete another owner row',
      () async {
        await repository.save(
          local().copyWith(
            id: 'lms:own',
            lms: metadata(),
            syncStatus: 'synced',
          ),
        );
        await repository.save(
          local().copyWith(
            id: 'lms:foreign-local',
            lms: metadata('other@example.com'),
            syncStatus: 'synced',
          ),
        );
        for (final id in ['lms:own', 'lms:foreign-local', 'lms:unknown']) {
          drive.seed(id, 'daily-sync-v2-event-$id.json', {
            'schemaVersion': 2,
            'type': 'event',
            'compacted': true,
            'deletion': EventDeletion(
              id: id,
              deletedAt: DateTime.utc(2026, 10),
            ).toJson(),
          });
        }
        await service.checkForRemoteChangesNow();
        expect(await repository.findById('lms:own'), isNull);
        expect(await repository.findById('lms:foreign-local'), isNotNull);
        final marker = (await repository.deletionRecords()).single;
        expect(marker.id, 'lms:own');
        expect(marker.lmsOwnerId, 'tester@example.com');
        expect(marker.pending, isTrue);
        await service.syncPendingChangesNow();
        expect(
          (drive.payload('lms:own')['deletion'] as Map)['lmsOwnerId'],
          'tester@example.com',
        );
        final strippedAgain = <String, Object?>{
          ...drive.payload('lms:own'),
          'deletion': {
            'id': marker.id,
            'deletedAt': marker.deletedAt.toUtc().toIso8601String(),
          },
        };
        drive.seed(
          'lms:own',
          'daily-sync-v2-event-lms:own.json',
          strippedAgain,
        );
        await service.restoreAll(settings);
        expect((await repository.deletionRecords()).single.pending, isTrue);
        await service.syncPendingChangesNow();
        expect(
          (drive.payload('lms:own')['deletion'] as Map)['lmsOwnerId'],
          'tester@example.com',
        );
      },
    );

    test(
      'metadata-stripped LMS record without known source remains hidden and never uploads',
      () async {
        final stripped = local().copyWith(id: 'lms:stripped');
        await repository.save(stripped);
        await service.backupNow(
          eventIds: {stripped.id},
          includeSettings: false,
        );
        expect(drive.files, isEmpty);
        final data = remote();
        (data['event'] as Map)['id'] = 'lms:stripped-new';
        drive.seed(
          'stripped-new',
          'daily-sync-v2-event-lms:stripped-new.json',
          data,
        );
        await service.checkForRemoteChangesNow();
        expect(await repository.findById('lms:stripped-new'), isNull);
        expect(await service.hasPendingChanges(), isFalse);
      },
    );

    test(
      'repeated manual sync only requests changes, not all 200 event files',
      () async {
        for (var i = 0; i < 200; i++) {
          drive.seed(
            'file-$i',
            'daily-sync-v2-event-event-$i.json',
            _eventFileJson(
              id: 'event-$i',
              title: 'Event $i',
              startAt: '2026-09-17',
              endAt: '2026-09-18',
            ),
          );
        }
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        expect((await repository.allEventsForSync()).length, 200);
        expect(settings.driveChangePageToken('tester@example.com'), '200');
        expect(
          drive.requests.first.url.path,
          '/drive/v3/changes/startPageToken',
        );
        drive.requests.clear();
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        expect(drive.requests.map((r) => r.url.path), ['/drive/v3/changes']);
        drive.seed(
          'file-3',
          'daily-sync-v2-event-event-3.json',
          _eventFileJson(
            id: 'event-3',
            title: 'Changed',
            startAt: '2026-09-17',
            endAt: '2026-09-18',
            updatedAt: '2026-09-25T01:00:00Z',
          ),
        );
        drive.requests.clear();
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        expect((await repository.findById('event-3'))!.title, 'Changed');
        expect(
          drive.requests
              .where((r) => r.url.queryParameters['alt'] == 'media')
              .length,
          1,
        );
        expect(
          drive.requests.any(
            (r) => (r.url.queryParameters['q'] ?? '').contains('name contains'),
          ),
          isFalse,
        );
      },
    );

    Map<String, Object?> titled(int i, String title) => _eventFileJson(
      id: 'event-$i',
      title: title,
      startAt: '2026-09-17',
      endAt: '2026-09-18',
      updatedAt: '2026-09-25T01:00:00Z',
    );

    test(
      'a change feed split into pages applies changes from every page',
      () async {
        for (var i = 0; i < 3; i++) {
          drive.seed(
            'file-$i',
            'daily-sync-v2-event-event-$i.json',
            titled(i, 'Event $i'),
          );
        }
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        drive.changesPageSize = 1;
        drive.seed(
          'file-0',
          'daily-sync-v2-event-event-0.json',
          titled(0, 'First page'),
        );
        drive.seed(
          'file-2',
          'daily-sync-v2-event-event-2.json',
          titled(2, 'Second page'),
        );
        drive.requests.clear();
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        expect((await repository.findById('event-0'))!.title, 'First page');
        expect((await repository.findById('event-2'))!.title, 'Second page');
        expect((await repository.findById('event-1'))!.title, 'Event 1');
        final feed = drive.requests.where(
          (r) => r.url.path == '/drive/v3/changes',
        );
        expect(feed.map((r) => r.url.queryParameters['pageToken']), ['3', '4']);
        expect(settings.driveChangePageToken('tester@example.com'), '5');
      },
    );

    test(
      'a removed change is skipped without download or local deletion',
      () async {
        drive.seed(
          'file-1',
          'daily-sync-v2-event-event-1.json',
          titled(1, 'Kept'),
        );
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        // The file content differs, so following the removed change would show.
        drive.files['file-1'] = (
          name: 'daily-sync-v2-event-event-1.json',
          data: titled(1, 'Must not download'),
          version: drive.files['file-1']!.version + 1,
        );
        drive.reportRemoved('file-1');
        drive.requests.clear();
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        final kept = await repository.findById('event-1');
        expect(kept!.title, 'Kept');
        expect(kept.isDeleted, isFalse);
        expect(
          drive.requests.where((r) => r.url.queryParameters['alt'] == 'media'),
          isEmpty,
        );
        expect(settings.driveChangePageToken('tester@example.com'), '2');
      },
    );

    test('a 401 from Drive fails with the reconnect message', () async {
      await service.syncPendingChangesNow(restoreAfterBackup: true);
      drive.requestOverride = (request) =>
          request.url.path == '/drive/v3/changes'
          ? http.Response('{"error":{"code":401}}', 401)
          : null;
      await expectLater(
        service.syncPendingChangesNow(restoreAfterBackup: true),
        throwsA(
          isA<GoogleDriveSyncException>().having(
            (error) => error.message,
            'message',
            'Google Drive 연결 시간이 지났어요. 다시 연결해 주세요.',
          ),
        ),
      );
    });

    test(
      'incremental sync resolves an older local edit even when the remote cursor is current',
      () async {
        drive.seed('file', 'daily-sync-v2-event-merge.json', remote());
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        await repository.save(local());
        drive.requests.clear();
        final previousRefreshes = widgetRefreshes;
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        expect((await repository.findById('merge'))!.title, 'Remote');
        expect(await service.hasPendingChanges(), isFalse);
        expect(widgetRefreshes, previousRefreshes + 1);
        expect(
          drive.requests
              .where((r) => r.url.queryParameters['alt'] == 'media')
              .every((r) => r.url.path.endsWith('/file')),
          isTrue,
        );
      },
    );

    test(
      'combined sync with no local changes skips the upload-to-download delay',
      () async {
        service.dispose();
        service = GoogleDriveSyncService(
          authService: _FakeGoogleDriveAuthService(),
          eventRepository: repository,
          notificationService: _FakeNotificationService(),
          settingsRepository: settings,
          httpClient: MockClient(drive.handle),
          driveRequestDelay: Duration.zero,
          automaticRetryDelays: const [],
        );
        await service
            .syncPendingChangesNow(restoreAfterBackup: true)
            .timeout(const Duration(seconds: 1));
        expect(settings.driveChangePageToken('tester@example.com'), '0');
        drive.requests.clear();
        await service
            .syncPendingChangesNow(restoreAfterBackup: true)
            .timeout(const Duration(seconds: 1));
        expect(drive.requests.map((request) => request.url.path), [
          '/drive/v3/changes',
        ]);
        expect(service.statusNotifier.value.completedItems, isNull);
        expect(service.statusNotifier.value.totalItems, isNull);
      },
    );

    GoogleDriveSyncService newSession({
      ProductAnalytics analytics = const NoopProductAnalytics(),
    }) => GoogleDriveSyncService(
      authService: _FakeGoogleDriveAuthService(),
      eventRepository: repository,
      notificationService: _FakeNotificationService(),
      settingsRepository: settings,
      httpClient: MockClient(drive.handle),
      driveRequestDelay: Duration.zero,
      changeSyncDelay: const Duration(hours: 1),
      automaticRetryDelays: const [],
      analytics: analytics,
    );

    test(
      'issue787 a combined sync with a local edit has no fixed wait and records stage times',
      () async {
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        service.dispose();
        final analytics = _RecordingAnalytics();
        service = newSession(analytics: analytics);
        await repository.save(local());
        // The removed upload-to-download wait alone was 3 seconds.
        await service
            .syncPendingChangesNow(restoreAfterBackup: true)
            .timeout(const Duration(seconds: 1));
        expect(drive.requests.any((r) => r.method == 'POST'), isTrue);
        await Future<void>.delayed(Duration.zero);
        final record = analytics.records.last;
        expect(record.name, AnalyticsEventName.syncSucceeded);
        expect(
          record.attributes.keys.where((key) => key.endsWith('Ms')).toSet(),
          {'durationMs', 'backupMs', 'changesMs', 'downloadMs', 'applyMs'},
        );
        for (final stage in AnalyticsSyncStage.values) {
          expect(record.attributes['${stage.name}Ms'], isA<int>());
        }
      },
    );

    test(
      'issue787 documents are read once per account on this device, then only on change',
      () async {
        // A token saved by an older app, before the stored bootstrap mark.
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        final token = settings.driveChangePageToken('tester@example.com')!;
        await settings.clearDriveChangePageToken();
        await settings.saveDriveChangePageToken(
          accountEmail: 'tester@example.com',
          pageToken: token,
        );
        bool readsDocuments() => drive.requests.any(
          (r) =>
              r.url.path == '/drive/v3/files' &&
              (r.url.queryParameters['q'] ?? '').contains(
                'daily-sync-v2-timetable.json',
              ),
        );
        service.dispose();
        service = newSession();
        drive.requests.clear();
        await service.checkForRemoteChangesNow();
        expect(readsDocuments(), isTrue);
        expect(
          settings.driveDocumentsBootstrapped('Tester@Example.com'),
          isTrue,
        );

        // Each later app session starts with a fresh service instance.
        service.dispose();
        service = newSession();
        drive.requests.clear();
        await service.checkForRemoteChangesNow();
        expect(drive.requests.map((r) => r.url.path), ['/drive/v3/changes']);
        expect(
          settings.driveDocumentsBootstrapped('other@example.com'),
          isFalse,
        );
      },
    );

    test(
      'combined incremental sync uploads a local edit queued during change download',
      () async {
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        final checking = Completer<void>();
        final finishCheck = Completer<void>();
        drive.requestOverride = (request) async {
          if (request.url.path == '/drive/v3/changes') {
            checking.complete();
            await finishCheck.future;
          }
          return null;
        };
        final operation = service.syncPendingChangesNow(
          restoreAfterBackup: true,
        );
        await checking.future;
        final pending = local().copyWith(title: 'Edited while checking');
        await repository.save(pending);
        await service.queueEventUpsert(pending);
        finishCheck.complete();
        await operation;
        expect(
          drive.files.values.single.data['event'],
          containsPair('title', 'Edited while checking'),
        );
        expect((await repository.findById(pending.id))!.syncStatus, 'synced');
        expect(await service.hasPendingChanges(), isFalse);
        expect(service.statusNotifier.value.error, isNull);
      },
    );

    test(
      'failed incremental batch clears progress and does not advance the saved cursor',
      () async {
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        for (var i = 0; i < 2; i++) {
          drive.seed(
            'progress-$i',
            'daily-sync-v2-event-progress-$i.json',
            _eventFileJson(
              id: 'progress-$i',
              title: 'Remote $i',
              startAt: '2026-09-17',
              endAt: '2026-09-18',
            ),
          );
        }
        final statuses = <GoogleDriveSyncStatus>[];
        service.statusNotifier.addListener(
          () => statuses.add(service.statusNotifier.value),
        );
        drive.requestOverride = (request) async =>
            request.url.path == '/drive/v3/files/progress-1'
            ? http.Response('unavailable', 503)
            : null;
        await expectLater(
          service.syncPendingChangesNow(restoreAfterBackup: true),
          throwsA(isA<GoogleDriveSyncException>()),
        );
        expect(
          statuses.any(
            (status) => status.completedItems == 1 && status.totalItems == 2,
          ),
          isTrue,
        );
        expect(service.statusNotifier.value.syncing, isFalse);
        expect(service.statusNotifier.value.error, isNotNull);
        expect(service.statusNotifier.value.completedItems, isNull);
        expect(service.statusNotifier.value.totalItems, isNull);
        expect(settings.driveChangePageToken('tester@example.com'), '0');
        expect(await repository.allEventsForSync(), isEmpty);
        drive.requestOverride = null;
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        expect(await repository.allEventsForSync(), hasLength(2));
        expect(settings.driveChangePageToken('tester@example.com'), '2');
        expect(service.statusNotifier.value.error, isNull);
      },
    );

    test(
      'newer remote edit replaces pending local; later local edits upload',
      () async {
        await repository.save(local());
        drive.seed('file', 'daily-sync-v2-event-merge.json', remote());
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        expect((await repository.findById('merge'))!.title, 'Remote');
        expect(await service.hasPendingChanges(), isFalse);
        await repository.save(
          (await repository.findById('merge'))!.copyWith(
            title: 'Latest',
            updatedAt: DateTime.utc(2026, 9, 15, 2),
            syncStatus: 'pending',
          ),
        );
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        expect((drive.payload('file')['event'] as Map)['title'], 'Latest');
        expect(await service.hasPendingChanges(), isFalse);
      },
    );

    test(
      'duplicate Drive names choose newest independent of list order',
      () async {
        drive.seed('new', 'daily-sync-v2-event-merge.json', remote());
        drive.seed(
          'old',
          'daily-sync-v2-event-merge.json',
          remote(title: 'Old', updated: '2026-09-14T00:00:00Z'),
        );
        await service.checkForRemoteChangesNow();
        expect((await repository.findById('merge'))!.title, 'Remote');
        drive.reverseOrder = true;
        await service.restoreAll(settings);
        expect((await repository.findById('merge'))!.title, 'Remote');
      },
    );

    test(
      'conditional write retries and never overwrites a concurrent newer edit',
      () async {
        await repository.save(local());
        drive.seed(
          'file',
          'daily-sync-v2-event-merge.json',
          remote(updated: '2026-09-14T00:00:00Z'),
        );
        drive.beforeWrite = () => drive.seed(
          'file',
          'daily-sync-v2-event-merge.json',
          remote(title: 'Concurrent'),
        );
        await expectLater(
          service.backupNow(eventIds: {'merge'}),
          throwsA(isA<GoogleDriveSyncException>()),
        );
        expect(drive.preconditionFailures, 1);
        expect((drive.payload('file')['event'] as Map)['title'], 'Concurrent');
        expect((await repository.findById('merge'))!.title, 'Local');
        expect(service.statusNotifier.value.lastSyncedAt, isNull);
        await service.checkForRemoteChangesNow();
        expect((await repository.findById('merge'))!.title, 'Concurrent');
      },
    );

    test(
      'mismatched file checksum fails closed and leaves local edits pending',
      () async {
        await repository.save(local());
        drive.seed(
          'file',
          'daily-sync-v2-event-merge.json',
          remote(updated: '2026-09-14T00:00:00Z'),
        );
        drive.invalidChecksum = true;
        await expectLater(
          service.backupNow(eventIds: {'merge'}),
          throwsA(isA<GoogleDriveSyncException>()),
        );
        expect(drive.writes, 0);
        expect(await service.hasPendingChanges(), isTrue);
      },
    );

    test(
      'upload acknowledgement cannot resurrect a concurrently compacted event',
      () async {
        final original = local().copyWith(
          startAt: DateTime(2026, 9, 1),
          endAt: DateTime(2026, 9, 2),
        );
        await repository.save(original);
        drive.seed(
          'file',
          'daily-sync-v2-event-merge.json',
          remote(updated: '2026-09-14T00:00:00Z'),
        );
        drive.beforeWrite = () async {
          await repository.save(
            original.copyWith(
              deletedAt: DateTime.utc(2026, 9, 15, 2),
              syncStatus: 'pending_delete',
            ),
          );
          await repository.compactDeletedEvents(DateTime(2026, 9, 16));
        };
        await service.backupNow(eventIds: {'merge'});
        expect(await repository.findById('merge'), isNull);
        expect(
          await repository.deletionRecords(pendingOnly: true),
          hasLength(1),
        );
        await service.syncPendingChangesNow();
        expect(drive.payload('file')['compacted'], isTrue);
        expect(await service.hasPendingChanges(), isFalse);
      },
    );

    test(
      'past deleted body is replaced by minimal ledger and blocks stale copies',
      () async {
        final removed = local().copyWith(
          startAt: DateTime(2026, 9, 1),
          endAt: DateTime(2026, 9, 2),
          deletedAt: DateTime.utc(2026, 9, 15, 2),
          syncStatus: 'pending_delete',
        );
        await repository.save(removed);
        drive.seed(
          'file',
          'daily-sync-v2-event-merge.json',
          remote(updated: '2026-09-14T00:00:00Z'),
        );
        await service.syncPendingChangesNow();
        expect(await repository.findById('merge'), isNull);
        expect(drive.payload('file')['event'], isNull);
        expect((drive.payload('file')['deletion'] as Map).keys.toSet(), {
          'id',
          'deletedAt',
        });
        expect(await service.hasPendingChanges(), isFalse);
        await repository.save(local());
        await service.checkForRemoteChangesNow();
        expect(await repository.findById('merge'), isNull);
      },
    );

    test(
      'settings merge different fields on restore instead of skipping pending data',
      () async {
        await settings.save(
          settings.load().copyWith(
            themeMode: AppThemeMode.dark,
            widgetHideTitles: true,
          ),
        );
        final remoteDoc = const SettingsSyncDocument().recordChanges(
          before: {'weekStartsOnMonday': false},
          after: {'weekStartsOnMonday': true},
          changedAt: DateTime.utc(2026, 9, 15, 1),
          deviceId: 'remote',
        );
        drive.seed('settings', 'daily-sync-v2-settings.json', {
          'settings': {'weekStartsOnMonday': true},
          'fieldRevisions': remoteDoc.toJson(),
        });
        await service.syncPendingChangesNow(restoreAfterBackup: true);
        expect(settings.load().themeMode, AppThemeMode.dark);
        expect(settings.load().weekStartsOnMonday, isTrue);
        expect(settings.hasPendingSettingsSync, isFalse);
        // A choice of this device: neither replaced nor uploaded (#1363).
        expect(settings.load().widgetHideTitles, isTrue);
        expect(
          drive.payload('settings')['settings'] as Map,
          isNot(contains('widgetHideTitles')),
        );
        expect(
          (drive.payload('settings')['settings'] as Map)['themeMode'],
          'dark',
        );
        expect(
          (drive.payload('settings')['settings'] as Map)['weekStartsOnMonday'],
          isTrue,
        );
      },
    );

    test('settings conditional retry merges a concurrent field edit', () async {
      await settings.save(
        settings.load().copyWith(themeMode: AppThemeMode.dark),
      );
      drive.seed('settings', 'daily-sync-v2-settings.json', {'settings': {}});
      drive.beforeWrite = () {
        final doc = const SettingsSyncDocument().recordChanges(
          before: {'weekStartsOnMonday': false},
          after: {'weekStartsOnMonday': true},
          changedAt: DateTime.utc(2026, 9, 15, 1),
          deviceId: 'remote',
        );
        drive.seed('settings', 'daily-sync-v2-settings.json', {
          'settings': {'weekStartsOnMonday': true},
          'fieldRevisions': doc.toJson(),
        });
      };
      await service.syncPendingChangesNow(restoreAfterBackup: true);
      expect(drive.preconditionFailures, 1);
      expect(settings.load().themeMode, AppThemeMode.dark);
      expect(settings.load().weekStartsOnMonday, isTrue);
      expect(await service.hasPendingChanges(), isFalse);
    });
  });
}

class _VersionedDrive {
  final files =
      <String, ({String name, Map<String, Object?> data, int version})>{};
  bool reverseOrder = false;
  bool invalidChecksum = false;
  // Real Drive lists md5Checksum; older fixtures here model a listing without.
  bool listChecksums = false;
  String checksum(String id) =>
      md5.convert(utf8.encode(jsonEncode(files[id]!.data))).toString();
  FutureOr<void> Function()? beforeWrite;
  FutureOr<http.Response?> Function(http.Request)? requestOverride;
  int preconditionFailures = 0;
  int writes = 0;
  final requests = <http.Request>[];
  final changes = <String>[];
  // Real Drive splits the change feed into pages; null keeps one page.
  int? changesPageSize;
  // Changes reported as removed, as Drive does for deleted or lost files.
  final removedChanges = <int>{};
  void reportRemoved(String id) {
    removedChanges.add(changes.length);
    changes.add(id);
  }

  void seed(String id, String name, Map<String, Object?> data) {
    changes.add(id);
    files[id] = (
      name: name,
      data: data,
      version: (files[id]?.version ?? 0) + 1,
    );
  }

  Map<String, Object?> payload(String id) => files[id]!.data;
  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    final overridden = await requestOverride?.call(request);
    if (overridden != null) return overridden;
    final path = request.url.path, id = request.url.pathSegments.last;
    if (path == '/drive/v3/changes/startPageToken') {
      return _jsonResponse({'startPageToken': '${changes.length}'});
    }
    if (path == '/drive/v3/changes') {
      final since = int.parse(request.url.queryParameters['pageToken']!);
      final end = changesPageSize == null
          ? changes.length
          : (since + changesPageSize!).clamp(since, changes.length);
      return _jsonResponse({
        if (end < changes.length)
          'nextPageToken': '$end'
        else
          'newStartPageToken': '${changes.length}',
        'changes': [
          for (var index = since; index < end; index++)
            {
              'fileId': changes[index],
              'removed': removedChanges.contains(index),
              'file': {
                'id': changes[index],
                'name': files[changes[index]]!.name,
              },
            },
        ],
      });
    }
    if (request.method == 'GET' && path == '/drive/v3/files') {
      final q = request.url.queryParameters['q'] ?? '';
      var entries = files.entries.where(
        (e) =>
            q.contains(e.value.name) ||
            (q.contains("name contains 'daily-sync-v2-event-'") &&
                e.value.name.startsWith('daily-sync-v2-event-')),
      );
      if (reverseOrder) entries = entries.toList().reversed;
      return _driveFiles([
        for (final entry in entries)
          {
            'id': entry.key,
            'name': entry.value.name,
            if (listChecksums) 'md5Checksum': checksum(entry.key),
          },
      ]);
    }
    if (request.method == 'GET' && path.startsWith('/drive/v3/files/')) {
      return _jsonResponse(files[id]!.data);
    }
    if (request.method == 'GET' && path.startsWith('/drive/v2/files/')) {
      return _jsonResponse({
        'etag': '"${files[id]!.version}"',
        'md5Checksum': invalidChecksum
            ? 'invalid'
            : md5.convert(utf8.encode(jsonEncode(files[id]!.data))).toString(),
      });
    }
    if (request.method == 'PUT') {
      final action = beforeWrite;
      beforeWrite = null;
      await action?.call();
      if (request.headers['if-match'] != '"${files[id]!.version}"') {
        preconditionFailures++;
        return http.Response('', 412);
      }
      writes++;
      seed(
        id,
        files[id]!.name,
        jsonDecode(request.body) as Map<String, Object?>,
      );
      return _jsonResponse({
        'id': id,
        if (listChecksums) 'md5Checksum': checksum(id),
      });
    }
    if (request.method == 'POST') {
      final boundary = request.headers['content-type']!.split('boundary=').last;
      final jsonParts = request.body
          .split('--$boundary')
          .where((p) => p.contains('\r\n\r\n'))
          .map(
            (p) =>
                jsonDecode(p.substring(p.indexOf('\r\n\r\n') + 4).trim())
                    as Map<String, Object?>,
          )
          .toList();
      final key = 'created-${files.length}';
      seed(key, jsonParts.first['name'] as String, jsonParts.last);
      writes++;
      return _jsonResponse({
        'id': key,
        if (listChecksums) 'md5Checksum': checksum(key),
      });
    }
    return http.Response('Unexpected request: $request', 500);
  }
}
