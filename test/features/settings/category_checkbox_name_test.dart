import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/category_settings_host.dart';

void main() {
  const study = EventCategory(
    id: 'study',
    label: 'Study',
    colorValue: 0xff10b981,
  );

  for (final (locale, name) in [
    (const Locale('ko'), '캘린더에 표시, Study'),
    (const Locale('en'), 'Show in calendar, Study'),
    (const Locale('ja'), 'カレンダーに表示, Study'),
    (
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      '在日曆中顯示, Study',
    ),
  ]) {
    testWidgets('a category checkbox names its category, $locale', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpCategorySettings(tester, custom: [study], locale: locale);
      final checkbox = find.descendant(
        of: find.byKey(const ValueKey('category-study')),
        matching: find.byType(Checkbox),
      );
      expect(
        tester.getSemantics(checkbox),
        isSemantics(label: name, tooltip: '', hasCheckedState: true),
      );
      semantics.dispose();
    });
  }
}
