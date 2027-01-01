# Daily Agent Memory — current handoff

## #1944 친구 서버 배포와 초대 링크 — 2026-12-28

- 친구 서버를 `https://daily-social-234127810480.asia-northeast3.run.app`에 배포했다. 설정과 다시 배포하는 방법은 `social-server/README.md`에 있다. 병합만으로는 서버가 바뀌지 않는다.
- 초대 링크는 브라우저를 거치지 않고 앱을 연다(iOS Associated Domains, Android App Links). Mac은 초대 화면을 거쳐 `dailycalendar://`로 연다.
- 앱 배포 빌드에 `--dart-define=DAILY_FRIENDS_ENDPOINT=<서버 주소>`를 넣어야 친구 기능이 나온다.
- iOS 시뮬레이터에서 실제 Google 로그인, 초대 만들기, 링크로 앱 열기를 확인했다.
- 남은 것: App Store 서명에 Associated Domains 권한이 들어가는지 확인, 계정 두 개로 실제 서버에서 친구 맺기, Android 화면, 카카오 앱 키, 스토어 개인정보 항목.

## #1933 친구 공유 6단계: 친구 탭 — 2026-12-28

- `CalendarLineBarItem.friends`는 휴대폰 막대에서 캘린더와 AI 사이, 옆 메뉴에서 잊모기와 AI 사이에 있다. 휴대폰 막대, 옆 메뉴, 좁은 데스크톱 창의 메뉴에 나오고 설정의 친구 항목은 없앴다. `DAILY_FRIENDS_ENDPOINT`가 없는 빌드에는 나오지 않는다.
- 초대 링크는 위에 열린 화면을 닫고 친구 탭을 새로 만들어(`_friendsKey`) 이어 간다. 공유 화면에서 여는 `FriendsPage`는 그대로 별도 화면이다.

## #1932 휴대폰 아래 탭과 캘린더 버튼의 보기 메뉴 — 2026-12-28

- 휴대폰 아래 막대(`CalendarLineBar`)의 순서는 시간표, 잊모기, 캘린더, AI(`DAILY_DIGEST_ENDPOINT`가 있는 빌드만)이고 enum 순서와 같다. 넓은 화면의 옆 메뉴 순서는 바꾸지 않았고 `calendar_side_bar.dart`의 `_wideOrder`가 따로 정한다. 탭을 늘릴 때는 두 곳에 모두 넣는다.
- 월·주·일·빠른 보기는 캘린더 버튼의 메뉴에서 고른다. 버튼에는 지금 보기의 이름과 위 화살표가 나온다. 다른 탭에서 누르면 떠나기 전 보기로 돌아가고, 캘린더에서 누르거나 어디서든 길게 누르면 메뉴가 열린다.
- 막대는 화면 위에 떠 있다. 화면은 막대 높이를 아래 `MediaQuery.padding`으로 받으므로 새 탭의 목록은 이 값을 끝 여백으로 써야 한다. 한 화면형 월간의 마지막 주, 시간표 끝, 끌어서 다음 날로 넘기는 안내는 막대에 가리지 않는다.
- 아래로 스크롤하거나 옆으로 넘기는 동안 막대는 높이만 줄고(62에서 48) 이름이 사라진다. 되돌려 스크롤하거나 버튼을 누르면 돌아온다.
- 공통 Dart라 네이티브 변경은 없다. 데스크톱과 넓은 화면은 그대로다.

## 설정의 개인정보 처리방침 메뉴 — 2026-12-31

- 설정 > 개인정보 및 잠금의 `privacy-policy-link`가 App Store에 등록된 방침 페이지를 기본 브라우저로 연다. 주소는 `settings_page.dart`의 `_openPrivacyPolicy` 한 곳에 있다. 스토어의 주소를 바꾸면 함께 바꾼다. 네 플랫폼 공통 Dart이고 네이티브 변경은 없다.
- 페이지는 2026-12-31에 새로 게시했다(시행일 2027-01-01). Gemini 항목은 아직 없다. AI 기능을 공개하기 전에 넣는다.

## #1918 켜지자마자 종료되던 Mac 위젯 — 2026-12-28

- macOS 프로젝트는 `Pods-Runner` 설정을 모든 타깃에 적용한다. 그래서 위젯이 쓰지도 않는 `OrderedSet`·`flutter_inappwebview_macos`에 링크됐고, 위젯에서는 찾을 수 없어 실행 전에 종료됐다. `apple_widgets/DailyMacWidgets.xcconfig`의 `OTHER_LDFLAGS =`가 이 상속을 끊으므로 지우지 않는다.
- Platform Builds의 iOS·macOS 빌드가 `tool/check_app_extension_libraries.py`로 확장의 `@rpath` 라이브러리를 앱 안에서 찾을 수 있는지 검사한다. 로컬 배포 빌드에도 앱 경로를 넘겨 쓸 수 있다.
- iOS는 `Pods-Runner`를 Runner 타깃에만 적용해 해당하지 않는다.

## #1905 Siri로 바꾼 일정이 달력에 그대로 남는 문제 — 2026-12-28

- Siri·단축어는 앱과 다른 연결로 DB 파일을 직접 쓴다. 그 뒤 화면을 새로 읽을 때는 `ref.invalidate(eventsInRangeProvider)`가 아니라 `reloadEventsWrittenOutsideProvider`를 쓴다. drift는 구독이 끝난 조회의 마지막 결과를 잠깐 들고 있어서, 바로 다시 구독하면 파일을 읽지 않고 옛 결과를 준다.
- 위젯 완료는 앱의 저장 경로를 거치므로 해당하지 않는다. Android·Windows는 앱 밖에서 DB를 쓰는 코드가 없다.

## #1848 두 버전에서 각각 완료한 같은 회차 합치기 — 2026-12-28

- 동기화로 떼어 낸 일정을 받으면 `_deleteDoubleCompletions`(`google_drive_sync_service.dart`)가 같은 원본·같은 시각·같은 내용의 완료 일정 한 쌍에서 4.3.1 이하의 ID(`legacyCompletionId`) 쪽만 지운다. 어느 기기든 같은 쪽을 지운다.
- 삭제 기록의 시각은 지운 일정의 마지막 변경 시각과 같다. 그 판은 이기지만 다른 기기가 나중에 고친 내용은 이기지 못해 그대로 남는다. Drive 형식은 그대로다.
- 한 주씩 옮긴 반복 일정이 같은 날짜·시각에 새 회차를 가져와 옛 버전과 새 버전에서 하나씩 완료했고 내용까지 같으면, 진짜 기록 둘도 하나로 합쳐진다. 사용자가 승인한 위험이다(2026-12-28).
- v4.3.1 태그의 실제 코드와 가짜 Drive 파일을 주고받아 한 순서(4.3.1이 먼저)를 확인했다. 실제 기기 두 대로는 확인하지 않았다.

## #1896 누른 버튼 쪽에서 들어오는 화면 전환 — 2026-12-28

- 방향은 `calendarPageSide`(`calendar_side_bar.dart`) 한 곳에서 실제 버튼 순서로 정한다. 버튼을 옮기거나 늘리면 `CalendarLineBarItem`과 옆 메뉴 순서만 바꾼다.
- 디자인별로 제자리에 남는 부분은 `PagePart`(`page_motion.dart`)로 표시한다. 두 화면에 같은 부분이 있으면 `PagePiece`로 감싼 조각만 움직이고, 없으면 화면 전체가 움직인다.
- 공통 Dart라 네이티브 변경은 없다. 미확인: Android·Windows 실제 화면(위젯 테스트로만 확인).

## #1928 `Daily 비서` 화면 — 2026-12-28

- 아침·저녁 정리를 말풍선으로 모아 보는 받기 전용 화면이다(`lib/features/assistant/`). 왼쪽 메뉴가 있는 넓은 화면은 메뉴의 잊모기 아래 항목으로 오른쪽 영역에 열리고(`AssistantView`), 휴대폰은 아래 막대의 AI 탭으로, 메뉴가 없는 좁은 데스크톱 창은 달력 상단 아이콘으로 같은 화면을 연다. `DAILY_DIGEST_ENDPOINT`가 있는 빌드에만 아이콘·화면·알림 누르기가 있다. 없으면 알림 제목·본문·payload도 전과 같다.
- 앱은 알림이 도착한 순간을 알 수 없다. `lib/core/notifications/briefing_inbox.dart`가 예약할 때 본문과 시각을 저장하고, 시각이 지난 것만 받은 것으로 센다. 다시 예약하거나 취소하면 아직 안 온 것만 바뀐다. 이 기기에만, 계정별로, 30일 둔다. `resetAll`이 함께 지운다.
- 브리핑 payload는 `morning_briefing:<도착 시각 ms>:<알림 id>`다. Android·iOS·Windows는 플러그인이, macOS는 `MainFlutterWindow.swift`의 `takeTapped`·`tapped`가 누른 알림을 넘긴다. Android는 MessagingStyle을 쓴다.
- macOS 테스트 앱에서 화면·도착·읽음 점을 확인했다. 미확인: 실제 알림을 눌러 여는 동작(Mac·iPhone·Android·Windows), Android·Windows 화면.

## #1902 AI 일정 정리 알림(앱) — 2026-12-28

- 빌드 값 `DAILY_DIGEST_ENDPOINT`가 있을 때만 저녁 브리핑과 `AI 일정 정리` 설정이 나타난다. 비어 있으면 저장된 값이 있어도 꺼진 것으로 읽는다(`SettingsRepository.digestAvailable`). 네 플랫폼 공통 Dart이고 네이티브 변경은 없다.
- 보낼 내용·제목 누락 검사·캐시·하루 20번 상한은 `lib/core/notifications/schedule_digest.dart`에 있다. 문장은 보낸 내용의 해시로 저장하고, 받으면 브리핑을 다시 예약할 뿐이라 늦은 답이 바뀐 일정에 쓰이지 않는다. 실패하면 10분 동안 다시 묻지 않는다.
- `scheduleMorningBriefing`·`cancelMorningBriefing`은 저녁 브리핑도 함께 맡는다. 부르기 전 조건은 `AppSettings.anyBriefingEnabled`다.
- 요청의 `hour24`는 앱의 24시간 표시 설정이다. 이 필드를 모르는 서버는 400을 주므로 서버를 앱보다 먼저 배포한다. 24시간 문구도 실제 Gemini로 확인했다.
- `daysLeft`는 알림이 다루는 날 기준이다. 전날 저녁 알림은 서버가 하루를 더해 읽는 날부터 센 값으로 쓴다.
- (#1951) 동의 창은 보내는 항목, 가져온 일정·숨긴 분류 포함, 55일 보관·국외 저장을 알리고 만 18세 이상 확인을 받는다. "제품 개선에는 쓰지 않아요"는 Gemini 유료 등급에서만 맞다. 지금 키는 무료 등급이라 공개 전에 바꾼다. 보내는 항목을 바꾸면 이 문구도 고친다.
- 저녁 시각·켜기와 AI 동의는 이 기기에만 저장하고 동기화하지 않는다. 동의를 끄면 요청하지 않는다.
- iOS 시뮬레이터에서 가짜 서버로 동의 창·설정·요청 6건·알림 도착을 확인했다. macOS 테스트 앱에서 로컬 서버와 실제 Gemini로 문장과 알림 전달을 확인했다. 미확인: Android·Windows 화면, Cloud Run 서버.

## #1919 Daily 프리미엄 결제·권한·잠금(앱) — 2026-12-28

- 광고는 `ref.watch(showAdsProvider)`가 true일 때만 보인다. 서버가 광고 대상이라고 확인하기 전에는 false이고, 결제를 켜지 않은 빌드에서도 false다.
- 광고 코드는 요금제나 `founding`을 직접 보지 않는다. 광고 제거 판단은 이 provider 한 곳에서만 한다.
- 빌드 값 `DAILY_BILLING_ENDPOINT`가 있을 때만 결제 화면과 잠금이 나타난다. 비어 있으면 `PremiumController.allows`가 모두 true다. 권한은 `lib/core/premium/premium_controller.dart`, 스토어는 `premium_store.dart` 한 곳에서만 다룬다.
- 거래는 서버가 200이나 409로 답한 뒤에만 완료 처리한다. 400·401·502·연결 실패면 완료하지 않는다. App Store는 완료하지 않은 거래를 스스로 다시 보내지 않을 때가 있어, 앱이 시작할 때 `PremiumStore.unfinished`로 직접 읽는다. Android 학기권은 완료 때 소비해야 다음 학기에 다시 살 수 있다.
- 무료체험 자격은 `apple_store/DailyStoreTrials.swift`(iOS·macOS 공용)가 읽는다. `in_app_purchase`는 StoreKit 2로 이 값을 주지 않고, StoreKit 1 조회는 오류가 났다.
- 구매에는 계정 이메일로 만든 UUID를 붙인다. 다른 Daily 계정의 구매는 그 계정이 로그인하거나 사용자가 구매 복원을 누를 때만 서버로 보낸다.
- iOS 배경화면은 앱이 꺼져 있을 때도 갱신되므로 `wallpaperPaidUntil`(없으면 제한 없음, 0이면 잠김)을 Swift `DailyWallpaperStore.updatesAllowed`가 읽는다.

## #1477 앱이 꺼진 채 Siri로 바꾼 일정의 알림 — 2026-12-28

- Siri 변경 뒤처리(알림·알람·브리핑·위젯)는 `lib/core/siri/siri_event_follow_up.dart`가 화면 없이 맡는다. `main.dart`가 첫 화면을 그리기 전에 부르고, 달력 화면은 실패 안내만 연결한다. 달력이 없을 때 Drive 업로드는 앱을 열 때로 미룬다.
- iOS는 `DailySiriEventChangesBridge`가 처리가 끝날 때까지 백그라운드 시간을 받는다. macOS는 앱이 멈추지 않아 받지 않는다.
- 앱이 꺼져 있으면 iOS 27은 화면(scene)을 백그라운드로 연결하고, 플러그인도 그때 등록된다. "앱을 시작하지 못했어요"는 나오지 않았다.
- 고치기 전 iOS 27.2 시뮬레이터(디버그)에서는 추가·이동·삭제 모두 알림이 밀렸다. 고친 뒤에는 추가만 확인했고 제때 왔다. 실제 iPhone 17에서는 고치기 전 코드(배포 구성)도 추가 2번·이동 1번을 1초 안에 예약했다.
- 미확인: 고친 코드의 실제 iPhone, Siri 음성, macOS 실행, 고친 코드의 이동·삭제.
- 위젯의 완료 취소는 앱이 아니라 위젯 확장에서 실행돼, 알림은 전처럼 앱을 열 때 다시 예약된다.

## #1899 일정 정리 알림 서버 — 2026-12-28

- `duet-mcp/src/digest-server.ts`(본체는 `digest.ts`)가 앱이 계산한 일정 목록을 Gemini 문장으로 바꿔 준다. Drive를 읽지 않고 저장하지 않는다. 형식·환경 변수·배포 명령은 `duet-mcp/README.md`에 있다.
- 앱은 `openid` 범위가 든 Google 토큰을 보내야 한다. 없으면 401 `openid_required`다. 문장에 일정이 빠졌는지는 앱이 검사한다.
- #1938: 구독 중이거나 무료 체험 중인 계정만 받는다. 허용 목록은 없고 구독 확인은 끌 수 없다. 기존 사용자 혜택만 있으면 403 `subscription_required`, 구독 상태를 읽지 못하면 502다. 하루 상한은 Firestore `duet_usage`에 계정 해시로 세고 UTC 자정에 풀린다. 확인한 토큰은 5분 동안 기억해 `tokeninfo` 호출을 줄인다. 실제 Firestore로는 확인하지 않았다.
- 가짜 일정 6종과 영어 1종을 실제 Gemini로 확인했다. 실제 Google 토큰으로도 성공했다(#1902). 미확인: Cloud Run 배포.

## #1915 유료 구독 확인 서버 — 2026-12-28

- `duet-mcp/src/billing-server.ts`(본체는 `billing.ts`, 규칙은 `entitlement.ts`)가 Apple·Google 구매를 확인해 Google 계정에 연결한다. 형식·환경 변수·사용자가 할 스토어 설정은 `duet-mcp/README.md`에 있다.
- 스토어 알림은 내용을 쓰지 않고 스토어에서 지금 상태를 다시 읽는다. 새 결제는 앱이 `POST /v1/purchases`로 보내야 연결된다. 예외로 Play 스토어에서 재구독한 새 토큰은 알림을 받으면 서버가 이전 구독의 계정에 연결하고 확인한다.
- 502는 "권한 없음"이 아니라 "모름"이다. 앱은 마지막으로 받은 권한을 유지한다.
- `REQUIRE_ENTITLEMENT`는 기본이 꺼짐이고, 앱의 구독 화면을 배포하기 전에 켜면 지금 Duet을 쓰는 사람이 막힌다. 일정 정리 서버는 이 값과 상관없이 항상 구독을 확인한다(#1938).
- 미확인: 실제 스토어 구매와 알림, 실제 Google 토큰으로 성공하는 호출, 실제 Firestore, 배포.

## #1488 중앙대 폐강 표시 강좌 반영 — 2026-12-28

- 도구 수정은 PR 1678로 끝났고, 학교 공개 목록을 다시 받아 빠져 있던 135개(서울 81, 다빈치 54)를 넣었다. 같은 조회에서 바뀐 담당교수 18개·강의실 6개 강좌도 새 값이다.
- `import_cau.py`는 비고의 학생 휴학 줄(학생 이름·학번)을 넣지 않는다. 시각이 `null(null:null~null:null)`뿐이면 시간 미정이다.
- `mportal.cau.ac.kr`의 robots.txt는 전체 차단이다. 2026-11-23 사용자 지시에 따라 1초 간격으로 직접 조회했다.
- 미확인: 앱 검색 화면.

## 문구 60개 개선 — 2026-12-27

- 기준은 `docs/design/redesign/copy-changes.md`이고 바꾼 목록은 `docs/COPY_TONE_CHANGES.md`·`docs/COPY_TONE_NATIVE_CHANGES.md` 끝에 있다. 5·6·49번처럼 이미 일부 고쳐진 항목은 남은 부분만 바꿨고, 46·48·54·55번은 앱에 문구가 없어 건너뛰었다.
- D-day 알림 직접 입력은 양수로 묻고(`showDdayOffsetDialog`) 저장값은 전처럼 음수다. 음수를 넣어도 같은 뜻이다. D-day가 지난 뒤(양수 오프셋)는 새로 넣을 수 없고, 저장돼 있던 값은 그대로 보이고 끌 수 있다.
- 강좌 이수구분은 화면에서만 전체 이름(`전공필수` 등)으로 보인다. 검색·필터·저장은 `CourseCategory.label` 그대로다.
- 미확인: 실제 기기의 줄바꿈과 Siri 음성.

## #1379 달력 화면 파일 나누기 — 2026-12-26

- `month_calendar_page.dart`에서 월간·주간/일간·빠른 보기를 `calendar_month_view.dart`·`calendar_week_day_view.dart`·`calendar_quick_view.dart`로, 같이 쓰는 쪽 넘김을 `calendar_page_navigation.dart`로 옮겼다. 상단 도구 모음·필터·연간 보기·하루 시트는 화면 파일에 남아 있다.
- 끌어 옮기기는 두 곳이다. 확인 창과 안내는 `calendar_drop_handler.dart`, 반복 이동과 순서 저장은 `lib/features/calendar/application/calendar_drop_service.dart`가 맡고 화면 없이 테스트한다.
- D-day 글자는 `ddayOffsetLabel`, 일정 목록과 상세의 시각 글자는 `_eventPeriodLabel` 하나로 만든다. 동작 변경은 없고 실제 기기에서는 확인하지 않았다.
- `test/widget_test.dart`는 화면별 13개 파일(`test/app`, `test/features/{calendar,onboarding,settings}`)로 나눴다. 앱 전체를 띄우는 테스트의 공통 준비와 가짜 서비스는 `test/support/daily_app_harness.dart`에 있다.

## #1425 iOS·macOS에 겹친 네이티브 코드 합치기 — 2026-12-26

- 위젯 자료·완료 동작은 `apple_widgets/DailyAppleWidgets.swift`, LMS 쿠키 저장소는 `apple_lms/DailyLmsCookieStore.swift`, Siri 기록·일정 변경 전달은 `apple_siri/DailySiriBridges.swift`에만 있다. 두 앱의 Runner 대상이 함께 컴파일하고 위젯 확장은 컴파일하지 않는다.
- `AppDelegate.swift`·`MainFlutterWindow.swift`는 메신저를 넘겨 등록만 한다. 앱 그룹 이름, 위젯 신호 방식(iOS Darwin, macOS Distributed), 창 찾기처럼 다른 부분은 공용 파일의 `#if os(...)`에 있다.
- 미확인: Linux에서 작업해 Xcode 빌드는 CI로만 확인한다. 실기기의 위젯 완료·LMS 로그인·Siri 기록 화면은 확인하지 않았다.

## #1424 부르는 화면이 없던 알림 권한 요약 삭제 — 2026-12-26

- `NotificationService`의 `permissionSummary`와 `pendingNotificationCount`, 이것만 쓰던 Linux·macOS 코드를 지웠어요. 권한 확인은 `NotificationPermissionRequester`가 해요.
- 새 테스트 대역은 두 함수를 구현하지 않아도 돼요. 미확인: macOS 빌드(CI로 확인).

## #1339 Drive 문서 처리와 동기화 진입점 정리 — 2026-12-26

- 시간표·잊모기·템플릿의 내려받기·병합·업로드는 `GoogleDriveSyncService`의 `_documents` 정의와 공통 함수 하나로 처리한다. 저장소와 문서는 `lib/core/sync/synced_document.dart`의 인터페이스를 구현한다. 파일 이름·저장 형식은 그대로다.
- 앱이 부르지 않던 `syncNow`·`syncOnResume`·`restoreNow`를 지웠다. 테스트는 `syncPendingChangesNow(restoreAfterBackup: true)`와 `checkForRemoteChangesNow`를 쓰고, 전체 복원을 다시 볼 때는 `test/support/full_restore.dart`를 쓴다.
- 일정을 저장할 때 삭제 기록은 필요한 ID만 읽는다(`deletionRecords(ids:)`).
- 공통 Dart라 네이티브 변경은 없다. 미확인: 실제 Drive 계정과 실기기.

## #1426 로그아웃·탈퇴의 기기 정리를 한곳으로 — 2026-12-26

- 알림·알람·계정·일정·설정을 지우는 순서는 `device_cleanup.dart`의 `DeviceCleanup.run` 하나다. 로그아웃은 먼저 로그아웃하고 Drive 변경 위치를 지우며, 탈퇴는 데이터를 지운 뒤 권한을 해지하고 로그아웃한다. 이 차이는 인자로만 정한다.
- 학교 로그인·Siri 기록·일정 사본을 지우는 함수도 설정 화면에서 같은 파일로 옮겼다. Drive 백업 삭제와 이어서 하기는 `AccountRemovalService`에 그대로 있다.
- PIN 창은 `pin_dialogs.dart`, 버그 제보 창은 `bug_report_dialog.dart`, 같이 쓰는 창 제목은 `settings_dialog_title.dart`에 있다.
- 미확인: 실제 기기와 실제 Google·Apple 계정.

## #1514 탈퇴·로그아웃·연동 해지·Google 연결을 끝까지 처리 — 2026-12-24

- 처리 순서는 `AccountRemovalService`에 있고 화면은 창과 안내만 맡는다. 화면이 닫혀도 끝까지 간다.
- 지우기 전에 `accountRemoval.v1`을 저장한다. 탈퇴·'백업 삭제 후 해제'가 중간에 멈추면 `InterruptedRemovalGate`가 '이어서 탈퇴/해지'와 '계속 사용'을 묻고, 답하기 전에는 동기화하지 않는다.
- 규칙은 `docs/SYNC_MERGE_RULES.md`의 마지막 절. 공용 Dart 코드라 네 플랫폼에 같이 적용되고 네이티브 변경은 없다.
- 미확인: 실제 Google 계정·실제 Drive, 실제 기기에서 강제 종료, Windows·Android 화면.

## #1930 친구 공유 5단계: 로그아웃·탈퇴 안내, 개인정보 처리방침 — 2026-12-28

- 차단을 서버와 앱에서 없앴고 신고는 만들지 않는다(사용자 결정). 채팅이 없고 고른 일정만 보이므로 친구 삭제와 공유 끄기로 충분하다고 봤다. App Store 심사 지침 1.2가 신고와 차단을 요구할 수 있어, 심사에서 지적되면 다시 정한다.
- 로그아웃과 탈퇴의 서버 처리는 2~4단계 그대로다. 로그아웃 창은 친구 자료가 서버에 남는다고, 탈퇴 창은 함께 지워진다고 알린다.
- `docs/PRIVACY_POLICY.md`와 `docs/PRIVACY_AND_SECURITY.md`에 친구 서버를 적었다. 서버가 보관하는 값이나 기간을 바꾸면 함께 고친다.
- 남은 것: 서버 배포, 스토어의 개인정보 항목, `DAILY_FRIENDS_ENDPOINT`를 넣은 배포 빌드.

## #1926 친구 이름과 초대 — 2026-12-28

- 닉네임을 묻지 않는다. 로그인한 Google 또는 Apple 계정의 이름을 서버의 `nickname`으로 보내고, 계정에 이름이 없을 때만 입력받는다. 서버와 앱 코드의 필드 이름은 `nickname` 그대로다.
- 초대: 서버 `POST /v1/invites`와 `/v1/invites/accept`. 누른 사람은 수락 없이 바로 친구가 된다. 7일 동안 쓸 수 있고, 친구 코드를 새로 만들면 이전 초대도 끊긴다.
- 링크는 `<서버>/invite#<초대>`이고 그 화면이 `dailycalendar://invite/<초대>`로 앱을 연다. 받는 곳은 `lib/features/friends/application/invites.dart`의 `pendingInviteProvider`이고, 로그인할 때까지 기다렸다가 친구 화면에서 쓴다. Android는 `InviteActivity`가 하나뿐인 `MainActivity`로 넘긴다. 링크를 앱에 직접 입력하는 칸은 없다. 앱을 열 수 없는 Windows와 Linux에서는 친구 코드로 추가한다.
- 카카오톡은 Kakao SDK의 버튼 메시지다. Kakao Developers의 네이티브 앱 키를 세 곳(`--dart-define=DAILY_KAKAO_APP_KEY`, `ios/Flutter/Kakao.xcconfig`, `android/gradle.properties`)에 같이 넣어야 메뉴가 보이고 버튼이 앱을 연다. 콘솔에는 번들 ID, 패키지 이름과 키 해시, 스토어 주소, 서버 도메인을 등록한다.
- 남은 것: 앱 키 발급, 실제 카카오톡 전송 확인, 서버 주소가 정해진 뒤 iOS Associated Domains와 Android App Links.

## #1924 친구 공유 4단계: 받은 일정을 달력에 표시 — 2026-12-28

- 서버 `GET /v1/shared`는 나에게 공유하는 친구와 `tag`를, `GET /v1/shared/{uid}`는 그 일정을 준다. 앱은 `tag`가 바뀐 친구만 다시 받는다.
- `lib/features/friends/application/received_service.dart`: 앱 시작, 재개, 친구 화면에서만 받는다. 주기 조회는 없다. 일정 DB와 Drive에 넣지 않고 앱 지원 폴더의 `friend_calendars.json`에 둔다. 친구 세션이 없어지면(로그아웃, 프로필 삭제, 서버의 거절) 지운다.
- `domain/friend_calendar.dart`: 받은 내용을 읽기 전용 `CalendarEvent`로 바꾼다. ID는 `friend/`로 시작하고, 반복은 공유한 사람의 시간대에서 계산한다. `eventsInRangeProvider`가 달력 화면에만 합치므로 위젯, Siri, 배경화면, 일정 검색, 알림에는 들어가지 않는다.
- 친구마다 `friend_{uid}` 분류로 보이고, 보이기 여부는 기존 `hiddenCategoryIds`에 저장한다.
- 남은 것: 서버 배포.

## #1906 친구 공유 3단계: 공유 설정과 일정 올리기 — 2026-12-28

- `lib/features/friends/domain/sharing.dart`: 친구마다 무엇이 보이는지 계산한다. 순서는 LMS·공휴일·시스템 일정(공유 안 함), 숨긴 일정, 하나씩 공유한 일정, 분류. 반복 일정에서 갈라진 날짜(완료, 이동)는 원래 일정의 설정을 물려받는다. 찾은 연결은 이 기기의 `daily.friends.splitParents.v1`에 기억하고, 연결을 모르는 갈라진 일정은 숨긴 반복 일정이 있으면 분류로 공유하지 않는다.
- '모든 일정'은 분류 목록에 넣는 `ShareGrant.allCategoriesKey` 하나로 표시한다. 서버는 분류 하나로 안다. 앞으로 만드는 분류도 포함한다.
- 일정 추가 화면의 공유 스위치는 `presentation/new_event_sharing.dart`. 분류의 설정과 다르게 고른 친구만 일정 하나 설정으로 저장한다. 저장한 일정은 어느 기기든 바로 올릴 수 있으므로 공유 설정을 먼저 저장하고, 실패하면 일정도 저장하지 않는다. Siri·가져오기·위젯으로 만든 일정은 분류의 설정을 따른다.
- `application/sharing_service.dart`: 서버 목록과 비교해 바뀐 것만 올린다. 일정 변경, 앱 재개, 설정 변경, Drive 동기화 완료 때만 돌고 주기 조회는 없다. Google 연결 기기는 이번 실행에서 Drive 동기화를 마친 뒤에만 올리고, 이 기기가 모르는 서버 일정은 지우지 않는다.
- `DAILY_FRIENDS_ENDPOINT` 없는 빌드에는 아무것도 보이지 않는다. 배포 빌드에는 5단계까지 넣지 않는다.
- 받은 일정 표시는 #1924.

## #1897 친구 공유 2단계: 앱의 친구 화면 — 2026-12-28

- `lib/features/friends/`: 친구 로그인(Google 액세스 토큰, Apple identity token + nonce), 이름, 친구 코드, 요청. 공통 Dart라 다섯 플랫폼이 같다. Apple 로그인은 iOS·macOS에서만 된다.
- 빌드 값 `DAILY_FRIENDS_ENDPOINT`(서버 주소)가 없으면 친구 탭이 나오지 않고 서버에 요청하지 않는다. 배포 빌드에는 5단계까지 넣지 않는다.
- 세션은 보안 저장소 `daily.friends.session.v1`에 두고, 연 계정이 Daily에서 해제되면 버린다. 로그아웃은 세션만 끝내고 서버 프로필은 남긴다. 탈퇴는 Google 권한 해제 전에 서버 프로필을 지우며, 이 기기에서 친구 기능을 쓴 적이 있으면 실패할 때 탈퇴를 멈추고 이어하기로 남긴다.

## #1893 친구 서버 1단계 — 2026-12-28

- `social-server/`(TypeScript, Firestore `social_*`): 로그인·프로필·친구. 앱 코드는 바꾸지 않았고 배포하지 않았다. API와 지킬 것은 `social-server/README.md`.
- 미확인: 플랫폼별 실제 Google 토큰의 `aud`, 실제 Apple 로그인, 운영 Firestore.

## #1318 Drive에 없는 문서 다시 올리기 — 2026-12-24

- 공통 Dart(전 플랫폼): 전체 복원(`_restore`)에서 Drive에 설정·시간표·잊모기·템플릿 파일이 없고 기기 문서가 비어 있지 않으면 `markMissingFromDrive`(설정은 `markSettingsMissingFromDrive`)로 "올릴 변경 있음"을 저장하고 기존 백업이 올린다. 목록 조회·다운로드·해석 실패는 표시 전에 복원을 끝낸다. 규칙은 `docs/SYNC_MERGE_RULES.md`.
- 다른 계정으로 바꿔 연결하면 일정처럼 시간표·잊모기·설정도 새 계정에 올라간다(사용자 결정). 템플릿·학적 정보·LMS 일정은 계정별 그대로.
- 남은 일: 실제 Drive 계정과 실기기 확인.

## #1345 문서 정리 — 2026-12-25

- 버전, DB 스키마 번호처럼 코드에 있는 값은 문서에 숫자로 옮기지 않고 위치를 적는다. 끝난 기록은 날짜를 붙여 `docs/archive/`로 옮긴다.
- `test/tool/doc_links_test.dart`가 추적되는 마크다운의 상대 링크를 검사한다(`third_party` 제외). 저장소에 없는 파일은 링크로 걸지 않는다.

## #1323 Claude 연동의 반복 계산 — 2026-12-25

- 반복 회차 계산은 앱 `recurrence_expander.dart`, Siri, `duet-mcp/src/recurrence.ts` 세 곳에 있다. 앱 규칙을 바꾸면 모두 바꾸고, 예시는 `test/fixtures/recurrence_anchor_cases.json`·`recurrence_detail_cases.json`에 더한다(세 곳의 테스트가 같은 파일을 읽는다).
- `duet-mcp` 변경은 병합만으로 반영되지 않는다. `duet-mcp/README.md`의 Cloud Run 배포를 사용자가 해야 한다.

## #1326 Claude 일정 조회의 시간대 — 2026-12-25

- `list_events`는 `tzOffsetMinutes` 대신 시간대 이름 `timeZone`을 필수로 받는다. 시각 일정의 반복은 앱처럼 현지 시각을 지킨다(`duet-mcp/src/timezone.ts`).
- 배포한 뒤 커넥터가 옛 도구 정의를 쓰면 시간대가 필요하다는 안내가 한 번 나올 수 있다. 실제 Claude·Duet 예약 작업에서 확인이 남았다.

## #1329 Claude 연동 서버 CI — 2026-12-25

- `platform-builds.yml`의 `duet-mcp-test`가 모든 PR에서 서버의 타입 검사·테스트·빌드를 돌린다(비밀값·배포 없음).
- 앱이 쓰는 일정 파일 필드를 바꾸면 `test/fixtures/mcp_event_files.json`도 고친다. Dart와 서버 테스트가 이 파일을 함께 읽는다.

## #1327 Claude 연동 토큰 갱신 — 2026-12-25

- 갱신 토큰 회전은 `Store.take(…, replace)`로 기존 토큰 삭제와 새 토큰 저장을 한 묶음으로 한다. 두 단계로 나누지 않는다.
- 응답이 클라이언트에 닿지 않은 경우의 재사용 허용은 넣지 않았다(같은 토큰으로 연결이 둘 생길 수 있다).

## #1328 Claude 일정 검색·날짜 검사 — 2026-12-25

- `search_events`는 시작순이고 50건을 넘으면 시작이 늦은 50건만 준다(`total`·`truncated`). `list_events`는 한 번에 366일까지다.
- 도구가 받는 날짜는 `events.ts`의 `isDate`로 실제로 있는 날짜인지 확인한다. `Date.parse`만으로는 2월 30일이 3월 2일이 된다.

## #1468 Google 일시 오류 안내 — 2026-12-25

- `duet-mcp`의 Google 토큰 갱신은 400 `invalid_grant`일 때만 재연결을 안내한다. 나머지는 잠시 뒤 다시 하라고 하고, 로그에는 상태 코드만 남긴다.

## #1512 Drive 401 처리 — 2026-12-25

- `duet-mcp`의 Drive 함수는 토큰 문자열이 아니라 `GetToken`을 받는다. 401이면 그 토큰을 넘겨 새 토큰을 받고 쓰기를 포함해 한 번만 다시 보낸다. 5xx·연결 오류에서 쓰기를 다시 보내지 않는 규칙은 그대로다.
- 남은 일: 실제 Google 계정에서 권한을 해제하고 다시 연결해 확인하기(배포 뒤).

## #1294 Claude용 원격 MCP 서버 — 2026-12-22

- `duet-mcp/`(TypeScript, Cloud Run `daily-duet-mcp`, 프로젝트 `daily-496913`). Flutter 앱 코드는 바꾸지 않았다. 환경 변수·배포는 `duet-mcp/README.md`.
- 서버가 Drive v2 일정 파일을 직접 읽고 쓴다(`deviceId`/`sourceDeviceId` = `mcp-duet`). 앱의 일정 JSON 형식·병합 규칙을 바꾸면 `duet-mcp/src/events.ts`·`edit.ts`도 함께 바꾼다.
- 남은 일: 반복 일정 쓰기, 알림 지정, Duet에서 사용 확인.

## #1499 매월·매년 반복 이동 때 제외 날짜와 종료일 — 2026-12-25

- 매월·매년 반복을 옮기면 제외 날짜와 종료일을 일수로만 밀지 않는다. 제외한 회차는 같은 달(해)의 새 회차로 옮기고, 마지막 회차는 그대로 마지막으로 남긴다. 회차가 아닌 제외 날짜는 전처럼 일수만 민다. 매일·매주는 그대로다.
- 공용 Dart는 `recurrenceRuleForMovedSeries`·`recurrenceRuleForMovedFuture`(`calendar_event_movement.dart`), Siri는 `movedSeriesLimits`(`DailySiriIntents.swift`). 한쪽을 바꾸면 다른 쪽과 `test/fixtures/recurrence_series_edit_cases.json`도 함께 바꾼다.
- 이미 어긋나게 저장된 제외 날짜는 고치지 않는다. 미확인: 실제 기기, 음성으로 부른 Siri.

## #1268 시간표 시험 — 2026-12-16

- 공통 Dart(전 플랫폼): `LectureMode.exam`은 회차 변경에서만 고른다(기본 방식·`overrides` 값으로는 무효). 시험은 `TimetableClass.exams`(`ClassExam`: 날짜·시작·종료·장소)에 저장한다. 키는 대체한 회차 `meetingId/yyyy-MM-dd`, 대체할 회차가 없으면 `/uuid`. 블록이 삭제·요일 변경되어도 키는 다시 쓰지 않는다: `replacesOccurrence(key)`가 지금 회차와 맞을 때만 대체하고, 아니면 추가 시험으로 보여 준다(블록을 되돌리면 다시 대체).
- `classOccurrences`가 대체된 회차를 빼고 시험을 그 날짜에 넣으므로(학기 기간 밖도) 캘린더·주간 시간표·일정 패널이 모두 따른다. 위젯·Siri·배경화면은 시간표를 읽지 않는다.
- 동기화: 시험이 하나라도 있으면 시간표 문서 `schemaVersion` 3(로컬 저장 `version` 3). 3을 본 문서는 시험을 다 지워도 3 유지. 구버전 앱은 3을 거부하고 로컬 데이터를 그대로 둔다(기존 미지원 형식 처리). 동기화 문서에서 시험은 수업 기록과 분리해 시험 하나마다 LWW 기록 `courseExams`(키 `timetableExamSyncKey(수업 동기화 키, 시험 키)`, 삭제는 null)로 저장하고, 수업별 `examResets`에 수업 삭제·재추가 시각을 남긴다. 그 시각보다 오래된 시험 기록은 무효다. 시험 기록은 그 시험이 실제로 바뀔 때만 쓰고, 수업 편집(이름·블록 이동)은 시험 기록과 그 시각을 건드리지 않는다. 처음 추가하는 수업은 reset을 남기지 않아 두 기기가 같은 수업을 추가해도 서로의 시험을 지우지 않는다. 삭제·reset만 있으면 문서는 v3이 되지 않는다(구버전이 다시 쓰며 버려도 이를 쓴 기기가 다음 병합에서 되살림). 이전 초안 형식(수업 기록 안의 `exams`, 수업 키별 단일 시험 기록)은 읽을 때 reset+시험별 기록으로 옮긴다. 불변식 검증은 `test/features/timetable/timetable_exam_property_test.dart`(3기기 무작위 편집·병합 300시드: 저장소=문서, 수렴, 모델과 일치).
- 남은 일: Windows·Android 실기기 확인.

## #1581 완료했던 날짜에 다시 온 회차 완료 — 2026-12-25

- 공통 Dart(전 플랫폼): 회차 완료 일정의 ID는 원본 ID와 시작 시각으로 정한다. 반복 전체를 옮겨 같은 시각에 새 회차가 오면 `#2`, `#3`처럼 빈 첫 번호를 쓰고, 예전 완료 일정은 건드리지 않는다. 정리된 삭제 기록의 번호도 쓴 번호로 본다.
- 번호 고르기와 저장은 한 트랜잭션(`EventTransactions`)이다. 첫 번호의 ID는 이전과 같아서 저장된 일정과 Drive 형식은 그대로다.
- #1439(완료한 뒤 상세 창이 저장된 일정으로 이어 감) 위에 쌓은 브랜치다.
- 미확인: 실제 기기와 실제 Drive.

## #1269 수업 주차 표시 — 2026-12-16

- 학기 기간(시작일·종료일)을 개강일·종강일로 써서 주차를 센다. 저장 형식 변경 없음. 학교별 기본 날짜 제안은 사용자 결정으로 유지.
- 규칙(`timetableWeekNumber`·`classWeekLabel`, `lib/features/timetable/domain/timetable.dart`): 개강일이 든 월~일 주가 1주차. 그 주의 수업일이 2일 이상이면 `N-M`(요일 순, 하루 여러 블록은 한 수업일 — #1277 병합과 맞춤). 개강 전 요일·휴강 회차도 순번에 센다(수요일 개강이면 화·목 수업의 목요일이 `1-2`). 학기 기간 밖·기간 없음은 표시 없음.
- 표시: 캘린더 수업 제목 `강의명 3-1주차[ 방식]`(월·주·일·일정 패널 공통 `timetableOccurrenceEvent`), 시간표 주간 보기 머리 `날짜 범위 · N주차`, 회차 상세 창. 위젯·배경화면은 수업을 그리지 않아 변경 없음.
- 시험 날짜 이동(#1268)과의 관계는 미정: 지금은 실제 회차 날짜 기준.

## #1348 끌어 옮기기·완료를 지금 저장된 일정에 적용 — 2026-12-25

- 공통 Dart(전 플랫폼): 일정 하나 끌기(`moveEvent`), 반복 '전체' 끌기(`moveRecurringSeries`), 완료(`setCompleted`)가 쓰기 트랜잭션 안에서 저장된 일정을 다시 읽고 날짜나 완료 값만 바꾼다. 끌기 시작 때의 사본으로 덮어쓰지 않는다.
- 그사이 일정이 지워졌거나 끌던 회차가 없어졌으면 아무것도 저장하지 않고 '일정이 바뀌었어요. 다시 확인해 주세요.'를 띄운다. 수동 순서도 바꾸지 않는다.
- #1499·#1581 위에 쌓은 브랜치다.
- 미확인: 실제 기기에서 손으로 끌기, 두 기기 사이의 동기화.

## #1277 같은 날 여러 칸 수업을 하루 하나로 — 2026-12-16

- `TimetableClass.modeOn`은 그날 같은 과목의 모든 칸을 보고 방식 하나를 돌려준다. 칸마다 다르게 저장된 날은 enum 순서(대면 → 실시간 → 영상 → 휴강)로 가장 앞선 값으로 읽는다(휴강으로 잘못 보여 수업을 놓치지 않게). 저장 데이터는 다시 쓰지 않는다.
- `withOverride`·`setOverride`는 그날 모든 칸의 `칸ID/날짜` 키를 함께 쓰거나 지운다. 저장·동기화 형식은 그대로라 옛 버전도 읽는다.
- 캘린더(`TimetableSchedule`, 변경 일정, 날짜 목록, 일정 열기)는 `mergeClassDays`로 같은 날 같은 과목을 일정 하나로 합친다: 첫 칸 시작~마지막 칸 끝, 강의실은 쉼표로 모두. 시간표 격자는 칸을 그대로 나눠 보인다. 수업 상세 창은 칸마다 시간·강의실을 나열한다.
- 위젯·Siri·배경화면은 시간표를 읽지 않아 변경 없음(코드 확인).
- 남은 일: Android·Windows 빌드 확인, 다른 기기 동기화 실확인.

## #1319 Drive 백업을 지우는 동안 다시 올리지 않기 — 2026-12-25

- 공통 Dart(전 플랫폼): 탈퇴와 '백업 삭제 후 해제'를 `GoogleDriveSyncService.whilePaused` 안에서 처리한다. 진행 중인 동기화가 끝난 뒤 시작하고, 로그아웃까지 새 동기화와 기다리던 자동 재시도를 막는다. #1514의 `accountRemoval.v1` 기록은 그대로다.
- 삭제를 시작하지 못하고 실패하면 막은 것을 풀고 밀린 변경을 바로 다시 올린다. 파일은 여섯 개씩 함께 지운다.
- 미확인: 실제 Google 계정의 탈퇴·연동 해제.

## #1272 LMS 일정 상태 한 줄 — 2026-12-16

- `LmsEventStatus`: 상세는 `종류 · 제출 상태 · 진도% · 학습/필요 분 · 최근 확인: 월/일 시:분` 한 줄(넘치면 말줄임), 빠른 보기(`compact`)는 종류·제출 상태·진도만(진도 없는 강의는 학습 시간). 화면 읽기는 전체 문장(초 단위·연도 포함)을 읽는다.
- 연결 실패·재로그인·일부 학습 정보 누락 안내는 일정에서 뺐다. LMS 설정 화면(상태 문구·`lms-learning-coverage-notice`)에만 나온다. 이전 값인 강의는 그 강의의 확인 시각이 그대로 보여 구분된다.
- LMS 일정 주소는 빠른 보기·상세 모두 `LMS에서 열기` 버튼. 표시만 바뀌고 데이터는 그대로.

## #1315 손상된 Drive 일정 파일이 있어도 나머지는 백업 — 2026-12-25

- 공통 Dart(전 플랫폼): 백업 중 읽을 수 없는 일정 파일을 만나면 그 일정만 건너뛴다. 파일은 덮어쓰지 않고, 이 기기의 변경이나 삭제 기록은 '올리지 못함'으로 남기며, 완료 문구에 건너뛴 파일 수를 알린다(사용자 결정). 나머지 일정과 설정·시간표·템플릿·잊모기는 올라간다.
- 네트워크·인증 오류는 전처럼 동기화를 실패로 끝낸다.
- 손상된 파일을 고쳐 쓰는 기능은 없다. 그 일정은 파일이 다시 읽히거나 지워질 때까지 남는다.
- 미확인: 실제 Drive 계정.

## #1266 위젯에서 완료한 일정의 예정 알림 취소 — 2026-12-16

- 알림을 예약할 때 `notificationTargets.v1`(SharedPreferences)에 `알림 ID → [회차 키, 울릴 시각 ms]`를 남긴다. 회차 키는 일반 일정은 일정 ID, 반복 회차는 `eventId@시작`이다. 위젯 스냅샷 `pendingReminders`에 회차별 `[[id, ms]]`로 실린다.
- 위젯 완료 탭(앱 꺼짐 포함): iOS·macOS `DailyWidgetReminderCanceller`(apple_widgets), Android `DailyWidgetReminderCanceller.kt`가 그 회차의 대기 알림 중 기록과 같은 시각인 것만 지운다(오래된 스냅샷이 다른 회차 알림을 지우지 않게). macOS 앱 알림은 시간 간격 트리거라 `userInfo.scheduledAtMillis`를 함께 저장한다. Windows 트레이 위젯은 앱 안에서 바로 처리돼 변경 없음.
- 앱이 대기열을 적용한 뒤 완료 동작이 반영되지 않았거나 해제된 일정은 `restoreRemindersAfterWidgetCompletions`가 다시 예약한다. 위젯에서 완료 해제한 알림은 앱이 대기열을 처리할 때(실행·복귀) 다시 예약된다.
- 미구현: 다른 기기에서 완료한 일정(이슈에서 보류), 알람(AlarmService)도 같은 빈틈이 있음(후속).
- 확인: iOS 시뮬레이터에서 앱 종료 후 위젯 완료 → 해당 대기 알림만 사라짐. Android 실기기·Mac 위젯 실화면은 아래 PR 참고.

## #1507 두 기기가 서로 다른 날을 완료·삭제하면 두 날 모두 남기기 — 2026-12-25

- 공통 Dart(전 플랫폼): 시작과 반복 규칙이 같은 두 판은 제외한 날을 합친다(`lib/core/sync/event_merge.dart`). 합친 결과는 이긴 쪽보다 1마이크로초 뒤의 새 판으로 저장해 다시 올린다. Drive 형식은 그대로라 이전 버전 앱과 MCP 서버도 읽는다.
- 한계(사용자 결정, 문서에 적음): 반복을 없앴다가 같은 반복으로 다시 바꾼 두 번의 수정이 모두 올라가기 전에 다른 기기도 날을 제외했으면 옛 제외한 날이 되살아난다.
- 시험용 기기 두 대는 `test/support/sync_device.dart`에 있다. #1315 위에 쌓은 브랜치다.
- 미확인: 실제 기기 두 대와 실제 Google Drive.

## #1414 서비스 문구와 지역 이름 번역 — 2026-12-25

- 동기화·인증 서비스는 한국어 문장을 그대로 만들고, 화면이 `context.l10n.notice(...)`로 번역한다. 값이 섞인 문장을 새로 만들면 `_noticeTemplates`에 더한다. 빠지면 `literal_translation_coverage_test.dart`가 실패한다.
- 지역 지도 버튼은 번역된 이름의 너비를 재고, 이웃과 겹치면 겹치지 않을 만큼 줄인다(`regionButtons`).

## #1259 앱 문구를 쉬운 말로 — 2026-11-30

- 기준은 `docs/COPY_TONE_GUIDE.md`. 한국어 원문이 사전 키라서 원문을 바꾸면 en·ja·zh_Hant 키도 같이 바꿨다. 바뀐 목록은 `docs/COPY_TONE_CHANGES.md`·`COPY_TONE_NATIVE_CHANGES.md`, 전수 근거는 `COPY_TONE_INVENTORY.md`.
- 서버로 가는 값, 저장 키, 학교·학과 이름은 건드리지 않았다. 동기화 자동 재시도 판정은 문구 조각(`잠시 불안정해요` 등)을 보므로 해당 문구를 바꿀 때 `_isRetryableSyncError`도 같이 본다.
- 새 테스트 `test/core/localization/copy_completeness_test.dart`: 네 언어 키·자리표시자 일치, 정적 `tr` 키 번역 존재, 금지 용어.
- 남은 일: 번역 함수를 거치지 않는 한국어 전용 문구(목록은 인벤토리 문서 끝), Android·macOS 네이티브 문구 빌드 확인, 실기기 확인.

## #1578 '이후 일정' 이동·삭제가 다른 기기의 수정에 되돌아가지 않게 — 2026-12-25

- 공통 Dart(전 플랫폼): 로컬 DB 스키마 15→16. 기기 전용 표 `sync_series_bases`에 이 기기와 Drive가 마지막으로 같았던 반복 일정의 시각·규칙을 두고, 두 판을 합칠 때 어느 쪽이 무엇을 바꿨는지 가린다(`lib/core/sync/event_merge.dart`). Drive 형식은 그대로다.
- 업데이트 뒤 첫 동기화 전에는 기준이 없어 예전처럼 나중 판이 통째로 이긴다. 업데이트하지 않은 기기가 합치는 경우도 예전과 같다.
- 스키마 16으로 연 DB는 이전 버전 앱으로 되돌려 열 수 없다고 보고 배포한다.
- 규칙과 한계: `docs/SYNC_MERGE_RULES.md`의 Latest Mutation Wins. #1507 위에 쌓은 브랜치다.
- 미확인: 실제 기기 두 대와 실제 Google Drive, macOS·iOS·Windows·Android 설치본에서의 DB 업그레이드. Siri(Swift)는 같은 DB를 직접 열지만 스키마 번호를 확인하지 않아 바꾸지 않았다.

## #1256 iPhone LMS 로그인을 PC 화면으로 — 2026-11-30

- `LmsWebSession.buildLmsWebViewSettings`: iOS·Android에 `preferredContentMode: DESKTOP`(Android는 UA의 Mobile·Android 표기를 지우고 wide viewport 켬). 수동·자동 로그인 공용. 모바일 폼 분기·인증 판별·저장 세션은 그대로.
- 전남대 서버(sel.jnu.ac.kr)는 User-Agent로 테마를 고른다(iPhone UA는 `coursemos_mobile`, Mac UA는 `coursemosv2`). iOS 시뮬레이터에서 DESKTOP 모드만으로 PC 테마가 열림을 확인(UA 지정 불필요).
- macOS·Windows는 기본이 데스크톱이라 변경 없음.
- 남은 일: Android 에뮬레이터·실기기 LMS 화면(에뮬레이터는 대학 선택에 Google 로그인이 필요해 못 감), iPhone 실기기에서 수동·자동 로그인, 로그인 후 동기화 확인(시뮬레이터에서는 계정 입력 안 함).

## #1505 올라간 설정을 완료로 표시 — 2026-12-25

- 공통 Dart(전 플랫폼): 설정을 올린 뒤 문서의 값과 기기의 값을 이 앱이 읽는 방식으로 똑같이 풀어서 비교한다. 숨긴 분류의 순서, 다른 버전만 아는 항목(4.1.0의 `calendarShowOvernightEventsOnFollowingDays` 등)은 차이로 보지 않고 Drive 문서에는 그대로 둔다.
- 아직 적용하지 않은 학교 정보, 올리는 동안 바꾼 설정은 전처럼 올릴 변경으로 남는다. Drive 형식은 그대로다.
- 미확인: 실제 기기와 실제 Drive.

## #1253 수신기 건당 파일 저장 — 2026-11-30

- `tool/analytics_receiver.py`: 새로 센 분석 이벤트는 `analytics-events/`, 오류 리포트(늘어난 건수가 있을 때)는 `error-report-events/`에 `YYYY-MM-DD_HHMMSS[_N].json`(UTC)으로 추가 저장한다. 하루 합본·sqlite·정리 로직은 그대로. 건별 파일은 파일 이름 날짜(UTC) 기준 90일(`DAILY_ANALYTICS_EVENT_RETENTION_DAYS`) 뒤 자동 삭제.
- 앱·요청 형식은 바뀌지 않았다. 앱 전송 제한(25건 묶음, 6시간 fingerprint, 하루 10건, nonFatal 3회, 최근 중복 제거)은 미변경, 후속 결정.
- 배포: 서버(수신기) 먼저. 운영 서버의 배포 여부는 확인하지 않았다(2026-12-25). 미결: 시간대 표기(UTC 권장안), 합본 유지/대체, 시각 정밀도 정책.

## #1320 읽을 수 없는 일정 템플릿이 있어도 나머지 동기화 — 2026-12-25

- 공통 Dart(전 플랫폼): 이 기기에 저장된 일정 템플릿을 읽지 못하면 시간표·잊모기(#867)처럼 템플릿만 건너뛴다. 저장값은 그대로 두고, 완료 문구에 알리며, 다시 읽히면 다음 확인에서 합친다.
- 읽지 못하는 템플릿은 '올리지 못함'으로 본다. 그래서 로그아웃 때 백업되지 않았다는 경고가 나온다.
- #1578 위에 쌓은 브랜치다. 미확인: 실제 기기와 실제 Drive.

## #968 Android 보안 저장소 키 유실과 PIN 재설정 — 2026-11-19

- Android 플러그인: Keystore 키가 사라지면 새 키를 만들지 않고 `DailySecureStorageKeyLost` 오류를 낸다. 그 상태에서도 `delete`는 해당 값만, `deleteAll`은 데이터와 감싼 키를 함께 지운다(`third_party/flutter_secure_storage/DAILY_PATCH.md`).
- 잠금 화면(공통 Flutter 코드): 저장된 PIN을 읽을 수 없거나(키 유실) PIN 해시가 없으면 PIN 입력 대신 "기기 잠금으로 확인"과 연결된 Google·Apple 계정 확인을 보여 준다. 확인 뒤 새 PIN을 두 번 입력해야 풀리고, 키 유실일 때만 보안 저장소를 비운다. 앱 잠금 설정을 조용히 끄지 않는다.
- Android 백업: 기본 보안 저장소 파일 두 개를 백업 규칙에서 빼고, `DailyBackupAgent.onRestoreFinished`가 복원된 앱 잠금 설정 키를 지운다(`fullBackupOnly`라 자동 백업 내용은 그대로).
- Google 확인: 데스크톱은 `GoogleDriveAuthService.verifyAccount`가 저장된 Drive 세션을 지우거나 바꾸지 않는다. 모바일은 Google SDK 세션이 하나뿐이라 기존 계정 선택(`signIn(forceAccountSelection: true)`)을 쓴다.
- 미확인: Android 실기기·에뮬레이터의 실제 키 유실·백업 복원, iPhone·Mac·Windows 잠금 화면의 복구 버튼 실화면(같은 코드, 위젯 테스트만). 키 유실 오류는 Android에서만 나고, PIN 해시가 없을 때의 복구는 모든 플랫폼에 나온다.

## #1342 Siri의 다음 일정 — 2026-12-25

- `DailySiriDatabase.nextEvent`는 지금보다 뒤에 시작하는 사용자의 일정만 답한다. 진행 중인 일정과 공휴일은 넣지 않는다. 단축어와 Daily 시그널이 같은 함수를 쓴다.
- 실제 Siri 음성 답변은 iPhone·Mac에서 확인이 남아 있다.

## #1344 앱 안의 음성·AI 입력 제거 — 2026-12-25

- `lib/features/chat`, `signal_voice_service.dart`, Apple의 `DailySignalVoiceBridge`와 마이크·음성 인식 권한 설명을 지웠다. Siri·단축어(`DailySignalIntent`)는 그대로 쓴다.
- 설정의 `aiEnabled`, `blockSensitiveAi` 필드는 동기화 형식을 바꾸지 않으려고 남겼다. 저장된 Gemini 키는 업데이트 뒤 한 번 지운다.

## #1422 월간 위젯의 달 넘김 — 2026-12-25

- 위젯 자료에 `nextMonth`(`month`, `monthTitle`, `monthDays`)가 있다. 세 네이티브 rollover는 달이 바뀌면 이 값을 쓰고, 없으면 월간 위젯만 새로고침을 안내한다(Apple·Android는 `monthNeedsRefresh`).
- 완료 전환은 `nextMonth.monthDays`에도 적용해야 한다. iPhone·Mac 실제 위젯은 확인하지 않았다.

## iPhone Duo 지원 — 2026-11-18

- 배경화면: iPhone에 더 큰 내장 화면이 하나 더 있으면(Duo 안쪽 화면) iPad와 같은 세로·가로 겸용 정사각 캔버스를 안쪽 화면 해상도로 만들고, 바깥 화면이 더 좁아(세로 비율 0.687 대 0.704) 가장 좁은 내장 화면 비율로 크롭 폭을 정한다. `UIScreen.main`은 Duo에서 바깥(세로) 화면만 돌려주고, 안쪽 화면 잠금화면은 가로로 뜬다(시뮬레이터 확인). `ios/Runner/DailyWallpaper.swift` `DailyWallpaperStore.canvas`.
- 설정: 최상위 설정 메뉴만 내용 폭 720 이상에서 2열. 하위 설정 화면은 행 안 컨트롤 폭 때문에 1열 유지. 설정 본문에 좌우 안전 영역 여백 추가(Duo 카메라 줄 겹침 수정). 모든 플랫폼 공통 Flutter 코드라 Mac·Windows 넓은 창에서도 2열.
- 확인: iOS 27.2 Duo 시뮬레이터(`iOS-27-2-iPhone19-4` 런타임)에서 닫힘·펼침·반쯤 열림 확인. 실기기·배포 빌드, 실제 잠금화면에 적용된 Duo 배경 배치는 미확인. 좁은 화면 비율 보정(리뷰 반영)은 빌드만 확인하고 시뮬레이터 재확인은 못 했다.

## #1500 반복 일정의 D-day 알림은 다음 회차 기준 — 2026-12-25

- 반복 일정의 D-day 알림은 `nextRecurringDdayReminder`(`reminder_delivery_plan.dart`)가 기준일마다 아직 울리지 않은 가장 가까운 회차를 골라 예약한다. 제외·완료한 회차는 건너뛴다. iOS 64건 계산도 같은 함수를 쓴다.
- 이웃 회차와의 간격보다 짧은 기준일만 보낸다(사용자 결정): 매일은 당일만, 매주는 D-3·D-1·당일, 매월·매년은 모두. 간격은 제외한 날도 회차로 세고, 첫 회차는 다음 회차와의 간격을 쓴다. D+n은 다음 회차와의 간격을 본다.
- 기준일마다 한 건만 예약하고 회차가 지나면 앱을 켤 때 다음 회차로 넘어간다. 앱을 오래 켜 둔 경우는 #1435. 알림 대상은 일반 알림처럼 `eventId@시작`이라 위젯에서 완료하면 그 회차의 D-day 알림도 취소된다.
- 공통 Dart(전 플랫폼), 네이티브 변경 없음. 미확인: 실제 기기에서 알림이 오는 것.

## #851 제한 중 기준 버전 재확인 — 2026-11-19

- 제한이 걸린 동안에도 `UpdateRequirementController`가 기준 버전을 다시 묻는다: 앱 시작·복귀 때는 6시간 간격을 건너뛰고(같은 실행에서 5분에 한 번까지), 켜 둔 동안은 6시간마다. 기준 버전이 실행 버전 이하이면 제한을 풀고, 더 높은 버전이면 그 버전으로 바꾼다. 응답 없음·실패는 제한 유지.
- Play는 `updateNotAvailable`일 때 설치된 versionCode를 돌려줘 해제 신호로 쓴다(이전에는 실패와 같은 null). 확인: 단위 테스트만. 실기기에서 철회 릴리스 해제는 미확인.

## #1316 읽을 수 없는 Drive 문서만 건너뛰기 — 2026-12-25

- 공통 Dart(전 플랫폼): Drive의 설정·시간표·잊모기·일정 템플릿 파일 하나가 손상됐거나 이 버전이 모르는 값(새 학교 종류 등)이 있어도 일정과 나머지 문서는 복원·변경 확인·백업한다. 건너뛴 문서는 기기와 Drive 양쪽을 바꾸지 않고, 완료 문구에 이름을 알린다.
- 이 기기에서 바꾼 같은 문서는 '올리지 못함'으로 남는다. 변경 기준점을 옮기지 않으므로 파일이 고쳐지면 다음 확인에서 받는다. 네트워크·권한 오류는 전처럼 동기화 실패다.
- 손상된 파일을 앱이 스스로 고치거나 지우지는 않는다. #1320 위에 쌓은 브랜치다. 미확인: 실제 기기와 실제 Drive.

## #986 업데이트 제한을 스토어 배포 기준으로 — 2026-11-17

- Changes the #698 trigger only; blocked scope, 6 h interval, local storage,
  debug exemption and "lookup failure never restricts" are unchanged.
- Source per platform (`updateSourceFor`): iOS/macOS read App Store
  `itunes.apple.com/lookup?bundleId=com.littlebit0.daily&country=kr` (macOS adds
  `entity=macSoftware`; same bundle id in `macos/Runner/Configs/AppInfo.xcconfig`)
  and store `trackViewUrl` in `update.storeUrl` for the update button. Android
  uses Play In-App Updates (`in_app_update`, Android-only plugin): restricts only
  on `updateAvailable`, stores `availableVersionCode` and compares it with
  `PackageInfo.buildNumber`; a sideloaded build throws, so no restriction. The
  Android notice names no version. Windows/Linux keep GitHub and the installer.
- `update.requiredSource` records the feed. A stored value without it is a GitHub
  value from an older build: store platforms drop it, clear
  `update.lastCheckedAtMs` and ask the store right away.
- Siri (`DailySiriUpdateRequirement`) still compares `flutter.update.requiredVersion`
  with the app version; App Store values are semver, so it stays correct.
- Verified on macOS: analyze clean, full suite 3118 passed, Mac Debug and iOS
  simulator builds (Xcode 27.2 overrides; Mac xcodebuild needs absolute
  OBJROOT/SYMROOT), test apps updated in place. NOT verified: Play path on a real
  Play-installed Android device, Android build, App Store button on a release
  build (debug builds skip the check), Windows/Linux.

## #1317 동기화 종류별 자동 재시도 — 2026-12-25

- 공통 Dart(전 플랫폼): 자동 재시도의 횟수(2초·10초·30초, 최대 3번)와 타이머를 동기화 종류별로 따로 둔다. 오프라인으로 켜서 변경 확인의 재시도를 다 써도 그 뒤 실패한 일정 업로드는 다시 시도한다.
- 나중에 고친 일정만 올린 동기화가 성공해도, 먼저 실패한 일정의 기다리는 재시도는 남는다. 동기화는 전처럼 한 번에 하나만 돈다.
- #1319 위에 쌓은 브랜치다. 미확인: 실제 네트워크 단절과 실제 기기.

## #1254 LMS 실패 사유 코드 — 2026-11-30

- 서버로 가는 LMS 실패 사유 목록과 지점 표: `docs/LMS_FAILURE_CAUSES.md`
  (`LmsLoginFailure`가 기준). #1255 화면 문구는 이 이름에 붙인다. 배포는 수신기
  허용 목록 먼저, 앱 나중. iOS·macOS·Android·Windows 실기기 로그인 실패 확인은 미수행.

## #1349 여러 날 종일 반복의 길이는 날짜 수로 — 2026-12-25

- 회차 완료·이동, 반복 편집, '전체 반복' 이동, 위젯 완료 대상이 모두 `calendarEventEndForStart`로 끝을 구한다. 종일 일정은 날짜 수, 시간이 있는 일정은 흐른 시간을 유지한다. 끝을 구할 때 `startAt.add(duration)`을 새로 쓰지 않는다.
- Siri(`DailySiriIntents.swift`)도 회차를 펼칠 때와 그 회차만 옮길 때 같은 규칙을 쓴다. Android·Windows·Apple 위젯은 일정을 저장하지 않아 바꾸지 않았다.
- 이미 하루 짧아진 일정은 원래 길이를 알 수 없어 고치지 않는다. 미확인: 실제 기기, 음성으로 부른 Siri.

## #838 LMS 학교 설정 목록과 6개 대학 추가 — 2026-11-12

- LMS support is one list: `LmsSchool.all` (`lib/core/lms/lms_school.dart`).
  Rows: smu (SSO), jnu, changwon, jnue, kyonggi, mokpo, gachon (own
  `POST /login/index.php` form only). The login script takes these values as
  arguments; it has no per-school branch.
- `DailyLmsCookieStore.hosts` (iOS and macOS Swift) must list the same hosts;
  `test/core/lms/lms_school_test.dart` checks it. Windows/Android have no
  native host list.
- No per-school remote switch exists. Withdrawing a school (e.g. Gachon, whose
  2026-11-06 notice forbids entering school accounts into outside services)
  means deleting its row and host and releasing; the #698 update-required
  restriction then stops LMS refresh on older release builds.
- Chinju NUE is excluded: it has no `timetableUniversity` id.
- Live login was not run for any school in this change. The six new schools
  were checked against their public login pages only. Not built or run on
  Windows/Android.

## #1321 끊긴 연결 재시도와 오류 문구 — 2026-12-25

- 공통 Dart(전 플랫폼): 자동으로 다시 시도할지를 오류 문구가 아니라 종류로 정한다. `GoogleDriveSyncException.retryable`(서버 불안정·요청 과다·동시 변경), 로그인 오류의 `timedOut`, 연결 오류(`isNetworkError`: 응답 전 끊김·TLS·소켓·시간 초과)만 다시 시도한다. 새 동기화 오류를 추가할 때 다시 해 볼 만하면 `retryable: true`를 준다.
- 상태 오류와 설정 화면은 모르는 오류의 원문(요청 주소·일정 ID·영문 예외 이름) 대신 정해진 문구를 보여 준다. 오류 보고에는 전처럼 원래 오류가 간다.
- #1317 위에 쌓은 브랜치다. 미확인: 실제 연결을 끊은 확인과 실제 기기.

## #829 앱 시작 LMS 자동 재로그인 — 2026-11-10

- Startup LMS refresh (`_refreshAcademicCalendarsImpl`) runs only when
  `lifecycleState == resumed`; `null` no longer counts as foreground. A refresh
  that skipped LMS reruns after the resumed path joins it.
- `_tryAutomaticLogin`: a `hostUnavailable` failure (nothing submitted) no
  longer consumes the per-process attempt. Rejection pause, the one-attempt
  limit and manual re-login are unchanged.
- Shared Dart only. Not verified on iPhone/Mac devices or the real school SSO;
  confirm desktop/Android still deliver `resumed` at launch.

## #1347 회차가 남지 않은 반복 원본은 삭제 — 2026-12-25

- '이후 일정' 이동·편집·삭제는 `recurringSeriesBefore`(`recurring_event_edit.dart`)로 앞쪽에 회차가 남는지 본다. 남지 않으면(첫 회차, 또는 앞쪽이 모두 제외) 원본을 같은 트랜잭션에서 삭제 표시하고, 알림·알람·Drive 삭제는 일정 삭제와 같은 후속 처리 기록으로 재시도한다.
- 다른 기기가 그 삭제를 받기 전에 원본을 고쳤어도, 새 반복 일정이 있으면 원본은 되살아나지 않는다(`_ranEmpty`, `docs/SYNC_MERGE_RULES.md`). Drive 형식은 그대로다.
- 공통 Dart(전 플랫폼). Siri에는 '이후 일정'이 없어 바꾸지 않았다.
- 전에 저장된 빈 원본은 자동으로 지우지 않는다(사용자 결정). 미확인: 실제 앱의 끌기, 실제 Drive.

## #819 구버전 편집 뒤 여러 알람 보존 — 2026-11-09

- User decision: narrows the #798 rule "a 4.1.0 edit overwrites with its
  single alarm". A file without `showOvernightOnFollowingDays` (4.1.0-or-older
  writer) whose alarm on/off, `alarmMinutesBefore` and `alarmCustomAt` equal
  this device's earliest trigger keeps this device's alarm lists and re-uploads
  them (`_withUnchangedLegacyAlarmLists`, `_DownloadedEvent.withLocalLegacyFields`,
  used by restore and by the backup conflict check). A changed or disabled
  single alarm still overwrites as before.
- No Drive key, fingerprint or schema change. Dart-only; no native Drive code.
- Limit: recovery needs a 4.1.1+ device that still holds the list locally.
- Not verified on devices or production Drive; test apps not updated.

## #1440 완료한 일정을 반복으로 바꾸면 그날만 완료 — 2026-12-25

- 완료한 단일 일정의 편집에서 반복을 켜면 `splitCompletedDay`(`recurring_event_edit.dart`)가 나눈다. 원본은 미완료 반복이 되고, 끝낸 날은 회차 완료와 같은 ID 규칙의 완료 일정으로 같은 트랜잭션에서 저장한다. 반복에 그날이 들어 있으면 제외 날짜로 넣는다.
- 날짜까지 바꿨으면 끝낸 날의 일정은 예전 내용과 시각 그대로 남긴다. 반복 회차가 그날 하나뿐이면 나누지 않는다. '전체 반복' 수정의 완료 상태(#165)와 `RecurrenceExpander`는 그대로다.
- 공통 Dart(전 플랫폼). Siri와 `duet-mcp`는 단일 일정을 반복으로 바꾸는 기능이 없다. 이미 모두 완료로 저장된 반복은 고치지 않는다. 미확인: 실제 기기의 알림 도착.

## #802 요일 지정 주간 반복의 주를 시작일 요일부터 — 2026-11-09

- User decision: weekly rules with BYDAY (any interval, incl. BYSETPOS) group
  weeks from the DTSTART weekday, not Monday (RFC WKST default). Each weekday
  repeats exactly 7*interval days after its first date. Display setting
  `weekStartsOnMonday` is unrelated.
- Changed: Dart `_detailedStarts` (recurrence_expander.dart) and Swift
  `detailedOccurrenceStarts` (apple_siri, Siri/wallpaper); shared fixture
  `test/fixtures/recurrence_detail_cases.json` (weekly BYSETPOS case updated,
  biweekly/triweekly cases added). No Kotlin/C++ expander exists.
- Import: `recurrenceFromRrule(raw, startAt:)` accepts interval>1 weekly rules
  whose WKST is MO/absent or equals the start weekday; other WKST stays raw.
  Imported MO-week multi-day rules now expand from the start weekday, which can
  differ from the source calendar (accepted by the user).
- Format change (user-approved after Codex P2 on PR #807): optional
  `RecurrenceRule.weekStart` stored as `"weekStart": "MO".."SU"` inside the
  existing details JSON (`recurrence_details` column, Drive v2
  `recurrenceDetails` value). No schema bump, no new top-level Drive key.
  Set only by `recurrenceRuleForMovedFuture` when a weekly BYDAY series is
  split from an occurrence whose weekday differs from the kept week start;
  whole-series moves rotate it. Old clients ignore it (Monday weeks) and drop
  it when they rewrite the event, so release all platforms together.
- No export path (ics/EventKit write) exists, so no WKST is written anywhere.

## #1332 업데이트 사본 정리 — 2026-12-25

- `Daily Migration Backups`에는 사본 하나만 둔다: 업데이트를 시도한 뒤에는 이번 사본, 평소 시작 때는 30일이 안 된 최신 사본. 이름이 `daily-before-todo-*`가 아닌 파일은 건드리지 않는다.
- 로그아웃·초기화·탈퇴 때는 `clearDeviceSecretsAndLogs`가 폴더째 지우고, 실패하면 기존 정리 표시로 다음 시작에 다시 지운다. 이 폴더에 새 종류의 파일을 두면 함께 지워진다.
- 남은 확인: Windows·Linux·macOS·iOS·Android 실기의 폴더 위치.

## #1553 연동 해지 안내 — 2026-12-25

- 연동을 해지하면 LMS 일정, 대학 설정, 시간표 화면, 템플릿이 같은 계정을 다시 연결할 때까지 숨는다. 계정별로 나누는 자료를 더하거나 빼면 해지 확인 창과 완료 문구, `AcademicFeatureGate`의 안내도 고친다.

## #1434 PIN 자릿수 다시 읽기 — 2026-12-25

- 잠금 화면은 잠길 때마다 PIN 자릿수를 비우고 다시 읽는다. 읽기 전이나 읽기 실패 때는 자릿수를 모를 때의 지연 확인을 쓴다. 잠기는 순간의 읽기 실패는 화면에 알리지 않는다.

## #791 자정 넘김 일정의 다음 날 표시를 일정마다 — 2026-11-08

- Format change (user-approved): `CalendarEvent.showOvernightOnFollowingDays`
  (default on) in SQLite column `show_overnight_on_following_days` (schema 14),
  Drive v2 event key `showOvernightOnFollowingDays` (always written), template
  key of the same name (written only when off). Release with all platforms.
- Removed the app-wide setting (#696) from Settings and the settings sync doc.
  Its local pref is read only to seed existing rows on the upgrade to schema 14
  (`AppDatabase.repairEventSchema`, both Drift `onUpgrade` and
  `TodoDatabaseMigrationService`, whose additive gate is now `<= 14`).
- Old files without the key read as on; a newer edit from a 4.1.0 writer keeps
  the local value and re-uploads (`_DownloadedEvent.overnightDisplayKnown`).
- Rule: `calendarEventListedOnDay` (no parameter). Widgets via
  `CalendarWidgetService._eventsByDay`; iOS wallpaper via
  `DailyWallpaperEvent.displayEnd`. Siri answers by real interval (unchanged).
- Not verified on devices; test apps not updated (main session).

## #1538 로그아웃 상태에서 만든 템플릿 합치기 — 2026-12-25

- 계정 없이 저장한 일정 템플릿은 빈 이메일 칸에 있다. 계정을 연결할 때(`saveGoogleAccount`)와 앱을 켤 때 `adoptSignedOutTemplates()`가 그 계정으로 합치고 올릴 것으로 표시한다. 합치기와 빈 칸 비우기는 한 번의 저장으로 끝난다.
- 다른 계정의 칸은 합치지 않는다. 로그아웃 전 확인은 지금 계정이 아닌 칸에 아직 올리지 못한 템플릿이 있어도 백업되지 않았다고 알린다.

## #1537 손상되거나 없어진 저장 파일 — 2026-12-25

- 시작할 때 저장 파일 문제는 `TodoMigrationFailure`(손상, 사용 중, 그 밖)로 나눈다. 새 파일은 손상일 때 사용자가 확인한 뒤에만 만들고, 손상된 파일은 `Daily Migration Backups/daily-damaged-<시각>.sqlite`로 옮긴다.
- 저장 파일이나 일정 표가 없으면 Drive 변경 커서를 지워 전체를 다시 받는다. 온전한 빈 파일에서는 지우지 않는다. 새 파일을 만들 때도 커서를 먼저 지운다.

## #1516 분류 이름을 바꿔도 ID 유지 — 2026-12-25

- 직접 만든 분류의 이름을 바꾸면 ID는 처음 이름의 것을 그대로 쓴다. 이름에서 만든 해시와 저장된 ID가 다를 수 있으니, 이름으로 분류를 찾을 때는 ID를 계산하지 말고 저장된 분류 목록에서 찾는다.
- 새 분류의 ID는 `EventCategory.custom(existing: …)`만 정한다. 옛 이름을 다시 쓰면 `_2`가 붙는다. 다른 분류와 같은 이름으로 바꾸면 그 분류로 합치며 일정, LMS 분류, 템플릿을 모두 옮긴다.

## #787 동기화 고정 대기 제거·문서 부트스트랩 저장·단계별 계측 — 2026-11-08

- 백업 뒤 고정 3초 대기(`backupRestoreDelay`) 삭제. 2.0.1(`be38f04d2`)에 근거 기록 없이 들어왔고, 뒤의 읽기(변경 목록·전체 복원)는 방금 올린 자기 파일이 늦게 보여도 병합·재업로드로 처리됨.
- 시간표·잊모기·템플릿·학사 설정 부트스트랩: 앱 세션(메모리)마다 → 계정별 기기 저장 1회(`driveDocumentsBootstrapped`). 이후에는 변경 목록에 파일이 있을 때만 받음. 초기화 시 토큰과 함께 지움.
- `sync_succeeded`/`sync_failed`에 선택 필드 `backupMs`·`changesMs`·`downloadMs`·`applyMs`(0~120000). 앱 검증기와 `tool/analytics_receiver.py` 함께 갱신. 수신기를 먼저 배포해야 새 필드가 거부되지 않음.
- Dart 공통 코드만 변경, 네이티브 대응 없음. 실제 기기 동기화 시간은 측정하지 않음.

## #1413 탈퇴 중 로그아웃 실패 — 2026-12-25

- 탈퇴와 로그아웃은 `AccountRemovalService._signOutProviders`를 함께 쓴다. Google·Apple 로그아웃이 실패해도 탈퇴를 끝내고 기록을 지운다. 학교 로그인 정보와 Siri 기록의 정리 표시는 자료를 지우기 전에 남는다.

## #1458 수업 수정 창은 바꾼 항목만 저장 — 2026-12-25

- 수업 수정 창은 열 때의 값과 다른 항목만 저장하고, 나머지는 저장하는 순간의 `TimetableStore` 값을 쓴다. 수업 시간은 ID로 하나씩 비교한다(`_mergedMeetings`).
- 창을 여는 쪽은 오래된 사본이 아니라 `store.classes`의 최신 수업을 넘긴다. 수정 창에 항목을 더하면 이 비교에도 넣는다.

## #771 시간표 강의 방식 변경을 캘린더에 표시 — 2026-11-07

- Changed (shared Dart, all platforms): a timetable meeting whose dated mode
  (`overrides`) differs from `defaultMode` is shown as '강의명 + 방식'
  (`context.tr(lectureModeLabel(...))`, e.g. '자료구조 휴강') in the month grid,
  week/day list views and every `EventDetailsPanel` (day sheet, side panel,
  day list). Render-only projections from
  `lib/features/timetable/presentation/timetable_schedule.dart`
  (`LectureModeChanges`, `withLectureModeChanges`, id `timetable/...`,
  `readOnly` + `systemEvent`); never stored, synced, notified or searched.
- Schedule (time) layout: `TimetableSchedule` keeps one block per occurrence;
  changed occurrences, including 휴강/영상 that used to be hidden, now show with
  the mode in the title. Unchanged class blocks are as before.
- Hidden while a search query is active or D-day-only is on
  (`lectureModeChangesShown`), in list and schedule layouts alike (schedule
  then draws plain class blocks as before). Tapping a projection row in a day panel opens
  `showClassOccurrence` (update-required gated); projection taps in month/week
  grids select the date as before. Drop indices count the displayed projection
  rows; saved manual orders skip them (`_storedOrderKeys`).
- Verified: analyze, `test/features/timetable/lecture_mode_calendar_test.dart`,
  full `flutter test` (see PR). Not verified on devices; test apps not updated
  (deferred).

## #1431 받은 일정으로 브리핑 갱신 — 2026-12-26

- 동기화가 끝날 때 `_updateBriefing()`이 `_briefingOutdated`를 보고 한 번만 브리핑을 다시 예약합니다. 이 값은 받은 변경의 뒤처리인 `_applyRestoredEventSideEffects`가 켭니다(업로드하면서 합친 변경 포함). 그 함수를 거치지 않고 저장된 일정을 바꾸는 새 동기화 경로는 직접 켜야 합니다. 실패해도 동기화는 성공이고, 이 표시는 메모리에만 있습니다.

## #1417 전체 재예약은 한 함수로 — 2026-12-25

- 전체 재예약은 `reconcileEventSchedules`(`lib/core/notifications/event_schedule_reconciliation.dart`)만 쓴다. 일정마다 예약한 뒤 저장소를 다시 읽어, 그사이 지우거나 고친 일정은 지금 값으로 다시 맞춘다. 반복문을 따로 만들지 않는다.
- 한 일정이 실패하면 `stageEventScheduleRetry`로 후속 기록(`eventFollowUps.v1`)에 알림·알람 단계만 더한다. 저장이 남긴 단계는 지우지 않는다. 저장이 알람을 바꿔야 하는 경우가 아니면 `reconcileAlarm`을 켜서, 다시 시도할 때 울리거나 미룬 알람을 지우지 않는다.
- 앱 화면까지 띄우는 알림 테스트는 `test/support/notification_app_harness.dart`를 쓴다.

## #1435 앱을 켜 둔 채로도 알림을 계속 채움 — 2026-12-25

- 반복 알림(8회)과 아침 브리핑(14일)은 `CalendarClockScope`의 날짜가 바뀔 때 `_AppHomeState.didChangeDependencies`에서 다시 채웁니다. 자정 타이머와 앱 복귀가 같은 신호라 하루 한 번이며, 따로 타이머를 두지 않습니다.
- 앱의 오늘 날짜를 바꾸는 테스트는 `calendarNowProvider`를 바꿉니다(`NotificationAppHarness.clockOffset`).

## #1479 전체 화면 권한만 꺼져도 기존 알람 유지 — 2026-12-25

- Android `authorizationState`의 `fullScreenOff`는 전체 화면 권한만 없는 상태입니다. 화면에는 `notDetermined`로 보이고, 이미 알람이 있는 일정만 `DailyAlarmScheduler.update`가 새 내용으로 다시 예약합니다. 새 알람은 모든 권한이 필요합니다.

## #91 Automatic error reports — 2026-11-05

- Client: `lib/core/support/error_report_service.dart` (on by default, Settings >
  Privacy toggle, Google login required to send, offline queue 20/7 days,
  6h per fingerprint, 10/day, non-fatal after 3 repeats, debug never sends).
  Hooks: `FlutterError.onError` (non-fatal), `PlatformDispatcher.onError`
  (fatal), every failed Drive sync run via `GoogleDriveSyncService.onSyncFailure`
  except auth/cancel (non-fatal). LMS-specific failures and
  native crashes are not hooked.
- Receiver: `/v1/error-reports` in `tool/analytics_receiver.py`
  (`ErrorReportStore`). Not published to GitHub (user decision 2026-11-07):
  stored privately like analytics in `error-reports-state.sqlite` +
  `error-reports-YYYY-MM-DD.json` per fingerprint/day with counts and build/OS
  environments, 90-day retention, Google token verified but no account stored.
- Issue flow (user intent, 2026-11-07): app -> receiver ->
  `/mnt/storage/daily-analytics/error-reports-YYYY-MM-DD.json` on the Ubuntu host
  -> Claude reads the file, checks it and writes the GitHub issue. The receiver
  never creates issues. No download endpoint and no Claude SSH access (as of
  2026-10-13): the user copies or pastes the file. Each report has fingerprint,
  first/last time, occurrences, build/OS environments, masked message and stack;
  format in docs/ANALYTICS_DEPLOYMENT.md "From stored reports to GitHub issues".
- Manual bug reports (user decision 2026-11-07) are no longer GitHub issues:
  `BugReportStore` keeps masked text + environment + verified contact email in
  `bug-reports-state.sqlite` and `bug-reports-YYYY-MM-DD.json` (0600, 90 days);
  the app shows a report ID. Legacy `bug-report-contacts/`/`bug-report-requests/`
  are only expired (365 days). `DAILY_GITHUB_TOKEN` is no longer used anywhere;
  the host's `~/.config/daily/bug-report.env` can be removed and the token revoked.
  Whether the Ubuntu host already runs this version was not checked (as of
  2026-12-25); the user can compare it with `tool/analytics_receiver.py` and
  redeploy as in docs/ANALYTICS_DEPLOYMENT.md.
- Shared Dart code: Mac/iPhone/Windows/Android behavior identical; no device
  verification done.

## #1572 받은 일정의 알림은 한 묶음으로 — 2026-12-25

- `importBatch`(가져오기·LMS)는 모두 저장한 뒤, Drive 복원은 병합 뒤에 `runNotificationReconciliation` 하나로 알림을 예약한다. 일정마다 예약하면 전체 목록을 매번 다시 읽는다.
- 예약 직전에 `findById`로 다시 읽어 그 사이의 삭제·이동·완료를 지킨다. 테스트: `test/core/notifications/batch_follow_up_test.dart`.

## #1410 알림 번호표는 풀어 둔 값을 함께 쓴다 — 2026-12-25

- 알림 번호표·폐기 목록·예약 대상 표는 저장된 글자가 바뀔 때만 다시 푼다(`SettingsRepository._decodedTable`). 돌려받은 표를 직접 고치지 말고 새 표를 만들어 저장한다.
- iOS의 64개 한도는 기기에 예약된 ID를 한 번 받아 그 안에 있는 것만 취소한다. ID 목록을 못 받으면 예전처럼 모두 취소한다.
- 지운 일정의 번호와 폐기 기록은 아직 지우지 않는다. 번호를 다시 쓰면 다른 일정의 알림을 지울 수 있어 따로 설계해야 한다.

## #1412 알림·알람 권한은 필요할 때만 요청 — 2026-12-25

- `NotificationService.initialize()`는 준비만 하고 권한을 묻지 않습니다. 묻는 곳은 온보딩의 허용 버튼, 설정의 아침 브리핑 켜기, LMS 설정의 과제 마감 알림 켜기, 알림·알람이 있는 일정 저장(`EventCommandService._askForPermissions`)이며 모두 `askForNotificationPermissionProvider`를 씁니다. 시작·동기화·가져오기에서는 부르지 마세요.
- 새로 허용되면 `notificationPermissionGrantsProvider`가 바뀌고 홈 화면이 전체를 다시 예약합니다. 권한 창에 머문 시간은 15초 제한 밖입니다.
- Android의 정확한 알람·전체 화면 설정 화면은 `openSettings: true`일 때만 엽니다. macOS 네이티브의 `initialize`는 권한 요청입니다.

## #1351 위젯에서 완료하면 시스템 알람도 취소 — 2026-12-25

- Android 위젯은 `DailyAlarmScheduler.cancel`, macOS 위젯은 `alarmIdentifiers`로 그 일정의 알람 요청을 지웁니다. macOS 알람 식별자(`daily-event-alarm-`, `dailyAlarmEventId`)는 `MainFlutterWindow.swift`와 `DailyWidgets.swift`가 같아야 합니다.
- iOS 위젯은 알람이 있는 일정(스냅샷 행의 `alarm: true`)을 완료할 때만 `DailyCompleteAlarmEventIntent`를 씁니다. AlarmKit 알람은 앱의 것이라, Apple 문서대로 앱 프로세스에서 실행되는 `LiveActivityIntent`로 앱을 화면에 띄우지 않고 취소합니다. 그래서 `apple_widgets/DailyWidgetCompletion.swift`는 위젯 확장과 iOS 앱 대상이 모두 컴파일해야 합니다. 알람 번호 기록은 `DailyAlarmMetadata.swift`의 `DailyAlarmRecords`가 맡습니다.
- 이 인텐트가 위젯 프로세스에서 실행되면 알람 번호 기록을 읽지 못해 완료만 대기열에 남고, 알람은 앱이 완료를 적용할 때 취소됩니다. 실제 iPhone에서 앱을 강제 종료한 뒤의 동작은 확인하지 못했습니다.
- 완료가 남지 않은 일정은 `restoreRemindersAfterWidgetCompletions`가 알림과 함께 알람도 되돌립니다.

## #695 잊모기 (dateless quick to-do tab) — 2026-11-05

- Changed (shared Dart, all platforms): new `lib/features/imogi/`. Items live in
  `ImogiStore` (SharedPreferences `daily.imogi.v1`, offline-first) and sync as a
  separate Drive AppData document `daily-sync-v2-imogi.json` (`type: imogi`), one
  LWW register per item reusing `TimetableSyncValue`; deletion is a null-value
  tombstone and merges never drop items missing remotely. It is never written to
  the event DB, so calendar views never show it. In `GoogleDriveSyncService` the
  existing `includeTimetable` request flag covers the separate documents
  (timetable, #728 event templates, imogi via `_documentsPending`); each backs
  up only when it has pending changes.
  `resetAll` clears it locally (no cloud tombstones), like the timetable.
- UI: a 7th item in the mobile bottom bar (6th segment in the legacy bar) and a
  desktop toolbar button; `ImogiTabIcon` shows an in-app Material `Badge` of the
  open count (hidden at 0, `99+` above 99), never an OS / app-icon badge.
  "일정으로 전환" opens `EventEditorDialog` (new `initialTitle` / `initialMemo`),
  creates one event and keeps the item as completed (restorable).
- Not done (follow-up): optional repeat reminder notifications.
- Verified: see PR. NOT verified: Mac/iPhone/Android/Windows devices, small
  screens with large text, dark mode on device.

## #1352 여러 일정을 지운 뒤 브리핑·위젯은 한 번만 — 2026-12-26

- `retryPendingFollowUps`는 알림·알람·동기화를 일정별로 처리하고, 브리핑과 위젯은 모든 기록에 한 번만 실행한 뒤 `completeEventFollowUpStages`로 한꺼번에 표시합니다. 새 후속 단계를 넣을 때는 일정별인지 공통인지 먼저 정하세요.

## #1411 설정이 바뀐 뒤의 재예약 — 2026-12-25

- 종일 알림 시각·D-day·LMS 마감 알림·언어가 바뀌면 `daily_app.dart`의 `appSettingsProvider` 리스너 한 곳에서만 전체 재예약을 부른다. 설정 화면이나 Drive 복원 쪽에서 따로 부르면 두 번 돈다.
- 아침 브리핑의 켜기·시각은 바꾼 쪽(설정 화면, Drive 복원)이 예약하고, 언어가 바뀐 경우만 리스너가 다시 예약한다.

## #1573 로그아웃 때 알림을 한 번에 취소 — 2026-12-25

- `LocalNotificationService.cancelAllReminders`가 일정·브리핑 알림만 한 번에 지웁니다. iOS·macOS는 `daily/native_notifications`의 `cancelReminders`(식별자가 정수인 것만), Android는 예약 전체와 `daily_reminders` 채널의 표시된 알림입니다. 새 알림 종류를 만들 때 정수 식별자나 이 채널을 쓰면 로그아웃 때 함께 지워집니다.
- 남은 정리는 `_DeviceCleanupRetry`가 어느 화면에서든 `resumeCleanup()`으로 이어 갑니다. 취소 경로는 `_prepare()`만 부르고 권한을 묻지 않습니다.

## #694 Day sheet long-drag dismiss — 2026-11-05

- Changed (shared Dart, iOS/Android only): the day sheet in
  `month_calendar_page.dart` uses `minChildSize: 0`, snap stages 0.4/0.68/0.96
  and closes at size 0. `DaySheetDragDismissListener`
  (`lib/features/events/presentation/day_sheet_drag_release.dart`) overrides the
  release: closes on travel >= 0.4 of sheet height, travel >= 0.3 at >= 2
  heights/s, or below the small stage by >= 0.12 / at >= 1.2 heights/s; other
  releases below 0.4 return to 0.4; short drags keep stage snapping. List-only
  scrolls, event drags and multi-touch are ignored. Reduced motion jumps.
- macOS/Windows/web keep the old 0.4 minimum with no drag close.
- Verified: analyze, full `flutter test`. Not verified: real iPhone/Android touch
  feel, test apps not updated (deferred by user).

## #1409 놓친 사전 알림은 시작 시각에 한 번만 — 2026-12-25

- 지난 사전 알림을 일정 시작으로 옮기는 판단은 `movesPassedReminderToStart` 한 곳입니다. 정시 알림이 있거나 이미 울린 것은 옮기지 않고, 한 일정(회차)에서 하나만 옮깁니다. 즉시·예약·iOS 한도 계산이 모두 이 함수를 써야 합니다.
- `notificationTargets.v1`의 세 번째 값은 기록을 남겨 둘 시각(일정 시작)입니다. 지난 기록은 "울렸음"으로 읽으므로, 울리기 전에 취소한 알림은 `forgetNotificationTargets`로 지워야 합니다.

## #1481 Linux 알림 예약은 한 프로세스로 — 2026-12-25

- `runNotificationReconciliation` 안에서는 Linux 도우미를 `batch`로 한 번만 띄우고, 한 줄에 하나씩 표준 입력으로 보내 건마다 `ok`/`error`를 받습니다. 도우미가 죽으면 남은 것은 예전처럼 하나씩 실행합니다. 앱과 도우미는 같은 .deb에 들어 있어 버전이 함께 바뀝니다.

## #697 Event templates with one-tap quick add — 2026-11-05

- Changed (shared Dart, all platforms): `EventTemplate` stores a single,
  non-repeating preset as wall-clock offsets (start minutes, end day offset, end
  minutes, all-day day span) plus title, memo, location, URL, category id,
  reminders, D-day, alarm and all-day alarm time. Never copied: ids, LMS/account
  source, history, completion, weather, recurrence. Applying it on a date uses
  local constructors, so DST and midnight crossing keep wall-clock times.
- Storage: `EventTemplateStore` (`eventTemplates.v1`) keeps one bucket per Google
  account email ('' when signed out); each template is an LWW register
  (`template/<id>`, null = deletion) plus an `order` register. Drive file
  `daily-sync-v2-templates.json` (`schemaVersion` 2, `type` `eventTemplates`),
  uploaded/restored with the timetable document flows (`_documentsPending`),
  bootstrapped once per account session and picked up from the change feed.
  The name must not start with `daily-sync-v2-event-`.
- UI: the create-event editor shows "빠른 추가" chips (favorites first); one tap
  builds the event on the editor's date and saves through
  `EventCommandService.create`; the dialog closes and shows a snackbar only after
  the save succeeds, ignores taps while saving, and stays open with the reason
  when the category was deleted, the alarm is unavailable or an update is
  required. "템플릿으로 저장" in the create/edit editor; Settings > 일정 템플릿
  lists, favorites, renames, edits (editor `templateMode`), deletes, reorders.
- Verified (macOS host): `flutter analyze` clean; tests in test/core/sync,
  test/features/{events,settings,calendar}, test/core/{settings,localization},
  test/app and widget_test passed, including `event_template_test.dart` under
  TZ=America/New_York.
- NOT verified: app builds and any device run (test app update deferred by the
  user). Mac/iPhone acceptance: create a template, quick add on another date,
  restore on a second device with the same account, and confirm a different
  account does not see it.

## #1442 종일 스위치를 바꿔도 일정 기간 유지 — 2026-12-25

- 편집 창에서 종일을 켜면 자정에 끝나는 일정의 종료일을 하루 앞당겨 보여 주고, 끄면 되돌려요(`_setAllDay`). 종일 일정의 시각 기본값은 새 일정과 같은 9시·10시예요.
- Dart 공용 화면이라 네 플랫폼이 같아요. 실제 기기 확인은 남아 있어요.

## #1551 앞 일정 저장이 늦어도 지금 끄는 일정의 표시를 지우지 않음 — 2026-12-25

- 끌기 종료 콜백은 저장이 끝난 뒤에 와요. 그 사이 다른 일정을 끌 수 있으니 전역·화면의 끌기 상태는 "끝난 일정 == 지금 끄는 일정"일 때만 지워요.
- 달력 화면 전체를 띄우는 테스트는 `test/support/calendar_page_harness.dart`를 써요(저장 지연은 `events.held`).
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #1366 닫히는 중인 하루 시트와 새 시트를 나눔 — 2026-12-25

- 하루 시트의 `DraggableScrollableController`와 `_daySheetSurfaceKey`는 시트마다 새로 만들어요. `controller.closed`는 닫히는 애니메이션보다 먼저 끝나므로 정리는 `_DaySheetScope.dispose`에서 해요.
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #1490 자정 직전 일정이 스케줄 보기에서 잘리지 않게 함 — 2026-12-25

- 시간표 블록은 자정 아래로 넘치지 않게 당겨 그려요. 겹침 계산은 `drawnStartMinute`/`drawnEndMinute`를, 저장하는 시각은 실제 `startMinute`를 써요.
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #698 / PR #699 Update-required restriction — 2026-11-01

- Changed (shared Dart, all platforms, plus iOS/macOS Siri Swift): once a newer
  GitHub release is found, this build only lets the user view events. Detection:
  `UpdateRequirementController` asks `releases/latest` every 6 h counted from the
  last answered check (30 s lookup timeout) and keeps `update.requiredVersion` in
  SharedPreferences only (never in Drive settings); it clears when the running
  build is new enough. Debug builds are exempt; Windows installer preparation on
  detection is unchanged.
- Blocked while required: timetable tab and settings, academic management /
  profile / calendar and LMS connection screens (also routes already open), event
  create / edit / delete / complete / drag / range editor, category edits that
  rewrite events, calendar import, LMS and academic auto refresh, Siri add / update
  / delete (read intents stay). Widget completion requests stay queued
  unacknowledged and apply after the update.
- Enforcement: screens re-check after every await and dialog;
  `EventCommandService(blocked:)` refuses each write just before it happens, also
  inside atomic resolvers. `importBatch` separates `writable()` (block + account,
  before a write) from `current()` (account only, after it), so an event already
  saved still gets its reminder, alarm and upload; academic, LMS and import callers
  pass `isCurrent` without the block. Academic baselines and pending removals of
  saved rows are still persisted.
- Native: `DailySiriUpdateRequirement` (`apple_siri/DailySiriIntents.swift`) reads
  UserDefaults `flutter.update.requiredVersion`, compares it with
  `CFBundleShortVersionString` like `isNewerVersion`, and `DailySiriDatabase`
  `add` / `requireEditable` / `update` / `delete` throw `updateRequired`. DEBUG is
  exempt. Android Kotlin alarm and widget code was searched, not audited for event
  writes.
- Verified (macOS host): `flutter analyze` clean, full suite 2201 passed, remote CI
  (analyze + test, Apple LMS session tests, Android debug, Windows debug) passed on
  e7103722e, `tool/tests/test_siri_occurrence_mutation.py` passes with the new
  update check, Codex review of e7103722e found nothing.
- NOT verified: macOS / iOS app builds and `RunnerTests` (this host's CocoaPods
  1.12.1 makes Xcode reject the Pods deployment targets, so
  `testSiriUpdateRequirementComparesVersionsLikeFlutter` never ran), real devices,
  and the SSO popup removal in `LmsLoginPage` on iOS / macOS.
- Remaining Mac/iPhone acceptance: (1) build both with working Pods and run
  `RunnerTests`; (2) set `flutter.update.requiredVersion` above the app version:
  Siri add / update / delete are refused with the update message, lookups still
  work, and all work again after updating; (3) with the requirement on, timetable /
  academic / LMS screens show the update notice, event editing is refused and
  viewing still works; (4) a widget completion tapped meanwhile stays pending and
  applies after the update.
- PR #699 was merged on 2026-11-01, so releases after that date contain it.

## #1441 템플릿 저장 중 창 닫기 막기 — 2026-12-25

- 저장이 끝난 뒤 창을 닫을 때는 `closeOwnRoute`(`lib/core/widgets/close_own_route.dart`)를 써요. `mounted`는 닫히는 중에도 참이라, 바로 `pop`하면 아래 화면까지 닫혀요.
- 저장 중에는 `PopScope(canPop: false)`로 닫기를 막아요. 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #1364 일정을 옮겨도 직접 정한 순서를 지킴 — 2026-12-25

- 일정을 옮긴 뒤 순서 저장(`_saveCalendarManualOrderAfterDrop`)은 정한 순서가 있는 날짜만 고쳐요. 시간표의 시각 끌기는 `createsTargetOrder: false`로 순서를 새로 만들지 않아요.
- 보이지 않는 일정의 순서 키는 `calendarOrderKeepingHidden`으로 앞 일정 뒤에 다시 끼워 넣어요. 저장할 때 지우면 안 돼요.
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #1367 검색 결과의 반복 일정을 다음 회차 날짜로 보여 줌 — 2026-12-25

- 검색 결과의 반복 일정은 `RecurrenceExpander.atNextOccurrence`로 다음(없으면 마지막) 회차 날짜를 보여요. `occurrenceId`는 비워 둬요. 넣으면 두 번 눌러 완료하기가 한 회차를 완료해요(#880).
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #679 Academic correction linking — 2026-10-25

- Shared `AcademicCalendarService` now links a school-corrected record whose
  source ID changed (date or title embedded in the ID) to the row and exclusion
  of the record it replaced, only when it is the sole candidate on both sides
  (same title and start year, or same dates and same title ignoring spaces and
  bracketed notes). Adapter source-ID formats, storage and Drive sync are
  unchanged. Decided 2026-10-25 instead of changing 1st-tier adapter IDs.
- Dart-only; no native counterpart. Mac/iPhone: not device-verified.

## #1515 시간표 저장 중 창을 닫아도 달력 유지 — 2026-12-25

- 시간표의 학기 선택·기간·수업 편집·회차 방식 창도 저장 중에는 `PopScope`로 닫기를 막고 `closeOwnRoute`로 닫아요. 학기 선택 시트를 끌어내리는 동작은 `PopScope`로 막히지 않으니 두 처리를 함께 써야 해요.
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #1453 검색 중 순서를 바꾸면 놓은 자리에 저장 — 2026-12-25

- 목록에 놓은 위치(index)는 검색으로 걸러진 줄을 세요. `_calendarDropRangeEvents`가 현재 검색어로 같은 목록을 만들어야 맞아요. 숨은 일정은 전에 저장된 순서에 있을 때만 자리를 지키고, 새로 순서를 만들지는 않아요(#860).
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #1368 날짜 칸과 하단 메뉴를 화면 읽기에 알림 — 2026-12-25

- 월간·주간 날짜 칸과 하단 메뉴는 `Semantics`로 이름·버튼·선택 상태를 직접 넣어요. 칸에 보이는 정보를 늘리면 읽는 이름에도 넣어 주세요.
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #1457 방학·개강 전에도 수업이 있는 주 열기 — 2026-12-25

- 시간표는 처음 열 때, 학기·기간이 바뀔 때, 강좌를 추가한 뒤에 `_alignWeek`로 학기 안의 가까운 주를 열어요. 기간이 없으면 오늘과 가장 가까운 날짜별 수업의 주예요. 사용자가 옮긴 주는 그대로 둬요.
- 날짜별 강좌가 있으면 '기본 시간표'는 계속 없어요(권장안). 실제 기기 확인은 남아 있어요.

## University support reset — 1st tier start, 2026-10-22

- User decision: academic calendar feature removed entirely (all sources, service, store,
  settings page, onboarding announcement, LMS-adjacent refresh hook, tests and fixtures).
  Imported academic events are ordinary calendar events and are preserved; the legacy
  `academic.subscriptions.v1` preference is left untouched and is only cleared by reset.
- Timetable course data kept only for ajou, cau, dku, ewha, hongik, inha, pnu, sejong,
  smu, snu (catalog, organizations, term periods). All other university datasets and their
  tests were deleted; saved user timetables and direct course entry remain.
- Support tiers (1st 72 / 2nd 60 / 3rd 44 / 4th theological 25 / junior colleges later)
  are recorded in README `대학 지원 계획`. 1st-tier calendar/timetable work starts from
  this state; the 2026-10-12 suspension handoff numbers no longer describe the app.
- Shared Flutter change: Mac/iPhone test apps need the same update; no native code changed.

## #1443 편집하던 내용을 닫기 전에 확인하기 — 2026-12-25

- 내용을 잃을 수 있는 편집 창은 `UnsavedChangesScope`로 감싸고, 창 안의 취소·닫기 버튼은 `closeEditor`를 써요(`lib/core/widgets/unsaved_changes_scope.dart`). 새 입력 항목을 만들면 그 창의 `_input()`에도 넣어야 버리기 확인이 떠요.
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #1454 옆 목록에서 머물러도 달력이 넘어가지 않게 함 — 2026-12-25

- 끌기 중 달력 넘기기의 좌우 끝은 페이지가 아니라 달력 영역(`_calendarDragSurfaceKey`) 기준이고, 옆 목록 안에서는 넘기기를 취소해요.
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## #1491 휴대전화 가로 화면에서 월간 달력이 겹치지 않게 함 — 2026-12-25

- 월간 달력의 한 주는 `calendarMinimumWeekHeight`보다 낮아지지 않아요. 좌우 넘김은 iPhone·Android에서 `month-grid-scroll`로, 상하 넘김은 한 달의 높이(`itemExtent`)로 늘려요. 막대·"+N" 크기를 바꾸면 `_MonthFlagMetrics.minimumRowHeight`도 맞춰야 해요.
- 네 플랫폼이 같은 Dart 코드를 써요. 실제 기기 확인은 남아 있어요.

## High-effort issues #98 / #173 / #174 / #176 / #177 / #188 / #111 — 2026-10-17

- User asked to process the issues needing high reasoning effort; #113/#201/#205 were already implemented and committed in 06a79148 (third_party secure-storage overrides), so not reworked. NO commit/push, NO issue closure, NO app launch. Dot stays suspended; university expansion STOPPED.
- #98: release-apple.yml now has a `resolve` job (tag must be vX.Y.Z, tag exists, pubspec version == tag, docs/RELEASE_NOTES_<version>.md exists) and every job checks out the resolved SHA; built iOS/macOS CFBundleShortVersionString is checked; notes follow the version. Validated YAML only (ruby); workflow NOT run.
- #174/#176/#177: date arithmetic now uses existing `shiftCalendarDateByDays`/`calendarDayDifference` (calendar days, not 24h Durations) in recurrence_expander (next/fast-forward/count/until), month grid + drag layer + month page cells, widget snapshot monthDays, timeline day bounds. Timeline minutes are wall-clock (`hour*60+minute`), `timelineSegmentMinutesForDate` is @visibleForTesting. Issue #174's corrected scope kept (35/42 row policies untouched). Other `Duration(days:)` uses (holiday service, details panel, calendar_event.dart:93) NOT changed. Month grid widget itself has no DST-specific test; covered via shared helper, widget snapshot and recurrence tests run under TZ=America/New_York and Asia/Seoul/Europe/London.
- #188: CAU sourceId occurrence is numbered after sorting by (start,end), so response order no longer changes ids (existing date-ordered ids are unchanged). Design limit: inserting/removing a same-title row still shifts numbers; academic service now refuses to move a row's personal state when the previous baseline row still exists in the feed under another id (preserved, baseline updated). Result can be a visible duplicate date; no automatic remap. Other derived-ordinal adapters were NOT audited.
- #173: `EventCommandService.importBatch(resolveLatest:)` runs the baseline/deletion/edit decision inside `mergeRestoredEventsAtomically` against the freshest row; academic refresh uses it (returns null = keep row). Test fake Repository gained a merge implementation and `beforeMerge` hook.
- #111: widget append and app/macOS acknowledge now take a `flock` lock file (daily-widget-todo-actions.lock, 3s bounded) around read-modify-write; unreadable queue is moved aside as `.corrupt-<ts>.json` instead of overwritten. Python/Swift tests: 4 concurrent appenders + acker, fails without the lock (189!=160), passes with it. Not tested in real WidgetKit processes or on a device.
- Verification: full Flutter suite 2229 passed (the single failure was the lms_controller_test `_Commands.importBatch` signature, corrected; that file 29 passed). Affected suites (calendar, events, widgets, academic, LMS, widget_test) 601 passed under TZ=America/New_York; analyzer lib+test clean; widget queue Python 3 passed. Remote CI not run. Evidence/logs: work/dst-academic-widget-queue-20261017/.
- Mac: optimized profile build succeeded; canonical ~/Applications/Daily Test.app updated in place (identity, signature, secure entitlements, asset hashes, new AOT checked; backup in the work folder; not launched). The build config carries NO DAILY_ANALYTICS_ENDPOINT (same as the app installed before), so unlike earlier Oct-16 installs the endpoint assertion was dropped; confirm intended analytics endpoint before release. iOS/Android/Windows/Linux not built; Apple widget/iOS native changes (AppDelegate.swift) unbuilt on iOS.
- Status 2026-10-18: #98/#111/#173/#174/#176/#177/#188 merged via PR #266; #109/#110/#144/#146/#148 via PR #268; #171 via PR #272 (open at time of writing). Main CI fixes merged: analyzer exclusions (#267), Android Gradle heap 4G (#270), Windows gtest discovery timeout (#271). Roles (Claude implements/commits/PRs, Codex reviews, user merges) are in AGENTS.md section 9a.

## #1341 Siri가 말한 날짜·시각 읽기 — 2026-12-25

- `DailySpokenTemporalParser`는 앱의 `rule_based_schedule_parser.dart`와 같은 말을 읽는다. 한쪽에 말을 더하면 다른 쪽도 본다. 일부러 다른 것: Siri는 "밤 1~5시"를 다음 날 새벽으로, "점심 11시"를 오전으로 읽는다(앱은 13시·23시로 읽음).
- 연도 없이 말한 날짜는 석 달보다 더 지났을 때만 다음 해로 본다. 테스트는 `parse(_, now:)`로 기준 날짜를 넣는다.
- 남은 실기 확인: iPhone·Mac Siri와 단축어에서 추가 답변에 날짜와 시각이 나오는지.

## #1476 Siri 일정 검색 순서 — 2026-12-25

- Siri 검색과 추천 목록은 오늘 이후를 가까운 순서로 먼저, 지난 일정을 최근 순서로 뒤에 둔다. 검색에서 나온 반복 일정은 다음 회차(끝났으면 마지막 회차)이므로 "이 회차만"으로 고칠 수 있다. 회차 없는 원본에 대한 #927의 거절은 그대로다.
- 이름 하나로 일정을 고를 때는 잘린 목록이 아니라 `uniqueMatch`를 쓴다. 같은 제목이 둘 이상이면 고르지 않고 묻는다.
- 남은 실기 확인: 단축어의 일정 선택 화면, 삭제 확인 문구의 날짜.

## #1418 00:00에 마감인 LMS 과제 — 2026-12-25

- LMS 과제는 시작과 끝이 같다. Siri 조회(SQL과 `occurrences`), 배경화면 `segments`, 잠금화면 위젯 `events(on:)`은 길이가 0인 일정을 시작한 날에 넣는다. 0시에 끝나는 보통 일정은 다음 날에 넣지 않는다.
- 잠금화면 위젯은 00:00 마감을 그날 하루 남은 일정으로 본다. 실제 iPhone은 확인하지 못했다.

## Priority 11 through #97 — implementation and local verification, 2026-10-16

- Latest user decision: finish #97, fix encountered failures, verify, then commit/push; NO test-app update/install/launch and NO CI result review. Earlier request to file problems as new issues was revoked: no new issues created. Normal push CI remains enabled.
- Implemented: #116/#164/#125/#166/#167/#168/#102/#145/#93/#94/#155/#118/#104/#96/#97. #117 explicitly deferred for scheduling-policy discussion. Next priority is #101; do not continue it without a new request.
- #97: original-start/index recurrence calculation shared by Dart and Swift; nullable recurrenceAnchorDay with schema10 preserves month-end anchor on future-series splitting. Explicit date changes reset it. Additive schema8/9 migration does not reimport cloud data or mark all rows pending; malformed old schemas still rebuild constraints. Database and Drive preserve the field; old missing values preserve original start semantics. Existing exclusions/detached records are not mass rewritten.
- Local validation: initial whole Flutter run2122 passed/37 failed; corrected those failures and reran affected files only. Results: migration/events134 passed with2 chat tests still failing, corrected chat2 passed; follow-up/Drive/fixtures/accessibility130 passed with same2 chat failures, subsequently cleared; timetable UI22 passed; provider/widget retry217 passed; recurrence/updater final25 passed. Counts overlap and are NOT a distinct-test total. All observed initial failures were covered by passing targeted reruns. Full analyzer clean, final edited-test analyzer recorded separately.
- Native: Android app unit18 passed/0skip; Swift voice/widget2 passed initially and Siri production-SQL/shared anchor fixture test passed after one compile correction; portable Windows action codec compiled with clang++ and passed (not Windows OS acceptance). macOS host-target14 and iOS arm64 simulator unsigned native builds passed. No test app installed/launched; no account/device operations. Actual native Windows updater/notification/snooze and physical Apple acceptance remain unverified. CI results deferred, not claimed green.
- Include intertwined earlier issue implementations/dependencies in commit; preserve concurrent Dot awareness and unrelated deployment/policy/receiver files. Upstream vendored whitespace/CRLF is retained, not treated as changed product failure. Review: docs/reviews/PRIORITY11_CHECKPOINT_2026-10-16.md. Logs: work/priority11-onward-20261016/. No new university source work.


## #1343 단축어 종일 일정의 끝 — 2026-12-25

- 단축어·시그널에서 직접 고른 종일 끝 날짜는 마지막 날로 읽는다(`DailySiriDatabase.allDayEnd(including:)`). 말한 문장과 시스템 언어 모델이 준 끝은 이미 다음 날 0시이므로 다시 더하지 않는다.
- 이미 저장된 일정은 바꾸지 않는다. 남은 실기 확인: 단축어 앱에서 추가·수정.

## #1534 Siri가 고른 분류 — 2026-12-25

- Siri는 분류를 저장할 때 앱과 같은 `sync_timestamp_details.categoryIdentity`도 쓴다. `import_…`, `academic_…` ID는 앱이 바꾸지 않고 그대로 읽는다.
- `DriftEventRepository(savedCategories:)`가 ID만 있는 행의 이름을 설정에서 채운다. 이미 `custom_…`으로 잘못 저장된 일정은 화면에서만 원래 분류로 보이고, 동기화용 읽기(`allEventsForSync`, `pendingSyncEvents`)는 저장된 값을 그대로 돌려준다. 저장할 때 바로잡힌다.
- 실제 iPhone·Mac의 Siri로는 확인하지 못했다.

## #1493 Siri와 배경화면의 음력 공휴일 — 2026-12-25

- **2027-02-05 전에 iPhone과 Mac에 배포해야 한다**(배경화면은 2월 1일부터 틀린다). `DailyKoreanHolidayService`는 중국 음력 대신 앱의 `klc` 표에서 뽑은 1900~2050년 날짜를 쓴다.
- 공휴일 규칙을 바꾸면 `tool/tests/fixtures/korean-holidays-2000-2051.txt`도 새로 만든다. Dart(`korean_holiday_swift_parity_test.dart`)와 Swift(`test_siri_korean_holidays.py`)가 같은 파일과 비교한다.

## #160 LMS ID label and Apple Password AutoFill — 2026-10-19 (PR #325)

- Changed (shared Dart, all platforms): the LMS login field is labelled `ID`, the username/password fields sit in an `AutofillGroup` (hints username/password, `onDisposeAction` cancel), so the saved login can be reused through the system password manager. Existing stored accounts, pause/retry rules and the Keychain/secure-storage code paths are unchanged.
- NOT verified: real iPhone and Mac Password AutoFill selection (suggestion shown, saved account filled, "save password" prompt behaviour) — needs a device run on iOS and macOS before release. Android/Windows/Linux autofill behaviour also unverified. Unit/widget tests only check hints and the group.
- Remaining Apple acceptance checks: (1) iPhone and Mac show a saved ID/password suggestion on the LMS settings form; (2) accepting it fills both fields without exposing them in logs; (3) cancelling the form does not save credentials; (4) the stored-account auto-login and its pause state still work afterwards.

## #1495 Siri의 날짜 계산은 서력 — 2026-12-25

- `DailySiriIntents.swift`에서 저장·비교·날짜 계산·말한 연도 해석은 `DailySiriCalendar.gregorian`만 쓴다. `Calendar.current`는 보여 주거나 읽어 주는 날짜에만 쓴다.
- 이미 다른 연도로 저장된 제외 날짜는 고치지 않는다. 그 회차는 Siri에도 다시 나오므로 한 번 더 지우면 된다.
- Siri 테스트는 추출한 코드의 `Calendar.current`를 `deviceCalendar`로 바꿔 불기·일본력·민국력·이슬람력을 흉내 낸다. 남은 실기 확인: 기기 달력을 불기로 바꾼 iPhone.

## #1455 위젯의 공휴일 — 2026-12-25

- `CalendarWidgetService`가 공휴일을 계산해 월간·주간·오늘 자료에 더한다. iPhone 잠금화면이 쓰는 `scheduleEvents`에는 넣지 않는다. 네이티브 위젯은 `holiday`가 true인 줄에 완료 버튼을 넣지 않고 자리만 비워 둔다.
- 실제 위젯 화면은 네 플랫폼 모두 확인하지 못했다. 위젯 정렬을 앱의 직접 정한 순서와 맞추는 일은 별도 이슈로 남아 있다.

## #1539 Android 지도 앱 고르는 창 — 2026-12-25

- 카카오맵과 네이버지도가 모두 있으면 메시지(주소)가 앱 목록을 가려 고를 수 없었다. 주소를 창 제목으로 옮겨 목록이 나온다. 닫았을 때와 앱이 하나이거나 없을 때는 그대로다.
- `MapChooserTest`(Robolectric)는 CI에서 돈다. 실제 기기(삼성 포함)는 확인하지 못했다. 문구 번역은 #1419.

## Workspace paths - 2026-10-15

- Canonical repo: `~/Documents/Codex/DailyCalendar`. Previous long repo path no longer exists.
- Local SDK: `development/flutter-sdk`; active cache: `development/pub-cache`; historical cache: `development/pub-cache-legacy`. Wrapper defaults and package roots updated. Local SDK/caches and Git backups excluded via `.git/info/exclude`.
- History backup: `backups/git-history-before-author-rewrite`; policy: `privacy-policy`; configuration evidence: `codex-configuration-review`.
- No build/install/launch or paused university work resumed. Topic storage rules added to workspace/global AGENTS.md. Migration: `../WorkspaceOrganization/path-migration.json`. Historical evidence paths preserved.


2026-10-10 Markdown consolidation. This file is the current entrypoint; detailed history is archived, not deleted.


## #1475 Siri D-day 순서 — 2026-12-25

- `DailySiriDatabase.nearestOccurrence(of:on:)`는 `calendar_widget_service.dart`의 `ddayTarget`과 같은 규칙이다. 위젯의 D-day 회차나 정렬 규칙을 바꾸면 여기도 함께 바꾼다.
- 남은 실기 확인: Siri D-day 음성 답변.

## #1474 D-day 위젯의 반복 일정 회차 — 2026-12-25

- D-day 항목의 `id`는 오늘 일정과 같이 회차 ID(`일정ID@시작`)이고 `eventId`는 원본, `startAt`은 그 회차의 시작이다. Android D-day 위젯의 완료와 열기가 보인 회차에 적용된다.
- Kotlin과 Swift는 이미 `id`로 회차를 찾아 완료 표시를 바꾸므로 고치지 않았다. Windows는 D-day의 `id`를 읽지 않는다. 실제 Android 위젯은 확인하지 못했다.

## #1363 위젯에서 제목 숨기기 — 2026-12-25

- `AppSettings.widgetHideTitles`(기본 꺼짐)는 앱 잠금처럼 이 기기에만 저장하고 동기화 문서에 넣지 않는다. `CalendarWidgetSnapshotBuilder`가 제목을 '일정'으로 바꾸므로 네이티브 코드는 바꾸지 않는다. 위젯 자료에 제목을 새로 넣을 때는 `titleOf`를 쓴다.
- 공휴일 이름은 계속 보여 준다. 알림과 알람의 제목은 다루지 않았다. 실제 위젯 화면은 확인하지 못했다.

## Priority 5–10: #207 / #208 / #201 / #205 / #140 / #142 — 2026-10-16

- User requested the saved priority 5–10 batch; implementation + verification only, matching preceding scope. No install/update/launch, commit/push, issue closure or university work. Preserve all earlier dirty changes.
- Credential preservation: local overrides secure_storage10.3.1 + darwin0.3.2; Android automatic destructive reset disabled, non-biometric standard algorithm migration retains keys and publishes ciphertext+algorithm markers atomically; Apple standard Keychain update errors never delete originals; Windows DPAPI/parse/read errors retain file and surface failure.
- Analytics withdrawal blocks immediately, verifies preference/secure consent journal writes and queue removal, rejects unknown journal permission, serializes changes and ignores late send results; retry/error UI added. If BOTH stores refuse all writes, current session stops but persistence across power loss cannot be guaranteed; user receives failure/retry guidance.
- Notification reset writes minimal cleanup journal before data deletion, retries individual failures after restart, preserves custom reminder offsets, serializes OS mutations through timeout, blocks new schedules until old cleanup completes and removes delivered notifications only on reset. Journal save failure aborts destructive reset.
- Validation: combined131 app tests; consent-boundary10 (7 overlap +3 new); logout1/reset+privacy3 widgets; upstream Dart93; Android native161/no skips plus Flutter compilation; Swift policy8; final unsigned iOS simulator build passed. Initial Android getter replacement and iOS manual-pod cwd mistakes corrected. No tests skipped; upstream tests retained after automatic approval rejected their removal.
- Static checks corrected and affected reruns clean. Mac baseline minimum10.15 rejected by current SDK; host-only14 arm64 unsigned build passed, not evidence of10.15 compatibility. Project targets unchanged. No Windows native/physical-device storage fault/live notification/remote-CI acceptance.
- Detail: docs/reviews/ISSUES_207_208_201_205_140_142_2026-10-16.md; work/issues-207-208-201-205-140-142-20261016/.

## #1484 충남대·경북대 빠진 주별 수업 — 2026-12-25

- 날짜가 하나라도 든 `scheduled` 강좌는 확정 도구가 건너뛴다. 시험·첫 수업만 든 강좌는 `resolve_held_published_times.py`의 `cnu_partial`, `apply_knu_official_times.py`의 `EXAM_ONLY`처럼 따로 지정해야 다시 만들어진다.
- 앱 화면에서 강좌를 추가해 보는 확인은 남아 있다.

## Issues 113 / 131 / 132 / 172 — 2026-10-16

- User requested implementation + verification ONLY. No install/update/launch, commit/push or issue closure. Preserve prior dirty work.
- #113 generation-bound desktop OAuth login/refresh/restore/cancel/logout, same-session refresh coalescing, serialized atomic secure session envelope with readback/rollback and logout tombstone; legacy keys remain readable. Android SDK behavior retained.
- #131/#132 replace file-swap publication with original-file SQLite transaction; acquire writer reservation after network, reread local versions under lock, keep lock through snapshot/validation/publication. Legacy interrupted files recover only when valid/unambiguous; orphan/corrupt/conflicting candidates fail closed without empty DB creation. Existing writers keep same inode and receive busy or committed changes.
- #172 atomic lock configuration + checked persistence/reload, error UI, PIN retention on failure, no optimistic Windows lock state; iOS native wallpaper reader follows new key with legacy fallback. Existing resolved preferences platform interface declared dev-only for failure injection.
- Combined391 tests passed. Narrow corrections: auth66, secure-store11, migration46 (overlapping); PIN save-failure UI default1 passed; Windows1 passed in lock-windows-correction.log after correcting test debug-platform cleanup timing. Final affected static checks clean; iOS arm64 simulator native build succeeded after existing CocoaPods environment and explicit architecture selection. No native login/storage-fault/process-kill/Siri/Windows/Linux/remote-CI acceptance; no installable final artifact claim.
- Details and logs: docs/reviews/ISSUES_113_131_132_172_2026-10-16.md; work/issues-113-131-132-172-20261016/. No university source/support/classification changes.

## #1338 Dart 분석 수신기 삭제 — 2026-12-25

분석 이벤트를 바꾸면 `DAILY_UPDATE_ANALYTICS_EXAMPLE=1 flutter test test/core/analytics/app_events_example_test.dart`로 `app_events.json`을 다시 만듭니다. Python 수신기 테스트가 같은 파일을 읽습니다.

## #1403 연구 자료 테스트 이름을 frozen으로 바꿈 — 2026-12-25

배포 자료를 읽지 않는 `*_current_*` 시간표 테스트 108개를 `*_frozen_*`로 바꿨습니다. 단언과 테스트 수는 같습니다.
이름에 `current`가 남은 9개는 실제로 배포 자료를 읽습니다. 배포 자료의 변경은 `release_asset_integrity_test.dart`가 해시로 잡습니다.

## #1568 Windows 업데이트 뒤 남는 옛 파일 — 2026-12-25

- 설치 프로그램이 새 파일을 모두 복사한 뒤 `data\flutter_assets`에서 새 버전에 없는 파일만 지운다. 자동 업데이트(`/NOCLOSEAPPLICATIONS`)는 앱이 켜져 있으면 파일을 바꾸기 전에 끝난다. `[InstallDelete]`에 이 폴더를 넣거나 `AppMutex`를 쓰지 말 것.
- Wine에서 가짜 앱 파일로만 확인했다. Windows 실기에서 4.0.0 → 새 버전, 앱이 켜진 채 자동/직접 설치를 확인할 것.

## #1566 Linux 업데이트 기준을 APT 저장소로 — 2026-12-25

- 편집 제한에 쓰는 버전을 Linux만 APT 채널의 `Packages`(자기 아키텍처의 가장 높은 버전)에서 읽는다(`UpdateSource.apt`). `InRelease`에 적힌 SHA-256과 다르면(배포가 중간에 멈춤) 답이 없는 것으로 본다. GitHub 릴리스 기준은 Windows만 쓴다. 이미 배포된 Linux 버전은 계속 GitHub 기준이다.
- 배포 시간(재검사 20~47분)은 줄이지 않았다. 실제 Linux에서 새 릴리스 직후 편집되는지 확인할 것.

## 전체 오픈 이슈 우선순위 — 2026-10-16

- 사용자 요청으로 #200/#217/#218/#202/#236 completed 처리. 뒤 두 건은 미커밋·미배포. 원격 상태 확인.
- 전체 오픈142건 순위·제목·이유: [순위표](docs/reviews/OPEN_ISSUE_PRIORITIES_2026-10-16.md). 구조화 자료: work/issue-priorities-20261016/priorities.json. 다음 후보 #113/#131/#132/#172.
- #95/#99/#134/#191은 성능 실측이 남아 오픈 유지. #158 수용 확인도 남음. 이슈 본문·기록 기반 순위로 착수 때 현행 코드 재대조.
- 이번 요청은 이슈·문서·메모리 정리이며 제품 수정·설치·실행·커밋·푸시 없음.

## Issues 134 / 99 / 191 — 2026-10-16

- User requested changes and verification only: NO app update/install/launch, commit/push. No university data edits.
- #134 caches selected catalog/filter/search inputs, conflict results and query ranks with relevant invalidation; #99 uses one background Android CalendarContract worker, cancellable queries and main-thread exactly-once completion; #191 moves selected JSON decoding/model construction to compute workers. Original classification, course results, import fields and validation retained.
- 78 distinct related Dart/widget tests passed after fixing a new-test enum typo; Android Kotlin build and Robolectric worker3 passed/0skip. Initial Android SDK-env build failure corrected using existing local SDK/JDK. Broad static analysis found only the corrected test typo; affected analysis and whitespace checks clean. No repeated whole suite after the narrow correction.
- No remaining failure in this verification scope. Real-device provider/frame-time acceptance, Mac/iOS builds and full remote CI unperformed; no measured speedup claim. Details: docs/reviews/ISSUES_134_99_191_2026-10-16.md; logs work/issues-134-99-191-20261016/. Preserve unrelated dirty work and previous uncommitted #202/#236/#95.

## Issues 202 / 236 / 95 — 2026-10-16

- User approved all three fixes and Mac test update, explicitly NO commit/push. #202 bounded transient Windows writes, #236 correct per-instance Windows WebView environment channel, #95 transaction-local target-ID queries in chunks500. Windows packages pinned to local third_party copies, licenses retained; no cache patch. Broader failed-disposal cleanup was removed to preserve ownership/retry.
- Combined401 regression tests passed; narrow rechecks76 and1 overlap prior cases. Product/test/tool/vendor analysis clean. Real Drift single-target merge reads1of1201rows; duplicate order, chunking, empty input and rollback covered. Native Windows DPAPI/filesystem/WebView2 acceptance unperformed; no full remote CI because no push. Mac optimized profile build succeeded after deployment-only Pods manifest repair; Apple locks unchanged. Canonical Mac test app updated in place; identity/signature/secure entitlements/AOT and academic assets verified. Receipt: work/issues-202-236-95-20261016/install-receipt.json. No launch/new login/account/data reset.
- #260 closed completed at user's explicit request; original unchecked acceptance requirements retained and measured simulator result/limits appended. Do not claim physical-device, native-notification or two-device conflict tests passed.
- Details: docs/reviews/ISSUES_202_236_95_2026-10-16.md. Preserve pre-existing unrelated dirty analytics/settings/instruction/source-fixture work. No commit/push performed.

## Issues 200 / 218 / 217 — 2026-10-16 (commit/push authorized)

- User approved all three fixes, combined checks and canonical Mac test update; implementation commit1fbe4343 and CMake-test compatibility correctionb93942f9 pushed; full normal-push CI complete. Unrelated analytics/test-label/path/policy changes preserved.
- #200 settings-independent startup error/retry gate; original failed settings retained, no reset/default fallback or lock bypass. No confirmed local settings backup; automatic file reconstruction is not implemented.
- #218 vendored local_auth_windows2.0.1 with native catches around both availability awaits, fail-closed authentication and exactly-one reply; native sync/async failure+retry tests wired into normal Windows CI. #217 macOS sticky auth disabled only on macOS so system cancellation completes; other platforms/companion channel retained.
- 52 distinct affected Dart/widget tests passed; lib/test/tool/vendor runtime static analysis clean; YAML and whitespace checks clean. Mac optimized profile build succeeded after pod install --deployment restored missing Manifest.lock; Apple locks unchanged.
- Canonical `~/Applications/Daily Test.app` updated in place; identity, strict signature, secure entitlements, new AOT code and unchanged academic assets verified. Compressed backup kept, generated duplicate removed; not launched. Receipt: `work/issues-200-218-217-20261016/install-receipt.json`.
- Final normal push run38798403431 at b93942f9fc44e069f7ab494f29f5b51d710a830f COMPLETED/SUCCESS, all4jobs. Linux2059pass/38skip; Apple46pass/0skip, all38 Linux-skipped names matched actual Apple successes. Windows native11pass including4new synchronous/awaited failure+retry cases; Android/Windows build+upload passed. First Windows test configure failure was GoogleTest1.11 pre-3.5 policy rejection by CMake4; fixed test dependency compatibility floor, no tests disabled. Remote main SHA matches. Real Windows Hello/Touch ID device authentication remains unverified; no app launch/login/account mutation. Final receipt work/issues-200-218-217-ci-20261016/verification-receipt.json. Full implementation evidence and boundaries: docs/reviews/ISSUES_200_218_217_2026-10-16.md; work/issues-200-218-217-20261016/.

## #1565 Windows 업데이트를 앱 종료 때 한 번만 설치 — 2026-12-25

- 준비가 끝나면 안내 화면의 버튼이 '종료하고 업데이트'로 바뀌고, `daily/app_exit` 채널이 트레이 `Exit`와 같은 종료를 부른다. 앱에 저장 안 된 편집을 추적하는 곳이 없어 항상 확인 창을 먼저 띄운다.
- 예약 설치(PowerShell)는 다른 설치(`SetupMutex`, 이름은 `installer.iss`와 `app_update_service.dart`가 같아야 함)가 끝날 때까지 기다린 뒤, 설치된 버전이 같거나 높으면 설치하지 않는다. 받은 폴더의 `in-use` 파일을 잡고 있어 다음 시작의 폴더 정리가 건드리지 않는다.
- 이 동작은 이 버전을 설치한 다음 업데이트부터 듣는다. Windows 실기(승인 창 한 번, 직접 설치와 겹칠 때, PC 종료 뒤 재시작)는 아직 확인하지 않았다.

## Login/sync commit and full CI — 2026-10-16

- Commit e75f24ce7e2713778bb082b177311134956db1a7 pushed to main; remote ref confirmed identical. Includes #158 mobile login/report/recovery, #260 serialized 1ms pacing, immediate calendar entry during initial restore and safe LMS failure reasons. Unrelated analytics/test-label/source-path/policy changes remain uncommitted; university support work remains STOPPED.
- Normal push Platform Builds run38775712225 completed SUCCESS, all4jobs: Analyze and test, Apple LMS session tests, Android debug build/upload, Windows debug build/upload. Linux2044pass/38Apple-onlyskip, Mac46pass/0skip; all38 skipped Linux names matched actual passing Apple results. JS authentication and fixture archive safety checks passed. No CI skipping, no failed jobs, no follow-up code correction required.
- Evidence work/login-sync-ci-20261016/{final-run.json,final-jobs.json,verification-receipt.json,linux-ci.log,apple-ci.log,apple-lms-results.json}. CI does not replace remaining physical-iOS/new-login/two-device conflict acceptance noted below. Existing verified Mac/simulator updates retained; no new build/install/launch for this commit-only task.

## #1489 Windows에 Visual C++ 런타임 포함 — 2026-12-25

- `windows/CMakeLists.txt`가 `InstallRequiredSystemLibraries`로 런타임 DLL을 실행 파일 옆에 둔다. 설치 파일과 ZIP은 같은 폴더로 만들며, `tool/windows/check_vc_runtime.ps1`이 PR 빌드와 릴리스 빌드에서 세 DLL을 확인한다.
- 런타임이 없는 새 Windows에서 설치 파일·ZIP·자동 업데이트 뒤 실행은 아직 확인하지 않았다.

## First-login calendar entry / LMS failure reasons — current 2026-10-15

- Repository relocated while this task ran: current root ~/Documents/Codex/DailyCalendar (same remote/HEADe20494b8 and work files). Native generated paths refreshed to new root, configured analytics endpoint retained; unrequested automatic Mac package pin upgrade restored to original HEAD. Do not recreate the missing old path or change global instructions/settings.
- Google welcome authentication saves the same account and starts listening, then hands off backup-before-restore to the calendar startup flow using an in-memory owner-scoped provider. Calendar opens without awaiting remote data, no duplicate initial restore. Existing academic-profile offer deferred until successful restore and same-account check. Apple-linked Google restore uses same handoff; Apple-only/local paths retained. Failure/retry stays on calendar, pending edits preserved by existing sync order.
- LMS errors use fixed nonsecret categories in manual parent/popup and saved automatic flows: network/timeout/certificate/server failure, additional verification, explicit credential rejection/account lock/password expiry, unsupported form/path, wrong principal, WebView/script/host/busy and secure storage. Unknown errors say cause unknown; never show raw native/server exception text or credentials. School DOM inspection uses the existing automatic script's non-submitting inspect stage. User ID/password remain device-local; no new login or bad-password experiment.
- Combined requested-scope tests332passed/2failed; failures were new slow-restore test's missing region fixture and narrow UI test click before settled layout. Corrected onboarding2pass/layout1pass; corrected analysis clean. Added native iOS/Android certificate/timeout classification unit2pass; narrow analyzer clean. Actual JS22checks pass including no-submit inspect and safe school-error classification. Existing completion/cache/account-switch/restore protections retained. Not full remoteCI or live fresh-sign-in acceptance.
- Signed iOS final build succeeded; same-identity simulator app updated and relaunched (PID79334), accounts/data retained. Mac optimized profile build succeeded after regenerating plugin metadata and CocoaPods paths for relocated SDK/cache; dependency lock versions unchanged. Canonical Mac ~/Applications/Daily Test.app updated in place; strict signature, same identity/secure entitlements/AOT framework and unchanged academic assets verified. Compressed backup retained, generated duplicate removed, Mac not launched. Receipt: work/login-background-errors-20261015/install-receipt.json. No reset/uninstall/fresh login/account change or deliberately wrong school credentials. Unrelated diff preserved. No commit/push/release. Evidence work/login-background-errors-20261015/.

## #1485 경희대 빠진 수업 주 — 2026-12-25

- `apply_khu_syllabus_weeks.py`의 목록에 있는 강좌만 채운다. `add`·`skip`·`only`는 저장소에 보관된 2026-10-08 강의계획서의 주차에서 정했다.
- GEC0103-S25, ELC411-00, FT4061-00, JP378-00은 최신 계획서가 있어야 날짜를 정할 수 있어 그대로 뒀다.

## Issues158/260 — current status 2026-10-15

-158 mobile manual login: user confirms normal recognition without PC switch. Simulator Google Keychain blocker was our unsigned build; signed same-identity update fixed it, user confirmed Google connection. Physical iPhone untouched.
-158 automatic login: actual reason-only trace reached credentialsSubmitted/rootAccepted, then first-read redirect invalidated authentication. Automatic branch omitted the normal controller's bounded recovery. Both now use the existing common refresh/recovery flow; no repeated credential submission or weakened identity checks. Regression tests cover recovery, retained cache/credentials and owner-switch cancellation. User next screenshot confirmed connected10courses25events but10learning report failures.
- Learning-report cause confirmed by authenticated read-only GET: mobile UA303 to user_progress_mobile.php, desktop UA200 original report. Added exact HTTPS SMU report-only iOS native GET with existing dedicated-store Moodle session, desktop response representation, redirects disabled,20s/4MB cap. Login stays mobile. Current principal/generation validation precedes adopting validated rotated cookies/persistence. Other endpoints/platforms unchanged.
- Final actual simulator startup sync: ready,10courses52activities(26learning),1unscheduled,failedLearningCourses0,unresolvedLearningActivities0,unresolvedQuizStatuses0; added0/updated6/deleted0/unchanged45. See work/issues-158-260-20261014/mobile-report-live-result.json. This establishes actual simulator restored-session reads, not physical-device acceptance or a newly expired-session end-to-end auto-login test.
- Checks: automatic recovery controller+sync72pass; combined LMS164pass with one new test-file compile failure corrected; new5report-client cases pass including cookie rotation expiry, final affected analyzer clean. Earlier JS16checks/native cookie2tests/Apple46pass retained. No remote/full-project CI claim. Signed simulator updated/relaunched. Canonical Mac optimized profile build succeeded; final in-place install result recorded in mobile-report-mac-install-receipt.json if present; Mac never launched. Academic assets, identity and secure entitlements preserved. No Android/physical-iOS update.
-260 live trial-account measurement completed2026-10-15 on iPhone18Pro/iOS27 simulator. Same real Drive data, fresh in-memory SQLite/preferences,250/1/1/250ms,142GETs and131events per run; maximum concurrency1 and exact restored DB content equal in all4.250ms150.947/142.000s(avg146.473),1ms110.094/114.038s(avg112.066):34.407s/23.49% shorter. Network averages110.783s vs111.855s; most remaining time is real network transfer, not SQLite merge(~28–40ms). Notifications are stubs, so not total production startup/native-notification timing; no large-dataset or two-device conflict acceptance. See work/issues-158-260-20261014/drive-live-benchmark.json.
- Probe used existing confirmed trial Google connection without account chooser; all cloud writes/deletes and redirects blocked. Safety2tests and analysis passed, signed probe built/launched. Original app DB and Flutter preferences hashes unchanged; normal verified simulator app restored in place and relaunched, kernel matches original normal build. No duplicate installation, no account/data deletion, no Mac launch. Evidence probe-data-preservation.json and probe-restoration-receipt.json. Actual two-device edit/delete conflict test remains unperformed; do not mark260 fully accepted or cloud mutation authorized by read-only benchmark.
- No commit/push/issue close/release/Play artifact update. Unrelated dirty diff preserved. Current evidence/remaining work: work/issues-158-260-20261014/STOPPED_HANDOFF.md (historical filename, current resumed content).

## #1333 탈퇴할 때 Google 권한 회수 — 2026-12-25

- 탈퇴(`AccountRemovalService.deleteAccount`)만 Google에 권한 회수를 요청한다. 회수는 같은 계정의 모든 기기와 Claude 연동까지 끊으므로 로그아웃·연동 해지에서는 부르지 않는다. 백업과 로컬 자료를 지운 다음 마지막에 한다.
- 회수하지 못했거나 Apple 계정이 있었으면 `InterruptedRemovalGate`가 직접 해제하는 방법을 보여 준다.
- 남은 일: 실제 계정으로 모바일(Android·iPhone)과 데스크톱(Mac·Windows)에서 탈퇴한 뒤 Google 계정의 연결된 앱 목록 확인.

## #1331 개인정보 처리방침을 실제 동작에 맞춤 — 2026-12-25

- 분석·오류 보고의 저장 항목이나 보관 기간, Claude 연동 서버(`duet-mcp`)가 저장하는 값을 바꾸면 `docs/PRIVACY_POLICY.md`도 함께 고친다.
- 남은 일(사용자): 방침 문구 검토, 문의 주소 `littlebits12n@gmail.com`의 수신 확인, 웹에 올린 방침과 스토어 개인정보 신고 대조.

## #1451 퀴즈 열람 기록 안내 — 2026-12-25

- 앱은 퀴즈 상태를 읽으려고 `mod/quiz/view.php`를 연다. 학교에 열람 기록이 남을 수 있어 처리방침과 LMS 설정 화면에 적었다. LMS에서 여는 주소를 바꾸면 이 문구도 함께 고친다.

## Google Play4.0.0 preparation — 2026-10-14

- User chose CI-passing e20494b8, excluding unrelated dirty changes. Signed Release AAB at dist/google-play/4.0.0/Daily-4.0.0-code-400.aab; isolated source changes only versionCode360→400, lock unchanged, workflow endpoints preserved. Bundle validation/993payload signatures/API36/min24/nondebug/10ELF64 libraries16KB alignment and bundle alignment pass. No real device/runtime16KB claim.
- Live Console: uploaded codes350/331/301, local upload key matches current Console SHA256424c0bb7...947029. User-provided certificates.zip deployment certificate Play SHA1=2F:31:F0:38:6F:37:D6:93:4E:10:C2:A3:8D:73:8D:49:98:E1:62:5A; OAuth registration status unverified. Production access blocked:9opted-in vs12/14consecutive days. FGS declaration incomplete; existing data safety covers name/email/calendar but not new analytics/performance categories. Policy publicURL works but baseline3.5.0/LMS disclosure need update. See dist/google-play/4.0.0/submission-checklist.md for concrete draft/remaining acceptance.
- No upload/declaration saving/submission/publication/OAuth changes/installation/launch/commit/push. Browser initial tab download wait stalled; fresh same-browser tab restored read access. SDK/JDK existing, no global settings or license acceptance changes.

## #1402 연구 보관 폴더를 저장소에서 뺌 — 2026-12-25

`tool/research-archive`(1,918개)를 저장소에서 뺐습니다. 앱·CI·테스트·문서가 쓰지 않는 기록용 폴더였습니다.
필요하면 `git archive 8ef632f4a638 tool/research-archive`로 원본을 꺼냅니다. 꺼낸 스크립트는 실행하지 않습니다.

## #1406 시간표 테스트의 증거 파일을 한 번만 읽음 — 2026-12-25

성균관대 19개·경희대 1개·한국기술교육대 테스트가 반복문 안에서 같은 증거 파일을 다시 읽지 않습니다. 단언과 기대값은 그대로입니다.

## #1336 릴리스 버전 확인과 커밋 고정 — 2026-12-25

- 두 릴리스 워크플로는 `resolve-release.yml`(태그·버전 확인, 커밋 SHA)과 `build-apple.yml`(서명 없는 IPA·DMG)을 함께 쓴다. iOS·macOS 빌드 설정은 `build-apple.yml`에서만 고친다. 새 빌드 작업은 태그가 아니라 `needs.resolve.outputs.sha`를 받는다.
- 다음 릴리스에서 첫 초안 실행 결과를 #1336에 기록할 것(아직 실행하지 않음).

## #1467 빠진 테스트 연결과 누락 검사 확대 — 2026-12-25

- `tool/tests/*_test.swift` 같은 다른 언어 테스트는 CI가 돌리는 `test_*.py`나 워크플로에 파일 이름이 있어야 하고, `test/tool/*_test.py`는 워크플로 패턴에 맞아야 한다. 일부러 뺄 때는 `tool/run_tool_tests.py`의 `EXCLUDED`에 이유를 적는다.
- `test_keychain_preserving_write.py`는 로그인 키체인에 쓰므로 GitHub 러너에서만 돈다. 개발자 컴퓨터에서는 건너뛰는 것이 정상이다.

## #1378 쓰지 않는 앱 코드 정리 — 2026-12-25

부르는 곳이 없던 앱 코드와 온보딩 이미지 6장을 지웠습니다. 이미지가 다시 필요하면 Git 기록에서 꺼냅니다.
`installationPrepared`는 PR 1626이 고치는 중이라 두었습니다.

## #1571 전북대 빈 강의실 ':' — 2026-12-25

- 전북대 자료의 빈 강의실 `:` 237건을 빈 값으로, 끝에 남은 `:` 2건을 지웠다. 이미 저장된 시간표의 `:`는 바꾸지 않고 화면에서만 숨긴다(`ClassMeeting.roomLabel`). 새 강의실 표시는 `classroom`이 아니라 `roomLabel`을 쓸 것.

## Issues130/143 — implemented 2026-10-13; final CI recorded 2026-10-14

- #130: snapshot bootstrap reuses Drift generated-column schema repair instead of adding only three recent columns. Historical defaults/constraints and single→list reminders handled; stored category/color/recurrence/completion/alarms/deletions preserved. Already-mislabeled v9 structures detected and repaired on snapshot copy; final SQLite integrity/structure/IDs checked before replacement. Schema8→9/current9 repair remain local with no remote full migration or pending-state reset. Schema helper connections do not emit actual DB startup timings.
- #143: both app-lock and Settings PIN verification end checking on storage exceptions, preserve lock, show distinct retry errors and ignore stale/disposed results. App background/relock invalidates verification generation. Verified legacy PIN saves length only; metadata-write failure remains locked/retryable. New messages localized, no PIN/hash/storage payload logging.
- Verification: migration/Drift46pass; stricter historical-constraint28pass overlaps46; PIN widgets11pass plus existing background-lock1pass; existing settings core checks passed. Initial new historical category assertion confused SQL preservation with category resolution without configured custom categories; corrected raw-value assertion and all historical cases pass. Whole analysis found four new test-style lints only; fixed and affected analysis clean. Explicit reconstructed CREATE TABLE fixtures1–8/incomplete9 cover offline/empty/winner, normal Drift upgrades, repository read/save, defaults/constraints/deletions, repair-failure original preservation. Not actual past-release exports or real Keychain/Keystore fault injection; no production DB migration/account actions.
- Mac optimized profile/AOT build and canonical ~/Applications/Daily Test.app in-place update succeeded; same4.0.0/com.littlebit0.daily.test/signature/team/secure entitlements and all academic/timetable/logo hashes preserved. Compressed backup, generated duplicate removed; no launch/restart. Other-platform live device acceptance unperformed. Fix commit0a7cf882 pushed through mergee20494b830642cdf3ced29b96af11aaf028d95eb; normal push CI38409055543 COMPLETED/SUCCESS, all four jobs passed. Linux2028pass/0fail/32skip; Mac40pass/0fail/0skip, all32 skipped Linux names matched to actual successful Mac cases. Android/Windows Debug build+upload passed. No known CI failure for that code. Subsequent remote commits through77f6124d change only audit documents, not app/test/workflow code. Existing nonblocking Action deprecation/runner notices remain. Final evidence work/issues-130-143-20261013/{final-ci-receipt.json,remote-ci-result.json,remote-ci.log,remote-apple/apple-lms-results.json}. Preserve unrelated analytics/settings changes. See docs/ISSUES_130_143_VERIFICATION_2026-10-13.md. Evidence work/issues-130-143-20261013/{REPORT.md,verification-receipt.json,install-receipt.json,migration-final-tests.log,constraint-final-tests.log,pin-final-tests.log,background-lock-test.log,correction-analysis.log,mac-build.log}.
- Final CI source/event/completed job conclusions rechecked2026-10-14. Nonblocking Node20→Node24/setup-java v4 deprecation and runner notices remain; actual exported legacy DB/native secure-store fault/device acceptance remain unverified. This memory-only recording does not repeat CI/build/install or include unrelated working-tree changes.
- No university source research/processing/support/classification changes. Deferred #92 is not completed by these fixes.

## #1330 분석 집계 정리 — 2026-12-25

- 수신기는 이제 새 이벤트가 없어도 시작할 때와 6시간마다 90일 지난 하루 집계와 7일 지난 중복 방지 기록을 지운다.
- 남은 일: Ubuntu 서버에 `tool/analytics_receiver.py`를 다시 배포해야 반영된다(`docs/ANALYTICS_DEPLOYMENT.md`).

## Analytics residual issues — 2026-10-13

- User authorized five measurement issues; created and read-back verified #149 startup readiness, #150 refresh-aware frame metrics, #151 duration saturation, #152 sync attempt/outcome correlation, #153 feature coverage/filter outcome. Implementation not requested/performed. Evidence: work/analytics-residual-review-20261013/created-issues.json and comparison-receipt.json.
- iOS4.0.0 startup detectRemoteChanges timeout2 compared with #110/#121. Current normal startup is noninteractive (promptIfNecessary=false), so #110 authorization-window start failure is not the direct path. #121 large ID queries can occur in incremental changed-event restoration, but failure stage/stack/counts/exact build are absent in aggregates. Same cause unconfirmed; no new iOS issue, live reproduction or launch. See ios-cause-comparison.json. Failure-time redacted iPhone diagnostics are needed for definitive matching.

## #1564 공개한 릴리스 다시 쓰기 막기 — 2026-12-25

- Release Installers와 Release Apple Installers는 태그의 릴리스가 이미 공개됐으면 빌드 전과 업로드 직전에 멈춘다. 공개한 뒤 고칠 것이 생기면 패치 번호를 올려 새로 낸다(`docs/RELEASE_CHECKLIST.md`).
- 이 확인은 `require-platform-builds.yml`에 있다. 공개 뒤에 도는 `release-linux.yml`은 `allow_published: true`로 불러 `Platform Builds` 통과만 확인한다(#1337). `false`로 바꾸면 APT 배포가 막힌다.

## Test app label and analytics version — 2026-10-13

- User clarified 0.0.0 was a version placeholder. Actual numeric package version retained; packages ending .test show Daily 테스트 버전 in settings and send <actual-version>-test (current Mac4.0.0-test). Production numeric versions unchanged. Python/Dart receiver validators accept only optional-test suffix; groups remain separated by appVersion. Old unsuffixed records remain unclassifiable.
- Related Dart analytics14,settings widget2,Python receiver5 passed; affected analysis clean. Mac optimized profile/AOT build succeeded with explicit existing analytics endpoint; consent unchanged. Canonical ~/Applications/Daily Test.app updated in place, same4.0.0/com.littlebit0.daily.test/signing team/secure entitlements, strict signature and source-built-installed academic/timetable/logo hashes verified. Backup and receipt: work/test-version-analytics-20261013/install-receipt.json. Generated build app removed; no launch/account/data/production change. Other platform builds and live app transmission not verified.
- User executed the deployed Ubuntu receiver validator on 2026-10-13 and supplied output: 테스트 버전 허용: True for appVersion 4.0.0-test. Deployed valid_batch acceptance is confirmed by user-provided execution output. Actual installed-app transmission and HTTP ingestion remain unverified; validator execution did not upload events. SSH authentication denied; Terminal computer-control explicitly disallowed. Do not bypass.


## #1419 #1359 네이티브 문구의 앱 언어 — 2026-12-25

- 네이티브가 직접 그리는 문구도 앱 언어를 따른다. 지도 창 문구는 Dart가 `labels`로 넘기고, macOS 잠금 가림막·알람 버튼은 `daily/app_language`로 받은 언어를, Windows 트레이는 위젯 스냅샷의 `localeTag`를 쓴다.
- 가져온 일정·캘린더의 빈 제목은 네이티브가 빈 값으로 보내고 Dart 두 가져오기 코드가 채운다. macOS 알람 본문은 메모만 쓰며, 옛 문구로 예약된 아직 안 울린 알람만 다시 예약한다.

## UI skip removal and Apple CI — 2026-10-13

- User requests preserving existing weekly-shell behavior checks while updating UI expectations and removing its unconditional skip; Apple32 cases must actually execute on Mac CI.
- Updated only former weekly test for current integrated six-segment UI, preserving startup/header/selection/animation/quick-view/swipe/AI-space checks; skip removed. Added macos-latest LMS suite40 tests with JSON guard forbidding skips/missing cases/failures and uploaded results. No product/native/assets/install/launch changes.
- Isolated HEAD checks:updated weekly1pass, existing six-segment1pass, Mac LMS40pass/0skip plus exact CI JSON guard; test analysis clean. Final normal push CI38392901737 on2f74c04173a3cb7cdbf14857ea0d6214f0b2bd9c is COMPLETED/SUCCESS, live rechecked when recording this handoff. All four jobs passed: full Linux analysis/tests, Android Debug build, Apple LMS session tests, Windows Debug build. Linux1986pass/0fail/32skip; reactivated weekly test executed/passed. Mac40pass/0fail/0skip, all32 Linux-skipped names individually matched to successful Mac results. No remaining known CI failures for this source commit. See docs/CI_TEST_COVERAGE_2026-10-13.md and work/ci-skip-reactivation-20261013/{verification-receipt.json,FINAL_RESULT.md,remote-ci-result.json,remote-ci.log,remote-apple/apple-lms-results.json}.

- Remaining scope boundaries: these are mocked LMS policy tests, not live login/native WebView/multi-device acceptance. Unrelated current analytics/settings/instruction changes remain uncommitted and are not covered by this commit's CI claim. Deferred university completeness/affiliation/source work remains issue92; green fixture CI does not establish complete university support. Memory/documentation-only recording does not authorize app update/launch or university resumption.

## #1502 지난 알림 바로 보내기 — 2026-12-25

- 바로 보내는 알림은 새 일정이거나 시작 시각·종일·반복·알림 설정이 바뀐 저장에서만 나간다(`EventCommandService._remindsAnew`). 이미 울린 알림은 `notificationFired`로도 걸러서, 바뀐 값을 모르는 Siri 변경 처리도 되풀이하지 않는다.
- 그래서 울린 기록은 일정이 끝날 때까지 남긴다(`_keepUntil`). 바로 보내는 문구는 `_immediateBody`가 실제 남은 시간으로 만든다.

## #1360 Android 알람 자동 종료 — 2026-12-25

- 답이 없는 알람은 울리기 시작한 지 10분 뒤 스스로 멈추고 놓친 알람 알림을 남긴다(`DailyAlarmService.RING_LIMIT`). 알람마다 따로 센다.
- 실기 확인이 남았다: 화면이 꺼진 상태에서 10분 뒤 소리·진동·전체 화면이 함께 끝나는지.

## Confirmed user feedback — 2026-10-13

- Actual errors: announced continued work after ending the turn without an active continuation mechanism; gave an insufficiently grounded 20–40 minute estimate; initial CI fixture repair missed macOS-only output paths and transitive absolute input references, resulting in 11 further remote failures.
- Prevention: report execution state accurately; never promise post-turn work without a verified mechanism; base estimates on observed runtime and remaining work with uncertainty; inspect input/output portability together. Preserve the agreed whole-scope-then-verify workflow and narrowly recheck corrections. These are confirmed criticisms to act on, not emotional appeasement.
- CI correction state at feedback time was uncommitted on a087c949. Corrections are now committed/pushed as9b5b9070 and revalidated by targeted Linux run38325589130; see CI section for exact scope. Preserve the distinction from the preceding full run38250817824 (1973pass/11fail/33skip).

## #1466 PR에서 iOS·macOS·Linux 빌드 — 2026-12-25

- Platform Builds가 서명·비밀값 없이 세 앱을 빌드한다. `main`과 수동 실행은 항상, PR은 네이티브 폴더·`pubspec`·`third_party`·`platform-builds.yml`이 바뀔 때만 돈다. 네이티브 코드를 새 폴더에 두면 `native-changes` 작업의 경로 목록에도 넣는다.
- 릴리스 전 확인(`tool/require_platform_builds.sh`)은 PR 실행을 세지 않는다. PR 실행만 있는 커밋에 태그를 달면 Platform Builds를 수동으로 돌려야 한다.

## CI skip and overstatement feedback — 2026-10-13

- User explicitly requests recording this confirmed mistake: correction commits9b5b9070/272d7705 used [skip ci]; selected run38325589130 exercised only45 tests and skipped builds; agent nevertheless reported all CI failures resolved. That completion claim is RETRACTED. Prior targeted success is evidence only for that scope.
- Prevention: compare requested acceptance scope with actual commit/run/event/jobs/test selection and final results before reporting completion. Do not add skip/scope-reduction mechanisms to an all-CI task. The earlier full run38326169222 on272d7705 subsequently completed SUCCESS (1985pass/0fail/33skip); the formerly unconditional UI skip and Apple execution gap were then resolved by the final normal push run recorded above. Historical selected-test success never substitutes for that full acceptance.

## #1569 CI의 Android 의존성 캐시 — 2026-12-25

- Gradle 내려받기(`modules-2`, wrapper)와 Robolectric용 `~/.m2`는 `main`의 Platform Builds에서만 저장하고, PR과 Release Installers는 되살리기만 한다. 캐시 이름·경로를 바꾸면 두 워크플로를 함께 바꾼다.
- PR 캐시는 `clean-pr-caches.yml`이 PR이 닫힐 때 지운다. 첫 저장은 병합 뒤 `main` 실행에서 생기므로, 되살림과 전체 용량(10GB 아래)은 그 다음 실행에서 확인한다.

## CI portability repair — 2026-10-12

- User explicitly authorized fixing all CI failures, then verification and commit/push, without resuming university support. Only tests, source-fixture tooling, analyzer scope and the CI safety step changed. Product code, support flags, release version/installers and every timetable/organization asset remain unchanged; no build/install/launch or new source collection.
- Existing public research inputs required by tests are now frozen under test/fixtures/source_audits: hash-indexed, deduplicated XZ tar parts, strict archive/source-byte checks and safe-path checks. Shared manifest-addressed OS-temp cache with file locking; no fallback to local work, including recorded absolute source paths. Unknown inputs stay missing. UI captures use OS-temp directories. No tests skipped to conceal missing files. Python3 standard-library fixture preparation;5 archive tamper/traversal checks added to CI.
- Historical CELL/KAIST/staging/checkpoint tests now target their own recorded version instead of later modified product assets; source hashes and model/Drive checks preserved. Separate release manifest verifies every product timetable/organization JSON unchanged. DJU tests assert the existing unsupported state; SKKU/KHU expected current counts corrected. This does NOT complete deferred school original-data/coverage/affiliation work in issue92.
- Independent checkout with no work/ research directory: combined Dart2003pass/1 existing skip/3 failures (unconverted shared HUFS fixture and resulting loader failures); corrected HUFS+loader13pass, final loader4pass. Whole analysis had1 formatting-only lint, restored and narrowly verified; final helper/source analysis clean. Python safety5pass. Text fixture credential-pattern checks found0 candidates. Remote full run38250817824:1973pass/11fail/33skip; Android/Windows Debug builds and analysis passed. Eleven Linux portability failures came from macOS-only diagnostic outputs and omitted transitive absolute source references. Added existing frozen reference closure (11401 logical/10781 unique), isolated diagnostics in OS temporary storage, and preserved immutable inputs. Independent checkout correction suite45pass, affected analysis clean, Python safety5pass. Historical selected workflow_dispatch ran only corrected scope; this option and its build-skip conditions have now been removed following user criticism. Regular CI always runs the whole test suite and both builds. Correction commit9b5b9070 skips redundant automatic full rerun. Targeted Linux run38325589130 SUCCESS:45 tests passed, full analysis and Python safety5 passed; unchanged Windows/Android builds were deliberately not repeated (both passed run38250817824). No claim of a new full-suite run. GitHub evidence: https://github.com/littlebit0/DailyCalendar/actions/runs/38325589130 . No claim that suspended university sources are complete or live device/account behavior was validated.

## #1580 같은 회차를 완료한 기기와 옮긴 기기가 만나면 일정 하나만 남음 — 2026-12-26

- 완료도 이동과 같은 ID(`detachedOccurrenceId`)를 써요. 예전 완료 ID(`legacyCompletionId`)는 되돌리기와 "원본에 다시 나타난 회차"를 찾을 때만 읽어요. 저장 형식은 그대로예요.
- 옛 버전 앱은 예전 완료 ID를 계속 써서, 버전이 섞이면 둘 다 남아요. 미확인: 실제 기기 두 대와 실제 Drive.

## #1355 따로 고친 적 있는 날짜에 다시 온 반복 회차도 수정·이동할 수 있게 함 — 2026-12-25

- 반복에서 떼어 낸 회차의 ID는 완료와 이동·수정 모두 `_detachedId`가 정해요(#1355, #1581, #1580). 첫 번호는 예전과 같은 값이고, 회차가 원본에 다시 있으면 비어 있는 다음 번호(`#2`…)를 써요. 삭제 기록에 남은 번호도 쓴 것으로 봐요.

## #1503 너무 큰 반복 간격·횟수가 달력과 동기화를 멈추지 않게 함 — 2026-12-25

- 반복 계산은 9999년을 넘는 회차에서 끝나요(#1503, #1372). `lastPlannedEnd`는 그때 9999-12-31을 돌려주므로 삭제 정리가 "아직 안 끝남"으로 봐요. 저장된 간격·횟수는 바꾸지 않아요.
- 편집창 입력 한도는 간격 999, 횟수 9999예요. 한도보다 큰 기존 값은 그대로 다시 적용할 수 있어요. Siri(Swift)와 duet-mcp도 같은 큰 값에서 멈추지 않아요.

## #1574 위젯 갱신이 전체 일정 대신 D-day와 LMS 일정만 읽게 함 — 2026-12-25

- 위젯 갱신은 `WidgetEventSource.widgetEvents()`로 D-day와 LMS 일정만 읽어요(#1574). 위젯에 다른 종류의 일정이 필요하면 이 조회 조건도 넓혀야 해요. `OwnerScopedEventRepository`를 거쳐야 다른 계정의 LMS 일정이 빠져요. 위젯에 보내는 값은 같아서 네이티브 변경은 없어요.

## #1520 옛 강좌 자료로 추가한 강좌가 다른 기기의 수업 시간·기간을 지우지 않게 하기 — 2026-12-25

- 공통 Dart(전 플랫폼), 형식 변경 없음. 학교 강좌(`universityDataset`)끼리 합칠 때만 `_withPublishedSchedule`이 빈 시간·날짜·기간을 채운다. 직접 만든 수업은 예전처럼 날짜를 잃는 병합을 거절한다.
- 요일·시각이 서로 다르면 사용자가 고친 것으로 보고 채우지 않는다. 강의실은 비어 있어도 나중에 고친 쪽 값을 쓴다(사용자가 지울 수 있음). 미확인: 실제 Drive와 실기기 두 대.
## #1506 설정을 저장하는 도중 앱이 꺼져도 바뀐 설정을 동기화에 등록 — 2026-12-25

- 공통 Dart(전 플랫폼). 설정 저장은 `settingsChangeInProgress.v1`(저장 전 값·시각)을 먼저 쓰고 변경 기록까지 끝나면 지운다. 남아 있으면 앱 시작(`main.dart`)과 다음 설정 변경이 `recoverInterruptedSettingsChange`로 등록한다. 기기 안에만 있는 키이고 동기화 형식은 그대로다.
- 미확인: 실제 기기에서 저장 중 강제 종료.

## 4.0.0 release — authorized, PUBLISHED / verified exports and Mac test update 2026-10-12

- User authorized issue92 requirement update, README/version4.0.0, commit/push/GitHub release and signed Mac/iOS Transporter exports. No app launch or Apple upload/submission authorized.
- Issue92 now contains the confirmed single college parent with direct-college and department choices inside it, preserving direct-college-only and major-only filtering. This future UI is not implemented by this release task.
- Product lib/test analysis clean. Combined Dart1982pass/1skip/29fail;11 outdated strike/UI/provider fixture failures corrected with targeted passing checks;18 deferred raw/snapshot discrepancies remain issue92. Native cookie/password/Siri policy checks pass. No all-suite-green or live account/device acceptance claim.
- Mac/iOS Release archives/app-store-connect exports and production app/widget4.0.0 identity/team/distribution signatures verified. Files under dist/transporter-upload/4.0.0; no Apple upload/submission. Mac test4.0.0 build/install verified in place; same identity/team/secure entitlements, all academic/timetable/logo hashes and strict signatures preserved, generated duplicate removed. No launch. GitHub v4.0.0 PUBLISHED with six installers and SHA256SUMS; remote names/bytes/digests verified. Source commit9a2791d. User chose LinuxAMD64/APT3.6.0 retained; ARM64 manual4.0.0 offered. Release pipeline38222353676 and automatic APT38224703714 canceled to preserve this choice.
- Remote Platform Builds38222806188: Android/Windows Debug pass; whole tests1508pass/247fail/33skip.243 file errors reference ignored work source/snapshot/capture paths;4 remaining are DJU/SKKU/KHU expectations. Did not check fixture portability before commit; issue92 now records that follow-up. No all-CI-green claim; no new source research.
- Unrelated outputs/daily-study and private archived full agent history are deliberately not included in the release commit. Prior source expansion remains stopped.

## #1501 마지막 회차까지 따로 지우거나 완료하거나 옮기면 빈 반복 원본도 삭제 — 2026-12-25

- '이 일정만' 삭제·완료·이동·수정은 `excludingOccurrence`로 그 날짜를 빼고, `seriesHasOccurrence`가 false면 같은 저장에서 원본까지 삭제해요(#1501). 화면의 회차 삭제는 `deleteRecurringOccurrence` 한 번으로 처리해요.
- 회차가 없어 삭제된 원본은 다른 기기가 반복 전체를 다른 날로 옮겼거나 규칙을 바꿨어도 날짜별 병합을 거쳐요. 병합 결과에 회차가 남아 있을 때만 되살아나요.
- 원본이 삭제됐거나 행이 정리된 뒤에도 따로 저장한 회차의 완료는 바꿀 수 있어요. Siri(Swift)도 같은 규칙이고, 예전에 생긴 빈 원본은 정리하지 않았어요.

## #1504 서머타임으로 밀려 보이는 회차를 고쳐도 반복 일정의 시각을 유지 — 2026-12-25

- 반복 일정의 '전체'·'이후' 수정과 이동은 화면의 시각이 연 회차와 같으면 원본의 시각을 유지해요(`seriesStartOn`, #1504). 서머타임으로 밀린 회차에서 '이후 일정'을 고치면 `splitShiftedStart`가 그날을 단일 일정으로, 다음 회차부터 새 반복으로 저장해요(이슈의 권장안). 그 회차의 ID는 새 반복이 쓰고 단일 일정은 따로 ID를 받아요. 다른 기기의 "이 일정만" 수정과 합칠 때 뒤 회차가 둘이 되지 않아요. 단일 일정의 ID는 새 반복 ID에서 정해지고(`shiftedDayId`), 더 나중의 "이 일정만"이 새 반복을 대체하면 동기화가 그 단일 일정을 지워요(`_deleteLeftShiftedDays`).
- `recurring_dst_time_test.dart`는 CI의 America/New_York 목록에도 있어요.

## #1340 Google Drive 저장 공간이 부족하면 공간을 비우라고 안내 — 2026-12-25

- 공통 Dart(전 플랫폼). 용량 부족 문구는 서비스와 시작 화면(`_StartupFailure.storageFull`)이 같은 원문으로 짝을 맞추므로 함께 바꾼다. 미확인: 용량이 가득 찬 실제 Drive 계정.

## #1579 목록에 없는 분류에 남은 일정을 숨기거나 옮길 수 있게 함 — 2026-12-25

- 목록에 없지만 일정이 남은 분류는 `unlistedCategoriesProvider`로 찾아 필터와 분류 설정에 보여 줘요(#1579). 일정의 분류를 자동으로 바꾸지 않고, 다른 계정만 쓰는 분류는 보여 주지 않아요. 옮기거나 지우는 처리는 분류 삭제와 같은 코드예요.
- 이름을 표시하거나 검색할 때는 `AppSettings.currentCategory`로 목록의 지금 이름을 써요. 공통 Dart라 모든 플랫폼에 적용되고, 동기화 형식은 그대로예요.

## #1549 LMS 정보가 깨진 일정 하나가 달력·동기화·업데이트를 막지 않게 하기 — 2026-12-25

- 공통 Dart(전 플랫폼). `lms_metadata`를 읽지 못하면 `null`로 읽는다. `lms:` 일정은 기존 규칙대로 숨고 올라가지 않으며 다음 LMS 동기화가 채운다. Drive에서 받은 자료의 검사는 그대로 엄격하다. 미확인: 실제 앱.
## #1535 공휴일 분류를 개인 일정에 고를 수 없게 함 — 2026-12-25

- 잠긴 공휴일 분류는 일정에 고를 수 없어요(#1535). 일정 창은 `_usableCategories`, Siri는 `DailySiriPreferences.usableCategories`(id `holiday`), Claude 연동은 `usableCategories`에서 빼요. 이미 공휴일로 저장한 개인 일정은 자동으로 바꾸지 않고, 수정 창에서 분류를 다시 고르게 해요.
- Siri 확인은 `tool/tests/test_siri_category_choice.py`예요. 실제 Siri와 앱 화면은 아직 확인하지 않았어요.

## University expansion — STOPPED by user 2026-10-12; suspension/issue/Mac update COMPLETE

- Latest user cancels continued expansion and requests incomplete/unprocessed university capabilities temporarily unsupported, one GitHub resumption issue, and canonical Mac test update. No new collection/retries; A/B/C stopped and saved packets. Preserve stored schedules/events, academic profiles, raw sources and huge unrelated dirty diff. No LMS expansion or app launch. The separately authorized 4.0.0 release is tracked above.
- Current completion entrypoint: work/university-support-suspension-20261012/REPORT.md. Existing work/all-university-completion-20261012/CURRENT_TASK.md and source packets are historical evidence, not permission to resume or complete-support claims.
- A Inje partial whole source:1756 identities;1661 report successes,3 SQL errors,4 cancelled on stop,6 unrequested. Newly acquired whole data NOT applied. B native89units/87 degree units and245 raw grade variants NOT applied. C actual clock evidence scope must not be generalized from GlobalBusiness to all undergraduate courses.
- Pending residuals include JBNU262 clock holds+33 old medical crosswalk, NSU41 other department homes with no new table, Sunmoon34 additional homes/48 board menus with notice search not run,2 Konkuk affiliations unresolved; full school-by-school issue lists follow support-suspension report.
- Delivered:86 existing timetable schools temporarily unsupported/10 retained/7 previously unsupported; academics preserved. Stable identity/campus/LMS, raw sources and saved schedules retained. Shared gate allows stored timetable/manual add/settings; suspended school catalog search shows unavailable without reading data. Exact support-decisions.json and GitHub issue [#92](https://github.com/littlebit0/DailyCalendar/issues/92) are the resumption handoff; no new research until explicit resume.
- Verification: combined1111pass/37fail; sharednull-label bug and outdated support/classification/inventory fixtures corrected, direct corrections59pass plus finalinventory1/capability+saved-data3/HUFS+JNUgate2pass (overlap). Remaining disabled-source snapshot discrepancies/2old management timeouts and2unrelated search analyzer errors recorded in issue, no global clean claim. Product/affected analysis clean. Final optimized Mac profile/AOT build and canonical ~/Applications/Daily Test.app update3.6.0/com.littlebit0.daily.test passed strict signature/same entitlements/all source-built-installed academic/timetable/logo hashes. Backup archive kept; generated duplicate removed. No launch/restart/data/accounts/keychain/production change, no other-platform install/commit/push/release. Running app needs user restart.

## #1521 시간표 원문 요일 누락 — 2026-12-25

원문에 있는 요일·시각이 빠진 강좌는 `tool/timetable/fill_missing_weekdays.py`(경희대는 `apply_khu_syllabus_weeks.py`)로 채웠다.
`published_weekday_coverage_test.dart`가 모든 학교를 검사한다. 일부러 비운 강좌는 이유와 함께 `test/fixtures/timetable_missing_weekday_exceptions.json`에 적는다.
고려대 세종 FC 51개(강의실 없는 요일)와 성균관대 MED3139-41은 원문 확인이 남았다.

## Sangmyung official program groups — corrected and Mac updated 2026-10-12

- Latest user explicitly rejects governing-department/professor college grouping. Homepage official 전공제도 classification is the criterion. Prior trial violated that criterion; its professor14 exception question did not fix it. All39 SMU micro,9 linked and7 official additional convergence programs now have college=null, official group and affiliationStatus=officialProgramSystem. Original source labels/campus mappings retained. Ordinary undergraduate degree units remain their official college hierarchy, confirmed from degree organization, not suffix grouping. Source evidence and concrete correction in work/smu-official-program-groups-20261012/REPORT.md. Prior trial report/install evidence historical; do NOT run previous apply_smu.py/apply_affiliations.py to undo the correction.
-6 directly affected checks passed in one combined run and changed-test analysis clean. SMU-only major department filtering, all2193 originalSMU courses,165 raw-course hashes and96 other-school overlay hashes preserved. Mac optimized profile/AOT build and canonical ~/Applications/Daily Test.app in-place update passed; strict signature/identity3.6.0/com.littlebit0.daily.test/team/keychain entitlements and source-built-installed asset hashes match. Backup /private/tmp/daily-test-before-smu-official-program-groups-20261012.tar.gz; generated build app removed. No launch/restart/live account, production/data/accounts/keychain preserved. Running app needs user restart. Other universities deferred; other-platform native builds unperformed, no release/commit/push. Evidence work/smu-official-program-groups-20261012/{REPORT.md,verification-receipt.json,install-receipt.json,tests.log,analyze.log,mac-final-build.log}.

## #1385 배포용 강좌 자료 — 2026-12-26

- 릴리스 작업 흐름은 `flutter build` 바로 앞에서 `tool/timetable/pack_release_assets.dart`로 앱이 읽지 않는 강좌 칸을 뺀다. 저장소의 `assets/timetable` 원본, 디버그 실행, 손으로 만든 릴리스 빌드는 그대로다. pubspec `transformers`는 Windows에서 빌드가 실패해 쓰지 않는다.
- `UniversityCourse.fromJson`이 읽는 칸을 늘리면 `packagedCourseFields`에도 넣는다. 빠뜨리면 `timetable_asset_packer_test`가 실패한다.
- Linux 릴리스 묶음으로만 확인했다. macOS·iOS·Windows·Android 빌드에서 강좌 검색이 열리는지 확인이 남았다.

## Raw-source filter fallback and Daejeon timetable removal — Mac updated 2026-10-12

- User resumed after explicit pause. Remaining unverified source groups now use the existing literal original department/group filtering rather than guessed academic organizations. Separate 원자료 분류 dropdown appears only for unrepresented source labels; exact membership and per-source classifications preserved. Confirmed college/department hierarchy and strict direct-college selection remain. Both selections mutually exclusive and cleared on university/campus/term/reset. Label-free GIST retains whole search; no invented group.
- Daejeon timetableUniversity/campus support disabled and dju-main-2026-summer removed from active catalog. Daejeon academic provider remains enabled; original planned summer asset/evidence and previously saved classes/data preserved. All165 source-course hashes match prior baseline; active catalog164 datasets/96 schools. This supersedes earlier Daejeon planned-material support and prior all-search-only fallback for unknown groups.
-67 unique affected tests passed after narrow corrections (combined64pass/3fail; capability mapping restored correctly and test fixture reopened filter after card expansion; affected31pass/1fixturefail then final1pass). Initial6-file and corrected2-file analysis clean. No unrelated global suite rerun/clean claim. Optimized Mac profile/AOT build succeeded; canonical ~/Applications/Daily Test.app updated in place,3.6.0/com.littlebit0.daily.test/team and Keychain entitlements preserved. Strict signatures/AOT/hash source-built-installed checks passed for all timetable/organization/academic/logo assets. Backup /private/tmp/daily-test-before-raw-filter-dju-disabled-20261012.tar.gz; generated build app unregistered/removed. No launch/restart/login/live sync, production/data/accounts/keychain preserved; other platforms not built/updated. Running process requires user restart to load changes. No commit/push/release.
- Evidence work/raw-filter-dju-disabled-20261012/{REPORT.md,verification-receipt.json,install-receipt.json,analyze.log,correction-analyze.log,tests.log,corrections.log,fallback-correction.log,mac-final-build.log}. Remaining unknown college affiliations remain as original-source groups, not verified departments.

## #1433 시계가 빠른 기기에서 받은 일정·설정을 고친 내용이 되돌아가지 않게 함 — 2026-12-25

- 이 기기에서 일정을 바꿀 때 수정 시각은 `nextEventChange(latest, now)`로 적어요(#1433). 받은 시각이 미래이면 그 바로 뒤가 돼요. 일반 설정은 `recordChanges`가 항목마다 같은 일을 해요. 새 저장 경로도 현재 시각을 그대로 적지 마세요.
- Siri(Swift)는 초 단위 열이라 `nextUpdatedAt` SQL로 1초 뒤를 적어요. 시간표 동기화 문서는 바꾸지 않았어요.

## #1356 반복 일정의 수정·이동 뒤 실패한 알림·동기화도 자동으로 다시 시도 — 2026-12-25

- 반복 일정의 이동·수정도 `stageEventFollowUp`과 `retryPendingFollowUps`를 써요(#1356). `_finishRecurringChange`와 화면별 실패 안내는 없앴고, 실패 안내와 '다시 시도'는 `daily_app.dart`의 공통 안내 한 곳에서만 나와요.

## #1577 옛 버전이 제목만 고친 일정에서 모르는 값이 사라지지 않게 함 — 2026-12-25

- 받은 일정 파일에 `_laterEventFields`(요일 조건·기준일·알람 시각·완료) 키가 아예 없으면 쓴 앱이 그 값을 모르는 것으로 보고 이 기기의 값을 지켜요(#1577). `null`이면 일부러 지운 값이에요. 반복 종류·간격·시작이나 알람 켜짐이 바뀌었으면 받은 값을 써요.
- 지킨 일정은 받은 시각의 1µs 뒤로 적어 한 번만 다시 올려요. 형식은 바꾸지 않았고, 새 필드를 추가할 때는 이 목록도 확인해 주세요. 공통 Dart라 모든 플랫폼에 적용돼요.

## #1322 Google이 거절한 Drive 변경 기준점을 한 번의 전체 복원으로 바꾸기 — 2026-12-25

- 공통 Dart(전 플랫폼). 400 응답의 `errors[].location`이 `pageToken`일 때만 전체 복원으로 넘어간다. 복원이 끝나야 새 기준점으로 바꾸고, 실패하면 옛 값을 남겨 다음 동기화가 다시 시도한다. 미확인: 실제 Google의 거절 응답.

## Completion strikes and college/department filters — Mac updated 2026-10-12

- Latest user correction applied: BOTH actual opening departments and official department/curriculum-query associations qualify for department filtering. College single selection is ONLY source-proven direct college openings, never all child courses or an ancestor embedded in a composite heading. Unknown colleges are not invented; source-confirmed departments remain flat. Selector hidden where no direct college offerings exist. No expansion outside these organization/filter sources.
- White/black completion strokes implemented throughout Flutter common style/time table, shared Apple widgets, iOS wallpaper and Android widgets. Display classifications 교필/교선, original raw classifications unchanged. Narrower search/wider visible 학과 선택 button; separate college-only and nested department choices, natural wheel scroll, vsync/Reduce Motion retained. No measured hardware FPS claim.
- 97 school organization overlays:7442 mapping rows,29233 valid exact native-owner courses,1176 exact additional query-associated courses. Original165 catalog files/hashes/course objects/IDs/campuses/schedules unchanged. All college affiliations are NOT completely verified: unconfirmed parents/source composite labels documented.6 schools lack confirmed usable course-to-department connection in current data: GIST/Donga/JNUE/Sungshin/Eulji/DJU; courses preserved in all-search/add. School support not disabled. PCU raw page/course-code/section association, UT split actual department from year, SMU Cheonan official art/design hierarchy, Gachon actual opening field/composite ancestor exclusion verified from sources.
- Combined requested checks70pass/1fail; Kangwon empty department cells2 normalized to null and full97-school catalog correction1pass. Remaining theme fixture old API corrected; completion theme3pass. Final UT/Sunmoon omissions fixed from originals/official pages and ONLY those2 schools' catalog rechecked1pass.74 unique Dart checks passed. Scope analysis clean after narrow corrections. iOS wallpaper Swift parse pass only; Android SDK missing, no native Android compile; iOS/Windows/Linux builds/device acceptance not done. Unrelated previous global failures not rerun and no whole-repository clean claim.
- Optimized Mac profile/AOT build succeeded; canonical ~/Applications/Daily Test.app updated in place, same3.6.0/test identity/team/keychain entitlements. Strict signatures/new AOT organization marker and all source-built-installed timetable INCLUDING organizations/academic/logo hashes verified. Backup /private/tmp/daily-test-before-course-organizations-20261012.tar.gz; generated app unregistered/removed. Data/accounts/keychain/production preserved. No launch/restart/login/interactive sync, no other-platform update, commit/push/release. Running process needs user restart to load new code.
- Evidence and remaining exact source URLs/files: work/course-owner-filter-20261012/{REPORT.md,assembly-report.json,verification-receipt.json,install-receipt.json,agent-a-organizations.json,agent-b-organizations.json,agent-c-organizations.json,agent-a-missing.md,agent-b-missing-report.md,agent-c-gaps.md}. Reproduction assembler retains source proof and rejects original-course hash drift. Future organization updates must not convert curriculum college ancestry into direct host ownership.

## #1550 기기 캘린더 종일 알림 기준 — 2026-12-25

- 종일 일정 알림은 Google·Apple·Android 모두 00:00 기준 분이다. 네이티브는 종일 일정의 음수를 그대로 넘기고(Android `-1`만 버림), `CalendarImportService.allDayReminderMinutes`가 종일 알림 시각 기준으로 한 번만 바꾼다.
- 종일 알림 시각보다 늦은 당일 알림은 저장할 수 없어 빠진다. 이미 가져온 일정은 고쳐지지 않는다. iPhone·Android 실기기 값은 미확인.

## #1420 Apple 캘린더의 지운 회차 — 2026-12-25

- iOS는 반복 일정마다 실제 회차 시각을 `(처음, 간격, 개수)` 묶음(`occurrenceRuns`)으로 보내고, Dart `keepingSourceOccurrences`가 원본 시간대에서 규칙과 비교해 없는 회차를 제외한다. 규칙 계산을 Swift에 따로 만들지 않는다. 횟수·종료일보다 일찍 끝났으면 실제 마지막 날을 `until`로 저장한다.
- 옮긴 회차(`isDetached`)는 단일 일정으로 따로 온다. ID에는 늘 `#원래시각`을 붙인다(다른 회차가 있고 없음에 따라 바뀌면 중복 저장된다). 예전 버전이 원본 ID로 저장한 회차는 `previousSourceId`로 찾아 건너뛴다. 실제 iPhone에서 ID와 `isDetached` 값은 미확인.

## LMS sync efficiency — Mac updated 2026-10-12

- Latest coverage/speed follow-up supersedes previous partial live acceptance below: actual future-opening quiz notice resolves1 quiz; exact no progress-enabled-resource warning resolves2 false report failures (their course pages have0 vod/econtents);2 unstudied report rows recovered only from unique matching course resources and actual displayed periods, handling verified SMU ubstopics/ubsweeks formats. Unknown learned time remains null. Ambiguous/duplicate matches rejected; later marker identity transition preserves existing ID/manual override only with exact unique owner/principal/course/title/period/required-time match. Exact same-origin course/view?id GET now permitted; no media/attempt/review/POST access. Pacing100ms replaces400ms; still serial/fresh all required indexes/quiz states. Live9 courses/49 schedules, zero unresolved quiz/learning rows and failed learning courses. Actual app-repository DB reread49/49:0 missing/extra/duplicate/date/state mismatches, quiz3 complete/3 incomplete/0 unknown. Current account has0 manual overrides; fixtures cover manual state preservation and recovered-ID transition.211 unique affected Dart checks passed after narrow fixture/format corrections; final analyzer clean. Canonical optimized Mac app updated/signature/identity/keychain entitlement/source-built-installed assets checked, final guard marker in AOT; backup /private/tmp/daily-test-before-lms-coverage-speed-20261012.tar.gz. Debug full sync6.333s; final AOT timing pending user foreground handoff; monitor ready, current canonical app running. No new login, completion edit, release/push/other-platform update. Evidence work/lms-coverage-speed-20261012/{REPORT.md,verification-receipt.json,install-receipt.json,live/database-integrity.json}.

- Authorized live verification after restart completed two foreground refreshes. Measured collection14.087s (0.5s sampling plus VM overhead; excludes session restoration/launch),34 reads, latest read phase sum6.922016s/apply80.268ms. No successful pre-change live baseline; do not claim measured speedup percent. Results9 courses/47 activities/0 fetched unscheduled;47 unique loaded runtime LMS events. Quiz6 unique:3 source/app completed,2 source/app incomplete,1 source unknown retained incomplete; no confirmed mismatch/conflicting copies. Live acceptance PARTIAL:1 unresolved quiz status,2 unresolved learning rows not added,2 failed course learning reports with prior schedules retained. SQLite direct read blocked by macOS authorization; no bypass; runtime-object agreement does not prove persisted full source inventory. Evidence work/lms-sync-speed-20261012/live/live-verification-receipt.json and REPORT.md live section. No new login, quiz attempt/submission/completion edit or repeated build/install. Canonical test app running.

- Reduce redundant work without caching completed quiz status: force calls during restore upgrade one upcoming collection (fixture8→4 reads); force after collection starts retains trailing pass so intervening submissions are read. Verified root dashboard consumed once<2s from actual load, identical origin/principal/generation only; old DOM reverification cannot renew freshness. All required indexes and quiz details remain fresh, no long-lived quiz TTL. Sequential400ms request-start pacing lets slow responses count toward delay; no parallel bursts. Live-cookie checks retained, identical successful secure writes skipped using memory-only fingerprint; rotations save and failures retry. Safe fixed read-kind/apply duration logs added. Schema9/Drivev2/manual completion/owner/pruning unchanged.
- Full requested scope implemented then combined check:238 Dart passes and one new web fixture compile failure, corrected only fixture and narrow web tests40pass;278 unique Dart tests and Apple cookie policies2pass. Initial product analyzer errors confined to new fixture; affected6-file and final web-only analyzer clean. Snapshot principal/expiry/single-use, force-during-collection, new quiz discovery and completion reversal/manual override covered. No repeat of unrelated global university/auth baseline failures; no all-repository clean claim.
- Mac profile/AOT build succeeded and ~/Applications/Daily Test.app updated in place, same3.6.0/test identity/team/secure entitlements/strict signatures, all academic/timetable/logo source-built-installed hashes. New AOT diagnostic marker checked; generated duplicate removed/unregistered. Backup /private/tmp/daily-test-before-lms-sync-speed-20261012.tar.gz. Production/data/accounts/keychain untouched. Initial implementation task did not launch; subsequent authorized restart/live verification is recorded above. No new login or other-platform update. Real-account speedup remains unmeasured without a pre-change baseline. Evidence work/lms-sync-speed-20261012/{REPORT.md,verification-receipt.json,install-receipt.json,tests.log,web-final.log,native-policy.log,mac-build.log}. Shared Dart changes need other-platform/live acceptance before release.

## Issues 89/90 — implemented, verified scope and Mac updated 2026-10-12

- #89 root cause confirmed: Drift custom categories stored by label, mapper regenerates IDs from labels, editor silently falls back to first category. SQLite now writes stable ID with optional categoryIdentity in existing local precision JSON; native category changes reject stale identity, precision still requires fingerprint match. Old exact unique label/hash mapping retained; deleted/ambiguous category requires reselection, live settings read at save. Explicit editor category flag distinguishes untouched edits; atomic LMS save preserves latest category/color when untouched, while explicit choice applies. Source fields/manual completion/sync and notifications preserved. Existing global configured LMS import/reclassification policy unchanged. Schema9/Drivev2 and credential storage unchanged.
- #90 local scoped calendar shows after local migration without waiting for Google/Drive. Nonblocking Drive status/manual retry, single flight, stale error clearing on automatic success, independent LMS/academic error policy/cache retained. Existing paced serial requests and bounded transient retries retained; auth errors do not trigger general restore retries. Local priming no longer blocks external work. Safe fixed-stage timings for launch/settings/migration/actual DB open/local stream load/account restore/Drive/LMS/academic/first calendar frame. #71 remote-first acceptance superseded explicitly in docs.
- Controlled injected5000ms external work: old gate withheld calendar5000ms, local-first0ms; NOT actual native performance. Product lib/test analyzer clean. Initial whole run1890pass/1skip/29fail; own compile/fixture errors and obsolete gate assertions corrected with affected tests only. Final affected editor20pass, drive/gate/calendar/details193pass plus2invalid-type fixture failures corrected in editor20, storage/migration/merge23pass, native category edge1pass, Siri visibility2pass; counts overlap. App recheck115pass/1skip/5fail; five auth/onboarding failures also reproduced with HEAD app code, temporary baseline Dart files removed. Unresolved outside scope13 university/timetable assertions+2 academic management timeouts+5 auth/onboarding timeouts; root analyzer includes historical work source copies, no global clean/release completion claim.
- Optimized Mac profile/AOT build and canonical ~/Applications/Daily Test.app in-place update complete. Identity/version/team/keychain entitlements/signatures and every source-built-installed academic/timetable/logo hash verified. Backup /private/tmp/daily-test-before-issues-89-90-20261012.tar.gz; generated launchable build bundle unregistered/removed. Data/accounts/production preserved, no other-platform update. User authorized restart/existing-account measurement and it is done: Dart launch→first calendar frame25.717ms; local data60.119ms; account restore40.245ms; Drive1939.641ms, complete by2006.172ms, idle/no error/last success present. LMS184.275ms returned but fallback with prior success: not live LMS refresh success. Academic phase absent/unverified, no real Drive failure/recovery exercised. UI access timed out. No native before comparison or OS launch latency claim. Evidence work/issues-89-90-20261012/live/measurement-receipt.json; app left running canonical path. No new login/account change.
- Evidence work/issues-89-90-20261012/{REPORT.md,verification-receipt.json,install-receipt.json,tests.log,app-recheck.log,baseline-auth.log,mac-build.log}. Shared category persistence/startup changes require other-platform/device acceptance before release. No git commit/push, release or GitHub close performed.

## #1478 Siri 종일 반복의 종료일 — 2026-12-25

- Swift의 종일 회차도 앱처럼 날짜 수로 끝을 구한다. `DailySiriCalendar.days`와 `shift`를 쓰고, 초 단위 길이를 더하지 않는다. iPhone 배경화면도 이 결과를 쓴다.

## Mac LMS password English input — updated 2026-10-12

- User identifies prior missing-key symptom as Korean input/composition and explicitly requests English-fixed password typing. This is user-confirmed context, not independent reproduction of missing physical keys. Existing visiblePassword/obscured text did not constrain the Mac IME; do not claim those Flutter flags force English.
- Added DailyPasswordInputBridge in existing MainFlutterWindow, using public AppKit NSTextInputContext allowedInputSourceLocales=[en] and offered ABC/US source. Only requested focused password editor in key Daily window is restricted. Repeated focus does not replace saved context; blur/dialog disposal restores prior locales/source. Window resignation restores; key activation reapplies only while requested; window close clears request. Native context APIs, no global preference/TIS mutation, no password filtering/transformation, no logging secrets. Flutter focus request runs after EditableText attaches platform editor. Other platforms retain prior visiblePassword configuration; Mac report scope only, no mobile English-force claim.
-5 unique widget cases pass (existing4 + newfocus/blur/cancel/exact synthetic text1); extracted production Swift scope test passes focus/repeat/blur/inactive/reactivation/close/nil restoration with fake contexts and actual Cocoa/AppKit typecheck. Initial new-test failures were fixture issues: Flutter platform override cleanup timing and private Swift test variable visibility; corrected only failed checks. Changed-scope analyzer clean. Actual physical Korean/English key switching, new-build typing and live login remain unverified; no launch/UI/personal account action performed.
- Mac optimized profile/AOT build and canonical ~/Applications/Daily Test.app in-place update complete. Same identity/version/team/keychain entitlement set and strict signatures, full academic/timetable/logo source-built-installed hashes verified; generated launchable build duplicate removed. Data/accounts/production preserved; no launch/restart/other-platform update. Backup /private/tmp/daily-test-before-lms-english-password-20261012.tar.gz. Evidence work/lms-english-password-20261012/{verification-receipt.json,install-receipt.json,narrow-tests.log,narrow-native-tests.log,mac-build.log}. Restart required to use new native bridge.
- References: Apple allowedInputSourceLocales documentation and Flutter's upstream macOS FlutterTextInputPlugin (NSTextView/inputContext). Public API compiled against installed Apple SDK; tests do not establish live IME acceptance.

## #1517 체크 상자의 접근성 이름 — 2026-12-25

- 남은 확인: 실제 VoiceOver와 TalkBack에서 빠른 보기("완료, 일정 제목")와 설정 분류("캘린더에 표시, 분류 이름")의 체크 상자를 읽는 말.

## Manual LMS completion and connection UI — Mac updated 2026-10-12

- User requested explicit personal completion survive LMS negative submission states, local username display, no delete action when credentials absent and Daily-consistent design. Added optional `manuallyCompleted` event LMS metadata; setCompleted records explicit true even if source already automatically completed, and explicit uncheck clears override. Source import rereads latest marker in atomic transaction, retains manual completion while still updating real school submission status, memo/category/alarms. Source-only completion still updates both ways; unknown states preserve checkbox. Source matching ignores personal marker to prevent repeated identical writes. Stale editor retains latest source/marker. Equal-time older metadata writers cannot strip marker; newer explicit edits/tombstones still win.
- Existing LMS JSON column and per-event Drive extension carry marker, no database schema change, no credential sync. Historical builds did not record personal completion provenance: cannot retrospectively distinguish manual from automatic completion or recover already-overwritten values; no guessed backfill. Protection records explicit completion in this build. Shared behavior needs other-platform/device acceptance; no release/push/version change.
- Controller loads only device-local username for display, with owner/school/revision checks rejecting late reads, loading and Keychain failure states. Save/delete/disconnect update display; passwords remain private secure-store data. Settings use existing Daily grouped cards, icon tiles, surfaces/borders, conditional destructive delete, privacy/other-session logout notices, supported/unsupported gates and category/status controls. Existing SmoothMouseWheelScrollController preserves vsync/native gestures/Reduce Motion; no measured120fps claim.
-225 unique affected tests passed: combined non-UI220, narrow UI4 and added merge1 (narrow merge/persistence/Drive52 includes previously passed cases). Initial synthetic screenshot test awaited rendering in fake async and hung; stopped and fixed capture in runAsync; UI4 passed. Actual Daily light/dark synthetic renders with host fonts reviewed (opt-in DAILY_LMS_UI_AUDIT=1, visual2pass). Initial controller brace and later test unused import analyzer infos fixed with narrow clean checks. Tests include manual/auto/uncheck/concurrent editor, JSON/SQLite/mocked two-device Drive, owner switch, late credential read/error, username/delete,360px2x text. No personal live LMS or new-build interactive acceptance performed.
- Mac optimized profile/AOT build and canonical ~/Applications/Daily Test.app update complete. Same identity/version/team/keychain entitlements, strict signatures and academic/timetable/logo source-built-installed hashes verified. Backup /private/tmp/daily-test-before-lms-manual-completion-ui-20261012.tar.gz; generated duplicate removed/unregistered. No launch/restart, user data/accounts/production change or other-platform install. Evidence work/lms-manual-completion-ui-20261012/verification-receipt.json and install-receipt.json. Running app requires user restart.

## #1540 Linux 학교 LMS — 2026-12-25

- Linux에는 학교 로그인 웹 화면(`flutter_inappwebview`)이 없어 `LmsController.loginAvailable`이 false다. 로그인·저장·재로그인을 숨기고 자동 로그인도 하지 않는다. 저장된 로그인 삭제, 분류, 마감 알림은 남긴다.
- `LmsWebSession._activate`에서 쿠키 지우기가 실패하면 `_active`를 되돌려 다음 시도에서 다시 지운다(모든 플랫폼 공통).

## Quiz attempt completion — implemented 2026-10-12

- User reports attempted/unattempted quizzes not affecting calendar completion. Confirmed cause: quiz index parser deliberately assigned null completion/status (index has grade only). Added paced same-origin numeric-ID quiz landing GET, strict CoursemosQuizParser for matching course + quiz identity + quizattemptsummary state column; documented Finished/종료됨/제출됨 means submitted, in-progress/overdue/never-submitted means incomplete, any submitted attempt satisfies completed. Matching first-attempt POST form without summary/preview/attempt proves unattempted; never actually POST/start. Grade, generic ticks and review links remain non-evidence. Answers/review/start/process routes remain blocked.
- Existing atomic event import applies verified sourceCompleted both ways, preserves personal memo/category/alarms and shares schedule status through existing Drive metadata, no sync schema/credential changes. Unknown/detail read failure keeps prior completed checkbox and exposes unresolvedQuizStatuses notice. Authentication/principal/account cancellation still aborts. Genuine quiz access-password page is unresolved instead of revoking school session.
-168 unique affected LMS/settings/Drive tests passed (combined167, added security regression + narrow41). One parser brace analyzer issue corrected, narrow analyzer clean. Fixtures synthetic based on official Coursemos status documentation and Moodle renderer; NOT captured personal results. Evidence `work/lms-quiz-completion-20261012/` and REPORT.md.
- User explicitly allowed existing-login quiz state reading in Daily, no exam start/answer review/submission/new login. Existing Chrome course DOM exposed quiz links but new quiz GET redirected to login; no personal attempt detail acquired. No real completion import or running new-build acceptance established. Mac profile/AOT build and canonical `~/Applications/Daily Test.app` in-place update complete; identity/team/keychain rights, strict signatures and source-built-installed academic/timetable/logo hashes verified. Backup `/private/tmp/daily-test-before-lms-quiz-completion-20261012.tar.gz`; generated duplicate removed. No launch/restart or other-platform check performed. Running old app needs user restart. Install receipt is authoritative.

## #1381 LMS 자동 로그인 비밀번호 제출 횟수 — 2026-12-25

- 비밀번호를 학교에 보냈거나 보냈을 수 있는 실패는 그 자리에서 되풀이하지 않는다(`LmsWebSession.automaticLoginSubmitted`). 시간 초과·연결 끊김이면 다음 새로 고침에서 한 번만 더 시도하고, 그것도 답이 없으면 일시정지한다.
- 횟수는 실행 중에만 기억한다. 실제 학교 서버가 느릴 때의 확인은 남았다.

## LMS password input report — investigation 2026-10-12

- User confirms Mac drops some keys while typing in the local credential-save dialog, and saved login fails; password-input causality is the user's hypothesis, NOT a verified cause. Never ask for or print the actual password.
- Changed only credential dialog: keep text fields stable instead of rebuilding whole popup for each keystroke; save-button listens to both controllers. Explicit password keyboard, no smart punctuation, inline prediction or IME learning; password remains obscured and untrimmed. Username next action retained. These changes are input stabilization, not proof that Mac native missing-key bug or live SSO failure is resolved.
- Added synthetic incremental letters/digits/special characters/Korean/whitespace test through actual dialog → mocked secure store → fake login driver.27 unique relevant tests pass (combined26pass/1 UI fixture focus failure; narrow2 UI tests then passed). Changed-scope analyzer clean. School form selectors/doLogin rechecked through anonymous HTTPS only, no authentication or token retained. Live Mac typing, real Keychain and SSO success remain unverified.
- User later confirms input was English and BOTH typing and login became normal. Recovery predates patch live acceptance; root cause unresolved and no claim patch caused recovery. User authorized fake input/cancel; observed existing app, attempted configure while automatic sync busy, then observed calendar; no fake string entered, credentials saved or login initiated. Stopped after user confirms normal login. Mac profile/AOT build and canonical in-place update verified; unchanged identity/team/keychain entitlements and source-built-installed assets/signatures; generated duplicate removed, no launch/restart. Evidence `work/lms-password-input-fix-20261012/`; backup `/private/tmp/daily-test-before-lms-password-input-fix-20261012.tar.gz`.

## #1496 자정에 서머타임이 시작되는 지역 — 2026-12-25

- 산티아고·아바나·베이루트에서는 서머타임 첫날이 01:00에 시작한다. Swift에서 날짜 차이는 `DailySiriCalendar.days`로 세고, 하루의 시작에 날짜를 더한 뒤에는 `startOfDay`로 다시 맞춘다.
- `tool/tests/test_wallpaper_model.py`가 macOS CI에서 배경화면 모델을 검사한다. Linux에서는 CoreGraphics가 없어 건너뛴다.

## Device-only LMS automatic login — Mac updated 2026-10-12

- User approved saving LMS username/password ONLY in each device's secure storage, sharing imported schedules through existing Google Drive event sync, and checking session at every Daily launch before automatic login if expired. UI must state automatic login applies only on that device and may log out LMS sessions on other devices/browsers. Independent Coursemos mobile-token research remains deferred; this is ordinary school SSO credential renewal, not mobile-token equivalence or a guaranteed longer session lifetime.
- Added LmsCredentialsStore separate from SettingsRepository/Drive: owner+school-hashed keys, secret-redacted object, Apple non-synchronizable unlocked_this_device Keychain, isolated Android namespace excluded from cloud backup AND device transfer. No credentials in settings/events/Drive/diagnostics or retained public-source evidence. Existing cookie storage remains separate. No real user's credentials collected/stored in this pass.
- Settings → 학사 관리 → 학교 LMS 연결 includes explicit per-device consent, obscured password field, save/change and delete actions, and both requested warnings. The save dialog checks account/school identity before handing credentials to the controller. Explicit school disconnect deletes local saved credentials while still cleaning session if deletion fails. No clipboard/password chat input.
- Existing launch lifecycle already invokes LMS refresh after Drive startup; now explicit missing/expired login can use saved credentials. Valid sessions directly fetch updates; network errors preserve cached schedules and do NOT initiate new login. Automatic credential submission once per owner/school per controller/process; wrong credentials/challenge/inconclusive login pause across restarts until explicit replacement. Unknown origins/forms blocked; extra auth/dialogs pause rather than bypass. Exact anonymous public SMU entry and SSO form selectors/actions/functions recorded in source-evidence.json; no guessed mobile route, no token extraction, no proxy/TLS weakening. Direct reconnect after explicit credential-save can reenable a disabled integration only after verified authentication, preserving current expected principal guard.
-161 unique Dart tests passed across one combined run and narrow corrections/new security cases;6 JavaScript state/origin/form/challenge checks and2 Apple cookie-policy tests passed. Changed files analyzer clean. Initial nonexistent test path mistake replaced with existing timetable Drive tests; narrow UI test updated for lazy scrolling/mock secure store. Reconnect regression exposed existing disabled-setting guard; added explicit-only allowReenable while retaining queued expected-principal checks, then narrowed disconnect/owner/principal tests passed. Prior passed suite not repeated. Actual live SSO auto-login, real keychain read/write and browser/device coexistence NOT verified.
- Mac profile/AOT final build and canonical `~/Applications/Daily Test.app` in-place installation/signature/identity/secure-storage entitlements and source-built-installed academic/timetable/logo hashes verified. Backup `/private/tmp/daily-test-before-lms-local-autologin-20261012.tar.gz`; generated duplicate removed. No launch/restart, real login, production/data/account/keychain mutation, commit/push/release. Running old app needs user restart. Android SDK/Java unavailable: new backup-exclusion XML checked, Android build/device acceptance unverified. iOS/Windows/Linux build/device acceptance unperformed. Evidence `work/lms-local-autologin-20261012/` (logs, receipts, source evidence, before snapshots). Real acceptance next: user enters credentials inside installed app's local-login dialog, verifies expiry recovery on this device and observes other-device/browser logout behavior; never request password in chat.

## #1357 캘린더 일부 실패 — 2026-12-25

- 가져오기는 읽지 못한 캘린더만 빼고 나머지를 저장한다. 분류는 읽은 뒤에, 성공한 캘린더만 만든다(일정 0건 포함). 모두 실패하면 첫 오류를 던지고 설정은 그대로다.
- Google 403은 본문에 `insufficient`가 있을 때만 추가 인증을 묻고, 한 번의 가져오기에서 한 번만 묻는다. 실계정 미확인.

## #1509 고려대 월별 표의 다른 달 일정 — 2026-12-25

- 조회한 달과 겹치지 않는 행은 그 행이 시작하는 달의 표에 같은 날짜 글자와 제목이 있을 때만 건너뛴다. 표에 연도가 없어 조회한 달에서 가장 가까운 연도로 보고, 작년 12월과 올해 12월을 섞지 않는다. 없으면 그 해 전체를 실패시킨다(일정이 말없이 빠지지 않게).
- 학교의 2027년 표로는 실행하지 못했다(이 환경에서 학교 사이트가 막힘). 이슈의 기준은 2026-12-24 자료로 74건이다.

## Academic university list motion and labels — 2026-10-12

- User explicitly requires smooth animated scrolling INCLUDING mouse-wheel input whenever adding/changing scrolling UI. Reuse display-vsync/time-based animation, support 120Hz+ hardware, preserve touch/trackpad native behavior and OS Reduce Motion. External requested memory note `20261012-smooth-scroll-policy.md` written; this supplements the animation policy below.
- Academic profile university list uses existing SmoothMouseWheelScrollController with per-transition-list ownership; rapid regional changes cannot share scroll activities. Region list changes use180ms fade with repaint isolation, old list ignores input/semantics. Search stays fixed. Reduced Motion skips region animation and wheel interpolation. No map scrolling, geometry or personal display settings changed.
- Region labels appear right of university name; multiple official campus names appear underneath, using current source-backed campus captions when disclosure records only contain generic campus labels. Single-campus rows have no campus text/placeholder gap. Existing logos/selection/branch-auto-selection/save/account isolation preserved. Cards show LMS support using the same eligibility predicate as LmsController; no new LMS adapter enabled. Unsupported LMS settings now say 해당 대학의 LMS 연결은 아직 지원하지 않습니다, without naming Sangmyung as the only supported school.
-32 unique related tests passed across one combined run plus narrow correction rechecks; six-file analyzer and corrected-file analyzer clean. Simulated120Hz wheel interpolation, rapid region transitions, single/multi-campus captions, LMS labels, filtering/save, narrow large text and light/dark layout tested. Existing global support-count assertions corrected to intended tile scope; visual review caught a missing fallback for generic campus records, corrected and only affected test rerun. Evidence `work/academic-list-motion-20261012/`; final Mac profile/AOT build and canonical `~/Applications/Daily Test.app` in-place update verified. Bundle/version3.6.0/team/keychain entitlements unchanged; source/built/installed academic/timetable/logo hashes and strict signatures match. Backup `/private/tmp/daily-test-before-academic-list-motion-20261012.tar.gz`; generated duplicate removed. No launch/restart, hardware FPS or live account/session test claim; running old app needs user restart. Other-platform build/device checks unperformed.

## #1371 일정 시각도 12·24시간 설정을 따름 — 2026-12-25

- 화면에 보이는 일정 시각은 `eventTimeLabel`(화면) 또는 `calendarTimeLabel`(위젯·알림)로 만듭니다. `DateFormat.Hm`을 새로 쓰지 않습니다.
- 홈 화면 위젯은 Dart가 만든 `timeLabel`을 그대로 씁니다. 12시간 표시가 길어 Swift·Windows 위젯의 시각 칸을 내용에 맞게 넓혔습니다. Mac/iPhone과 Windows에서 실제 위젯 폭 확인이 필요합니다.
- 설정을 바꾸면 예약된 아침 브리핑을 다시 씁니다.

## Animation policy — always apply120Hz support

- User requires all new/modified animations to support120Hz or higher on capable displays, using platform-vsync/tickers and elapsed-time interpolation. Never cap at60Hz or replace animation duration with120ms as an alleged Hz fix. Preserve144Hz monitors, hardware/OS limits and Reduce Motion; no display/user setting changes. No guaranteed120fps claim without actual frame measurement. Profile/optimized builds are required for meaningful performance assessment; debug frame timings do not prove shipping performance.
- Current reported Mac issue is **all animations interacting with Quick View or Timetable**. Shared content-switcher previously isolated only the normal calendar grid, not whole Quick View/Timetable surfaces; add a repaint boundary inside its slide layer while retaining original keys/state/direction. Current native Mac engine uses actual monitor CVDisplayLink; iOS ProMotion key alreadytrue, Android high-refresh window request alreadypresent. Do not add a fake per-widget120Hz setting or modify Flutter SDK internals.
- Current pass `work/animation-performance-20261012`: implementation complete; 45 unique relevant tests passed across one combined run and one narrow correction recheck. New simulated 120Hz transition regression confirms per-tick movement with unchanged content-layer paint counts; this is NOT hardware frame measurement. Analyzer clean for all three changed source/test files. Existing dataset expectation map lacked 17 previously integrated campus keys; refreshed only those expectations, without changing datasets or existing counts.
- Mac optimized profile/AOT build and canonical `~/Applications/Daily Test.app` in-place update passed. Used `FLUTTER_BUILD_MODE=profile` with native Debug configuration to preserve test bundle/version3.6.0/team/keychain entitlements; native Swift/C optimization enabled. No debug kernel remains; AOT snapshot symbols verified. All timetable/academic/logo source-built-installed hashes and strict signatures match. Backup `/private/tmp/daily-test-before-animation-performance-20261012.tar.gz`; generated duplicate unregistered/removed. NO app launch/restart, actual hardware FPS measurement or other-platform build/device acceptance. Running old app needs user restart. Prefer optimized profile test builds for subsequent Mac performance work; do not inadvertently use Debug/JIT as performance evidence.
- External requested policy note `20261012-120hz-animation-policy.md` written in memories/extensions/ad_hoc/notes. Report, test/analyzer/build logs, verification/install receipts retained in current pass folder. No commit/push/release or university-source changes.

## #1377 달력·위젯 테스트 정리 — 2026-12-25

- 달력 화면을 띄우는 테스트는 `test/support/calendar_page_host.dart`의 `pumpCalendarPage`를 씁니다. 준비 코드를 새로 복사하지 않습니다.
- 실행할 수 있는 Dart 코드는 소스 문자열이 아니라 실행 결과로 확인합니다.

## #1394 아주대 학과별 행 합치기 — 2026-12-25

- 배포 자료의 `sourceIdAliases`는 합치기 전 행의 번호다. 저장한 수업과 비교할 때는 `sourceId`를 직접 비교하지 말고 `UniversityCourse.isSavedAs`를 쓴다.
- 아주대 자료를 새로 받으면 `import_ajou.py`가 같은 규칙(`merge_ajou_shared_rows.py`)으로 합친다. 옛 번호를 빼면 추가한 수업의 "추가됨"이 풀린다.

## DJU preliminary source approved — verified Mac update 2026-10-12

- Latest user decision supersedes public8 holds: **apply Daejeon University preliminary offerings**, leave remaining6 timetable integrations unapplied and stop research until explicitly resumed. These6 are KENTECH/KONYANG/DEU/SNUE/CUE/CNUE; no impossible claim. Existing academic calendars and Sunmoon partial10 remain enabled.
- Applied official2026 summer May26 preliminary46course dataset,17 genuinely native-clock schedule-bearing/29 remote-module-field-or-clock-unconfirmed rows remain without invented meetings. Source notice visible in search, preliminary remark persists into saved class note. Actual semester‘여름’ aligns with standard term picker; original summer sourceIds retained. Datebounds6/23–7/13 and periods1–9 09:00–18:00 from university-issued official exchange guide, NOT reused for regular semesters. Native codes/sections/teacher/credits/classification/rooms preserved; no actual-open/final-closure claim. No data/sync schema/LMS changes. New optional dataset sourceNotice read/display, profile dju/main and period/catalog wired.
- Evidence `work/university-research/dju-planned-20261012/REPORT.md` and integration/verification/install receipts. Original preliminary held candidate/parser/source receipts in public8/b unchanged. All prior164 datasets byte-identical.36 related tests and4-file analyzer pass, MacDebug build pass. Only one combined verification/build/install after full scope.
- Canonical `~/Applications/Daily Test.app` updated IN PLACE, unchanged3.6.0/com.littlebit0.daily.test/teamA6Y73X2ZLS/secure-storage entitlements. All packaged academic/timetable/logo source-built-installed hashes, changed kernel and strict signatures pass. Backup `/private/tmp/daily-test-before-dju-planned-20261012.tar.gz`. Generated launchable duplicate removed; no launch/restart/production/data/account/keychain mutation, no other-platform build/device/liveUI acceptance. User restart is needed for already running old code. No commit/push/release.

## #1445 일정 링크로 여는 주소 형식 — 2026-12-25

- 일정 링크는 `event_details_panel.dart`의 `_eventLinkSchemes`에 있는 형식(http, https, mailto, tel, zoommtg)만 연다. 다른 회의 앱은 이 목록에 더한다.
- 남은 확인: 실제 기기에서 메일, 전화, Zoom 앱이 열리는지.

## Previous native classification filters and public8 research — verified Mac update 2026-10-12

- Latest request implemented: only actual classifications for selected university/campus/term/department form filters; hide whole row when absent. Blank course labels/details no longer create unknown categories. Required/elective general education split from explicit source labels; university-specific native labels retained, no mandatory-status guesses. Switching school/campus/term/department clears stale filters; replacement catalog future waits for its current snapshot, preventing stale campus dropdown crash. No persistence/sync schema/LMS changes.
- All8 login-free alternate investigations completed within observed official paths. New **Sunmoon partial10 courses**:7 with actual native clocks,3 recorded-only unscheduled,3 closed excluded. Department/partner official original XLSX/XLS/HWP/PDF, current school clock/date proof and per-row/source digests retained. Campus/room/code absence preserved. Whole school catalog NOT acquired. Dataset `assets/timetable/sunmoon-unknown-2026-2.json`, profile/period/catalog connected.
- Remaining7 timetable integrations held: KENTECH (no actual undergraduate weekly offerings); KONYANG (no eligible native offering clock); DJU (new summer46 rows,17 clock-convertible but explicitly preliminary May26 and final/closure unconfirmed); DEU (new summer23 rows but no per-period absolute clocks); SNUE/CUE/CNUE (current numbered-period clock maps/known grid conflicts unresolved). CUE is Jinju, CJE is Cheongju. No school proven impossible. Concrete URLs, source status/HTTP/hash and blockers in `work/university-research/public8-20261012/REPORT.md`, `public-route-ledger.json`, a/b/c handoffs. Do not substitute exam/noncredit/library/graduate times or extrapolate historical clocks.
- Whole scope implemented before combined checks.58 unique selected tests passed after3 failures corrected; initial55pass3fail, narrow directly affected34pass. Two stale/new test expectations corrected and actual FutureBuilder old-school snapshot issue fixed. Initial7-file and correction3-file analyzer clean. Every prior timetable dataset byte unchanged (manifest baseline-assets.json); only catalog/term-period indexes changed. No replay of previous integrators. See `integration-receipt.json` / `verification-receipt.json`.
- MacDebug build succeeded, canonical `~/Applications/Daily Test.app` updated IN PLACE (3.6.0/com.littlebit0.daily.test/team A6Y73X2ZLS/keychain rights unchanged). All source/built/installed timetable/academic JSON and logo hashes, kernel change and strict signatures verified. Backup `/private/tmp/daily-test-before-public8-20261012.tar.gz`; generated launchable duplicate removed. No launch/restart; process11931 still old loaded code and needs user restart. No production app/data/accounts/keychain changes, no other-platform build/device/liveUI/multidevice acceptance. Shared code applies to other platforms, their build/device verification remains unperformed. Install receipt in current folder.
- Further source work starts from these per-school blocker records and acquired originals, not replaying SDK/global verification. Sources have scoped partial support; full university support remains incomplete. No commit/push/release performed.

## #1556 학교 로그인 팝업과 색상 창의 접근성 이름 — 2026-12-25

- 남은 확인: 실제 VoiceOver와 TalkBack에서 팝업의 "닫기"와 사용자 지정 색상의 막대, 입력칸("빨강", "초록", "파랑")을 읽는 말.

## Additional 17 universities — Mac updated 2026-10-12

- Approved scope: 17 requested academic calendar/timetable integrations, then DEU/SNUE/CUE/CNUE timetable re-investigation. All17 academic sources implemented and real2026 fetch passed.13 universities/17 campus-semester datasets/16,052 courses integrated in existing SMU/DKU/JNU model/UI; partial/department/untimed scope remains. No whole-university completion claim. Evidence and per-school table: `work/university-research/expansion17-20261011/REPORT.md`; current status inventory `docs/UNIVERSITY_SUPPORT_STATUS_2026-10-06.json`.
- Hansei authorized publicGuest CAPTCHA completed; all10faculty685rows collected,665timed/20online-intensive-field-placement untimed. Official individualplan directly proves8period16:00; generichelp typo16:30 notused. Hongik ambiguous102offerings adjudicated by individualplan hours; four intensive sections retain actual dates using existing schema2. Never enroll or extract credentials/cookies. Research-only browser/server stopped.
- Remaining newTT unconnected: KENTECH/SUNMOON/KONYANG/DJU. InjeGimhae globalmanagement16, WSUsoftware19, EuljiSeongnam60/Uijeongbu7exchange, ICCUSongdo69 are explicit subsets; InjeBusan/EuljiDaejeon/ICCUGanghwa TTremainnull. Re-investigated DEU/SNUE/CUE/CNUE with latest source evidence; no new eligible datasets. No university proven impossible. Current failed-source/coverage details `targets.json` and a/b/c handoff, not invented completion.
- Whole pass implemented before combined verification; initial failures fixed then narrow checks only. Actual17live calendars and changed-scope analyzers passed; original146timetable datasets byte-identical. Eulji malformed Referrer Policy response header handled only at fixed officialcalendar URI with normal TLS/strict otherheaders/25s/8MB/64KB limits; sourceIO and standardinstalled http_parser codec, no permissive global policy. Final transport cleanup review closes lateconnected socket after timeout, only its7checks and affectedMac artifact rebuilt.
- MacDebug build and canonical ~/Applications/Daily Test.app in-place update verified, version3.6.0/bundle/team/keychainentitlements unchanged. AllJSON/logo source-built-installed hashes/strictsignatures verified; backup /private/tmp/daily-test-before-expansion17-20261012.tar.gz. Generated duplicate removed. No launch/production/data/account/keychain changes, no otherplatformbuild/deviceUI/multidevice acceptance, noLMS/release/commit/push. Verification/install receipts in currentworkfolder.
- Existing Daily Test process11931 remains running older loaded code. Installed bundle is updated; user restart is needed to load new code. Do not launch/restart without a current explicit request.
- integrate.py and profile_integration.py already executed ONCE: do not rerun or overwrite before/baseline snapshots. Next work requires new actualoffering/nativeclock evidence or authorized authenticated access for held universities, plus per-school partialcoverage expansion. Do not replay frozen149/152 projection or already-passed fullchecks.


## University expansion — resumed 2026-10-11

- User explicitly resumed remaining academic calendar/timetable work. The historical October10 pause below is superseded for this scope. LMS/release/unrelated changes remain outside scope. Current reasoning strength is sufficient; tell the user before any needed increase.
- Process source data and all eligible additions first, then one combined verification; after a failure recheck only affected checks. Do not replay frozen checkpoint152 projection helpers. Preserve the huge unrelated dirty diff and existing user data.
- Current pass evidence lives in `work/university-research/resume-20261011/`. DEU new official closure126 identities intersect original543 in7, retained536 are NOT proven open. SNUE/CUE/CNUE current ordinary clocks remain unresolved; CUE is **진주교대**, CJE is 청주교대. CNUE newly acquired official room guide prints4–15 clocks in a2021 screenshot, not yet current2026 proof; do not extrapolate1–3.
- Integrated6 datasets/12 courses/+172 exact dated meeting blocks in one pass: KOREATECH2 Tuesday blocks28, KHU2 professor-specific Monday blocks26, SKKU5 directly dated offerings86, DONGA3 own-campus/time/week groups32. Unassigned rooms remain blank. ART2069 has unresolved61103 versus concrete studio-name mapping, so26 added blocks have blank rooms; source room61103 and original descriptions preserved. Existing other courses and all previous reservations preserved byte/object evidence. Added no inferred external intensive courses, makeups, unassigned teachers, prerecorded attendance, conflicting dates or other-section templates.
- SKKU43 existing date-bearing attachments all adjudicated; GEDT017-47 conditional18 blocks remain separate, NOT integrated. EPN2004 conflicting11/23 held. DGIST373 holds have no eligible additions. KAU current official closure image still returns403 through a normal public request; no bypass. All source-only packets and before-integration bytes retained. Do not rerun integration script or overwrite those baselines.
-36 unique related tests passed across the one combined run and narrow corrections. Initial new-test field-name/map-identity matcher errors corrected only in that test; product needed no corrections after verification. Final changed-test analyzer clean. Mac Debug build passed; canonical ~/Applications/Daily Test.app updated IN PLACE with unchanged3.6.0 identity/team/keychain entitlements; all timetable/academic JSON and182 logo source/built/installed hashes and strict signatures verified. Generated duplicate removed; no launch, other-platform build/live acceptance or production/data/account/keychain change. Backup /private/tmp/daily-test-before-resumed-sources-20261011.tar.gz. See verification-receipt.json/install-receipt.json in current pass folder.
- Full85 support remains incomplete; source integrations85 and packaged timetable81 are NOT whole operating completion. Four timetable integrations remain unconnected: 동의대·서울교대·진주교대·춘천교대. No university proven impossible. Other source-dependent per-course holds remain. All previously recorded22 test failures remain resolved. Current actual coverage is current-packaged-coverage.json, not older149/152 count summaries. Current source agents/SDK/install tasks completed; further progress depends on new exact native source evidence, not repeating SDK checks or frozen projection. Only shared model/storage and Mac installation verified; iPhone/Android/Windows/Linux live/device acceptance unverified.

## #1346 가져온 반복의 시간대 — 2026-12-25

- 가져온 반복은 `importedRecurrence`로만 저장용 규칙을 만든다. 원본 시간대(`ExternalCalendarEvent.timeZone`, 네이티브 `timeZone`)와 기기의 날짜 차이만큼 요일·날짜를 옮기고, 옮길 수 없으면 원문(`rawRule`)으로 남긴다. `recurrenceFromRrule`은 원문을 원본 날짜 그대로 읽는 함수다.
- `UNTIL`은 마지막 유효 회차의 기기 날짜로 저장한다. 이미 가져온 일정은 고쳐지지 않는다. 실제 Google 계정·iPhone·Android 기기는 미확인.

## #1470 아직 게시되지 않은 달 — 2026-12-25

- 고려대·부경대·서울시립대는 일정이 **시작하는** 마지막 달 뒤의 빈 달만 허용한다(`checkUnpublishedMonths`). 서울시립대는 달마다 "자료가 없습니다." 행이 있어야 하고, 한성대는 연간·12월 페이지가 모두 비었을 때만 12월을 비워 둔다.
- 동국대 WISE는 게시 전 달의 행이 아예 없어 잘린 응답과 구분할 수 없으므로 12달이 모두 있을 때까지 실패로 둔다.
- 학교 사이트의 실제 2027년 응답으로는 실행하지 못했다.

## Regional branch auto-selection — Mac updated 2026-10-11

- Latest request: choosing a university through a regional filter automatically selects its local administrative campus, e.g. 고려대 서울→서울캠퍼스 / 세종→세종캠퍼스. Applied generically to all campusSelectionRequired institutions from existing sourced campusLocations, using identical province/경기남북/천안아산 classification. No guessed campus-name or region-string matching.
- A university tap in a new region overrides its previously selected out-of-region branch. Matching campus identity persists through existing save/Drive settings flow. Overall unfiltered selection and same-region multiple branches keep existing manual picker; unified universities remain unified. Yonsei Incheon maps to the sourced main administrative record containing its international location; Future maps to 강원.
-29 relevant tests passed in one combined run;4-file analyzer no issues. Includes ten regional branch selection cases, actual Sejong saved id, absent region match and same-region Changwon ambiguity. Existing account/filter/map/logo/save regressions passed. Mac Debug build and canonical ~/Applications/Daily Test.app in-place update verified with unchanged version3.6.0/bundle/team/keychain entitlements, source/built/installed asset hashes and signatures. No app launch or other-platform build/device acceptance.
- Evidence work/academic-region-campus-20261011/{tests.log,analyze.log,mac-build.log,verification-receipt.json,install-receipt.json}. Backup /private/tmp/daily-test-before-region-campus-20261011.tar.gz. Prior symbol/map correction and Jungseok missing-logo exception preserved. No unrelated university support or release completion claim.

## #1373 잠긴 동안의 키보드 입력 차단 — 2026-12-25

- 잠금 화면 뒤의 본문은 `ExcludeFocus` 안에 둔다. `Offstage`만으로는 커서와 입력 연결이 끊기지 않는다.
- 남은 확인: Mac과 Windows에서 실제 키보드로, 검색칸에 커서를 둔 채 잠긴 뒤 친 글자가 들어가지 않는지.

## Symbol-only logos and compact map — Mac updated 2026-10-11

- User clarified: exclude separately attached school-name wordmarks; letters originally inside the crest are allowed. Use actual school graphics only, never an invented/group substitute.182 selectable institutions now have source-attributed standalone marks/crests on existing white rounded left tiles. Source manifest docs/university_logo_sources.json records originals and extraction rectangles; full manual contact sheet in work/academic-symbols-20261011/prepared-review.png. Official symbol-only school assets replace mixed signatures where available; official UI emblems for KAIST/UNIST/KENTECH/Silla, standalone GIST/Kangwon/KNUH, school-only SSIT crest, and portal school crests retained. Do not interpret image decoding as proof of source authenticity.
- Jungseok authentic clean original not acquired. User explicitly approved NO logo until its actual original is obtained. Removed rejected Hanjin symbol from assets and installed bundle; selectable school still available without leading logo. Explicit unavailable status in source manifest and region metadata. No further corporate substitution.
- User approved translating distant west islands closer while preserving mainland/island shapes and narrowing map panel to artwork width, giving remainder to list. Western ring translation preserves each ring shape; complete map fits uniform scale without map scrolling/panning/cropped hidden regions. East offshore distance remains compressed, no labels/enlarged island inset. Profile panel width follows available height and map aspect instead of fixed4:5 flex. Existing campus captions/filter/search/save/account data preserved.
-27 relevant tests passed in ONE combined run;5-file analyzer no issues. Manual full asset sheet plus light/dark Flutter captures reviewed. Includes all182 asset decoding, explicit missing-logo exception, map fit, western ring shape preservation, anchor labels, no map scroll, narrow/large-font/account/filter/save coverage. No unrelated university original-processing suite repeated.
- Mac Debug build passed, canonical ~/Applications/Daily Test.app updated IN PLACE with unchanged bundle identity/version3.6.0/team/keychain entitlements. Source/built/installed academic/timetable JSON and182 PNG hashes, removed substitute absence and strict signatures verified. Backup /private/tmp/daily-test-before-symbol-only-logos-20261011.tar.gz; generated duplicate removed. Spotlight only canonical app. Did NOT launch/restart app; no live acceptance or other-platform build claim.
- Evidence work/academic-symbols-20261011/{tests.log,analyze.log,profile-light.png,profile-dark.png,mac-build.log,verification-receipt.json,install-receipt.json}. Follow-up only genuine Jungseok original acquisition; broader university-expansion completion NOT claimed.
- Judgment boundary recorded in global ~/.codex/AGENTS.md and repository AGENTS.md, with requested memory note extensions/ad_hoc/notes/2026-10-11-explicit-design-no-substitution.md. Ask before materially changing specified targets/criteria, wait for answer for dependent changes; explicit delegation applies only to that question's scope.

## #1519 Windows와 Linux 창의 최소 크기 — 2026-12-25

- 최소 크기는 640x480이다(`windows/runner/main.cpp`, `linux/runner/my_application.cc`). 달력 도구 모음에 버튼을 더하면 이 폭에 들어가는지 `test/widget_test.dart`의 #1519 테스트로 확인한다.
- 남은 확인: 실제 Windows 배율 100%, 150%, 200%와 Linux에서 창을 가장 작게 줄였을 때.

## Prior regional UI installation — superseded by symbol/map correction above

- Latest request supersedes literal offshore distance: maximize complete map in available bounds without map scroll. Mainland and Jeju/western island outlines retained; Ulleungdo/Dokdo translated closer to mainland to compress ocean distance only. Their native relative shape scale retained; no labels/insets/enlargement/leader lines. Compact buttons remain geographical anchors. List scroll and fixed search retained.
- All183 selectable institutions have offline bundled logo/mark assets on the LEFT inside64x48 WHITE rounded tiles with6px padding and preserved aspect, both themes. Sources in docs/university_logo_sources.json; assets/academic/logos/ registered in pubspec.181 initial academyinfo assets included8 generic default marks, all replaced from school sites; police/SSIT acquired separately. Explicit exception: no independent Jungseok College logo found; its publicly listed shared Hanjin group symbol is used, extracted from official group/company image WITHOUT Hanjin KAL wordmark. SSIT official white monochrome mark rendered Samsung blue for white-surface contrast via logoForegroundColors metadata. No runtime network fetch.
-19 regions/all183 memberships: 원주→강원, 청주→충북, 경산→경북; retain 천안아산, 경기남부/북부, 광주/전남. 삼성전자공과대학교 경기남부 (경기 용인 / 경기 수원), explicitly user-confirmed location. Multi-region campuses shown in each relevant region. Single-campus captions precise province/municipality, multi-campus captions official names (공주 / 천안 / 예산). Account save, legacy identities, administrative branch selector, support gates and timetable/calendar originals unchanged.
-26 unique related tests passed across combined run24pass/2 assertion failures and corrected narrow runs. Failures were asserting a lazily unbuilt logo tile before searching; test assertions moved after search. Subsequent image-only whitespace trims rechecked by all183 image decoding, light/dark captures awaited image decoding then reviewed. Five-file analyzer clean. No repeated full university suite. Other native platforms/device acceptance not performed.
- Mac Debug succeeded; canonical ~/Applications/Daily Test.app updated in place. Identity/team/keychain entitlements, deep strict signature, changed kernel, all academic/timetable JSON and ALL183 logo source/built/installed hashes verified. Generated duplicate build app removed/unregistered; Spotlight resolves canonical only. Data/accounts/keychain/production preserved; no launch/restart, release or other platform installation. Running processes may need user restart.
- Current evidence work/academic-region-logos-20261011/ (verification-receipt.json, install-receipt.json, source caches and actual Flutter renders). Earlier work/academic-region-ui-correction-20261011/ and work/academic-region-ui-20261011/ retained as superseded historical UI evidence. Broader university expansion is separately paused/outstanding; no full-support claim.

## #1557 버그 제보의 날짜와 영어 문장 — 2026-12-25

- 사용자가 쓴 제보 글은 `sanitize_report_text`, 자동 오류 보고는 `sanitize_error_text`로 가린다. 뒤의 규칙은
  앱의 `sanitizeErrorText`와 짝이므로 한쪽만 바꾸지 않는다.
- 운영 서버에 `tool/analytics_receiver.py`를 다시 배포해야 적용된다(`docs/ANALYTICS_DEPLOYMENT.md`). 아직 배포하지 않았다.

## Persistent instructions

- Follow [AGENTS.md](AGENTS.md) and the applicable global/workspace instructions. Product/platform/sync/release/install rules remain authoritative there.
- Communicate facts independently: distinguish verified facts, estimates, unknowns and historical evidence; do not agree merely to appease.
- Complete the requested work scope before combined verification/review. After fixing failures, recheck only changed/directly affected scope unless broader impact or mandatory checks require more. Do not repeat full tests/build/install per small packet.
- Preserve existing unrelated dirty/untracked work, user data, accounts and secure storage.

## #1375 일정 저장·이동·삭제 실패 안내 — 2026-12-25

- 편집 창이 돌려준 내용은 `saveEditorDraft`로 저장합니다. 쓰기가 실패하면 입력한 내용(`failedDraft`)으로 편집 창을 다시 엽니다. 새 일정은 다시 시도해도 같은 ID를 씁니다.
- `EventCommandService`는 쓰기가 안 됐을 때만 예외를 던집니다. 저장 뒤의 알림·동기화 실패는 던지지 않아야 편집 창이 다시 열리지 않습니다.

## #1361 쓰지 않는 코드 정리 — 2026-12-25

- 검색 화면은 달력 안의 검색(`_InlineSearchPanel`) 하나뿐이다. 매일 반복 알림 옵션(`repeatsDaily`)은 없앴고, Linux에 남은 옛 기록의 값은 무시하고 한 번만 알린다.

## Source validation22 — completed 2026-10-11

- User authorized resolving every recorded22 failure, combined verification after corrections and Mac update. All22 original failures in17 files resolved;34 related tests passed across combined and narrow correction checks. Analyzer clean; no repeated whole suite. Historical logs and original test snapshots retained in `work/source-validation22-20261011/`; see `resolution-receipt.json` for per-failure native evidence and results.
- Actual data corrections: Mokpo102 dated courses now retain own Sept1–Dec7 period; Hanyang2 courses/31 sessions store unassigned rooms as blank while preserving native room labels. Exact audit proves all other fields/dates unchanged. Other corrections adjudicate source-reviewed additional clocks/rooms/exams and explicit delivery modes against old hold expectations. Tests still check original native fields, dates, exclusions, restored values and mode selection; no test skipped or failure masked.
- Mac test updated in place at canonical path with same identity/team/keychain entitlements; source/built/installed148 timetable JSON hashes and deep strict signatures verified. Existing build state removed native-asset binaries on first build; retry regenerated them and build passed. Archive backup retained, generated duplicate app unregistered/removed, Spotlight resolves only canonical app. No launch or data/account/production change. See `install-receipt.json`.
- Shared catalog changes apply on all platforms; only Mac native build/install verified. Full university completeness, live source refresh, UI/device and cross-device acceptance remain unverified. Broader source acquisition and LMS remain paused; there are no outstanding failures from this recorded22 scope. Do not rerun frozen152 projection helpers.

## #1483 macOS 메뉴 막대 — 2026-12-25

- 메뉴 제목은 `MainFlutterWindow.swift`의 `DailyMacMenu.titles`에 네 언어로 있고, 앱 언어를 `daily/mac_menu` 채널로 받는다. `MainMenu.xib`에 항목을 더하면 이 표에도 넣는다(`macos_menu_titles_test.dart`가 검사).
- 실제 Mac에서 메뉴 문구, ⌘, 와 잠금 중 동작을 확인해야 한다.

## Mac test installation — Spotlight cleanup 2026-10-10

- Canonical installation: `~/Applications/Daily Test.app`. Removed generated launchable build copy and unregistered its path plus the stale Trash registration. LaunchServices and Spotlight each resolve exactly one test app; production app, user data and accounts untouched. Physical Trash contents were not accessible and were not deleted.
- October10: installed binaries matched checkpoint152; October11 baseline repair supersedes that build (receipt below). User authorized October10 restart; the canonical app was reopened and its running main executable, debug library and App framework inodes match the latest installed binaries (PID77161). See `work/university-research/resume-batch-20261010/spotlight-cleanup-receipt.json`.
- Future in-place updates must unregister and remove the generated launchable build copy after installation checks; retain backups as archives rather than duplicate `.app` bundles.

## Timetable baseline repair — resumed 2026-10-11

- User reaffirmed the implementation baseline: expanded university timetable support must follow the existing Sangmyung, Dankook and Chonnam behavior. Compare those existing flows and data representations before choosing a fix; do not introduce an independently invented presentation as the default.
- Screenshot shows a collapsed course search card listing every dated meeting across the semester. Confirmed source: `university_course_page.dart` renders all `course.meetings` in the always-visible subtitle, outside the expanded details. Expansion introduced dated meeting data without adequately accounting for the existing card behavior.
- Agent incorrectly proposed a new summary/detail design instead of first applying the established university baseline. That proposal is not approved. The installation/build identity checks did not establish correct timetable UI behavior.
- October10 record-only pause superseded by October11 explicit request to implement the established baseline, verify after all changes, and update Mac Test. This repair covers course search cards and saved class information: render distinct weekday/time/room rows, retaining differing rooms/times. No new date-list/details design. Exact dated meetings, original clocks, editing, occurrence matching, overrides, storage and Drive JSON remain untouched.
- Verification after implementation: 5 new baseline/display tests passed (all six SMU/DKU/JNU campus assets, light/dark dated search, explicit-mode addition/date preservation, saved details, dated serialization/occurrences). Existing panel/UI34 and dated/store/sync47 passed. Initial new-test setup failures (wrong schema, missing ProviderScope/mode selection) corrected and only new test file rerun. Changed-scope analyzer clean. Evidence: `work/timetable-baseline-20261011/`.
- Mac Debug build succeeded using existing workspace and test-only deployment14.0. Canonical `~/Applications/Daily Test.app` updated in place; identity/team/secure-storage entitlements, signatures, changed compiled kernel and all148 timetable JSON source/built/installed hashes verified. Backup archive retained; generated build app unregistered and removed, Spotlight resolves only canonical app. No launch or production/data/account/keychain change. Receipt: `work/timetable-baseline-20261011/install-receipt.json`. Broader university expansion remains outstanding; its22 source/data failures were subsequently resolved in the section above; this repair does not establish complete university support. Shared Flutter repair applies to all platforms; only Mac build/install checked, other native platforms and live device UI acceptance unverified.

## #1404 시간표 테스트 정리 — 2026-12-25
단과대 분류 집계는 `test/support/organization_gaps.dart`, 저장·복원 검사는 `test/support/drive_round_trip.dart`를 같이 씁니다.
원문이 저장소와 Git 기록에 없는 강원대·경북대 도구 테스트를 지웠습니다. 용인대 도구 테스트는 CI에서 실행하고 `pdfplumber`가 필요한 1개만 건너뜁니다.
## #1567 Linux 업데이트 잠금 범위 — 2026-12-25

- `packaging/linux/update`는 파일을 바꾸는 설치 단계에서만 실행 잠금을 쥔다. 저장소 확인·내려받기 앞뒤로 앱 실행 여부를 두 번 본다. 실제 Linux 데스크톱에서 내려받는 동안 앱이 바로 켜지는지는 아직 확인하지 않았다.

## #1401 시간표 도구 정리 — 2026-12-25

시간표 도구는 `tool/timetable/asset_json.py`의 `write_asset`으로만 자료를 저장하고, 불러오기만으로 실행되지 않습니다.
`import_*`를 다시 실행하면 뒤 단계 결과가 사라지므로 `docs/TIMETABLE.md`의 실행 순서를 따릅니다. 배포 자료는 바뀌지 않았습니다.
## #1488 중앙대 폐강 표시 강좌 확인 남음 — 2026-12-25

- 중앙대·국민대·용인대 변환 도구도 이제 폐강 표시가 있는 강좌를 빼지 않고 비고에만 적는다. 중앙대 배포 자료(서울 2,408개, 다빈치 1,589개)는 예전 도구로 만들어 빠진 강좌가 있을 수 있다. 학교 사이트에 접속되는 곳에서 `fetch_cau_public.py` → `import_cau.py`로 다시 받아 수를 비교할 것.

## Other historical/deferred work

- Coursemos authentication: independent mobile token/session behavior is not established. Authentication research is deferred; do not restart experiments or login listeners without a separate request. See [session evidence](docs/ISSUE_88_SESSION_EVIDENCE.md) and [SSO research](docs/ISSUE_88_SSO_EXPIRATION_RESEARCH.md).
- University Coursemos discovery is a separate [research list](docs/COURSEMOS_UNIVERSITY_DISCOVERY_2026-10-07.md), not additional LMS support.
- Daily Study website is separate: `outputs/daily-study/`, not in this repository. Personal use now embeds the dashboard in the Chrome/Edge extension (no server required). 2026-10-13: 16 Node and 28 anonymous browser checks passed; Chrome 1.1.1 installed (kjfbfkihcfelngdmkkcacekipafbhaad). Live collection reached connected state and displayed 13 pending assignments, 2 pending lectures, 21 notices; coverage warnings remain. Added collection progress and automatic recovery after direct school-tab login; 29 browser and 4 focused recovery checks passed.
- Release 3.6.0 and earlier platform/auth/design decisions are historical entries; verify current source/artifacts before reuse.

## #1570 작업 폴더별 빌드 폴더 — 2026-12-25

- `tool/flutter.sh`는 `build`를 작업 폴더마다 다른 `/tmp/daily-flutter-build-<번호>`로 연결한다. 옛 공용 폴더 연결은 다음 실행 때 저절로 바뀌고, 옛 `/tmp/daily-flutter-build` 폴더는 남으므로 필요 없으면 직접 지운다.
- `tool/flutter.ps1`에는 `-d`, `-v` 같은 짧은 옵션을 넘길 수 없다. `--device-id`, `--verbose`를 쓴다.

## #1513 main 커밋마다 CI 끝까지 — 2026-12-25

- Platform Builds의 동시 실행 그룹은 main push면 커밋 SHA, PR·수동 실행이면 ref다. 한 번에 여러 PR을 병합하면 실행이 모두 대기하므로 macOS 작업이 오래 걸릴 수 있다.

## #1350 종일 일정의 저장 날짜 — 2026-12-28

- DB의 종일 일정은 저장할 때 있던 지역의 자정 시각 그대로 두고, 읽을 때 그 시각에서 날짜를 되찾는다. DB 이전은 없다. 규칙은 `lib/features/events/data/stored_all_day_dates.dart`와 `DailySiriCalendar.storedAllDay`(Swift)에 있고 함께 고쳐야 한다. `event_records`를 직접 읽는 새 코드도 이 함수를 거쳐야 한다.
- 실제 기기에서 시간대를 바꾸는 확인은 하지 않았다.

## #1922 광고 — 2026-12-28

- AdMob 배너(320x50)의 자리. 코드는 `lib/features/ads/`.
  - 위에 고정(`AdBanner.fixed`): 좌우로 넘기는 월간, 주간·일간 목록 방식(폰은 일주일 줄 바로 아래), 시간표, 잊모기, 스크롤 디자인의 월간. 창 높이가 600보다 낮으면 없다.
  - 함께 스크롤(`AdBanner`): 위아래로 넘기는 월간의 달 사이, 주간·일간 스케줄 방식의 시간 사이, 빠른 보기의 날짜 사이(약 한 화면에 하나), 일정 추가 화면의 칸 사이(수정·템플릿 화면에는 없다).
  - 날짜를 눌러 여는 시트: 목록 아래에 고정(`adBelow`).
  - 일정 목록 끝(`DayListAd`): 같은 화면에 다른 광고가 보이지 않을 때만.
- 스케줄 방식의 광고는 정오에서 가장 가까운, 진행 중인 일정이 없는 정각에 들어간다(`scheduleAdMinute`). 그 아래 시각은 광고 높이만큼 내려가므로 시각과 위치의 계산은 모두 `_HourScale`을 거쳐야 한다.
- 하단 메뉴 바로 위에는 고정하지 않는다. AdMob 정책이 누를 수 있는 내용과 하단 메뉴 사이에 낀 배너를 금지한다. 누를 수 있는 칸 바로 옆 배너도 피하라고 하므로 위아래 여백을 줄이지 않는다.
- 목록이 보이는 동안 앱이 1분마다 새 광고를 요청한다. 실제 광고 단위를 만들 때 AdMob 콘솔의 자동 새로고침은 꺼야 한다.
- `adsAllowedProvider`의 기본값은 false라 지금은 아무에게도 보이지 않는다. 구독 기능은 구독자·체험·기존 사용자가 **아님이 확실할 때만** true로 바꿔 끼운다. 확인 중이거나 확인에 실패하면 false다.
- 개발용 확인: `--dart-define=DAILY_SHOW_TEST_ADS=true` (Google 테스트 광고).
- 광고는 하나를 모든 자리가 나눠 쓴다. 화면에 가장 잘 보이는 자리로 옮겨 가고, 위에 창이 덮인 자리에서는 새로 요청하지 않는다. 일정 목록을 화면 밖에 미리 만들어 두는 곳은 `DayListAdScope(inSight: false)`로 감싸야 광고가 보이는 목록으로 간다.
- 연결하기 전에 할 일: 실제 앱 ID·광고 단위 ID로 교체, AdMob 콘솔의 동의 메시지 게시, 처리방침 게시와 스토어 답변 입력(초안은 `docs/STORE_SUBMISSION.md`·`docs/GOOGLE_PLAY_SUBMISSION.md` 맨 위, #1942).
- iOS는 `AppDelegate`에서 광고 SDK의 위치 수집을 끈다. Android SDK에는 같은 설정이 없고 날씨용 대략적인 위치를 쓴다고 보고 처리방침과 스토어 답변을 적었다(#1940).
- 광고 동의(#1941, `ads_consent.dart`): 첫 광고 요청 직전에 Google UMP로 확인하고, 허용 답이 있을 때만 요청한다. 확인 실패도 요청하지 않는다. 다시 바꾸는 메뉴는 설정 > 개인정보 및 잠금에 필요한 사람에게만 보인다. AdMob 콘솔에서 동의 메시지를 게시해야 실제 창이 뜬다. 유럽 시험은 시뮬레이터에서 `--dart-define=DAILY_SHOW_TEST_ADS=true --dart-define=DAILY_TEST_ADS_EEA=true`.

## Historical lookup

The full original agent history through October 9 (`docs/archive/AGENT_MEMORY_THROUGH_2026-10-09.md`) is not in this repository. University work from October is in [the archived notes](docs/archive/AGENT_MEMORY_UNIVERSITY_2026-10.md); supported universities are listed in [README](README.md). Old entries saying “continues”, “running”, “next” or granting execution are historical; the current state above takes precedence. Relative paths in the original history are interpreted from the repository root.

[Codex setup and skill routing](docs/CODEX_SETUP.md) describes project guidance. It contains dated inspection/test results that are not current validation claims.
