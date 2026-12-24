import 'dart:async';

import 'package:daily/core/calendar_import/calendar_import_models.dart';
import 'package:daily/core/calendar_import/calendar_import_service.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/theme/daily_ui.dart';
import 'package:daily/features/settings/presentation/calendar_import_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('leaving the import page ends the temporary Google login', (
    tester,
  ) async {
    final service = _FakeImportService();
    await tester.pumpWidget(_page(service));
    expect(service.ended, 0);
    await tester.pumpWidget(const SizedBox());
    expect(service.ended, 1);
  });

  testWidgets('a login that finishes after leaving the page is ended too', (
    tester,
  ) async {
    final service = _FakeImportService();
    await tester.pumpWidget(_page(service));
    tester
        .widgetList<DailySettingsRow>(
          find.byType(DailySettingsRow, skipOffstage: false),
        )
        .last
        .onTap!();
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    service.calendars.complete(const []);
    await tester.pump();
    expect(service.ended, 2);
    expect(tester.takeException(), isNull);
  });
}

Widget _page(CalendarImportService service) => ProviderScope(
  overrides: [calendarImportServiceProvider.overrideWithValue(service)],
  child: const MaterialApp(home: CalendarImportPage()),
);

class _FakeImportService implements CalendarImportService {
  final calendars = Completer<List<ImportableCalendar>>();
  var ended = 0;

  @override
  Future<List<ImportableCalendar>> listGoogleCalendars() => calendars.future;

  @override
  void endGoogleImportSession() => ended++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
