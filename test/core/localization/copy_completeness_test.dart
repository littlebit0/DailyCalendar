import 'dart:io';

import 'package:daily/core/localization/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

final _placeholder = RegExp(r'\{[a-zA-Z_]+\}');

String _decode(String raw) => raw
    .replaceAll(r"\'", "'")
    .replaceAll(r'\n', '\n')
    .replaceAll(r'\$', r'$')
    .replaceAll(r'\\', r'\');

/// Korean keys passed as plain `context.tr('...')` literals in lib/.
Set<String> _staticTrKeys() {
  final call = RegExp(r"\.tr\(\s*((?:'(?:[^'\\]|\\.)*'\s*)+)");
  final piece = RegExp(r"'((?:[^'\\]|\\.)*)'");
  final keys = <String>{};
  for (final file in Directory('lib').listSync(recursive: true)) {
    if (file is! File || !file.path.endsWith('.dart')) continue;
    if (file.path.endsWith('app_localizations.dart')) continue;
    final source = file.readAsStringSync();
    for (final match in call.allMatches(source)) {
      final joined = piece
          .allMatches(match.group(1)!)
          .map((m) => m.group(1)!)
          .join();
      if (joined.contains(r'$')) continue;
      keys.add(_decode(joined));
    }
  }
  return keys;
}

void main() {
  final translations = debugTranslations;
  const languages = ['en', 'ja', 'zh_Hant'];

  test('all three translated languages have the same keys', () {
    final base = translations['en']!.keys.toSet();
    for (final language in languages) {
      final keys = translations[language]!.keys.toSet();
      expect(keys.difference(base), isEmpty, reason: '$language extra keys');
      expect(base.difference(keys), isEmpty, reason: '$language missing keys');
    }
  });

  test('translations are filled in and keep the key placeholders', () {
    for (final language in languages) {
      translations[language]!.forEach((key, value) {
        expect(value.trim(), isNotEmpty, reason: '$language: $key');
        expect(
          _placeholder.allMatches(value).map((m) => m.group(0)).toSet(),
          _placeholder.allMatches(key).map((m) => m.group(0)).toSet(),
          reason: '$language placeholders differ: $key',
        );
      });
    }
  });

  test('every static context.tr key has a translation in all languages', () {
    final keys = _staticTrKeys();
    expect(keys, isNotEmpty);
    for (final language in languages) {
      final missing = keys
          .where((key) => !translations[language]!.containsKey(key))
          .toList();
      expect(missing, isEmpty, reason: '$language is missing translations');
    }
  });

  test('wording follows docs/COPY_TONE_GUIDE.md', () {
    const forbidden = ['세션', '쿠키', '토큰', '캐시', '파싱', '스크립트', '예외'];
    for (final key in translations['en']!.keys) {
      for (final word in forbidden) {
        expect(key.contains(word), isFalse, reason: '"$word" in: $key');
      }
    }
  });
}
