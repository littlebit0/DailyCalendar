# Claude Duet 연동 원격 MCP 서버 설계 (초안)

작성: 2026-12-18. 2026-12-22 구현·배포했다(`duet-mcp/`). 아래는 설계 당시의 초안이며, 현재 동작과 다르면 `duet-mcp/README.md`가 기준이다.
결과: Google Cloud 프로젝트는 `daily-496913`, 호스팅은 Cloud Run, 언어는 TypeScript. 읽기 3개·쓰기 4개 도구(쓰기는 비반복 일정만).

## 1. 목적

Claude Duet(클라우드에서 도는 비서)가 사용자의 Daily 일정을 읽고 쓴다.
기기가 꺼져 있어도 동작해야 하므로 로컬 MCP 서버는 쓸 수 없다.
Duet는 Anthropic 클라우드에서 접속하므로 인터넷에서 닿는 원격 MCP 서버가 필요하다.

## 2. 공식 문서로 확인한 것과 못 한 것

확인함 ([Get started with custom connectors using remote MCP](https://support.claude.com/en/articles/11175166-get-started-with-custom-connectors-using-remote-mcp)):
- 연결은 Anthropic 클라우드에서 시작된다. VPN·방화벽 뒤 서버는 안 된다.
- 서버는 표준 HTTPS 포트 443에서 닿아야 한다. 다른 포트 URL은 안 된다.
- 인증은 OAuth, 정적 API 키·베어러 토큰(요청 헤더), 인증 없음 중 하나다.
- 인증 설계는 [Authentication for connectors](https://claude.com/docs/connectors/building/authentication)에 있다.

확인 못 함:
- "Claude Duet"라는 이름은 공식 문서 검색에서 나오지 않았다. 2차 블로그에만 있다.
- Duet가 사용자 정의 원격 MCP 커넥터를 붙일 수 있는지는 공식 근거가 없다.
- 일반 Claude 커넥터와 같은 방식이라고 가정하고 설계한다. 가정이 틀리면 연결 층만 바꾼다.

## 3. 데이터 계약 (앱 코드 기준)

근거: `lib/core/sync/google_drive_sync_service.dart`, `docs/SYNC_MERGE_RULES.md`.

- 저장소: 사용자 Google Drive `appDataFolder`, 권한 `https://www.googleapis.com/auth/drive.appdata`.
- 일정 파일: `daily-sync-v2-event-{eventId}.json`.
  - 봉투: `schemaVersion: 2`, `type: event`, `updatedAt`, `sourceDeviceId`, `event{...}`.
  - `event` 주요 필드: `id`, `title`, `memo`, `location`, `startAt`, `endAt`, `allDay`, `category`, `colorValue`, 반복 필드, `createdAt`, `updatedAt`, `deletedAt`, `deviceId`, `completed`.
  - 종일 일정은 `startDate`/`endDate`를 `YYYY-MM-DD`로 쓴다. 시간대 변환 금지.
  - 시각 일정은 UTC ISO 8601.
- 삭제: 파일을 지우지 않는다. `deletedAt`을 채운 tombstone으로 남긴다. 오래된 삭제는 `compacted: true`, `deletion{...}` 형태로 줄어든다.
- 설정: `daily-sync-v2-settings.json`. 시간표: `daily-sync-v2-timetable.json`. MCP 서버는 1차에서 건드리지 않는다.
- 충돌 규칙: `createdAt`, `updatedAt`, `deletedAt` 중 가장 늦은 UTC 시각이 이긴다. 같은 시각이면 삭제가 이긴다.
- 갱신 방식: 기존 파일은 내용과 v2 메타데이터 ETag·체크섬을 읽고 `If-Match`로 쓴다. 412/404면 다시 읽고 병합한다. 같은 이름 파일이 둘 이상일 수 있어, 읽을 때 모두 비교한다.

## 4. 가장 큰 제약: AppData 접근 범위

`appDataFolder`는 그것을 만든 앱(Google Cloud 프로젝트의 OAuth 클라이언트)만 접근한다.
MCP 서버가 Daily와 다른 프로젝트의 OAuth 클라이언트를 쓰면 일정 파일이 보이지 않는다.
따라서:
- MCP 서버는 Daily와 같은 Google Cloud 프로젝트의 웹 OAuth 클라이언트를 쓴다.
- 앱의 `GOOGLE_SIGN_IN_SERVER_CLIENT_ID`가 어느 프로젝트에 속하는지 먼저 확인한다. (미확인)
- 클라이언트 비밀값과 토큰은 저장소에 커밋하지 않는다. 서버 비밀 저장소에만 둔다.

## 5. 구조

```
Duet (Anthropic 클라우드)
  -> HTTPS 443, MCP(Streamable HTTP) + OAuth
원격 MCP 서버 (직접 호스팅)
  -> Google OAuth (drive.appdata, offline 접근)
Google Drive appDataFolder (Daily와 같은 저장소)
```

인증은 두 단계다.
1. Duet -> MCP 서버: MCP OAuth. 서버가 인가 서버 역할을 하고, 로그인 단계에서 Google 동의 화면으로 넘긴다.
2. MCP 서버 -> Drive: 사용자별 Google 리프레시 토큰으로 접근 토큰을 받는다.

리프레시 토큰은 서버 DB에 암호화해 저장한다. 사용자별로 분리하고, 연결 해제 시 폐기한다.

## 6. 도구 (1차 후보)

읽기:
- `list_events(from, to)`: 기간 내 살아 있는 일정. 반복 일정은 기간 안으로 펼친다.
- `get_event(id)`: 한 건.
- `search_events(query, from?, to?)`: 제목·메모·장소 검색.

쓰기 (2차):
- `create_event(...)`: 새 UUID로 새 파일을 만든다. `deviceId`는 `mcp-duet`로 고정해 출처를 구분한다.
- `update_event(id, patch)`: 읽고 -> 병합 -> `If-Match`로 쓴다. `updatedAt`은 서버 현재 UTC.
- `delete_event(id)`: tombstone 기록. 파일 삭제 금지.
- `set_completed(id, completed)`.

모든 쓰기 도구는 변경 전후를 응답에 담고, Duet 쪽 승인 흐름(전송·삭제 전 확인)에 맡긴다.

## 7. 위험과 방어

- 데이터 손실: 쓰기 전 반드시 읽고 병합한다. `If-Match` 실패 시 재시도 횟수를 제한하고, 끝내 실패하면 쓰지 않는다. 잘못된 파일은 덮어쓰지 않는다.
- 반복 일정: 예외 날짜·횟수 필드를 건드리는 수정은 앱의 `RecurrenceRule` 규칙과 같아야 한다. 1차 쓰기는 비반복 일정에 한정하는 안을 권장한다.
- 종일/시각 혼동: 종일은 날짜 문자열, 시각은 UTC. 입력 검증에서 막는다.
- 시계 오차: 서버 시각이 틀리면 최신 판정이 어긋난다. NTP 동기 서버에서만 운영한다.
- 앱 반영 지연: 앱은 시작·복귀·로컬 변경 시에만 동기화한다(유휴 폴링 없음). Duet가 쓴 일정은 앱을 열 때 보인다.
- 호환: 구버전 앱은 compact 삭제 기록을 모른다. 서버는 compact 기록을 읽기만 하고 만들지 않는다.
- 개인정보: 일정 제목·메모를 로그에 남기지 않는다. 토큰 로그 금지. 요청 로그에는 ID와 결과 코드만 남긴다.
- 범위 최소화: 요청 scope는 `drive.appdata` 하나. `calendar.readonly` 등은 요청하지 않는다.
- 자기 보호: 서버 코드 한 곳에서 v2 읽기·쓰기를 맡게 하고, 앱 Dart 코드와 같은 JSON 필드를 계약 테스트로 고정한다.

## 8. 단계

1. 확인(구현 전): Google Cloud 프로젝트·클라이언트 ID 소속, Duet의 사용자 정의 커넥터 지원 여부, 호스팅 위치.
2. 읽기 전용 서버 + 테스트 계정으로 `list_events`·`get_event`·`search_events`.
3. 쓰기: 비반복 일정의 생성·수정·삭제·완료. HTTP 가짜 서버 테스트 + 테스트 계정 실기 확인.
4. 반복 일정 쓰기, 설정·시간표 읽기.
5. 플러그인 패키징: MCP 서버 연결 정보 + 비서용 스킬(아침 브리핑, 충돌 확인, 일정 추가 요청).

## 9. 사용자 결정이 필요한 것

- 호스팅 위치(예: Cloud Run, Fly.io, 직접 운영 서버).
- 구현 언어(TypeScript MCP SDK 또는 Python).
- 쓰기를 1차에 포함할지(요청은 "쓰기도 필요"이므로 포함이 기본, 단 단계 3으로 분리).
