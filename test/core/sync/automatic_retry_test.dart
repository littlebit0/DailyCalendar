import 'dart:async';
import 'dart:io';

import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';

class _Notifications extends Fake implements NotificationService {}

/// #1317: each kind of sync has its own automatic retries.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const email = 'a@example.com';
  const quick = Duration(milliseconds: 5);

  late FakeAppDataDrive drive;
  late DriftEventRepository events;
  late GoogleDriveSyncService service;
  late int running;
  // Requests Drive refuses, by what they do.
  late bool failChecks;
  late bool failUploads;
  Object? uploadError;
  late int checks;
  late int uploads;

  Future<void> start(List<Duration> retryDelays) async {
    SharedPreferences.setMockInitialValues({'deviceId': 'device'});
    FlutterSecureStorage.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    running = checks = uploads = 0;
    failChecks = failUploads = false;
    uploadError = null;
    drive = FakeAppDataDrive()
      ..intercept = (request) async {
        expect(++running, 1, reason: 'two syncs must never run at once');
        await Future<void>.delayed(Duration.zero);
        running--;
        if (request.url.path.startsWith('/drive/v3/changes')) {
          checks++;
          if (failChecks) return http.Response('', 503);
        }
        if (request.method == 'POST') {
          uploads++;
          if (uploadError case final error?) throw error;
          if (failUploads) return http.Response('', 503);
        }
        return null;
      };
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    events = DriftEventRepository(database);
    service = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: FakeGoogleAuth(email),
      eventRepository: events,
      notificationService: _Notifications(),
      settingsRepository: settings,
      httpClient: MockClient(drive.handle),
      changeSyncDelay: Duration.zero,
      automaticRetryDelays: retryDelays,
    );
    addTearDown(() async {
      await service.stop();
      service.dispose();
      await database.close();
    });
    await settings.saveGoogleAccount(const GoogleAccount(email: email));
    await service.startListeningOnly(flushPendingChanges: false);
  }

  Future<void> save(String id) async {
    final event = CalendarEvent(
      id: id,
      title: id,
      startAt: DateTime(2026, 12, 10, 9),
      endAt: DateTime(2026, 12, 10, 10),
      allDay: false,
      colorValue: 0xff2563eb,
      category: EventCategory.basic,
      createdAt: DateTime.utc(2026, 12),
      updatedAt: DateTime.utc(2026, 12),
      syncStatus: 'pending',
    );
    await events.save(event);
    await service.queueEventUpsert(event);
  }

  Future<void> until(bool Function() done, String what) async {
    for (var i = 0; i < 400; i++) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail('never happened: $what');
  }

  /// Long enough for every short retry to have run.
  Future<void> settled() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await service.whenIdle();
  }

  bool onDrive(String id) => drive.names.contains(eventDriveFile(id));
  Future<void> check() => expectLater(
    service.checkForRemoteChangesNow(),
    throwsA(isA<GoogleDriveSyncException>()),
  );

  test('an upload is retried after an offline start used up the retries of '
      'the change check', () async {
    await start(const [quick, quick, quick]);
    failChecks = true;
    await check();
    await settled();
    expect(checks, 4, reason: 'the first check and three retries');

    failChecks = false;
    await save('A');
    await until(() => onDrive('A'), 'A uploaded');
    failUploads = true;
    await save('B');
    await until(() => uploads == 2, 'B refused');
    failUploads = false;
    await until(() => onDrive('B'), 'B retried');
    await service.whenIdle();
    expect(await service.hasPendingChanges(), isFalse);
  });

  test('a failed upload is retried while a check waits for its retry, and '
      'neither kind retries more than three times', () async {
    await start(const [quick, quick, quick]);
    failChecks = failUploads = true;
    await check();
    await save('A');
    await settled();
    expect(checks, 4);
    expect(uploads, 4);
    expect(onDrive('A'), isFalse);
  });

  test('a check that succeeds leaves the upload retry waiting', () async {
    await start(const [Duration(milliseconds: 300)]);
    failUploads = true;
    await save('A');
    await until(() => uploads == 1, 'A refused');
    await service.whenIdle();
    failUploads = false;
    await service.checkForRemoteChangesNow();
    expect(onDrive('A'), isFalse);
    await until(() => onDrive('A'), 'A retried');
  });

  test('uploading a later event leaves the retry of the earlier one '
      'waiting', () async {
    await start(const [Duration(milliseconds: 300)]);
    failUploads = true;
    await save('A');
    await until(() => uploads == 1, 'A refused');
    await service.whenIdle();
    failUploads = false;
    await save('B');
    await until(() => onDrive('B'), 'B uploaded');
    expect(onDrive('A'), isFalse);
    await until(() => onDrive('A'), 'A retried');
  });

  group('what failed decides about a retry, not how it is worded (#1321)', () {
    final address = Uri.parse(
      'https://www.googleapis.com/drive/v3/files?q=secret-event-id',
    );
    final cases = <(String, Object, bool, String)>[
      (
        'a connection closed before the response',
        http.ClientException(
          'Connection closed before full header was received',
          address,
        ),
        true,
        '네트워크 연결을 확인한 뒤 다시 시도해 주세요.',
      ),
      (
        'a broken TLS handshake',
        const HandshakeException('Connection terminated during handshake'),
        true,
        '네트워크 연결을 확인한 뒤 다시 시도해 주세요.',
      ),
      (
        'a lost socket',
        const SocketException('Connection reset by peer'),
        true,
        '네트워크 연결을 확인한 뒤 다시 시도해 주세요.',
      ),
      (
        'a timeout',
        TimeoutException('secret-event-id'),
        true,
        '네트워크 연결이 느려서 마치지 못했어요. 연결을 확인한 뒤 다시 시도해 주세요.',
      ),
      (
        'an unknown error that mentions the network',
        StateError('network socket failure for $address'),
        false,
        '동기화를 마치지 못했어요. 잠시 후 다시 시도해 주세요.',
      ),
      (
        'a local file error',
        const FileSystemException('network drive', '/secret-event-id'),
        false,
        '동기화를 마치지 못했어요. 잠시 후 다시 시도해 주세요.',
      ),
      (
        'a retryable sync error with any wording',
        const GoogleDriveSyncException('아무 문구', retryable: true),
        true,
        '아무 문구',
      ),
      (
        'a final sync error worded like a retryable one',
        const GoogleDriveSyncException('잠시 불안정해요. network 동시에 변경된'),
        false,
        '잠시 불안정해요. network 동시에 변경된',
      ),
    ];
    for (final (name, error, retried, message) in cases) {
      test('$name: retried=$retried', () async {
        await start(const [quick, quick, quick]);
        final reported = <Object>[];
        service.onSyncFailure = (error, _) => reported.add(error);
        uploadError = error;
        await save('A');
        await settled();
        expect(uploads, retried ? 4 : 1);
        final status = service.statusNotifier.value;
        expect(status.error, message);
        // The error report still gets the original.
        expect(reported.toSet(), {error});
        // Nothing is lost either way.
        expect(await service.hasPendingChanges(), isTrue);
      });
    }

    for (final (name, response, retried) in [
      ('a server error', http.Response('', 503), true),
      (
        'missing permission',
        http.Response('{"error":"insufficientPermissions"}', 403),
        false,
      ),
      (
        'a full Drive',
        http.Response('{"error":"storageQuotaExceeded"}', 403),
        false,
      ),
      ('a rejected login', http.Response('', 401), false),
    ]) {
      test('$name from Drive: retried=$retried', () async {
        await start(const [quick, quick, quick]);
        final handle = drive.intercept!;
        drive.intercept = (request) async {
          final failure = await handle(request);
          return request.method == 'POST' ? response : failure;
        };
        await save('A');
        await settled();
        expect(uploads, retried ? 4 : 1);
      });
    }

    test('a full Drive says so, and the change goes up once there is space '
        '(#1340)', () async {
      await start(const []);
      final handle = drive.intercept!;
      var full = true;
      drive.intercept = (request) async {
        final failure = await handle(request);
        return full && request.method == 'POST'
            ? http.Response('{"error":"storageQuotaExceeded"}', 403)
            : failure;
      };
      await save('A');
      await settled();
      final status = service.statusNotifier.value;
      expect(status.error, contains('저장 공간이 부족해요'));
      expect(status.reconnectRequired, isFalse);
      for (final locale in const [
        Locale('en'),
        Locale('ja'),
        Locale('zh', 'TW'),
      ]) {
        expect(
          AppLocalizations(locale).text(status.error!),
          isNot(status.error),
        );
      }
      expect(await service.hasPendingChanges(), isTrue);

      full = false;
      await service.syncPendingChangesNow(restoreAfterBackup: true);
      expect(onDrive('A'), isTrue);
      expect(await service.hasPendingChanges(), isFalse);
    });
  });

  test('a retry that finds everything uploaded already gives the next '
      'failure its retries back', () async {
    await start(const [Duration(milliseconds: 100)]);
    failUploads = true;
    await save('A');
    await until(() => uploads == 1, 'A refused');
    await service.whenIdle();
    failUploads = false;
    await save('A');
    await until(() => onDrive('A'), 'A uploaded before its retry');
    // The retry runs and has nothing to send.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await service.whenIdle();
    expect(await service.hasPendingChanges(), isFalse);

    failUploads = true;
    final before = uploads;
    await save('B');
    await until(() => uploads == before + 1, 'B refused');
    failUploads = false;
    await until(() => onDrive('B'), 'B retried');
  });
}
