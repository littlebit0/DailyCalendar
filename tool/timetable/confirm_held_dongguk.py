#!/usr/bin/env python3
"""동국대 서울·일산에서 공식 요일·시각이 있는데 보류된 강좌를 확정한다(#1522).

- 시각은 원문 괄호의 시작·끝(HH:mm)을 그대로 쓴다.
- 날짜는 이미 확정한 강좌와 같은 규칙(9/1~12/7, 공휴일·10/20~26 제외)이다.
- 집중이수는 비고의 기간 안에서만, `N주차 - M주차`는 그 주에만 넣는다.
  비고에서 앞 8주가 9/1(화)~10/26(월)이므로 한 주는 화요일에 시작한다.
- 강의실이 여럿이면 어느 시간의 강의실인지 알 수 없어 비워 둔다. 원문은 `sourceClassroom`에 남는다.

다시 실행하면 바뀌지 않는다.

    python3 tool/timetable/confirm_held_dongguk.py
"""
import datetime
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import held_confirm_common as common  # noqa: E402

DAYS = '월화수목금토일'
WEEK_ONE = datetime.date(2026, 9, 1)
HOLD = re.compile(r' 일정 보류: [^.]*\.')
REASON = '공식 요일·시각이 있는 동국대 보류 강좌를 그 시각으로 확정(#1522)'
NOTE = '2026-11-23 기준에 따라 학교 시간표의 요일·시각으로 확정했습니다.'


def slots(source):
    """[(weekday, start, end, first week, last week)] in source order."""
    out, first, last = [], 1, 15
    for chunk in re.split(r'(?<=\)), (?=[월화수목금토일\d])', source):
        weeks = re.match(r'(\d+)주차 - (\d+)주차 ', chunk)
        if weeks:
            first, last = int(weeks[1]), int(weeks[2])
            chunk = chunk[weeks.end():]
        m = re.fullmatch(r'([월화수목금토일](?:, [월화수목금토일])*) [\d.]+교시\((\d\d):(\d\d)\)'
                         r' ~ [\d.]+교시\((\d\d):(\d\d)\)', chunk)
        if not m:
            raise ValueError(source)
        for day in m[1].split(', '):
            out.append((DAYS.index(day) + 1, int(m[2]) * 60 + int(m[3]),
                        int(m[4]) * 60 + int(m[5]), first, last))
    return out


def intensive(remarks):
    """The `(09.01.(화) ~ 10.26.(월))` or `(9/1~10/26)` range, or None."""
    if '집중이수' not in remarks:
        return None
    m = re.search(r'(\d{1,2})[./](\d{1,2})\.?(?:\([월화수목금토일]\))?\s*~\s*(\d{1,2})[./](\d{1,2})', remarks)
    if not m:
        raise ValueError(remarks)
    return tuple(datetime.date(2026, int(m[a]), int(m[a + 1])).isoformat() for a in (1, 3))


def main():
    for campus in ('seoul', 'ilsan'):
        path = f'assets/timetable/dongguk-{campus}-2026-2.json'
        dataset = common.load(path)
        regular = common.weekday_dates(dataset)
        count = 0
        for course in dataset['courses']:
            if course['scheduleStatus'] != 'unrecognized' or not course['sourceSchedule']:
                continue
            native = course['metadata']['nativeEducationalRow']['비고'] or ''
            period = intensive(native) or ('2026-09-01', '2026-12-07')
            rooms = course['sourceClassroom']
            room = '' if re.search(r'\), ', rooms) else rooms
            schedules = []
            for weekday, start, end, first, last in slots(course['sourceSchedule']):
                for date in regular[weekday]:
                    week = (datetime.date.fromisoformat(date) - WEEK_ONE).days // 7 + 1
                    if period[0] <= date <= period[1] and first <= week <= last:
                        schedules.append({'weekday': weekday, 'startMinute': start, 'endMinute': end,
                                          'classroom': room, 'date': date})
            schedules.sort(key=lambda s: (s['date'], s['startMinute']))
            note = NOTE
            if intensive(native):
                note += ' 비고에 적힌 집중이수 기간 안에서만 넣었습니다.'
            if '주차' in course['sourceSchedule']:
                note += ' 원문에 적힌 주차에만 넣었습니다(1주차는 9/1~9/7).'
            if not room:
                note += ' 강의실이 여럿이라 시간별 강의실은 비워 두었습니다.'
            course['remarks'], n = HOLD.subn('', course['remarks'])
            if n != 1 or not schedules:
                raise ValueError(course['sourceId'])
            common.confirm(course, schedules, note)
            course['metadata']['heldReasons'] = []
            count += 1
        print(path, count, common.save(path, dataset, REASON))


if __name__ == '__main__':
    main()
