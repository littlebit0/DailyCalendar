#!/usr/bin/env python3
"""국립한밭대 2026-2: 공식 요일·교시가 있는 보류 강좌를 정규 예약으로 확정한다.

2026-11-23 사용자 결정: 공식 요일·교시가 있으면 운영 방식(현장실습·봉사 등)이나
폐강 표기와 관계없이 그 교시로 확정한다. 표에 없는 교시는 같은 표의 슬롯 길이로
이어 계산한다.

교시표: 학사종합안내 > 수업및수강 > 수업 '월~금요일/토요일 수업시간표'
https://www.hanbat.ac.kr/kor/sub05_030301.do (2026-11-23 조회)
  월~금 주간 1~9교시 09:00부터 50분 수업·60분 간격, 야간 10교시 18:40,
  11교시 19:35, 12교시 20:30, 13교시 21:30~22:20.
  토요일 1~5교시 09:00부터 60분 간격, 6교시 14:00부터 55분 간격, 13교시 20:25~21:15.
슬롯 끝은 기존 정규 예약과 같다(다음 교시 시작, 마지막 교시는 직전 슬롯 길이).
14교시 이후는 13교시 슬롯(55분)으로 이어 계산한다.

2차 재검토(2026-11-23 사용자 반려):
  - 15교시: 기계소재융합시스템공학과 2026-2 시간표(안)(2026-07-23 학과 공지
    https://www.hanbat.ac.kr/prog/bbsArticle/BBSMSTR_000000000207/view.do?nttId=B000000168507Vp1yV6f
    첨부 이미지)가 14교시 22:20~23:10, 15교시 23:15~00:05로 자정을 넘는 교시를 공표했다.
    따라서 이어 계산한 15교시(23:20~)를 자정에서 나눠 다음 날 00:00~00:15 구간을 둔다
    (인하대 '목21~32' 선례와 같은 방식). 학교 교시표의 13교시(21:30)를 기준으로 이어 계산하며
    학과 표의 5분 앞선 시각은 쓰지 않는다(기존 13·14교시 정규 예약과 일관).
  - 원문 시간 없음 중 학교가 실시간 수업 시각이 없다고 밝힌 강좌는 시간 미정으로 둔다:
    노마드칼리지 OCU 온라인 교양 24(융합건설시스템학과 2026-07-22 수강신청 안내 'OCU
    (열린사이버대학교) 온라인 수강과목'), 사회봉사 7(학사안내 사회봉사: 이론 2시간+봉사 30시간,
    https://www.hanbat.ac.kr/kor/sub05_030304.do), 연합교양 2('화14,15', 2026-07-22 학사공지 안내자료:
    구글 클래스룸 동영상 14회+지역탐방 1회).

  - 반교시 'N.5'(캡스톤디자인(2) '수1,수2.5' 4강좌): 1·2차 개설표와 데이터셋 전체에 '.5'
    표기는 이 4강좌뿐이라 다른 강좌의 공표 시각으로 뜻을 확인할 수 없다. 2026-11-23 사용자
    결정으로 N교시 슬롯 끝 직후 30분(2.5교시 = 11:00~11:30)으로 읽는다. 슬롯·합치기 규칙은 같다.

3차(2026-11-23 사용자 결정): 원문에 요일·교시 자체가 없는 나머지 강좌(현장실습·현장과제·
프리인턴쉽 등 18)는 다른 공개 자료(학과 공지·센터 공지·편람)에서도 시각을 찾지 못해 시간 미정으로 둔다.

보류 유지: 없음. 교시 묶음과 강의실 수가 맞지 않으면 기존 정규 예약처럼 강의실을 비운다. 이미 scheduled인 강좌는 건드리지 않는다. 재실행해도
바뀌지 않는다.

    python3 tool/timetable/apply_hanbat_held_periods.py
"""
import datetime as dt
import json
import re
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
from asset_json import asset_text, write_asset  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
ASSETS = [ROOT / f'assets/timetable/hanbat-{c}-2026-2.json' for c in ('daejeon', 'sejong')]
CLOCK_URL = 'https://www.hanbat.ac.kr/kor/sub05_030301.do'
HOLIDAYS = {'2026-09-24', '2026-09-25', '2026-09-26', '2026-10-03', '2026-10-05', '2026-10-09'}
START, END = dt.date(2026, 9, 1), dt.date(2026, 12, 14)
DAYS = '월화수목금토일'


# 기존 정규 예약과 같은 슬롯: 주간 60분, 9교시는 18:00까지(야간 전 휴식 제외),
# 야간 12교시 20:30~21:30, 13교시 21:30~22:25. 14·15교시는 55분씩 이어 계산.
WEEK = {p: (480 + 60 * p, 540 + 60 * p) for p in range(1, 10)}
WEEK.update({10: (1120, 1175), 11: (1175, 1230), 12: (1230, 1290), 13: (1290, 1345),
             14: (1345, 1400), 15: (1400, 1455)})
SAT = {p: (480 + 60 * p, 540 + 60 * p) for p in range(1, 6)}
SAT.update({p: (840 + 55 * (p - 6), 895 + 55 * (p - 6)) for p in range(6, 16)})
assert WEEK[9] == (1020, 1080) and WEEK[13] == (1290, 1345) and WEEK[14] == (1345, 1400)
assert SAT[6] == (840, 895) and SAT[13] == (1225, 1280)

HELD_PREFIX = ' 예약 보류: '
NOTE = (' 공식 요일·교시로 정규 예약했습니다(운영 방식·폐강 여부는 판단하지 않음, 이전 보류 사유: {}).')
NOTE14 = ' 14교시 이후는 공식 교시표의 13교시 슬롯(55분)으로 이어 계산했습니다.'
NOTE15 = (' 15교시는 학과 공표 시간표(23:15~00:05)대로 자정을 넘으므로 다음 날 00:00~00:15'
          ' 구간으로 나눴습니다.')
NOTE_HALF = (' 반교시 N.5는 원문에 정의가 없어 N교시 슬롯 끝 직후 30분으로 읽었습니다'
             '(2026-11-23 사용자 결정).')
NO_CLOCK = {
    'ocu': ('노마드칼리지', 'OCU 온라인 강좌(2026-07-22 성인학습자 전담학과 수강신청 안내)'),
    'service': ('사회봉사', '사회봉사: 이론 2시간+봉사활동 30시간(학사안내 sub05_030304)'),
    'joint': ('', '연합교양대학 온라인 동영상+지역탐방(2026-07-22 학사공지 안내자료)'),
    'blank': ('', '공식 개설표에 요일·교시가 없음(2026-11-23 사용자 결정)'),
}
JOINT = {'대전의 재발견', '인문학의 향기'}
NO_CLOCK_NOTE = ' 학교가 정한 실시간 수업 시각이 없어 시간 미정으로 둡니다({}).'


def spans(schedule, room_text):
    """원문 교시 문자열 → 교시별 구간. 확정할 수 없으면 (None, 사유)."""
    text = (schedule or '').replace(' ', '')
    if not text or text == 'None':
        return None, 'no-time'
    matches = list(re.finditer(r'([월화수목금토일])([^월화수목금토일]+)', text))
    if not matches or ''.join(m[0] for m in matches) != text:
        return None, '교시 표기 미확인'
    rooms = (room_text or '').split(',') if room_text else ['']
    if len(rooms) not in (1, len(matches)):
        rooms = ['']  # 기존 정규 예약과 같이 대응이 불명한 강의실은 비워 둔다.
    out = []
    for j, m in enumerate(matches):
        day = DAYS.index(m[1]) + 1
        room = rooms[0 if len(rooms) == 1 else j]
        ps = m[2].strip(',').split(',')
        if day == 7 or not all(re.fullmatch(r'\d+(\.5)?', p) for p in ps):
            return None, '교시 표기 미확인'
        clock = SAT if day == 6 else WEEK
        for token in ps:
            p = int(float(token))
            if p not in clock:
                return None, '교시 표기 미확인'
            # 반교시 'N.5' = N교시 슬롯 끝 직후 30분(사용자 결정 2026-11-23).
            a, b = (clock[p][1], clock[p][1] + 30) if '.' in token else clock[p]
            out.append({'weekday': day, 'startMinute': a, 'endMinute': b,
                        'classroom': room, 'period': p})
    return out, ''


def meetings(parts):
    """기존 정규 예약 규칙: 날짜별로 펼친 뒤 같은 날·강의실 60분 미만 간격은 합침."""
    result = []
    d = START
    while d <= END:
        iso = d.isoformat()
        if iso not in HOLIDAYS:
            for s in parts:
                if s['weekday'] != d.isoweekday():
                    continue
                m = {k: s[k] for k in ('weekday', 'startMinute', 'endMinute', 'classroom')}
                m['date'] = iso
                prev = next((x for x in reversed(result) if x['date'] == iso
                             and x['classroom'] == m['classroom']), None)
                if prev and 0 <= m['startMinute'] - prev['endMinute'] < 60 \
                        and m['startMinute'] >= prev['startMinute']:
                    prev['endMinute'] = m['endMinute']
                else:
                    result.append(m)
        d += dt.timedelta(days=1)
    out = []
    for m in result:  # 자정을 넘는 구간(15교시)은 다음 날 00:00부터 이어 둔다.
        out.append(m)
        if m['endMinute'] > 1440:
            nxt = dt.date.fromisoformat(m['date']) + dt.timedelta(days=1)
            out.append({'weekday': nxt.isoweekday(), 'startMinute': 0,
                        'endMinute': m['endMinute'] - 1440, 'classroom': m['classroom'],
                        'date': nxt.isoformat()})
            m['endMinute'] = 1440
    return out


def no_clock(c):
    """학교가 실시간 수업 시각이 없다고 밝힌 강좌의 근거. 아니면 None."""
    dept = c['metadata']['originalEducationalFields'].get('openingDepartment')
    if c['courseName'] in JOINT:
        return NO_CLOCK['joint'][1]
    if c['sourceSchedule'] in ('None', '', None):
        for key in ('ocu', 'service'):
            name, why = NO_CLOCK[key]
            if dept == name or (key == 'service' and c['courseName'] == name):
                return why
        return NO_CLOCK['blank'][1]
    return None


def apply(data):
    changed = []
    for c in data['courses']:
        if c['scheduleStatus'] == 'scheduled':
            # 규칙 재현 확인: 기존 정규 예약도 같은 결과여야 한다.
            parts, _ = spans(c['sourceSchedule'], c['sourceClassroom'])
            assert parts and meetings(parts) == c['schedules'], c['sourceId']
            continue
        if c['scheduleStatus'] != 'unrecognized':
            continue
        why = no_clock(c)
        if why:
            c['scheduleStatus'] = 'unscheduled'
            meta = c['metadata']
            meta['formerHeldReason'] = meta.get('heldReason', '')
            meta['heldReason'] = ''
            c['remarks'] = c['remarks'].split(HELD_PREFIX)[0] + NO_CLOCK_NOTE.format(why)
            changed.append(c['sourceId'])
            continue
        parts, _ = spans(c['sourceSchedule'], c['sourceClassroom'])
        if not parts:
            continue
        c['schedules'] = meetings(parts)
        assert c['schedules'], c['sourceId']
        c['scheduleStatus'] = 'scheduled'
        meta = c['metadata']
        reason = meta.get('heldReason', '')
        meta['formerHeldReason'] = reason
        meta['heldReason'] = ''
        meta['clockSourceUrl'] = CLOCK_URL
        note = c['remarks'].split(HELD_PREFIX)[0] + NOTE.format(reason or '없음')
        if any(p['period'] >= 14 for p in parts):
            note += NOTE14
        if any(p['period'] == 15 for p in parts):
            note += NOTE15
        if '.' in c['sourceSchedule']:
            note += NOTE_HALF
        c['remarks'] = note
        changed.append(c['sourceId'])
    return changed


def main():
    for path in ASSETS:
        raw = path.read_text(encoding='utf-8')
        data = json.loads(raw)
        changed = apply(data)
        out = asset_text(data)
        if out != raw:
            write_asset(path, data)
        print(path.name, 'confirmed', len(changed))


if __name__ == '__main__':
    main()
