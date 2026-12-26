import 'dart:async';
import 'dart:io';

import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/sync/startup_sync_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget app(
    Future<void> Function() sync, {
    bool required = true,
    VoidCallback? onContinue,
  }) => MaterialApp(
    home: StartupSyncGate(
      requiredAtStartup: required,
      synchronize: sync,
      onContinue: onContinue ?? () {},
      timeout: const Duration(seconds: 2),
      child: const Text('calendar'),
    ),
  );

  Widget localApp(
    Future<void> Function() sync, {
    ValueNotifier<GoogleDriveSyncStatus>? status,
  }) => MaterialApp(
    home: StartupSyncGate(
      requiredAtStartup: true,
      showLocalImmediately: true,
      syncStatus: status,
      synchronize: sync,
      onContinue: () {},
      timeout: const Duration(seconds: 2),
      child: const Text('calendar'),
    ),
  );

  testWidgets('issue90 calendar renders before slow external synchronization', (
    tester,
  ) async {
    final operation = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(
      localApp(() {
        calls++;
        return operation.future;
      }),
    );
    expect(find.text('calendar'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(find.text('calendar'), findsOneWidget);
    expect(calls, 1);
    operation.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('sync banner folds away instead of jumping the calendar', (
    tester,
  ) async {
    final operation = Completer<void>();
    await tester.pumpWidget(localApp(() => operation.future));
    expect(tester.getTopLeft(find.text('calendar')).dy, 0);
    // The banner folds in after the first frame too.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final bannerTop = tester.getTopLeft(find.text('calendar')).dy;
    expect(bannerTop, greaterThan(0));
    operation.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    final midway = tester.getTopLeft(find.text('calendar')).dy;
    expect(midway, greaterThan(0));
    expect(midway, lessThan(bannerTop));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('calendar')).dy, 0);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('issue1308 banner owns the top safe area while it is shown', (
    tester,
  ) async {
    const inset = 50.0;
    final paddings = <double>[];
    final operation = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: const EdgeInsets.only(top: inset),
            viewPadding: const EdgeInsets.only(top: inset),
          ),
          child: child!,
        ),
        home: StartupSyncGate(
          requiredAtStartup: true,
          showLocalImmediately: true,
          synchronize: () {
            if (++calls == 1) {
              return Future<void>.error(const SocketException('offline'));
            }
            return operation.future;
          },
          onContinue: () {},
          timeout: const Duration(seconds: 2),
          child: Builder(
            builder: (context) {
              paddings.add(MediaQuery.paddingOf(context).top);
              return const SafeArea(child: Text('calendar'));
            },
          ),
        ),
      ),
    );
    double calendarTop() => tester.getTopLeft(find.text('calendar')).dy;
    double bannerBottom() => tester
        .getBottomLeft(find.byKey(const ValueKey('startup-sync-banner')))
        .dy;

    // No banner yet: the calendar keeps its own top safe area.
    expect(paddings.last, inset);
    expect(calendarTop(), inset);

    // Failure banner already covers the status bar; no second inset below it.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('다시 시도'), findsOneWidget);
    expect(paddings.last, 0);
    expect(calendarTop(), bannerBottom());

    // Syncing banner behaves the same way.
    await tester.tap(find.text('다시 시도'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(paddings.last, 0);
    final shownTop = calendarTop();
    expect(shownTop, bannerBottom());

    // Folding away hands the inset back gradually instead of jumping.
    operation.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(calendarTop(), greaterThan(inset));
    expect(calendarTop(), lessThan(shownTop));
    await tester.pumpAndSettle();
    expect(paddings.last, inset);
    expect(calendarTop(), inset);
  });

  testWidgets(
    'issue90 failed Drive preserves calendar and manual retry recovers',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        localApp(() async {
          if (++calls == 1) {
            throw const SocketException('private-account-secret');
          }
        }),
      );
      await tester.pump();
      // Let the banner finish folding in before tapping its button.
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('calendar'), findsOneWidget);
      expect(find.textContaining('private-account-secret'), findsNothing);
      await tester.tap(find.text('다시 시도'));
      await tester.pump();
      expect(calls, 2);
      // The successful retry folds the banner away.
      await tester.pumpAndSettle();
      expect(find.text('calendar'), findsOneWidget);
      expect(find.text('다시 시도'), findsNothing);
    },
  );

  testWidgets('issue1340 a full Drive is named as the cause', (tester) async {
    const message = 'Google Drive 저장 공간이 부족해요. 공간을 비운 뒤 다시 동기화해 주세요.';
    await tester.pumpWidget(
      localApp(() async => throw const GoogleDriveSyncException(message)),
    );
    await tester.pump();
    expect(find.text(message), findsOneWidget);
  });

  testWidgets('issue90 automatic Drive recovery clears stale error', (
    tester,
  ) async {
    final status = ValueNotifier(const GoogleDriveSyncStatus());
    addTearDown(status.dispose);
    await tester.pumpWidget(
      localApp(() async {
        throw TimeoutException('private');
      }, status: status),
    );
    await tester.pump();
    expect(find.text('다시 시도'), findsOneWidget);
    status.value = GoogleDriveSyncStatus(lastSyncedAt: DateTime(2026, 10, 12));
    await tester.pump();
    expect(find.text('다시 시도'), findsNothing);
    expect(find.text('calendar'), findsOneWidget);
  });

  testWidgets(
    'issue90 controlled before-after: five seconds network excludes first frame',
    (tester) async {
      var enteredAt = DateTime(2000);
      for (final immediate in [false, true]) {
        final startedAt = tester.binding.clock.now();
        final external = Completer<void>();
        await tester.pumpWidget(
          MaterialApp(
            home: StartupSyncGate(
              key: ValueKey(immediate),
              requiredAtStartup: true,
              showLocalImmediately: immediate,
              synchronize: () => external.future,
              onContinue: () => enteredAt = tester.binding.clock.now(),
              child: const Text('calendar'),
            ),
          ),
        );
        expect(
          find.text('calendar'),
          immediate ? findsOneWidget : findsNothing,
        );
        await tester.pump(const Duration(seconds: 5));
        external.complete();
        await tester.pump();
        expect(find.text('calendar'), findsOneWidget);
        final blockedMs = enteredAt.difference(startedAt).inMilliseconds;
        expect(blockedMs, immediate ? 0 : 5000);
        // Fake-time scenario: legacy blocks all 5000ms; local-first blocks 0ms.
        debugPrint(
          'issue90 controlled network_ms=5000 local_first=$immediate '
          'network_blocked_ui_ms=$blockedMs',
        );
      }
    },
  );

  testWidgets('local account skips synchronization entirely', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      app(() async {
        calls++;
      }, required: false),
    );
    expect(find.text('calendar'), findsOneWidget);
    expect(calls, 0);
  });

  testWidgets('calendar waits for completion without a minimum delay', (
    tester,
  ) async {
    final operation = Completer<void>();
    await tester.pumpWidget(app(() => operation.future));
    expect(find.text('calendar'), findsNothing);
    operation.complete();
    await tester.pump();
    expect(find.text('calendar'), findsOneWidget);
  });

  testWidgets('failure stays at gate and retry waits for its own completion', (
    tester,
  ) async {
    var calls = 0;
    final retry = Completer<void>();
    await tester.pumpWidget(
      app(() {
        if (++calls == 1) throw StateError('offline');
        return retry.future;
      }),
    );
    await tester.pump();
    expect(find.text('calendar'), findsNothing);
    await tester.tap(find.text('다시 시도'));
    await tester.pump();
    expect(calls, 2);
    expect(find.text('calendar'), findsNothing);
    retry.complete();
    await tester.pump();
    expect(find.text('calendar'), findsOneWidget);
  });

  testWidgets('timeout retry joins live operation instead of duplicating it', (
    tester,
  ) async {
    var calls = 0;
    final operation = Completer<void>();
    await tester.pumpWidget(
      app(() {
        calls++;
        return operation.future;
      }),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('최신 데이터를 확인하지 못했어요.'), findsNothing);
    expect(find.text('계속 기다리기'), findsOneWidget);
    await tester.tap(find.text('계속 기다리기'));
    await tester.pump();
    expect(calls, 1);
    operation.complete();
    await tester.pump();
    expect(find.text('calendar'), findsOneWidget);
  });

  testWidgets('slow synchronization opens calendar when it succeeds later', (
    tester,
  ) async {
    var calls = 0;
    var entered = 0;
    final operation = Completer<void>();
    await tester.pumpWidget(
      app(() {
        calls++;
        return operation.future;
      }, onContinue: () => entered++),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('최신 데이터를 확인하는 데 시간이 걸리고 있어요.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('calendar'), findsNothing);
    operation.complete();
    await tester.pump();
    expect(find.text('calendar'), findsOneWidget);
    expect(calls, 1);
    expect(entered, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failure after UI deadline replaces waiting state and retries', (
    tester,
  ) async {
    var calls = 0;
    final operation = Completer<void>();
    await tester.pumpWidget(
      app(() {
        calls++;
        return calls == 1 ? operation.future : Future<void>.value();
      }),
    );
    await tester.pump(const Duration(seconds: 2));
    operation.completeError(const SocketException('private.example.test'));
    await tester.pump();
    expect(find.text('최신 데이터를 확인하지 못했어요.'), findsOneWidget);
    expect(find.text('네트워크 연결을 확인한 뒤 다시 시도해 주세요.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('private.example.test'), findsNothing);
    await tester.tap(find.text('다시 시도'));
    await tester.pump();
    expect(calls, 2);
    expect(find.text('calendar'), findsOneWidget);
  });

  testWidgets('transport timeout is an actual failure, not a live operation', (
    tester,
  ) async {
    await tester.pumpWidget(app(() async => throw TimeoutException('private')));
    await tester.pump();
    expect(find.text('최신 데이터를 확인하지 못했어요.'), findsOneWidget);
    expect(find.text('네트워크 연결을 확인한 뒤 다시 시도해 주세요.'), findsOneWidget);
    expect(find.text('계속 기다리기'), findsNothing);
  });

  final categorizedErrors = <String, (Object, String)>{
    'expired authorization': (
      const GoogleDriveAuthException('Google Drive 연결 시간이 지났어요. 다시 연결해 주세요.'),
      'Google Drive 연결 시간이 지났어요. 다시 연결해 주세요.',
    ),
    'malformed data': (
      const FormatException('private source', 'private calendar JSON'),
      '동기화 데이터의 형식을 확인하지 못했어요. 다시 시도해 주세요.',
    ),
    'malformed timetable': (
      const GoogleDriveSyncException(
        'Google Drive 시간표 데이터가 손상되었거나 지원하지 않는 형식이에요. 기존 데이터는 그대로 남아 있어요.',
      ),
      '동기화 데이터의 형식을 확인하지 못했어요. 다시 시도해 주세요.',
    ),
    'unknown auth detail': (
      const GoogleDriveAuthException('private account@example.test'),
      'Google Drive 연결을 확인해야 해요. 먼저 기기에 저장된 데이터로 계속해 주세요. 그다음 설정에서 연결 상태를 확인해 주세요.',
    ),
    'unknown error detail': (
      StateError('private event title'),
      '처리하지 못했어요. 잠시 후 다시 시도해 주세요.',
    ),
  };
  for (final entry in categorizedErrors.entries) {
    testWidgets('shows safe diagnostic for ${entry.key}', (tester) async {
      await tester.pumpWidget(app(() async => throw entry.value.$1));
      await tester.pump();
      expect(find.text(entry.value.$2), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      expect(find.text('calendar'), findsNothing);
    });
  }

  testWidgets(
    'continue is called only once if a slow operation later succeeds',
    (tester) async {
      final operation = Completer<void>();
      var entered = 0;
      await tester.pumpWidget(
        app(() => operation.future, onContinue: () => entered++),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.text('이 기기로 계속'));
      await tester.pump();
      operation.complete();
      await tester.pump();
      expect(find.text('calendar'), findsOneWidget);
      expect(entered, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('continue survives late errors and rebuilds without restarting', (
    tester,
  ) async {
    final operation = Completer<void>();
    var entered = 0;
    final widget = app(() => operation.future, onContinue: () => entered++);
    await tester.pumpWidget(widget);
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('이 기기로 계속'));
    await tester.pump();
    operation.completeError(StateError('late network failure'));
    await tester.pump();
    await tester.pumpWidget(widget);
    expect(find.text('calendar'), findsOneWidget);
    expect(entered, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposed gate ignores old completion', (tester) async {
    final operation = Completer<void>();
    var entered = 0;
    await tester.pumpWidget(
      app(() => operation.future, onContinue: () => entered++),
    );
    await tester.pumpWidget(const SizedBox());
    operation.complete();
    await tester.pump();
    expect(entered, 0);
    expect(tester.takeException(), isNull);
  });
}
