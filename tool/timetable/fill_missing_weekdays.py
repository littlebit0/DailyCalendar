#!/usr/bin/env python3
"""서강대·성균관대·고려대·숭실대·창원대·수원대·연세대 미래 강좌에 빠진 요일을 채운다(#1521).

2026-11-23 기준(공식 요일과 시각이 있으면 그 시각으로 확정)은 `unrecognized` 강좌에만
적용됐다. 날짜가 몇 개라도 들어 있어 `scheduled`였던 아래 강좌는 요일이 빠진 채 남았다.

- 시각은 원문 `sourceSchedule`을 학교별 확정 도구의 함수로 읽는다.
- 날짜는 같은 자료의 정규 강좌가 쓰는 요일별 날짜(공휴일·시험 기간 제외)다.
- 강의계획서·비고에 기간, 면담, 시험, 실습 주가 적힌 강좌는 그 날짜를 뺀다(COURSES의 값).
- 이미 들어 있던 날짜는 강의실과 수업 방식까지 그대로 둔다. 다시 실행해도 결과가 같다.

경희대 34개는 강의계획서의 주차를 함께 쓰는 `apply_khu_syllabus_weeks.py`가 채운다.

    python3 tool/timetable/fill_missing_weekdays.py
"""
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import apply_changwon_period15 as changwon  # noqa: E402
import apply_korea_official_times as korea  # noqa: E402
import confirm_held_skku as skku  # noqa: E402
import confirm_held_ssu as ssu  # noqa: E402
import confirm_held_suwon as suwon  # noqa: E402
import held_confirm_common as common  # noqa: E402

DAYS = '월화수목금토일'
REASON = '원문에 있는 요일이 빠져 있던 강좌를 공식 요일·시각으로 채움(#1521)'
FILLED = '학교 시간표의 요일·시각으로 빠진 수업을 채웠습니다. 공휴일과 시험 기간은 뺐습니다.'


def sogang_meetings(course):
    """`월,수 12:00~13:15 [K212]`"""
    m = re.fullmatch(r'([월화수목금토일](?:,[월화수목금토일])*) (\d\d):(\d\d)~(\d\d):(\d\d) \[([^\]]*)\]',
                     course['sourceSchedule'].strip())
    if not m:
        raise ValueError(course['sourceSchedule'])
    return [{'weekday': DAYS.index(day) + 1, 'startMinute': int(m[2]) * 60 + int(m[3]),
             'endMinute': int(m[4]) * 60 + int(m[5]), 'classroom': m[6]} for day in m[1].split(',')]


def yonsei_meetings(course):
    """`월7(목8,9,10,11)`: 1교시 09:00부터 60분씩, 11교시 이후도 기존 자료처럼 이어 센다."""
    room = set(re.findall(r'[^()\s]+', course['sourceClassroom']))
    text = course['sourceSchedule']
    groups = re.findall(r'([월화수목금토일])(\d+(?:,\d+)*)', text)
    if len(room) != 1 or re.sub(r'[월화수목금토일]\d+(?:,\d+)*|[()]', '', text):
        raise ValueError(text)
    return common.merge([
        {'weekday': DAYS.index(day) + 1, 'startMinute': 480 + int(p) * 60,
         'endMinute': 540 + int(p) * 60, 'classroom': next(iter(room))}
        for day, periods in groups for p in periods.split(',')])


def korea_meetings(course):
    """강의실이 적히지 않은 줄은 비워 두고, 같은 시각의 두 강의실은 함께 적는다."""
    lines, _ = korea.parse_lines({**course, 'sourceClassroom': ''})
    return common.merge([
        {'weekday': wd, 'startMinute': a, 'endMinute': b, 'classroom': room}
        for wd, a, b, room in korea.weekly_segments(course['campus'], lines)])


def changwon_meetings(course):
    return changwon.blocks(course['sourceSchedule'])[1]


SOGANG_TAIL = (' 원문에 한 요일의 날짜만 있으면 다른 요일을 추정하지 않음.', '')
SSU_CHAPEL = {
    'day': '수목', 'replace': [(
        '학교가 날짜·시각·장소를 직접 안내한 첫 수업 1회만 반영했습니다. 후속 정규수업과 공휴일 온라인 '
        '보강의 날짜·방식은 확인 중이며 추가하지 않았습니다.',
        '학교가 안내한 그룹 기간 안에서 매주 수업을 넣었습니다. 공휴일 온라인 보강은 넣지 않았습니다.')]}
ARCH = {
    'day': '화', 'replace': [(re.compile(r' 금요일4–7교시의.*$', re.S),
                             ' 화요일은 원문에 강의실이 없어 비워 두었습니다.')]}
YONSEI = [
    ('11교시 이후가 섞인 하나의 group 전체는 보류하며 알려진 앞부분을 잘라 예약하지 않았습니다.',
     '11교시 이후는 60분 교시를 이어서 계산했습니다.'),
    ('\n일정 보류: 공개 수업시간 표기의 의미를 확인해야 합니다.', '')]
SKKU_OPERATION = ('\n' + skku.DROP[0], '')

# day: 새로 넣을 요일. skip: 넣지 않을 날짜(시작분을 붙이면 그 시각만). period: 과목 기간 안에서만.
COURSES = {
    'sogang-unknown': (sogang_meetings, {
        'ETU4001-01': {'day': '목', 'replace': [
            ('원문은 매주화요일날짜만직접명시하므로 목요일날짜추정없음. ', ''), SOGANG_TAIL]},
        'EUR3231-01': {'day': '월', 'replace': [
            ('원문매주수요일날짜만·월요일배정추정없음.', ''), SOGANG_TAIL]},
        'GIS2001-01': {'day': '월', 'replace': [
            ('원문수요일만명시 월요일추정없음. ', ''), SOGANG_TAIL]},
        'GIS2001-02': {'day': '월', 'replace': [
            ('원문수요일만명시 월요일추정없음. ', ''), SOGANG_TAIL]},
        'GME4004-01': {'day': '목', 'replace': [
            ('원문화요일날짜만: 목요일추정없음(native10/22시험도원문날짜미확인held).', ''), SOGANG_TAIL]},
        # 계획서가 14주 개별발표, 15주 보강, 16주 시험으로 적어 13주(11/23)까지만 넣는다.
        'JPN4011-01': {'day': '월', 'skip': ['2026-11-30', '2026-12-07', '2026-12-14'], 'replace': [
            ('계획서에 명시된 수요일 일반 강의일12회만 반영했습니다. 월요일 실제 수업일과14주 개별발표',
             '13주까지의 수업을 넣었습니다. 14주 개별발표')]},
    }),
    'skku-humanities': (lambda c: skku.meetings(c['sourceSchedule']), {
        # 계획서가 10/14·21, 12/2·9(03분반)과 하루 뒤(09분반)를 개별 면담, 16주를 보강으로 적는다.
        'GEDW002-03': {'day': '수', 'skip': ['2026-10-14', '2026-10-21', '2026-12-02', '2026-12-09',
                                           '2026-12-16'], 'replace': [
            (re.compile(r'^학교current2026.*$', re.M),
             '학교 시간표(수 13:30~14:45)와 계획서(수 13:00~14:45)의 시작 시각이 달라 학교 시간표를 따랐습니다. '
             '개별 면담일과 보강일은 넣지 않았습니다.'), SKKU_OPERATION]},
        'GEDW002-09': {'day': '목', 'skip': ['2026-10-15', '2026-10-22', '2026-12-03', '2026-12-10',
                                           '2026-12-17'], 'replace': [
            (re.compile(r'^학교current2026.*$', re.M),
             '학교 시간표(목 13:30~14:45)와 계획서(목 13:00~14:45)의 시작 시각이 달라 학교 시간표를 따랐습니다. '
             '개별 면담일과 보강일은 넣지 않았습니다.'), SKKU_OPERATION]},
        # 중간시험 날은 첫 시간만 수업이고, 기말시험 날은 넣지 않는다.
        'MAE2008-01': {'day': '월', 'skip': ['2026-10-19 630', '2026-12-14'], 'replace': [
            (re.compile(r'^학교현재2026.*$', re.M),
             '중간시험일(10/19)은 계획서에 수업이 적힌 09:00~10:15만 넣고, 기말시험일(12/14)은 뺐습니다.'),
            SKKU_OPERATION]},
        'MAE3001-01': {'day': '수', 'skip': ['2026-10-21 630', '2026-12-16'], 'replace': [
            (re.compile(r'^학교 현재2026.*$', re.M),
             '중간시험일(10/21)은 계획서에 수업이 적힌 09:00~10:15만 넣고, 기말시험일(12/16)은 뺐습니다.'),
            SKKU_OPERATION]},
    }),
    'korea-seoul': (korea_meetings, {
        'ARCH106-01': ARCH, 'ARCH106-02': ARCH, 'ARCH106-03': ARCH,
        'SEMI110-00': {'day': '화', 'replace': [(
            re.compile(r' 월요일 직접 공표된 강의실.*$', re.S),
            ' 화요일은 이론·실습 강의실이 정해져 있지 않아 비워 두었습니다.')]},
        'LIBT369-00': {'day': '수', 'replace': [(
            '원문 시각과 강의실이 확인된 회차만 부분 예약했고 미배정·원격 배정 미확정·실 중복 회차는 별도로 '
            '보류했습니다.', '수요일은 원문의 두 강의실을 함께 적었습니다.')]},
    }),
    'korea-sejong': (korea_meetings, {'GSSO091-00': {'day': '화', 'note': FILLED}}),
    'ssu-main': (lambda c: ssu.meetings(c['sourceSchedule']), {
        **{f'21500785-{n:02d}': SSU_CHAPEL for n in range(1, 13)},
        # 비고: 9/24 영상, 10/20 자율학습, 10/22 시험(12/8·10은 정규 날짜 밖).
        '21505515-01': {'day': '화목', 'skip': ['2026-10-20', '2026-10-22'], 'replace': [
            ('현재 강의계획에 직접 적힌 날짜와 같은 과목의 공개 시간표 시각·강의실만 반영했습니다. ', ''),
            (' 주차 번호만 있는 수업 날짜나 자율학습을 대면 수업으로 추가하지 않았습니다. 날짜가 직접 기재된 '
             '9월 1일·3일·8일·10일 수업 4회만 반영했습니다. 이후 주차의 일반 수업 날짜는 확인 중입니다.',
             ' 학교 시간표의 요일·시각으로 매주 수업을 넣었습니다.')]},
    }),
    'suwon-unknown': (lambda c: suwon.meetings(c['sourceSchedule']), {
        key: {'day': day, 'replace': [(re.compile(
            r'(?<=사용자 수업방식 선택 유지\.) native period9\+.*$', re.S), '\n' + suwon.NOTE)]}
        for key, day in {'03428-001': '목', '08336-001': '화', '04304-001': '월', '09473-003': '월',
                         '09676-001': '월', '10031-003': '월'}.items()}),
    'yonsei-mirae': (yonsei_meetings, {
        'AHI3005-01': {'day': '월', 'replace': YONSEI}, 'ASD2008-01': {'day': '월', 'replace': YONSEI},
        'ASD3006-01': {'day': '목', 'replace': YONSEI}, 'CHY4010-01': {'day': '금', 'replace': YONSEI},
        'MAI2002-01': {'day': '목', 'replace': YONSEI}}),
}

# 창원대는 시험 하루만 들어 있었다. 집중이수 두 강좌는 계획서의 강의 주에만 넣는다.
CHANGWON = {
    **{key: None for key in ('CFA0002-00', 'CFA0056-00', 'CFA0085-00', 'CFA0136-00', 'NSA0014-00',
                             'PAA0105-60')},
    # 1~10주 강의(11/3은 기말고사), 11주부터 임상실습.
    'NSA0035-00': lambda date: date <= '2026-11-09' and date != '2026-11-03',
    # 1~6주 실습, 7주부터 강의.
    'NSA0053-00': lambda date: date >= '2026-10-13',
}
CHANGWON_HOLD = re.compile(r' 예약보류: .*$', re.S)
CHANGWON_NOTE = ' 학교 시간표의 요일·교시로 정규 수업을 넣었습니다. 시험 시각은 따로 남겼습니다.'
CHANGWON_WEEKS = ' 집중이수 강좌라 계획서에 강의가 적힌 주에만 넣었습니다.'


def key(course):
    return f"{course['courseCode']}-{course['section']}"


def skipped(meeting, skip):
    return meeting['date'] in skip or f"{meeting['date']} {meeting['startMinute']}" in skip


def combine(course, meetings):
    """있던 날짜는 그대로 두고 새 날짜만 더한다. `period`는 새 날짜를 담게 넓힌다."""
    known = {(m['date'], m['startMinute']) for m in course['schedules']}
    fresh = [m for m in meetings if (m['date'], m['startMinute']) not in known]
    course['schedules'] = sorted(course['schedules'] + fresh, key=lambda m: (m['date'], m['startMinute']))
    dates = [m['date'] for m in course['schedules']]
    period = course['period']
    course['period'] = {**period, 'startDate': min([period['startDate'], *dates]),
                        'endDate': max([period['endDate'], *dates])}


def rewrite(course, edit):
    if course.get('departmentRemarks'):
        course['departmentRemarks'] = {k: edit(v) for k, v in course['departmentRemarks'].items()}
    if course.get('remarks'):
        course['remarks'] = edit(course['remarks'])


def replaced(text, spec, name):
    for old, new in spec.get('replace', []):
        changed = old.sub(lambda _: new, text) if isinstance(old, re.Pattern) else text.replace(old, new)
        if changed == text and new.strip() not in text:
            raise ValueError(f'{name}: remark changed, expected {old!r}')
        text = changed
    note = spec.get('note')
    return text if not note or note in text else f'{text.rstrip()} {note}'


def fill(name):
    path = f'assets/timetable/{name}-2026-2.json'
    dataset = common.load(path)
    parse, specs = COURSES[name]
    dates = common.weekday_dates(dataset)
    left = set(specs)
    for course in dataset['courses']:
        spec = specs.get(key(course))
        if not spec:
            continue
        left.discard(key(course))
        weekly = [m for m in parse(course) if DAYS[m['weekday'] - 1] in spec['day']]
        found = [m for m in common.expand(weekly, dates) if not skipped(m, spec.get('skip', []))]
        if spec is SSU_CHAPEL:
            found = [m for m in found if course['period']['startDate'] <= m['date'] <= course['period']['endDate']]
        before = len(course['schedules'])
        combine(course, found)
        rewrite(course, lambda text: replaced(text, spec, key(course)))
        if 'partialCoverage' in course:
            course['partialCoverage'] = False
        print(name, key(course), before, '->', len(course['schedules']))
    if left:
        raise ValueError(f'{name}: missing {sorted(left)}')
    common.save(path, dataset, REASON)


def fill_changwon():
    path = changwon.PATH.as_posix()
    dataset = common.load(path)
    left = set(CHANGWON)
    for course in dataset['courses']:
        if key(course) not in CHANGWON:
            continue
        left.discard(key(course))
        weeks = CHANGWON[key(course)]
        education = course['sourceEducation']
        review = education['regularReservationReview']
        exams = changwon.exam_dates(education['currentPublicPlanFields'])
        merged = changwon_meetings(course)
        found = [m for m in changwon.slots(merged, exams) if weeks is None or weeks(m['date'])]
        before = len(course['schedules'])
        combine(course, found)
        if weeks is None:  # 다른 정규 강좌와 같은 수업 기간
            course['period'] = {'startDate': min(course['period']['startDate'], changwon.START.isoformat()),
                                'endDate': max(course['period']['endDate'], changwon.END.isoformat())}
        course['sourceClassroom'] = ' / '.join(dict.fromkeys(m['classroom'] for m in merged))
        if review['kind'] == 'held':
            review.update(kind='publicWeeklyReservation' if weeks is None else 'publicIntensiveWeeks',
                          formerHoldReasons=review['holdReasons'], holdReasons=[], clockSourceUrl=changwon.CLOCK_URL)
        note = CHANGWON_NOTE + (CHANGWON_WEEKS if weeks else '')
        rewrite(course, lambda text: CHANGWON_HOLD.sub('', text) if note in text
                else CHANGWON_HOLD.sub('', text) + note)
        print('changwon', key(course), before, '->', len(course['schedules']))
    if left:
        raise ValueError(f'changwon: missing {sorted(left)}')
    common.save(path, dataset, REASON)


def main():
    for name in COURSES:
        fill(name)
    fill_changwon()


if __name__ == '__main__':
    main()
