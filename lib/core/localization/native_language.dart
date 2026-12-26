import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Tells macOS the app language for the text it draws itself: the app-lock
/// cover and the buttons of event alarms, which may show while Flutter is not
/// running. The other platforms get the language with each call.
class NativeLanguage {
  static const _channel = MethodChannel('daily/app_language');

  static Future<void> apply(Locale locale) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) return;
    try {
      await _channel.invokeMethod<void>('setLanguage', {
        'localeTag': locale.toLanguageTag(),
      });
    } on PlatformException {
      // The text stays in the previous language.
    } on MissingPluginException {
      // Older development builds do not have the channel.
    }
  }
}
