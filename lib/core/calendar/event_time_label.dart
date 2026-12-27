import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../di/app_providers.dart';
import 'calendar_period_label.dart';

/// [value]'s time of day in the app language and the 12/24-hour setting.
///
/// Reads the setting without watching it, as one screen may show many times.
/// The screen or sheet itself must watch `appSettingsProvider`: another device
/// can change the format while it is open.
String eventTimeLabel(BuildContext context, DateTime value) =>
    calendarTimeLabel(
      value,
      locale: Localizations.localeOf(context).toLanguageTag(),
      use24HourTime: ProviderScope.containerOf(
        context,
        listen: false,
      ).read(appSettingsProvider).use24HourTime,
    );
