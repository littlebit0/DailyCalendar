import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../localization/app_localizations.dart';
import 'google_drive_auth_service.dart';
import 'google_drive_sync_service.dart';

/// Only gates this mount's startup. A timeout releases the UI, not the live
/// operation: retries join it instead of starting a second merge or upload.
class StartupSyncGate extends StatefulWidget {
  const StartupSyncGate({
    super.key,
    required this.requiredAtStartup,
    required this.synchronize,
    required this.onContinue,
    required this.child,
    this.timeout = const Duration(seconds: 20),
    this.showLocalImmediately = false,
    this.syncStatus,
  });

  final bool requiredAtStartup;
  final Future<void> Function() synchronize;
  final VoidCallback onContinue;
  final Widget child;
  final Duration timeout;
  final bool showLocalImmediately;
  final ValueListenable<GoogleDriveSyncStatus>? syncStatus;

  @override
  State<StartupSyncGate> createState() => _StartupSyncGateState();
}

class _StartupSyncGateState extends State<StartupSyncGate> {
  Future<void>? _operation;
  bool _ready = false;
  bool _slow = false;
  _StartupFailure? _failure;
  int _attempt = 0;
  DateTime? _lastSyncedAt;

  @override
  void initState() {
    super.initState();
    _lastSyncedAt = widget.syncStatus?.value.lastSyncedAt;
    widget.syncStatus?.addListener(_syncStatusChanged);
    _ready = !widget.requiredAtStartup;
    if (!_ready) {
      if (widget.showLocalImmediately) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(_run());
          _continue();
        });
      } else {
        unawaited(_run());
      }
    }
  }

  @override
  void dispose() {
    widget.syncStatus?.removeListener(_syncStatusChanged);
    super.dispose();
  }

  void _syncStatusChanged() {
    final status = widget.syncStatus!.value;
    if (status.lastSyncedAt != _lastSyncedAt &&
        !status.syncing &&
        status.error == null) {
      _lastSyncedAt = status.lastSyncedAt;
      if (mounted && _failure != null && widget.showLocalImmediately) {
        setState(() => _failure = null);
      }
    }
  }

  Future<void> _run() async {
    final attempt = ++_attempt;
    setState(() {
      _slow = false;
      _failure = null;
    });
    final operation = _operation ??= _startOperation();
    try {
      await operation.timeout(widget.timeout);
    } on TimeoutException {
      if (!mounted ||
          (_ready && !widget.showLocalImmediately) ||
          attempt != _attempt) {
        return;
      }
      // A transport timeout completes the original operation with an error.
      // Only the UI deadline leaves an operation running in the background.
      if (identical(_operation, operation)) setState(() => _slow = true);
    } on Object {
      // The original future owns the failure, including errors after the UI
      // deadline. Never render exception text, which can include private data.
    }
  }

  Future<void> _startOperation() {
    final operation = Future<void>.sync(widget.synchronize);
    // Handle both outcomes on the original future, including a late failure
    // after timeout or after the user chose to enter the local calendar.
    unawaited(
      operation.then<void>(
        (_) {
          if (!identical(_operation, operation)) return;
          _operation = null;
          if (mounted) {
            if (!_ready) {
              _continue();
            } else if (widget.showLocalImmediately) {
              setState(() {
                _failure = null;
                _slow = false;
              });
            }
          }
        },
        onError: (Object error, StackTrace stack) {
          if (!identical(_operation, operation)) return;
          _operation = null;
          final failure = _StartupFailure.fromError(error);
          debugPrint('StartupSyncGate.failure category=${failure.code}');
          if (!mounted || (_ready && !widget.showLocalImmediately)) return;
          setState(() {
            _slow = false;
            _failure = failure;
          });
        },
      ),
    );
    return operation;
  }

  void _continue() {
    if (_ready) return;
    if (!widget.showLocalImmediately) ++_attempt;
    setState(() => _ready = true);
    widget.onContinue();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.showLocalImmediately) {
      final strings = AppLocalizations.of(context);
      final showBanner = _operation != null || _failure != null;
      final reduceMotion =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      return Column(
        children: [
          // The banner folds in and out instead of jumping the whole calendar
          // up or down by its height when a sync starts or ends.
          AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [...previous, ?current],
            ),
            transitionBuilder: (child, animation) => SizeTransition(
              sizeFactor: animation,
              alignment: Alignment.topCenter,
              child: FadeTransition(opacity: animation, child: child),
            ),
            child: !showBanner
                ? const SizedBox(
                    key: ValueKey('startup-sync-banner-hidden'),
                    width: double.infinity,
                  )
                : Material(
                    key: const ValueKey('startup-sync-banner'),
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            if (_operation != null)
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            else
                              const Icon(Icons.sync_problem_outlined, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Semantics(
                                liveRegion: true,
                                child: Text(
                                  strings.text(
                                    _failure?.message ??
                                        'Google Drive와 동기화 중 · 저장된 일정을 쓸 수 있어요.',
                                  ),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            ),
                            if (_operation == null)
                              TextButton(
                                onPressed: _run,
                                child: Text(strings.text('다시 시도')),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
          // The banner's SafeArea already covers the top inset, so the calendar
          // below must not add it again. The inset is handed over on the same
          // curve the banner folds with, so the calendar never jumps.
          Expanded(
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: showBanner ? 1 : 0),
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: widget.child,
              builder: (context, shown, child) {
                final media = MediaQuery.of(context);
                final consumed = media.padding.top * shown;
                return MediaQuery(
                  data: media.copyWith(
                    padding: media.padding.copyWith(
                      top: media.padding.top - consumed,
                    ),
                    viewPadding: media.viewPadding.copyWith(
                      top: math.max(0, media.viewPadding.top - consumed),
                    ),
                  ),
                  child: child!,
                );
              },
            ),
          ),
        ],
      );
    }
    if (_ready) return widget.child;
    final strings = AppLocalizations.of(context);
    final failure = _failure;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (failure == null) const CircularProgressIndicator(),
                  const SizedBox(height: 24),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      strings.text(
                        failure != null
                            ? '최신 데이터를 확인하지 못했어요.'
                            : _slow
                            ? '최신 데이터를 확인하는 데 시간이 걸리고 있어요.'
                            : '최신 일정을 확인하고 있어요.',
                      ),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (_slow || failure != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      strings.text(
                        failure?.message ?? '동기화를 계속하고 있어요. 끝나면 캘린더가 자동으로 열려요.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      strings.text(
                        '기기에 저장된 데이터로 계속할 수 있어요. 다른 기기의 변경은 아직 반영되지 않았을 수 있어요.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: _run,
                      icon: const Icon(Icons.refresh),
                      label: Text(strings.text(_slow ? '계속 기다리기' : '다시 시도')),
                    ),
                    TextButton(
                      onPressed: _continue,
                      child: Text(strings.text('이 기기로 계속')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _StartupFailure {
  network('network', '네트워크 연결을 확인한 뒤 다시 시도해 주세요.'),
  expiredAuth('expired_auth', 'Google Drive 연결 시간이 지났어요. 다시 연결해 주세요.'),
  permission('permission', 'Google Drive 권한이 부족해요. 다시 연결해서 권한을 허용해 주세요.'),
  auth(
    'auth',
    'Google Drive 연결을 확인해야 해요. 먼저 기기에 저장된 데이터로 계속해 주세요. 그다음 설정에서 연결 상태를 확인해 주세요.',
  ),
  changedAccount('changed_account', '동기화 중에 연결된 계정이 바뀌었어요. 다시 시도해 주세요.'),
  malformedData('malformed_data', '동기화 데이터의 형식을 확인하지 못했어요. 다시 시도해 주세요.'),
  rateLimited('rate_limited', 'Google Drive 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.'),
  server('server', 'Google Drive가 잠시 불안정해요. 잠시 후 다시 시도해 주세요.'),
  storageFull(
    'storage_full',
    'Google Drive 저장 공간이 부족해요. 공간을 비운 뒤 다시 동기화해 주세요.',
  ),
  unknown('unknown', '처리하지 못했어요. 잠시 후 다시 시도해 주세요.');

  const _StartupFailure(this.code, this.message);

  final String code;
  final String message;

  static _StartupFailure fromError(Object error) {
    if (isNetworkError(error)) return network;
    if (error is FormatException) return malformedData;
    // These exact messages originate in our auth/Drive adapters. Arbitrary
    // exception strings, API response bodies, account IDs and paths stay private.
    final message = switch (error) {
      GoogleDriveAuthException() => error.message,
      GoogleDriveSyncException() => error.message,
      _ => null,
    };
    return switch (message) {
      'Google Drive 연결 시간이 지났어요. 다시 연결해 주세요.' => expiredAuth,
      'Google Drive 권한이 부족해요. 다시 연결해서 권한을 허용해 주세요.' => permission,
      '계정이 변경되었습니다.' || 'Google Drive 계정이 바뀌었어요.' => changedAccount,
      'Google 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.' ||
      'Google Drive 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.' => rateLimited,
      'Google Drive 연결이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.' ||
      'Google Drive가 잠시 불안정해요. 잠시 후 다시 시도해 주세요.' => server,
      'Google Drive 저장 공간이 부족해요. 공간을 비운 뒤 다시 동기화해 주세요.' => storageFull,
      'Google Drive 연결이 너무 오래 걸렸어요. 네트워크를 확인한 뒤 다시 시도해 주세요.' => network,
      'Google Drive 일정 백업이 손상되었어요.' ||
      'Google Drive 설정 백업이 손상되었어요.' ||
      'Google Drive 시간표 데이터가 손상되었거나 지원하지 않는 형식이에요. 기존 데이터는 그대로 남아 있어요.' =>
        malformedData,
      _ => error is GoogleDriveAuthException ? auth : unknown,
    };
  }
}
