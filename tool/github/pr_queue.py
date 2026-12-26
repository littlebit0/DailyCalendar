#!/usr/bin/env python3
"""열린 PR을 다음에 할 일별로 나눠 보여 준다. 읽기만 하고 아무것도 바꾸지 않는다.

    python3 tool/github/pr_queue.py

`gh`에 로그인되어 있어야 한다. 표준 라이브러리만 쓴다.
"""
import json
import re
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone

REPO = 'repos/littlebit0/DailyCalendar'
PASSED = {'success', 'skipped', 'neutral'}
# 상태가 좋아도 사용자가 따로 결정해야 하는 PR.
USER_DECISION = {
    1675: '실제 Google 계정에서 권한이 사라지는지 먼저 확인',
    1708: '사용자가 보관 명령을 먼저 실행해야 함',
    1720: '앱 안의 음성·AI 입력 제거',
    1838: '묶음 확인용, 단독 병합 금지',
}


def api(path):
    for wait in (1, 3, None):
        run = subprocess.run(['gh', 'api', path], capture_output=True, text=True)
        if run.returncode == 0:
            return json.loads(run.stdout)
        if wait is None:
            raise SystemExit(f'{path}: {run.stderr.strip()}')
        time.sleep(wait)


def pages(path, key=None):
    items, page = [], 1
    while True:
        body = api(f'{path}{"&" if "?" in path else "?"}per_page=100&page={page}')
        rows = body[key] if key else body
        items += rows
        if len(rows) < 100:
            return items
        page += 1


def review(number, sha):
    """현재 커밋에 대한 Codex 검토 상태."""
    state = None
    for comment in pages(f'{REPO}/issues/{number}/comments'):
        if 'codex-review-state' in comment['body']:
            text = comment['body'].replace('&#123;', '{').replace('&#125;', '}')
            if found := re.search(r'"code_review":(\{[^}]*\})', text):
                state = json.loads(found[1])
    if not state or state['commit_sha'] != sha:
        return '현재 커밋 검토 없음'
    if state['status'] != 'completed':
        return f'검토 {state["status"]}'
    # 값이 비어 있으면 통과로 보지 않는다.
    return 'ok' if state['has_unresolved_findings'] is False else '해결 안 된 지적'


def classify(pull):
    number, base = pull['number'], pull['base']['ref']
    line = f'#{number} {pull["title"]}'
    if number in USER_DECISION:
        return '사용자 결정 필요', f'{line} — {USER_DECISION[number]}'
    if base != 'main':
        return '앞 PR을 기다림', f'{line} — base {base}'
    for _ in range(6):
        detail = api(f'{REPO}/pulls/{number}')
        if detail['mergeable'] is not None:
            break
        time.sleep(2)
    if detail['mergeable'] is not True:
        return '충돌', line + ('' if detail['mergeable'] is False else ' — GitHub가 아직 계산하지 못함')
    sha = detail['head']['sha']
    checks = pages(f'{REPO}/commits/{sha}/check-runs', 'check_runs')
    failed = [c['name'] for c in checks if c['status'] == 'completed' and c['conclusion'] not in PASSED]
    waiting = [c['name'] for c in checks if c['status'] != 'completed']
    if failed:
        return 'CI 실패', f'{line} — {", ".join(failed)}'
    if waiting or not checks:
        return 'CI 대기', f'{line} — {len(waiting)}개 남음'
    if detail['draft']:
        return '열 수 있음(CI 통과한 초안)', line
    state = review(number, sha)
    return ('병합 가능', line) if state == 'ok' else ('Codex 검토 확인', f'{line} — {state}')


def main():
    since = (datetime.now(timezone.utc) - timedelta(days=7)).strftime('%Y-%m-%d')
    failures = api(f'{REPO}/actions/runs?branch=main&status=failure&created=%3E{since}&per_page=10')['workflow_runs']
    for run in failures:
        print(f'main 실패 {run["created_at"]} {run["name"]} {run["html_url"]}')
    pulls = sorted(pages(f'{REPO}/pulls?state=open'), key=lambda p: p['number'])
    groups = {}
    with ThreadPoolExecutor(8) as pool:
        for group, line in pool.map(classify, pulls):
            groups.setdefault(group, []).append(line)
    if not failures:
        print('최근 7일 main 실패 없음')
    print(f'열린 PR {len(pulls)}개')
    for group in ('병합 가능', '열 수 있음(CI 통과한 초안)', 'Codex 검토 확인', 'CI 실패', '충돌', 'CI 대기',
                  '사용자 결정 필요', '앞 PR을 기다림'):
        if lines := groups.get(group):
            print(f'\n## {group} {len(lines)}')
            print('\n'.join(lines))


if __name__ == '__main__':
    main()
