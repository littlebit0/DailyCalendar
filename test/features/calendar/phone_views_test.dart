import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/features/calendar/widgets/calendar_line_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_harness.dart';

void main() {
  for (final design in DailyDesign.values) {
    for (final (size, scale) in const [
      (Size(320, 568), 1.3),
      (Size(360, 616), 1.0),
      (Size(375, 667), 1.0),
      (Size(640, 360), 1.0),
    ]) {
      testWidgets('${design.name}, $size: views above, pages below', (
        tester,
      ) async {
        await CalendarPageHarness.pump(
          tester,
          size: size,
          textScale: scale,
          platform: TargetPlatform.android,
          digestAvailable: true,
          date: DateTime(2026, 8, 17),
          events: [pageEvent('회의', DateTime(2026, 8, 17, 9))],
          configure: (settings) => settings.copyWith(design: design),
        );
        final bar = find.byType(CalendarLineBar);
        for (final page in ['캘린더', '시간표', '잊모기', 'AI']) {
          expect(
            find.descendant(of: bar, matching: find.byTooltip(page)),
            findsOneWidget,
          );
        }
        for (final view in ['주간', '일간', '빠른 보기', '월간']) {
          final button = find.byTooltip(view);
          expect(find.descendant(of: bar, matching: button), findsNothing);
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: view);
        }
        for (final page in ['AI', '잊모기', '시간표', '캘린더']) {
          await tester.tap(
            find.descendant(of: bar, matching: find.byTooltip(page)),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: page);
        }
        expect(find.byTooltip('월간'), findsOneWidget);
        await CalendarPageHarness.dispose(tester);
      });
    }
  }
}
