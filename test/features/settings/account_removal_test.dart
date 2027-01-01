import 'dart:async';
import 'dart:io';

import 'package:daily/core/alarms/alarm_service.dart';
import 'package:daily/core/auth/account_removal.dart';
import 'package:daily/core/auth/apple_account.dart';
import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_controller.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/widgets/lock_screen_wallpaper_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:daily/features/friends/application/friends_service.dart';
import 'package:daily/features/friends/data/friends_api.dart';
import 'package:daily/features/settings/application/account_removal_service.dart';
import 'package:daily/features/settings/application/device_cleanup.dart';
import 'package:daily/features/settings/presentation/interrupted_removal_gate.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_app_data_drive.dart';
import '../../support/fake_friend_server.dart';

const _email = 'a@example.com';

/// Called at each named step; throw to cut the action off there, or wait.
typedef _Hook = Future<void> Function(String step);

class _Auth extends FakeGoogleAuth {
  _Auth(this.hook) : super(_email);
  final _Hook hook;
  var revocable = true;
  final revoked = <String?>[];
  @override
  Future<bool> revokeAccess(Map<String, String> authorization) async {
    await hook('revoke');
    revoked.add(authorization['Authorization']);
    return revocable;
  }

  @override
  Future<GoogleDriveAccount?> connectToDrive() async {
    await hook('google sign-in');
    email = _email;
    return currentAccount;
  }

  @override
  Future<void> signOut() async {
    await hook('google sign-out');
    await super.signOut();
  }
}

class _Apple extends AppleSignInService {
  _Apple(this.hook, SettingsRepository settings)
    : super(
        settingsRepository: settings,
        targetPlatform: TargetPlatform.android,
      );
  final _Hook hook;
  @override
  Future<void> signOut() async {
    await hook('apple sign-out');
    await super.signOut();
  }
}

class _Alarms extends UnsupportedAlarmService {
  _Alarms(this.hook);
  final _Hook hook;
  @override
  Future<void> cancelAllEventAlarms() => hook('alarms');
}

class _Notifications implements NotificationService {
  _Notifications(this.onCancel);
  final VoidCallback onCancel;
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #cancelEventReminder) onCancel();
    return Future<void>.value();
  }
}

class _Events extends DriftEventRepository {
  _Events(super.database, this.hook);
  final _Hook hook;
  @override
  Future<void> clearAll() async {
    await hook('before events');
    await super.clearAll();
    await hook('after events');
  }
}

class _Settings extends SettingsRepository {
  _Settings(this.hook, {required super.preferences});
  final _Hook hook;
  var resetting = false;

  @override
  Future<void> resetAll() async {
    resetting = true;
    try {
      await hook('settings');
      await super.resetAll();
    } finally {
      resetting = false;
    }
  }

  @override
  Future<void> clearDriveChangePageToken() async {
    await hook(resetting ? 'cursor in reset' : 'cursor');
    await super.clearDriveChangePageToken();
  }

  @override
  Future<void> saveNotificationCleanupJournal(String? value) async {
    await hook('reminders');
    await super.saveNotificationCleanupJournal(value);
  }

  @override
  Future<void> setDeviceSecretCleanupPending(bool pending) async {
    await hook('secret mark');
    await super.setDeviceSecretCleanupPending(pending);
  }

  @override
  Future<void> deleteDailyAccount() async {
    await hook('account in reset');
    await super.deleteDailyAccount();
  }

  @override
  Future<void> deleteGoogleAccount() async {
    await hook('unlink');
    await super.deleteGoogleAccount();
  }

  @override
  Future<void> saveAccountRemoval(AccountRemoval? removal) async {
    await hook(removal == null ? 'forget record' : 'record');
    await super.saveAccountRemoval(removal);
  }
}

class _Lms extends Fake implements LmsController {
  _Lms(this.onForget);
  final VoidCallback onForget;
  @override
  Future<void> forgetLocalSecrets() async => onForget();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAppDataDrive drive;
  late SharedPreferences preferences;
  late AppDatabase database;
  late _Hook hook;
  late _Auth auth;
  late _Settings settings;
  late _Events events;
  late GoogleDriveSyncService sync;
  late AccountRemovalService removal;
  late int cancelledReminders;
  late int changes;
  late List<Duration> retryDelays;
  late List<bool> deleted;
  late List<String?> premium;
  late NotificationService notifications;
  late AlarmService alarms;
  late AppleSignInService apple;
  FriendsService? friends;

  /// A new process on the same phone: storage stays, objects do not.
  void start({bool signedIn = true}) {
    Future<void> run(String step) => hook(step);
    auth = _Auth(run);
    if (!signedIn) auth.email = null;
    settings = _Settings(run, preferences: preferences);
    events = _Events(database, run);
    notifications = _Notifications(() => cancelledReminders++);
    alarms = _Alarms(run);
    apple = _Apple(run, settings);
    sync = GoogleDriveSyncService(
      driveRequestDelay: Duration.zero,
      authService: auth,
      eventRepository: events,
      notificationService: notifications,
      settingsRepository: settings,
      httpClient: MockClient((request) async {
        if (request.method == 'DELETE') await hook('drive');
        return drive.handle(request);
      }),
      changeSyncDelay: const Duration(days: 1),
      automaticRetryDelays: retryDelays,
    );
    removal = AccountRemovalService(
      settings: settings,
      events: events,
      sync: sync,
      googleAuth: auth,
      appleSignIn: apple,
      notifications: notifications,
      alarms: alarms,
      friends: friends,
      onChanged: () => changes++,
      onDeleted: ({required hadAccount}) => deleted.add(hadAccount),
      deletePremium: (headers) async {
        await hook('premium');
        premium.add(headers['Authorization']);
      },
    );
  }

  Future<void> stop() async {
    await sync.stop();
    sync.dispose();
    removal.dispose();
  }

  Future<void> restart({bool signedIn = true}) async {
    await stop();
    start(signedIn: signedIn);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'deviceId': 'device',
      'onboardingCompleted': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Daily',
      packageName: 'daily',
      version: '4.3.1',
      buildNumber: '431',
      buildSignature: '',
    );
    preferences = await SharedPreferences.getInstance();
    database = AppDatabase.forTesting(NativeDatabase.memory());
    drive = FakeAppDataDrive();
    hook = (_) async {};
    cancelledReminders = 0;
    changes = 0;
    retryDelays = const [];
    deleted = [];
    premium = [];
    start();
  });

  tearDown(() async {
    hook = (_) async {};
    debugDefaultTargetPlatformOverride = null;
    await stop();
    await database.close();
  });

  Future<void> connect() async {
    auth.email = _email;
    await settings.saveGoogleAccount(const GoogleAccount(email: _email));
    await sync.startListeningOnly(flushPendingChanges: false);
    await sync.syncPendingChangesNow(restoreAfterBackup: true);
  }

  CalendarEvent event(String id) => CalendarEvent(
    id: id,
    title: id,
    startAt: DateTime(2026, 9, 17, 9),
    endAt: DateTime(2026, 9, 17, 10),
    allDay: false,
    colorValue: 0xff2563eb,
    category: EventCategory.basic,
    createdAt: DateTime.utc(2026, 9, 1),
    updatedAt: DateTime.utc(2026, 9, 1),
    syncStatus: 'pending',
  );

  /// Everything is backed up, so nothing is pending any more.
  Future<void> seedAndSync() async {
    await connect();
    await events.save(event('one'));
    await events.save(event('two'));
    await settings.timetableStore.createTerm(
      2026,
      '2',
      period: TimetablePeriod(
        start: DateTime(2026, 9, 1),
        end: DateTime(2026, 12, 21),
      ),
    );
    await settings.imogiStore.add('우산');
    await settings.eventTemplates.save(
      EventTemplate(
        id: 'workout',
        name: '저녁 운동',
        title: '운동',
        startMinutes: 19 * 60,
        endMinutes: 20 * 60,
        categoryId: EventCategory.basic.id,
        reminderMinutesBeforeList: const [10],
      ),
    );
    await settings.save(settings.load().copyWith(themeMode: AppThemeMode.dark));
    await sync.syncPendingChangesNow(restoreAfterBackup: true);
    expect(await sync.hasPendingChanges(), isFalse);
  }

  final everything = {
    settingsDriveFile,
    timetableDriveFile,
    imogiDriveFile,
    templatesDriveFile,
    eventDriveFile('one'),
    eventDriveFile('two'),
  };

  Future<Set<String>> eventIds() async => {
    for (final event in await events.allEventsForSync()) event.id,
  };

  Future<void> expectDevice({required bool data}) async {
    expect(await eventIds(), data ? {'one', 'two'} : isEmpty);
    expect(settings.timetableStore.terms, data ? isNotEmpty : isEmpty);
    expect(settings.imogiStore.items, hasLength(data ? 1 : 0));
    // Templates are kept per account, so they are hidden while unlinked.
    final linked = settings.dailyAccount()?.googleAccount != null;
    expect(
      settings.eventTemplates.templates,
      hasLength(data && linked ? 1 : 0),
    );
    expect(settings.load().themeMode == AppThemeMode.dark, data);
  }

  Future<void> cutOffAt(String step, {int time = 1}) async {
    var seen = 0;
    hook = (current) async {
      if (current == step && ++seen == time) throw StateError('cut off');
    };
  }

  void failWallpaper() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          LockScreenWallpaperService.channel,
          (_) async => throw PlatformException(code: 'reset'),
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(LockScreenWallpaperService.channel, null),
    );
  }

  Future<void> cutOff(String step) async {
    if (step == 'wallpaper') {
      failWallpaper();
    } else if (step == 'drive, third file') {
      await cutOffAt('drive', time: 3);
    } else {
      await cutOffAt(step);
    }
  }

  void repair() {
    hook = (_) async {};
    debugDefaultTargetPlatformOverride = null;
  }

  const deleteSteps = [
    'drive',
    'drive, third file',
    'alarms',
    'before events',
    'after events',
    'wallpaper',
    'cursor in reset',
    'account in reset',
    'forget record',
  ];

  for (final step in deleteSteps) {
    test('a withdrawal cut off at "$step" asks on the next start, and resuming '
        'deletes everything (#1514)', () async {
      await seedAndSync();
      await cutOff(step);
      await expectLater(removal.deleteAccount(), throwsA(anything));
      expect(deleted, isEmpty);
      // The app may also stay open, so it must ask right away.
      expect(removal.interrupted.value?.kind, AccountRemovalKind.delete);

      repair();
      await restart();
      expect(removal.interrupted.value?.kind, AccountRemovalKind.delete);
      expect(removal.secretCleanupDue, isTrue);
      await removal.settle();
      expect(removal.interrupted.value?.kind, AccountRemovalKind.delete);

      // Until it is answered, nothing goes back to Drive or looks finished.
      final before = drive.names;
      await expectLater(
        sync.syncPendingChangesNow(restoreAfterBackup: true),
        throwsA(isA<GoogleDriveSyncException>()),
      );
      expect(drive.names, before);
      expect(sync.statusNotifier.value.error, isNotNull);
      expect(sync.statusNotifier.value.message, isNot(contains('완료')));
      expect(await sync.hasPendingChanges(), isTrue);

      await removal.resume();
      expect(deleted, [true]);
      expect(drive.names, isEmpty);
      await expectDevice(data: false);
      expect(settings.dailyAccount(), isNull);
      expect(auth.email, isNull);
      expect(settings.accountRemoval, isNull);
      expect(removal.interrupted.value, isNull);
      expect(settings.deviceSecretCleanupPending, isTrue);
    });

    test('keeping the app after a withdrawal cut off at "$step" uploads '
        'everything left on this device (#1514)', () async {
      await seedAndSync();
      await cutOff(step);
      await expectLater(removal.deleteAccount(), throwsA(anything));
      repair();
      await restart();
      final linked = settings.dailyAccount()?.googleAccount != null;
      final left = {
        for (final id in await eventIds()) eventDriveFile(id),
        if (settings.timetableStore.terms.isNotEmpty) timetableDriveFile,
        if (settings.imogiStore.items.isNotEmpty) imogiDriveFile,
        if (settings.eventTemplates.templates.isNotEmpty) templatesDriveFile,
      };

      await removal.keepUsing();
      expect(settings.accountRemoval, isNull);
      expect(removal.interrupted.value, isNull);
      expect(settings.deviceSecretCleanupPending, isFalse);
      if (linked) await sync.syncPendingChangesNow(restoreAfterBackup: true);
      expect(drive.names, containsAll(left));
      if (step.startsWith('drive') || step == 'alarms') {
        expect(drive.names, everything);
        await expectDevice(data: true);
      }
      expect(sync.statusNotifier.value.error, isNull);
      expect(await sync.hasPendingChanges(), isFalse);
    });
  }

  test('keeping the app uploads the deletions Drive lost, so another device '
      'cannot bring old events back (#1514)', () async {
    await seedAndSync();
    // A past event leaves only a deletion record; a future one keeps its row.
    await events.save(event('past'));
    await events.save(
      event('future').copyWith(
        startAt: DateTime(2099, 1, 1, 9),
        endAt: DateTime(2099, 1, 1, 10),
      ),
    );
    await sync.syncPendingChangesNow();
    await events.delete('past');
    await events.delete('future');
    await sync.syncPendingChangesNow();
    final names = {
      ...everything,
      eventDriveFile('past'),
      eventDriveFile('future'),
    };
    expect(drive.names, names);
    expect(await sync.hasPendingChanges(), isFalse);
    expect((await events.deletionRecords()).map((e) => e.id), ['past']);
    expect((await events.findById('future'))?.isDeleted, isTrue);
    final deleted = {
      for (final id in ['past', 'future'])
        id: drive.payload(eventDriveFile(id)),
    };

    await cutOffAt('alarms');
    await expectLater(removal.deleteAccount(), throwsA(anything));
    expect(drive.names, isEmpty);
    repair();
    await restart();
    await removal.keepUsing();
    await sync.syncPendingChangesNow(restoreAfterBackup: true);
    expect(drive.names, names);
    for (final id in deleted.keys) {
      final file = drive.payload(eventDriveFile(id));
      expect(file['event'], deleted[id]!['event']);
      expect(file['deletion'], deleted[id]!['deletion']);
    }
    expect(await sync.hasPendingChanges(), isFalse);
  });

  test('keeping the app while Drive is unreachable leaves everything pending, '
      'so a logout warns (#1514)', () async {
    await seedAndSync();
    await cutOffAt('drive', time: 3);
    await expectLater(removal.deleteAccount(), throwsA(anything));
    repair();
    await restart();
    drive.intercept = (_) => http.Response('', 503);
    await removal.keepUsing();
    await expectLater(sync.syncPendingChangesNow(), throwsA(anything));
    expect(await sync.hasPendingChanges(), isTrue);
    drive.intercept = null;
    await sync.syncPendingChangesNow(restoreAfterBackup: true);
    expect(drive.names, everything);
  });

  test('a withdrawal that cannot start on Drive changes nothing and asks '
      'nothing (#847, #1514)', () async {
    await seedAndSync();
    drive.intercept = (_) => http.Response('', 503);
    await expectLater(removal.deleteAccount(), throwsA(anything));
    drive.intercept = null;
    expect(removal.interrupted.value, isNull);
    expect(settings.accountRemoval, isNull);
    expect(settings.deviceSecretCleanupPending, isFalse);
    expect(cancelledReminders, 0);
    expect(drive.names, everything);
    await expectDevice(data: true);
  });

  for (final step in ['google sign-out', 'apple sign-out']) {
    test('a withdrawal finishes when the $step fails (#1413)', () async {
      await seedAndSync();
      await settings.saveAppleAccount(
        const AppleAccount(userIdentifier: 'apple-user'),
      );
      var failed = false;
      hook = (current) async {
        if (current != step) return;
        failed = true;
        throw PlatformException(code: 'sign-out');
      };
      await removal.deleteAccount();
      expect(failed, isTrue);
      expect(drive.names, isEmpty);
      await expectDevice(data: false);
      expect(settings.dailyAccount(), isNull);
      // The app shows the state after a reset and has nothing to ask.
      expect(changes, 1);
      expect(settings.accountRemoval, isNull);
      expect(removal.interrupted.value, isNull);
      // The app root deletes the school logins now, or on the next start.
      expect(removal.secretCleanupDue, isTrue);
      repair();
      await restart();
      expect(removal.interrupted.value, isNull);
      expect(removal.secretCleanupDue, isTrue);
    });
  }

  test('a failed Drive deletion keeps the events and their reminders '
      '(#847, #1514)', () async {
    await seedAndSync();
    await cutOffAt('drive');
    await expectLater(removal.deleteAccount(), throwsA(anything));
    expect(cancelledReminders, 0);
    await expectDevice(data: true);
  });

  group('while the Drive backup is deleted (#1319)', () {
    const retry = Duration(milliseconds: 20);
    const wait = Duration(milliseconds: 100);
    final removals = {
      'withdrawal': () => removal.deleteAccount(),
      'unlinking': () => removal.disconnectGoogle(deleteBackup: true),
    };

    bool isBackupListing(http.Request request) =>
        request.method == 'GET' &&
        (request.url.queryParameters['q'] ?? '').contains(
          "name contains 'daily-sync-v2-'",
        );

    /// An event whose upload failed, with its retry timer running.
    Future<void> failOneUpload() async {
      retryDelays = const [retry];
      await restart();
      await seedAndSync();
      await events.save(event('three'));
      drive.intercept = (_) => http.Response('', 503);
      await expectLater(sync.syncPendingChangesNow(), throwsA(anything));
      drive.intercept = null;
    }

    for (final MapEntry(key: name, value: remove) in removals.entries) {
      test('$name: neither a waiting retry nor going to the background '
          'uploads', () async {
        await failOneUpload();
        final uploads = drive.writes.length;
        Future<void> leaveApp() async {
          unawaited(sync.syncPendingChangesNow().catchError((_) {}));
          await Future<void>.delayed(wait);
        }

        // The listing is answered late: a file uploaded meanwhile would not be
        // in it, and would stay on Drive.
        drive.intercept = (request) async {
          if (!isBackupListing(request)) return null;
          drive.intercept = null;
          final listed = await drive.handle(request);
          await leaveApp();
          return listed;
        };
        hook = (step) async {
          if (step == 'drive' || step == 'google sign-out') await leaveApp();
        };
        await remove();
        await Future<void>.delayed(wait);
        expect(drive.names, isEmpty);
        expect(drive.writes, hasLength(uploads));
      });

      test('$name waits for the upload that is already running', () async {
        await seedAndSync();
        await events.save(event('three'));
        final uploading = Completer<void>();
        final answer = Completer<void>();
        final afterwards = <String>[];
        drive.intercept = (request) async {
          if (request.method == 'POST') {
            uploading.complete();
            await answer.future;
          } else if (uploading.isCompleted && !answer.isCompleted) {
            afterwards.add('${request.method} ${request.url.path}');
          }
          return null;
        };
        final upload = sync.syncPendingChangesNow();
        await uploading.future;
        final removed = remove();
        await Future<void>.delayed(wait);
        expect(afterwards, isEmpty);
        answer.complete();
        await upload;
        await removed;
        expect(drive.names, isEmpty);
      });

      test('$name that fails lets the pending change upload', () async {
        await failOneUpload();
        drive.intercept = (request) =>
            isBackupListing(request) ? http.Response('', 503) : null;
        await expectLater(remove(), throwsA(anything));
        await Future<void>.delayed(wait);
        await sync.whenIdle();
        expect(drive.names, contains(eventDriveFile('three')));
        expect(await sync.hasPendingChanges(), isFalse);
      });
    }
  });

  group('with a friend profile', () {
    late FakeFriendServer server;

    setUp(() async {
      server = FakeFriendServer();
      await seedAndSync();
      friends = FriendsService(
        api: FriendsApi(
          Uri.parse('https://friends.test'),
          httpClient: server.client,
        ),
        settings: settings,
        googleAuth: auth,
        appleSignIn: apple,
      );
      addTearDown(() => friends = null);
      removal.dispose();
      removal = AccountRemovalService(
        settings: settings,
        events: events,
        sync: sync,
        googleAuth: auth,
        appleSignIn: apple,
        notifications: notifications,
        alarms: alarms,
        friends: friends,
        onChanged: () => changes++,
      );
      await friends!.signIn(FriendSignIn.google);
    });

    test('a withdrawal deletes it before Google is revoked, and a failure '
        'there can be resumed', () async {
      server.failure = (503, 'try_again');
      await expectLater(removal.deleteAccount(), throwsA(anything));
      expect(settings.accountRemoval?.kind, AccountRemovalKind.delete);
      expect(removal.interrupted.value, isNotNull);
      expect(settings.dailyAccount(), isNotNull);
      expect(auth.revoked, isEmpty);

      server.failure = null;
      hook = (step) async {
        if (step == 'revoke') expect(server.profileExists, isFalse);
      };
      await removal.resume();
      expect(server.profileExists, isFalse);
      expect(auth.revoked, hasLength(1));
      expect(settings.accountRemoval, isNull);
      await expectDevice(data: false);
    });

    test('a logout ends the session but keeps the profile', () async {
      await removal.logout();
      expect(server.sessions, isEmpty);
      expect(server.profileExists, isTrue);
      await expectDevice(data: false);
    });
  });

  test('nothing is deleted when the record cannot be stored (#1514)', () async {
    await seedAndSync();
    await cutOffAt('record');
    await expectLater(removal.deleteAccount(), throwsA(anything));
    expect(drive.names, everything);
    await expectDevice(data: true);
    await cutOffAt('record');
    await expectLater(removal.logout(), throwsA(anything));
    await cutOffAt('record');
    await expectLater(
      removal.disconnectGoogle(deleteBackup: true),
      throwsA(anything),
    );
    expect(drive.names, everything);
    await expectDevice(data: true);
  });

  for (final step in ['drive', 'drive, third file', 'unlink']) {
    for (final resume in [true, false]) {
      test('unlinking cut off at "$step": ${resume ? 'resume' : 'keep using'} '
          '(#1514)', () async {
        await seedAndSync();
        await cutOff(step);
        await expectLater(
          removal.disconnectGoogle(deleteBackup: true),
          throwsA(anything),
        );
        repair();
        // Google is already signed out once the backup is gone.
        await restart(signedIn: step != 'unlink');
        await removal.settle();
        expect(removal.interrupted.value?.kind, AccountRemovalKind.disconnect);
        expect(removal.secretCleanupDue, isFalse);

        if (resume) {
          await removal.resume();
          expect(drive.names, isEmpty);
          expect(settings.dailyAccount()?.googleAccount, isNull);
        } else {
          await removal.keepUsing();
          if (step == 'unlink') auth.email = _email;
          await sync.syncPendingChangesNow(restoreAfterBackup: true);
          expect(drive.names, everything);
          expect(settings.dailyAccount()?.googleAccount, isNotNull);
        }
        expect(settings.accountRemoval, isNull);
        expect(removal.interrupted.value, isNull);
        await expectDevice(data: true);
      });
    }
  }

  test('unlinking cut off after the account is gone needs no answer '
      '(#1514)', () async {
    await seedAndSync();
    await cutOffAt('forget record');
    await expectLater(
      removal.disconnectGoogle(deleteBackup: true),
      throwsA(anything),
    );
    repair();
    await restart(signedIn: false);
    await removal.settle();
    expect(removal.interrupted.value, isNull);
    expect(settings.accountRemoval, isNull);
    await connect();
    expect(drive.names, everything);
  });

  for (final step in [
    'alarms',
    'before events',
    'after events',
    'wallpaper',
    'cursor in reset',
    'account in reset',
    'forget record',
  ]) {
    test('after a logout cut off at "$step" the same account gets everything '
        'back (#1514)', () async {
      await seedAndSync();
      await cutOff(step);
      await expectLater(removal.logout(), throwsA(anything));
      repair();
      await restart(signedIn: false);
      // It keeps the backup, so there is nothing to ask.
      expect(removal.interrupted.value, isNull);
      expect(removal.secretCleanupDue, isTrue);
      await removal.settle();
      expect(settings.accountRemoval, isNull);

      await connect();
      await expectDevice(data: true);
      expect(drive.names, everything);
    });
  }

  group('device cleanup (#1426)', () {
    // Both in the order they must run. A logout signs out first and forgets
    // the change cursor; a withdrawal revokes Google access and signs out last.
    const order = {
      AccountRemovalKind.logout: [
        'reminders',
        'alarms',
        'google sign-out',
        'apple sign-out',
        'cursor',
        'before events',
        'settings',
        'account in reset',
        'forget record',
      ],
      AccountRemovalKind.delete: [
        'reminders',
        'alarms',
        'before events',
        'settings',
        'account in reset',
        'revoke',
        'google sign-out',
        'apple sign-out',
        'forget record',
      ],
    };

    Future<void> remove(AccountRemovalKind kind, {VoidCallback? onLeft}) =>
        kind == AccountRemovalKind.logout
        ? removal.logout(onNotificationsLeft: onLeft)
        : removal.deleteAccount(onNotificationsLeft: onLeft);

    /// Runs [kind] with [failing] throwing, and returns the steps it reached.
    Future<List<String>> stepsOf(
      AccountRemovalKind kind, {
      String? failing,
      required bool finishes,
    }) async {
      final steps = <String>[];
      hook = (step) async {
        if (order[kind]!.contains(step) && !steps.contains(step)) {
          steps.add(step);
        }
        if (step == failing) throw StateError('cut off');
      };
      await expectLater(remove(kind), finishes ? completes : throwsA(anything));
      repair();
      return steps;
    }

    for (final MapEntry(key: kind, value: steps) in order.entries) {
      test('${kind.name} runs every step in order', () async {
        await seedAndSync();
        expect(await stepsOf(kind, finishes: true), steps);
        await expectDevice(data: false);
      });

      for (final (index, step) in steps.indexed) {
        // The real call never throws; it answers whether it worked (#1333).
        if (step == 'revoke') continue;
        final finishes = step.endsWith('sign-out');
        test('${kind.name} ${finishes ? 'goes on' : 'stops'} when "$step" '
            'fails', () async {
          await seedAndSync();
          expect(
            await stepsOf(kind, failing: step, finishes: finishes),
            finishes ? steps : steps.sublist(0, index + 1),
          );
          if (finishes) {
            await expectDevice(data: false);
            expect(settings.dailyAccount(), isNull);
            expect(settings.accountRemoval, isNull);
            expect(changes, 1);
          } else {
            bool failedBy(String last) => index <= steps.indexOf(last);
            expect(
              await eventIds(),
              failedBy('before events') ? {'one', 'two'} : isEmpty,
            );
            expect(
              settings.timetableStore.terms,
              failedBy('settings') ? isNotEmpty : isEmpty,
            );
            expect(
              settings.dailyAccount(),
              failedBy('account in reset') ? isNotNull : isNull,
            );
            expect(
              auth.email,
              failedBy('google sign-out') ? isNotNull : isNull,
            );
            // The record is what finishes or asks about it on the next start.
            expect(settings.accountRemoval?.kind, kind);
            expect(changes, 0);
          }
          // Only a withdrawal touches the backup.
          expect(
            drive.names,
            kind == AccountRemovalKind.logout ? everything : isEmpty,
          );
          expect(removal.secretCleanupDue, isTrue);
        });
      }

      test(
        '${kind.name} goes on and says so when a reminder is left',
        () async {
          await seedAndSync();
          notifications = _Notifications(() => throw StateError('cut off'));
          removal.dispose();
          removal = AccountRemovalService(
            settings: settings,
            events: events,
            sync: sync,
            googleAuth: auth,
            appleSignIn: apple,
            notifications: notifications,
            alarms: alarms,
            onChanged: () => changes++,
          );
          var left = 0;
          await remove(kind, onLeft: () => left++);
          expect(left, 1);
          expect(settings.notificationCleanupJournal, isNotNull);
          await expectDevice(data: false);
          expect(settings.accountRemoval, isNull);
        },
      );

      test('${kind.name} goes on when the secrets cannot be marked', () async {
        await seedAndSync();
        expect(
          await stepsOf(kind, failing: 'secret mark', finishes: true),
          steps,
        );
        await expectDevice(data: false);
        expect(settings.accountRemoval, isNull);
      });

      for (final failing in ['logins', 'copies', 'siri log', 'secret mark']) {
        test('after ${kind.name}, "$failing" that cannot be deleted leaves the '
            'rest deleted and is tried again', () async {
          await seedAndSync();
          await remove(kind);
          expect(removal.secretCleanupDue, isTrue);

          debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
          const channel = MethodChannel('daily/siri_logs');
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          final directory = await Directory.systemTemp.createTemp('daily-');
          addTearDown(() => directory.delete(recursive: true));
          final tried = <String>[];
          var broken = true;
          void attempt(String store) {
            tried.add(store);
            if (broken && store == failing) throw StateError('cut off');
          }

          hook = (step) async {
            if (broken && step == failing) throw StateError('cut off');
          };
          messenger.setMockMethodCallHandler(channel, (_) async {
            attempt('siri log');
            return null;
          });
          Future<bool> clear() => clearDeviceSecretsAndLogs(
            settings,
            _Lms(() => attempt('logins')),
            () async {
              attempt('copies');
              return File('${directory.path}/daily.sqlite');
            },
          );

          expect(await clear(), isFalse);
          expect(tried, ['logins', 'copies', 'siri log']);
          await restart(signedIn: false);
          expect(removal.secretCleanupDue, isTrue);

          broken = false;
          expect(await clear(), isTrue);
          expect(tried, hasLength(6));
          expect(removal.secretCleanupDue, isFalse);
        });
      }
    }
  });

  // ---- Screens ----

  // The database answers outside the fake clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  late ProviderContainer container;

  Widget app({required bool page}) => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      key: ValueKey(page),
      locale: const Locale('ko'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => InterruptedRemovalGate(child: child!),
      home: page
          ? Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SettingsPage.account(),
                  ),
                ),
                child: const Text('열기'),
              ),
            )
          : const SizedBox(),
    ),
  );

  Future<void> openAccount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        eventRepositoryProvider.overrideWithValue(events),
        notificationServiceProvider.overrideWithValue(notifications),
        alarmServiceProvider.overrideWithValue(alarms),
        googleDriveAuthServiceProvider.overrideWithValue(auth),
        googleDriveSyncServiceProvider.overrideWithValue(sync),
        appleSignInServiceProvider.overrideWithValue(apple),
        friendsServiceProvider.overrideWithValue(friends),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(app(page: true));
    await tester.tap(find.text('열기'));
    await settle(tester);
  }

  /// Holds the running action at [step] until the returned future is completed.
  Completer<void> holdAt(String step) {
    final release = Completer<void>();
    hook = (current) async {
      if (current == step) await release.future;
    };
    return release;
  }

  Future<void> press(WidgetTester tester, String action) async {
    final (button, confirm) = switch (action) {
      'withdraw' => ('Daily 계정 탈퇴', 'Daily 계정 탈퇴'),
      'logout' => ('로그아웃', '로그아웃'),
      'unlink' => ('Google 연동 해지', '백업 삭제 후 해제'),
      _ => ('Google로 계속', null),
    };
    await tester.tap(find.text(button).last);
    await settle(tester);
    if (confirm == null) return;
    await tester.tap(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.text(confirm),
          )
          .last,
    );
    await settle(tester);
  }

  Future<bool> tryLeave(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
    return find.byType(SettingsPage).evaluate().isEmpty;
  }

  const pageSteps = {
    'withdraw': [
      'record',
      'drive',
      'alarms',
      'before events',
      'after events',
      'cursor in reset',
      'account in reset',
      'google sign-out',
      'forget record',
    ],
    'logout': [
      'record',
      'alarms',
      'google sign-out',
      'before events',
      'after events',
      'cursor in reset',
      'account in reset',
      'forget record',
    ],
    'unlink': ['record', 'drive', 'google sign-out', 'unlink', 'forget record'],
    'connect': ['google sign-in'],
  };

  for (final MapEntry(key: action, value: steps) in pageSteps.entries) {
    for (final step in steps) {
      testWidgets('$action finishes when its screen closes at "$step" '
          '(#1514)', (tester) async {
        await tester.runAsync(() async {
          await seedAndSync();
          if (action == 'connect') {
            await settings.deleteGoogleAccount();
            await auth.signOut();
          }
        });
        await openAccount(tester);
        final release = holdAt(step);
        await press(tester, action);

        // Back does nothing meanwhile, except during the browser sign-in.
        expect(await tryLeave(tester), action == 'connect');
        await tester.pumpWidget(app(page: false));
        expect(find.byType(SettingsPage), findsNothing);
        release.complete();
        await settle(tester);

        expect(tester.takeException(), isNull);
        expect(settings.accountRemoval, isNull);
        final linked = settings.dailyAccount()?.googleAccount != null;
        expect(linked, action == 'connect');
        await tester.runAsync(() async {
          await expectDevice(data: action == 'connect' || action == 'unlink');
        });
        expect(
          drive.names,
          action == 'withdraw' || action == 'unlink' ? isEmpty : everything,
        );
        if (action == 'connect') {
          expect(sync.statusNotifier.value.lastSyncedAt, isNotNull);
          expect(
            container.read(appSettingsProvider).themeMode,
            AppThemeMode.dark,
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets('without Google, a logout warns first; cancelling leaves no '
      'trace and confirming finishes although the screen closes '
      '(#1514, #1552)', (tester) async {
    await tester.runAsync(() async {
      await seedAndSync();
      await settings.deleteGoogleAccount();
      await auth.signOut();
      await settings.saveAppleAccount(
        const AppleAccount(userIdentifier: 'apple-user'),
      );
    });
    await openAccount(tester);
    final steps = <String>[];
    hook = (step) async => steps.add(step);

    await tester.tap(find.text('로그아웃'));
    await settle(tester);
    expect(find.textContaining('지금 일정은 백업되지 않아요'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await settle(tester);
    expect(steps, isEmpty);
    expect(settings.accountRemoval, isNull);
    expect(settings.deviceSecretCleanupPending, isFalse);
    expect(settings.appleAccount(), isNotNull);
    await tester.runAsync(() => expectDevice(data: true));

    final release = holdAt('after events');
    await tester.tap(find.text('로그아웃'));
    await settle(tester);
    await tester.tap(find.text('백업 없이 로그아웃'));
    await settle(tester);
    expect(settings.accountRemoval?.kind, AccountRemovalKind.logout);
    expect(await tryLeave(tester), isFalse);
    await tester.pumpWidget(app(page: false));
    release.complete();
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(settings.accountRemoval, isNull);
    expect(settings.dailyAccount(), isNull);
    await tester.runAsync(() => expectDevice(data: false));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the dialogs say what happens to what friends see', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await seedAndSync();
      friends = FriendsService(
        api: FriendsApi(
          Uri.parse('https://friends.test'),
          httpClient: FakeFriendServer().client,
        ),
        settings: settings,
        googleAuth: auth,
        appleSignIn: apple,
      );
    });
    addTearDown(() => friends = null);
    await openAccount(tester);

    Future<void> expectDialog(String action, Finder text, Matcher found) async {
      await tester.tap(find.text(action).last);
      await settle(tester);
      expect(text, found);
      await tester.tap(find.text('취소'));
      await settle(tester);
    }

    final kept = find.textContaining('이미 공유한 일정은 서버에 남아');
    await expectDialog('로그아웃', kept, findsNothing);
    // Without a session, this device may not be able to delete it.
    await expectDialog(
      'Daily 계정 탈퇴',
      find.textContaining('친구 화면에서 먼저 로그인해 주세요'),
      findsOneWidget,
    );
    await tester.runAsync(() => friends!.signIn(FriendSignIn.google));
    await expectDialog('로그아웃', kept, findsOneWidget);
    await expectDialog(
      'Daily 계정 탈퇴',
      find.textContaining('공유한 일정도 서버에서 지워져요'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final action in ['withdraw', 'logout', 'unlink']) {
    testWidgets('$action that fails before deleting lets the user leave again '
        '(#1514)', (tester) async {
      await tester.runAsync(seedAndSync);
      await openAccount(tester);
      await cutOffAt('record');
      await press(tester, action);
      expect(find.byType(InterruptedRemovalGate), findsOneWidget);
      expect(find.text('계속 사용'), findsNothing);
      expect(await tryLeave(tester), isTrue);
      await tester.runAsync(() => expectDevice(data: true));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a withdrawal that fails midway asks at once, shows a failed '
      'retry, and keeps the app on request (#1514)', (tester) async {
    await tester.runAsync(seedAndSync);
    await openAccount(tester);
    hook = (step) async {
      if (step == 'drive') throw StateError('offline');
    };
    await press(tester, 'withdraw');
    expect(find.text('탈퇴가 끝나지 않았어요'), findsOneWidget);

    await tester.tap(find.text('이어서 탈퇴'));
    await settle(tester);
    expect(find.textContaining('마치지 못했어요'), findsOneWidget);

    hook = (_) async {};
    await tester.tap(find.text('계속 사용'));
    await settle(tester);
    expect(find.text('탈퇴가 끝나지 않았어요'), findsNothing);
    expect(settings.accountRemoval, isNull);
    expect(drive.names, everything);
    expect(await tryLeave(tester), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('Google and Apple access after a withdrawal (#1333)', () {
    test(
      'a withdrawal revokes Google access after everything is deleted',
      () async {
        await seedAndSync();
        hook = (step) async {
          if (step != 'revoke') return;
          expect(drive.names, isEmpty);
          expect(await eventIds(), isEmpty);
          expect(settings.dailyAccount(), isNull);
          expect(auth.email, isNotNull);
        };
        await removal.deleteAccount();
        expect(auth.revoked, ['Bearer test-token']);
        expect(removal.accessLeft.value, isNull);
      },
    );

    test('the entitlement is deleted before the access is given up', () async {
      await seedAndSync();
      hook = (step) async {
        if (step == 'premium') expect(auth.revoked, isEmpty);
      };
      await removal.deleteAccount();
      expect(premium, ['Bearer test-token']);
      expect(auth.revoked, hasLength(1));
    });

    test('a withdrawal finishes without the billing server', () async {
      await seedAndSync();
      hook = (step) async {
        if (step == 'premium') throw StateError('offline');
      };
      await settings.savePremiumClaims('{"daily_premium_monthly/1":"x"}');
      await removal.deleteAccount();
      expect(settings.premiumClaims, isNull);
      expect(auth.revoked, hasLength(1));
      expect(settings.accountRemoval, isNull);
    });

    test('a withdrawal still finishes when Google does not revoke', () async {
      await seedAndSync();
      auth.revocable = false;
      await removal.deleteAccount();
      await expectDevice(data: false);
      expect(auth.email, isNull);
      expect(settings.accountRemoval, isNull);
      expect(removal.accessLeft.value, (google: true, apple: false));
    });

    test('resuming after a restart revokes too', () async {
      await seedAndSync();
      await cutOff('before events');
      await expectLater(removal.deleteAccount(), throwsA(anything));
      expect(auth.revoked, isEmpty);
      repair();
      await restart();
      await removal.resume();
      expect(auth.revoked, hasLength(1));
      expect(removal.accessLeft.value, isNull);
    });

    test(
      'logging out and unlinking keep the access other devices use',
      () async {
        await seedAndSync();
        await removal.disconnectGoogle(deleteBackup: false);
        await connect();
        await removal.disconnectGoogle(deleteBackup: true);
        await connect();
        await removal.logout();
        expect(auth.revoked, isEmpty);
        expect(removal.accessLeft.value, isNull);
      },
    );

    test('an Apple account is only explained, without asking Google', () async {
      await settings.saveAppleAccount(
        const AppleAccount(userIdentifier: 'apple-user'),
      );
      await removal.deleteAccount();
      expect(auth.revoked, isEmpty);
      expect(removal.accessLeft.value, (google: false, apple: true));
    });

    testWidgets('what is left is shown until the user confirms', (
      tester,
    ) async {
      await tester.runAsync(seedAndSync);
      auth.revocable = false;
      await openAccount(tester);
      await press(tester, 'withdraw');
      expect(find.text('Daily 계정 탈퇴가 끝났어요.'), findsOneWidget);
      expect(find.textContaining('연결된 앱 목록에서 Daily'), findsOneWidget);
      expect(find.textContaining('Apple로 로그인'), findsNothing);
      await tester.tap(find.text('확인'));
      await settle(tester);
      expect(find.textContaining('연결된 앱 목록에서 Daily'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
