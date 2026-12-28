import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'coalescing_runner.dart';
import '../core/theme/daily_design.dart';
import '../core/di/app_providers.dart';
import '../core/lms/lms_controller.dart';
import '../core/analytics/product_analytics.dart';
import '../core/analytics/startup_milestones.dart';
import '../core/auth/account_removal.dart';
import '../core/auth/google_account.dart';
import '../core/security/biometric_auth_service.dart';
import '../core/security/app_lock_privacy_service.dart';
import '../core/notifications/event_schedule_reconciliation.dart';
import '../core/security/app_lock_text.dart';
import '../core/notifications/notification_settings_change.dart';
import '../core/notifications/recoverable_notification_service.dart';
import '../core/settings/app_settings.dart';
import '../core/settings/settings_repository.dart';
import '../core/localization/app_localizations.dart';
import '../core/localization/native_language.dart';
import '../core/platform/windows_build_identity.dart';
import '../features/calendar/presentation/month_calendar_page.dart';
import '../features/friends/application/received_service.dart';
import '../features/friends/application/sharing_service.dart';
import '../features/onboarding/presentation/analytics_consent_page.dart';
import '../features/onboarding/presentation/welcome_page.dart';
import '../features/settings/presentation/academic_profile_page.dart';
import '../features/settings/application/account_removal_service.dart';
import '../features/settings/application/device_cleanup.dart';
import '../features/settings/presentation/interrupted_removal_gate.dart';
import '../features/onboarding/presentation/update_features_gate.dart';
import '../core/weather/weather_widgets.dart';
import '../core/widgets/calendar_widget_service.dart';
import '../core/time/calendar_clock.dart';
import '../core/sync/startup_sync_gate.dart';
import '../core/diagnostics/startup_timing.dart';
import '../core/sync/google_drive_auth_service.dart';
import '../core/support/error_report_service.dart';
import '../core/sync/google_drive_sync_service.dart';
import 'daily_theme.dart';
import 'mac_menu.dart';

class DailyApp extends ConsumerWidget {
  const DailyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final analytics = ref.watch(productAnalyticsProvider);
    unawaited(
      AppLockPrivacyService().setEnabled(
        settings.appLockEnabled,
        method: settings.appLockMethod,
      ),
    );
    unawaited(
      NativeLanguage.apply(
        resolvedLocaleForLanguage(
          settings.language,
          PlatformDispatcher.instance.locale,
        ),
      ),
    );

    return ValueListenableBuilder<bool>(
      valueListenable: analytics.consentPromptCompletedListenable,
      builder: (context, consentPromptCompleted, child) => MaterialApp(
        key: ValueKey(
          settings.onboardingCompleted
              ? 'daily-home-'
                    '${consentPromptCompleted ? 'consent-complete' : 'consent-pending'}'
              : 'daily-onboarding',
        ),
        title: defaultTargetPlatform == TargetPlatform.windows
            ? (isWindowsTestEdition ? 'DailyCalendar Test' : 'DailyCalendar')
            : 'Daily',
        debugShowCheckedModeBanner: false,
        locale: localeForLanguage(settings.language),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        localeResolutionCallback: (locale, supportedLocales) {
          if (locale == null) return const Locale('en');
          if (locale.languageCode == 'zh') {
            return const Locale.fromSubtags(
              languageCode: 'zh',
              scriptCode: 'Hant',
            );
          }
          return supportedLocales.firstWhere(
            (supported) => supported.languageCode == locale.languageCode,
            orElse: () => const Locale('en'),
          );
        },
        theme: DailyTheme.light(settings.design),
        darkTheme: DailyTheme.dark(settings.design),
        themeMode: switch (settings.themeMode) {
          AppThemeMode.system => ThemeMode.system,
          AppThemeMode.light => ThemeMode.light,
          AppThemeMode.dark => ThemeMode.dark,
        },
        builder: (context, child) {
          Widget content = InterruptedRemovalGate(
            child: child ?? const SizedBox.shrink(),
          );
          if (settings.onboardingCompleted) {
            content = _AppLockGate(
              enabled: settings.appLockEnabled,
              child: WeatherScope(
                controller: ref.watch(weatherControllerProvider),
                child: content,
              ),
            );
          }
          final brightness = Theme.of(context).brightness;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: brightness == Brightness.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(
                  effectiveAppTextScale(
                    appScale: appTextScaleForPlatform(
                      settings.appTextSize,
                      defaultTargetPlatform,
                    ),
                    systemScale:
                        MediaQuery.textScalerOf(context).scale(14) / 14,
                    platform: defaultTargetPlatform,
                  ),
                ),
              ),
              child: CalendarClockScope(
                now: ref.watch(calendarNowProvider),
                child: _DeviceCleanupRetry(
                  child: MacMenuLanguage(child: content),
                ),
              ),
            ),
          );
        },
        home: !settings.onboardingCompleted
            ? const WelcomePage()
            : consentPromptCompleted
            ? const MacSettingsMenu(locked: _isLocked, child: _AppHome())
            : AnalyticsConsentPage(onCompleted: () {}),
      ),
    );
  }
}

/// Largest final text scale; matches desktop "더 크게", the range the
/// calendar and timetable layouts are verified for.
const double maxEffectiveAppTextScale = 1.3;

/// App text size multiplied by the device text size, kept between the
/// platform's basic app scale and [maxEffectiveAppTextScale].
double effectiveAppTextScale({
  required double appScale,
  required double systemScale,
  required TargetPlatform platform,
}) {
  final minScale = appTextScaleForPlatform(AppTextSize.basic, platform);
  return (appScale * systemScale).clamp(minScale, maxEffectiveAppTextScale);
}

double appTextScaleForPlatform(AppTextSize size, TargetPlatform platform) {
  if (_usesDesktopAppExperience(platform)) {
    return switch (size) {
      AppTextSize.basic => 1.0,
      AppTextSize.large => 1.15,
      AppTextSize.extraLarge => 1.3,
    };
  }
  return size.scale;
}

bool _usesDesktopAppExperience(TargetPlatform platform) {
  return platform == TargetPlatform.macOS ||
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux;
}

bool shouldAutomaticallyRequestBiometrics(
  TargetPlatform _, {
  bool alreadyAttempted = false,
}) {
  return !alreadyAttempted;
}

/// Finishes a logout or reset that left school logins or the Siri log behind.
/// It sits above every screen, so it also runs on the welcome screen a reset
/// leads to. With an account it runs only for a removal that was cut off: a
/// login saved after signing in again is kept, so signing in tries it before
/// ([clearLeftoverDeviceSecrets]).
class _DeviceCleanupRetry extends ConsumerStatefulWidget {
  const _DeviceCleanupRetry({required this.child});

  final Widget child;

  @override
  ConsumerState<_DeviceCleanupRetry> createState() =>
      _DeviceCleanupRetryState();
}

class _DeviceCleanupRetryState extends ConsumerState<_DeviceCleanupRetry> {
  /// Reminders of a signed-out account must not wait for the calendar screen.
  void _finishNotificationCleanup() {
    final notifications = ref.read(notificationServiceProvider);
    if (notifications is RecoverableNotificationService) {
      unawaited(notifications.resumeCleanup());
    }
  }

  /// Logout and reset only set the mark; the deletion runs here, outside the
  /// settings screen they close, so a failure can still be shown. They end on
  /// the welcome screen, whose `MaterialApp` key differs from the home one, so
  /// this state is created again right after them and on every app start.
  @override
  void initState() {
    super.initState();
    _finishNotificationCleanup();
    ref.listenManual(leftoverDeviceSecretsProvider, (_, left) {
      if (!left) return;
      // A login can finish before the welcome screen's root is replaced; its
      // messenger would take the notice with it, so wait for the next frame.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _showLeftover())
        ..ensureVisualUpdate();
    }, fireImmediately: true);
    final settings = ref.read(settingsRepositoryProvider);
    final removal = ref.read(accountRemovalServiceProvider);
    if (!removal.secretCleanupDue) {
      unawaited(removal.settle().catchError((_) {}));
      return;
    }
    final lms = ref.read(lmsControllerProvider);
    final databaseFile = ref.read(databaseProvider).databaseFile;
    unawaited(
      Future(() async {
        final cleared = await clearDeviceSecretsAndLogs(
          settings,
          lms,
          databaseFile,
        );
        if (cleared) await removal.settle().catchError((_) {});
        if (cleared || !mounted) return;
        // It takes the place of "finished" on the start screen (#1427).
        ScaffoldMessenger.maybeOf(context)
          ?..removeCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                context.tr(
                  '저장된 학교 로그인 정보, Siri 작업 기록, 일정 사본을 모두 지우지 못했어요. 다음에 앱을 열 때 다시 시도해요.',
                ),
              ),
            ),
          );
      }),
    );
  }

  /// Waits for the home screen: the welcome screen is replaced after a login.
  void _showLeftover() {
    if (!mounted ||
        !ref.read(leftoverDeviceSecretsProvider) ||
        !ref.read(appSettingsProvider).onboardingCompleted) {
      return;
    }
    ref.read(leftoverDeviceSecretsProvider.notifier).state = false;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          context.tr(
            '이전에 저장한 학교 로그인 정보, Siri 작업 기록, 일정 사본이 이 기기에 남아 있어요. 다음에 로그아웃할 때 다시 지워요.',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

bool _isLocked(BuildContext context) {
  final gate = context.findAncestorStateOfType<_AppLockGateState>();
  return gate != null && gate.widget.enabled && !gate._unlocked;
}

class _AppLockGate extends ConsumerStatefulWidget {
  const _AppLockGate({required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  ConsumerState<_AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<_AppLockGate>
    with WidgetsBindingObserver {
  static const _legacyPinCheckDelay = Duration(milliseconds: 700);

  BiometricAuthService get _biometricAuth =>
      ref.read(biometricAuthServiceProvider);
  final _pinKeyboardFocusNode = FocusNode();
  Timer? _legacyPinTimer;
  int _pinVerificationGeneration = 0;
  bool _verifyingPin = false;
  String _pin = '';
  int? _pinLength;
  late var _unlocked = !widget.enabled;
  var _checking = false;
  var _error = '';
  var _pinEntryVisible = false;
  var _pinBiometricAttemptedForCurrentLock = false;
  var _systemAuthenticationAttemptedForCurrentLock = false;
  // #968: the stored PIN cannot be read or is missing, so no PIN can unlock.
  var _pinRecoveryRequired = false;
  var _pinRecoveryVerified = false;
  String? _recoveryFirstPin;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.enabled) {
      unawaited(_prepareLockScreen());
    }
  }

  @override
  void didUpdateWidget(covariant _AppLockGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _pinVerificationGeneration++;
      _checking = false;
      _verifyingPin = false;
      _legacyPinTimer?.cancel();
      _unlocked = true;
      _pin = '';
      _error = '';
      return;
    }
    if (!oldWidget.enabled) {
      // Enabling the lock in Settings should not immediately lock the user out.
      _unlocked = true;
      _systemAuthenticationAttemptedForCurrentLock = false;
      if (ref.read(appSettingsProvider).appLockMethod == AppLockMethod.appPin) {
        unawaited(_loadPinLength());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _legacyPinTimer?.cancel();
    _pinKeyboardFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_verifyingPin &&
        widget.enabled &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden)) {
      _lock();
      return;
    }
    if (_checking ||
        AppLockPrivacyService.configurationAuthenticationInProgress) {
      return;
    }
    final settings = ref.read(appSettingsProvider);
    if (widget.enabled &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden)) {
      _lock();
    } else if (widget.enabled && state == AppLifecycleState.resumed) {
      if (_unlocked) {
        return;
      }
      if (settings.appLockMethod == AppLockMethod.noPin) {
        setState(() => _unlocked = true);
      } else if (settings.appLockMethod == AppLockMethod.appPin &&
          settings.appLockBiometricsEnabled &&
          !_pinBiometricAttemptedForCurrentLock) {
        unawaited(_tryPinBiometricAuthentication());
      } else if (settings.appLockMethod == AppLockMethod.system &&
          shouldAutomaticallyRequestBiometrics(
            defaultTargetPlatform,
            alreadyAttempted: _systemAuthenticationAttemptedForCurrentLock,
          )) {
        unawaited(_trySystemAuthentication(automatic: true));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _unlocked) {
      return widget.child;
    }
    final lockMethod = ref.watch(appSettingsProvider).appLockMethod;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Offstage alone keeps keyboard focus and the text input connection.
        ExcludeFocus(child: Offstage(offstage: true, child: widget.child)),
        Scaffold(
          key: const ValueKey('app-lock-screen'),
          body: KeyboardListener(
            focusNode: _pinKeyboardFocusNode,
            autofocus: lockMethod == AppLockMethod.appPin && _pinEntryVisible,
            onKeyEvent: _handlePinKeyEvent,
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 32,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(Icons.lock_outline, size: 42),
                        const SizedBox(height: 18),
                        Text(
                          switch (lockMethod) {
                            AppLockMethod.appPin when _pinRecoveryRequired =>
                              context.tr('PIN 재설정'),
                            AppLockMethod.appPin when !_pinEntryVisible =>
                              context.tr('잠겨 있어요.'),
                            AppLockMethod.appPin => context.tr('PIN 입력'),
                            AppLockMethod.noPin ||
                            AppLockMethod.system => context.tr('잠겨 있어요.'),
                          },
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 26),
                        if (lockMethod == AppLockMethod.appPin &&
                            _pinRecoveryRequired)
                          ..._pinRecoveryChildren(context)
                        else if (lockMethod == AppLockMethod.appPin) ...[
                          if (!_pinEntryVisible) ...[
                            FilledButton.icon(
                              key: const ValueKey('show-pin-entry-button'),
                              onPressed: _checking ? null : _showPinEntry,
                              icon: const Icon(Icons.password_outlined),
                              label: Text(context.tr('PIN으로 잠금 풀기')),
                            ),
                            if (_error.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Text(
                                _error,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ],
                          ] else ...[
                            _PinDots(
                              filledCount: _pin.length,
                              total: _pinLength,
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              height: 24,
                              child: Text(
                                _error,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            _PinKeypad(
                              enabled: !_checking,
                              onDigit: _appendDigit,
                              onBackspace: _removeDigit,
                            ),
                          ],
                        ] else if (lockMethod == AppLockMethod.system) ...[
                          Text(
                            context.tr(
                              systemLockScreenDescription(
                                defaultTargetPlatform,
                              ),
                            ),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 18),
                          FilledButton.icon(
                            onPressed: _checking
                                ? null
                                : _trySystemAuthentication,
                            icon: const Icon(Icons.lock_open_outlined),
                            label: Text(context.tr('기기 잠금으로 풀기')),
                          ),
                          if (_error.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              _error,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ],
                        ] else ...[
                          const SizedBox.shrink(),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _prepareLockScreen() async {
    final settings = ref.read(appSettingsProvider);
    if (settings.appLockMethod == AppLockMethod.noPin) {
      if (mounted) {
        setState(() => _unlocked = true);
      }
      return;
    }
    if (settings.appLockMethod == AppLockMethod.appPin) {
      await _loadPinLength();
      if (settings.appLockBiometricsEnabled) {
        await _tryPinBiometricAuthentication();
      }
    }
    if (!mounted) {
      return;
    }
    if (settings.appLockMethod == AppLockMethod.system &&
        shouldAutomaticallyRequestBiometrics(
          defaultTargetPlatform,
          alreadyAttempted: _systemAuthenticationAttemptedForCurrentLock,
        )) {
      await _trySystemAuthentication(automatic: true);
    }
  }

  Future<void> _loadPinLength({bool reportFailure = true}) async {
    final repository = ref.read(settingsRepositoryProvider);
    try {
      final pinLength = await repository.appLockPinLength();
      // Without a stored hash no PIN can ever match.
      final missing = pinLength == null && !await repository.hasAppLockPin();
      if (!mounted) return;
      setState(() {
        _pinLength = pinLength;
        _pinRecoveryRequired = missing;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        if (SettingsRepository.isSecureStorageKeyLost(error)) {
          _pinRecoveryRequired = true;
        } else if (reportFailure) {
          _error = context.tr('보안 저장소를 확인하지 못했어요. 다시 입력해 주세요.');
        }
      });
    }
  }

  void _lock() {
    _pinVerificationGeneration++;
    _verifyingPin = false;
    _legacyPinTimer?.cancel();
    if (mounted) {
      setState(() {
        _pin = '';
        _error = '';
        _checking = false;
        _pinEntryVisible = false;
        _pinBiometricAttemptedForCurrentLock = false;
        _systemAuthenticationAttemptedForCurrentLock = false;
        _pinRecoveryVerified = false;
        _recoveryFirstPin = null;
        _unlocked = false;
      });
      // Whatever is typed on the lock screen must not reach a field behind it.
      // Again once ExcludeFocus is in place, so no scope in there keeps focus.
      FocusManager.instance.primaryFocus?.unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_unlocked && !_pinEntryVisible) {
          FocusManager.instance.primaryFocus?.unfocus();
        }
      });
      // A PIN set since (in Settings) can have another length (#1434), and it
      // ends the recovery state. Until its length is known, input is checked
      // after a pause. The phone may be locking right now, when its secure
      // storage cannot be read; entering the PIN then reports a real problem.
      if (_pinRecoveryRequired ||
          ref.read(appSettingsProvider).appLockMethod == AppLockMethod.appPin) {
        _pinLength = null;
        unawaited(_loadPinLength(reportFailure: _pinRecoveryRequired));
      }
    }
  }

  void _appendDigit(String digit) {
    _legacyPinTimer?.cancel();
    final expectedLength = _pinLength;
    if (_checking ||
        (expectedLength != null && _pin.length >= expectedLength)) {
      return;
    }
    setState(() {
      _pin += digit;
      _error = '';
    });

    if (expectedLength != null && _pin.length == expectedLength) {
      unawaited(_verifyPin());
      return;
    }
    if (expectedLength == null && _pin.length >= 4) {
      _legacyPinTimer = Timer(_legacyPinCheckDelay, () {
        unawaited(_verifyPin(keepInputOnFailure: true));
      });
    }
  }

  void _showPinEntry() {
    setState(() {
      _pinEntryVisible = true;
      _error = '';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _pinKeyboardFocusNode.requestFocus();
      }
    });
  }

  void _handlePinKeyEvent(KeyEvent event) {
    if (!_usesDesktopAppExperience(defaultTargetPlatform) ||
        !(_pinEntryVisible || _pinRecoveryVerified) ||
        event is! KeyDownEvent) {
      return;
    }
    final digit = event.character ?? event.logicalKey.keyLabel;
    final recovering = _pinRecoveryRequired && _pinRecoveryVerified;
    if (RegExp(r'^\d$').hasMatch(digit)) {
      recovering ? _appendRecoveryDigit(digit) : _appendDigit(digit);
    } else if (event.logicalKey == LogicalKeyboardKey.backspace ||
        event.logicalKey == LogicalKeyboardKey.delete) {
      recovering ? _removeRecoveryDigit() : _removeDigit();
    }
  }

  void _removeDigit() {
    _legacyPinTimer?.cancel();
    if (_checking || _pin.isEmpty) {
      return;
    }
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = '';
    });
  }

  Future<void> _verifyPin({bool keepInputOnFailure = false}) async {
    if (_checking || _pin.isEmpty) {
      return;
    }
    final submittedPin = _pin;
    final request = ++_pinVerificationGeneration;
    bool isCurrent() =>
        mounted && request == _pinVerificationGeneration && widget.enabled;
    setState(() {
      _checking = true;
      _verifyingPin = true;
    });
    final repository = ref.read(settingsRepositoryProvider);
    var updatingMetadata = false;
    try {
      final ok = await repository.verifyAppLockPin(submittedPin);
      if (!isCurrent()) return;
      if (ok) {
        if (_pinLength == null) {
          updatingMetadata = true;
          await repository.saveAppLockPinLength(submittedPin.length);
          if (!isCurrent()) return;
          _pinLength = submittedPin.length;
        }
        setState(() {
          _unlocked = true;
          _error = '';
        });
      } else {
        setState(() {
          _error = keepInputOnFailure
              ? context.tr('PIN이 더 길면 이어서 입력하고, 틀렸으면 지우고 다시 입력해 주세요.')
              : context.tr('PIN이 일치하지 않아요.');
          if (!keepInputOnFailure) _pin = '';
        });
      }
    } on Object catch (error) {
      if (!isCurrent()) return;
      setState(() {
        _pin = '';
        if (!updatingMetadata &&
            SettingsRepository.isSecureStorageKeyLost(error)) {
          _pinRecoveryRequired = true;
          _error = '';
          return;
        }
        _error = updatingMetadata
            ? context.tr('PIN 설정을 저장하지 못했어요. 다시 입력해 주세요.')
            : context.tr('보안 저장소를 확인하지 못했어요. 다시 입력해 주세요.');
      });
    } finally {
      if (isCurrent()) {
        setState(() {
          _checking = false;
          _verifyingPin = false;
        });
      }
    }
  }

  Future<void> _trySystemAuthentication({bool automatic = false}) async {
    if (_checking ||
        _unlocked ||
        (automatic && _systemAuthenticationAttemptedForCurrentLock)) {
      return;
    }
    setState(() {
      _checking = true;
      _error = '';
      if (automatic) {
        _systemAuthenticationAttemptedForCurrentLock = true;
      }
    });
    final authenticated = await _biometricAuth.authenticate(
      localizedReason: context.tr('Daily 잠금을 풀려면 본인 확인이 필요해요.'),
      allowDeviceCredentials: true,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _checking = false;
      if (authenticated) {
        _unlocked = true;
      } else {
        _error = context.tr('기기 잠금 확인을 완료하지 못했어요.');
      }
    });
  }

  Future<void> _tryPinBiometricAuthentication() async {
    if (_checking || _unlocked || _pinBiometricAttemptedForCurrentLock) {
      return;
    }
    setState(() {
      _checking = true;
      _error = '';
      _pinBiometricAttemptedForCurrentLock = true;
    });
    final authenticated = defaultTargetPlatform == TargetPlatform.macOS
        ? await _biometricAuth.authenticateWithBiometricsOrCompanion(
            localizedReason: context.tr(
              'Touch ID 또는 Apple Watch로 Daily PIN 잠금을 풀어요.',
            ),
          )
        : await _biometricAuth.authenticate(
            localizedReason: context.tr('생체인식으로 Daily PIN 잠금을 풀어요.'),
          );
    if (!mounted) {
      return;
    }
    setState(() {
      _checking = false;
      if (authenticated) {
        _unlocked = true;
      } else {
        _error = context.tr('생체인식을 완료하지 못했어요. PIN을 입력해 주세요.');
        _pinEntryVisible = true;
      }
    });
    if (!authenticated) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _pinKeyboardFocusNode.requestFocus();
        }
      });
    }
  }

  List<Widget> _pinRecoveryChildren(BuildContext context) {
    final errorText = Text(
      _error,
      textAlign: TextAlign.center,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    );
    if (_pinRecoveryVerified) {
      final confirming = _recoveryFirstPin != null;
      return [
        Text(
          context.tr(
            confirming ? 'PIN을 한 번 더 입력해 주세요.' : '4자리 이상의 새 PIN을 입력해 주세요.',
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 14),
        _PinDots(filledCount: _pin.length),
        const SizedBox(height: 14),
        SizedBox(height: 24, child: errorText),
        _PinKeypad(
          enabled: !_checking,
          onDigit: _appendRecoveryDigit,
          onBackspace: _removeRecoveryDigit,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _checking ? null : _cancelPinRecovery,
                child: Text(context.tr('취소')),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                key: const ValueKey('pin-recovery-continue-button'),
                onPressed: _checking ? null : _continuePinRecovery,
                child: Text(context.tr(confirming ? '설정' : '다음')),
              ),
            ),
          ],
        ),
      ];
    }
    final account = ref.read(settingsRepositoryProvider).dailyAccount();
    final appleSupported = ref
        .read(appleSignInServiceProvider)
        .isSupportedPlatform;
    return [
      Text(
        context.tr('저장된 PIN을 읽지 못했어요. 본인 확인 후 새 PIN을 설정해 주세요.'),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      const SizedBox(height: 18),
      FilledButton.icon(
        key: const ValueKey('pin-recovery-device-button'),
        onPressed: _checking
            ? null
            : () => _verifyPinRecovery(_PinRecoveryMethod.device),
        icon: const Icon(Icons.phonelink_lock_outlined),
        label: Text(context.tr('기기 잠금으로 확인')),
      ),
      if (account?.googleAccount != null) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const ValueKey('pin-recovery-google-button'),
          onPressed: _checking
              ? null
              : () => _verifyPinRecovery(_PinRecoveryMethod.google),
          icon: const Icon(Icons.account_circle_outlined),
          label: Text(context.tr('Google 계정으로 확인')),
        ),
      ],
      if (account?.appleAccount != null && appleSupported) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const ValueKey('pin-recovery-apple-button'),
          onPressed: _checking
              ? null
              : () => _verifyPinRecovery(_PinRecoveryMethod.apple),
          icon: const Icon(Icons.apple),
          label: Text(context.tr('Apple 계정으로 확인')),
        ),
      ],
      if (_error.isNotEmpty) ...[const SizedBox(height: 12), errorText],
    ];
  }

  /// Unlocks nothing: a verified identity only opens the new-PIN entry.
  Future<void> _verifyPinRecovery(_PinRecoveryMethod method) async {
    if (_checking || _unlocked) return;
    final deviceReason = context.tr('Daily PIN을 다시 설정하려면 본인 확인이 필요해요.');
    setState(() {
      _checking = true;
      _error = '';
    });
    bool? verified;
    try {
      switch (method) {
        case _PinRecoveryMethod.device:
          verified = await _biometricAuth.authenticate(
            localizedReason: deviceReason,
            allowDeviceCredentials: true,
          );
        case _PinRecoveryMethod.google:
          final linked = ref
              .read(settingsRepositoryProvider)
              .dailyAccount()
              ?.googleAccount;
          final account = await ref
              .read(googleDriveAuthServiceProvider)
              .verifyAccount();
          verified = account == null
              ? null
              : linked != null &&
                    account.email.trim().toLowerCase() ==
                        linked.email.trim().toLowerCase();
        case _PinRecoveryMethod.apple:
          verified = await ref
              .read(appleSignInServiceProvider)
              .verifyCurrentAccount();
      }
    } on Object {
      verified = false;
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      if (_unlocked) return;
      if (verified == true) {
        _pinRecoveryVerified = true;
        _recoveryFirstPin = null;
        _pin = '';
      } else if (verified == false) {
        _error = context.tr(
          method == _PinRecoveryMethod.device
              ? '기기 잠금 확인을 완료하지 못했어요.'
              : '연결된 계정으로 확인하지 못했어요.',
        );
      }
    });
    if (verified == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pinKeyboardFocusNode.requestFocus();
      });
    }
  }

  void _appendRecoveryDigit(String digit) {
    if (_checking) return;
    setState(() {
      _pin += digit;
      _error = '';
    });
  }

  void _removeRecoveryDigit() {
    if (_checking || _pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = '';
    });
  }

  void _cancelPinRecovery() {
    setState(() {
      _pinRecoveryVerified = false;
      _recoveryFirstPin = null;
      _pin = '';
      _error = '';
    });
  }

  Future<void> _continuePinRecovery() async {
    if (_checking) return;
    final firstPin = _recoveryFirstPin;
    if (firstPin == null) {
      setState(() {
        if (_pin.length < 4) {
          _error = context.tr('PIN은 4자리 이상이어야 해요.');
        } else {
          _recoveryFirstPin = _pin;
          _pin = '';
          _error = '';
        }
      });
      return;
    }
    if (_pin != firstPin) {
      setState(() {
        _pin = '';
        _error = context.tr('PIN이 일치하지 않아요. 다시 입력해 주세요.');
      });
      return;
    }
    final pin = _pin;
    final generation = ++_pinVerificationGeneration;
    // Like PIN verification: leaving the app locks it and voids this save.
    setState(() {
      _checking = true;
      _verifyingPin = true;
    });
    try {
      await ref
          .read(settingsRepositoryProvider)
          .replaceUnreadableAppLockPin(pin);
      if (!mounted || generation != _pinVerificationGeneration) return;
      setState(() {
        _pinLength = pin.length;
        _pinRecoveryRequired = false;
        _pinRecoveryVerified = false;
        _recoveryFirstPin = null;
        _pin = '';
        _error = '';
        _unlocked = true;
      });
    } on Object {
      if (!mounted || generation != _pinVerificationGeneration) return;
      setState(() {
        _pin = '';
        _error = context.tr('PIN 설정을 저장하지 못했어요. 다시 입력해 주세요.');
      });
    } finally {
      if (mounted && generation == _pinVerificationGeneration) {
        setState(() {
          _checking = false;
          _verifyingPin = false;
        });
      }
    }
  }
}

enum _PinRecoveryMethod { device, google, apple }

class _PinDots extends StatelessWidget {
  const _PinDots({required this.filledCount, this.total});

  final int filledCount;

  /// The saved length; the dots show how many are left.
  final int? total;

  @override
  Widget build(BuildContext context) {
    final empty = math.max(0, (total ?? 0) - filledCount);
    return SizedBox(
      height: 13,
      child: Wrap(
        key: const ValueKey('pin-entry-dots'),
        alignment: WrapAlignment.center,
        spacing: 14,
        children: [
          for (var index = 0; index < filledCount; index++)
            Container(
              key: ValueKey('pin-unlock-dot-$index'),
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                shape: BoxShape.circle,
              ),
            ),
          for (var index = 0; index < empty; index++)
            Container(
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                border: Border.all(
                  color: Theme.of(context).colorScheme.outline,
                  width: 1.5,
                ),
                shape: BoxShape.circle,
              ),
            ),
        ],
      ),
    );
  }
}

class _PinKeypad extends StatelessWidget {
  const _PinKeypad({
    required this.enabled,
    required this.onDigit,
    required this.onBackspace,
  });

  final bool enabled;
  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;

  @override
  Widget build(BuildContext context) {
    const digits = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0'];
    final tokens = DailyDesignTokens.of(context);
    // The keys need a window tall enough for them.
    final roomy =
        MediaQuery.sizeOf(context).height -
            MediaQuery.paddingOf(context).vertical >=
        740;
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: roomy ? 1.25 : 1.55,
      mainAxisSpacing: roomy ? 10 : 0,
      children: [
        for (final digit in digits)
          digit.isEmpty
              ? const SizedBox.shrink()
              : TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: tokens.field,
                    foregroundColor: tokens.ink,
                    shape: const CircleBorder(),
                  ),
                  onPressed: enabled ? () => onDigit(digit) : null,
                  child: Text(
                    digit,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
        Semantics(
          label: context.tr('한 자리 지우기'),
          button: true,
          child: IconButton(
            onPressed: enabled ? onBackspace : null,
            icon: const Icon(Icons.backspace_outlined),
          ),
        ),
      ],
    );
  }
}

class _AppHome extends ConsumerStatefulWidget {
  const _AppHome();

  @override
  ConsumerState<_AppHome> createState() => _AppHomeState();
}

class _AppHomeState extends ConsumerState<_AppHome>
    with WidgetsBindingObserver {
  static const _siriEventChangesChannel = MethodChannel(
    'daily/siri_event_changes',
  );
  static const _syncRestoreRetryDelays = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 3),
    Duration(seconds: 8),
  ];

  late final LmsController _lmsController;
  ErrorReportService? _errorReports;
  GoogleDriveSyncService? _driveSync;
  var _servicesStarted = false;
  String? _initialRestoreOwner;
  String? _scheduledLmsOwner;
  late final bool _requiresStartupSync;
  bool _startupGateOpen = false;
  DateTime? _schedulesFilledOn;
  Future<void>? _startupOperation;
  // Set when the startup sync ran while Daily was not in the foreground.
  bool _startupInterrupted = false;
  Completer<void>? _startupResumeWaiter;
  Future<bool>? _syncStartOperation;
  Timer? _syncRestoreRetryTimer;
  var _syncRestoreRetryIndex = 0;
  bool _syncRestoreRetryable = true;
  Future<void>? _academicRefreshOperation;
  bool _academicRefreshSkippedLms = false;
  ValueNotifier<int>? _settingsRevisionNotifier;
  VoidCallback? _settingsRevisionListener;
  late final ValueNotifier<AccountRemoval?> _interruptedRemoval;
  late final CoalescingRunner _siriChangeRunner = CoalescingRunner(() {
    final showFailure = _siriShowFailure;
    _siriShowFailure = false;
    return _processPendingSiriEventChangesImpl(showFailure);
  });
  late final CoalescingRunner _widgetTodoRunner = CoalescingRunner(
    _processPendingWidgetTodoActionsImpl,
  );
  var _siriShowFailure = false;
  StreamSubscription<void>? _widgetTodoChangesSubscription;

  @override
  void initState() {
    super.initState();
    _lmsController = ref.read(lmsControllerProvider);
    _initialRestoreOwner = ref.read(onboardingRestoreOwnerProvider);
    _scheduledLmsOwner = ref
        .read(settingsRepositoryProvider)
        .dailyAccount()
        ?.googleAccount
        ?.email;
    _requiresStartupSync =
        ref.read(settingsRepositoryProvider).dailyAccount()?.googleAccount !=
        null;
    _startupGateOpen = !_requiresStartupSync;
    WidgetsBinding.instance.addObserver(this);
    if (_siriEventChangesSupported) {
      _siriEventChangesChannel.setMethodCallHandler(_handleSiriEventChange);
    }
    final widgetService = ref.read(calendarWidgetServiceProvider);
    if (widgetService.isSupported) {
      _widgetTodoChangesSubscription = ref
          .read(calendarWidgetServiceProvider)
          .todoActionChanges
          .listen((_) => unawaited(_processPendingWidgetTodoActions()));
    }
    unawaited(
      _startLocalNotificationServices().then((_) async {
        await _processPendingSiriEventChanges();
        await _processPendingWidgetTodoActions();
      }),
    );
    if (!_requiresStartupSync) {
      _startSyncIfConnected();
      // Local-only and Apple-only users never run the startup sync, so their
      // local calendar readiness is measured here.
      unawaited(_measureLocalCalendar());
    }
    _refreshCalendarWidgets();
    _connectErrorReports();
    ref.read(sharingServiceProvider)?.start();
    unawaited(ref.read(receivedServiceProvider)?.sync());
    _interruptedRemoval = ref.read(accountRemovalServiceProvider).interrupted
      ..addListener(_rebuildSchedulesAfterRemoval);
  }

  /// Repeating reminders and briefings are scheduled a limited number ahead, so
  /// an app that keeps running needs them topped up. The date from
  /// [CalendarClockScope] changes at midnight and on returning to the app, at
  /// most once a day.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final today = CalendarClock.todayOf(context);
    final previous = _schedulesFilledOn;
    _schedulesFilledOn = today;
    // The first one is the startup itself.
    if (previous == null || previous == today) return;
    if (_interruptedRemoval.value != null) return;
    unawaited(_refillLocalNotifications());
  }

  /// A withdrawal cancels every reminder and alarm before it deletes the events.
  /// When the user keeps the app instead, the events left need them again.
  void _rebuildSchedulesAfterRemoval() {
    if (_interruptedRemoval.value != null ||
        !ref.read(settingsRepositoryProvider).load().onboardingCompleted) {
      return;
    }
    unawaited(_startLocalNotificationServices());
  }

  void _connectErrorReports() {
    final errorReports = _errorReports = ref.read(errorReportServiceProvider);
    if (errorReports == null) return;
    final settings = ref.read(settingsRepositoryProvider);
    errorReports
      ..authorizationHeaders = () async {
        // Only the signed-in Daily Google account may send; otherwise the
        // reports wait in the queue.
        if (settings.dailyAccount()?.googleAccount == null) return null;
        return ref.read(googleDriveAuthServiceProvider).authorizationHeaders();
      }
      ..integrations = () => ErrorReportIntegrations(
        driveLinked: settings.dailyAccount()?.googleAccount != null,
        lmsConnected: _lmsController.connected,
        lastDriveSyncAt: ref
            .read(googleDriveSyncServiceProvider)
            .statusNotifier
            .value
            .lastSyncedAt,
      );
    // Every failed sync run, including uploads after edits and automatic
    // retries, which swallow their own errors.
    final driveSync = ref.read(googleDriveSyncServiceProvider);
    _driveSync = driveSync;
    driveSync.onSyncFailure = (error, stackTrace) => errorReports.record(
      error,
      stackTrace,
      feature: 'drive_sync',
      severity: ErrorReportSeverity.nonFatal,
    );
    unawaited(errorReports.flush());
  }

  @override
  void dispose() {
    _errorReports
      ?..authorizationHeaders = null
      ..integrations = null;
    _driveSync?.onSyncFailure = null;
    _interruptedRemoval.removeListener(_rebuildSchedulesAfterRemoval);
    WidgetsBinding.instance.removeObserver(this);
    _lmsController.setForeground(false);
    if (_siriEventChangesSupported) {
      _siriEventChangesChannel.setMethodCallHandler(null);
    }
    _syncRestoreRetryTimer?.cancel();
    _completeStartupResumeWaiter();
    unawaited(_widgetTodoChangesSubscription?.cancel());
    final listener = _settingsRevisionListener;
    final notifier = _settingsRevisionNotifier;
    if (listener != null) {
      notifier?.removeListener(listener);
    }
    super.dispose();
  }

  Future<Object?> _handleSiriEventChange(MethodCall call) async {
    if (call.method != 'eventsChanged' || !mounted) {
      return null;
    }

    await _processPendingSiriEventChanges(showFailure: true);
    return null;
  }

  // Only the iOS and macOS runners register daily/siri_event_changes.
  static bool get _siriEventChangesSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<void> _processPendingSiriEventChanges({bool showFailure = false}) {
    if (!_siriEventChangesSupported) return Future.value();
    _siriShowFailure = _siriShowFailure || showFailure;
    return _siriChangeRunner.request();
  }

  Future<void> _processPendingWidgetTodoActions() =>
      _widgetTodoRunner.request();

  Future<void> _processPendingWidgetTodoActionsImpl() async {
    // Unacknowledged requests stay queued and apply once the app is updated.
    if (ref.read(requiredUpdateVersionProvider).value != null) return;
    final widgetService = ref.read(calendarWidgetServiceProvider);
    final actions = await widgetService.pendingTodoActions();
    if (actions.isEmpty) return;

    final repository = ref.read(visibleEventRepositoryProvider);
    final commandService = ref.read(eventCommandServiceProvider);
    final acknowledged = <String>[];
    final settingsRepository = ref.read(settingsRepositoryProvider);
    final alreadyApplied = settingsRepository.appliedWidgetActionTokens();
    final appliedNow = <String>[];
    var staleOccurrence = false;
    for (final action in actions) {
      if (alreadyApplied.contains(action.token)) {
        // Applied before; only its acknowledgement was missing.
        acknowledged.add(action.token);
        continue;
      }
      final event = await repository.findById(action.eventId);
      if (ref.read(requiredUpdateVersionProvider).value != null) break;
      if (event == null || event.isDeleted) {
        acknowledged.add(action.token);
        continue;
      }
      final target = action.targetFor(event);
      if (target == null) {
        staleOccurrence = true;
        acknowledged.add(action.token);
        continue;
      }
      try {
        await commandService.setCompleted(target, action.completed);
        acknowledged.add(action.token);
        appliedNow.add(action.token);
      } on Object {
        break;
      }
    }
    await restoreRemindersAfterWidgetCompletions(
      actions: actions,
      acknowledged: acknowledged,
      findEvent: repository.findById,
      notificationService: ref.read(notificationServiceProvider),
      alarmService: ref.read(alarmServiceProvider),
    );
    if (appliedNow.isNotEmpty) {
      try {
        await settingsRepository.rememberAppliedWidgetActionTokens(appliedNow);
      } on Object {
        // Best effort: the acknowledgement below is still attempted.
      }
    }
    await widgetService.acknowledgeTodoActions(acknowledged);
    if (staleOccurrence && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            context.tr('이전 위젯 작업의 반복 일정을 찾지 못했어요. 새로 고친 위젯에서 다시 선택해 주세요.'),
          ),
        ),
      );
    }
    if (acknowledged.isNotEmpty) {
      await widgetService.refresh();
      unawaited(
        ref
            .read(productAnalyticsProvider)
            .record(
              AnalyticsRecord.featureUsed(
                AnalyticsFeature.widget,
                outcome: AnalyticsOutcome.succeeded,
              ),
            )
            .catchError((_) {}),
      );
      ref.invalidate(eventsInRangeProvider);
    }
  }

  Future<void> _processPendingSiriEventChangesImpl(bool showFailure) async {
    try {
      final rawChanges = await _siriEventChangesChannel
          .invokeListMethod<Object?>('pendingChanges');
      if (rawChanges == null || rawChanges.isEmpty) {
        if (_siriBriefingPending) await _updateBriefingAfterSiri(showFailure);
        return;
      }
      final changes = rawChanges
          .whereType<Map<Object?, Object?>>()
          .map(_PendingSiriEventChange.fromMap)
          .whereType<_PendingSiriEventChange>()
          .toList();
      if (changes.isEmpty) return;

      ref.invalidate(eventsInRangeProvider);
      final repository = ref.read(visibleEventRepositoryProvider);
      final notificationService = ref.read(notificationServiceProvider);
      final alarmService = ref.read(alarmServiceProvider);
      for (final change in changes) {
        final event = await repository.findById(change.eventId);
        await notificationService.cancelEventReminder(
          change.eventId,
          reminderMinutesBeforeList: {
            ...change.reminderMinutesBefore,
            ...?event?.reminderMinutesBeforeList,
          }.toList(),
        );
        final live = event != null && !event.isDeleted;
        try {
          if (live) {
            await notificationService.scheduleEventReminder(
              event,
              allowImmediate: true,
            );
          }
        } finally {
          // A reminder failure must not keep an alarm the edit turned off.
          if (live) {
            await alarmService.scheduleEventAlarm(event);
          } else {
            await alarmService.cancelEventAlarm(change.eventId);
          }
        }
      }
      await _updateBriefingAfterSiri(showFailure);
      await ref.read(calendarWidgetServiceProvider).refresh();
      await _siriEventChangesChannel.invokeMethod<void>('acknowledgeChanges', {
        'tokens': changes.map((change) => change.token).toList(),
      });
      try {
        await ref.read(googleDriveSyncServiceProvider).syncPendingChangesNow();
      } catch (error, stackTrace) {
        // The event remains sync_status=pending, so Drive retry is independent
        // from the completed local notification/alarm/widget reconciliation.
        debugPrint('Siri event Drive sync deferred: $error\n$stackTrace');
        if (showFailure && mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(context.tr('일정은 저장했어요. 연결되면 다른 기기에도 반영돼요.')),
            ),
          );
        }
      }
    } catch (error, stackTrace) {
      debugPrint('Siri event follow-up failed: $error\n$stackTrace');
      if (showFailure && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.tr('일정은 저장했어요. 다른 기기에는 조금 뒤에 반영돼요.'))),
        );
      }
    }
  }

  /// A briefing that failed after a Siri change. It is retried on its own: the
  /// change itself is done, and reading it again would show a due reminder
  /// twice. A new start of the app rebuilds the briefing anyway.
  var _siriBriefingPending = false;

  /// The briefing's text is written when it is scheduled, so one pass over the
  /// changes needs one new briefing.
  Future<void> _updateBriefingAfterSiri(bool showFailure) async {
    final settings = ref.read(appSettingsProvider);
    _siriBriefingPending = settings.morningBriefingEnabled;
    if (!_siriBriefingPending) return;
    try {
      await _applyBriefingSettings(settings);
      _siriBriefingPending = false;
    } on Object catch (error, stackTrace) {
      debugPrint('Siri event briefing deferred: $error\n$stackTrace');
      if (showFailure && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              context.tr('일정 변경은 저장했어요. 알림이나 다른 기기 반영을 일부 마치지 못했어요.'),
            ),
          ),
        );
      }
    }
  }

  /// One pass at a time; requests made during a pass share one more.
  Future<void> _reconcileAllEventSchedules() => _reconcileRunner.request();

  late final _reconcileRunner = CoalescingRunner(() async {
    if (!mounted) return;
    final settings = ref.read(settingsRepositoryProvider);
    await reconcileEventSchedules(
      repository: ref.read(eventRepositoryProvider),
      notificationService: ref.read(notificationServiceProvider),
      alarmService: ref.read(alarmServiceProvider),
      currentOwner: () => settings.dailyAccount()?.googleAccount?.email,
      onEventFailure: (event) => settings.stageEventScheduleRetry(
        event.id,
        event.reminderMinutesBeforeList,
      ),
    );
    // Widgets cancel reminders by the ids and times just recorded (#1266).
    if (mounted) _refreshCalendarWidgets();
  });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(productAnalyticsProvider).flush().catchError((_) {}));
      unawaited(ref.read(errorReportServiceProvider)?.flush());
    } else if (_startupOperation != null) {
      _startupInterrupted = true;
    }
    switch (state) {
      case AppLifecycleState.resumed:
        _completeStartupResumeWaiter();
        ref.read(lmsControllerProvider).setForeground(true);
        unawaited(ref.read(updateRequirementControllerProvider)?.check());
        _cancelSyncRestoreRetry();
        // App Intents update the shared SQLite file outside Drift's active
        // connection, so recreate range streams when Daily returns.
        ref.invalidate(eventsInRangeProvider);
        _processPendingSiriEventChanges();
        _processPendingWidgetTodoActions();
        if (_startupGateOpen) _startSyncIfConnected();
        ref.read(sharingServiceProvider)?.resume();
        unawaited(ref.read(receivedServiceProvider)?.sync());
        _refreshCalendarWidgets();
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        ref.read(lmsControllerProvider).setForeground(false);
        // A startup sync waiting for resume has no Drive request in flight.
        if (_startupGateOpen &&
            (_startupOperation == null || _startupResumeWaiter != null)) {
          _syncBeforeBackgroundOrExit();
        }
        break;
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(notificationPermissionGrantsProvider, (_, _) {
      unawaited(_refillLocalNotifications());
    });
    ref.listen(eventFollowUpFailureProvider, (_, _) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            context.tr('일정 변경은 저장했어요. 알림이나 다른 기기 반영을 일부 마치지 못했어요.'),
          ),
          action: SnackBarAction(
            label: context.tr('다시 시도'),
            onPressed: () {
              unawaited(
                ref.read(eventCommandServiceProvider).retryPendingFollowUps(),
              );
            },
          ),
        ),
      );
    });
    ref.listen<AppSettings>(appSettingsProvider, (previous, next) {
      if (previous != next) {
        ref.read(lmsControllerProvider).settingsChanged();
        if (previous != null) {
          unawaited(
            _applyNotificationSettingsChange(
              NotificationSettingsChange.between(previous, next),
              next,
            ),
          );
        }
        if (previous?.themeMode != next.themeMode ||
            previous?.design != next.design) {
          _refreshCalendarWidgetTheme();
        } else {
          _refreshCalendarWidgets();
        }
      }
    });
    ref.listen(lmsControllerProvider, (_, _) {
      _refreshCalendarWidgets();
    });
    return StartupSyncGate(
      requiredAtStartup: _requiresStartupSync,
      showLocalImmediately: true,
      syncStatus: ref.read(googleDriveSyncServiceProvider).statusNotifier,
      synchronize: _synchronizeStartup,
      onContinue: () {
        _startupGateOpen = true;
        _scheduleSyncRestoreRetry();
        if (_startupOperation == null) unawaited(_refreshAcademicCalendars());
      },
      child: const UpdateFeaturesGate(child: MonthCalendarPage()),
    );
  }

  Future<void> _synchronizeStartup() async {
    final operation = _startupOperation ??= _runStartupSync();
    try {
      await operation;
    } finally {
      if (identical(_startupOperation, operation)) _startupOperation = null;
      if (mounted && _startupGateOpen) _scheduleSyncRestoreRetry();
      if (mounted && _startupGateOpen) unawaited(_refreshAcademicCalendars());
    }
  }

  Future<void> _runStartupSync() async {
    unawaited(_measureLocalCalendar());
    _startupInterrupted = !_isForeground;
    try {
      await _tryStartSyncIfConnected(startup: true);
    } on Object catch (error) {
      // iOS may not deliver Drive responses while inactive. Such a timeout is
      // not a final startup failure: retry once in the foreground.
      if (!mounted || !_startupInterrupted || !_isTransientSyncError(error)) {
        rethrow;
      }
      if (!_isForeground) {
        final waiter = _startupResumeWaiter = Completer<void>();
        await waiter.future;
        if (!mounted) rethrow;
      }
      _startupInterrupted = false;
      await _tryStartSyncIfConnected(startup: true);
    }
    if (!mounted) return;
    _refreshSettingsState();
    ref.invalidate(eventsInRangeProvider);
  }

  static bool get _isForeground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  void _completeStartupResumeWaiter() {
    final waiter = _startupResumeWaiter;
    _startupResumeWaiter = null;
    waiter?.complete();
  }

  static bool _isTransientSyncError(Object error) {
    if (error is GoogleDriveAuthException) return error.timedOut;
    final code = categorizeAnalyticsError(error);
    return isNetworkError(error) ||
        code == AnalyticsErrorCode.timeout ||
        code == AnalyticsErrorCode.network;
  }

  /// Primes the local calendar and reports when it is ready (once per process).
  Future<void> _measureLocalCalendar() =>
      StartupTiming.measure(StartupStage.localCalendar, _primeLocalCalendar)
          .then(
            (_) => recordStartupMilestone(
              ref,
              StartupStage.localCalendar,
              AnalyticsStartupMilestone.localCalendarReady,
            ),
          )
          .catchError((_) {});

  Future<void> _primeLocalCalendar() async {
    // Prime the actual stream providers used by the initial month/quick view,
    // week and selected-day sidebar, not a separate throwaway database query.
    final monday = ref.read(appSettingsProvider).weekStartsOnMonday;
    final month = ref.read(visibleMonthProvider);
    final selected = ref.read(selectedDateProvider);
    final day = DateTime(selected.year, selected.month, selected.day);
    final first = DateTime(month.year, month.month);
    DateTime weekStart(DateTime date) => date.subtract(
      Duration(days: monday ? date.weekday - 1 : date.weekday % 7),
    );
    final monthStart = weekStart(first);
    final selectedWeekStart = weekStart(day);
    for (final range in [
      CalendarRange(monthStart, monthStart.add(const Duration(days: 42))),
      CalendarRange(
        selectedWeekStart,
        selectedWeekStart.add(const Duration(days: 7)),
      ),
      CalendarRange(day, day.add(const Duration(days: 1))),
    ]) {
      if (!mounted) return;
      final provider = eventsInRangeProvider(range);
      final subscription = ref.listenManual(provider, (_, _) {});
      try {
        await ref.read(provider.future);
      } finally {
        subscription.close();
      }
    }
  }

  void _refreshCalendarWidgets() {
    unawaited(
      ref.read(calendarWidgetServiceProvider).refresh().catchError((_) {}),
    );
  }

  void _refreshCalendarWidgetTheme() {
    unawaited(
      ref.read(calendarWidgetServiceProvider).refreshTheme().catchError((_) {}),
    );
  }

  Future<void> _startSyncIfConnected() async {
    if (_startupOperation != null || !_startupGateOpen) return;
    final activeOperation = _syncStartOperation;
    if (activeOperation != null) {
      await activeOperation;
      return;
    }
    final operation = _tryStartSyncIfConnected();
    _syncStartOperation = operation;
    try {
      final started = await operation;
      if (started) {
        _cancelSyncRestoreRetry();
      } else {
        _scheduleSyncRestoreRetry();
      }
    } finally {
      if (identical(_syncStartOperation, operation)) {
        _syncStartOperation = null;
      }
      if (mounted) unawaited(_refreshAcademicCalendars());
    }
  }

  Future<void> _refreshAcademicCalendars() {
    final running = _academicRefreshOperation;
    if (running != null) {
      // A run that started before the window was active skipped LMS; once
      // resumed, run again after it instead of sharing its result.
      if (!_academicRefreshSkippedLms ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return running;
      }
      return running.then((_) {
        if (mounted) return _refreshAcademicCalendars();
      });
    }
    final operation = _refreshAcademicCalendarsImpl();
    _academicRefreshOperation = operation;
    return operation.whenComplete(() {
      if (identical(_academicRefreshOperation, operation)) {
        _academicRefreshOperation = null;
      }
    });
  }

  Future<void> _refreshAcademicCalendarsImpl() async {
    if (!mounted) return;
    final lms = ref.read(lmsControllerProvider);
    // Only an actually resumed window counts. Before the first lifecycle
    // message (null) Apple cannot host the private school browser yet, and an
    // automatic login started then fails with hostUnavailable. The resumed
    // lifecycle path runs this refresh again.
    final foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _academicRefreshSkippedLms = !foreground;
    lms.setForeground(foreground);
    // After the main Drive phase; it must not hold the startup gate open.
    // The private native browser needs an active application window.
    if (foreground) {
      try {
        await StartupTiming.measure(StartupStage.lms, () => lms.refresh());
      } on Object {
        // LMS failure must not prevent independent academic refresh.
      }
    }
    if (!mounted) return;
    if (ref.read(requiredUpdateVersionProvider).value != null) return;
    // Do not instantiate network/import services for users without a subscription.
    try {
      final store = ref.read(settingsRepositoryProvider).academicStore;
      if (!store.load().values.any((subscription) => subscription.enabled)) {
        return;
      }
      await StartupTiming.measure(
        StartupStage.academic,
        ref.read(academicCalendarServiceProvider).refreshIfDue,
      );
      if (mounted) _refreshSettingsState();
    } on Object {
      // Source errors are reported in academic settings, not as a startup failure.
    }
  }

  Future<bool> _tryStartSyncIfConnected({bool startup = false}) async {
    final settingsRepository = ref.read(settingsRepositoryProvider);
    final initialAccount = settingsRepository.dailyAccount();
    void ensureCurrentAccount() {
      final currentAccount = settingsRepository.dailyAccount();
      if (!mounted ||
          (startup &&
              (currentAccount?.id != initialAccount?.id ||
                  currentAccount?.googleAccount?.email !=
                      initialAccount?.googleAccount?.email))) {
        throw const GoogleDriveAuthException('계정이 변경되었습니다.');
      }
    }

    try {
      final auth = ref.read(googleDriveAuthServiceProvider);
      final account = await StartupTiming.measure(
        StartupStage.accountRestore,
        auth.restorePreviousSignIn,
      );
      ensureCurrentAccount();
      var dailyAccount = settingsRepository.dailyAccount();
      if (account != null && !settingsRepository.hasStoredDailyAccount) {
        // Migrate the pre-Daily-account Google session once. New Apple-only
        // accounts always persist first, so they never attach Google silently.
        await settingsRepository.saveGoogleAccount(
          GoogleAccount(email: account.email, displayName: account.displayName),
        );
        dailyAccount = settingsRepository.dailyAccount();
      }

      final linkedGoogleEmail = dailyAccount?.googleAccount?.email;
      if (linkedGoogleEmail == null) {
        if (startup) {
          throw const GoogleDriveAuthException('Google Drive 연결이 필요합니다.');
        }
        return false;
      }
      if (account != null &&
          linkedGoogleEmail.toLowerCase() != account.email.toLowerCase()) {
        if (startup) throw const GoogleDriveAuthException('계정이 변경되었습니다.');
        return false;
      }

      // This call is always non-interactive. It also restores desktop OAuth
      // tokens when account metadata was temporarily unavailable.
      final headers = await auth.authorizationHeaders();
      ensureCurrentAccount();
      if (headers == null) {
        if (startup) {
          throw const GoogleDriveAuthException('Google Drive 연결이 필요합니다.');
        }
        return false;
      }
      _listenForSyncedSettings();
      final initialOwner = _initialRestoreOwner;
      final initialRestore =
          initialOwner != null &&
          linkedGoogleEmail.toLowerCase() == initialOwner.toLowerCase();
      await StartupTiming.measure(
        StartupStage.drive,
        initialRestore
            ? () => ref
                  .read(googleDriveSyncServiceProvider)
                  .syncPendingChangesNow(restoreAfterBackup: true)
            : ref.read(syncServiceProvider).start,
      );
      ensureCurrentAccount();
      _servicesStarted = true;
      _syncRestoreRetryable = true;
      if (initialRestore) {
        _initialRestoreOwner = null;
        if (ref.read(onboardingRestoreOwnerProvider) == initialOwner) {
          ref.read(onboardingRestoreOwnerProvider.notifier).state = null;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              ref
                      .read(settingsRepositoryProvider)
                      .dailyAccount()
                      ?.googleAccount
                      ?.email
                      .toLowerCase() !=
                  initialOwner.toLowerCase()) {
            return;
          }
          unawaited(offerAcademicProfile(context, ref).catchError((_) {}));
        });
      }
      return true;
    } on Object catch (error) {
      _syncRestoreRetryable =
          error is! GoogleDriveAuthException || _isTransientSyncError(error);
      if (startup) rethrow;
      // Google Drive sync is optional; local calendar use stays available.
      return false;
    }
  }

  /// Clears the field too: [_scheduleSyncRestoreRetry] treats a non-null
  /// timer as "already scheduled", so a cancelled one would block retries.
  void _cancelSyncRestoreRetry() {
    _syncRestoreRetryTimer?.cancel();
    _syncRestoreRetryTimer = null;
    _syncRestoreRetryIndex = 0;
  }

  void _scheduleSyncRestoreRetry() {
    if (!mounted ||
        !_startupGateOpen ||
        _startupOperation != null ||
        _servicesStarted ||
        !_syncRestoreRetryable ||
        _syncRestoreRetryTimer != null) {
      return;
    }
    final linkedGoogleAccount = ref
        .read(settingsRepositoryProvider)
        .dailyAccount()
        ?.googleAccount;
    if (linkedGoogleAccount == null ||
        _syncRestoreRetryIndex >= _syncRestoreRetryDelays.length) {
      return;
    }
    final delay = _syncRestoreRetryDelays[_syncRestoreRetryIndex++];
    _syncRestoreRetryTimer = Timer(delay, () {
      _syncRestoreRetryTimer = null;
      if (mounted) {
        _startSyncIfConnected();
      }
    });
  }

  void _listenForSyncedSettings() {
    if (_settingsRevisionListener != null) {
      return;
    }
    void listener() => _refreshSettingsState();
    final notifier = ref
        .read(googleDriveSyncServiceProvider)
        .settingsRevisionNotifier;
    _settingsRevisionNotifier = notifier;
    _settingsRevisionListener = listener;
    notifier.addListener(listener);
  }

  void _syncBeforeBackgroundOrExit() {
    unawaited(
      Future.microtask(() async {
        await ref.read(googleDriveSyncServiceProvider).syncPendingChangesNow();
      }).catchError((_) {}),
    );
  }

  void _refreshSettingsState() {
    if (!mounted) return;
    ref.read(lmsControllerProvider).settingsChanged();
    final owner = ref
        .read(settingsRepositoryProvider)
        .dailyAccount()
        ?.googleAccount
        ?.email;
    final previousSettings = ref.read(appSettingsProvider);
    final nextSettings = ref.read(settingsRepositoryProvider).load();
    // The settings listener in [build] rebuilds the event reminders.
    ref.read(appSettingsProvider.notifier).state = nextSettings;
    final change = NotificationSettingsChange.between(
      previousSettings,
      nextSettings,
    );
    if (_scheduledLmsOwner != owner) {
      _scheduledLmsOwner = owner;
      if (!change.eventReminders) {
        unawaited(_reconcileAllEventSchedules().catchError((_) {}));
      }
    }
    if (change.briefing) {
      unawaited(_applyBriefingSettings(nextSettings).catchError((_) {}));
    }
  }

  /// Rebuilds what [change] made stale, wherever the settings were changed: a
  /// settings screen or a Drive restore. Whoever moves or switches the morning
  /// briefing reschedules it there; only its language is handled here.
  Future<void> _applyNotificationSettingsChange(
    NotificationSettingsChange change,
    AppSettings settings,
  ) async {
    if (!change.eventReminders) return;
    // The new values stay when a step fails; the next start rebuilds the
    // schedule again.
    if (change.language && settings.morningBriefingEnabled) {
      await _attempt(() => _applyBriefingSettings(settings));
    }
    await _attempt(() async {
      // The settings can arrive in the middle of a Drive restore, before its
      // events are merged. Reconcile from the merged events, not a snapshot.
      await ref.read(googleDriveSyncServiceProvider).whenIdle();
      if (!mounted) return;
      await _reconcileAllEventSchedules();
    });
  }

  Future<void> _applyBriefingSettings(AppSettings settings) {
    final notificationService = ref.read(notificationServiceProvider);
    return settings.morningBriefingEnabled
        ? notificationService.scheduleMorningBriefing(
            hour: settings.morningBriefingHour,
            minute: settings.morningBriefingMinute,
          )
        : notificationService.cancelMorningBriefing();
  }

  /// Runs one step of rebuilding the notifications. The next one runs even when
  /// this fails: a refused permission or a failed briefing must not leave the
  /// events without reminders.
  Future<void> _attempt(Future<void> Function() step) async {
    if (!mounted) return;
    try {
      await step();
    } on Object catch (error, stackTrace) {
      debugPrint('Local notification update failed: $error\n$stackTrace');
    }
  }

  /// Nothing here asks for a permission. Without one the reminders are
  /// scheduled as soon as the user allows it (#1412).
  Future<void> _startLocalNotificationServices() async {
    await _attempt(() => ref.read(notificationServiceProvider).initialize());
    await _refillLocalNotifications();
    if (mounted) {
      await ref.read(eventCommandServiceProvider).retryPendingFollowUps();
    }
  }

  Future<void> _refillLocalNotifications() async {
    await _attempt(() async {
      final settings = ref.read(appSettingsProvider);
      if (settings.morningBriefingEnabled) {
        await _applyBriefingSettings(settings);
      }
    });
    await _attempt(_reconcileAllEventSchedules);
  }
}

class _PendingSiriEventChange {
  const _PendingSiriEventChange({
    required this.token,
    required this.eventId,
    required this.reminderMinutesBefore,
  });

  final String token;
  final String eventId;
  final List<int> reminderMinutesBefore;

  static _PendingSiriEventChange? fromMap(Map<Object?, Object?> map) {
    final token = map['token'];
    final eventId = map['eventId'];
    if (token is! String || eventId is! String) return null;
    return _PendingSiriEventChange(
      token: token,
      eventId: eventId,
      reminderMinutesBefore:
          (map['reminderMinutesBefore'] as List<Object?>? ?? const [])
              .whereType<num>()
              .map((value) => value.toInt())
              .toList(),
    );
  }
}
