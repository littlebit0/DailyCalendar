#!/usr/bin/env python3
"""Ajou 2026-2: show one row for a class that several departments open (#1394).

The course-plan search lists the same class once per department under its own offering number.
Rows with the same course code, section, title, professor and time become one course that keeps
every department's classification, credits and remarks. The first row's `sourceId` stays, and the
others move to `sourceIdAliases`, so a class added from any of them is still recognised.

    python3 tool/timetable/merge_ajou_shared_rows.py

Re-running is a no-op. import_ajou.py applies the same merge to a new import.
"""
import json

ASSET = 'assets/timetable/ajou-main-2026-2.json'
REASON = '#1394 과목 코드·분반·교수·시각이 같은 학과별 행을 한 강좌로 합침(예전 sourceId는 별칭으로 보존)'
SAME = ('courseCode', 'section', 'courseName', 'professor', 'sourceSchedule', 'sourceClassroom',
        'scheduleStatus', 'schedules')
BY_DEPARTMENT = ('departmentCredits', 'departmentClassifications', 'departmentRemarks')


def merge_shared_rows(courses):
    merged = {}
    for course in courses:
        key = json.dumps([course[field] for field in SAME], ensure_ascii=False, sort_keys=True)
        first = merged.get(key)
        # A department listed twice would lose one row's details, so such a row stays apart.
        if first is None or set(first['departments']) & set(course['departments']):
            merged[key if first is None else course['sourceId']] = dict(course)
            continue
        first['sourceIdAliases'] = [*first.get('sourceIdAliases', []), course['sourceId'],
                                    *course.get('sourceIdAliases', [])]
        first['departments'] = first['departments'] + course['departments']
        for field in BY_DEPARTMENT:
            first[field] = {**first[field], **course[field]}
        if first['credits'] != course['credits']:
            first['credits'] = None
    return list(merged.values())


def main():
    from held_confirm_common import load, save

    dataset = load(ASSET)
    before = len(dataset['courses'])
    dataset['courses'] = merge_shared_rows(dataset['courses'])
    save(ASSET, dataset, REASON)
    print(f'{before} -> {len(dataset["courses"])}')


if __name__ == '__main__':
    main()
