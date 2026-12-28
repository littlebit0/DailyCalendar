# daily-social-server

Daily의 친구 서버(#76). 로그인, 프로필, 친구(#1893)와 친구에게 공유하는 일정의 보관(#1906)과 전달(#1924)을 맡는다. 2026-12-28 `daily-496913`의 Cloud Run `daily-social`(asia-northeast3)에 배포했다. 주소는 `https://daily-social-234127810480.asia-northeast3.run.app`이다.

`duet-mcp`는 사용자의 Drive 토큰을 보관하므로 권한을 나누려고 따로 둔다.

## API

로그인과 상태 확인 말고는 `Authorization: Bearer <세션 토큰>`이 필요하다. 오류는 `{"error": "코드"}`이고 문구는 앱이 고른다.

| 요청 | 하는 일 |
|---|---|
| `GET /v1/health` | 상태 확인 |
| `POST /v1/session` | 로그인. `{provider: "google", accessToken}` 또는 `{provider: "apple", identityToken, nonce}`. `existingOnly: true`면 없는 사용자를 만들지 않고 404를 준다 |
| `DELETE /v1/session` | 이 기기 로그아웃 |
| `GET /v1/me`, `PUT /v1/me` | 내 프로필, 친구에게 보일 이름 저장(`{nickname}`). 앱이 로그인 계정의 이름을 보낸다. 처음 저장할 때 친구 코드가 생긴다 |
| `DELETE /v1/me` | 탈퇴. 이 사용자의 서버 자료를 모두 지운다 |
| `POST /v1/me/code` | 친구 코드 새로 만들기 |
| `POST /v1/me/identities` | 두 번째 로그인 수단 연결. 본문은 로그인과 같다 |
| `GET /v1/friends` | `friends`, `incoming`, `outgoing` |
| `DELETE /v1/friends/{uid}` | 친구 삭제 |
| `POST /v1/friend-requests` | 코드로 요청(`{code}`). 상대가 먼저 요청했으면 바로 친구가 된다 |
| `POST /v1/friend-requests/{uid}/accept`, `DELETE /v1/friend-requests/{uid}` | 수락, 거절·취소 |
| `POST /v1/invites` | 초대 만들기. `{token, expiresAtMs}` |
| `POST /v1/invites/accept` | 초대를 쓰면(`{token}`) 수락 없이 바로 친구가 된다 |
| `GET /invite` | 초대 링크의 화면. 로그인이 필요 없다. 앱을 열고, 앱이 없으면 설치를 안내한다 |
| `GET /.well-known/apple-app-site-association`, `GET /.well-known/assetlinks.json` | 초대 링크를 브라우저 없이 여는 앱. iOS와 Android가 직접 읽는다 |
| `GET /v1/grants` | 내가 친구마다 정한 공유 설정 |
| `PUT /v1/grants/{uid}` | 공유 설정 저장(`{base, salt, settings}`). `base`는 앱이 본 `version`이고, 그 사이 바뀌었으면 409 `grant_changed` |
| `GET /v1/grants/{uid}/items` | 올라간 일정의 ID, 변경 시각(마이크로초), 내용 해시와 삭제·공유 해제 기록 |
| `POST /v1/grants/{uid}/items` | 바뀐 일정 올리기와 내리기(`{version, put, remove}`). 설정의 `version`이 다르면 409 `grant_changed` |
| `GET /v1/shared` | 나에게 공유하는 친구들(`{uid, nickname, tag}`). `tag`가 그대로면 일정도 그대로다 |
| `GET /v1/shared/{uid}` | 그 친구가 나에게 공유한 일정. 친구가 아니면 404 `not_friends` |

## 공유하는 일정

- 무엇을 보여 줄지는 앱이 계산해 친구마다 따로 올린다. 가린 항목은 서버에 오지 않고, 와도 400 `not_shared`로 거절한다.
- 분류와 일정의 ID는 공유마다 다른 `salt`로 만든 HMAC이다. 서버는 어떤 일정이 어느 분류인지 모르므로, 분류를 빼면 올라간 일정을 모두 지우고 앱이 다시 올린다.
- 공유 범위를 줄이면 설정을 저장하는 거래에서 해당 일정을 바로 지운다. 친구 삭제와 탈퇴도 양쪽의 공유를 같은 거래에서 지운다.
- 삭제와 공유 해제 기록은 기록한 때부터 60일 보관해, 오래 꺼져 있던 기기가 예전 일정을 되살리지 못하게 한다. 올라온 적 없는 일정도 앱이 최근 59일 안의 변경이면 알려 준다.
- 받는 친구에게는 보이기로 한 내용만 준다. 공유 설정, 숨긴 일정이 있다는 사실, 변경 시각은 주지 않는다.

## 초대

- 링크는 `https://<서버>/invite#<token>`이다. `#` 뒤는 서버로 오지 않으므로 접속 기록에 초대 값이 남지 않는다. 화면은 `dailycalendar://invite/<token>`으로 앱을 연다.
- 7일 동안 여러 사람이 쓸 수 있다. 친구 코드를 새로 만들거나 탈퇴하면 바로 쓸 수 없다. 서버에는 해시만 둔다.
- 친구가 되어도 공유 설정을 하기 전에는 일정이 보이지 않는다.

## 지킬 것

- Google 토큰은 `tokeninfo`의 `aud`로 Daily에 발급됐는지 확인한다. `userinfo`는 발급 대상을 알려 주지 않으므로 쓰지 않는다.
- Apple에는 nonce의 SHA-256(16진수)을, 이 서버에는 원래 nonce를 보낸다.
- 이메일은 저장하지 않고 계정을 합치는 근거로도 쓰지 않는다. 로그인 계정과 세션 토큰은 해시만 저장한다.
- 모든 거래는 먼저 자기 프로필이 있는지 확인한다. 탈퇴와 겹친 요청이 지운 자료를 되살리지 않게 하기 위해서다.
- 로그에 이름, 코드, 초대, 토큰, 일정 내용, 오류 원문을 남기지 않는다.

상한: 친구 200명, 대기 중인 요청은 보낸 것과 받은 것 각각 100건, 친구 요청과 초대 수락을 합쳐 1시간 20번, 초대 만들기 1시간 30번, 코드 새로 만들기 하루 10번, 로그인 시도는 주소마다 1분 30번(인스턴스별). 공유는 친구 한 명마다 900,000바이트이고 넘으면 409 `share_full`이다.

## 환경 변수

| 이름 | 설명 |
|---|---|
| `GOOGLE_CLIENT_IDS` | 허용할 Daily의 Google 클라이언트 ID, 쉼표 구분. 비우면 서버가 뜨지 않는다 |
| `APPLE_CLIENT_IDS` | 허용할 앱 번들 ID, 쉼표 구분. 비우면 서버가 뜨지 않는다 |
| `PORT` | 기본 8080 |

비밀값은 없다. 저장소는 Firestore 기본 데이터베이스의 `social_*` 컬렉션이다.

## 실행·검증

```bash
npm ci && npm run typecheck && npm test && npm run build
```

`npm test`는 메모리 저장소를 쓴다. Java 25가 있으면 같은 테스트를 Firestore 에뮬레이터에서도 돌릴 수 있고, CI는 두 가지를 모두 돌린다.

```bash
npx firebase-tools@16.0.1 emulators:exec --only firestore --project demo-daily "npm test"
```

## 배포

병합만으로는 서버에 반영되지 않는다. `social-server/`에서 실행한다.

```bash
gcloud run deploy daily-social --source . --project daily-496913 --region asia-northeast3
```

- 환경 변수, 실행 계정, 인스턴스 상한(10)은 이미 넣어 둔 값이 남는다. `--set-env-vars`는 기존 값을 모두 지우므로 쓰지 않는다. 로그인 앱을 늘릴 때는 `gcloud run services update`의 `--update-env-vars "^@^GOOGLE_CLIENT_IDS=..."`에 전체 목록을 적는다.
- `GOOGLE_CLIENT_IDS`에는 Google 콘솔에 있는 Daily 앱의 클라이언트를 모두 넣었다(Play 서명 포함). Claude 커넥터의 `Daily MCP`는 넣지 않는다.
- 실행 계정 `daily-social-run`에는 `datastore.user`만 있다.
- `social_sessions`와 `social_invites`의 `expireAt`에 Firestore TTL 정책을 켰다.
- 앱 서명이나 서버 주소를 바꾸면 `src/app-links.ts`, `ios/Runner/Runner.entitlements`, `android/app/src/main/AndroidManifest.xml`을 같이 고친다. Apple은 이 파일을 자기 서버에 저장해 두므로 바뀐 내용이 늦게 반영될 수 있다.

남은 일: 스토어의 개인정보 항목을 고친다. 항목은 `docs/PRIVACY_AND_SECURITY.md`에 있다.
