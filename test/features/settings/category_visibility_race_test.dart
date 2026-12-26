import 'dart:async';

import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/category_settings_host.dart';

/// Holds the first change of the settings until [gate] completes.
class _SlowFirstSave extends SettingsRepository {
  _SlowFirstSave({required super.preferences});

  Completer<void>? gate;

  Future<void> _wait() async {
    final held = gate;
    gate = null;
    await held?.future;
  }

  @override
  Future<void> save(
    AppSettings settings, {
    bool markSyncPending = true,
    AppSettings? changedFrom,
  }) async {
    await _wait();
    await super.save(
      settings,
      markSyncPending: markSyncPending,
      changedFrom: changedFrom,
    );
  }

  @override
  Future<void> setCategoryHidden(String id, bool hidden) async {
    await _wait();
    await super.setCategoryHidden(id, hidden);
  }
}

void main() {
  const first = EventCategory(id: 'first', label: '가', colorValue: 0xff10b981);
  const second = EventCategory(
    id: 'second',
    label: '나',
    colorValue: 0xffef4444,
  );

  Finder checkbox(EventCategory category) => find.descendant(
    of: find.byKey(ValueKey('category-${category.id}')),
    matching: find.byType(Checkbox),
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    testWidgets('two quick category choices are both kept, $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      late _SlowFirstSave settings;
      final page = await pumpCategorySettings(
        tester,
        custom: [first, second],
        repository: (preferences) =>
            settings = _SlowFirstSave(preferences: preferences),
      );

      Future<void> tapBothWhileSaving() async {
        final gate = settings.gate = Completer<void>();
        await tester.tap(checkbox(first));
        await tester.pump();
        await tester.tap(checkbox(second));
        await tester.pump();
        gate.complete();
        await tester.pumpAndSettle();
      }

      await tapBothWhileSaving();
      expect(
        settings.load().hiddenCategoryIds,
        unorderedEquals(['first', 'second']),
      );
      expect(tester.widget<Checkbox>(checkbox(first)).value, isFalse);
      expect(tester.widget<Checkbox>(checkbox(second)).value, isFalse);
      expect(page.drive.backups, 2);
      expect(page.widgets.refreshes, 2);

      await tapBothWhileSaving();
      expect(settings.load().hiddenCategoryIds, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('Windows shows a category choice before it is saved', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    late _SlowFirstSave settings;
    final page = await pumpCategorySettings(
      tester,
      custom: [first, second],
      repository: (preferences) =>
          settings = _SlowFirstSave(preferences: preferences),
    );
    final gate = settings.gate = Completer<void>();
    await tester.tap(checkbox(first));
    await tester.pump();
    expect(tester.widget<Checkbox>(checkbox(first)).value, isFalse);
    expect(settings.load().hiddenCategoryIds, isEmpty);
    await tester.tap(checkbox(second));
    await tester.pump(const Duration(seconds: 1));
    gate.complete();
    await tester.pumpAndSettle();
    expect(
      settings.load().hiddenCategoryIds,
      unorderedEquals(['first', 'second']),
    );
    expect(page.widgets.refreshes, 2);
    debugDefaultTargetPlatformOverride = null;
  });
}
