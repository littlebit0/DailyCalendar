import 'dart:async';

import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/theme/daily_ui.dart';
import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_host.dart';

// The sheet's search field blinks its cursor, so it never settles.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Pumps until [future] completes, so queued saves and frames both run.
Future<void> _until(WidgetTester tester, Future<Object?> future) async {
  var done = false;
  unawaited(future.whenComplete(() => done = true));
  for (var i = 0; i < 200 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(done, isTrue, reason: 'save did not finish');
  await future;
  await _frames(tester);
}

final _unlisted = EventCategory.custom(label: '업무', colorValue: 0xff884422);
final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  late SettingsRepository settings;
  late ProviderContainer container;

  Future<void> openSheet(
    WidgetTester tester, {
    ValueNotifier<bool>? showPage,
  }) async {
    (:settings, :container) = await pumpCalendarPage(
      tester,
      size: const Size(1440, 900),
      theme: DailyTheme.light().copyWith(platform: TargetPlatform.macOS),
      page: showPage == null
          ? const MonthCalendarPage()
          : ValueListenableBuilder<bool>(
              valueListenable: showPage,
              builder: (_, shown, _) =>
                  shown ? const MonthCalendarPage() : const SizedBox.shrink(),
            ),
      unlistedCategories: [_unlisted],
    );
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is DailyIconAction && widget.tooltip == '검색/필터',
      ),
    );
    await _frames(tester);
  }

  // Stands in for a Drive restore or another screen: stored, then published.
  Future<void> externally(
    WidgetTester tester,
    Future<void> Function() change,
  ) async {
    await _until(tester, change());
    container.read(appSettingsProvider.notifier).state = settings.load();
    await _frames(tester);
  }

  SwitchListTile tile(WidgetTester tester, String id) =>
      tester.widget(find.byKey(ValueKey('filter-category-$id')));

  Set<String> storedHidden() => settings.load().hiddenCategoryIds.toSet();

  Future<void> toggle(WidgetTester tester, String id) async {
    final hide = tile(tester, id).value;
    tile(tester, id).onChanged!(!hide);
    // The sheet's save runs in the settings queue; wait for it to land.
    await _until(
      tester,
      Future.doWhile(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return storedHidden().contains(id) != hide;
      }),
    );
  }

  testWidgets('an open sheet follows and keeps external hide changes', (
    tester,
  ) async {
    await openSheet(tester);
    final ids = settings.load().categories.map((c) => c.id).toList();
    final a = ids[0];
    final b = ids[1];
    expect(tile(tester, a).value, isTrue);

    await externally(tester, () => settings.setCategoryHidden(a, true));
    expect(tile(tester, a).value, isFalse);

    await toggle(tester, b);
    expect(storedHidden(), {a, b});
    expect(tile(tester, a).value, isFalse);
    expect(tile(tester, b).value, isFalse);

    await externally(tester, () => settings.setCategoryHidden(a, false));
    expect(tile(tester, a).value, isTrue);

    await toggle(tester, b);
    expect(storedHidden(), isEmpty, reason: 'A must not be hidden again');
    expect(tile(tester, b).value, isTrue);
  }, variant: _macOS);

  testWidgets('a category outside the list can be hidden and shown (#1579)', (
    tester,
  ) async {
    bool filterSelected() => tester
        .widget<DailyIconAction>(
          find.byWidgetPredicate(
            (widget) => widget is DailyIconAction && widget.tooltip == '검색/필터',
          ),
        )
        .selected;
    SwitchListTile unlisted() => tile(tester, _unlisted.id);
    await openSheet(tester);
    expect(unlisted().value, isTrue);
    expect(filterSelected(), isFalse);
    for (final hide in [true, false]) {
      unlisted().onChanged!(!hide);
      await _until(
        tester,
        Future.doWhile(() async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return storedHidden().contains(_unlisted.id) != hide;
        }),
      );
      expect(unlisted().value, !hide);
      expect(filterSelected(), hide);
    }
  }, variant: _macOS);

  testWidgets('repeated and concurrent toggles all land', (tester) async {
    await openSheet(tester);
    final ids = settings.load().categories.map((c) => c.id).toList();
    final a = ids[0];
    final b = ids[1];
    final onA = tile(tester, a).onChanged!;
    final onB = tile(tester, b).onChanged!;
    // Fired back to back, before any of the saves completes.
    onA(false);
    onB(false);
    onB(true);
    onB(false);
    await _until(
      tester,
      Future.doWhile(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return storedHidden().length != 2;
      }),
    );
    await _until(
      tester,
      Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    expect(storedHidden(), {a, b});
    expect(tile(tester, a).value, isFalse);
    expect(tile(tester, b).value, isFalse);
  }, variant: _macOS);

  testWidgets('display switches follow external changes', (tester) async {
    await openSheet(tester);
    SwitchListTile tile(String title) => tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, title),
    );
    final holidays = settings.load().calendarShowHolidays;
    expect(tile('공휴일 표시').value, holidays);
    await externally(
      tester,
      () => settings.save(
        settings.load().copyWith(
          calendarShowHolidays: !holidays,
          calendarDdayOnly: true,
        ),
      ),
    );
    expect(tile('공휴일 표시').value, !holidays);
    expect(tile('D-day 일정만 보기').value, isTrue);
  }, variant: _macOS);

  testWidgets(
    'the sheet still saves after the calendar page is gone (#966)',
    (tester) async {
      final showPage = ValueNotifier(true);
      await openSheet(tester, showPage: showPage);
      showPage.value = false;
      await _frames(tester);
      expect(find.byType(MonthCalendarPage), findsNothing);

      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'D-day 일정만 보기'),
          )
          .onChanged!(true);
      await _until(
        tester,
        Future.doWhile(() async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return !settings.load().calendarDdayOnly;
        }),
      );
      expect(tester.takeException(), isNull);
      expect(container.read(appSettingsProvider).calendarDdayOnly, isTrue);
      final id = settings.load().categories.first.id;
      tile(tester, id).onChanged!(false);
      await _until(
        tester,
        Future.doWhile(() async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return !storedHidden().contains(id);
        }),
      );
      expect(storedHidden(), {id});
      expect(
        container.read(appSettingsProvider).hiddenCategoryIds,
        contains(id),
      );
    },
    variant: _macOS,
  );
}
