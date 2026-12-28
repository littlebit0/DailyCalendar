import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/daily_bootstrap.dart';
import 'app/startup_gate.dart';
import 'core/diagnostics/startup_timing.dart';
import 'core/analytics/privacy_analytics_service.dart';
import 'core/di/app_providers.dart';
import 'core/localization/traditional_chinese_date_symbols.dart';
import 'core/settings/settings_repository.dart';
import 'core/siri/siri_event_follow_up.dart';
import 'core/support/error_report_service.dart';
import 'core/update/app_update_service.dart';
import 'core/update/update_requirement.dart';

Future<void> main() async {
  StartupTiming.begin();
  WidgetsFlutterBinding.ensureInitialized();
  StartupTiming.mark(StartupStage.launch);
  runApp(StartupGate(initialize: _initializeApplication));
}

Future<Widget> _initializeApplication() async {
  await Future.wait([
    initializeDateFormatting('ko'),
    initializeDateFormatting('en'),
    initializeDateFormatting('ja'),
    initializeDateFormatting('zh_TW'),
  ]);
  registerTraditionalChineseDateSymbols();
  final preferences = await StartupTiming.measure(
    StartupStage.settings,
    SharedPreferences.getInstance,
  );
  final settingsRepository = SettingsRepository(preferences: preferences);
  try {
    await settingsRepository.recoverInterruptedSettingsChange();
  } on Object {
    // Storage refused the write; the next settings change tries again.
  }
  await settingsRepository.adoptSignedOutTemplates();
  final analytics = PrivacyAnalyticsService(preferences: preferences);
  await analytics.initialize();
  final errorReports = ErrorReportService(preferences: preferences)
    ..installGlobalHandlers();

  final updates = AppUpdateService();
  Future<String> buildNumber() async =>
      (await PackageInfo.fromPlatform()).buildNumber;
  // Store platforms wait for the reviewed store release and Linux for its APT
  // channel; Windows installs from the GitHub release itself.
  final source = updateSourceFor(defaultTargetPlatform);
  final requirement = UpdateRequirementController(
    preferences: preferences,
    source: source,
    latestVersion: switch (source) {
      UpdateSource.appStore => () => updates.appStoreVersion(
        mac: defaultTargetPlatform == TargetPlatform.macOS,
        preferences: preferences,
      ),
      UpdateSource.play => () =>
          playRequiredVersionCode(installedVersionCode: buildNumber),
      UpdateSource.apt => updates.aptVersion,
      UpdateSource.github => updates.latestReleaseVersion,
    },
    currentVersion: source == UpdateSource.play ? buildNumber : null,
    isNewer: source == UpdateSource.play ? isNewerVersionCode : null,
    // Release builds only: a debug or test build is routinely older than the feed.
    enabled: !kDebugMode,
    onDetected: updates.checkAndInstallIfAvailable,
  );
  await requirement.initialize();
  final container = ProviderContainer(
    overrides: [
      settingsRepositoryProvider.overrideWithValue(settingsRepository),
      requiredUpdateVersionProvider.overrideWithValue(
        requirement.requiredVersion,
      ),
      preparedUpdateVersionProvider.overrideWithValue(updates.preparedVersion),
      updateRequirementControllerProvider.overrideWithValue(requirement),
      productAnalyticsProvider.overrideWithValue(analytics),
      errorReportServiceProvider.overrideWithValue(errorReports),
    ],
  );
  // Before the first frame: a shortcut starts the app without ever drawing one.
  unawaited(container.read(siriEventFollowUpProvider).request());
  unawaited(updates.checkAndInstallIfAvailable());
  unawaited(settingsRepository.deleteLegacyGeminiApiKey().catchError((_) {}));
  requirement.start();
  return UncontrolledProviderScope(
    container: container,
    child: const DailyBootstrap(),
  );
}
