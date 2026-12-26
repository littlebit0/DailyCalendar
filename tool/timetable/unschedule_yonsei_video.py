#!/usr/bin/env python3
"""강의실이 모두 동영상인 연세대 보류 강좌를 시간 미정으로 바꾼다(#1525).

영상이라고 분명히 적힌 강좌는 정해진 출석 시각이 없으므로 같은 자료의 다른 영상 강좌처럼
`unscheduled`로 둔다. 원문 시각과 강의실은 강좌 정보에 그대로 남는다. 다시 실행하면 바뀌지 않는다.

    python3 tool/timetable/unschedule_yonsei_video.py
"""
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import held_confirm_common as common  # noqa: E402

VIDEO = re.compile(r'동영상(?:콘텐츠)?(?:\([^)]*\))?')
REASON = '강의실이 모두 동영상인 보류 강좌를 시간 미정으로 바꿈(#1525)'
NOTE = '강의실이 모두 동영상이라 정해진 수업 시각이 없는 강좌로 보고 시간 미정으로 둡니다. 원문 시각과 강의실은 그대로 남겼습니다.'


def main():
    for campus in ('sinchon', 'international', 'mirae'):
        path = f'assets/timetable/yonsei-{campus}-2026-2.json'
        dataset = common.load(path)
        count = 0
        for course in dataset['courses']:
            if course['scheduleStatus'] == 'unrecognized' and VIDEO.fullmatch(course['sourceClassroom']):
                common.unschedule(course, r'일정 보류: 온라인·혼합 수업[^\n]*', NOTE)
                count += 1
        print(path, count, common.save(path, dataset, REASON))


if __name__ == '__main__':
    main()
