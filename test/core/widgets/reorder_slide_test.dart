import 'package:daily/core/widgets/reorder_slide.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget list(List<String> order, Object trigger, {bool reduceMotion = false}) {
    return MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var index = 0; index < order.length; index++)
              ReorderSlide(
                key: ValueKey(order[index]),
                index: index,
                trigger: trigger,
                child: SizedBox(
                  key: ValueKey('row-${order[index]}'),
                  height: 40,
                  width: 100,
                ),
              ),
          ],
        ),
      ),
    );
  }

  double top(WidgetTester tester, String id) =>
      tester.getTopLeft(find.byKey(ValueKey('row-$id'))).dy;

  testWidgets('a moved row starts where it was and slides to its slot', (
    tester,
  ) async {
    await tester.pumpWidget(list(['a', 'b', 'c'], 0));
    expect(top(tester, 'a'), 0);

    await tester.pumpWidget(list(['b', 'c', 'a'], 1));
    // First frame: still drawn at the old spots, no jump.
    expect(top(tester, 'a'), 0);
    expect(top(tester, 'b'), 40);

    await tester.pump();
    expect(top(tester, 'a'), 0);
    await tester.pump(const Duration(milliseconds: 140));
    expect(top(tester, 'a'), inExclusiveRange(0, 80));

    await tester.pumpAndSettle();
    expect(top(tester, 'a'), 80);
    expect(top(tester, 'b'), 0);
  });

  testWidgets('same trigger or reduce motion moves without animation', (
    tester,
  ) async {
    await tester.pumpWidget(list(['a', 'b'], 0));
    await tester.pumpWidget(list(['b', 'a'], 0));
    expect(top(tester, 'a'), 40);

    await tester.pumpWidget(list(['a', 'b'], 1, reduceMotion: true));
    await tester.pumpWidget(list(['b', 'a'], 2, reduceMotion: true));
    expect(top(tester, 'a'), 40);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
