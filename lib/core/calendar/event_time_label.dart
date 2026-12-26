import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../di/app_providers.dart';
import 'calendar_period_label.dart';

/// [value]'s time of day in the app language and the 12/24-hour setting.
///
/// Reads the setting without watching it: the time format is changed on the
/// settings screen, and every screen showing events rebuilds with the settings.
String eventTimeLabel(BuildContext context, DateTime value) =>
    calendarTimeLabel(
      value,
      locale: Localizations.localeOf(context).toLanguageTag(),
      use24HourTime: ProviderScope.containerOf(
        context,
        listen: false,
      ).read(appSettingsProvider).use24HourTime,
    );
