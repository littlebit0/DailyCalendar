import 'package:daily/core/settings/app_settings.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<SettingsRepository> repository(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
  }

  test('the design starts as the line one and is stored', () async {
    final settings = await repository({});
    expect(settings.load().design, DailyDesign.line);

    await settings.save(
      settings.load().copyWith(
        design: DailyDesign.rail,
        calendarTopScreen: CalendarTopScreen.today,
      ),
    );
    expect(settings.load().design, DailyDesign.rail);
    expect(settings.load().calendarTopScreen, CalendarTopScreen.today);
  });

  test('the first design, which is gone, opens as the line one', () async {
    final settings = await repository({'dailyDesign': 'classic'});
    expect(settings.load().design, DailyDesign.line);
  });

  test('a design this version does not know falls back', () async {
    final settings = await repository({
      'dailyDesign': 'later',
      'calendarTopScreen': 'later',
    });
    expect(settings.load().design, DailyDesign.line);
    expect(settings.load().calendarTopScreen, CalendarTopScreen.season);
  });
}
