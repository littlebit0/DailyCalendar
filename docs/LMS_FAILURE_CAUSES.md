# LMS 로그인·동기화 실패 사유 코드 (#1254)

서버로 가는 `lms_login`의 `cause`는 `LmsLoginFailure`(`lib/core/lms/lms_web_session.dart`)의
이름이다. `analyticsLmsCauseValues`, `tool/analytics_receiver.py`의 `lmsCause`와 같아야 하며
`test/core/lms/lms_login_failure_test.dart`가 셋의 일치를 검사한다. 이름은 서버 호환을 위해
바꾸지 않고 추가만 한다. 화면 문구(#1255)는 이 이름을 기준으로 붙인다.

각 지점은 `LmsWebSessionException(code, failure: …)`로 사유를 직접 싣는다. 합쳐질 수 있는
코드(`authenticationRequired`·`unsupported`·`disallowedRequest`·`viewUnavailable`·
`viewMismatch`·`viewAmbiguous`·`invalidResponse`)를 `failure` 없이 던지면 테스트가 실패한다.

## 세션·수명주기 (`authenticationRequired`에서 분리)

| 코드 | 지점 |
|---|---|
| `sessionClosed` | 세션이 이미 닫힘(`_checkNotRetired`, `_checkGeneration`, `_activate`) |
| `sessionGenerationChanged` | 세대 번호가 바뀜(로그아웃·무효화·계정 변경) |
| `sessionReplaced` | 다른 세션이 활성 세션이 됨 |
| `sessionNotAuthenticated` | `fetchHtml` 진입 시 인증 안 됨·뷰 없음 |
| `loginSessionMissing` | `finishLogin`에서 인증된 세션 없음 |
| `controllerSessionMissing` | 컨트롤러에 세션 핸들 없음 |
| `restoreRootPrincipalMismatch` | 복원 중 루트 응답이 다른 사용자 |
| `restoredSessionRejected` | 저장 쿠키 복원 후 루트 검증 거부 |
| `noStoredCookies` | 복원할 쿠키 없음 |
| `persistPrincipalMissing` | 저장 시 사용자 ID 없음 |

## 읽기 중 세션 무효 (`fetchHtml`)

`readRedirect`(로그인 리다이렉트), `readUnauthorized`(401), `readOriginChanged`(출처 바뀜),
`readLoginForm`(본문이 로그인 양식), `readPrincipalMismatch`(다른 사용자), `parsedLoginForm`
(파서가 로그인 양식을 만남, 동기화 전용).

## 지원 안 함·요청 거부

`unsupportedSchool`(학교·계정 값 무효), `webviewRuntimeMissing`(Windows WebView 없음),
`requestNotAllowed`(허용 목록 밖 읽기), `automaticLoginPaused`, `loginBlockedByRejectedIdentity`
(이전에 거부된 신원으로 자동 로그인 시도).

## 로그인 뷰·쿠키 저장소 (`viewUnavailable` 계열에서 분리)

`nativeViewMissing`·`nativeMarkerMissing`·`nativeViewAmbiguous`(iOS·macOS 네이티브 저장소 오류),
`nativeStoreError`(그 밖의 네이티브 오류), `bindViewMissing`, `cookieStoreNotBound`,
`verifyViewMissing`, `verifyUrlMissing`.

## 응답 해석 (`invalidResponse`에서 분리)

`bindOriginChanged`, `bindScriptResultInvalid`, `cookieWriteRejected`, `rootOriginChanged`,
`rootUnrecognized`, `rootRejectionUnclear`, `readRejectedRootValid`, `readResultInvalid`,
`readReasonUnknown`, `readStatusInvalid`, `readUrlInvalid`, `quizPasswordPrompt`,
`readPageUnrecognized`, `persistCookiesMissing`.

## 동작 변경 없음

`busyAutomatic`(자동 로그인 중복, 수동 `busy`와 분리). 기존 18개 이름은 그대로이며
`network`·`timedOut`·`certificate`·`serverRejected`·`secureStorage`·`hostUnavailable`·
`scriptUnavailable`은 원인이 하나라 분리하지 않았다. 학교 사유(`credentialsRejected` 등)는
학교 페이지 분류 결과다.

## 전송 위치

| method | stage | 시점 |
|---|---|---|
| `manual` | `prepare`·`authentication`·`session` | 공식 로그인 화면 |
| `automatic` | `credentials`·`authentication`·`session` | 저장 계정 로그인(재시도 포함, 일시 실패만 재시도) |
| `sync` | `syncRestore` | 앱 시작·재개 때 저장 세션 복원 실패, 선택 계정과 불일치 |
| `sync` | `syncDashboard`·`syncCourse`·`syncAssignment`·`syncQuiz`·`syncLearning` | 일정 동기화 중 세션 무효로 `needsLogin` |

수동 로그인 화면의 표시 전용 오류(경로 미지원 안내, 메인 프레임 오류 문구)는 전송하지 않는다.
예외 문구·URL·계정·학교 응답은 어떤 경우에도 보내지 않는다.
