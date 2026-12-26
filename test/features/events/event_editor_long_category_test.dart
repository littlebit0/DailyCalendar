import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final long = EventCategory(
    id: 'long',
    label: '가' * 45,
    colorValue: 0xff336699,
  );

  for (final (name, size, platform) in [
    ('phone', const Size(390, 844), TargetPlatform.iOS),
    ('tablet', const Size(1280, 800), TargetPlatform.android),
    ('desktop', const Size(1200, 800), TargetPlatform.windows),
  ]) {
    for (final scale in [0.8, 1.3]) {
      testWidgets('a 45-character category fits the $name editor at $scale', (
        tester,
      ) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: platform),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: EventEditorDialog(
                initialDate: DateTime(2026, 5, 28),
                categories: [EventCategory.basic, long],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // The field is as wide as its widest item, chosen or not.
        expect(tester.takeException(), isNull);

        final field = find.byType(DropdownButtonFormField<EventCategory>);
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        await tester.tap(field);
        await tester.pumpAndSettle();
        await tester.tap(find.text(long.label).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final arrow = find.descendant(
          of: field,
          matching: find.byIcon(Icons.arrow_drop_down),
        );
        expect(
          tester.getRect(find.text(long.label).hitTestable()).right,
          lessThanOrEqualTo(tester.getRect(arrow).left),
        );
      });
    }
  }
}
