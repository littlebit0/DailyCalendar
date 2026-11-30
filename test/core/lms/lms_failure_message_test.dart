import 'dart:io';

import 'package:daily/core/lms/lms_web_session.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _locales = <Locale>[
  Locale('en'),
  Locale('ja'),
  Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
];

/// Words the plain-language rule (#1255) keeps out of every sentence.
const _internalWords = ['세션', '쿠키', '응답', '스크립트', '뷰', '인증서', '서버 오류', '로그인창'];

void main() {
  final all = [
    ...LmsLoginFailure.values.map((failure) => failure.message),
    LmsLoginFailure.needsLoginDefaultMessage,
  ];

  test('every failure code has a plain sentence without internal words', () {
    for (final failure in LmsLoginFailure.values) {
      final text = failure.message;
      expect(text, isNotEmpty, reason: failure.name);
      expect(text, isNot(contains(failure.name)), reason: failure.name);
      expect(RegExp('[A-Za-z]').hasMatch(text), isFalse, reason: text);
      for (final word in _internalWords) {
        expect(text, isNot(contains(word)), reason: '${failure.name}: $text');
      }
    }
  });

  test('sentences differ when the problem differs', () {
    String m(LmsLoginFailure f) => f.message;
    expect(
      m(LmsLoginFailure.credentialsRejected),
      isNot(m(LmsLoginFailure.network)),
    );
    expect(
      m(LmsLoginFailure.sessionReplaced),
      isNot(m(LmsLoginFailure.noStoredCookies)),
    );
    expect(
      m(LmsLoginFailure.readPrincipalMismatch),
      isNot(m(LmsLoginFailure.readRedirect)),
    );
    expect(
      m(LmsLoginFailure.quizPasswordPrompt),
      isNot(m(LmsLoginFailure.readPageUnrecognized)),
    );
    expect(
      all.toSet().length,
      greaterThanOrEqualTo(35),
      reason: 'distinct problems must not collapse into a few sentences',
    );
  });

  test('a locked account is never told to try again right away', () {
    for (final failure in [
      LmsLoginFailure.accountLocked,
      LmsLoginFailure.credentialsRejected,
      LmsLoginFailure.automaticLoginPaused,
    ]) {
      expect(failure.message, isNot(contains('다시 시도')), reason: failure.name);
    }
  });

  test('every sentence is translated into English, Japanese and Chinese', () {
    for (final locale in _locales) {
      final l10n = AppLocalizations(locale);
      for (final korean in all) {
        final translated = l10n.text(korean);
        expect(
          translated,
          isNot(korean),
          reason: '${locale.languageCode}: $korean',
        );
        expect(
          RegExp('[가-힣]').hasMatch(translated),
          isFalse,
          reason: '${locale.languageCode}: $translated',
        );
      }
    }
  });

  test('the screens show the sentence, not a code or code name', () {
    for (final path in [
      'lib/features/settings/presentation/lms_settings_page.dart',
      'lib/features/events/presentation/lms_event_status.dart',
      'lib/features/settings/presentation/lms_login_page.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, isNot(contains('failure.name')), reason: path);
    }
  });
}
