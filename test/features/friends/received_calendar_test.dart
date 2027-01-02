import 'dart:async';

import 'package:daily/app/daily_app.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/friends/application/received_service.dart';
import 'package:daily/features/friends/data/friends_api.dart';
import 'package:daily/features/friends/domain/friend_calendar.dart';
import 'package:daily/features/friends/presentation/friend_schedule_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;

import '../../support/daily_app_harness.dart';
import '../../support/university_regions_override.dart';

void main() {
  setUpDailyApp();

  testWidgets(
    'a shared event is on the page of the friend, not on the calendar',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'onboardingCompleted': true,
        'defaultCalendarView': 'month',
      });
      final settings = SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      );
      final now = DateTime.now();
      String date(int day) =>
          DateTime(now.year, now.month, day).toIso8601String().substring(0, 10);
      final calendar = FriendCalendar(
        uid: 'kim',
        nickname: '민지',
        tag: '1',
        items: [
          {
            'id': 'x',
            'startDate': date(now.day),
            'endDate': date(now.day + 1),
            'title': '회의',
          },
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            universityRegionsFromAsset(),
            settingsRepositoryProvider.overrideWithValue(settings),
            notificationServiceProvider.overrideWithValue(FakeNotification()),
            syncServiceProvider.overrideWithValue(FakeSync()),
            eventRepositoryProvider.overrideWithValue(FakeEventRepository()),
            googleDriveAuthServiceProvider.overrideWithValue(
              FakeGoogleDriveAuthService(),
            ),
            friendCalendarsProvider.overrideWithValue([calendar]),
          ],
          child: const DailyApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('회의'), findsNothing);

      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => const FriendSchedulePage(
              friend: Person(uid: 'kim', nickname: '민지'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('민지님의 일정'), findsOneWidget);
      // In the month and in the list of today.
      expect(find.text('회의'), findsNWidgets(2));
      await tester.tap(find.text('회의').last);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('다음').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('일정이 없어요.'), findsOneWidget);
      await tester.tap(find.text('오늘').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('회의'), findsNWidgets(2));
    },
  );

  test('a series that starts at a time the clock shows twice keeps it', () {
    tz_data.initializeTimeZones();
    // Both are 01:30 in New York, before and after the clock goes back.
    for (final startAt in [
      DateTime.utc(2027, 11, 7, 5, 30),
      DateTime.utc(2027, 11, 7, 6, 30),
    ]) {
      final event = FriendCalendar(
        uid: 'kim',
        nickname: '민지',
        tag: '1',
        items: [
          {
            'id': 'x',
            'startAt': startAt.toIso8601String(),
            'endAt': startAt.add(const Duration(hours: 1)).toIso8601String(),
            'timeZone': 'America/New_York',
            'recurrence': {'frequency': 'daily', 'interval': 1},
          },
        ],
      ).events.single;
      final found = event
          .inRange(
            DateTime.utc(2027, 11, 7),
            DateTime.utc(2027, 11, 8, 12),
            busy: '',
          )
          .toList();
      expect(found.map((event) => event.startAt.toUtc()), [
        startAt,
        DateTime.utc(2027, 11, 8, 6, 30),
      ]);
      expect(found.first.duration, const Duration(hours: 1));
    }
  });
}
