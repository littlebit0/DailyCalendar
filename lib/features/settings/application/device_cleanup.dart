import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../core/alarms/alarm_service.dart';
import '../../../core/auth/apple_sign_in_service.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/lms/lms_controller.dart';
import '../../../core/migration/todo_database_migration_service.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/notifications/recoverable_notification_service.dart';
import '../../../core/settings/settings_repository.dart';
import '../../../core/sync/google_drive_auth_service.dart';
import '../../events/domain/event_repository.dart';
import '../presentation/siri_activity_log_page.dart' show clearSiriActivityLogs;

/// Deletes this device's reminders, alarms, events, settings and accounts for
/// both a logout and a withdrawal. What it cannot reach is deleted afterwards
/// by [clearDeviceSecretsAndLogs].
class DeviceCleanup {
  DeviceCleanup({
    required SettingsRepository settings,
    required EventRepository events,
    required GoogleDriveAuthService googleAuth,
    required AppleSignInService appleSignIn,
    required NotificationService notifications,
    required AlarmService alarms,
  }) : _settings = settings,
       _events = events,
       _googleAuth = googleAuth,
       _appleSignIn = appleSignIn,
       _notifications = notifications,
       _alarms = alarms;

  static const _notificationCleanupTimeout = Duration(seconds: 3);

  final SettingsRepository _settings;
  final EventRepository _events;
  final GoogleDriveAuthService _googleAuth;
  final AppleSignInService _appleSignIn;
  final NotificationService _notifications;
  final AlarmService _alarms;

  /// A failure stops everything after it, except that a provider session that
  /// cannot be cleared is skipped.
  ///
  /// [signOutFirst] signs out before the data is deleted instead of after it.
  /// [signOutGoogle] is false when no Google account can be signed in.
  /// [forgetDriveCursor] makes the next connection restore everything from
  /// Drive, so stopping anywhere after it loses nothing. Never set it for a
  /// withdrawal: that restore would upload what is left on this device again.
  /// [onDataDeleted] runs once the events and settings are gone.
  /// [onNotificationsLeft] is called when some reminders could not be
  /// cancelled yet.
  Future<void> run({
    required bool signOutFirst,
    required bool signOutGoogle,
    required bool forgetDriveCursor,
    Future<void> Function()? onDataDeleted,
    VoidCallback? onNotificationsLeft,
  }) async {
    await _cancelReminders(onNotificationsLeft);
    if (signOutFirst) await _signOutProviders(google: signOutGoogle);
    if (forgetDriveCursor) await _settings.clearDriveChangePageToken();
    await _events.clearAll();
    await _settings.resetAll();
    await onDataDeleted?.call();
    if (!signOutFirst) await _signOutProviders(google: signOutGoogle);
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
}

/// The deletion that runs, or ran last, for each settings store.
final _deviceSecretCleanups = Expando<Future<bool>>();

/// Deletes what [SettingsRepository.resetAll] cannot reach: saved school
/// logins and web sessions in secure storage, the Siri activity log file, and
/// the copies that app updates made of [databaseFile].
/// Returns false when something is left; the stored mark then makes the next
/// app start without an account call this again.
/// Deletions run one after another, so a login can wait for all of them.
Future<bool> clearDeviceSecretsAndLogs(
  SettingsRepository settings,
  LmsController lms,
  Future<File> Function() databaseFile,
) {
  Future<bool> run() => _clearDeviceSecretsAndLogs(settings, lms, databaseFile);
  final earlier = _deviceSecretCleanups[settings];
  return _deviceSecretCleanups[settings] = earlier == null
      ? run()
      : earlier.then((_) => run());
}

Future<bool> _clearDeviceSecretsAndLogs(
  SettingsRepository settings,
  LmsController lms,
  Future<File> Function() databaseFile,
) async {
  // Each store is tried on its own: one that fails must not keep the other
  // from being deleted.
  var cleared = true;
  try {
    await settings.setDeviceSecretCleanupPending(true);
  } on Object {
    cleared = false;
  }
  try {
    await lms.forgetLocalSecrets();
  } on Object {
    cleared = false;
  }
  try {
    await deleteDatabaseCopies(await databaseFile());
  } on MissingPluginException {
    // Without a folder for app files there is no copy either.
  } on Object {
    cleared = false;
  }
  if (defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS) {
    try {
      await clearSiriActivityLogs();
    } on MissingPluginException {
      // No Siri log handler in this build, so there is no log to delete.
    } on Object {
      cleared = false;
    }
  }
  if (!cleared) return false;
  try {
    await settings.setDeviceSecretCleanupPending(false);
    return true;
  } on Object {
    return false;
  }
}

/// Whether to say that a new account signed in while an earlier one's logins
/// are still on this device. The app root shows it once.
final leftoverDeviceSecretsProvider = StateProvider<bool>((_) => false);

/// Tries a cleanup that failed at logout or reset again, right before a new
/// account is saved: later it would also delete that account's school login.
/// One that still runs, left by a cancelled login or the app start, would also
/// delete it, so that is waited for first.
/// Returns false when something is still left; signing in goes on.
Future<bool> clearLeftoverDeviceSecrets(ProviderContainer container) async {
  final settings = container.read(settingsRepositoryProvider);
  Future<bool>? finished;
  while (_deviceSecretCleanups[settings] != finished) {
    await (finished = _deviceSecretCleanups[settings]);
  }
  if (!settings.deviceSecretCleanupPending || settings.dailyAccount() != null) {
    return true;
  }
  return clearDeviceSecretsAndLogs(
    settings,
    container.read(lmsControllerProvider),
    container.read(databaseProvider).databaseFile,
  );
}
