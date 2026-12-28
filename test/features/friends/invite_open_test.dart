import 'dart:async';

import 'package:daily/app/daily_app.dart';
import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/friends/application/friends_service.dart';
import 'package:daily/features/friends/application/invites.dart';
import 'package:daily/features/friends/data/friends_api.dart';
import 'package:daily/features/friends/presentation/friends_page.dart';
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

    // The same invitation again does not stack a second page.
    links.add('dailycalendar://invite/${FakeFriendServer.invite}');
    await tester.pumpAndSettle();
    expect(find.byType(FriendsPage, skipOffstage: false), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(FriendsPage), findsNothing);
  });
}
