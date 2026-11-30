# 문구 전수 목록 (이슈 1259)

origin/main 기준으로 사용자에게 보이는 한국어 문구의 모든 출처를 모았어요.

## 출처별 개수

- `.tr(` 호출: 960곳, 36개 파일 (`context.tr(` 953곳 + `dialogContext.tr(`·`routeContext.tr(` 7곳)
- 번역 사전 항목: 언어마다 998개 (en·ja·zh_Hant 키가 서로 같아요)
- 소스 안의 한글 문자열(주석·사전 제외)을 묶어서 센 것 + 사전 키 = 점검 대상 1671개 (`tr` 호출 문구 전부 포함)
- 판정: 바꾼 것 453개, 이미 쉬운 말이라 둔 것, 데이터라서 둔 것(학교·학과 이름, 파서 비교 값, 정규식, 서버로 가는 값) 나머지
- 이미 바꾼 LMS 로그인 실패 문구(`LmsLoginFailure.message`)는 39개가 그대로예요.
- 네이티브 문구(안드로이드 `strings.xml`, iOS·macOS `InfoPlist.strings`, 위젯·단축어)는 [COPY_TONE_NATIVE_CHANGES.md](COPY_TONE_NATIVE_CHANGES.md)에 따로 있어요.

## 누락이 없다는 근거

1. `context.tr(` 호출을 HEAD 소스에서 정규식으로 다시 세어, 모든 한국어 키가 점검 대상 목록에 있는지 대조했어요(없는 키 0개).
2. 소스의 모든 문자열 리터럴을 따로 파싱해 한글이 든 것을 전부 목록에 넣었어요(주석 제외). 보간(`${}`) 안의 `tr`도 정규식으로 따로 확인했어요.
3. 새 테스트 `test/core/localization/copy_completeness_test.dart`가 네 언어 키 일치, 자리표시자 일치, 정적 `tr` 키의 번역 존재, 금지 용어(세션·쿠키·토큰·캐시 등)를 매번 검사해요.
4. 이번에 새로 찾은 빈틈: 설정 화면의 번역 없는 문구 7개는 `tr`로 감싸 네 언어를 넣었어요.

## `context.tr(` 호출 파일별 개수 (HEAD)

| 파일 | 호출 |
| --- | --- |
| lib/features/settings/presentation/settings_page.dart | 251 |
| lib/features/events/presentation/event_editor_dialog.dart | 95 |
| lib/features/calendar/presentation/month_calendar_page.dart | 75 |
| lib/features/timetable/presentation/timetable_page.dart | 61 |
| lib/features/settings/presentation/lms_settings_page.dart | 59 |
| lib/features/onboarding/presentation/welcome_page.dart | 47 |
| lib/features/events/presentation/event_details_panel.dart | 44 |
| lib/features/timetable/presentation/university_course_page.dart | 42 |
| lib/app/daily_app.dart | 37 |
| lib/features/settings/presentation/siri_activity_log_page.dart | 28 |
| lib/features/settings/presentation/academic_profile_page.dart | 25 |
| lib/features/timetable/presentation/timetable_term_picker.dart | 23 |
| lib/features/timetable/presentation/timetable_settings_page.dart | 22 |
| lib/features/chat/presentation/chat_input_bar.dart | 18 |
| lib/features/settings/presentation/calendar_import_page.dart | 17 |
| lib/features/imogi/presentation/imogi_page.dart | 16 |
| lib/features/events/presentation/event_templates_page.dart | 13 |
| lib/features/events/presentation/frequent_places_field.dart | 11 |
| lib/features/onboarding/presentation/analytics_consent_page.dart | 11 |
| lib/features/events/presentation/lms_event_status.dart | 9 |
| lib/core/update/update_required_view.dart | 7 |
| lib/features/settings/presentation/category_color_picker.dart | 7 |
| lib/features/onboarding/presentation/update_features_gate.dart | 6 |
| lib/features/settings/presentation/academic_management_page.dart | 5 |
| lib/features/search/presentation/search_page.dart | 5 |
| lib/features/events/presentation/event_template_actions.dart | 5 |
| lib/app/startup_gate.dart | 3 |
| lib/app/daily_bootstrap.dart | 3 |
| lib/features/settings/presentation/university_region_map.dart | 3 |
| lib/features/timetable/presentation/timetable_schedule.dart | 3 |
| lib/features/timetable/presentation/weekly_timetable_grid.dart | 3 |
| lib/features/calendar/widgets/schedule_timeline_view.dart | 2 |
| lib/features/settings/presentation/academic_calendar_page.dart | 1 |
| lib/features/calendar/widgets/calendar_event_drag_layer.dart | 1 |
| lib/features/events/presentation/event_completion_action.dart | 1 |
| lib/features/imogi/presentation/imogi_tab_icon.dart | 1 |

## 바뀐 줄 수 (파일별, 소스 diff 기준)

| 파일 | 줄 |
| --- | --- |
| lib/core/localization/app_localizations.dart | 1528 |
| lib/features/settings/presentation/settings_page.dart | 103 |
| lib/core/sync/google_drive_auth_service.dart | 74 |
| lib/core/sync/google_drive_sync_service.dart | 45 |
| lib/app/daily_app.dart | 29 |
| lib/features/events/presentation/event_editor_dialog.dart | 29 |
| lib/features/settings/presentation/lms_settings_page.dart | 27 |
| lib/core/sync/startup_sync_gate.dart | 26 |
| lib/core/academic/academic_strings.dart | 20 |
| lib/features/calendar/presentation/month_calendar_page.dart | 18 |
| lib/core/auth/apple_sign_in_service.dart | 14 |
| lib/core/migration/todo_database_migration_service.dart | 14 |
| lib/features/onboarding/presentation/welcome_page.dart | 13 |
| lib/features/timetable/presentation/university_course_page.dart | 13 |
| lib/core/weather/weather_strings.dart | 11 |
| lib/features/timetable/presentation/timetable_page.dart | 11 |
| lib/features/settings/presentation/siri_activity_log_page.dart | 9 |
| lib/features/timetable/presentation/timetable_settings_page.dart | 9 |
| lib/core/notifications/local_notification_service.dart | 7 |
| lib/core/support/bug_report_service.dart | 7 |
| lib/features/events/presentation/event_details_panel.dart | 7 |
| lib/features/settings/presentation/academic_profile_page.dart | 7 |
| lib/features/timetable/presentation/timetable_term_picker.dart | 7 |
| lib/features/events/presentation/event_template_actions.dart | 6 |
| lib/features/chat/application/rule_based_schedule_parser.dart | 5 |
| lib/features/imogi/presentation/imogi_page.dart | 5 |
| lib/features/settings/presentation/calendar_import_page.dart | 5 |
| lib/core/update/update_required_view.dart | 4 |
| lib/features/onboarding/presentation/analytics_consent_page.dart | 4 |
| lib/core/calendar_import/google_calendar_source.dart | 3 |
| lib/features/chat/application/gemini_schedule_parser.dart | 3 |
| lib/features/chat/presentation/chat_input_bar.dart | 3 |
| lib/features/events/presentation/event_templates_page.dart | 3 |
| lib/features/events/presentation/lms_event_status.dart | 3 |
| lib/features/settings/presentation/lms_login_page.dart | 3 |
| lib/app/daily_bootstrap.dart | 2 |
| lib/app/startup_gate.dart | 2 |
| lib/core/notifications/recoverable_notification_service.dart | 2 |
| lib/core/security/biometric_auth_service.dart | 2 |
| lib/features/onboarding/presentation/update_features_gate.dart | 2 |
| lib/features/events/presentation/event_completion_action.dart | 1 |
| lib/features/events/presentation/frequent_places_field.dart | 1 |
| lib/features/search/presentation/search_page.dart | 1 |

## 번역 경로가 없어 한국어만 고친 문구 (보류)

아래는 화면에 보이지만 번역 함수를 거치지 않거나, 문구를 조립해 쓰는 곳이라 사전으로 번역되지 않는 문구예요. 한국어만 바꿨어요. 번역 경로를 만드는 일은 별도 이슈로 다뤄야 해요.

- $_desktopPlatformLabel Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.
- $completionMessage · 읽을 수 없는 ${_skippedUnreadableDocuments.join('·')} 데이터는 건너뛰었어요
- $completionMessage · 읽을 수 없는 일정 파일 $_skippedCorruptEventFiles개는 건너뛰었어요
- $month월 $day일은 없는 날짜예요. 날짜를 다시 확인해 주세요.
- ${match.group(0)!.trim()}은 없는 시각이에요. 시각을 다시 확인해 주세요.
- ${month.month}월 $day일은 없는 날짜예요. 날짜를 다시 확인해 주세요.
- Apple 계정 연결을 해제할까요? iCloud 저장 기능은 아직 제공되지 않아 저장 내용 초기화는 사용할 수 없어요.
- D-day 표시가 켜진 일정에 적용해요.
- Daily PIN 잠금에 생체인식 잠금 해제를 사용해요.
- Daily 앱 잠금을 해제하려면 본인 확인이 필요해요.
- Daily 잠금을 풀려면 생체 인증이 필요해요.
- Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.${detailText.isEmpty ? '' : ' ($detailText)'}
- Google Drive를 연결하는 중 문제가 생겼어요.${detail.isEmpty ? '' : ' ($detail)'}
- Google 캘린더를 연결하지 못했어요. 다시 시도해 주세요. (${response.statusCode})
- PIN 대신 Face ID 또는 Touch ID로 잠금을 해제할 수 있어요.
- PIN 대신 Touch ID 또는 Apple Watch로 잠금을 해제할 수 있어요.
- PIN을 4자리 이상 입력해 주세요.
- Touch ID 또는 Apple Watch를 Daily PIN 잠금에 사용해요.
- iCloud 저장 기능이 추가되면 사용할 수 있어요.
- {year}년 1월–12월 · 공식 제목과 캠퍼스 구분을 그대로 써요
- 가져온 일정을 지웠어요. 다시 가져오거나 다시 연결해도 돌아오지 않아요.
- 기상청의 한국 지역 단기예보만 보여 줘요. 지난 날짜나 예보가 없는 날에는 표시하지 않아요.
- 날씨 설정을 저장하지 못했어요.
- 마지막으로 받은 시각
- 선택하지 않은 기존 일정은 그대로 두고, 자동 갱신에서는 빼요.
- 시스템 잠금 방식으로 Daily 앱 잠금을 켜요.
- 아직 업데이트하지 않았어요
- 알림 정리 기록을 읽지 못했어요. 다시 시도해 주세요.
- 앱을 열 때 ${settings.appLockMethod.label}으로 확인해요.
- 앱을 열거나 돌아오면 하루 한 번 자동으로 확인해요
- 예보를 불러오지 못했어요.
- 이 기기에서 쓸 수 있는 생체인식이 없어요.
- 이 대학에서 가져온 일정만 지우고 연동을 해제해요. 개인 일정과 분류는 그대로 둬요. 지운 내용은 연결된 기기에도 반영되고, 다시 가져오거나 연결해도 돌아오지 않아요.
- 이 대학의 학사일정 연동은 준비 중이에요. 저장된 연결은 아래에서 관리할 수 있어요.
- 이전 계정 알림을 정리하지 못했어요. 알림 설정을 다시 시도해 주세요.
- 저장하지 못한 일정 {count}개가 있어요. 다시 업데이트해 주세요.
- 직접 바꾸거나 지운 일정 {count}개는 유지
- 학사일정을 불러오거나 저장하지 못했어요. 기존 일정은 그대로예요.
- 현재 위치 대신 선택한 지역의 예보예요.
- 현재 위치는 이 기기에서 가까운 예보 지역을 찾는 데만 써요. 기상청에는 예보 격자만 보내요. 위치와 예보는 Google Drive에 백업하지 않아요.
- 현재 위치를 사용할 수 없어요. 지역을 선택해 주세요.
