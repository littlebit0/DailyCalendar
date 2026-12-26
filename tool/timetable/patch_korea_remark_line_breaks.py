#!/usr/bin/env python3
"""Korea University 2026-2: show the line breaks of the published remarks (#1392).

The course search publishes remarks as HTML, so the app showed `<br>` as letters and saved it
in the class memo. Each `<br>`, with the line feeds written before it in the source, becomes one
line break in `remarks`, the field the app displays. The untouched source stays in
`sourceEducationalMetadata`.

    python3 tool/timetable/patch_korea_remark_line_breaks.py

Re-running is a no-op.
"""
import re

from held_confirm_common import load, save

ASSETS = ('assets/timetable/korea-seoul-2026-2.json', 'assets/timetable/korea-sejong-2026-2.json')
REASON = '#1392 비고의 줄바꿈 태그 <br>을 줄바꿈으로 표시'


def line_breaks(remarks):
    return re.sub(r'[\r\n]*<br>', '\n', remarks)


def main():
    for path in ASSETS:
        dataset = load(path)
        changed = 0
        for course in dataset['courses']:
            after = line_breaks(course['remarks'])
            if after != course['remarks']:
                course['remarks'] = after
                changed += 1
        save(path, dataset, REASON)
        print(f'{path}: {changed}')


if __name__ == '__main__':
    assert line_breaks('가<br>나\r\n<br>다\n라') == '가\n나\n다\n라'
    main()
