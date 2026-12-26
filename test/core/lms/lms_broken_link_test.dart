import 'dart:io';

import 'package:daily/core/lms/coursemos_parser.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/lms/lms_web_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'quiz_test_fixture.dart';

/// Links the address parser rejects, as anyone could type them on a school
/// page (#1380).
const _broken = ['http://zoom.us:abc/j/1', 'https://[abc', '://x', '1:2'];
const _links =
    '<a href="http://zoom.us:abc/j/1">회의</a><a href="https://[abc">a</a>'
    '<a href="://x">b</a><a href="1:2">c</a>';

/// Broken links around the page, and inside its main region.
String _withLinks(String html) => html
    .replaceFirst(RegExp('(?=<main)'), _links)
    .replaceFirst('</main>', '$_links</main>');

void main() {
  String fixture(String name) =>
      _withLinks(File('test/fixtures/coursemos/$name.html').readAsStringSync());
  final base = Uri.parse('https://ecampus.smu.ac.kr/');
  LmsHtmlPage page(String path, String html) =>
      LmsHtmlPage(url: base.resolve(path), html: html);
  const parser = CoursemosParser();
  final course = quizFixtureActivity.course;

  for (final href in _broken) {
    test('$href is no address, not an error', () {
      expect(() => base.resolve(href), throwsFormatException);
      expect(resolveLmsLink(base, href), isNull);
      final policy = LmsWebRequestPolicy(base);
      // Neither hides the signed-in user nor counts as one.
      expect(policy.principalFromHtml('<a href="$href">x</a>'), isNull);
      expect(
        policy.principalFromHtml(
          '<a href="$href">x</a><a href="/user/edit.php?id=123">설정</a>',
        ),
        '123',
      );
    });
  }

  test('the rest of each school page is still read', () {
    expect(parser.courses(page('/', fixture('dashboard'))), hasLength(11));
    expect(
      parser
          .activities(
            page('/mod/assign/index.php?id=8001', fixture('assignment-single')),
            course: course,
            type: 'assignment',
          )
          .activities
          .single
          .id,
      '9001',
    );
    expect(
      parser
          .activities(
            page('/mod/quiz/index.php?id=8001', fixture('quizzes')),
            course: course,
            type: 'quiz',
          )
          .activities,
      isNotEmpty,
    );
    expect(
      parser
          .quizStatus(
            LmsHtmlPage(
              url: quizFixtureActivity.url,
              html: _withLinks(quizFixtureHtml(['종료됨'])),
            ),
            activity: quizFixtureActivity,
          )
          ?.completed,
      isTrue,
    );
  });

  test('an activity whose own link is broken is not silently dropped', () {
    for (final href in _broken) {
      expect(
        () => parser.activities(
          page(
            '/mod/assign/index.php?id=8001',
            fixture('assignment-single').replaceFirst(
              'https://ecampus.smu.ac.kr/mod/assign/view.php?id=9001',
              href,
            ),
          ),
          course: course,
          type: 'assignment',
        ),
        throwsA(isA<CoursemosParseException>()),
      );
    }
  });

  test('a broken link in an activity row leaves its own link usable', () {
    expect(
      parser
          .activities(
            page(
              '/mod/assign/index.php?id=8001',
              fixture('assignment-single').replaceFirst('미제출', '미제출$_links'),
            ),
            course: course,
            type: 'assignment',
          )
          .activities
          .single
          .id,
      '9001',
    );
  });
}
