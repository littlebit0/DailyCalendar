#!/usr/bin/env python3
"""강좌 비고에서 자료 변환 기록을 떼어 앱이 보여 줄 비고를 만든다(#1408).

`remarks`와 `departmentRemarks`는 원문과 변환 기록이 섞인 근거로 그대로 둔다.
변환 기록이 들어 있던 강좌만 학교 안내만 남긴 비고를 자료 파일의 `appRemarks`에
`{강좌 sourceId: {remarks, departmentRemarks}}`로 모은다. 앱은 여기에 있는 강좌는 이것만
읽고, 없는 강좌는 원래 필드를 읽는다.
자료를 고치는 도구를 돌린 뒤에는 이 도구를 마지막에 다시 돌린다. 결과가 같으면 바뀌지 않는다.

    python3 tool/timetable/separate_app_remarks.py
"""
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import held_confirm_common as common  # noqa: E402

REASON = '강좌 비고에서 변환 기록을 떼어 앱이 보여 줄 비고를 따로 둠(#1408)'

# 학교 원문 앞에 붙는 이름표. 앞의 변환 기록과 이어 적혀 있어도 여기서 끊는다.
LABEL = (r'(?:원문\s*비고|수강학과 원문|수강 대상|수강대상|원문 수강조건|계획서 수강 조건 원문|이수 구분 원문 보조 표기'
         r'|수강유의사항|수강자격|교과구분|원본 특이사항|원본 제한|원문 추가정보|조회별 학과|공식 이수구분|원어강의구분|수업방법'
         r'|제한사항|수강안내|학교 원문 안내|선수과목/공학인증 원문|선수·사전이수 안내|대상학년|인원제한|이수학년)')
SPLIT = re.compile(
    r'(\n+'
    r'|(?<=[가-힣)\]"”」]\.)(?!\d)\s*'
    r'|(?<=[A-Za-z]\.) +(?=[가-힣])'
    r'|(?<=;)\s+'
    r'|\s+/\s+|\s+·\s+|\s*\|\s+'
    r'|(?<![(\s])\s*(?=2026-1[0-2]-\d\d(?:\([^)]*\))?:? ?(?:사용자|확인|재확인|공식|원문|공지|학칙|기준|결정|수강안내|조회|재검토))'
    r'|\s*(?=(?:일정 보류|예약 ?보류|일정 미생성|운영 검토|수업 운영 미확인|(?<!예약)(?<!예약 )(?<!일정 )보류)\s*:)'
    r'|\s+(?=강의실 코드와 공식|현재 계획서에 (?:시간|수업 단위)|공식 수업시간표에 게시|현재 ?2026|현재 재검토|원문 시각과 강의실이 확인된|공식 요일·교시로 정규)'
    r'|\s+(?=\S{0,12} ?개강~? ?\S*중간시험|동일 제목 블록)'
    r'|(?<=학년도 2학기)\s+(?=원문)'
    r'|\s*(?=공식 시각 확정|DU-Flex 대면 시각 확정)'
    r'|\s+(?=공식 요일·(?:교시|시각) 기준 확정)|\s*(?=\(수강 금지로 해석하지)'
    r'|\s+(?=공휴일 및 부득이한 휴강의 영상|휴업일 실습 동영상 대체|보충수업은 비대면 계획)'
    r'|\s+(?=교시 시각:|2026-2학기 광주전남권역 대학 간 학점교류 안내|이수구분·담당교수·학점:|과목별 직접 공표 시각|현재 원문 비고에 직접|미정인 기본 시간표를)'
    rf'|\s*(?={LABEL}\s*:))')

# 변환 기록에만 나오는 말. 학교가 쓴 비고에는 나오지 않는 표현만 적는다.
RECORD = re.compile('|'.join((
    r'예약 ?(?:계획|범위|보류|을|은|이|으로|하|합니다|했|입니다|틀|부분|방식|시각|생성|에서|제외|날짜|기본|표시|에)', r'(?:정규|일반|부분|주간|공개)\s?예약',
    r'사용자 ?(?:수업|강의|선택|방식|결정|지시|\d|가 선택|의 선택|는 선택)', r'사용자가 (?:선택|실제)', r'override', r'발명', r'추정(?:하|해|으로)',
    r'(?:생성|주장|단정|반영|배정|판단|변환|적용|배치|치환|강제)하지 않', r'만들지 않', r'생성 없음', r'미생성', r'이어 계산', r'슬롯', r'근거 없음',
    r'(?:미확인|미확정|미검증)(?:입니다|이|으로|;|\.|$| 부분| 완료)', r'(?:확인|검증)되지 않았', r'확인하지 못', r'확정(?:이|한 (?:정보|자료|시간표)|하는 자료| 자료| 확인)[^.]{0,12}(?:아니|아닙)',
    r'(?:그대로 )?보존(?:합|했|하|되|됩|한 |;)', r'보수적', r'보류(?:합|했|하|한|로|기록|사유| 사유)', r'일정 보류', r'일정 미생성', r'수업 운영 미확인', r'운영 검토:',
    r'시간 미정(?:으로|을| 강좌|:|\()', r'시각으로 확정', r'기준 확정', r'(?:교시|시각|시간)(?:로|으로) (?:확정|정규|이어|읽|예약|계산)', r'공식 시각 확정', r'대면 시각 확정',
    r'재조회', r'별도 원문 큐', r'별도 큐', r'원문 (?:교시|괄호|날짜|주차|시각|시간표|강의실|분반|표 제목|수업시간|토|실습|일반운영|비지정|열|행|폐강|전체|캠퍼스|과목|교수|교과|예약|대면|수업번호|코드|혼합|운영|내|계획|특정|공시|분위|요일|비대면|literal|HH|clock|상|자체|병기|표기|인쇄|제목|실시간|최종|두|편성|은|에 [^필]|과 )',
    r'원문(?:에 (?:요일|명시|남은|알려진|대면|적힌|없)|은 |이 (?:대면|실시간|아)|분|날짜|대면)', r'빈값|빈 값|빈칸으로', r'겨울방학 전날|동계방학 전날', r'학기 ?경계', r'unknown|native|metadata|physical|unresolved|unconfirmed|unverified|clock|current (?:room|header|rule|in-person header|Tuesday/Thursday)|Unconfirmed|Requires|Missing',
    r'실제 ?출석', r'등교·집중이수', r'재확인:|재검토:', r'(?:공개|공식) (?:조회|방문자|요일|원문|교시표|종합강의시간표|수강편람|시간표|강의일람표|수업시간표|강의시간표)', r'교시 시각', r'강의실 코드와',
    r'시간표에 추가할 수 없', r'(?:휴일|시험|기간|주차|날짜|구간|예외|강의|일정|반복|\)|#|\d|[은는])[을를은는]? ?(?:\S+ )?제외(?:합니다|했습니다|하며|하고|;|한 범위|했으며)', r'기준에 따라 학교', r'학교 자료에 요일과', r'확정했습니다|확정합니다', r'빼(?:고|요)|뺐습니다|뺍니다',
    r'(?:캠퍼스|강의실|코드|학점|분반|방식|장소|시각|날짜|이수구분|구분|단위)[^.;]{0,30}(?:미공개|미게시|미확인|미지정|빈)', r'(?:미공개|미게시)(?:로|이며|입니다|이면|\.)', r'별도 (?:확인|기록|검토|검증)', r'최신 (?:폐강|변경|전체)', r'누적 ?폐강',
    r'파생했|원문충돌은 보류|긴 표기로 통일|^보류:|수업 단위가 별도로|수업시간표에 게시, |개강~?[^.]*중간시험[^.]*제외|정해진 수업 시각이 없습니다|일반수업만 예약|별도 선택됨\(자료실|기간 단축 근거|날짜 MMDD|넣지 않았|복원하지 않|공식 단위 출처|unpublished|시간 미정 처리|^제외 주차|^학교 자체$|강의일람표 본책|Unpublished|다른 수업과 시간 중복 수강|^영상·미확정|출석 예약 없음|실습으로 확인했|정규시간표 기준|줄이지 않|병합하지 않|경계입니다|사용하지 않았|까지 예약,|확정은 아닙|needs |semantic|allocation|^별도 교과목코드 및 분반|^휴일 자율보강 및|^2026-09-01 개강|^요일·교시 원문 없음|^N주차는 학사일정|교육시간표 ?조회 ?소속|코드및개설주관|공개 자료에 완전히 게시되지|학기 범위는|연속 교시 사이|^공개 시각·현재 운영 변경|^현재 공개 계획의 법정|^수강제한 세부 자료가 없는|임의 시험주|교시 시작|다른 요일에서 빌리|^숫자 분반은|분반으로 분해하지|문구와 구분합니다|학점으로 가정하지|폐강 목록에 없는|Drive 데이터|전파하지 않|가정하지 않|차용하지 않|옮기지 않|해석하지 않|확정하지 않|확정 날짜가 아닙|추가하지 않|바꾸지 않|주장과 다|자동 (?:일정|시간)|표시합니다|제공합니다|기록합니다|대조했습니다|포함했습니다|적용했습니다|적용합니다|적용\.|계산했습니다|따랐습니다|채웠습니다|넣었습니다|비워 두었습니다|교체했습니다|계산합니다|(?:그대로|따로) 남겼습니다|반영했습니다|정했습니다|연결했습니다|함께 적었습니다|(?<!중점을 )둡니다|유지합니다|산출(?:한|된)? 경계',
)))
# 위 말이 들어 있어도 학교가 쓴 문장.
KEEP = re.compile(rf'^(?:원문 폐강 표기|시험 안내:|원문 비고 ["“]|원문 표 제목:|원문 강의실: ?\S|[^.]*공개 시험 약속:|(?:공식 종합강의시간표|[^:]*(?:PDF[^:]*|편람[^:]*|개설강좌현황표[^:]*|강의시간표 공지[^:]*)) 원문:|{LABEL}\s*:(?!\s*(?:비대상|\S+) (?:강의실 코드|20))|교육기간)'
                  r'|결석|감점|레포트|출석점수|점수[에를]|성적(?:에|은| 절대|평가)|강 의 계 획|교강사명|교과목명|성명|수강신청 가능'
                  r'|피드백을|공부에|협의하여|(?<!예약을 )(?<!계획을 )제공합니다|제외하고는|절대평가를|간호과정 적용하지 않음|신청 가능, 타전공|선수학습 조건이며')
# 학교 문장처럼 보여도 변환할 때만 쓴 말. KEEP보다 먼저 본다.
STRONG = re.compile(
    r'사용자 ?(?:수업|선택|방식|결정|모드)|(?:예약|추정|생성|계산|조인|확대|주장|강제|투영)\d{0,2}(?:HH)?(?:생성)?0(?!\d)|추정안함|추정한 시험'
    r'|partialCoverage|literal|locator|liveOnline|inPerson|\bheld\b(?! (?:off|on)line)|시간보류|보류(?:[.;]|$| 날짜)|임의 ?(?:교시별|로 (?:각|복사))|임의 (?:교정|합치)'
    r'|^교시 시각:|강의일람표 본책 과목번호|실제수업시간을 사용합니다|강의시간 안내에서 .*확인|예약 블록|기존 검증 기준|직접 공표 시각을 일반|기본 시간표를 변경하지|계획 ?반영[.]|예정일 반영[.]|(?:주차|계획|수업)만 반영|시각만 반영한|(?:원문|사실)보존|표시#?\d*분을 구분|\d분을 구분|게시판.*시간표가 없음|주를 대조한|강의실 대조[.]|예정시험만 반영|교육JSON|결합한 예약|시각을 직접 적어 정규|cannot be assumed|미확인 주차 제외|시험 \d회를 반영|주장은 ?하지|no date inferred|ungenerated|not proved|not the published two|exclude that date'
    r'|이어 계산|학생 선택을 존중|이전 8월 편람 값|^2026-1[0-2]-\d\d 확인: 같은|^내부 식별자는')

# 학교가 쓴 영어 문장에도 나오는 말. 변환 기록에만 나오는 말인지 볼 때는 빼고 본다.
SCHOOL_ENGLISH = re.compile(
    r'\b(?:be|is|are|was|were) held\b|alternative|\bnative (?:language|speaker|English)'
    r'|\bphysical(?:ly present| Electronics| entity)|\bsemantic segmentation|\b(?:needs and progress|instructor needs|individual needs)\b|\bMissing \d/\d'
    r'|\bare unknown -', re.I)


def _is_record(piece):
    piece = SCHOOL_ENGLISH.sub('', piece)
    return bool(STRONG.search(piece) or RECORD.search(piece) and not KEEP.search(piece))


JSON_LIMIT = re.compile(r'\{"[^{}]*\}')


def _limit(match):
    """A Hanyang registration limit row as a sentence."""
    row = json.loads(match[0])
    if 'isujehanSosokNm' not in row:
        return match[0]
    who = row['isujehanSosokNm'] or ''
    if row.get('isujehanJeongongNm'):
        who += f"({row['isujehanJeongongNm']})"
    grades = {}
    for grade in range(1, 6):
        if value := row.get(f'grade{grade}'):
            grades.setdefault(value, []).append(str(grade))
    rules = [f"{'·'.join(numbers)}학년 {value}" for value, numbers in grades.items()]
    if not rules and row.get('isujehanNm'):
        rules = [row['isujehanNm']]
    if row.get('bigo'):
        rules.append(row['bigo'])
    return f"{who}: {', '.join(rules)}" if rules else who


JSON_FLAGS = re.compile(r'\s*원본 제한: (\{[^{}]*\})')
# 한국기술교육대 강좌표(2026-07-28 편람)의 예/아니요 칸을 모두 옮긴다. 쿼터제는 4학년 우선 수강신청 제도다.
FLAGS = {'gradeAndDepartmentRestriction': '학년·학과 제한', 'departmentRestriction': '학과 제한',
         'fourthYearQuota': '4학년 우선 수강신청(쿼터제) 적용', 'creditsExcluded': '수강학점 미반영',
         'cancellationRestricted': '수강취소 제한', 'englishTeaching': '영어강의'}


def _flags(match):
    row = json.loads(match[1])
    notes = [name for key, name in FLAGS.items() if row.get(key) == 'Y']
    if row.get('combinedClass'):
        notes.append(f"합반 {row['combinedClass']}")
    return ''.join(f'\n{note}' for note in notes) + '\n'


JSON_COURSE = re.compile(r'[\s/]*학과별 원문 교육조건: (\{"[^{}]*\}(?:\s*/\s*\{"[^{}]*\})*)')


def _course_row(match):
    """Only the notes of whole Hanyang course rows; the rest is shown in its own place."""
    rows = [json.loads(row) for row in re.findall(r'\{"[^{}]*\}', match[1])]
    notes = dict.fromkeys(
        row[key] for row in rows for key in ('suupViewtypeNm', 'teuksuNm', 'suupMsg', 'etc') if row.get(key))
    return f"\n학교 안내: {', '.join(notes)}\n" if notes else '\n'


# 학교 안내와 변환 기록이 한 문장에 섞인 자리. 앞의 말이 든 문장을 떼면 뒤의 안내를 대신 남긴다.
MIXED = (
    ('노트북/충전기지참·closed book', '시험은 반드시 지정 강의실에 출석하여 iCampus에 접속해 응시 (노트북/충전기 지참, closed book)'),
    ('중간고사는 보고서로 대체하며', '중간고사는 보고서로 대체합니다.'),
    ('중간·기말 평가는 에세이 과제이며', '중간·기말 평가는 에세이 과제입니다.'),
    ('중간 평가는 과제로 진행하며', '중간 평가는 과제로 진행합니다.'),
    ('자료구조 사전 영상 시청 후', '선수 학습: 자료구조. 사전 영상 시청 후 대면 이론·실습 참여가 필요합니다.'),
    ('학생은 실제 당일 장소를 확인해야', '학생은 실제 당일 장소를 확인해야 합니다.'),
    ('무성의한 작품 평가 제외', '카피작/무성의한 작품은 평가에서 제외합니다.'),
    ('첫시간 오리엔테이션은 필참', '첫 시간 오리엔테이션은 필참입니다.'),
    ('첫오리엔테이션 필참', '첫 오리엔테이션은 필참입니다.'),
    ('생성형AI는 보조도구', '생성형AI는 보조도구이며 사용 여부·범위·도구·목적을 과제에 명시해야 합니다.'),
    ('저학년 진로1과목', '진로·취업 교과는 재학 중 저학년 진로 1과목·고학년 취업 1과목만 수강 가능하며 인성·진로세미나는 해당 제한에 포함되지 않습니다.'),
    ('모두 응시·제출해야 통과', '영어로 준비·읽기·토론·조별 참여해야 하며 중간과 기말을 모두 응시·제출해야 통과합니다.'),
    ('학생 발표이고 필기시험은 없습니다', '중간/기말은 학생 발표이고 필기시험은 없습니다.'),
    ('구글 계정과 드라이브가 필요', '구글 계정과 드라이브가 필요합니다.'),
    ('노트북 사용은 가능하나', '개인 노트북 사용은 가능하나 시험 때에는 불가합니다.'),
    ('노트북 지참, 실습 참여', '노트북 지참, 실습 참여, LMS 과제 제출 및 학문적 정직 준수'),
    ('드라이브 사전준비와 첫오리엔테이션', '구글 계정/이메일·드라이브 사전 준비, 첫 오리엔테이션 자료 확인, 중간/기말 필참'),
    ('팀 과제 동일점수', '팀 과제는 동일 점수이며 적극적으로 참여해야 합니다.'),
    ('매시간 준비물을 갖춘', '매시간 준비물을 갖추어야 합니다.'),
    ('실습복 착용·온라인', '실습복 착용·온라인 실습일지 제출·조별 정리와 퇴실'),
    ('실습평가 때 직접 제출', '매 실습 후 기록하고 간호술기/기말 실습평가 때 직접 제출해야 합니다.'),
    ('LMS 사전학습 후 출석 토론', 'FC는 LMS 사전학습 후 출석 토론·연습 방식입니다.'),
    ('멘토링 참여가 과제 조건', '6주차(10/7)는 실내체육관(제3강의동) 직무 Festival에서 현직자 2명 이상 멘토링 참여가 과제 조건입니다.'),
    ('첫9/4대면수업필수참석', '첫 9/4 대면수업 필수 참석'),
    ('노트북필수지참실습진행', '실습 때 노트북 필수 지참'),
    ('실습자료의외부유출금지', '모든 실습자료의 외부 유출 금지'),
    ('시험참석필수·예외의료대체평가', '시험 참석 필수'),
    ('글쓰기 과제 제출', '중간·기말은 글쓰기 과제 제출입니다.'),
    ('프로젝트작업 수업시간내필수출석', '11/27 프로젝트 작업은 수업시간 내 필수 출석, 12/4 최종발표는 비발표자도 출석'),
    ('필기시험 없이 과제로 대체', '중간·기말은 필기시험 없이 과제로 대체합니다.'),
    ('카메라/스피커켜기', '실시간 Zoom 수업 때 카메라/스피커를 켜야 합니다.'),
    ('작품 분석서·제작노트 제출', '중간·기말은 별도 필기시험이 없으며 작품 분석서·제작노트를 제출합니다.'),
    ('대면 지필고사라는', '중간·기말은 대면 지필고사입니다.'),
    ('대면 시험이지만', '중간·기말은 대면 시험이며 일시·교내 장소는 추후 공지합니다.'),
    ('에세이closedbook', '75분 in-class 에세이, closed book'),
    ('전자기기 사용과 청강이 금지', '전자기기 사용과 청강이 금지되어 있습니다.'),
    ('중간시험·기말시험이 없으므로', '이 강좌는 중간시험·기말시험이 없습니다.'),
    ('정확한 수업일은 강의계획서', '정확한 수업일은 강의계획서 및 오리엔테이션에서 확인해야 합니다.'),
    ('FC 안내는 동영상 사전학습', 'FC: 동영상 사전학습 후 수업 참여'),
)

CLOSED = '학교 자료에 폐강으로 표시된 강좌입니다.'


def split(text):
    """(app remarks, removed records) of one remark."""
    if not text:
        return text, []
    original = text
    text = JSON_FLAGS.sub(_flags, JSON_LIMIT.sub(_limit, JSON_COURSE.sub(_course_row, text)))
    text = re.sub(r'(원문 비고 "[^"]*"(?:\([^)]*\))?)이 있으나 원문 실제수업시간으로 예약했습니다\.', r'\1', text)
    parts = SPLIT.split(text)
    kept, removed = [], []
    cut = False  # 바로 앞에서 변환 기록을 뗐으면 남은 구분 기호도 뗀다.
    for i in range(0, len(parts), 2):
        piece, gap = parts[i], parts[i + 1] if i + 1 < len(parts) else ''
        if piece and _is_record(piece):
            removed.append(piece)
            if kept:
                kept[-1] = re.sub(r'(?:[ \t]+[/·|])+[ \t]*$', '', kept[-1])
            notes = [note for words, note in MIXED if words in piece and note not in ''.join(kept)]
            kept += [f'\n{note}\n' for note in notes]
            if '\n' in gap and kept:
                kept.append('\n')
            cut = True
        else:
            if cut:
                piece = re.sub(r'^(?:\s*[/·;,|])+\s*', '', piece)
                if piece and kept and not kept[-1][-1:].isspace():
                    piece = '\n' + piece
            kept.append(piece + (gap or ''))
            cut = cut and not piece
    if not removed:
        return text, [original] if text != original else []
    if '폐강(rmvlcYn=1)' in text:
        kept = [re.sub(r'원문에 폐강\(rmvlcYn=1\) 표기가 있으나\s*', CLOSED, k) for k in kept]
        if CLOSED not in ''.join(kept):
            kept.append('\n' + CLOSED)
    # 학교가 비워 둔 비고의 이름표만 남은 자리는 비운다.
    lines = [re.sub(r'(?:^|;\s*)원문\s*비고\s*:$', '', line.strip()) for line in ''.join(kept).split('\n')]
    return '\n'.join(line for line in lines if line), removed


def separate(course):
    """School-only remarks of one course, empty when nothing was removed."""
    app = {}
    text, removed = split(course.get('remarks'))
    if removed:
        app['remarks'] = text
    departments = {name: split(value) for name, value in (course.get('departmentRemarks') or {}).items()}
    if any(removed for _, removed in departments.values()):
        app['departmentRemarks'] = {name: text for name, (text, _) in departments.items()}
    return app


def main():
    for path in sorted(Path('assets/timetable').glob('*-2026-2.json')):
        dataset = common.load(path)
        remarks = {c['sourceId']: app for c in dataset['courses'] if (app := separate(c))}
        dataset.pop('appRemarks', None)
        if remarks:
            dataset['appRemarks'] = remarks
        print(f'{path.name}: {len(remarks)}/{len(dataset["courses"])}' + (' (변경)' if common.save(path, dataset, REASON) else ''))


if __name__ == '__main__':
    main()
