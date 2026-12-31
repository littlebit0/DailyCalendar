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
| `REQUIRE_ENTITLEMENT` | `true`면 유료 권한이 있는 계정만 일정 도구를 쓴다. 기본 `false`(지금과 같음). |
| `BILLING_ADMIN_SUBS` | 구독 현황 도구 `billing_summary`를 볼 개발자 계정 sub, 쉼표 구분. 비우면 아무에게도 보이지 않는다. |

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

`src/digest-server.ts`는 앱이 계산해 보낸 일정 목록을 Gemini로 알림 문장으로 바꿔 돌려주는 별도 서버다. 구독 중이거나 무료 체험 중인 계정만 쓴다. 이 확인은 끌 수 없고, 아래 구독 확인 서버가 Firestore에 저장한 상태를 `hasPaidPlan`으로 읽는다. 기존 사용자 혜택(`founding`)만 있는 계정은 거절한다. Drive를 읽지 않고 일정을 저장하지 않는다. 요청 형식은 `src/digest.ts`의 `digestRequest`가 기준이다.

`POST /v1/digest`, `Authorization: Bearer <Google access token>`. 성공하면 `{"text":"..."}`, 실패하면 `{"error":"코드"}`를 준다.

| 상태 | 코드 |
|---|---|
| 400 | `invalid_request` |
| 401 | `missing_token`, `invalid_token`, `openid_required`(토큰에 `openid` 범위가 없어 계정을 알 수 없음) |
| 403 | `subscription_required`(구독이나 무료 체험 중이 아님) |
| 429 | `daily_limit` |
| 502 | `auth_unavailable`, `generation_failed`, `internal`(구독 상태나 호출 수를 읽고 쓰지 못함 등) |

| 환경 변수 | 설명 |
|---|---|
| `GEMINI_API_KEY` | 필수. Secret Manager로 주입한다. 무료 등급 키에는 실제 일정을 보내지 않는다. |
| `GEMINI_MODEL` | 기본 `gemini-3.5-flash-lite`. |
| `DIGEST_DAILY_LIMIT` | 계정별 하루 호출 상한. 기본 30. UTC 자정(한국 오전 9시)에 풀린다. |

토큰의 `aud`는 프로젝트 `234127810480`의 클라이언트여야 한다. 접근 토큰의 `aud`를 알려 주는 Google 주소는 `tokeninfo`뿐인데, Google은 [운영에서 요청이 제한되거나 가끔 실패할 수 있다](https://developers.google.com/identity/sign-in/web/backend-auth)고 안내한다. 그래서 실패하면 한 번 더 묻고, 확인한 토큰은 인스턴스마다 5분 동안 해시로 기억한다. 취소한 토큰도 그동안은 통과할 수 있다.

하루 상한은 Firestore `duet_usage`에 센다. 계정 번호와 날짜의 해시, 그날 호출 수, 만료 시각만 저장한다. Gemini가 실패한 호출도 센다.

### 배포

아직 배포하지 않았다. 프로젝트는 `daily-496913`, Firestore는 커넥터와 같은 기본 데이터베이스를 쓴다. 처음 한 번만 하는 준비:

```bash
# 전용 서비스 계정
gcloud iam service-accounts create daily-digest-run --project daily-496913
# Firestore 읽기·쓰기
gcloud projects add-iam-policy-binding daily-496913 --condition=None \
  --member serviceAccount:daily-digest-run@daily-496913.iam.gserviceaccount.com --role roles/datastore.user
# Gemini 키. 유료 등급 키를 붙여 넣고 Ctrl+D 두 번(줄바꿈을 넣지 않는다)
gcloud secrets create daily-gemini-api-key --project daily-496913 --data-file=-
# 이 비밀값 하나만 읽기
gcloud secrets add-iam-policy-binding daily-gemini-api-key --project daily-496913 \
  --member serviceAccount:daily-digest-run@daily-496913.iam.gserviceaccount.com --role roles/secretmanager.secretAccessor
# 지난 기록 자동 삭제(만료 뒤 보통 24시간 안)
gcloud firestore fields ttls update expireAt --collection-group=duet_usage --enable-ttl --project daily-496913
```

`duet-mcp/`에서 배포한다. 다시 배포할 때도 같은 명령을 쓴다.

```bash
gcloud run deploy daily-digest --source . --project daily-496913 --region asia-northeast3 --allow-unauthenticated \
  --service-account daily-digest-run@daily-496913.iam.gserviceaccount.com \
  --command node --args dist/digest-server.js \
  --concurrency 80 --max 3 \
  --set-secrets GEMINI_API_KEY=daily-gemini-api-key:latest
```

- `--concurrency 80`: Cloud Run 기본값. 요청은 거의 Google 응답을 기다리는 시간이고 본문은 최대 256KB라, 80개가 겹쳐도 20MB 정도로 기본 메모리 512MiB에 들어간다.
- `--max 3`: [Google이 처음 값으로 권하는 수](https://docs.cloud.google.com/run/docs/configuring/max-instances). 동시에 240개를 처리하므로 한 건이 20초씩 걸려도 시간당 약 43,000건이다. 그 전에 프로젝트 단위인 Gemini 요청 한도에 먼저 닿을 수 있으니, 늘리기 전에 [AI Studio](https://aistudio.google.com/rate-limit)에서 한도를 확인한다. 넘친 요청은 실패하고, 앱은 고정 문구로 알린 뒤 나중에 다시 요청한다.
- 구독 확인 서버와 같은 프로젝트의 Firestore를 봐야 한다. 구독 확인 서버를 먼저 배포하지 않으면 모든 계정이 403을 받는다.
- 앱보다 서버를 먼저 배포하고, 나온 주소를 앱 빌드 값 `DAILY_DIGEST_ENDPOINT`에 넣는다.

## 구독 확인 서버

`src/billing-server.ts`는 스토어 구매를 확인해 Google 계정에 연결하고, 지금 쓸 수 있는 유료 기능을 알려 주는 별도 서버다. 상품과 학기 규칙은 `src/entitlement.ts`에 있다. 인증은 일정 정리 서버와 같고(`openid`와 `drive.appdata` 범위가 든 Google 토큰), 허용 계정 목록은 없다.

| 요청 | 하는 일 |
|---|---|
| `GET /v1/entitlement` | 지금 권한. `features`에 있는 것만 쓸 수 있다. |
| `POST /v1/purchases` | 구매를 스토어에 확인하고 연결한 뒤 새 권한을 준다. 같은 구매를 여러 번 보내도 된다. |
| `DELETE /v1/entitlement` | 그 계정의 연결 정보를 지운다. `{"deleted":true,"storeCancellationRequired":true}`면 스토어에서 구독을 따로 해지해야 한다. |
| `POST /v1/webhooks/apple`, `POST /v1/webhooks/google` | 스토어 알림. 내용을 믿지 않고 스토어에서 지금 상태를 다시 읽는다. Play 스토어에서 재구독해 새 토큰이 오면 이전 구독의 계정에 연결한다. |

| 상태 | 코드 |
|---|---|
| 400 | `invalid_request`, `invalid_purchase`, `purchase_pending`(결제 대기), `sandbox_not_allowed` |
| 401 | `missing_token`, `invalid_token`, `openid_required`, `invalid_signature`(알림) |
| 409 | `purchase_already_linked`(다른 Daily 계정의 구매) |
| 502 | `auth_unavailable`, `store_unavailable`, `drive_unavailable`, `internal`. 잠시 뒤 다시 시도한다. |

`drive_unavailable`은 유료 권한이 없고 기존 사용자인지도 확인하지 못했다는 뜻이다. 앱은 마지막으로 받은 권한을 그대로 써야 한다.

기존 사용자(`founding`)는 Drive 앱 폴더의 파일 중 2027-01-01 00:00(한국 시간) 전에 만든 것이 있는 계정이다. 생성 시각만 읽고 결과만 저장한다.

Firestore에는 계정 sub와 Google 구매 토큰을 해시로만 저장한다. 결제 건수를 세는 기록(`duet_charges`)에는 계정 정보가 없고, `exp`가 지나면 읽지 않는다.

### 환경 변수

| 이름 | 설명 |
|---|---|
| `APPLE_APP_ID` | App Store Connect의 앱 정보에 있는 숫자 Apple ID. |
| `APPLE_IAP_ISSUER_ID`, `APPLE_IAP_KEY_ID` | 앱 내 구입 키의 Issuer ID와 Key ID. |
| `APPLE_IAP_PRIVATE_KEY` | 받은 `.p8` 파일의 내용 전체. Secret Manager로 주입한다. |
| `GOOGLE_PUBSUB_AUDIENCE` | Pub/Sub 푸시 구독에 적은 대상(audience). |
| `GOOGLE_PUBSUB_SERVICE_ACCOUNT` | Pub/Sub 푸시 구독이 쓰는 서비스 계정 이메일. |
| `BILLING_ALLOW_SANDBOX` | `true`면 시험 결제도 받는다. 기본 `false`. App Store 심사와 TestFlight, Play 라이선스 테스터의 구매는 모두 시험 결제라 그동안은 켜야 한다. 켜져 있으면 시험 결제로도 유료 기능이 열린다. |

### 웹 카드 결제

`https://서버주소/subscribe`에서 Google로 로그인하고 [페이앱](https://docs.payapp.kr/dev_center01.html)으로 이용권을 산다. 코드는 `src/web-billing.ts`, 페이지는 `web/`에 있다. `PAYAPP_USER_ID`가 없으면 이 경로들은 없다.

- 월간은 매달 자동 결제한다. 페이앱에 연 단위 주기가 없어 연간과 학기권은 한 번만 결제한다. 웹에는 무료 체험이 없다.
- 이용권은 페이앱의 결제 통보(`POST /v1/webhooks/payapp`)를 확인한 뒤에만 열린다. 판매자 아이디, 연동 KEY·VALUE, 해시, 주문, 금액을 모두 맞춰 본다.
- 환불은 페이앱 판매자 관리 사이트에서 전액 취소한다. 이용권이 끝나고 다음 자동 결제도 해지된다. 부분 취소는 이용권을 바꾸지 않는다.
- 휴대전화 번호는 페이앱에 전달만 하고 저장하지 않는다. 카드 정보는 이 서버를 지나지 않는다.

| 이름 | 설명 |
|---|---|
| `PAYAPP_USER_ID` | 페이앱 판매자 아이디. |
| `PAYAPP_LINK_KEY`, `PAYAPP_LINK_VAL`, `PAYAPP_REQUEST_KEY` | 판매자 관리 사이트의 설정 → 연동 정보에 있는 값. Secret Manager로 주입한다. |
| `WEB_BASE_URL` | 이 서버의 주소. 페이앱이 통보를 보낼 곳이다. |
| `WEB_GOOGLE_CLIENT_ID` | 프로젝트 `234127810480`의 웹 클라이언트. 승인된 JavaScript 원본에 `WEB_BASE_URL`을 넣는다. |
| `WEB_SUPPORT_EMAIL` | 페이지에 보일 환불·결제 문의 주소. |
| `WEB_PRICES` | 상품 ID별 금액(원)의 JSON. 여기 있는 상품만 판다. 예: `{"daily_premium_monthly":1000}` |

### 사용자가 직접 할 설정

아직 아무것도 하지 않았다. 아래 순서대로 한다.

**1. 서버 올리기 준비 (Google Cloud, 프로젝트 `daily-496913`)**

1. `Google Play Android Developer API`를 켠다.
2. 서비스 계정 두 개를 만든다. `daily-billing-run`은 서버용으로 `datastore.user`를 주고, `daily-billing-push`는 알림용으로 권한 없이 둔다.

**2. App Store Connect**

1. 비즈니스에서 유료 앱 계약에 동의하고 세금·은행 정보를 넣는다. 끝나야 상품이 보인다.
2. 구독 그룹 하나를 만들고 그 안에 `daily_premium_monthly`(1개월, 2,900원)와 `daily_premium_yearly`(1년, 19,000원)를 넣는다. 같은 그룹이어야 체험이 한 번만 된다.
3. 두 구독에 신규 가입자용 무료 체험 1개월을 추가한다. 가족 공유는 켜지 않는다.
4. 구독의 결제 유예 기간을 켠다.
5. 앱 내 구입에서 `daily_semester_4`(9,900원), `daily_semester_3`(7,400원), `daily_semester_2`(4,900원), `daily_semester_1`(2,400원)을 **비갱신 구독**으로 만든다. 비소모품으로 만들면 다음 학기에 다시 살 수 없다.
6. 사용자 및 액세스 → 통합 → 앱 내 구입에서 키를 만들고 `.p8` 파일을 받는다. 한 번만 받을 수 있다. 내용은 Secret Manager에 넣는다.

**3. Play Console**

1. 판매자 계정(결제 프로필)을 만든다.
2. 구독 `daily_premium_monthly`와 `daily_premium_yearly`를 만들고 각각 자동 갱신 기본 요금제를 하나씩 넣는다. 신규 고객용 무료 체험 1개월 혜택을 추가한다. 혜택의 대상은 "이 앱의 구독을 이용한 적이 없는 사용자"로 한다.
3. 일회성 제품으로 `daily_semester_4`~`daily_semester_1`을 만든다. 여러 개 구매는 켜지 않는다.
4. 사용자 및 권한에서 `daily-billing-run`의 이메일을 초대하고 이 앱의 "재무 데이터 보기"와 "주문 및 구독 관리"를 허용한다. 적용에 하루쯤 걸릴 수 있다.

**4. 배포**

```bash
gcloud run deploy daily-billing --source . --region asia-northeast3 --allow-unauthenticated \
  --command node --args dist/billing-server.js --service-account daily-billing-run@daily-496913.iam.gserviceaccount.com \
  --set-env-vars APPLE_APP_ID=...,APPLE_IAP_KEY_ID=...,APPLE_IAP_ISSUER_ID=...,GOOGLE_PUBSUB_AUDIENCE=daily-billing,GOOGLE_PUBSUB_SERVICE_ACCOUNT=daily-billing-push@daily-496913.iam.gserviceaccount.com \
  --set-secrets APPLE_IAP_PRIVATE_KEY=...
```

`--allow-unauthenticated`는 이 서버가 Google 토큰, Apple 서명, Pub/Sub 토큰을 직접 확인하기 때문이다.

**5. 알림 연결 (서버 주소가 나온 뒤)**

1. App Store Connect의 앱 정보 → App Store 서버 알림에서 프로덕션과 샌드박스 주소에 모두 `https://서버주소/v1/webhooks/apple`을 넣고 버전 2를 고른다.
2. Google Cloud Pub/Sub에서 주제를 만들고 `google-play-developer-notifications@system.gserviceaccount.com`에 게시자 역할을 준다.
3. 그 주제에 푸시 구독을 만든다. 주소는 `https://서버주소/v1/webhooks/google`, 인증은 켜고 서비스 계정은 `daily-billing-push`, 대상은 `daily-billing`으로 한다. 배포할 때 넣은 두 값과 같아야 한다.
4. Play Console의 수익 창출 설정에서 실시간 개발자 알림에 주제 이름을 넣고 **구독, 무효화된 구매, 모든 일회성 제품**을 고른다. 이걸 고르지 않으면 학기권 환불이 반영되지 않는다. 테스트 알림을 보내 본다.

**6. 확인하고 잠그기**

1. `BILLING_ALLOW_SANDBOX=true`로 두고 시험 계정으로 구매·해지·환불을 해 본다. 심사가 끝나면 `false`로 바꾼다.
2. 앱에 구독 화면이 배포된 뒤에 `daily-duet-mcp`의 `REQUIRE_ENTITLEMENT`를 `true`로 바꾼다. 먼저 켜면 지금 쓰는 사람이 막힌다. `daily-digest`는 항상 구독을 확인하므로 따로 켤 것이 없다.
3. 다른 사람도 Duet을 쓰게 하려면 `daily-duet-mcp`의 `ALLOWED_GOOGLE_SUBS`도 비워야 한다. `REQUIRE_ENTITLEMENT`를 켠 뒤에 비운다.
4. `daily-duet-mcp`의 `BILLING_ADMIN_SUBS`에 본인 sub를 넣고, Claude에게 "매일 billing_summary로 구독 현황을 확인해 새 체험이나 결제가 있으면 알려 줘"라고 예약한다.
