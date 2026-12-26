"""경희대 강좌 26개에 빠진 수업 날짜를 공식 요일·시각과 강의계획서로 채운다(#1485).

근거: 저장소에 보관된 2026-10-08 공개 강의계획서
(`test/fixtures/source_audits`의 `work/university-research/catalog-u/public-plans-v2/`).

- 횟수가 적다는 이유로 고르지 않고 아래 목록만 고친다. PHS1212-00과 PHRM1007-00은 지금 값이 맞다.
- 기본은 `apply_khu_official_times.meetings`의 매주 규칙(공휴일·10/20~26·12/15~ 제외)이다.
  계획서가 시험으로 적은 날은 `skip`으로 빼고, 시험 주에 적힌 수업은 `add`로 넣는다.
- 계획서가 날짜별로 녹화·과제로 적은 강좌는 `only`의 강의실 수업만 넣는다.
- 이미 들어 있던 날짜는 강의실까지 그대로 둔다. 다시 실행해도 결과가 같다.
- GEC0103-S25, ELC411-00, FT4061-00, JP378-00은 계획서만으로 날짜를 정할 수 없어 그대로 둔다.
"""
import datetime as dt
import json

from apply_khu_official_times import PATHS, SLOT, meetings

COURSES = {
    # 매주 수업.
    'ESP204-00': {}, 'CHE234-03': {}, 'IE321-00': {}, 'MEC101-00': {},
    'KMS1217-00': {}, 'KMS1217-01': {},
    'TC201-00': {'add': ['2026-10-20'], 'skip': ['2026-12-08']},  # 8주 이론강의, 15주 평가
    'EDU3154-S00': {'add': ['2026-10-20', '2026-12-15']},  # 지필시험 없이 8·16주도 수업
    'DENT3020-01': {'add': ['2026-10-22', '2026-12-17']},
    'DENT4025-00': {'add': ['2026-10-26']},  # 12/21은 기말고사
    # 실험은 8주에도 있고, 이론은 한 교수의 계획서가 15주를 기말고사로 적는다.
    'BIOL1102-00': {'add': ['2026-10-23'], 'skip': ['2026-12-08', '2026-12-10']},
    'BIOL1102-01': {'add': ['2026-10-22 780'], 'skip': ['2026-12-08', '2026-12-10 900']},
    'BIOL1102-02': {'add': ['2026-10-22 780'], 'skip': ['2026-12-08', '2026-12-10 900']},
    'GEC1105-S27': {'skip': ['2026-12-08', '2026-12-10']},  # 15주 기말고사
    # 계획서에 빈 주가 있거나 연구·자문 위주라 공식 요일·시각을 따른다.
    'SWCON401-03': {}, 'MEDIC3022-00': {}, 'MEDIC2015-00': {}, 'GEE11039-S00': {},
    'EE497-04': {}, 'EE497-20': {},
    'NE411-00': {'skip': ['2026-12-11']},  # 15주 기말 필기시험
    # 일부 주만 수업.
    'DENT4019-00': {'only': ['2026-09-04', '2026-09-11', '2026-09-18', '2026-10-02',
                             '2026-10-16', '2026-10-23', '2026-10-30', '2026-11-06']},
    'KMP0001-00': {'skip': ['2026-12-08']},  # 15주 기말고사 과제 대체
    'MGMT2001-01': {'only': ['2026-09-02', '2026-09-14', '2026-09-21', '2026-09-28',
                             '2026-10-07', '2026-11-04', '2026-11-09', '2026-12-02'],
                    'note': '녹화 수업과 발표일(11/11, 11/16, 11/25, 11/30, 12/7)은 넣지 않았습니다.'},
    'GEC0103-S24': {'only': ['2026-09-01', '2026-09-08', '2026-09-29', '2026-10-06',
                             '2026-10-13', '2026-10-27', '2026-11-10', '2026-11-19',
                             '2026-12-01', '2026-12-10'],
                    'note': 'e-campus 녹화 수업은 넣지 않았습니다.'},
    'MEC364-00': {'only': ['2026-09-01', '2026-09-03', '2026-09-08', '2026-09-10',
                           '2026-09-15', '2026-09-17', '2026-09-22', '2026-09-29',
                           '2026-10-01', '2026-10-06', '2026-10-08', '2026-10-13',
                           '2026-10-15'],
                  'note': '화요일은 온라인 강의입니다. 8주부터의 조별 미팅과 발표는 넣지 않았습니다.'},
}
OLD_LINES = ('현재 2026-2 개별 강의계획서의 명시 대면 기본과 원문 날짜를 대조한 부분만 예약합니다.',
             '현재 2026-2 원문 자체 명시 대면 운영·절대 수업시각·교수·캠퍼스·주차 기간이 일치하는 ')
NEW_LINE = ('학교 시간표의 요일·시각과 2026-2 강의계획서(2026-10-08 확인)로 수업 날짜를 채웠습니다. '
            '공휴일과 계획서의 시험일은 뺐습니다. 실제 수업일은 학교 안내를 확인하세요.')


def key(course):
    return f"{course['courseCode']}-{course['section']}"


def matches(entries, meeting):
    """`날짜` 또는 `날짜 시작분`."""
    return meeting['date'] in entries or f"{meeting['date']} {meeting['startMinute']}" in entries


def all_slots(course):
    """원문에 같은 시각이 두 번 적힌 강좌가 있어 겹치는 줄을 하나로 본다."""
    return list(dict.fromkeys(line.strip() for line in course['sourceSchedule'].split('\n')))


def on_date(lines, date):
    day = dt.date.fromisoformat(date)
    found = []
    for line in lines:
        m = SLOT.fullmatch(line)
        if '월화수목금토일'.index(m[1]) + 1 == day.isoweekday():
            found.append({'date': date, 'weekday': day.isoweekday(),
                          'startMinute': int(m[2]) * 60 + int(m[3]),
                          'endMinute': int(m[4]) * 60 + int(m[5]), 'classroom': m[6].strip()})
    if not found:
        raise ValueError(f"{date} has no published slot")
    return found


def weeks(course, spec):
    lines = all_slots(course)
    if 'only' in spec:
        rows = [m for date in spec['only'] for m in on_date(lines, date)]
    else:
        rows = [m for m in meetings({**course, 'sourceSchedule': '\n'.join(lines)}, use_plan=False)
                if not matches(spec.get('skip', []), m)]
        rows += [m for entry in spec.get('add', []) for m in on_date(lines, entry[:10])
                 if matches([entry], m)]
    known = {(m['date'], m['startMinute'], m['endMinute']): m for m in course['schedules']}
    rows = [known.pop((m['date'], m['startMinute'], m['endMinute']), m) for m in rows]
    if known:
        raise ValueError(f"{key(course)}: {sorted(known)} missing from the filled weeks")
    # 강의실을 비워 둔 강좌는 원문 비고와 강의실이 달라 비운 것이므로 새 날짜도 비운다.
    if course['schedules'] and all(not m['classroom'] for m in course['schedules']):
        rows = [{**m, 'classroom': ''} for m in rows]
    return sorted(rows, key=lambda m: (m['date'], m['startMinute']))


def fill(course):
    spec = COURSES[key(course)]
    course['schedules'] = weeks(course, spec)
    line = NEW_LINE + (' ' + spec['note'] if 'note' in spec else '')
    remarks = {}
    for unit, text in course['departmentRemarks'].items():
        rows = text.split('\n')
        old = [i for i, row in enumerate(rows) if row.startswith(OLD_LINES) or row == line]
        if len(old) != 1:
            raise ValueError(f'{key(course)}: unexpected remark {text!r}')
        rows[old[0]] = line
        remarks[unit] = '\n'.join(rows).strip()
    course['departmentRemarks'] = remarks


def main():
    left = set(COURSES)
    for path in PATHS:
        raw = path.read_text(encoding='utf-8')
        data = json.loads(raw)
        for course in data['courses']:
            if key(course) in left:
                left.remove(key(course))
                before = len(course['schedules'])
                fill(course)
                print(key(course), before, '->', len(course['schedules']))
        path.write_text(json.dumps(data, ensure_ascii=False, separators=(',', ':'))
                        + ('\n' if raw.endswith('\n') else ''), encoding='utf-8')
    if left:
        raise ValueError(f'missing courses: {sorted(left)}')


if __name__ == '__main__':
    main()
