import 'dart:io';

import 'package:daily/core/lms/coursemos_parser.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/lms/lms_web_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the identity check and the parsers share one parsed page', () {
    final base = Uri.parse('https://ecampus.smu.ac.kr/');
    final page = LmsHtmlPage(
      url: base,
      html: File('test/fixtures/coursemos/dashboard.html').readAsStringSync(),
    );
    LmsHtmlPage.parses = 0;
    final before = page.document.outerHtml;
    LmsWebRequestPolicy(base).principalFromDocument(page.document);
    const parser = CoursemosParser();
    final courses = parser.courses(page);
    expect(courses, isNotEmpty);
    expect(LmsHtmlPage.parses, 1);
    // Reading it leaves the shared page as it was.
    expect(page.document.outerHtml, before);
    expect(parser.courses(page).map((c) => c.id), courses.map((c) => c.id));
  });
}
