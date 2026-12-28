import 'dart:convert';
import 'dart:io';

import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every Korean string used as the key of a `.tr(…)`, `.text(…)` or
/// `.notice(…)` call needs a translation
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
  for (final call in RegExp(r'\.(?:tr|text|notice)\(').allMatches(source)) {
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

/// The Korean notices a service writes, with sample values for the
/// interpolated parts. Fragments compared with `contains` are not notices.
Set<String> serviceNoticesIn(String source) {
  final code = source
      .replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '')
      // The optional technical detail in parentheses.
      .replaceAll(RegExp(r"\$\{detail\w*\.isEmpty \? '' : ' \([^)]*\)'\}"), '')
      .replaceAll(RegExp(r"\$\{_\w+Documents\.join\('·'\)\}"), '시간표')
      .replaceAll(
        RegExp(
          r'\$_skippedCorruptEventFiles|\$\{_skippedCorruptEventFiles\.length\}',
        ),
        '3',
      )
      .replaceAll(r'$_desktopPlatformLabel', 'Windows')
      .replaceAll(r'$completionMessage', '동기화 완료')
      // Adjacent literals form one message.
      .replaceAll(RegExp(r"'\s*\n\s*'"), '');
  return {
    for (final match in _stringLiteral.allMatches(code))
      if (RegExp('[가-힣]').hasMatch(match[0]!) &&
          !code.substring(0, match.start).endsWith('.contains('))
        match[1] ?? match[2]!,
  };
}

/// What [translate] leaves in Korean, by language.
List<String> untranslated(
  Set<String> keys,
  String Function(AppLocalizations l10n, String key) translate,
) => [
  for (final locale in const [
    Locale('en'),
    Locale('ja'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  ])
    for (final key in keys)
      if (RegExp('[가-힣]').hasMatch(translate(AppLocalizations(locale), key)))
        '${locale.toLanguageTag()} misses $key',
];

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
      translationKeysIn(
        "context.tr(switch (s) { '여름' => '여름계절학기', _ => '기타' })",
      ),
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
            [
                  'lib/core/auth/apple_sign_in_service.dart',
                  'lib/core/siri/siri_event_follow_up.dart',
                ]
                .map((path) => File(path).readAsStringSync())
                .join('\n')
                // Adjacent literals form one message.
                .replaceAll(RegExp(r"'\s*\n\s*'"), ''),
          ))
        if (!match.group(1)!.contains(r'$')) match.group(1)!,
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

  test('sync and sign-in notices are translated in en, ja and zh', () {
    final notices = <String>{};
    for (final path in const [
      'lib/core/sync/google_drive_sync_service.dart',
      'lib/core/sync/google_drive_auth_service.dart',
    ]) {
      notices.addAll(serviceNoticesIn(File(path).readAsStringSync()));
    }
    expect(notices.length, greaterThan(60));
    expect(notices, contains('동기화 실패'));
    expect(notices.where((notice) => notice.contains('일정 파일 3개')), isNotEmpty);
    expect(untranslated(notices, (l10n, key) => l10n.notice(key)), isEmpty);
  });

  test('university region names are translated in en, ja and zh', () {
    final regions =
        (jsonDecode(
                  File(
                    'assets/academic/university_regions.json',
                  ).readAsStringSync(),
                )
                as Map)['regions']
            as List;
    final names = {
      for (final region in regions) (region as Map)['name'] as String,
    };
    expect(names, hasLength(19));
    expect(untranslated(names, (l10n, key) => l10n.text(key)), isEmpty);
  });

  test('Siri log actions and lock methods are translated', () {
    final log = File(
      'lib/features/settings/presentation/siri_activity_log_page.dart',
    ).readAsStringSync();
    final keys = {
      for (final match in RegExp(
        "=> '([^']+)'",
      ).allMatches(log.substring(log.indexOf('String _actionLabel('))))
        match[1]!,
      for (final method in AppLockMethod.values) method.label,
    };
    expect(keys, contains('일정 검색'));
    expect(untranslated(keys, (l10n, key) => l10n.text(key)), isEmpty);
  });

  test('a notice keeps its values and technical detail', () {
    final en = AppLocalizations(const Locale('en'));
    expect(
      en.notice('동기화 완료 · 읽을 수 없는 시간표·잊모기 데이터는 건너뛰었어요'),
      '${en.text('동기화 완료')} · Skipped unreadable data: '
      '${en.text('시간표')}·${en.text('잊모기')}',
    );
    expect(
      en.notice('최신 상태 · 읽을 수 없는 일정 파일 1개는 건너뛰었어요'),
      '${en.text('최신 상태')} · Skipped 1 unreadable event file',
    );
    expect(
      en.notice('Windows Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.'),
      startsWith('The Google Drive connection for Windows is not'),
    );
    expect(
      en.notice(
        'Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요. (code / a (b))',
      ),
      '${en.text('Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.')} (code / a (b))',
    );
    expect(en.notice('Already translated. (x)'), 'Already translated. (x)');
    final ko = AppLocalizations(const Locale('ko'));
    const korean = '동기화 완료 · 읽을 수 없는 일정 파일 1개는 건너뛰었어요';
    expect(ko.notice(korean), korean);
  });

  test('the untimed courses section is named in every language', () {
    const title = '원격·시간 미정 강좌';
    expect(
      AppLocalizations(const Locale('en')).text(title),
      'Remote & untimed courses',
    );
    expect(AppLocalizations(const Locale('ja')).text(title), '遠隔・時間未定の講座');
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
    String at(String key, Object count) => en.text(key, args: {'count': count});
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
      AppLocalizations(
        const Locale('ja'),
      ).text('{count}일 전', args: {'count': 1}),
      '1日前',
    );
    expect(
      AppLocalizations(
        const Locale('ko'),
      ).text('{count}일 전', args: {'count': 1}),
      '1일 전',
    );
  });

  test('recurring scope prompts name the action without a particle slot', () {
    const keys = ['어떤 일정을 수정할까요?', '어떤 일정을 삭제할까요?'];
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
    for (final key in ['전체 학과', '단과대·학과 선택', '학교가 공개한 주관 학과 정보가 없어요.']) {
      expect(zh.text(key), isNot(contains('主管')), reason: key);
    }
  });
}
