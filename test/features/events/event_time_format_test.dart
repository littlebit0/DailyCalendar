import 'package:daily/core/notifications/notification_settings_change.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/presentation/event_details_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../support/calendar_page_host.dart';

final _start = DateTime(2026, 12, 16, 15);
final _event = CalendarEvent(
  id: 'meeting',
  title: '회의',
  startAt: _start,
  endAt: DateTime(2026, 12, 16, 16, 30),
  allDay: false,
  category: EventCategory.basic,
  colorValue: EventCategory.basic.colorValue,
  createdAt: _start,
  updatedAt: _start,
);

void main() {
  setUpAll(() => initializeDateFormatting('ko'));

  for (final (use24, start, end) in [
    (true, '15:00', '16:30'),
    (false, '오후 3:00', '오후 4:30'),
  ]) {
    testWidgets('day list and details use the chosen format ($start)', (
      tester,
    ) async {
      await pumpCalendarPage(
        tester,
        change: (settings) => settings.copyWith(use24HourTime: use24),
        events: (_) => Stream.value([_event]),
        page: Scaffold(
          body: EventDetailsPanel(date: _start, events: [_event]),
        ),
      );
      expect(find.textContaining('$start - $end'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('event-open-meeting')));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp('$start - .*$end')), findsNWidgets(2));
    });

    test('home widgets use the chosen format ($start)', () {
      final snapshot = CalendarWidgetSnapshotBuilder.build(
        now: DateTime(2026, 12, 16, 9),
        settings: AppSettings(
          language: AppLanguage.korean,
          use24HourTime: use24,
        ),
        gridStart: DateTime(2026, 11, 29),
        monthEvents: [_event],
        allEvents: const [],
      );
      final today = (snapshot['todayEvents'] as List).cast<Map>().single;
      expect(today['timeLabel'], start);
    });
  }

  test('a new time format reschedules a briefing that is on', () {
    final on = AppSettings(morningBriefingEnabled: true);
    final off = on.copyWith(morningBriefingEnabled: false);
    NotificationSettingsChange change(AppSettings settings) =>
        NotificationSettingsChange.between(
          settings,
          settings.copyWith(use24HourTime: !settings.use24HourTime),
        );
    expect(change(on).briefing, isTrue);
    expect(change(on).eventReminders, isFalse);
    expect(change(off).isEmpty, isTrue);
  });
}
