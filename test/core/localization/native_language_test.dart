import 'package:daily/core/localization/native_language.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only macOS is told the app language (#1419)', () async {
    const channel = MethodChannel('daily/app_language');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.arguments);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });
    const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      await NativeLanguage.apply(locale);
    }
    expect(calls, [
      {'localeTag': 'zh-Hant'},
    ]);
  });
}
