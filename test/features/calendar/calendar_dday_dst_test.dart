import 'package:daily/core/calendar/calendar_period_label.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/time/calendar_clock.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// CI also runs this in America/New_York, where 2026-03-08 has 23 hours and
/// 2026-11-01 has 25.
void main() {
  setUpAll(() => initializeDateFormatting('en'));

  test('D-day counts calendar days across a daylight-saving change', () {
    String label(DateTime event, DateTime today) =>
        calendarDdayLabel(event, today);
    expect(label(DateTime(2026, 3, 9), DateTime(2026, 3, 7)), 'D-2');
    expect(label(DateTime(2026, 3, 9), DateTime(2026, 3, 8)), 'D-1');
    expect(label(DateTime(2026, 3, 8, 23), DateTime(2026, 3, 8)), 'D-day');
    expect(label(DateTime(2026, 3, 7), DateTime(2026, 3, 9)), 'D+2');
    expect(label(DateTime(2026, 11, 2), DateTime(2026, 10, 31)), 'D-2');
    expect(label(DateTime(2026, 7, 20), DateTime(2026, 7, 17)), 'D-3');
  });

  for (final (today, expected) in [
    (DateTime(2026, 3, 7), 'D-2'),
    (DateTime(2026, 3, 8), 'D-1'),
  ]) {
    testWidgets('the day list and the details show $expected on $today', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final event = CalendarEvent(
        id: 'dday',
        title: '시험',
        startAt: DateTime(2026, 3, 9, 10),
        endAt: DateTime(2026, 3, 9, 11),
        allDay: false,
        category: EventCategory.basic,
        colorValue: EventCategory.basic.colorValue,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        showDday: true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            eventsInRangeProvider.overrideWith(
              (ref, range) => Stream.value([event]),
            ),
          ],
          child: CalendarClockScope(
            now: () => today.add(const Duration(hours: 9)),
            child: MaterialApp(
              home: Scaffold(
                body: EventDetailsPanel(date: event.startAt, events: [event]),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('$expected · '), findsOneWidget);

      await tester.tap(find.text('시험'));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.text(expected), findsOneWidget);
    });
  }
}
