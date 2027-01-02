import 'dart:async';

import 'package:daily/app/daily_app.dart';
import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/friends/application/friends_service.dart';
import 'package:daily/features/friends/application/invites.dart';
import 'package:daily/features/friends/data/friends_api.dart';
import 'package:daily/features/friends/presentation/friends_page.dart';
import 'package:daily/features/settings/presentation/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/daily_app_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/fake_friend_server.dart';
import '../../support/university_regions_override.dart';

void main() {
  setUpDailyApp();

  testWidgets('an invitation opens the friend page over whatever is open', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    FlutterSecureStorage.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    final links = StreamController<String>();
    addTearDown(links.close);
    // The link that launched the app is there before the calendar is.
    links.add('dailycalendar://invite/${FakeFriendServer.invite}');
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
          openedLinksProvider.overrideWithValue(links.stream),
          friendsServiceProvider.overrideWithValue(
            FriendsService(
              api: FriendsApi(
                Uri.parse('https://friends.test'),
                httpClient: FakeFriendServer().client,
              ),
              settings: settings,
              googleAuth: FakeGoogleAuth(null),
              appleSignIn: AppleSignInService(
                settingsRepository: settings,
                targetPlatform: TargetPlatform.android,
              ),
            ),
          ),
        ],
        child: const DailyApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FriendsPage), findsOneWidget);
    expect(find.textContaining('친구의 초대를 받았어요'), findsOneWidget);

    // It is a page of the bottom bar.
    final bar = find.byKey(const ValueKey('calendar-bottom-bar'));
    double x(String label) => tester
        .getCenter(find.descendant(of: bar, matching: find.byTooltip(label)))
        .dx;
    expect(x('친구'), greaterThan(x('잊모기')));
    await tester.tap(find.byTooltip('캘린더'));
    await tester.pumpAndSettle();
    expect(find.byType(FriendsPage), findsNothing);
    await tester.tap(find.byTooltip('친구'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('friends-primary-title')), findsOneWidget);
    expect(find.byType(FriendsPage), findsOneWidget);

    // An invitation closes what covers the page, and stacks no second one.
    await tester.tap(find.byTooltip('설정'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    links.add('dailycalendar://invite/${FakeFriendServer.invite}');
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.byType(FriendsPage, skipOffstage: false), findsOneWidget);
  });
}
