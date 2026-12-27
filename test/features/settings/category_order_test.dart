import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/category_settings_host.dart';

class _FailingUpdates extends SettingsRepository {
  _FailingUpdates({required super.preferences});

  bool fail = false;

  @override
  Future<void> updateLatest(
    AppSettings Function(AppSettings latest) update,
  ) async {
    if (fail) throw StateError('settings storage unavailable');
    await super.updateLatest(update);
  }
}

void main() {
  const first = EventCategory(id: 'first', label: '가', colorValue: 0xff10b981);
  const second = EventCategory(
    id: 'second',
    label: '나',
    colorValue: 0xffef4444,
  );

  List<String> ids(AppSettings settings) =>
      settings.categories.map((category) => category.id).toList();

  /// Moves [id] to the top, as dropping its row there does.
  void moveToTop(WidgetTester tester, List<String> order, String id) => tester
      .widget<ReorderableListView>(
        find.byKey(const ValueKey('category-reorder-list')),
      )
      .onReorderItem!(order.indexOf(id), 0);

  testWidgets('cancelling the deletion of an empty category keeps it', (
    tester,
  ) async {
    final page = await pumpCategorySettings(tester, custom: [first]);
    final delete = find.descendant(
      of: find.byKey(const ValueKey('category-first')),
      matching: find.byTooltip('분류 삭제'),
    );
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text('"가" 분류를 삭제할까요?'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(ids(page.settings.load()), contains('first'));

    // The same dialog does delete it when confirmed.
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pumpAndSettle();
    expect(ids(page.settings.load()), isNot(contains('first')));
  });

  testWidgets('reordering keeps a category merged while the screen is open', (
    tester,
  ) async {
    final page = await pumpCategorySettings(tester, custom: [first, second]);
    final shown = ids(page.settings.load());
    // Stands in for a Drive merge: stored, but this screen is not rebuilt.
    await page.settings.ensureCategory(
      const EventCategory(id: 'merged', label: '합침', colorValue: 0xff7c3aed),
    );

    moveToTop(tester, shown, 'second');
    await tester.pumpAndSettle();
    expect(ids(page.settings.load()), [
      'second',
      ...shown.where((id) => id != 'second'),
      'merged',
    ]);
    expect(find.byKey(const ValueKey('category-merged')), findsOneWidget);
  });

  testWidgets('a failed reorder shows the stored order again and says so', (
    tester,
  ) async {
    late _FailingUpdates settings;
    final page = await pumpCategorySettings(
      tester,
      custom: [first, second],
      repository: (preferences) =>
          settings = _FailingUpdates(preferences: preferences),
    );
    final stored = ids(settings.load());
    settings.fail = true;

    moveToTop(tester, stored, 'second');
    await tester.pumpAndSettle();
    expect(ids(settings.load()), stored);
    expect(ids(page.container.read(appSettingsProvider)), stored);
    final tops = [
      for (final id in stored)
        tester.getTopLeft(find.byKey(ValueKey('category-$id'))).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(find.text('선택을 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
  });
}
