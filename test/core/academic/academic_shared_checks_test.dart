import 'dart:io';
import 'dart:typed_data';

import 'package:daily/core/academic/academic_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('academicDate rejects days that do not exist (#1407)', () {
    expect(academicDate(2028, 2, 29), DateTime(2028, 2, 29));
    for (final (year, month, day) in [
      (2026, 2, 29),
      (2026, 4, 31),
      (2026, 13, 1),
      (2026, 0, 1),
      (2026, 1, 0),
    ]) {
      expect(() => academicDate(year, month, day), throwsFormatException);
    }
  });

  test('checkAcademicResponse rejects failed and oversized pages (#1407)', () {
    checkAcademicResponse(http.Response.bytes(Uint8List(8000000), 200));
    expect(
      () => checkAcademicResponse(http.Response('', 500)),
      throwsFormatException,
    );
    expect(
      () => checkAcademicResponse(http.Response.bytes(Uint8List(8000001), 200)),
      throwsFormatException,
    );
  });

  test('logo source records stay in the repository only (#1407)', () {
    expect(File('docs/university_logo_sources.json').existsSync(), isTrue);
    expect(
      File('assets/academic/university_logo_sources.json').existsSync(),
      isFalse,
    );
  });
}
