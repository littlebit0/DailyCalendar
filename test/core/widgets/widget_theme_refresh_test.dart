import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoEvents extends Fake implements EventRepository {
  @override
  Future<List<CalendarEvent>> allEventsForSync() async => const [];

  @override
  Future<List<CalendarEvent>> eventsInRange(DateTime start, DateTime end) =>
      allEventsForSync();
}

/// Every snapshot makes WidgetKit reload, which iOS limits, so quick theme
/// changes must end in one (#1377 replaced a check of the source text).
void main() {
  setUpAll(initializeDateFormatting);

  testWidgets(
    'quick theme changes update the Apple widgets once',
    (tester) async {
      const channel = MethodChannel(CalendarWidgetChannelContract.appleChannel);
      var updates = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == CalendarWidgetChannelContract.updateSnapshotMethod) {
          updates++;
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      SharedPreferences.setMockInitialValues({});
      final service = CalendarWidgetService(
        eventRepository: _NoEvents(),
        settingsRepository: SettingsRepository(
          preferences: await SharedPreferences.getInstance(),
        ),
      );
      addTearDown(service.dispose);

      final refreshes = <Future<void>>[];
      for (var i = 0; i < 5; i++) {
        refreshes.add(service.refreshTheme());
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(updates, 0);
      await tester.pump(const Duration(milliseconds: 400));
      await Future.wait(refreshes);
      expect(updates, 1);

      // A later change still gets its own update.
      final later = service.refreshTheme();
      await tester.pump(const Duration(milliseconds: 400));
      await later;
      expect(updates, 2);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
