#!/usr/bin/env python3
"""원문에 요일·시각과 강의실이 모두 없는 보류 강좌를 시간 미정으로 바꾼다(#1526).

요일·시각·날짜는 만들지 않는다. 계획서가 없거나 읽지 못한 강좌는 그 이유를 비고에 적는다.
비고의 폐강 표시는 그대로 남긴다. 다시 실행하면 바뀌지 않는다.

    python3 tool/timetable/unschedule_unpublished_times.py
"""
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import held_confirm_common as common  # noqa: E402

ASSETS = (
    'yonsei-sinchon', 'yonsei-international', 'yonsei-mirae', 'yonsei-unknown',
    'dongguk-seoul', 'dongguk-unknown', 'inje-unknown', 'sookmyung-unknown',
    'suwon-unknown', 'konyang-glocal',
)
REASON = '원문에 요일·시각이 없는 보류 강좌를 시간 미정으로 바꿈(#1526)'
UNSET = '시간 미정으로 둡니다.'
# (importer's hold sentence, what replaces it), first match wins.
HOLDS = (
    (r'일정 보류: 수업계획서 미등록[^\n]*', f'계획서가 등록되지 않아 시각을 확인하지 못했습니다. {UNSET}'),
    (r'일정 보류: 수업계획서 출력 서버 오류[^\n]*', f'계획서 서버 오류로 시각을 확인하지 못했습니다. {UNSET}'),
    (r'첨부 수업계획서 형식[^\n]*읽지 못해[^\n]*', f'첨부 계획서를 읽지 못해 시각을 확인하지 못했습니다. {UNSET}'),
    # 동국대는 보류 이유 뒤에 학교 비고가 이어지므로 첫 문장만 지운다.
    (r' ?일정 보류: 시간 미공개[^.]*\.', None),
    (r' ?예약 보류: exact current clock/room unavailable\.', None),
    (r'일정 보류: [^\n]*', None),
)
NOTE = f'학교 자료에 요일과 시각이 없어 {UNSET}'


def main():
    for name in ASSETS:
        path = f'assets/timetable/{name}-2026-2.json'
        dataset = common.load(path)
        count = 0
        for course in dataset['courses']:
            if (course['scheduleStatus'] != 'unrecognized' or course['sourceSchedule'].strip()
                    or course['sourceClassroom'].strip()):
                continue
            text = '\n'.join([course.get('remarks') or '', *(course.get('departmentRemarks') or {}).values()])
            hold, note = next(((h, n) for h, n in HOLDS if re.search(h, text)), (r'(?!)', None))
            common.unschedule(course, hold, note or NOTE)
            count += 1
        print(path, count, common.save(path, dataset, REASON))


if __name__ == '__main__':
    main()
