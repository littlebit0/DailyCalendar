import 'package:daily/core/di/app_providers.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/calendar_page_host.dart';

class _NoResults extends Fake implements EventRepository {
  @override
  Future<List<CalendarEvent>> search(String query) async => const [];
}

/// The search layout must own one CurvedAnimation for the State's lifetime:
/// creating it in `build` registers a new status listener on the controller on
/// every rebuild (#175).
void main() {
  CurvedAnimation animation(WidgetTester tester) =>
      tester
              .widget<AnimatedBuilder>(
                find
                    .ancestor(
                      of: find.byKey(
                        const ValueKey('search-calendar-translation'),
                      ),
                      matching: find.byType(AnimatedBuilder),
                    )
                    .first,
              )
              .animation
          as CurvedAnimation;

  testWidgets('rebuilding the search panel reuses one animation', (
    tester,
  ) async {
    // A phone opens a search page of its own instead of this layout.
    await pumpCalendarPage(
      tester,
      size: const Size(900, 800),
      overrides: [
        visibleEventRepositoryProvider.overrideWithValue(_NoResults()),
      ],
    );
    final first = animation(tester);
    final parent = first.parent;

    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip('검색').first);
      await tester.pumpAndSettle();
      expect(first.value, 1);
      // Typing rebuilds the layout while the panel stays open.
      await tester.enterText(find.byType(TextField).first, '회의 $i');
      await tester.pumpAndSettle();
      expect(animation(tester), same(first));

      await tester.tap(find.byTooltip('검색 닫기').first);
      await tester.pumpAndSettle();
      expect(first.value, 0);
      expect(animation(tester), same(first));
      expect(first.parent, same(parent));
    }

    await tester.pumpWidget(const SizedBox.shrink());
    expect(first.isDisposed, isTrue);
    expect(tester.takeException(), isNull);
  });
}
