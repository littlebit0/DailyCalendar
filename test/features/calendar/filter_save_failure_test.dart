import 'dart:async';

import 'package:daily/core/settings/settings_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_host.dart';

class _FailingCategorySettings extends SettingsRepository {
  _FailingCategorySettings({required super.preferences});

  late final Completer<void> saving;

  // Created here so that the error stays in the zone of the tap.
  @override
  Future<void> setCategoryHidden(String id, bool hidden) =>
      (saving = Completer<void>()).future;
}

void main() {
  testWidgets('a category filter that cannot be saved shows the stored value', (
    tester,
  ) async {
    late _FailingCategorySettings settings;
    await pumpCalendarPage(
      tester,
      size: const Size(1440, 900),
      settingsRepository: (preferences) =>
          settings = _FailingCategorySettings(preferences: preferences),
    );
    await tester.tap(find.byTooltip('검색/필터'));
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(SwitchListTile, '기본');
    bool selected() => tester.widget<SwitchListTile>(tile).value;
    expect(selected(), isTrue);

    // Telling the user is out of scope here (#1547), so the failure surfaces.
    final failures = <Object>[];
    await runZonedGuarded(
      () => tester.tap(tile),
      (error, _) => failures.add(error),
    );
    await tester.pump();
    expect(selected(), isFalse);

    settings.saving.completeError(StateError('settings storage unavailable'));
    await tester.pumpAndSettle();
    expect(failures, [isStateError]);
    expect(settings.load().hiddenCategoryIds, isEmpty);
    expect(selected(), isTrue);
  });
}
