"""경희대 강좌에 빠진 수업 날짜를 공식 요일·시각과 강의계획서로 채운다(#1485, #1521).

근거: 저장소에 보관된 2026-10-08 공개 강의계획서
(`test/fixtures/source_audits`의 `work/university-research/catalog-u/public-plans-v2/`).

- 횟수가 적다는 이유로 고르지 않고 아래 목록만 고친다. PHS1212-00과 PHRM1007-00은 지금 값이 맞다.
- 기본은 `apply_khu_official_times.meetings`의 매주 규칙(공휴일·10/20~26·12/15~ 제외)이다.
  계획서가 시험으로 적은 날은 `skip`으로 빼고, 시험 주에 적힌 수업은 `add`로 넣는다.
- 계획서가 날짜별로 녹화·과제로 적은 강좌는 `only`의 강의실 수업만 넣는다.
- 이미 들어 있던 날짜는 강의실까지 그대로 둔다. 다시 실행해도 결과가 같다.
- MISSING은 요일이나 교시 하나가 통째로 빠진 강좌다. 적힌 요일(과 시작 시각)만 새로 넣는다.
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
MISSING = {
    'PSC3064-00': {'day': '수'}, 'CF3002-00': {'day': '수'}, 'APCH3302-00': {'day': '수'},
    'KMS1215-00': {'day': '월'}, 'KMS1215-01': {'day': '월'}, 'DEN2017-01': {'day': '월금'},
    # 계획서의 옛 설명(주초 영상)보다 뒤에 적힌 '대면 수업으로 변경(2026.8.27)'을 따른다.
    'ACCT1002-02': {'day': '월'}, 'ACCT1002-03': {'day': '월'},
    # 월요일 이론은 세 분반이 함께 듣는 수업이라 같은 교수의 시험 주를 쓴다.
    'CHEM1002-09': {'day': '월'}, 'CHEM1002-10': {'day': '월'}, 'CHEM1002-12': {'day': '월'},
    'CHEM1002-06': {'day': '목', 'start': 660}, 'CHEM1002-13': {'day': '목', 'start': 540},
    # 실험: 1·2주 온라인 안전교육, 6주 추석, 8주 세미나, 15주 기말시험.
    'CHEM1002-07': {'day': '목', 'start': 780, 'add': ['2026-10-22 780'],
                    'skip': ['2026-09-03', '2026-09-10', '2026-10-08', '2026-12-10']},
    'PHYS1102-00': {'day': '금'}, 'PHYS1102-06': {'day': '금'},
    'PHYS1102-04': {'day': '월'}, 'PHYS1102-05': {'day': '월'},
    # 실험: 4주 추석 연휴, 8주도 수업.
    'PHYS1102-07': {'day': '월', 'skip': ['2026-09-28'], 'add': ['2026-10-26']},
    'PHYS1102-08': {'day': '목', 'add': ['2026-10-22']},
    # 실험은 8주에도 있다(#1485의 다른 분반과 같음).
    'BIOL1102-03': {'day': '수', 'start': 780, 'add': ['2026-10-21 780']},
    'BIOL1102-04': {'day': '수', 'start': 780, 'add': ['2026-10-21 780']},
    'BIOL1102-05': {'day': '화', 'add': ['2026-10-20']},
    'BIOL1102-06': {'day': '화', 'add': ['2026-10-20']},
    'BIOL1102-07': {'day': '화', 'add': ['2026-10-20']},
    # 실습: 1·14주 없음, 15주 기말고사.
    'PREME2021-01': {'day': '수', 'start': 840, 'skip': ['2026-09-02', '2026-12-02', '2026-12-09']},
    'PREME2021-02': {'day': '수', 'start': 840, 'skip': ['2026-09-02', '2026-12-02', '2026-12-09']},
    'PREME2021-03': {'day': '수', 'start': 840, 'skip': ['2026-09-02', '2026-12-02', '2026-12-09']},
    'PREME1003-02': {'day': '화', 'start': 960}, 'PREME1003-03': {'day': '화', 'start': 960},
    'PREME1009-04': {'day': '금', 'start': 900},
    # 팀티칭 실기: 원문 요일 순서와 교수 순서가 같아 그 교수의 계획서 주차를 쓴다.
    'ARTK3205-00': {'day': '월', 'add': ['2026-10-26'], 'skip': ['2026-10-19', '2026-12-07']},  # 7·14주 시험
    'ARTK1104-00': {'day': '금', 'skip': ['2026-10-16']},  # 7주 전시장 체험
    'ARTK2108-00': {'day': '목'},
    'ARTK1107-00': {'day': '화', 'skip': ['2026-11-24', '2026-12-08']},  # 13·15주 평가
    'ARTP2110-00': {'day': '화', 'skip': ['2026-11-03']},  # 10주 휴강
    'ARTP2110-01': {'day': '월', 'skip': ['2026-11-16']},  # 8주 전시 관람, 11주 전시공간 답사
    'ARTP3205-00': {'day': '금', 'add': ['2026-10-23']},  # 8주도 수업
    'ARTS4117-00': {'day': '수', 'skip': ['2026-11-18', '2026-11-25']},  # 12·13주 졸업전시
    'ARTS2114-00': {'day': '화'}, 'DAN1102-01': {'day': '화'}, 'DAN4069-02': {'day': '화'},
    'DAN3064-01': {'day': '수', 'skip': ['2026-11-04', '2026-12-09']},  # 10주 휴강, 15주 보강
    'DAN3064-02': {'day': '월', 'start': 780},
    'DAN3118-01': {'day': '목', 'skip': ['2026-12-10']},  # 15주 보강
    # 비고는 '수요일 실험수업'이지만 공식 시각은 목요일이다. 15주 기말시험.
    'FSB242-01': {'day': '목', 'skip': ['2026-12-10']},
}
OLD_LINES = ('현재 2026-2 개별 강의계획서의 명시 대면 기본과 원문 날짜를 대조한 부분만 예약합니다.',
             '개별 교수 계획서에 직접 명시된 월요일 수업만 반영했습니다.',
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


def missing(course, spec):
    """MISSING의 요일(과 시작 시각)에 해당하는 원문 줄."""
    lines = []
    for line in all_slots(course):
        m = SLOT.fullmatch(line)
        if m[1] in spec['day'] and spec.get('start') in (None, int(m[2]) * 60 + int(m[3])):
            lines.append(line)
    return lines


def weeks(course, spec):
    lines = missing(course, spec) if 'day' in spec else all_slots(course)
    if 'only' in spec:
        rows = [m for date in spec['only'] for m in on_date(lines, date)]
    else:
        rows = [m for m in meetings({**course, 'sourceSchedule': '\n'.join(lines)}, use_plan=False)
                if not matches(spec.get('skip', []), m)]
        rows += [m for entry in spec.get('add', []) for m in on_date(lines, entry[:10])
                 if matches([entry], m)]
    known = {(m['date'], m['startMinute'], m['endMinute']): m for m in course['schedules']}
    rows = [known.pop((m['date'], m['startMinute'], m['endMinute']), m) for m in rows]
    if known and 'day' in spec:
        rows += known.values()
    elif known:
        raise ValueError(f"{key(course)}: {sorted(known)} missing from the filled weeks")
    # 강의실을 비워 둔 강좌는 원문 비고와 강의실이 달라 비운 것이므로 새 날짜도 비운다.
    if course['schedules'] and all(not m['classroom'] for m in course['schedules']):
        rows = [{**m, 'classroom': ''} for m in rows]
    return sorted(rows, key=lambda m: (m['date'], m['startMinute']))


def fill(course):
    spec = {**COURSES, **MISSING}[key(course)]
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
    left = {*COURSES, *MISSING}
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
