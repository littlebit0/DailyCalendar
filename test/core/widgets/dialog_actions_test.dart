import 'package:daily/app/daily_theme.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/widgets/dialog_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, DailyDesign design) =>
      tester.pumpWidget(
        MaterialApp(
          theme: DailyTheme.light(design),
          home: Builder(
            builder: (context) => AlertDialog(
              title: const Text('제목'),
              actions: dialogActions(context, [
                TextButton(onPressed: () {}, child: const Text('취소')),
                TextButton(onPressed: () {}, child: const Text('이 일정만')),
                FilledButton(onPressed: () {}, child: const Text('전체')),
              ]),
            ),
          ),
        ),
      );

  testWidgets('a design stacks the answers above the way out', (tester) async {
    await pump(tester, DailyDesign.line);
    final tops = [
      for (final text in ['이 일정만', '전체', '취소'])
        tester.getTopLeft(find.text(text)).dy,
    ];
    expect(tops[0], lessThan(tops[1]));
    expect(tops[1], lessThan(tops[2]));
    expect(tester.getSize(find.byType(FilledButton)).width, 320);
  });

  testWidgets('the default design keeps them in a row', (tester) async {
    await pump(tester, DailyDesign.classic);
    expect(
      tester.getCenter(find.text('취소')).dy,
      tester.getCenter(find.text('전체')).dy,
    );
  });
}
