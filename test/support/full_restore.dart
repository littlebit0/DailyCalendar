import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';

extension FullRestore on GoogleDriveSyncService {
  /// Reads all of Drive again. The app does so whenever it checks for changes
  /// without a saved cursor.
  Future<void> restoreAll(SettingsRepository settings) async {
    await settings.clearDriveChangePageToken();
    await checkForRemoteChangesNow();
  }
}
