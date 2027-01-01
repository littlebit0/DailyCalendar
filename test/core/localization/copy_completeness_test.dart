import 'dart:convert';
import 'dart:io';

import 'package:daily/core/localization/app_localizations.dart';
import 'package:flutter/widgets.dart' show Locale;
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

  test('English counts have wording for exactly one (#1427)', () {
    // Read the same for one and for many.
    const sameWording = {
      '완료한 잊모기 {count}개',
      '완료한 일정 {count}개 보기',
      '{count}개 더 보기',
      '다가오는 일정 {count}개',
      '받은 일정 {count}개',
      '{count}일째',
      'LMS {count}개 미제출',
      '미완료 {count}개',
      '(+{count}일)',
      ' 외 {count}개 더 있어요.',
      '{count} 이상의 숫자를 입력해 주세요.',
      '{count} 이하의 숫자를 입력해 주세요.',
    };
    final missing = [
      for (final MapEntry(:key, :value) in translations['en']!.entries)
        if (key.contains('{count}') &&
            !value.contains('(s)') &&
            !debugEnglishSingular.containsKey(key) &&
            !sameWording.contains(key))
          key,
    ];
    expect(missing, isEmpty, reason: 'add these to _englishSingular');

    const english = AppLocalizations(Locale('en'));
    String text(String key, int count) =>
        english.text(key, args: {'count': count, 'category': 'Work'});
    for (final (key, one, two) in [
      (
        '일정 {count}개를 삭제할까요? 삭제한 일정은 되돌릴 수 없어요.',
        'Delete 1 event?',
        'Delete 2 events?',
      ),
      (
        '"{category}" 분류에 일정 {count}개가 있어요. 일정을 어떻게 할까요?',
        '1 event.',
        '2 events.',
      ),
      (
        'LMS 일정 {count}개는 지울 수 없어서 그대로 남겨요.',
        '1 LMS event can',
        '2 LMS events can',
      ),
      (
        'LMS 일정 {count}개는 지울 수 없어서 선택한 분류로 옮겨요.',
        '1 LMS event can',
        '2 LMS events can',
      ),
      ('수업 {count}개', '1 course', '2 courses'),
    ]) {
      expect(text(key, 1), contains(one));
      expect(text(key, 2), contains(two));
    }
  });

  test('one term per meaning in Japanese and Traditional Chinese (#1427)', () {
    void expectNone(String language, Pattern term, {Pattern? except}) {
      expect([
        for (final value in translations[language]!.values)
          if (value.contains(term) &&
              (except == null || !value.contains(except)))
            value,
      ], isEmpty);
    }

    expectNone('ja', 'デバイス');
    expectNone('ja', '学年暦');
    // Apple's own word, used only for Sign in with Apple.
    expectNone('ja', 'サインイン', except: 'Apple');
    expectNone('zh_Hant', '帳戶');
    expectNone('zh_Hant', RegExp('大學行事曆|學校行事曆'));
    // The Android settings menu keeps its own name.
    expectNone('zh_Hant', '應用程式', except: '設定 > 應用程式');
  });

  test('every translated text is used by the app (#1424)', () {
    // Put together in code, so the whole text appears nowhere.
    const composed = {
      '반복 간격 단위: 일',
      '반복 간격 단위: 주',
      '반복 간격 단위: 개월',
      '반복 간격 단위: 년',
      '반복 간격 단위: 번',
      // One part of a longer notice.
      '다른 기기 변경 복원',
      // The technical detail follows in the same literal.
      'Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.',
      // Kept for #1414.
      '{year}년',
    };
    final source = StringBuffer();
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final text = file.readAsStringSync();
      source.write(
        file.path.endsWith('app_localizations.dart')
            ? text.substring(0, text.indexOf('_englishSingular = {'))
            : text,
      );
    }
    // The course search translates the notices of the timetables.
    for (final path
        in jsonDecode(File('assets/timetable/catalog.json').readAsStringSync())
            as List) {
      final timetable =
          jsonDecode(File(path as String).readAsStringSync()) as Map;
      source.write(jsonEncode(timetable['notices']));
    }
    // The app translates the school and region names of these files.
    for (final name in ['universities', 'university_regions']) {
      source.write(File('assets/academic/$name.json').readAsStringSync());
    }
    // A text written over several lines is one text.
    final joined = source.toString().replaceAll(RegExp(r"'\s*\n\s*'"), '');
    final unused = translations['en']!.keys.where((key) {
      if (composed.contains(key)) return false;
      final escaped = key.replaceAll('\n', r'\n').replaceAll(r'$', r'\$');
      return !joined.contains("'${escaped.replaceAll("'", r"\'")}'") &&
          !joined.contains('"$escaped"');
    }).toList();
    expect(unused, isEmpty, reason: 'delete these from every language');
    expect(
      debugEnglishSingular.keys.toSet().difference(
        translations['en']!.keys.toSet(),
      ),
      isEmpty,
    );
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
