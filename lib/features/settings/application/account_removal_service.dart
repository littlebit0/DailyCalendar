import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../core/alarms/alarm_service.dart';
import '../../../core/auth/account_removal.dart';
import '../../../core/auth/apple_sign_in_service.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/notifications/recoverable_notification_service.dart';
import '../../../core/settings/settings_repository.dart';
import '../../../core/sync/google_drive_auth_service.dart';
import '../../../core/sync/google_drive_sync_service.dart';
import '../../events/domain/event_repository.dart';

/// What the start screen says once after everything was deleted: the screen
/// that started it is already gone by then (#1427).
final accountDeletedNoticeProvider = StateProvider<String?>((ref) => null);

final accountRemovalServiceProvider = Provider<AccountRemovalService>((ref) {
  final settings = ref.watch(settingsRepositoryProvider);
  final service = AccountRemovalService(
    settings: settings,
    events: ref.watch(eventRepositoryProvider),
    sync: ref.watch(googleDriveSyncServiceProvider),
    googleAuth: ref.watch(googleDriveAuthServiceProvider),
    appleSignIn: ref.watch(appleSignInServiceProvider),
    notifications: ref.watch(notificationServiceProvider),
    alarms: ref.watch(alarmServiceProvider),
    onDeleted: ({required hadAccount}) =>
        ref.read(accountDeletedNoticeProvider.notifier).state = hadAccount
        ? 'Daily 계정 탈퇴가 끝났어요.'
        : '로컬 데이터 초기화가 끝났어요.',
    onChanged: () {
      ref.read(appSettingsProvider.notifier).state = settings.load();
      unawaited(
        ref.read(calendarWidgetServiceProvider).refresh().catchError((_) {}),
      );
    },
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Withdrawal, logout and Google unlinking. It holds every service it needs, so
/// a screen that closes in the middle cannot stop it, and it stores what it
/// started, so an app that is killed in the middle can ask about it next time.
class AccountRemovalService {
  AccountRemovalService({
    required SettingsRepository settings,
    required EventRepository events,
    required GoogleDriveSyncService sync,
    required GoogleDriveAuthService googleAuth,
    required AppleSignInService appleSignIn,
    required NotificationService notifications,
    required AlarmService alarms,
    required VoidCallback onChanged,
    void Function({required bool hadAccount})? onDeleted,
  }) : _settings = settings,
       _events = events,
       _sync = sync,
       _googleAuth = googleAuth,
       _appleSignIn = appleSignIn,
       _notifications = notifications,
       _alarms = alarms,
       _onChanged = onChanged,
       _onDeleted = onDeleted,
       interrupted = ValueNotifier(_unfinished(settings));

  static const _notificationCleanupTimeout = Duration(seconds: 3);
  static const _authorizationTimeout = Duration(seconds: 10);

  final SettingsRepository _settings;
  final EventRepository _events;
  final GoogleDriveSyncService _sync;
  final GoogleDriveAuthService _googleAuth;
  final AppleSignInService _appleSignIn;
  final NotificationService _notifications;
  final AlarmService _alarms;
  final VoidCallback _onChanged;
  final void Function({required bool hadAccount})? _onDeleted;

  /// A removal that began deleting the Drive backup and is no longer running.
  /// The user must choose between [resume] and [keepUsing].
  final ValueNotifier<AccountRemoval?> interrupted;

  /// The accounts that may still list Daily after a finished withdrawal, so
  /// the app can show how to remove it there. Null when there is nothing to
  /// show.
  final accessLeft = ValueNotifier<({bool google, bool apple})?>(null);

  static AccountRemoval? _unfinished(SettingsRepository settings) {
    final removal = settings.accountRemoval;
    return removal?.kind == AccountRemovalKind.logout ? null : removal;
  }

  bool get _promptForDrive => defaultTargetPlatform != TargetPlatform.android;

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } finally {
      interrupted.value = _unfinished(_settings);
    }
  }

  /// Deletes the Drive backup, then this device's data and accounts. Without a
  /// linked account it only resets this device. [onNotificationsLeft] is called
  /// when some reminders could not be cancelled yet.
  /// No sync runs until the accounts are gone: it would upload again.
  Future<void> deleteAccount({VoidCallback? onNotificationsLeft}) => _run(
    () => _sync.whilePaused(() async {
      final previous = _settings.accountRemoval;
      final resuming = previous?.kind == AccountRemovalKind.delete;
      final account = _settings.dailyAccount();
      final hasGoogle = account?.googleAccount != null;
      const kind = AccountRemovalKind.delete;
      // The remote step can fail (offline). It runs first so a failure leaves
      // the kept events with their reminders and alarms.
      if (hasGoogle && !(resuming && previous!.driveCleared)) {
        await _sync.deleteCloudBackup(
          promptIfNecessary: _promptForDrive,
          beforeDelete: () => _begin(const AccountRemoval(kind)),
        );
      }
      if (resuming || (account?.hasProviders ?? false)) {
        await _begin(const AccountRemoval(kind, driveCleared: true));
      } else {
        await _requestSecretCleanup();
      }
      // The account may be gone already when this continues after a restart.
      final googleUnknown = resuming && account == null;
      final authorization = hasGoogle || googleUnknown
          ? await _googleAuthorization()
          : null;
      await _cancelReminders(onNotificationsLeft);
      await _events.clearAll();
      await _settings.resetAll();
      // Last, because nothing in Drive can be read or deleted afterwards. A
      // failure must not stop the withdrawal: the user can remove it there.
      final revoked =
          authorization != null &&
          await _googleAuth.revokeAccess(authorization);
      await _signOutProviders(google: hasGoogle || resuming);
      await _settings.saveAccountRemoval(null);
      // Apple needs a server to revoke, so the user always does it there.
      final left = (
        google: (hasGoogle || googleUnknown) && !revoked,
        apple: account?.appleAccount != null,
      );
      if (left.google || left.apple) accessLeft.value = left;
      _onDeleted?.call(
        hadAccount: resuming || (account?.hasProviders ?? false),
      );
      _onChanged();
    }),
  );

  Future<Map<String, String>?> _googleAuthorization() async {
    try {
      return await _googleAuth.authorizationHeaders().timeout(
        _authorizationTimeout,
      );
    } on Object {
      return null;
    }
  }

  /// Deletes this device's data and accounts and keeps the Drive backup.
  Future<void> logout({VoidCallback? onNotificationsLeft}) => _run(() async {
    await _begin(const AccountRemoval(AccountRemovalKind.logout));
    await _sync.stop();
    await _cancelReminders(onNotificationsLeft);
    await _signOutProviders(google: true);
    // Without the change cursor the next connection restores everything from
    // Drive, so stopping anywhere below loses nothing. Never do this for a
    // withdrawal: that restore would upload what is left on this device again.
    await _settings.clearDriveChangePageToken();
    await _events.clearAll();
    await _settings.resetAll();
    await _settings.saveAccountRemoval(null);
    _onChanged();
  });

  /// A withdrawal or logout must still complete if a provider session cannot
  /// be cleared.
  Future<void> _signOutProviders({required bool google}) async {
    if (google) {
      try {
        await _googleAuth.signOut();
      } on Object {
        // This device's data and account record are deleted either way.
      }
    }
    try {
      await _appleSignIn.signOut();
    } on Object {
      // Apple has no remote logout endpoint; local cleanup continues.
    }
  }

  /// Unlinks Google; this device's events and settings stay.
  Future<void> disconnectGoogle({required bool deleteBackup}) => _run(
    () => deleteBackup
        ? _sync.whilePaused(() => _unlinkGoogle(deleteBackup: true))
        : _unlinkGoogle(deleteBackup: false),
  );

  Future<void> _unlinkGoogle({required bool deleteBackup}) async {
    const kind = AccountRemovalKind.disconnect;
    if (deleteBackup) {
      final previous = _settings.accountRemoval;
      if (!(previous?.kind == kind && previous!.driveCleared)) {
        await _sync.deleteCloudBackup(
          promptIfNecessary: _promptForDrive,
          beforeDelete: () => _begin(const AccountRemoval(kind)),
        );
      }
      await _begin(const AccountRemoval(kind, driveCleared: true));
    }
    try {
      await _googleAuth.signOut();
    } on Object {
      // Local provider unlink must remain available even if the platform
      // cannot clear its cached Google session.
    }
    await _settings.deleteGoogleAccount();
    if (deleteBackup) await _settings.saveAccountRemoval(null);
    _onChanged();
  }

  /// Whether the saved school logins and the Siri log must be deleted now.
  bool get secretCleanupDue => switch (_settings.accountRemoval?.kind) {
    AccountRemovalKind.logout || AccountRemovalKind.delete => true,
    AccountRemovalKind.disconnect || null =>
      _settings.deviceSecretCleanupPending && _settings.dailyAccount() == null,
  };

  /// Drops a record that has nothing left to ask on app start: a logout keeps
  /// its Drive backup, and an unlinking whose account is gone is complete.
  Future<void> settle() async {
    final done = switch (_settings.accountRemoval?.kind) {
      AccountRemovalKind.logout => true,
      AccountRemovalKind.disconnect =>
        _settings.dailyAccount()?.googleAccount == null,
      AccountRemovalKind.delete || null => false,
    };
    if (!done) return;
    await _settings.saveAccountRemoval(null);
    interrupted.value = null;
  }

  /// Finishes the interrupted withdrawal or unlinking.
  Future<void> resume() => switch (_unfinished(_settings)?.kind) {
    AccountRemovalKind.delete => deleteAccount(),
    AccountRemovalKind.disconnect => disconnectGoogle(deleteBackup: true),
    _ => _run(() async {}),
  };

  /// Gives up the interrupted removal. Drive may have lost any part of the
  /// backup, so everything left on this device is stored as pending first.
  Future<void> keepUsing() async {
    await _run(() async {
      await _sync.markEverythingForUpload();
      await _settings.setDeviceSecretCleanupPending(false);
      await _settings.saveAccountRemoval(null);
      _onChanged();
    });
    if (_settings.dailyAccount()?.googleAccount == null) return;
    // The upload shows its own progress and failure, and retries later.
    unawaited(
      () async {
        await _sync.startListeningOnly(flushPendingChanges: false);
        await _sync.syncPendingChangesNow(restoreAfterBackup: true);
      }().catchError((_) {}),
    );
  }

  /// Stored before anything is deleted; a failed write stops the removal.
  Future<void> _begin(AccountRemoval removal) async {
    await _settings.saveAccountRemoval(removal);
    if (removal.kind != AccountRemovalKind.disconnect) {
      await _requestSecretCleanup();
    }
  }

  /// Marks the saved school logins and the Siri log for deletion. The app root
  /// deletes them, right after this removal or on the next start.
  Future<void> _requestSecretCleanup() async {
    try {
      await _settings.setDeviceSecretCleanupPending(true);
    } on Object {
      // The mark must not stop the removal itself.
    }
  }

  Future<void> _cancelReminders(VoidCallback? onLeft) async {
    final service = _notifications;
    final recovery = service is RecoverableNotificationService
        ? service
        : RecoverableNotificationService(service, _settings);
    final completed = await recovery.prepareForReset(
      await _events.allEventsForSync(),
      timeout: _notificationCleanupTimeout,
    );
    if (!completed) onLeft?.call();
    await _alarms.cancelAllEventAlarms();
  }

  void dispose() {
    interrupted.dispose();
    accessLeft.dispose();
  }
}
