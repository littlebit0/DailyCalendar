# daily-social-server

Daily의 친구 서버(#76, 1단계 #1893). 로그인, 프로필, 친구, 차단을 맡는다. 아직 배포하지 않았고 앱도 쓰지 않는다. 일정 내용은 다루지 않는다.

`duet-mcp`는 사용자의 Drive 토큰을 보관하므로 권한을 나누려고 따로 둔다.

## API

로그인과 상태 확인 말고는 `Authorization: Bearer <세션 토큰>`이 필요하다. 오류는 `{"error": "코드"}`이고 문구는 앱이 고른다.

| 요청 | 하는 일 |
|---|---|
| `GET /v1/health` | 상태 확인 |
| `POST /v1/session` | 로그인. `{provider: "google", accessToken}` 또는 `{provider: "apple", identityToken, nonce}`. `existingOnly: true`면 없는 사용자를 만들지 않고 404를 준다 |
| `DELETE /v1/session` | 이 기기 로그아웃 |
| `GET /v1/me`, `PUT /v1/me` | 내 프로필, 닉네임 저장(`{nickname}`). 처음 저장할 때 친구 코드가 생긴다 |
| `DELETE /v1/me` | 탈퇴. 이 사용자의 서버 자료를 모두 지운다 |
| `POST /v1/me/code` | 친구 코드 새로 만들기 |
| `POST /v1/me/identities` | 두 번째 로그인 수단 연결. 본문은 로그인과 같다 |
| `GET /v1/friends` | `friends`, `incoming`, `outgoing` |
| `DELETE /v1/friends/{uid}` | 친구 삭제 |
| `POST /v1/friend-requests` | 코드로 요청(`{code}`). 상대가 먼저 요청했으면 바로 친구가 된다 |
| `POST /v1/friend-requests/{uid}/accept`, `DELETE /v1/friend-requests/{uid}` | 수락, 거절·취소 |
| `GET /v1/blocks`, `PUT·DELETE /v1/blocks/{uid}` | 차단 목록, 차단, 해제 |

## 지킬 것

- Google 토큰은 `tokeninfo`의 `aud`로 Daily에 발급됐는지 확인한다. `userinfo`는 발급 대상을 알려 주지 않으므로 쓰지 않는다.
- Apple에는 nonce의 SHA-256(16진수)을, 이 서버에는 원래 nonce를 보낸다.
- 이메일은 저장하지 않고 계정을 합치는 근거로도 쓰지 않는다. 로그인 계정과 세션 토큰은 해시만 저장한다.
- 차단된 사람이 받는 답은 없는 코드의 답과 같아야 한다.
- 모든 거래는 먼저 자기 프로필이 있는지 확인한다. 탈퇴와 겹친 요청이 지운 자료를 되살리지 않게 하기 위해서다.
- 로그에 닉네임, 코드, 토큰, 오류 원문을 남기지 않는다.

상한: 친구 200명, 대기 중인 요청은 보낸 것과 받은 것 각각 100건, 차단 500명, 친구 요청 1시간 20번, 코드 새로 만들기 하루 10번, 로그인 시도는 주소마다 1분 30번(인스턴스별).

차단은 계정 기준이다. 차단된 사람이 탈퇴하고 새로 가입하면 다른 사용자이므로, 다시 요청받지 않으려면 친구 코드도 새로 만들어야 한다.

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

## 배포 전에 할 일

- 플랫폼마다 실제 Google 토큰의 `aud`를 확인해 `GOOGLE_CLIENT_IDS`를 정한다.
- 만료된 세션이 지워지도록 `social_sessions`의 `expireAt`에 Firestore TTL 정책을 켠다.
- 개인정보 처리방침에 이 서버가 보관하는 자료를 적는다.
