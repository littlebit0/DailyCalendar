import 'dart:convert';
import 'dart:io';

import 'package:daily/core/analytics/privacy_analytics_service.dart';
import 'package:daily/core/analytics/product_analytics.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every event name, attribute and fixed value the app can send. The Python
/// receiver's test reads the same file, so the two allow lists cannot drift
/// apart unnoticed (#1338). After a deliberate change, rewrite it with
/// `DAILY_UPDATE_ANALYTICS_EXAMPLE=1 flutter test <this file>`.
const _path = 'test/core/analytics/app_events.json';

void main() {
  test('the example file lists everything the app can send', () {
    final events = [
      for (final record in _records())
        {'name': record.name.wireName, 'attributes': record.attributes},
    ];
    expect(events.map((event) => event['name']).toSet(), {
      for (final name in AnalyticsEventName.values) name.wireName,
    });
    for (final event in events) {
      expect(
        isSafeAnalyticsEvent({
          'eventId': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          'occurredAt': '2026-08-21T00:00:00.000Z',
          ...event,
        }),
        isTrue,
        reason: '$event',
      );
    }
    final text = '[\n${events.map(jsonEncode).join(',\n')}\n]\n';
    if (Platform.environment['DAILY_UPDATE_ANALYTICS_EXAMPLE'] == '1') {
      File(_path).writeAsStringSync(text);
    }
    expect(jsonDecode(File(_path).readAsStringSync()), jsonDecode(text));
  });
}

Iterable<AnalyticsRecord> _records() sync* {
  const over = AnalyticsRecord.maxDurationMs + 1;
  const month = AnalyticsCalendarView.month;
  const create = AnalyticsEditorMode.create;
  const backup = AnalyticsSyncOperation.backup;
  const manual = AnalyticsTrigger.manual;
  const succeeded = AnalyticsOutcome.succeeded;
  final stages = {
    for (final (index, stage) in AnalyticsSyncStage.values.indexed)
      stage: index * 10,
  };

  for (final duration in [0, 25, over]) {
    yield AnalyticsRecord.appLoad(durationMs: duration);
  }
  for (final screen in AnalyticsScreen.values) {
    yield AnalyticsRecord.screenView(screen);
  }
  for (final view in AnalyticsCalendarView.values) {
    yield AnalyticsRecord.calendarViewChanged(view, trigger: manual);
  }
  for (final trigger in AnalyticsTrigger.values) {
    yield AnalyticsRecord.calendarViewChanged(month, trigger: trigger);
    yield AnalyticsRecord.eventEditorOpened(create, trigger: trigger);
    yield AnalyticsRecord.syncStarted(backup, trigger: trigger);
  }
  for (final mode in AnalyticsEditorMode.values) {
    yield AnalyticsRecord.eventEditorOpened(mode, trigger: manual);
    for (final outcome in AnalyticsOutcome.values) {
      yield AnalyticsRecord.eventEditorCompleted(
        mode,
        outcome: outcome,
        durationMs: over,
      );
    }
  }
  for (final succeeded in [true, false]) {
    for (final operation in AnalyticsOperation.values) {
      for (final phase in AnalyticsSavePhase.values) {
        yield AnalyticsRecord.eventSave(
          operation,
          succeeded: succeeded,
          durationMs: over,
          phase: phase,
        );
      }
    }
  }
  for (final feature in AnalyticsFeature.values) {
    yield AnalyticsRecord.featureUsed(feature, outcome: succeeded);
  }
  for (final outcome in AnalyticsOutcome.values) {
    yield AnalyticsRecord.featureUsed(
      AnalyticsFeature.search,
      outcome: outcome,
    );
    for (final operation in AnalyticsSyncOperation.values) {
      yield AnalyticsRecord.sync(
        operation,
        trigger: manual,
        outcome: outcome,
        durationMs: over,
        attempt: AnalyticsRecord.maxSyncAttempt,
        stageDurationsMs: stages,
      );
    }
  }
  for (final errorCode in AnalyticsErrorCode.values) {
    yield AnalyticsRecord.eventSave(
      AnalyticsOperation.create,
      succeeded: false,
      durationMs: 25,
      errorCode: errorCode,
    );
    yield AnalyticsRecord.sync(
      backup,
      trigger: manual,
      outcome: AnalyticsOutcome.failed,
      durationMs: 25,
      errorCode: errorCode,
    );
  }
  for (final operation in AnalyticsSyncOperation.values) {
    yield AnalyticsRecord.syncStarted(operation, trigger: manual, attempt: 2);
    for (final reason in AnalyticsSyncAbandonReason.values) {
      yield AnalyticsRecord.syncAbandoned(
        operation,
        trigger: manual,
        reason: reason,
        durationMs: over,
        attempt: 2,
      );
    }
  }
  for (final interaction in analyticsInteractionValues) {
    yield AnalyticsRecord.slowInteraction(
      interaction: interaction,
      durationMs: over,
      slowFrameCount: 1000,
    );
  }
  for (final milestone in AnalyticsStartupMilestone.values) {
    yield AnalyticsRecord.startupMilestone(milestone, durationMs: over);
  }
  for (final buildMode in AnalyticsBuildMode.values) {
    for (final (count, rate) in [(0, 0), (1000000, 1000)]) {
      yield AnalyticsRecord.frameSummary(
        frameCount: count,
        slowFrameCount: count,
        maxFrameMs: over,
        refreshRateHz: rate,
        buildMode: buildMode,
      );
    }
  }
  for (final method in AnalyticsLmsMethod.values) {
    yield AnalyticsRecord.lmsLogin(
      method: method,
      stage: AnalyticsLmsStage.session,
      result: AnalyticsLmsResult.succeeded,
    );
  }
  for (final stage in AnalyticsLmsStage.values) {
    yield AnalyticsRecord.lmsLogin(
      method: AnalyticsLmsMethod.manual,
      stage: stage,
      result: AnalyticsLmsResult.canceled,
    );
  }
  for (final cause in analyticsLmsCauseValues) {
    yield AnalyticsRecord.lmsLogin(
      method: AnalyticsLmsMethod.automatic,
      stage: AnalyticsLmsStage.authentication,
      result: AnalyticsLmsResult.failed,
      cause: cause,
    );
  }
  for (final reason in AnalyticsLmsSkipReason.values) {
    yield AnalyticsRecord.lmsLogin(
      method: AnalyticsLmsMethod.automatic,
      stage: AnalyticsLmsStage.credentials,
      result: AnalyticsLmsResult.skipped,
      skipReason: reason,
    );
  }
}
