# 네이티브 문구 말투 변경 기록 (이슈 1259)

`docs/COPY_TONE_GUIDE.md` 기준으로 네이티브 문구를 다듬었어요. 표의 critical은 권한·개인정보·삭제 안내라서 뜻은 그대로 두고 말투만 바꾼 항목이에요.

- 바꾼 파일 12개, 바꾼 문구 133개 (언어별 1개로 셈)

## 전수 근거

검색 범위: `ios`, `macos`, `android`, `windows`, `linux`의 `.swift .kt .java .cpp .h .cc .m .plist .xib .storyboard .rc .xml .strings .xcstrings .json .arb` (Pods, build, third_party, .symlinks, ephemeral, .gradle 제외) 77개 이상을 한글 정규식으로 훑었어요. 영어 문구는 `Text(`, `title:`, `messageText`, `.error(`, `setTitle`, `localized(`, `IntentDialog`, `NotificationChannel` 등으로 따로 찾았어요.

한글 문구가 있는 파일 16곳(아래 목록, 테스트 2개 포함):

- ios/Runner/DailyWallpaperText.swift
- ios/Runner/AppDelegate.swift
- ios/Runner/Info.plist
- ios/Runner/ko.lproj/InfoPlist.strings
- ios/Runner/WallpaperIntents.xcstrings
- ios/Runner/DailyWallpaperModel.swift (주석만, 표시 문구 아님)
- macos/Runner/MainFlutterWindow.swift
- macos/Runner/Info.plist
- macos/Runner/ko.lproj/InfoPlist.strings
- windows/runner/flutter_window.cpp
- android/app/src/main/res/values-ko/strings.xml
- android/app/src/main/kotlin/com/littlebit0/dailycalendar/MainActivity.kt
- android/app/src/main/kotlin/com/littlebit0/dailycalendar/CalendarImportWorker.kt
- android/app/src/main/kotlin/com/littlebit0/dailycalendar/CalendarImportRows.kt (표시 문구 `제목 없음`, 이미 알맞아 둠)
- ios/RunnerTests/RunnerTests.swift, macos/RunnerTests/RunnerTests.swift (파서 테스트 입력·공휴일 식별자, 문구 비교 없음)

문구가 있는 영어·일·중 파일: android `values`, `values-ja`, `values-zh-rTW`, `values-b+zh+Hant`, ios·macos `en/ja/zh-Hant.lproj/InfoPlist.strings`. 뜻과 톤이 한국어 수정본과 이미 맞아 손대지 않았어요. `values-night`, `values-night-v31`, `values-v31`에는 `styles.xml`만 있고 문구가 없어요. `linux`에는 사용자에게 보이는 문구가 없어요.

## 변경 표

| 파일 | 이전 | 이후 | critical |
| --- | --- | --- | --- |
| `android/app/src/main/res/values-ko/strings.xml` | 오늘 등록된 일정이 없습니다 | 오늘 일정이 없어요 |  |
| `android/app/src/main/res/values-ko/strings.xml` | 등록된 D-day 일정이 없습니다 | D-day 일정이 없어요 |  |
| `android/app/src/main/res/values-ko/strings.xml` | DailyCalendar를 열어 위젯 데이터를 불러오세요 | DailyCalendar를 열어 위젯 정보를 불러와 주세요 |  |
| `android/app/src/main/kotlin/com/littlebit0/dailycalendar/MainActivity.kt` | 캘린더 가져오기가 취소됐습니다. | 캘린더 가져오기가 취소됐어요. |  |
| `android/app/src/main/kotlin/com/littlebit0/dailycalendar/MainActivity.kt` | 캘린더 권한 요청이 진행 중입니다. | 캘린더 권한 요청이 진행 중이에요. |  |
| `android/app/src/main/kotlin/com/littlebit0/dailycalendar/CalendarImportWorker.kt` | 캘린더 가져오기를 시작할 수 없습니다. | 캘린더 가져오기를 시작하지 못했어요. |  |
| `android/app/src/main/kotlin/com/littlebit0/dailycalendar/CalendarImportWorker.kt` | 캘린더를 가져오지 못했습니다. 다시 시도해 주세요. | 캘린더를 가져오지 못했어요. 다시 시도해 주세요. |  |
| `android/app/src/main/kotlin/com/littlebit0/dailycalendar/CalendarImportWorker.kt` | 캘린더 가져오기가 취소됐습니다. | 캘린더 가져오기가 취소됐어요. |  |
| `windows/runner/flutter_window.cpp` | 선택한 지도 서비스의 웹사이트가 기본 브라우저에서 열립니다. | 선택한 지도 서비스의 웹사이트가 기본 브라우저에서 열려요. |  |
| `ios/Runner/AppDelegate.swift` | 위젯 데이터 형식이 올바르지 않습니다. | 위젯 데이터를 읽지 못했어요. |  |
| `ios/Runner/AppDelegate.swift` | 위젯 공유 저장소를 열 수 없습니다. | 위젯 데이터를 열지 못했어요. |  |
| `ios/Runner/AppDelegate.swift` | 위젯 작업 잠금을 열 수 없습니다. | 위젯 작업을 시작하지 못했어요. |  |
| `ios/Runner/AppDelegate.swift` | 위젯 작업 잠금을 얻지 못했습니다. | 위젯 작업을 시작하지 못했어요. |  |
| `ios/Runner/AppDelegate.swift` | Google 인증이 이미 진행 중입니다. | Google 로그인이 이미 진행 중이에요. |  |
| `ios/Runner/AppDelegate.swift` | Google 인증 창을 완료하지 못했습니다. | Google 로그인 창을 마치지 못했어요. |  |
| `ios/Runner/AppDelegate.swift` | Google 인증 창을 열 수 없습니다. | Google 로그인 창을 열지 못했어요. |  |
| `ios/Runner/AppDelegate.swift` | 이 iOS 버전에서는 일정 알람을 사용할 수 없습니다. | 이 iOS 버전에서는 일정 알람을 쓸 수 없어요. |  |
| `ios/Runner/AppDelegate.swift` | 일정 알람 정보가 올바르지 않습니다. | 일정 알람 정보를 확인해 주세요. |  |
| `ios/Runner/AppDelegate.swift` | Daily의 알람 권한이 허용되지 않았습니다. | Daily의 알람 권한이 허용되지 않았어요. | critical |
| `ios/Runner/AppDelegate.swift` | 일정 알람 ID가 올바르지 않습니다. | 일정 알람을 찾지 못했어요. |  |
| `macos/Runner/MainFlutterWindow.swift` | 위젯 데이터 형식이 올바르지 않습니다. | 위젯 데이터를 읽지 못했어요. |  |
| `macos/Runner/MainFlutterWindow.swift` | 위젯 공유 저장소를 열 수 없습니다. | 위젯 데이터를 열지 못했어요. |  |
| `macos/Runner/MainFlutterWindow.swift` | 위젯 작업 잠금을 열 수 없습니다. | 위젯 작업을 시작하지 못했어요. |  |
| `macos/Runner/MainFlutterWindow.swift` | 위젯 작업 잠금을 얻지 못했습니다. | 위젯 작업을 시작하지 못했어요. |  |
| `macos/Runner/MainFlutterWindow.swift` | 일정이 시작되었습니다. | 일정이 시작됐어요. |  |
| `ios/Runner/ko.lproj/InfoPlist.strings` | Daily가 사용자가 선택한 일정 시각에 시스템 알람을 울리기 위해 사용합니다. | 선택한 일정 시각에 시스템 알람을 울리기 위해 알람 기능을 사용해요. | critical |
| `ios/Runner/ko.lproj/InfoPlist.strings` | Apple 캘린더의 일정을 Daily로 옮기기 위해 캘린더를 읽습니다. | Apple 캘린더의 일정을 Daily로 옮기기 위해 캘린더를 읽어요. | critical |
| `ios/Runner/ko.lproj/InfoPlist.strings` | Daily 앱 잠금을 안전하게 해제하기 위해 Face ID를 사용합니다. | Daily 앱 잠금을 안전하게 풀기 위해 Face ID를 사용해요. | critical |
| `ios/Runner/ko.lproj/InfoPlist.strings` | 달력 이미지 저장 버튼을 눌렀을 때만 사진에 추가합니다. 저장한 이미지를 잠금화면 배경으로 선택할 수 있습니다. | 달력 이미지 저장 버튼을 눌렀을 때만 사진에 추가해요. 저장한 이미지를 잠금화면 배경으로 고를 수 있어요. | critical |
| `ios/Runner/ko.lproj/InfoPlist.strings` | Signal에 캘린더 명령을 말할 때만 마이크를 사용합니다. | Signal에 캘린더 명령을 말할 때만 마이크를 사용해요. | critical |
| `ios/Runner/ko.lproj/InfoPlist.strings` | Signal에 말한 캘린더 명령을 실행하기 위해 음성을 텍스트로 변환합니다. | Signal에 말한 캘린더 명령을 실행하기 위해 음성을 텍스트로 바꿔요. | critical |
| `ios/Runner/ko.lproj/InfoPlist.strings` | 가까운 지역의 기상청 예보를 표시하기 위해 대략적인 위치를 사용합니다. 위치 권한 없이 직접 지역을 선택할 수도 있습니다. | 가까운 지역의 기상청 예보를 보여 주기 위해 대략적인 위치를 사용해요. 위치 권한 없이 직접 지역을 고를 수도 있어요. | critical |
| `ios/Runner/ko.lproj/InfoPlist.strings` | 날씨 지역 자동 설정을 사용할 때 대략적인 위치로 가까운 기상청 예보 지역을 찾습니다. 백그라운드에서 위치를 추적하지 않으며, 위치 권한 없이 직접 지역을 선택할 수도 있습니다. | 날씨 지역 자동 설정을 쓸 때 대략적인 위치로 가까운 기상청 예보 지역을 찾아요. 백그라운드에서는 위치를 추적하지 않아요. 위치 권한 없이 직접 지역을 고를 수도 있어요. | critical |
| `macos/Runner/ko.lproj/InfoPlist.strings` | 가까운 지역의 기상청 예보를 표시하기 위해 대략적인 위치를 사용합니다. 위치 권한 없이 직접 지역을 선택할 수도 있습니다. | 가까운 지역의 기상청 예보를 보여 주기 위해 대략적인 위치를 사용해요. 위치 권한 없이 직접 지역을 고를 수도 있어요. | critical |
| `macos/Runner/ko.lproj/InfoPlist.strings` | Signal에 캘린더 명령을 말할 때만 마이크를 사용합니다. | Signal에 캘린더 명령을 말할 때만 마이크를 사용해요. | critical |
| `macos/Runner/ko.lproj/InfoPlist.strings` | Signal에 말한 캘린더 명령을 실행하기 위해 음성을 텍스트로 변환합니다. | Signal에 말한 캘린더 명령을 실행하기 위해 음성을 텍스트로 바꿔요. | critical |
| `ios/Runner/Info.plist` | Daily가 사용자가 선택한 일정 시각에 시스템 알람을 울리기 위해 사용합니다. | 선택한 일정 시각에 시스템 알람을 울리기 위해 알람 기능을 사용해요. | critical |
| `ios/Runner/Info.plist` | Apple 캘린더의 일정을 Daily로 옮기기 위해 캘린더를 읽습니다. | Apple 캘린더의 일정을 Daily로 옮기기 위해 캘린더를 읽어요. | critical |
| `ios/Runner/Info.plist` | Daily 앱 잠금을 안전하게 해제하기 위해 Face ID를 사용합니다. | Daily 앱 잠금을 안전하게 풀기 위해 Face ID를 사용해요. | critical |
| `ios/Runner/Info.plist` | Daily 시그널에 음성으로 일정 명령을 전달하기 위해 마이크를 사용합니다. | Signal에 캘린더 명령을 말할 때만 마이크를 사용해요. | critical |
| `ios/Runner/Info.plist` | Daily 시그널이 사용자의 일정 명령을 이해하기 위해 음성을 텍스트로 변환합니다. | Signal에 말한 캘린더 명령을 실행하기 위해 음성을 텍스트로 바꿔요. | critical |
| `macos/Runner/Info.plist` | Daily 시그널에 음성으로 일정 명령을 전달하기 위해 마이크를 사용합니다. | Signal에 캘린더 명령을 말할 때만 마이크를 사용해요. | critical |
| `macos/Runner/Info.plist` | Daily 시그널이 사용자의 일정 명령을 이해하기 위해 음성을 텍스트로 변환합니다. | Signal에 말한 캘린더 명령을 실행하기 위해 음성을 텍스트로 바꿔요. | critical |
| `ios/Runner/WallpaperIntents.xcstrings` | 단축어 안에서 설정을 안내하고 배경 업데이트 테스트 전에 확인합니다. | 단축어 안에서 설정을 안내하고, 배경 업데이트를 테스트하기 전에 확인해요. |  |
| `ios/Runner/WallpaperIntents.xcstrings` | Daily 잠금화면 캘린더 이미지 생성 허용 여부를 확인합니다. | Daily 잠금화면 캘린더 이미지를 만들 수 있는지 확인해요. |  |
| `ios/Runner/WallpaperIntents.xcstrings` | 현재 월 캘린더 이미지를 생성합니다. 이 동작 자체는 배경화면을 변경하지 않습니다. | 이번 달 캘린더 이미지를 만들어요. 이 동작만으로 배경화면이 바뀌지는 않아요. |  |
| `ios/Runner/DailyWallpaperText.swift [setupBody0/ko]` | 아래 이미지를 저장한 뒤, 이 기기의 사진 잠금화면으로 선택하세요. | 아래 이미지를 저장해 주세요. 그다음 이 기기의 사진 잠금화면으로 골라 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [setupBody0/en]` | Save this image, then choose it for a photo Lock Screen on this device. | Save the image below. Then choose it for a photo Lock Screen on this device. |  |
| `ios/Runner/DailyWallpaperText.swift [setupBody0/ja]` | この画像を保存し、この端末の写真のロック画面に選びます。 | 下の画像を保存してください。そのあと、この端末の写真のロック画面に選んでください。 |  |
| `ios/Runner/DailyWallpaperText.swift [setupBody0/zh-Hant]` | 儲存下方圖片，再選為此裝置的照片鎖定畫面。 | 請先儲存下方圖片，再選為此裝置的照片鎖定畫面。 |  |
| `ios/Runner/DailyWallpaperText.swift [setupBody1/ko]` | 단축어는 하나만 연결합니다. 추가할 때 방금 준비한 사진 잠금화면을 선택하세요. | 단축어는 하나만 연결해요. 추가할 때 방금 준비한 사진 잠금화면을 골라 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [setupBody2/ko]` | 아래 버튼으로 실행한 뒤 잠금화면을 직접 확인해 주세요. 홈 화면은 변경하지 않습니다. | 아래 버튼으로 실행한 뒤 잠금화면을 직접 확인해 주세요. 홈 화면은 바뀌지 않아요. |  |
| `ios/Runner/DailyWallpaperText.swift [setupBody3/ko]` | 자동 갱신은 선택 사항이에요. 단축어 앱에서 한 번 연결하면 됩니다. | 자동 갱신은 선택 사항이에요. 단축어 앱에서 한 번만 연결하면 돼요. |  |
| `ios/Runner/DailyWallpaperText.swift [shortcutReplaceNote/ko]` | 이미 추가했더라도 이번 수정본으로 교체해 주세요. 앱 업데이트만으로 기존 단축어는 바뀌지 않습니다. | 이미 추가했어도 이번 수정본으로 교체해 주세요. 앱을 업데이트해도 기존 단축어는 바뀌지 않아요. |  |
| `ios/Runner/DailyWallpaperText.swift [shortcutImportHelp/ko]` | 공유 창에서 ‘단축어’를 선택하세요. 추가 화면에서는 준비한 사진 배경을 지정하고, 같은 이름이 있으면 ‘대치’를 선택합니다. | 공유 창에서 ‘단축어’를 골라 주세요. 추가 화면에서 준비한 사진 배경을 지정해 주세요. 같은 이름이 있으면 ‘대치’를 선택해요. |  |
| `ios/Runner/DailyWallpaperText.swift [visualConfirmed/ko]` | 사용자가 잠금화면 표시를 확인했어요 | 잠금화면 표시를 확인했어요 |  |
| `ios/Runner/DailyWallpaperText.swift [notVisibleHelp/ko]` | 단축어가 바꾸는 배경과 현재 사용 중인 잠금화면이 같아야 합니다. 먼저 사진 배경을 선택하고, 단축어의 업데이트 대상도 같은 배경으로 지정해 주세요. | 단축어가 바꾸는 배경과 지금 쓰는 잠금화면이 같아야 해요. 먼저 사진 배경을 고르고, 단축어에서도 같은 배경을 지정해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [simulatorNote/ko]` | 시뮬레이터에서는 사진 배경 표시가 실패할 수 있습니다. 동작 완료만으로 표시 성공으로 처리하지 않습니다. 실제 iPhone 또는 iPad에서도 확인이 필요합니다. | 시뮬레이터에서는 사진 배경이 표시되지 않을 수 있어요. 동작이 끝났다고 해서 표시된 것은 아니에요. 실제 iPhone이나 iPad에서도 확인해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideTap/ko]` | 강조된 버튼을 누르면 다음 안내로 넘어갑니다. 실제 설정은 해당 앱에서 진행하세요. | 강조된 버튼을 누르면 다음 안내로 넘어가요. 실제 설정은 해당 앱에서 해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideSettings/ko]` | 기기 설정 앱에서 ‘배경화면’을 누르세요. | 기기 설정 앱에서 ‘배경화면’을 눌러 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideAdd/ko]` | ‘새로운 배경화면 추가’를 누르세요. | ‘새로운 배경화면 추가’를 눌러 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guidePhotos/ko]` | ‘사진’을 선택하세요. 사진 셔플이 아닌 일반 사진입니다. | ‘사진’을 골라 주세요. 사진 셔플이 아닌 일반 사진이에요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideImage/ko]` | 방금 저장한 달력 이미지를 선택하세요. | 방금 저장한 달력 이미지를 골라 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideAddPhoto/ko]` | 달력 위치를 확인한 뒤 ‘추가’를 누르세요. | 달력 위치를 확인한 뒤 ‘추가’를 눌러 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideHome/ko]` | 홈 화면도 검토해 주세요. 별도로 설정하려면 ‘홈 화면 사용자화’를 누르세요. | 홈 화면도 확인해 주세요. 따로 설정하려면 ‘홈 화면 사용자화’를 눌러 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideSelect/ko]` | 만든 사진 잠금화면을 현재 배경으로 선택한 뒤 Daily로 돌아오세요. | 만든 사진 잠금화면을 현재 배경으로 고른 뒤 Daily로 돌아와 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideAutomation/ko]` | 단축어 앱 아래쪽의 ‘자동화’를 누르세요. | 단축어 앱 아래쪽의 ‘자동화’를 눌러 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guidePlus/ko]` | 오른쪽 위 + 또는 ‘새로운 자동화’를 누르세요. | 오른쪽 위 + 또는 ‘새로운 자동화’를 눌러 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideApp/ko]` | 실행 조건에서 ‘앱’을 선택하세요. | 실행 조건에서 ‘앱’을 골라 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideChooseApp/ko]` | 앱 선택에서 아래 이름의 Daily를 선택하세요. | 앱 선택에서 아래 이름의 Daily를 골라 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideOpened/ko]` | ‘열릴 때’를 선택하세요. | ‘열릴 때’를 골라 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideImmediate/ko]` | ‘즉시 실행’을 선택하고 ‘다음’을 누르세요. | ‘즉시 실행’을 고르고 ‘다음’을 눌러 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideChooseShortcut/ko]` | DailyCalendar Wallpaper를 선택해 저장하세요. Setup 도우미가 아닙니다. | DailyCalendar Wallpaper를 골라 저장해 주세요. Setup 도우미가 아니에요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideEnd/ko]` | 실제 설정을 마친 뒤 Daily에서 완료 여부를 확인해 주세요. | 실제 설정을 마친 뒤 Daily에서 완료했는지 확인해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [photoPermission/ko]` | 사진 추가 권한이 필요합니다. 설정에서 Daily의 사진 추가를 허용한 뒤 다시 저장하세요. | 사진 추가 권한이 필요해요. 설정에서 Daily의 사진 추가를 허용한 뒤 다시 저장해 주세요. | critical |
| `ios/Runner/DailyWallpaperText.swift [photoPrivacy/ko]` | 직접 저장할 때만 사진에 복사합니다. iCloud 사진을 사용하면 해당 설정에 따라 동기화될 수 있습니다. | 직접 저장할 때만 사진에 복사해요. iCloud 사진을 쓰면 그 설정에 따라 다른 기기와 맞춰질 수 있어요. | critical |
| `ios/Runner/DailyWallpaperText.swift [replaceBrokenShortcut/ko]` | 단축어의 완료 확인 연결이 올바르지 않습니다. Daily의 잠금화면 설정에서 단축어를 새 버전으로 교체해 주세요. | 단축어의 완료 확인 연결에 문제가 있어요. Daily의 잠금화면 설정에서 단축어를 새 버전으로 바꿔 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [replaceBrokenShortcut/en]` | The shortcut completion connection is invalid. Replace the shortcut from Daily's Lock Screen settings. | The shortcut's completion link isn't working. Replace the shortcut from Daily's Lock Screen settings. |  |
| `ios/Runner/DailyWallpaperText.swift [replaceBrokenShortcut/ja]` | 完了確認の接続が正しくありません。Dailyのロック画面設定からショートカットを置き換えてください。 | ショートカットの完了確認の接続に問題があります。Dailyのロック画面設定からショートカットを置き換えてください。 |  |
| `ios/Runner/DailyWallpaperText.swift [replaceBrokenShortcut/zh-Hant]` | 捷徑的完成確認連接無效，請從 Daily 鎖定畫面設定取代捷徑。 | 捷徑的完成確認連接有問題，請從 Daily 鎖定畫面設定取代捷徑。 |  |
| `ios/Runner/DailyWallpaperText.swift [disabled/ko]` | 배경 업데이트가 중지되어 있습니다. | 배경 업데이트가 멈춰 있어요. |  |
| `ios/Runner/DailyWallpaperText.swift [status/ko]` | 자동화 설정은 단축어 앱에서 확인해야 합니다. | 자동화 설정은 단축어 앱에서 확인해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [updateCheckTitle/ko]` | 배경화면 적용을 확인하세요 | 배경화면 적용을 확인해 주세요 |  |
| `ios/Runner/DailyWallpaperText.swift [update_failed/ko]` | 배경화면 단축어 실행 오류 | 배경화면 단축어가 실행되지 않았어요 |  |
| `ios/Runner/DailyWallpaperText.swift [update_failed/en]` | Wallpaper Shortcut Error | Wallpaper Shortcut Didn't Run |  |
| `ios/Runner/DailyWallpaperText.swift [update_failed/ja]` | 壁紙ショートカットの実行エラー | 壁紙ショートカットを実行できませんでした |  |
| `ios/Runner/DailyWallpaperText.swift [update_failed/zh-Hant]` | 背景捷徑執行錯誤 | 背景捷徑未能執行 |  |
| `ios/Runner/DailyWallpaperText.swift [update_cancelled/ko]` | 배경화면 적용이 취소되었습니다 | 배경화면 적용이 취소됐어요 |  |
| `ios/Runner/DailyWallpaperText.swift [update_unconfirmed/ko]` | 배경화면 적용 완료를 확인하지 못했습니다 | 배경화면이 적용됐는지 확인하지 못했어요 |  |
| `ios/Runner/DailyWallpaperText.swift [updateNotVerified/ko]` | 아직 배경화면 적용을 확인하지 않았습니다. 단축어 추가와 이미지 생성만으로 배경화면이 바뀌지는 않습니다. | 아직 배경화면 적용을 확인하지 않았어요. 단축어를 추가하거나 이미지를 만들기만 해서는 배경화면이 바뀌지 않아요. |  |
| `ios/Runner/DailyWallpaperText.swift [updateFailureHelp/ko]` | 사진으로 만든 잠금화면이 있는지, 단축어에서 그 배경화면을 선택했는지와 실행 권한을 확인하세요. 단축어 추가만으로는 적용되지 않습니다. | 사진으로 만든 잠금화면이 있는지, 단축어에서 그 배경을 골랐는지, 실행을 허용했는지 확인해 주세요. 단축어만 추가해서는 적용되지 않아요. |  |
| `ios/Runner/DailyWallpaperText.swift [updateReportedHelp/ko]` | iOS/iPadOS 배경 변경 동작이 완료되었습니다. 선택한 잠금화면을 직접 확인하세요. 다른 잠금화면이나 홈 화면을 보고 있다면 달력이 보이지 않을 수 있습니다. Daily는 실제 표시 화면을 읽을 수 없습니다. | iOS/iPadOS 배경 변경이 끝났어요. 고른 잠금화면을 직접 확인해 주세요. Daily는 화면에 보이는 모습을 읽을 수 없고, 다른 잠금화면이나 홈 화면에는 달력이 안 보일 수 있어요. |  |
| `ios/Runner/DailyWallpaperText.swift [updateWaitingHelp/ko]` | 단축어의 배경 변경 동작을 기다리고 있습니다. 2분 안에 완료 응답이 없으면 확인 불가 알림을 보냅니다. | 단축어의 배경 변경을 기다리고 있어요. 2분 안에 끝났다는 신호가 없으면 확인하지 못했다고 알려 드려요. |  |
| `ios/Runner/DailyWallpaperText.swift [updateWaitingHelp/ja]` | ショートカットの壁紙変更を待っています。2分以内に完了応答がない場合は、確認できなかったことを通知します。 | ショートカットの壁紙変更を待っています。2分以内に完了の通知がない場合は、確認できなかったことをお知らせします。 |  |
| `ios/Runner/DailyWallpaperText.swift [updateWaitingHelp/zh-Hant]` | 正在等待捷徑的背景變更動作。若兩分鐘內未收到完成回應，將通知無法確認。 | 正在等待捷徑的背景變更動作。若兩分鐘內未收到完成通知，將通知無法確認。 |  |
| `ios/Runner/DailyWallpaperText.swift [layoutNote/ko]` | 시계·위젯과 겹치면 달력을 아래로 이동하세요. 큰 시계, 알림, 확대 효과에 따라 일부 내용이 가려질 수 있습니다. | 시계·위젯과 겹치면 달력을 아래로 옮겨 주세요. 큰 시계, 알림, 확대 효과에 따라 일부가 가려질 수 있어요. |  |
| `ios/Runner/DailyWallpaperText.swift [ipadPreviewNote/ko]` | 같은 이미지의 중앙을 잘라 보여줍니다. 실제 잠금화면은 확대·위치 설정에 따라 다르므로 세로와 가로를 직접 확인하세요. | 같은 이미지의 가운데를 잘라 보여줘요. 실제 잠금화면은 확대와 위치 설정에 따라 달라요. 세로와 가로를 직접 확인해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [ipadLayoutNote/ko]` | 한 장의 이미지가 두 방향에 맞도록 여백을 둡니다. 회전만으로 이미지를 다시 만들거나 배경을 바꾸지는 않습니다. 가로 화면의 왼쪽 위젯도 확인하세요. | 한 장의 이미지가 두 방향에 맞도록 여백을 둬요. 기기를 돌려도 이미지를 다시 만들거나 배경을 바꾸지 않아요. 가로 화면의 왼쪽 위젯도 확인해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [privacy/ko]` | 잠금 해제 전에도 일정 제목이 보입니다. 단축어는 선택한 잠금화면만 변경하며 OFF나 앱 삭제로 이전 배경이 복원되지는 않습니다. 이미지는 기기에서 생성합니다. 직접 ‘사진에 저장’을 누르면 사진 보관함에 복사되고 iCloud 사진 설정에 따라 동기화될 수 있습니다. 자동 갱신은 사진에 저장하지 않습니다. | 잠금 해제 전에도 일정 제목이 보여요. 단축어는 고른 잠금화면만 바꾸며, 끄거나 앱을 지워도 이전 배경은 돌아오지 않아요. 이미지는 기기에서 만들어요. 직접 ‘사진에 저장’을 누르면 사진 보관함에 복사되고, iCloud 사진 설정에 따라 다른 기기와 맞춰질 수 있어요. 자동 갱신은 사진에 저장하지 않아요. | critical |
| `ios/Runner/DailyWallpaperText.swift [helperAddBody/ko]` | DailyCalendar Wallpaper Setup을 추가하세요. 연결 방법과 적용 테스트를 단축어 안에서 선택할 수 있습니다. 이미 추가했다면 다음으로 넘어가세요. | DailyCalendar Wallpaper Setup을 추가해 주세요. 단축어 안에서 연결 방법을 보고 적용을 테스트할 수 있어요. 이미 추가했다면 다음으로 넘어가 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [helperRunBody/ko]` | 아래 버튼으로 설정 도우미를 실행하세요. ‘연결 방법 보기’에서 자동화 연결 순서를 확인하거나 ‘지금 테스트’를 선택할 수 있습니다. 자동화에는 Setup이 아닌 DailyCalendar Wallpaper를 연결하세요. | 아래 버튼으로 설정 도우미를 실행해 주세요. ‘연결 방법 보기’에서 연결 순서를 보거나 ‘지금 테스트’를 고를 수 있어요. 자동화에는 Setup이 아닌 DailyCalendar Wallpaper를 연결해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [helperInstructions/ko]` | 단축어 앱에서 아래 순서대로 한 번만 설정하세요.↵↵1. 자동화 → + 또는 새로운 자동화 → 앱↵2. {app} 선택 → 열릴 때 → 즉시 실행↵3. 다음 → DailyCalendar Wallpaper 선택 → 저장↵↵Setup 도우미나 빈 자동화를 선택하지 마세요. | 단축어 앱에서 아래 순서대로 한 번만 설정해 주세요.↵↵1. 자동화 → + 또는 새로운 자동화 → 앱↵2. {app} 선택 → 열릴 때 → 즉시 실행↵3. 다음 → DailyCalendar Wallpaper 선택 → 저장↵↵Setup 도우미나 빈 자동화는 고르지 마세요. |  |
| `ios/Runner/DailyWallpaperText.swift [helperInstructionsEnd/ko]` | 계속을 누르면 안내가 닫힙니다. 자동화 화면으로 이동해 직접 연결하세요. 안내를 읽는 것만으로 자동화가 생성되지는 않습니다. iOS/iPadOS 언어·버전에 따라 메뉴 이름이 다를 수 있습니다. | 계속을 누르면 안내가 닫혀요. 자동화 화면에서 직접 연결해 주세요. 안내만 읽어서는 자동화가 만들어지지 않아요. 메뉴 이름은 iOS/iPadOS 언어·버전에 따라 다를 수 있어요. |  |
| `ios/Runner/DailyWallpaperText.swift [helperDisabled/ko]` | 먼저 Daily 설정 → 잠금화면 월간 캘린더에서 ‘배경 업데이트 허용’을 켜고 안내에 동의하세요. 이 도우미는 동의를 대신 설정하지 않습니다. | 먼저 Daily 설정 → 잠금화면 월간 캘린더에서 ‘배경 업데이트 허용’을 켜고 안내에 동의해 주세요. 이 도우미는 대신 동의하지 않아요. | critical |
| `ios/Runner/DailyWallpaperText.swift [helperTestWarning/ko]` | DailyCalendar Wallpaper가 미리 추가되어 있어야 합니다. 계속하면 선택한 잠금화면 배경이 달력 이미지로 바뀌며 잠금 상태에서도 일정 제목이 보입니다. 실행 후 잠금화면을 직접 확인하세요. 테스트 성공은 자동화 등록을 의미하지 않습니다. | DailyCalendar Wallpaper가 미리 추가되어 있어야 해요. 계속하면 고른 잠금화면 배경이 달력 이미지로 바뀌고, 잠금 상태에서도 일정 제목이 보여요. 실행 후 잠금화면을 직접 확인해 주세요. 테스트가 성공해도 자동화가 등록됐다는 뜻은 아니에요. | critical |
| `ios/Runner/DailyWallpaperText.swift [photoWallpaperTitle0/ko]` | 사진 잠금화면을 먼저 준비하세요 | 사진 잠금화면부터 준비해요 |  |
| `ios/Runner/DailyWallpaperText.swift [photoWallpaperBody0/ko]` | 단축어는 ‘사진’으로 만든 잠금화면을 선택합니다. 기본 시스템 배경만 있으면 목록이 비거나 선택할 수 없습니다. 기기 설정 앱에서 아래 순서로 들어가세요. 이미 사진 잠금화면이 있다면 아래 버튼으로 바로 넘어갈 수 있습니다. | 단축어는 ‘사진’으로 만든 잠금화면을 사용해요. 기본 시스템 배경만 있으면 목록이 비어 있거나 고를 수 없어요. 기기 설정 앱에서 아래 순서로 들어가 주세요. 이미 사진 잠금화면이 있다면 아래 버튼으로 바로 넘어가요. |  |
| `ios/Runner/DailyWallpaperText.swift [photoWallpaperTitle1/ko]` | ‘사진’으로 새 배경을 만드세요 | ‘사진’으로 새 배경 만들기 |  |
| `ios/Runner/DailyWallpaperText.swift [photoWallpaperBody1/ko]` | ‘사진’을 누르고 사용할 사진 한 장을 선택하세요. 사진 셔플·이모티콘·날씨·천체 등 다른 종류는 선택하지 마세요. 사진이 없다면 먼저 사진 앱에 사용할 사진 한 장을 준비하세요. | ‘사진’을 누르고 사진 한 장을 골라 주세요. 사진 셔플·이모티콘·날씨·천체 등 다른 종류는 고르지 마세요. 사진이 없다면 먼저 사진 앱에 한 장 준비해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [photoWallpaperTitle2/ko]` | 저장한 뒤 Daily로 돌아오세요 | 저장하고 Daily로 돌아오기 |  |
| `ios/Runner/DailyWallpaperText.swift [photoWallpaperBody2/ko]` | ‘추가’를 눌러 저장하고 홈 화면 설정을 직접 확인하세요. 홈 화면을 따로 지정하려면 ‘홈 화면 사용자화’를 선택합니다. Daily로 돌아와 단축어를 추가할 때 방금 만든 사진 잠금화면을 선택하세요. 이 안내는 배경화면을 대신 만들거나 변경하지 않습니다. | ‘추가’를 눌러 저장하고 홈 화면 설정을 확인해 주세요. 홈 화면을 따로 정하려면 ‘홈 화면 사용자화’를 눌러 주세요. Daily로 돌아와 단축어를 추가할 때 방금 만든 사진 잠금화면을 골라 주세요. 이 안내가 배경화면을 대신 만들거나 바꾸지는 않아요. |  |
| `ios/Runner/DailyWallpaperText.swift [photoWallpaperReturn/ko]` | 목록이 비거나 회색이면 사진 잠금화면이 저장됐는지 확인한 뒤 다시 추가하세요. Daily는 생성 여부를 자동으로 확인할 수 없습니다. | 목록이 비어 있거나 회색이면 사진 잠금화면이 저장됐는지 확인하고 다시 추가해 주세요. Daily는 만들어졌는지 자동으로 확인할 수 없어요. |  |
| `ios/Runner/DailyWallpaperText.swift [step1Body/ko]` | 아래 버튼에서 단축어 앱으로 파일을 열고 ‘단축어 추가’를 선택하세요. 요청되면 업데이트할 사진 기반 잠금화면을 선택합니다. 일정은 단축어 파일에 포함되지 않습니다. 이미 추가했다면 다음으로 넘어가세요. | 아래 버튼에서 단축어 앱으로 파일을 열고 ‘단축어 추가’를 골라 주세요. 요청이 나오면 업데이트할 사진 잠금화면을 골라 주세요. 일정은 단축어 파일에 들어 있지 않아요. 이미 추가했다면 다음으로 넘어가 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [step2Body/ko]` | 단축어 앱에서 ‘자동화’를 열고 + 또는 새로운 자동화를 선택합니다. 이 단계는 iOS/iPadOS 정책에 따라 직접 설정해야 합니다. | 단축어 앱에서 ‘자동화’를 열고 + 또는 새로운 자동화를 눌러 주세요. iOS/iPadOS 정책상 이 단계는 직접 설정해야 해요. |  |
| `ios/Runner/DailyWallpaperText.swift [step3Body/ko]` | ‘앱’을 선택하고 이 Daily 앱을 지정한 뒤 ‘열릴 때’와 ‘즉시 실행’을 선택합니다. 테스트 앱과 App Store 앱을 혼동하지 마세요. | ‘앱’을 고르고 이 Daily 앱을 지정한 뒤 ‘열릴 때’와 ‘즉시 실행’을 골라 주세요. 테스트 앱과 App Store 앱을 헷갈리지 않게 주의해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [step4Body/ko]` | DailyCalendar Wallpaper를 선택해 자동화를 저장하세요. ‘지금 테스트’ 후 잠금화면을 직접 확인합니다. 안내를 끝냈다는 이유만으로 설치나 적용 완료로 표시하지 않습니다. | DailyCalendar Wallpaper를 골라 자동화를 저장해 주세요. ‘지금 테스트’를 누른 뒤 잠금화면을 직접 확인해 주세요. 안내를 끝냈다고 해서 설치나 적용이 끝난 것은 아니에요. |  |
| `ios/Runner/DailyWallpaperText.swift [guideNote/ko]` | 메뉴 순서 안내이며 실제 시스템 화면이 아닙니다. iOS/iPadOS 버전·언어에 따라 명칭이 다를 수 있습니다. | 메뉴 순서 안내이며 실제 시스템 화면이 아니에요. iOS/iPadOS 버전·언어에 따라 이름이 다를 수 있어요. |  |
| `ios/Runner/DailyWallpaperText.swift [timing/ko]` | 앱을 열 때 저장된 데이터로 갱신합니다. 앱을 닫은 동안의 변경은 다음 단축어 실행까지 반영되지 않습니다. 잠긴 상태에서는 iOS/iPadOS가 인증을 요구할 수 있습니다. | 앱을 열 때 저장된 데이터로 갱신해요. 앱을 닫은 동안의 변경은 다음 단축어 실행 때 반영돼요. 잠긴 상태에서는 iOS/iPadOS가 잠금 해제를 요구할 수 있어요. |  |
| `ios/Runner/DailyWallpaperText.swift [timing/en]` | Updates from saved data when the app opens. Changes while closed appear at the next shortcut run. iOS/iPadOS may require authentication while locked. | Updates from saved data when the app opens. Changes while closed appear at the next shortcut run. iOS/iPadOS may ask you to unlock while locked. |  |
| `ios/Runner/DailyWallpaperText.swift [timing/ja]` | アプリ起動時の保存済みデータで更新します。終了中の変更は次の実行時に反映されます。ロック中は認証が必要な場合があります。 | アプリ起動時の保存済みデータで更新します。終了中の変更は次の実行時に反映されます。ロック中は解除が必要な場合があります。 |  |
| `ios/Runner/DailyWallpaperText.swift [timing/zh-Hant]` | 開啟 App 時依已儲存資料更新。關閉期間的變更會在下次執行捷徑時反映。鎖定時 iOS/iPadOS 可能要求驗證。 | 開啟 App 時依已儲存資料更新。關閉期間的變更會在下次執行捷徑時反映。鎖定時 iOS/iPadOS 可能要求解鎖。 |  |
| `ios/Runner/DailyWallpaperText.swift [removeHelper/ko]` | 추가했다면 DailyCalendar Wallpaper Setup 도우미도 삭제하세요. | 추가했다면 DailyCalendar Wallpaper Setup 도우미도 삭제해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [removeBody/ko]` | 먼저 이 기능을 끄세요. 단축어 앱의 자동화에서 Daily 자동화를 비활성화하거나 삭제한 뒤 DailyCalendar Wallpaper 단축어도 삭제합니다. 이 앱은 iOS/iPadOS 자동화를 대신 삭제할 수 없습니다. 이전 배경은 iOS/iPadOS 설정 > 배경화면에서 직접 선택해야 합니다. | 먼저 이 기능을 꺼 주세요. 단축어 앱의 자동화에서 Daily 자동화를 끄거나 삭제하고, DailyCalendar Wallpaper 단축어도 삭제해 주세요. Daily는 iOS/iPadOS 자동화를 대신 삭제할 수 없어요. 이전 배경은 설정 > 배경화면에서 직접 골라 주세요. | critical |
| `ios/Runner/DailyWallpaperText.swift [clear/ko]` | 앱 내부 배경 데이터 삭제 | 앱에 저장된 배경 데이터 삭제 | critical |
| `ios/Runner/DailyWallpaperText.swift [clearConfirm/ko]` | 일정은 유지하고 배경 설정·캐시만 삭제합니다. 잠금화면에 이미 적용된 이미지는 그대로 남습니다. | 일정은 그대로 두고 배경 설정과 저장해 둔 정보만 삭제해요. 잠금화면에 이미 적용된 이미지는 그대로 남아요. | critical |
| `ios/Runner/DailyWallpaperText.swift [clearConfirm/en]` | Only wallpaper settings and cache are removed. Events and the already-applied wallpaper remain. | Only wallpaper settings and saved wallpaper info are removed. Events and the already-applied wallpaper remain. | critical |
| `ios/Runner/DailyWallpaperText.swift [clearConfirm/ja]` | 壁紙の設定とキャッシュのみ削除します。予定と適用済みの壁紙は残ります。 | 壁紙の設定と保存済みの情報のみ削除します。予定と適用済みの壁紙は残ります。 | critical |
| `ios/Runner/DailyWallpaperText.swift [clearConfirm/zh-Hant]` | 僅移除背景設定與快取，行程及已套用的背景會保留。 | 僅移除背景設定與已儲存的資訊，行程及已套用的背景會保留。 | critical |
| `ios/Runner/DailyWallpaperText.swift [cleared/ko]` | 앱 내부 데이터 삭제 완료 · iOS/iPadOS 자동화는 직접 삭제하세요. | 앱에 저장된 데이터를 삭제했어요. iOS/iPadOS 자동화는 따로 삭제해 주세요. | critical |
| `ios/Runner/DailyWallpaperText.swift [unsupported/ko]` | iOS 16 이상의 iPhone 또는 iPadOS 17 이상의 iPad에서 지원합니다. | iOS 16 이상의 iPhone이나 iPadOS 17 이상의 iPad에서 쓸 수 있어요. |  |
| `ios/Runner/DailyWallpaperText.swift [installError/ko]` | 단축어 파일을 열 수 없습니다. 다시 시도해 주세요. | 단축어 파일을 열 수 없어요. 다시 시도해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [dataError/ko]` | 일정 데이터를 읽지 못했습니다. Daily를 열어 데이터 준비를 마친 뒤 다시 시도하세요. | 일정을 읽지 못했어요. Daily를 열어 데이터가 준비되면 다시 시도해 주세요. |  |
| `ios/Runner/DailyWallpaperText.swift [openError/ko]` | 단축어 앱을 열지 못했습니다. 설치 여부를 확인하세요. | 단축어 앱을 열지 못했어요. 설치되어 있는지 확인해 주세요. |  |

## 번역 맞춤

- `DailyWallpaperText.swift`는 한국어 뜻이 바뀐 항목(`setupBody0`, `replaceBrokenShortcut`, `update_failed`, `updateWaitingHelp`, `timing`, `clearConfirm`)만 영어·일본어·중국어(번체)를 함께 고쳤어요. 나머지는 말투만 바뀌어 다른 언어는 그대로예요.
- `WallpaperIntents.xcstrings`는 한국어 설명 문구만 말투를 바꿨고, intent 이름·키·식별자는 그대로예요.

## 바꾸지 않은 것(애매해서 둠)

Dart 번역 사전의 키와 글자까지 같아서, 한쪽만 바꾸면 번역이 끊기는 문구예요. Dart 쪽이 정해지면 같이 바꿔야 해요.

- `ios/Runner/AppDelegate.swift`, `MainActivity.kt`: `가져올 캘린더를 선택해 주세요.`, `설정에서 Daily의 캘린더 전체 접근을 허용해 주세요.`, `설정에서 Daily의 캘린더 권한을 허용해 주세요.`, `캘린더 접근이 허용되지 않았습니다.`, `Google Drive 연결이 취소되었습니다.`
- `macos/Runner/MainFlutterWindow.swift`: `Daily 잠금을 해제하려면 인증이 필요합니다.`(금지 용어 `인증`이 들어 있어 Dart와 함께 바꿔야 함), `잠금 상태입니다.`, `10분 후 다시 알림`
- 앱 데이터 대체 제목 `제목 없음`, `내 캘린더`: Dart와 테스트가 같은 값을 써서 유지.
- 앱 이름·지도 서비스 이름(`카카오맵`, `네이버지도`, `Apple 지도`), 앱 표시 이름(`데일리` 등), 단축어 이름(`DailyCalendar Wallpaper`, `DailyCalendar Wallpaper Setup`)은 상표·식별자라 유지.
- 영어 내부 오류(`Alarm authorization is already in progress`, `Activity closed during authorization` 등)는 사용자 화면에 나오지 않는 개발용 문구라 유지.
- 아직 확인 못 한 것: 위 오류 메시지 중 Dart가 `message`를 그대로 화면에 띄우는 경로가 있는지는 Dart 쪽을 읽지 않았어요.

## 디자인 개편과 함께 바꾼 문구 (2026-12-27)

Siri(`apple_siri/`)와 위젯(`apple_widgets/`)의 "-습니다"를 모두 "-해요"로 바꿨어요. 음성 명령을 알아듣는 단어와 정규식은 그대로예요. Android 위젯은 이미 "-해요"라 고칠 것이 없었어요.

| 이전 | 이후 |
| --- | --- |
| 이 명령을 실행할까요? | 이대로 할까요? |
| 오늘은 공휴일로 성탄절입니다. | 오늘은 성탄절, 공휴일이에요. |
| 등록된 일정은 없습니다. (공휴일이 없는 날) | 오늘은 일정이 없어요. / 이날은 일정이 없어요. |
| 앱을 열어 일정을 갱신하세요 | 앱을 열면 새 일정이 보여요 |
| 잠금 상태에서는 화면을 볼 수 없어요. (Mac 가림 화면) | 잠겨 있어요. |
