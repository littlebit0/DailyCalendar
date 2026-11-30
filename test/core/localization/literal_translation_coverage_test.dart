import 'dart:io';

import 'package:daily/core/localization/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every Korean string used as the key of a `.tr(…)` or `.text(…)` call needs a
/// translation
/// in each non-Korean dictionary, or that language silently shows Korean.
///
/// The first argument is scanned as a whole, so string literals chosen by a
/// conditional (`context.tr(done ? '완료' : '미완료')`) are found as well.
///
/// A bare identifier argument (`context.tr(_notice)`) is resolved to the
/// `const`/`final` declaration of that name in the same file.
///
/// Limits: keys built at run time, adjacent-string concatenation and
/// interpolated strings are not found by this scan.
final _stringLiteral = RegExp(
  r'''\'((?:[^\'\\]|\\.)*)\'|"((?:[^"\\]|\\.)*)"''',
);

/// The text of the first argument of the call whose `(` ends at [start].
String firstArgument(String source, int start) {
  var depth = 0;
  String? quote;
  for (var index = start; index < source.length; index++) {
    final char = source[index];
    if (quote != null) {
      if (char == r'\') {
        index++;
      } else if (char == quote) {
        quote = null;
      }
      continue;
    }
    switch (char) {
      case "'" || '"':
        quote = char;
      case '(' || '[' || '{':
        depth++;
      case ')' || ']' || '}':
        if (depth == 0) return source.substring(start, index);
        depth--;
      case ',':
        if (depth == 0) return source.substring(start, index);
    }
  }
  return source.substring(start);
}

/// The initializer of the `const`/`final` variable [name] in [source].
String? declarationOf(String source, String name) {
  final match = RegExp(
    '(?:const|final)\\s+(?:String\\s+)?${RegExp.escape(name)}\\s*=',
  ).firstMatch(source);
  if (match == null) return null;
  var depth = 0;
  String? quote;
  for (var index = match.end; index < source.length; index++) {
    final char = source[index];
    if (quote != null) {
      if (char == r'\') {
        index++;
      } else if (char == quote) {
        quote = null;
      }
      continue;
    }
    switch (char) {
      case "'" || '"':
        quote = char;
      case '(' || '[' || '{':
        depth++;
      case ')' || ']' || '}':
        depth--;
      case ';':
        if (depth == 0) return source.substring(match.end, index);
    }
  }
  return null;
}

Set<String> translationKeysIn(String source) {
  final keys = <String>{};
  for (final call in RegExp(r'\.(?:tr|text)\(').allMatches(source)) {
    var argument = firstArgument(source, call.end);
    final identifier = RegExp(r'^\s*([A-Za-z_]\w*)\s*$').firstMatch(argument);
    if (identifier != null) {
      argument = declarationOf(source, identifier.group(1)!) ?? argument;
    }
    for (final match in _stringLiteral.allMatches(argument)) {
      // A literal followed by `=>` is a switch pattern, not a displayed text.
      if (RegExp(r'^\s*=>').hasMatch(argument.substring(match.end))) continue;
      final raw = match.group(1) ?? match.group(2)!;
      final key = raw
          .replaceAll(r"\'", "'")
          .replaceAll(r'\"', '"')
          .replaceAll(r'\n', '\n');
      if (RegExp('[가-힣]').hasMatch(key) && !key.contains(r'$')) {
        keys.add(key);
      }
    }
  }
  return keys;
}

void main() {
  test('the scan reads literals chosen by a conditional expression', () {
    expect(
      translationKeysIn(
        "a(context.tr(done ? '완료 표시' : \"미완료 표시\"), b: context.tr('고정 키'));",
      ),
      {'완료 표시', '미완료 표시', '고정 키'},
    );
    expect(
      translationKeysIn("context.tr('값: {n}', args: {'n': 1}) + x.tr(name)"),
      {'값: {n}'},
    );
    expect(
      translationKeysIn("context.tr(switch (s) { '여름' => '여름계절학기', _ => '기타' })"),
      {'여름계절학기', '기타'},
    );
    expect(
      translationKeysIn(
        "Text(context.tr(_notice));\nconst _notice =\n    '안내 문구';",
      ),
      {'안내 문구'},
    );
    expect(
      translationKeysIn(
        "final status = busy ? '확인 중' : switch (s) { A.b => '완료', _ => '대기' };\nText(context.tr(status));",
      ),
      {'확인 중', '완료', '대기'},
    );
  });

  test('literal tr() strings are translated in en, ja and zh', () {
    final keys = <String>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      keys.addAll(translationKeysIn(file.readAsStringSync()));
    }
    expect(keys, isNotEmpty);
    final problems = <String>[];
    for (final locale in const [
      Locale('en'),
      Locale('ja'),
      Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    ]) {
      final l10n = AppLocalizations(locale);
      final missing = keys.where((key) => l10n.text(key) == key).toList()
        ..sort();
      if (missing.isNotEmpty) {
        problems.add('${locale.toLanguageTag()} misses $missing');
      }
    }
    expect(problems, isEmpty);
  });

  test('notices built outside tr() are translated in en, ja and zh', () {
    // These reach the screen through `tr(error.message)`-style calls, which
    // the literal scan above cannot follow.
    final keys = <String>{
      for (final match
          in RegExp(
            r"(?:message:|_report\([^,]+,|TodoMigrationProgress\([^,]+,)\s*'([^']+)'",
          ).allMatches(
            File(
              'lib/core/migration/todo_database_migration_service.dart',
            ).readAsStringSync(),
          ))
        match.group(1)!,
      for (final match
          in RegExp(r"'((?:[^'\\]|\\.)*[가-힣](?:[^'\\]|\\.)*)'").allMatches(
            File('lib/core/auth/apple_sign_in_service.dart').readAsStringSync()
            // Adjacent literals form one message.
            .replaceAll(RegExp(r"'\s*\n\s*'"), ''),
          ))
        if (!match.group(1)!.contains(r'$')) match.group(1)!,
      '일정을 이해하지 못했어요.',
      '등록할 일정 내용을 입력해 주세요.',
      'Gemini API 키가 아직 설정되지 않았어요.',
      '제목과 날짜를 다시 알려 주세요.',
    };
    expect(keys.length, greaterThan(15));
    final problems = <String>[];
    for (final locale in const [
      Locale('en'),
      Locale('ja'),
      Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    ]) {
      final l10n = AppLocalizations(locale);
      final missing = keys.where((key) => l10n.text(key) == key).toList()
        ..sort();
      if (missing.isNotEmpty) {
        problems.add('${locale.toLanguageTag()} misses $missing');
      }
    }
    expect(problems, isEmpty);
  });

  test('the untimed courses section is named in every language', () {
    const title = '원격·시간 미정 강좌';
    expect(
      AppLocalizations(const Locale('en')).text(title),
      'Remote & untimed courses',
    );
    expect(
      AppLocalizations(const Locale('ja')).text(title),
      '遠隔・時間未定の講座',
    );
    expect(
      AppLocalizations(
        const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      ).text(title),
      '遠距・時間未定課程',
    );
  });

  test('university counts read naturally for one and many in English', () {
    final en = AppLocalizations(const Locale('en'));
    expect(en.text('대학 1개'), '1 university');
    expect(en.text('대학 {count}개', args: {'count': 12}), '12 universities');
  });

  test('English uses the singular only for a count of one', () {
    final en = AppLocalizations(const Locale('en'));
    String at(String key, Object count) =>
        en.text(key, args: {'count': count});
    expect(at('{count}일 전', 1), '1 day before');
    expect(at('{count}시간 전', 1), '1 hour before');
    expect(at('{count}분 전', 1), '1 minute before');
    expect(at('일정 {count}개', 1), '1 event');
    expect(at('수업 {count}개', '1'), '1 course');
    expect(at('대학 {count}개', 1), '1 university');
    expect(
      en.text('{month} · 일정 {count}개', args: {'month': 'May', 'count': 1}),
      'May · 1 event',
    );
    for (final count in [0, 2, 11, 21]) {
      expect(at('{count}일 전', count), '$count days before');
      expect(at('일정 {count}개', count), '$count events');
    }
    // Other languages have no singular form.
    expect(
      AppLocalizations(const Locale('ja')).text(
        '{count}일 전',
        args: {'count': 1},
      ),
      '1日前',
    );
    expect(
      AppLocalizations(const Locale('ko')).text(
        '{count}일 전',
        args: {'count': 1},
      ),
      '1일 전',
    );
  });

  test('recurring scope prompts name the action without a particle slot', () {
    const keys = ['이 반복 일정의 어느 범위를 수정할까요?', '이 반복 일정의 어느 범위를 삭제할까요?'];
    for (final code in ['en', 'ja']) {
      final strings = AppLocalizations(Locale(code));
      for (final key in keys) {
        expect(strings.text(key), isNot(key), reason: '$code $key');
        expect(strings.text(key), isNot(contains('{')), reason: '$code $key');
      }
    }
    final zh = AppLocalizations(
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    );
    for (final key in keys) {
      expect(zh.text(key), isNot(key));
    }
    final panel = File(
      'lib/features/events/presentation/event_details_panel.dart',
    ).readAsStringSync();
    expect(panel, isNot(contains('{action}을')));
  });

  test('terminology stays consistent within the academic-profile flow', () {
    final ja = AppLocalizations(const Locale('ja'));
    final zh = AppLocalizations(
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    );
    expect(ja.text('선택한 학사 정보'), contains(ja.text('학사 정보')));
    expect(zh.text('선택한 학사 정보'), contains(zh.text('학사 정보')));
    // Course-offering units, not people who "supervise" (主管).
    for (final key in ['전체 주관', '단과대 주관', '단과대·학과 선택', '단과대 직접 주관 과목', '학교가 공개한 주관 학과 정보가 없어요.']) {
      expect(zh.text(key), isNot(contains('主管')), reason: key);
    }
  });
}
