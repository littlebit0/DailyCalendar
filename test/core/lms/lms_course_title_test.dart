import 'package:daily/core/lms/lms_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('course names drop campus, code/section and semester (#1276)', () {
    const cases = {
      // SMU
      '[천안] 회로망론Ⅰ (HBJN2149 (1)) [2학기]': '회로망론Ⅰ',
      '[천안] 알고리즘(PBL) (HBJO2179 (1)) [2학기]': '알고리즘(PBL)',
      '[천안] 취업과창업(융합기술대학) (HBCD0004 (1)) [2학기]': '취업과창업(융합기술대학)',
      '[천안] 취업과창업(융합기술대학) (HBCD0004 (1)) [2학기]NEW': '취업과창업(융합기술대학)',
      '[서울] 자료구조 (HAAB1234 (12)) [1학기]': '자료구조',
      // Gachon
      '드론과 로보틱스 (14189_001)': '드론과 로보틱스',
      // Non-course programs and unknown formats stay as they are.
      '[필수] 2026년 지능정보서비스 과의존 예방교육': '[필수] 2026년 지능정보서비스 과의존 예방교육',
      '2026학년도 재학생(신입생 제외) 폭력예방교육(글로벌 캠퍼스)':
          '2026학년도 재학생(신입생 제외) 폭력예방교육(글로벌 캠퍼스)',
      '회로이론 (HBJN2149)': '회로이론 (HBJN2149)',
      '수업 8001': '수업 8001',
      // An empty result keeps the original.
      '[천안] (HBJN2149 (1)) [2학기]': '[천안] (HBJN2149 (1)) [2학기]',
      '(14189_001)': '(14189_001)',
      '[천안]   (HBJN2149 (1)) [2학기]': '[천안]   (HBJN2149 (1)) [2학기]',
      '()': '()',
      '': '',
    };
    cases.forEach((raw, expected) {
      expect(lmsShortCourseTitle(raw), expected, reason: raw);
    });
  });

  test('event titles read `과목명 활동명` without brackets', () {
    expect(
      lmsEventTitle('[천안] 회로망론Ⅰ (HBJN2149 (1)) [2학기]', '직렬회로 해석'),
      '회로망론Ⅰ 직렬회로 해석',
    );
    expect(lmsEventTitle('[필수] 2026년 예방교육', '1차시'), '[필수] 2026년 예방교육 1차시');
  });
}
