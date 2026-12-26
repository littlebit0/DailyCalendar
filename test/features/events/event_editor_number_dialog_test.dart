import 'package:daily/features/events/presentation/event_editor_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The number dialog's field rebuilds while the route animates out: it loses
  // focus, and on phones the keyboard slides away.
  for (final keyboard in [false, true]) {
    for (final action in ['취소', '적용']) {
      testWidgets(
        '$action with the caret in the field closes cleanly, keyboard=$keyboard',
        (tester) async {
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: EventEditorDialog(initialDate: DateTime(2026, 5, 28)),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('반복 없음'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('반복 없음'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('매일').last);
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('1일마다'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('1일마다'));
          await tester.pumpAndSettle();

          await tester.tap(find.byType(TextField).last);
          await tester.pump();
          if (keyboard) {
            tester.view.viewInsets = const FakeViewPadding(bottom: 600);
            await tester.pumpAndSettle();
          }
          await tester.enterText(find.byType(TextField).last, '3');
          await tester.tap(find.text(action).last);
          for (var inset = 500.0; keyboard && inset >= 0; inset -= 100) {
            tester.view.viewInsets = FakeViewPadding(bottom: inset);
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            find.text(action == '적용' ? '3일마다' : '1일마다'),
            findsOneWidget,
          );
        },
      );
    }
  }
}
