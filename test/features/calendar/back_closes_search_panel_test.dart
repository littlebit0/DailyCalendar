import 'package:daily/features/calendar/presentation/month_calendar_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_host.dart';

// #965: the search panel is page state, not a route, so Android's back button
// popped the root route and left the app instead of closing the panel.
void main() {
  testWidgets(
    'back closes the open search panel and only then leaves the app',
    (tester) async {
      var appExits = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemNavigator.pop') appExits++;
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpCalendarPage(tester);

      await tester.tap(find.byTooltip('검색').first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('검색 닫기'), findsWidgets);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('검색 닫기'), findsNothing);
      expect(find.byType(MonthCalendarPage), findsOneWidget);
      expect(appExits, 0);

      // Nothing left to close: back behaves as before and leaves the app.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(appExits, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
