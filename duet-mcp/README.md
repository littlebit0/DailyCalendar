# daily-duet-mcp

Daily 일정을 Claude(Duet 포함)에 연결하는 원격 MCP 서버. 설계: `../docs/CLAUDE_DUET_MCP_DESIGN.md`.
도구: `list_events`, `get_event`, `search_events`, `create_event`, `update_event`, `delete_event`, `set_completed`, `list_categories`, `setup_briefing`.

알림: Duet에 "Daily 알림 켜줘"라고 하면 `setup_briefing` 계획대로 예약 작업(08:00 오늘·미완료, 22:00 내일, 시작 1시간 전)을 만든다. 서버가 먼저 메시지를 보내지는 않는다.
반복 일정은 앱과 같은 규칙으로 펼쳐 조회한다(`src/recurrence.ts`, 앱과 같은 예시 JSON으로 시험). `list_events`는 `timeZone`(예: `Asia/Seoul`)이 꼭 필요하고, 빠지면 UTC로 계산하지 않고 필요한 값을 알려 준다. 쓰기는 비반복 일정만 된다. 분류는 앱이 동기화한 설정에서 읽으며, 새 일정을 만들 때는 분류를 지정해야 한다(말하지 않았으면 Claude가 묻는다). 알림은 설정하지 않는다. claude.ai 커스텀 커넥터 연결·동작은 2026-12-22 사용자가 확인했다. Duet에서의 사용은 확인하지 않았다.

## 환경 변수

| 이름 | 설명 |
|---|---|
| `PUBLIC_BASE_URL` | 외부에서 보이는 https 주소(경로 없음). |
| `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` | Daily 앱과 **같은 Google Cloud 프로젝트**(번호 234127810480)의 웹 OAuth 클라이언트. 다른 프로젝트면 AppData가 비어 보인다. |
| `TOKEN_ENC_KEY` | base64 32바이트. `node -e "console.log(require('crypto').randomBytes(32).toString('base64'))"` |
| `ALLOWED_GOOGLE_SUBS` | (권장) 허용할 Google 계정 sub, 쉼표 구분. 비우면 누구나 연결 가능. |
| `ALLOWED_REDIRECT_HOSTS` | 기본 `claude.ai,claude.com`. |

비밀값은 Secret Manager로 주입하고 저장소에 두지 않는다. Google 클라이언트의 승인된 리디렉션 URI에 `${PUBLIC_BASE_URL}/google/callback`을 추가한다.

## 실행·검증

```bash
npm ci && npm test && npm run build
```

CI의 `Claude connector server tests`가 모든 PR에서 타입 검사·테스트·빌드를 실행한다. 배포는 하지 않는다. 앱과 주고받는 파일 형식의 예시는 `test/fixtures/mcp_event_files.json` 하나이고, 앱(Dart)과 이 서버의 테스트가 함께 읽는다.

## Cloud Run 배포

2026-12-22 `daily-496913`의 `daily-duet-mcp`(asia-northeast3)에 배포했다. 실행 계정 `duet-mcp-run`에는 `datastore.user`와 비밀값 2개의 `secretAccessor`, 소스 빌드용 기본 컴퓨트 계정에는 `run.builder`가 필요하다. Cloud Run은 `z`로 끝나는 일부 경로를 예약하므로 `/healthz`는 밖에서 닿지 않는다.

처음 배포할 때:

```bash
gcloud run deploy daily-duet-mcp --source . --region asia-northeast3 --allow-unauthenticated \
  --set-env-vars PUBLIC_BASE_URL=...,GOOGLE_CLIENT_ID=...,ALLOWED_GOOGLE_SUBS=... \
  --set-secrets GOOGLE_CLIENT_SECRET=...,TOKEN_ENC_KEY=...
```

다시 배포할 때는 환경 변수 옵션을 넣지 않는다. 이미 넣어 둔 값이 그대로 남는다.

```bash
gcloud run deploy daily-duet-mcp --source . --region asia-northeast3
```

`--set-env-vars`는 기존 값을 모두 지우고 새로 넣으므로 다시 쓰지 않는다. 값 하나만 바꿀 때는 `gcloud run services update daily-duet-mcp --region asia-northeast3 --update-env-vars 이름=값`을 쓴다. 여러 계정처럼 값 안에 쉼표가 있으면 `^@^이름=값1,값2`처럼 구분자를 바꿔 적는다.

`--allow-unauthenticated`는 Cloud Run 앞단 인증이 아니라 이 서버의 MCP OAuth가 인증을 맡기 때문이다. Firestore(기본 데이터베이스)가 필요하다.

## 일정 정리 알림 서버

`src/digest-server.ts`는 앱이 계산해 보낸 일정 목록을 Gemini로 알림 문장으로 바꿔 돌려주는 별도 서버다. Drive를 읽지 않고 일정을 저장하지 않는다. 요청 형식은 `src/digest.ts`의 `digestRequest`가 기준이다.

`POST /v1/digest`, `Authorization: Bearer <Google access token>`. 성공하면 `{"text":"..."}`, 실패하면 `{"error":"코드"}`를 준다.

| 상태 | 코드 |
|---|---|
| 400 | `invalid_request` |
| 401 | `missing_token`, `invalid_token`, `openid_required`(토큰에 `openid` 범위가 없어 계정을 알 수 없음) |
| 403 | `not_allowed` |
| 429 | `daily_limit` |
| 502 | `auth_unavailable`, `generation_failed`, `internal` |

| 환경 변수 | 설명 |
|---|---|
| `GEMINI_API_KEY` | 필수. Secret Manager로 주입한다. 무료 등급 키에는 실제 일정을 보내지 않는다. |
| `ALLOWED_GOOGLE_SUBS` | 필수. 허용할 Google 계정 sub, 쉼표 구분. 비우면 서버가 켜지지 않는다. |
| `GEMINI_MODEL` | 기본 `gemini-3.5-flash-lite`. |
| `DIGEST_DAILY_LIMIT` | 계정별 하루 호출 상한. 기본 30. UTC 자정(한국 오전 9시)에 풀린다. |

토큰의 `aud`는 프로젝트 `234127810480`의 클라이언트여야 한다. 상한은 메모리에 세므로 인스턴스를 하나로 묶고, 인스턴스가 다시 뜨면 0부터 센다.

처음 배포할 때(아직 배포하지 않았다):

```bash
gcloud run deploy daily-digest --source . --region asia-northeast3 --allow-unauthenticated --max-instances 1 \
  --command node --args dist/digest-server.js \
  --set-env-vars ALLOWED_GOOGLE_SUBS=... --set-secrets GEMINI_API_KEY=...
```
