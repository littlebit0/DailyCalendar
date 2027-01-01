import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../settings/app_settings.dart';

class AppLocalizations {
  const AppLocalizations(this.locale);

  final Locale locale;

  static const supportedLocales = <Locale>[
    Locale('ko'),
    Locale('en'),
    Locale('ja'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  ];

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations) ??
        const AppLocalizations(Locale('ko'));
  }

  String get languageCode {
    if (locale.languageCode == 'zh') return 'zh_Hant';
    return locale.languageCode;
  }

  String text(String korean, {Map<String, Object>? args}) {
    final singular = languageCode == 'en' && '${args?['count']}' == '1'
        ? _englishSingular[korean]
        : null;
    var translated = singular ?? _translations[languageCode]?[korean] ?? korean;
    for (final entry in (args ?? const <String, Object>{}).entries) {
      translated = translated.replaceAll('{${entry.key}}', '${entry.value}');
    }
    return translated;
  }

  /// A message the sync and sign-in services wrote in Korean, with its values
  /// already filled in: parts joined by ` · `, each a sentence that may end in
  /// a technical `(detail)`. An unknown part stays as it is.
  String notice(String korean) =>
      korean.split(' · ').map(_noticePart).join(' · ');

  String _noticePart(String part) {
    final whole = text(part);
    if (languageCode == 'ko' || whole != part) return whole;
    for (final (pattern, key) in _noticeTemplates) {
      final match = pattern.firstMatch(part);
      if (match == null) continue;
      return text(
        key,
        args: {
          for (final name in match.groupNames)
            name: match.namedGroup(name)!.split('·').map(text).join('·'),
        },
      );
    }
    final detail = RegExp(
      r'^(.+?[.])( \(.*\))$',
      dotAll: true,
    ).firstMatch(part);
    return detail == null ? part : '${_noticePart(detail[1]!)}${detail[2]}';
  }

  String languageName(AppLanguage language) => switch (language) {
    AppLanguage.system => text('시스템 설정에 따름'),
    AppLanguage.korean => '한국어',
    AppLanguage.english => 'English',
    AppLanguage.japanese => '日本語',
    AppLanguage.traditionalChinese => '繁體中文',
  };

  String themeName(AppThemeMode mode) => switch (mode) {
    AppThemeMode.system => text('자동'),
    AppThemeMode.light => text('화이트'),
    AppThemeMode.dark => text('다크'),
  };

  String navigationName(MonthNavigationMode mode) => switch (mode) {
    MonthNavigationMode.horizontal => text('좌우 슬라이드'),
    MonthNavigationMode.vertical => text('상하 스크롤'),
  };

  String textSizeName(AppTextSize size) => switch (size) {
    AppTextSize.basic => text('기본'),
    AppTextSize.large => text('크게'),
    AppTextSize.extraLarge => text('더 크게'),
  };

  String calendarViewName(CalendarViewMode mode) => switch (mode) {
    CalendarViewMode.week => text('주간'),
    CalendarViewMode.month => text('월간'),
    CalendarViewMode.day => text('일간'),
  };

  String compactCalendarViewName(CalendarViewMode mode) {
    if (languageCode == 'ko') {
      return switch (mode) {
        CalendarViewMode.week => '주',
        CalendarViewMode.month => '월',
        CalendarViewMode.day => '일',
      };
    }
    return switch (mode) {
      CalendarViewMode.week => text('주 보기'),
      CalendarViewMode.month => text('월 보기'),
      CalendarViewMode.day => text('일 보기'),
    };
  }

  String lockMethodName(AppLockMethod method) => switch (method) {
    AppLockMethod.noPin => text('화면만 가리기'),
    AppLockMethod.appPin => text('PIN 잠금'),
    AppLockMethod.system => text('기기 잠금'),
  };

  String categoryName({required String id, required String label}) {
    if (id == 'basic' && label == '기본') {
      return text('기본');
    }
    if (id == 'holiday') {
      return text('공휴일');
    }
    return label;
  }

  String holidayTitle(String title) {
    return title.split(' · ').map((part) => text(part)).join(' · ');
  }

  String eventTitle(String title, {required bool holiday}) {
    return holiday ? holidayTitle(title) : title;
  }
}

extension AppLocalizationContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
  String tr(String korean, {Map<String, Object>? args}) =>
      l10n.text(korean, args: args);
}

Locale? localeForLanguage(AppLanguage language) => switch (language) {
  AppLanguage.system => null,
  AppLanguage.korean => const Locale('ko'),
  AppLanguage.english => const Locale('en'),
  AppLanguage.japanese => const Locale('ja'),
  AppLanguage.traditionalChinese => const Locale.fromSubtags(
    languageCode: 'zh',
    scriptCode: 'Hant',
  ),
};

Locale resolvedLocaleForLanguage(AppLanguage language, Locale systemLocale) {
  final explicit = localeForLanguage(language);
  if (explicit != null) return explicit;
  if (systemLocale.languageCode == 'zh') {
    return const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
  }
  return AppLocalizations.supportedLocales.firstWhere(
    (locale) => locale.languageCode == systemLocale.languageCode,
    orElse: () => const Locale('en'),
  );
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      const {'ko', 'en', 'ja', 'zh'}.contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture(AppLocalizations(locale));

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

/// English wording for a count of exactly one; every other count uses the
/// plural entry in [_translations].
final _noticeTemplates = [
  (
    RegExp(r'^읽을 수 없는 일정 파일 (?<count>\d+)개는 건너뛰었어요$'),
    '읽을 수 없는 일정 파일 {count}개는 건너뛰었어요',
  ),
  (
    RegExp(r'^읽을 수 없는 (?<names>.+) 데이터는 건너뛰었어요$'),
    '읽을 수 없는 {names} 데이터는 건너뛰었어요',
  ),
  (
    RegExp(r'^Google Drive에서 읽을 수 없는 (?<names>.+) 데이터는 건너뛰었어요$'),
    'Google Drive에서 읽을 수 없는 {names} 데이터는 건너뛰었어요',
  ),
  (
    RegExp(
      r'^(?<platform>\S+) Google Drive 연결 설정이 맞지 않아요\. 앱을 업데이트한 뒤 다시 시도해 주세요\.$',
    ),
    '{platform} Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.',
  ),
];

const Map<String, String> _englishSingular = {
  '학기권 {count}개월': 'Semester pass, {count} month',
  '{count}분 전': '{count} minute before',
  '{count}시간 전': '{count} hour before',
  '{count}일 전': '{count} day before',
  '일정 {count}개': '{count} event',
  '{count}일': '{count} day',
  '{month} · 일정 {count}개': '{month} · {count} event',
  '수업 {count}개': '{count} course',
  '{count}개 캘린더 가져오기': 'Import {count} calendar',
  '{count}회': '{count} time',
  '읽을 수 없는 일정 파일 {count}개는 건너뛰었어요': 'Skipped {count} unreadable event file',
  '종일 · {count}일': 'All day · {count} day',
  '{count}일간': '{count} day',
  '기한 없는 학습 {count}개': '{count} learning item without a period',
  '퀴즈 {count}개의 응시 상태를 확인하지 못했어요. 기존 완료 상태는 그대로 둬요.':
      'Attempt status could not be verified for {count} quiz. Existing completion states are kept.',
  '학습 정보가 부족한 항목 {count}개는 추가하지 않았어요.':
      '{count} item was not added because its learning information is incomplete.',
  '강좌 {count}개의 학습 정보를 확인하지 못했어요. 기존 학습 일정은 그대로 둬요.':
      'Learning information could not be verified for {count} course. Existing learning events are kept.',
  '마감일이 없는 항목 {count}개는 달력에 표시하지 않아요.':
      '{count} item without a deadline is not shown on the calendar.',
  '일정 {count}개는 반복을 가져오지 못해 한 번만 추가했어요.':
      '{count} event was added only once because its repeats couldn\'t be imported.',
  '대학 {count}개': '{count} university',
  '일정 {count}개를 삭제할까요? 삭제한 일정은 되돌릴 수 없어요.':
      'Delete {count} event? A deleted event can\'t be restored.',
  '"{category}" 분류에 일정 {count}개가 있어요. 일정을 어떻게 할까요?':
      'The “{category}” category has {count} event. What should happen to it?',
  'LMS 일정 {count}개는 지울 수 없어서 그대로 남겨요.':
      '{count} LMS event can\'t be deleted, so it will stay as it is.',
  'LMS 일정 {count}개는 지울 수 없어서 선택한 분류로 옮겨요.':
      '{count} LMS event can\'t be deleted, so it will move to the selected category.',
};

@visibleForTesting
Map<String, Map<String, String>> get debugTranslations => _translations;

@visibleForTesting
Map<String, String> get debugEnglishSingular => _englishSingular;

const Map<String, Map<String, String>> _translations = {
  'en': {
    '다른 앱으로 나가면 화면을 가려요.': 'Covers the screen when you switch to another app.',
    '앱을 열 때 {method}으로 확인해요.': 'When you open the app: {method}',
    '기기 잠금으로 Daily 앱 잠금을 켜요.': 'Turn on Daily app lock with your device lock.',
    'Touch ID 또는 Apple Watch를 Daily PIN 잠금에 사용해요.':
        'Use Touch ID or Apple Watch with the Daily PIN lock.',
    'Daily PIN 잠금에 생체인식 잠금 해제를 사용해요.':
        'Use biometric unlock with the Daily PIN lock.',
    'Daily 앱 잠금을 해제하려면 본인 확인이 필요해요.':
        "Verify it's you to turn off Daily app lock.",
    '확인 중': 'Checking',
    '캘린더에 표시': 'Show in calendar',
    '수정 불가': 'Cannot be edited',
    '일정 검색': 'Search events',
    '동기화 실패': 'Sync failed',
    '다른 기기 변경 복원 완료': 'Restored changes from other devices',
    '다른 기기 변경 복원': 'Restored changes from other devices',
    '읽을 수 없는 {names} 데이터는 건너뛰었어요': 'Skipped unreadable data: {names}',
    'Google Drive에서 읽을 수 없는 {names} 데이터는 건너뛰었어요':
        'Skipped unreadable data in Google Drive: {names}',
    '읽을 수 없는 일정 파일 {count}개는 건너뛰었어요': 'Skipped {count} unreadable event files',
    'Google Drive 연결이 필요합니다.': 'Connect Google Drive to continue.',
    'Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        'The Google Drive connection is not set up correctly. Update the app and try again.',
    '{platform} Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        'The Google Drive connection for {platform} is not set up correctly. Update the app and try again.',
    'Google Drive 연결이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.':
        'Google Drive is temporarily unavailable. Try again in a moment.',
    '데스크톱': 'desktop',
    '서울': 'Seoul',
    '인천': 'Incheon',
    '경기북부': 'N. Gyeonggi',
    '경기남부': 'S. Gyeonggi',
    '강원': 'Gangwon',
    '충북': 'Chungbuk',
    '천안아산': 'Cheonan–Asan',
    '충남': 'Chungnam',
    '세종': 'Sejong',
    '대전': 'Daejeon',
    '경북': 'Gyeongbuk',
    '대구': 'Daegu',
    '전북': 'Jeonbuk',
    '광주': 'Gwangju',
    '전남': 'Jeonnam',
    '경남': 'Gyeongnam',
    '울산': 'Ulsan',
    '부산': 'Busan',
    '제주': 'Jeju',
    '탈퇴가 끝나지 않았어요': 'Account deletion is not finished',
    '연동 해지가 끝나지 않았어요': 'Disconnecting is not finished',
    'Drive 백업을 지우다가 멈췄어요. 이어서 탈퇴하면 남은 백업과 이 기기의 일정, 설정이 모두 지워져요.':
        'Deleting the Drive backup stopped partway. If you finish deleting your account, the rest of the backup and all events and settings on this device are deleted.',
    'Drive 백업을 지우다가 멈췄어요. 이어서 해지하면 남은 백업과 Google 연동이 지워지고, 이 기기의 일정은 남아요.':
        'Deleting the Drive backup stopped partway. If you finish disconnecting, the rest of the backup and the Google connection are removed. Events on this device stay.',
    '계속 사용하면 이 기기에 남은 자료를 Drive에 모두 다시 올려요.':
        'If you keep using Daily, everything left on this device is uploaded to Drive again.',
    '마치지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.':
        'Could not finish. Check your internet connection and try again.',
    '계속 사용': 'Keep Using',
    '이어서 탈퇴': 'Finish Deleting',
    'Google 계정에 Daily의 권한이 남아 있을 수 있어요. Google 계정의 연결된 앱 목록에서 Daily를 삭제해 주세요.':
        'Your Google account may still list Daily\'s access. Remove Daily from the connected apps in your Google Account.',
    'Apple 계정의 Daily 연결은 앱에서 해제할 수 없어요. 기기의 설정에서 Apple 계정의 ‘Apple로 로그인’을 열어 Daily를 삭제해 주세요.':
        'Daily can\'t remove itself from your Apple Account. In your device settings, open Sign in with Apple under your Apple Account and delete Daily.',
    'Google 계정 열기': 'Open Google Account',
    '이어서 해지': 'Finish Disconnecting',
    '탈퇴나 연동 해지가 끝나지 않아 동기화를 멈췄어요.':
        'Sync is paused because account deletion or disconnecting is not finished.',
    '계정 처리 기록을 저장하지 못했어요. 다시 시도해 주세요.':
        'Could not save the account action. Please try again.',
    'ID': 'ID',
    '학교 서버에 연결하지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.':
        'Could not connect to the school server. Check your internet connection and try again.',
    '학교 로그인 확인이 너무 오래 걸렸어요. 잠시 후 다시 시도해 주세요.':
        'Checking your school sign-in took too long. Please try again in a little while.',
    '학교에서 추가 확인을 요구했어요. 학교 로그인 화면에서 직접 로그인해 확인을 마쳐 주세요.':
        'The school asked for an extra check. Sign in on the school login screen yourself to finish it.',
    '아이디나 비밀번호가 맞지 않는다고 학교에서 알려 왔어요. 저장된 로그인 정보를 확인해 고쳐 주세요.':
        'The school says the ID or password is not correct. Please check and update your saved sign-in details.',
    '학교에서 로그인이 잠시 제한됐다고 알려 왔어요. 학교 안내에 따라 제한을 푼 뒤에 다시 로그인해 주세요.':
        'The school says sign-in is temporarily limited. Follow the school instructions to lift it, then sign in again.',
    '학교에서 비밀번호를 바꿔 달라고 해요. 학교 사이트에서 바꾼 뒤 저장된 로그인 정보도 고쳐 주세요.':
        'The school asks you to change your password. Change it on the school website, then update your saved sign-in details.',
    '연결해 둔 학교 계정과 다른 계정으로 로그인했어요. 연결해 둔 계정으로 로그인해 주세요.':
        'You signed in with a different school account than the one connected. Please sign in with the connected account.',
    '이 학교의 로그인 방식은 앱에서 자동으로 처리할 수 없어요. 학교 로그인 화면에서 직접 로그인해 주세요.':
        'The app cannot handle this school sign-in method automatically. Please sign in yourself on the school login screen.',
    '학교 정보가 맞지 않아요. 학교를 다시 선택해 주세요.':
        'The school information doesn\'t match. Please choose your school again.',
    '이 컴퓨터에는 로그인 화면을 보여 줄 구성 요소가 없어요. 필요한 구성 요소를 설치한 뒤 다시 열어 주세요.':
        'This computer is missing a component needed to show the login screen. Install it, then open the screen again.',
    '앱이 열 수 없는 학교 페이지라서 불러오지 않았어요. 같은 일이 계속되면 문의해 주세요.':
        'This school page is one the app cannot open, so it was not loaded. If this keeps happening, please contact us.',
    '자동 로그인을 잠시 멈췄어요. 비밀번호와 추가 확인 여부를 살펴본 뒤 로그인 정보를 다시 저장해 주세요.':
        'Automatic sign-in is paused. Check your password and any extra checks, then save your sign-in details again.',
    '이전에 학교에서 받아 주지 않은 로그인 정보라서 자동 로그인을 하지 않았어요. 로그인 정보를 고쳐 다시 저장해 주세요.':
        'The school did not accept these sign-in details before, so automatic sign-in was skipped. Fix them and save again.',
    '학교 로그인이 완료됐는지 확인하지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        'We couldn\'t confirm that school sign-in finished. Please sign in to your school account again.',
    '학교 로그인이 풀렸어요. 다시 로그인해 주세요.':
        'You\'ve been signed out of your school. Please sign in again.',
    '로그아웃했거나 계정이 바뀌어서 학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.':
        'You signed out or the account changed, so the school sign-in ended. Please sign in to your school account again.',
    '다른 로그인이 새로 시작되어 이전 로그인이 닫혔어요. 학교 계정으로 다시 로그인해 주세요.':
        'A new sign-in started, so the earlier one was closed. Please sign in to your school account again.',
    '학교에 로그인되어 있지 않아요. 학교 계정으로 로그인해 주세요.':
        'You are not signed in to the school. Please sign in to your school account.',
    '로그인은 마쳤지만 학교 로그인 상태를 찾지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        'Sign-in finished, but the app could not find your school sign-in. Please sign in to your school account again.',
    '저장해 둔 로그인이 다른 학교 계정의 것이라 쓰지 않았어요. 연결해 둔 계정으로 다시 로그인해 주세요.':
        'The saved sign-in belongs to a different school account, so it was not used. Please sign in with the connected account again.',
    '저장해 둔 학교 로그인을 학교에서 받아 주지 않았어요. 학교 계정으로 다시 로그인해 주세요.':
        'The school did not accept your saved sign-in. Please sign in to your school account again.',
    '저장된 학교 로그인 기록이 없어요. 학교 계정으로 로그인해 주세요.':
        'There is no saved school sign-in. Please sign in to your school account.',
    '일정을 가져오는 중에 학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.':
        'Your school sign-in ended while schedules were being fetched. Please sign in to your school account again.',
    '학교가 다른 주소로 안내해서 일정을 가져오지 않았어요. 학교 계정으로 다시 로그인해 주세요.':
        'The school sent the app to a different address, so schedules were not fetched. Please sign in to your school account again.',
    '다른 학교 계정으로 로그인되어 있어서 일정을 가져오지 않았어요. 연결해 둔 계정으로 다시 로그인해 주세요.':
        'A different school account is signed in, so schedules were not fetched. Please sign in with the connected account again.',
    '로그인한 계정을 확인하지 못해서 로그인을 저장하지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        'The signed-in account could not be identified, so the sign-in was not saved. Please sign in to your school account again.',
    '로그인은 됐지만 로그인 상태를 저장하지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        'You signed in, but the sign-in could not be saved. Please sign in to your school account again.',
    '앱 화면이 아직 준비되지 않아 로그인 화면을 열지 못했어요. 앱을 화면에 띄운 뒤 다시 시도해 주세요.':
        'The app screen is not ready, so the login screen could not open. Bring the app to the front and try again.',
    '학교 로그인 화면과 연결하지 못했어요. 로그인 화면을 닫고 다시 열어 주세요.':
        'Could not connect to the school login screen. Close the login screen and open it again.',
    '이 기기에서 학교 로그인 정보를 다루지 못했어요. 앱을 다시 켠 뒤 로그인해 주세요.':
        'This device could not handle the school sign-in details. Restart the app and sign in again.',
    '학교 로그인 화면을 확인하지 못했어요. 로그인 화면을 다시 열어 주세요.':
        'Could not check the school login screen. Please open the login screen again.',
    '학교 화면이 예상과 달라 로그인 상태를 확인하지 못했어요. 잠시 후 다시 시도해 주세요.':
        'The school screen looked different than expected, so the sign-in could not be checked. Please try again in a little while.',
    '학교가 다른 주소로 안내해서 로그인을 확인하지 못했어요. 잠시 후 다시 시도해 주세요.':
        'The school sent the app to a different address, so the sign-in could not be checked. Please try again in a little while.',
    '퀴즈에 별도 비밀번호가 필요해서 불러오지 못했어요. 학교 사이트에서 직접 확인해 주세요.':
        'This quiz needs its own password, so it could not be loaded. Please check it on the school website.',
    '다른 학교 로그인이 진행 중이에요. 끝난 뒤에 다시 시도해 주세요.':
        'Another school sign-in is in progress. Please try again after it finishes.',
    '이 기기에서 저장된 로그인 정보를 읽거나 저장하지 못했어요. 기기 잠금을 풀고 다시 시도해 주세요.':
        'This device could not read or save your sign-in details. Unlock the device and try again.',
    '학교 서버의 보안 정보를 확인하지 못했어요. 인터넷 연결과 기기 날짜를 확인해 주세요.':
        'Could not verify the school server security information. Check your internet connection and the date on your device.',
    '학교 서버가 요청을 받아 주지 않았어요. 잠시 후 다시 시도해 주세요.':
        'The school server did not accept the request. Please try again in a little while.',
    '로그인 중 문제가 생겼는데 원인은 알 수 없어요. 잠시 후 다시 시도해 주세요.':
        'Something went wrong while signing in, and the cause is unknown. Please try again in a little while.',
    '학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.':
        'Your school sign-in has ended. Please sign in to your school account again.',
    '앱을 시작하지 못했어요': 'Couldn\'t start the app',
    '저장된 설정을 불러오지 못했어요. 기존 설정과 일정은 그대로예요. 문제가 계속되면 문의해 주세요.':
        'Couldn\'t load your saved settings. Your existing settings and events are untouched. If this keeps happening, please contact support.',
    '학교 정보를 동기화했어요. 일부는 확인하지 못했어요.':
        'School info synced. Some of it could not be checked.',
    '퀴즈 {count}개의 응시 상태를 확인하지 못했어요. 기존 완료 상태는 그대로 둬요.':
        'Attempt status could not be verified for {count} quizzes. Existing completion states are kept.',
    '학습 정보가 부족한 항목 {count}개는 추가하지 않았어요.':
        '{count} items were not added because their learning information is incomplete.',
    '강좌 {count}개의 학습 정보를 확인하지 못했어요. 기존 학습 일정은 그대로 둬요.':
        'Learning information could not be verified for {count} courses. Existing learning events are kept.',
    '학습 시간: {learned} / 출석에 필요한 시간: {required}':
        'Learning time: {learned} / Required attendance time: {required}',
    '{minutes}분 {seconds}초': '{minutes} min {seconds} sec',
    '{minutes}분': '{minutes} min',
    'LMS에서 열기': 'Open in LMS',
    '학사 관리': 'Academic management',
    '학사 정보, LMS, 학사일정 및 시간표 설정':
        'Academic profile, LMS, university calendar and timetable settings',
    '시간표 설정': 'Timetable settings',
    '학교 LMS 연결': 'Connect school LMS',
    'LMS 일정 분류': 'LMS event category',
    '선택한 분류로 LMS 일정을 자동으로 추가하고 동기화해요. 기존 연결 일정에도 적용돼요.':
        'LMS events are automatically added and synced in this category. Existing linked events are also updated.',
    '학교 로그인': 'School sign-in',
    '연결 확인 중': 'Checking connection',
    '로그인 완료': 'Finish signing in',
    '학교에 연결하지 못했어요. 다시 시도해 주세요.':
        'Could not connect to the school. Please try again.',
    '이 로그인 방법은 앱에서 아직 지원하지 않아요.':
        'This sign-in method is not supported in the app yet.',
    '학교 연결을 확인하고 있어요.': 'Checking your school connection.',
    '학교에서 최신 과제·퀴즈·학습 일정을 가져오고 있어요.':
        'Fetching the latest assignments, quizzes and learning events from your school.',
    '학교 정보를 동기화했어요.': 'School info synced.',
    '학교에 연결하지 못했어요. 마지막으로 확인한 정보를 보여 드려요.':
        'Couldn\'t connect to your school. Showing the last checked information.',
    '이 학교의 LMS 연결은 아직 지원하지 않아요.':
        'LMS connections for this school are not yet supported.',
    '퀴즈 상태를 읽을 때 학교에 열람 기록이 남을 수 있어요.':
        'Your school may record a view when Daily reads your quiz status.',
    '학교 계정으로 로그인해 연결하세요.': 'Sign in with your school account to connect.',
    '학교 공식 로그인 화면에서 로그인하면 과제·퀴즈 마감을 자동으로 가져와요. 출석 조건을 확인한 학습 일정도 함께 가져와요.':
        'Sign in on the official school page to automatically import assignment and quiz deadlines. Learning events with verified attendance requirements are imported too.',
    '앱을 켜거나 돌아올 때, 그리고 쓰는 동안 5분마다 확인해요. 학교 로그인이 끝나면 다시 로그인해야 해요.':
        'Updates are checked when the app starts or resumes, and every 5 minutes while in use. Sign in again when your school sign-in ends.',
    '최근 확인: {time}': 'Last checked: {time}',
    '마감일이 없는 항목 {count}개는 달력에 표시하지 않아요.':
        '{count} items without a deadline are not shown on the calendar.',
    '학교 계정으로 로그인': 'Sign in with school account',
    '학교 연결 해제': 'Disconnect school',
    '로그인 정보를 확인하고 있어요.': 'Checking login information.',
    '저장된 로그인 정보를 확인하지 못했어요.': 'Could not read saved login information.',
    '저장된 로그인 정보가 없어요.': 'No login information saved.',
    '연결하면 학교 LMS에서 수업명과 과제·퀴즈·학습 콘텐츠의 제목, 마감, 제출·학습 진행 상태를 읽어 일정으로 만들어요. Google Drive 동기화를 쓰면 가져온 일정과 학교 계정 번호, 연결 여부가 Google 계정의 앱 전용 저장 영역에 함께 저장돼요. 학교 비밀번호와 로그인 기록은 Drive로 보내지 않아요.':
        'When connected, Daily reads course names and the titles, deadlines, and submission or learning progress of assignments, quizzes and learning content from your school LMS and turns them into events. If you use Google Drive sync, those events, your school account number and the connection status are stored in the app-only area of your Google account. Your school password and sign-in records are never sent to Drive.',
    '연결을 해제하면 이 기기에 저장된 로그인 정보와 학교 로그인 기록이 삭제되고, 새 항목을 가져오지 않아요. 이미 가져온 일정은 삭제되지 않아요. 학교 계정 번호는 다시 연결할 때까지 설정에 남아요. Drive에 저장된 데이터는 Google 계정의 앱 데이터 관리에서 삭제할 수 있어요.':
        'Disconnecting deletes the login information and school sign-in record saved on this device and stops importing new items. Events already imported are not deleted. Your school account number stays in settings until you connect again. Data stored in Drive can be deleted through your Google account\'s app data management.',
    '제목·마감·제출 상태는 학교 기준으로 바뀌어요. 직접 완료한 일정은 학교에서 미완료여도 완료로 남아요. 메모·분류·알림은 따로 유지돼요.':
        'Titles, deadlines and submission status update from school. Events you complete manually stay complete even if school reports incomplete. Notes, categories and reminders are kept separately.',
    '과제': 'Assignment',
    '일정': 'Event',
    '아이디·비밀번호는 이 기기의 보안 저장소에만 저장돼요. 다른 기기로 동기화되지 않아요. 자동 로그인은 이 기기에만 적용돼요. LMS에서 가져온 일정과 학교 계정 번호, 연결 여부는 Google 계정으로 동기화돼요. 자동 로그인하면 다른 기기나 브라우저에서는 LMS가 로그아웃될 수 있어요.':
        'Your ID and password are stored only in this device’s secure storage and are not synced to other devices. Auto login applies only to this device. Events imported from the LMS, your school account number and the connection status are synced with your Google account. Auto login may sign you out of the LMS on other devices or browsers.',
    '퀴즈': 'Quiz',
    '강의': 'Lecture',
    '학교 제출 상태: {status}': 'School submission status: {status}',
    '학습 진도: {percent}%': 'Learning progress: {percent}%',
    '전공': 'Major',
    '부전공선택': 'Minor elective',
    '자격과목': 'Certification',
    '단국대학교': 'Dankook University',
    '전남대학교': 'Chonnam National University',
    '죽전캠퍼스': 'Jukjeon campus',
    '광주캠퍼스': 'Gwangju campus',
    '여수캠퍼스': 'Yeosu campus',
    '공식 수업 시간': 'Official class times',
    '원격·시간 미정 강좌': 'Remote & untimed courses',
    '요일·시각이 없는 강좌예요. 추가하면 시간표 아래 원격·시간 미정 강좌에 보여요.':
        'This course has no weekday or time. Once added, it appears under Remote & untimed courses below the timetable.',
    '시험 기간 수업은 빠져 있을 수 있어요. 실제 수업일은 학교 안내를 확인하세요.':
        'Classes in exam weeks may be missing. Check the actual class days with your university.',
    '일부 강좌만 있어요.': 'Only some courses are listed.',
    '학생 참고용 자료예요.': 'For student reference only.',
    '수업 시각이 공개되지 않았어요.': 'Class times have not been published.',
    '최신 변경은 학교에서 확인해 주세요.':
        'Check with your university for the latest changes.',
    '시간 확인이 필요해요': 'Check class times',
    '시간표에 넣을 수 있는 시간 정보가 없어요. 학교에서 시간을 확인한 뒤 직접 추가해 주세요.':
        'There is no time info to place on the timetable. Check the times with your university, then add the class manually.',
    '전공필수': 'Required major',
    '기초': 'Foundation',
    '{year}년도 {semester}': '{year} {semester}',
    '여름계절학기': 'Summer term',
    '겨울계절학기': 'Winter term',
    '이전 학기 더 보기': 'Earlier semesters',
    '다음 학기 더 보기': 'Later semesters',
    '전공심화': 'Advanced major',
    '전공선택': 'Major elective',
    '교직': 'Teacher training',
    '교양': 'General education',
    '일반': 'General elective',
    'MD': 'MD',
    '미분류': 'Unclassified',
    '공식 이수구분': 'Official course category',
    '비고': 'Remarks',
    '캠퍼스 선택': 'Choose campus',
    '캠퍼스': 'Campus',
    '과목명 · 과목코드 · 교수 · 초성 검색': 'Course, code, instructor or Korean initials',
    '학사 정보': 'Academic profile',
    '대학교 선택': 'Choose university',
    '대학교 검색 · 초성 검색 가능': 'Search university or Korean initials',
    'Google 계정 연결': 'Connect Google account',
    '학사일정 지원': 'Academic calendar available',
    '학사일정 준비 중': 'Academic calendar coming soon',
    '시간표 지원': 'Timetable supported',
    '시간표 준비 중': 'Timetable coming soon',
    'LMS 지원': 'LMS supported',
    'LMS 미지원': 'LMS not supported',
    '저장된 학사 정보': 'Saved academic profile',
    '학사 정보 설정': 'Set academic profile',
    '학사 정보 변경': 'Change academic profile',
    '업데이트가 필요해요': 'Update required',
    '새 버전({version})이 나왔어요. 업데이트하기 전에는 일정 보기만 할 수 있어요. 학사일정·LMS·시간표 사용과 일정 추가·수정은 업데이트 뒤에 할 수 있어요.':
        'A new version ({version}) is out. Until you update, you can only view events. Academic calendar, LMS, timetable, and adding or editing events work after you update.',
    '새 버전이 나왔어요. 업데이트하기 전에는 일정 보기만 할 수 있어요. 학사일정·LMS·시간표 사용과 일정 추가·수정은 업데이트 뒤에 할 수 있어요.':
        'A new version is out. Until you update, you can only view events. Academic calendar, LMS, timetable, and adding or editing events work after you update.',
    '업데이트 받기': 'Get the update',
    '새 버전({version})을 받아 뒀어요. 앱을 종료하면 설치돼요. 창만 닫으면 앱이 계속 켜져 있어 설치되지 않아요. 업데이트하기 전에는 일정 보기만 할 수 있어요.':
        'The new version ({version}) is downloaded and installs when you quit the app. Closing the window keeps the app running, so nothing installs. Until you update, you can only view events.',
    '종료하고 업데이트': 'Quit and update',
    '종료하고 업데이트할까요?': 'Quit and update?',
    '저장하지 않은 내용은 사라져요. 설치가 끝나면 앱을 다시 열어 주세요.':
        'Anything you have not saved will be lost. Open the app again when the installation finishes.',
    '저장 중': 'Saving',
    'Google 계정을 연결하면 학사 정보를 저장하고 다른 기기에서도 쓸 수 있어요.':
        'Connect Google to save your academic profile and use it on other devices.',
    '대학 목록을 불러오지 못했어요.': 'Could not load the university list.',
    '학사 정보는 저장할 수 있어요. 이 대학의 학사일정·시간표 연동은 준비 중이에요.':
        'You can save this university. Academic calendar and timetable integration is not yet available.',
    '학사 정보를 저장하지 못했어요. 계정 연결을 확인하고 다시 시도해 주세요.':
        'Could not save your academic profile. Check your account connection and try again.',
    '학사 정보를 설정하면 지원되는 대학의 학사일정과 시간표를 쓸 수 있어요.':
        'Set your academic profile to use supported academic calendars and timetables.',
    '이 대학의 학사일정·시간표 연동은 준비 중이에요.':
        'Academic calendar and timetable integration for this university is not yet available.',
    '시간표 선택': 'Choose timetable',
    '새 학기 시간표 만들기': 'Create a semester timetable',
    '학기 기간 설정 필요': 'Set semester dates',
    '학기 기간 설정': 'Set semester dates',
    '학기 기간 수정': 'Edit semester dates',
    '학기 기간': 'Semester dates',
    '기간을 설정하면 주·일간 일정에 수업이 보여요.':
        'Set semester dates to show classes in weekly and daily schedules.',
    '시작일과 종료일 고르기': 'Choose start and end dates',
    '시작일과 종료일을 골라 주세요.': 'Please choose a start and end date.',
    '학기 기간을 확인하는 중이에요…': 'Checking semester dates…',
    '시작일과 종료일을 포함한 이 기간에만 수업이 주간·일간 캘린더에 보여요.':
        'Classes appear in weekly and daily calendars only within this period, including both dates.',
    '시간표 이름 (선택)': 'Timetable name (optional)',
    '이미 저장된 학기예요. 시간표 목록에서 골라 주세요.':
        'This semester is already saved. Choose it from your timetable list.',
    '1학기': 'First semester',
    '2학기': 'Second semester',
    '{year}년': '{year}',
    '만들기': 'Create',
    '내 시간표': 'My timetable',
    '시간표 이름': 'Timetable name',
    '시간표 이름 변경': 'Rename timetable',
    '강의를 추가하지 못했어요. 다시 시도해 주세요.': 'Could not add the course. Please try again.',
    '겹치는 강의 제외': 'Hide conflicting courses',
    '시간 겹침': 'Time conflict',
    '수업 {count}개': '{count} courses',
    '이번 주': 'This week',
    '{week}주차': 'Week {week}',
    '강의 검색': 'Find courses',
    '직접 추가': 'Add manually',
    '추가됨': 'Added',
    '검색 조건 지우기': 'Clear filters',
    '학교 시간표에서 선택': 'Choose from university catalog',
    '서울캠퍼스': 'Seoul campus',
    '천안캠퍼스': 'Cheonan campus',
    '상명대학교': 'Sangmyung University',
    '강의 목록을 불러오지 못했어요.': 'Could not load the course list.',
    '이 대학의 학교 시간표는 아직 지원하지 않아요.':
        'This university’s course catalog is not supported yet.',
    '게시일 없음(수집일 {date})': 'no publication date (collected {date})',
    '자료 기준일': 'Source date',
    '{term} 자료 보기': 'Show {term} courses',
    '이 학기의 학교 자료가 없어요. 수업은 직접 추가할 수 있어요.':
        'No university data for this semester. You can add classes manually.',
    '학점': 'Credits',
    '학점 정보가 없어요. 학교 원문을 확인해 주세요.':
        'No credit information. Please check the university source.',
    '학과마다 학점이 달라요. 학교 원문을 확인해 주세요.':
        'Credits differ by department. Please check the original source.',
    '강의 방식을 직접 골라 주세요.': 'Please choose a lecture mode.',
    '추가하기 전에 실제 수강 내역과 시간을 확인해 주세요.':
        'Please check your actual enrollment and times before adding.',
    '시간표에 추가': 'Add to timetable',
    '시간표': 'Timetable',
    '잊모기': 'Imogi',
    '잊지 않게 메모해 두세요.': 'Jot it down so you won\'t forget',
    '잊으면 안 되는 일을 적어 보세요': 'Write down something you must not forget',
    '남은 잊모기가 없어요.': 'No imogi left.',
    '완료한 잊모기 {count}개': '{count} completed imogi',
    '미완료로 되돌리기': 'Mark as not done',
    '중요 표시': 'Mark important',
    '중요 표시 해제': 'Remove important mark',
    '잊모기 편집': 'Edit imogi',
    '일정으로 전환': 'Convert to event',
    '잊모기를 저장하지 못했어요. 다시 시도해 주세요.':
        'Could not save the imogi. Please try again.',
    '저장된 잊모기를 읽지 못했어요. 기존 데이터는 그대로 남아 있어요.':
        'Could not read saved imogi. Existing data is preserved.',
    '일정으로 바꿨어요. 잊모기는 완료 목록에 남겨 뒀어요.':
        'Converted to an event. The imogi was kept in the completed list.',
    '미완료 {count}개': '{count} not done',
    '대면 강의': 'In person',
    '실시간 비대면 강의': 'Live online',
    '영상 강의': 'Recorded lecture',
    '휴강': 'Cancelled',
    '시험': 'Exam',
    '시험 날짜': 'Exam date',
    '시험 장소': 'Exam location',
    '시험 추가': 'Add exam',
    '시험 일정': 'Exam schedule',
    '학기': 'Semester',
    '이전 주': 'Previous week',
    '다음 주': 'Next week',
    '시간표 모두 지우기': 'Clear timetable',
    '수업 추가': 'Add class',
    '캘린더': 'Calendar',
    '수업 수정': 'Edit class',
    '수업 삭제': 'Delete class',
    '요일 변경': 'Change weekday',
    '요일을 바꾸면 이 수업의 휴강·수업 방식 변경 {count}건이 지워져요. 새 요일에는 적용할 수 없어요. 계속할까요?':
        'Changing the weekday removes {count} cancellation or lecture-mode change(s) of this class. They cannot apply to the new weekday. Continue?',
    '삭제하고 저장': 'Delete and save',
    '다른 기기에서 지운 수업이라 저장하지 않았어요.':
        'This class was deleted on another device, so it was not saved.',
    '수업 시간': 'Class time',
    '수업 시간 추가': 'Add meeting',
    '과목명': 'Course name',
    '교수명': 'Professor',
    '강의실': 'Classroom',
    '강의실 미지정': 'No classroom',
    '기본 강의 방식': 'Default lecture mode',
    '기본값 사용': 'Use default',
    '이번 수업 방식': 'This class session',
    '꼭 입력해 주세요.': 'Required.',
    '시간표를 읽지 못했어요. 저장된 시간표는 그대로 있어요.':
        'Could not read the timetable. Your saved timetable is safe.',
    '시간표는 Google Drive에 저장돼요.': 'Your timetable is saved to Google Drive.',
    '시간표를 Google Drive에 저장하고 있어요.': 'Saving your timetable to Google Drive.',
    '아직 동기화되지 않은 시간표 변경이 남아 있어요. 다시 시도해 주세요.':
        'Some timetable changes have not synced yet. Please try again.',
    'Google Drive 시간표 데이터가 손상되었거나 지원하지 않는 형식이에요. 기존 데이터는 그대로 남아 있어요.':
        'The Google Drive timetable data is damaged or in an unsupported format. Your existing data is kept as is.',
    '동시에 변경된 시간표가 있어요. 다시 동기화해 주세요.':
        'The timetable changed during sync. Please try syncing again.',
    '시간표를 저장하지 못했어요. 다시 시도해 주세요.':
        'Could not save the timetable. Please try again.',
    '이 수업과 회차별 변경을 삭제할까요?': 'Delete this class and its session changes?',
    '{term} 수업을 모두 지울까요? 휴강과 수업 방식 변경도 함께 지워져요.':
        'Delete all classes in {term}? Cancellations and class format changes will be deleted too.',
    '날씨 예보': 'Weather forecast',
    '장소 관리': 'Manage places',
    '자동 장소 추천': 'Suggest frequent places',
    '장소 고정': 'Pin place',
    '고정 해제': 'Unpin',
    '{place} 삭제': 'Delete {place}',
    '삭제한 장소 다시 표시': 'Restore deleted places',
    '장소를 삭제하지 못했어요. 다시 시도해 주세요.':
        'Could not delete the place. Please try again.',
    '장소 추천을 불러오지 못했어요. 다시 시도': 'Could not load places. Retry',
    '일정 분류 설정': 'Set up categories',
    '사용할 분류를 미리 설정하거나 기본 분류로 시작하세요.':
        'Customize your categories or start with the defaults.',
    '분류 설정하기': 'Manage categories',
    '기본 분류로 시작': 'Start with default categories',
    '새로운 기능': 'What\'s new',
    '대학교 학사일정': 'University calendar',
    '설정 보기': 'View settings',
    '잠금화면에서 이번 달 일정을 확인하세요. 설정은 나중에도 할 수 있어요.':
        'See this month on your Lock Screen. You can set it up later in Settings.',
    '캘린더에서 선택한 지역의 날씨를 확인하세요. 기존 설정은 그대로 유지돼요.':
        'See your selected region\'s forecast in the calendar. Your existing settings are preserved.',
    '최신 일정을 확인하고 있어요.': 'Checking for the latest events.',
    '최신 데이터를 확인하지 못했어요.': 'We could not check for the latest data.',
    '최신 데이터를 확인하는 데 시간이 걸리고 있어요.':
        'Checking for the latest data is taking a while.',
    '동기화를 계속하고 있어요. 끝나면 캘린더가 자동으로 열려요.':
        'Sync is still in progress. The calendar will open when it finishes.',
    '계속 기다리기': 'Keep waiting',
    'Google Drive 연결을 확인해야 해요. 먼저 기기에 저장된 데이터로 계속해 주세요. 그다음 설정에서 연결 상태를 확인해 주세요.':
        'Your Google Drive connection needs a check. Continue with data on this device first. Then check the connection in Settings.',
    '동기화 데이터의 형식을 확인하지 못했어요. 다시 시도해 주세요.':
        'Could not validate the sync data format. Please try again.',
    '동기화 중에 연결된 계정이 바뀌었어요. 다시 시도해 주세요.':
        'The connected account changed during sync. Please try again.',
    '이 기기로 계속': 'Continue on this device',
    '기기에 저장된 데이터로 계속할 수 있어요. 다른 기기의 변경은 아직 반영되지 않았을 수 있어요.':
        'You can continue with data on this device. Changes from other devices may not be here yet.',
    '업데이트하고 있어요': 'Updating',
    '업데이트를 확인하고 있어요': 'Checking for updates',
    '최신 백업을 복원하고 있어요.': 'Restoring the latest backup.',
    '안전하게 보관할 사본을 만들고 있어요.': 'Making a safe copy of your data.',
    '일정을 새 버전에 맞게 바꾸고 있어요.': 'Updating your events for the new version.',
    '업데이트 결과를 확인하고 있어요.': 'Checking the update result.',
    '업데이트한 일정을 백업하고 있어요.': 'Backing up your updated events.',
    '업데이트를 마쳤어요.': 'The update is done.',
    '일정 파일을 읽을 수 없어요': 'Can\'t read your events',
    '시간표, 잊모기, 설정은 그대로 있어요. 앱을 지우지 마세요.':
        'Your timetable, Imogi and settings are safe. Don\'t delete the app.',
    '일정을 아직 열 수 없어요': 'Can\'t open your events yet',
    '다른 작업이 일정을 쓰고 있어요. 잠시 뒤 다시 시도해 주세요.':
        'Something else is using your events. Please try again in a moment.',
    '일정 파일 새로 만들기': 'Start a new event file',
    '일정 파일을 새로 만들까요?': 'Start a new event file?',
    'Drive에 백업된 일정을 다시 받아요. 아직 백업하지 못한 변경은 돌아오지 않아요.':
        'Events backed up to Drive will be downloaded again. Changes that weren\'t backed up won\'t come back.',
    '이 기기에만 있던 일정은 돌아오지 않아요.':
        'Events that were only on this device won\'t come back.',
    '손상된 파일은 지우지 않고 이 기기에 보관해요.':
        'The damaged file is kept on this device, not deleted.',
    '새로 만들기': 'Start new',
    '업데이트를 완료하지 못했어요': 'Couldn\'t finish the update',
    '다시 시도': 'Try again',
    '시스템 설정에 따름': 'Follow system settings',
    '언어': 'Language',
    '설정': 'Settings',
    '알림 설정': 'Notification Settings',
    '계정 설정': 'Account Settings',
    '알림': 'Notifications',
    '일정 알림, 아침 브리핑, D-day 알림':
        'Event reminders, morning briefing, and D-day alerts',
    '계정': 'Account',
    'Siri 단축어 설정': 'Siri Shortcut Setup',
    '잠금화면 월간 캘린더': 'Lock Screen Calendar',
    '잠금화면 설정을 열지 못했어요.': 'Could not open Lock Screen settings.',
    '시그널은 Siri로 Daily에 말하는 기능이에요. 시그널 단축어를 추가하고 Siri에서 Daily 명령을 사용해요.':
        'Signal lets you talk to Daily through Siri. Add the Signal shortcut to use Daily commands with Siri.',
    '시그널 단축어 추가 화면을 열지 못했어요.': 'Could not open the Add Signal Shortcut screen.',
    'Siri 작업 기록': 'Siri Activity',
    'Siri 작업 상세': 'Siri Action Details',
    '작업': 'Action',
    '상태': 'Status',
    '실행 시각': 'Executed at',
    '요약': 'Summary',
    '결과': 'Result',
    '시작': 'Start',
    '종료': 'End',
    '종일 일정': 'All-day event',
    '예': 'Yes',
    '아니요': 'No',
    '기록 전체 삭제': 'Clear all activity',
    'Siri 작업 기록을 불러오지 못했어요.': 'Couldn’t load Siri activity.',
    'Siri 작업 기록을 지우지 못했어요. 다시 시도해 주세요.':
        'Couldn’t clear Siri activity. Please try again.',
    '잠시 후 다시 시도해 주세요.': 'Please try again in a moment.',
    'Siri 작업 기록 삭제': 'Clear Siri activity',
    '저장된 Siri 작업 기록을 모두 지울까요?': 'Delete all saved Siri activity?',
    '성공': 'Success',
    '실패': 'Failed',
    'Siri와 자동화로 실행한 Daily 작업을 날짜별로 확인해요.':
        'Review Daily actions run by Siri and automations by date.',
    '날짜 선택': 'Choose date',
    '전체 날짜 보기': 'Show all dates',
    '기록된 Siri 작업이 없어요.': 'No Siri activity yet.',
    '오늘 일정 보기': 'Today\'s events',
    '내일 일정 보기': 'Tomorrow\'s events',
    '날짜별 일정 보기': 'Events by date',
    '다음 일정 보기': 'Next event',
    'D-day 보기': 'D-day events',
    '달력 열기': 'Open calendar',
    'Siri 작업': 'Siri action',
    '일정은 저장했어요. 다른 기기에는 조금 뒤에 반영돼요.':
        'Your event is saved. It will appear on your other devices a little later.',
    '일정은 저장했어요. 연결되면 다른 기기에도 반영돼요.':
        'Your event is saved. It will appear on your other devices once you\'re connected.',
    'Apple, Google, 동기화 및 계정 관리': 'Apple, Google, sync, and account management',
    '화면': 'Appearance',
    '테마': 'Theme',
    '자동': 'System',
    '화이트': 'Light',
    '다크': 'Dark',
    '달력': 'Calendar',
    '주 시작 요일': 'First day of week',
    '일': 'Sun',
    '월': 'Mon',
    '주 보기': 'Week',
    '월 보기': 'Month',
    '일 보기': 'Day',
    '음력 표시': 'Show lunar dates',
    '월 달력의 각 날짜에 음력 날짜를 함께 표시해요.':
        'Show lunar dates alongside dates in the month calendar.',
    '인접한 달 날짜 표시': 'Show adjacent month dates',
    '위아래 스크롤에서는 월 경계가 분명하지 않아 쓸 수 없어요.':
        'Not available with vertical scrolling, because month boundaries would be unclear.',
    '월간 달력의 첫 주와 마지막 주에 이전·다음 달 날짜를 표시해요.':
        'Show previous and next month dates in the first and last weeks.',
    '이동 방식': 'Navigation style',
    '좌우 슬라이드': 'Swipe horizontally',
    '상하 스크롤': 'Scroll vertically',
    '디자인': 'Design',
    '캘린더 디자인': 'Calendar design',
    '{time} 마감': 'Due {time}',
    '{date}까지': 'Until {date}',
    '{count}일': '{count} days',
    '{date}까지 · {total}일 중 {day}일째': 'Until {date} · day {day} of {total}',
    '학습 {percent}%': '{percent}% learned',
    '이어지는 일정': 'Ongoing',
    '이 날짜에 할 일을 적어 두세요.': 'Write down something to do on this day.',
    '순서 바꾸기': 'Reorder',
    '오른쪽 손잡이를 끌어 순서를 바꿔요.': 'Drag the handle on the right to reorder.',
    '순서를 저장하지 못했어요. 다시 시도해 주세요.': 'Could not save the order. Please try again.',
    '더 보기': 'More',
    '아직 수업이 없어요.': 'No classes yet.',
    '학교 시간표에서 고르거나 직접 추가하세요.':
        'Pick from your school timetable or add one yourself.',
    '이전 해': 'Previous year',
    '다음 해': 'Next year',
    '다른 말로 찾거나 검색어를 지워 보세요.': 'Try other words or clear the search.',
    '두 단': 'Two panes',
    '끄면 목록이 더 길게 보여요. 일정과 기능은 그대로예요.':
        'Turn off for a longer list. Your events and features stay the same.',
    '두루마리': 'Scroll',
    'LMS {count}개 미제출': '{count} not submitted in LMS',
    '개인': 'Personal',
    '학교': 'School',
    '끝남': 'Ended',
    '학사일정 모두 보기': 'See the full academic calendar',
    '이달에는 학사 기간이 없어요.': 'No academic periods this month.',
    '{count}일째': 'day {count}',
    '{total}일 중 {day}일째': 'day {day} of {total}',
    '{month} 학사 기간': '{month} academic periods',
    '학사 기간': 'Academic periods',
    '학기를 세로 띠로': 'Semester as upright bands',
    '학기 레일': 'Semester Rail',
    '이어지는 목록': 'One continuous list',
    '달력 접기': 'Fold calendar',
    '달력 펼치기': 'Unfold calendar',
    '완료한 일정 {count}개 보기': 'Show {count} completed',
    '{count}개 더 보기': 'Show {count} more',
    '다가오는 일정 {count}개': '{count} upcoming',
    '내일': 'Tomorrow',
    '지난 일정': 'Earlier',
    '이후 일정': 'Later',
    '달력과 하루 목록': 'Calendar with a day list',
    '목록 높이 바꾸기': 'Change list height',
    '노선': 'Line',
    '기간은 가는 선': 'Thin lines for long events',
    '언제든 바꿀 수 있어요. 일정과 설정은 그대로예요.':
        'You can change it anytime. Your events and settings stay the same.',
    '{design} 설정': '{design} settings',
    '위쪽 화면': 'Top screen',
    '달력 위에 표시': 'Show above the calendar',
    '끄면 달력이 더 크게 보여요. 일정과 기능은 그대로예요.':
        'Turn it off for a larger calendar. Your events and features stay the same.',
    '보여 줄 화면': 'What to show',
    '계절 그림': 'Season picture',
    '오늘 카드': 'Today card',
    '달마다 바뀌는 그림': 'A picture for each month',
    '날짜와 다음 일정': 'The date and your next event',
    '다음 일정': 'Next event',
    '남은 일정이 없어요.': 'No events left.',
    '{total}개 중 {done}개 완료': '{done} of {total} done',
    '끔': 'Off',
    '첫 화면': 'Start screen',
    '앱을 열었을 때 먼저 보여줄 화면': 'Screen shown when the app opens',
    '주간·일간 표시 방식': 'Week/day layout',
    '목록': 'List',
    '스케줄': 'Schedule',
    '종일 일정 표시': 'Show all-day events',
    '종일 일정 숨기기': 'Hide all-day events',
    '주간': 'Week',
    '월간': 'Month',
    '일간': 'Day',
    '전체 UI 글자 크기': 'Interface text size',
    '기본': 'Default',
    '가운데': 'Center',
    '일정 제목 정렬': 'Event title alignment',
    '일정 정렬 우선순위': 'Event sorting priority',
    '분류 우선': 'Category first',
    '시간 우선': 'Time first',
    '길게 눌러 순서 변경': 'Touch and hold to reorder',
    '크게': 'Large',
    '더 크게': 'Larger',
    '개인정보': 'Privacy',
    '익명 사용성 분석 허용': 'Allow anonymous usage analytics',
    '자동 오류 보고': 'Automatic error reports',
    '오류가 생기면 앱 버전, 기기 정보, 개인정보를 지운 오류 내용을 Google 로그인 계정으로 확인한 뒤 Daily 서버에 비공개로 저장해 개발자가 확인해요. 일정 내용과 계정 정보는 보내지 않아요.':
        'When an error occurs, the app version, device details and the error with personal data removed are verified through your Google sign-in and stored privately on the Daily server for the developer. Event content and account details are never sent.',
    '일정 내용, 검색어, 계정 정보 없이 화면과 기능 사용, 오류 범주, 성능 정보만 수집해요.':
        'Collect screen and feature usage, error categories, and performance only, without event content, searches, or account information.',
    '분석 데이터 삭제': 'Delete analytics data',
    '분석 동의 설정을 저장하지 못했어요. 다시 시도해 주세요.':
        'Could not save analytics consent. Please try again.',
    '분석 수집을 잠시 멈췄어요. 저장하지 못했으니 앱을 닫기 전에 다시 시도해 주세요.':
        'Analytics collection is stopped for now. Saving failed; retry before closing the app.',
    '전송 대기 분석 데이터를 삭제하지 못했어요. 다시 시도해 주세요.':
        'Could not delete queued analytics data. Please try again.',
    '일부 이전 알림을 정리하지 못했어요. 다음 실행에서 다시 시도해요. 정리가 끝날 때까지 새 알림 예약은 잠시 멈춰요.':
        'Some old notifications could not be cleared. Cleanup will retry on the next launch. New reminders are paused until cleanup finishes.',
    '이전에 저장한 학교 로그인 정보, Siri 작업 기록, 일정 사본이 이 기기에 남아 있어요. 다음에 로그아웃할 때 다시 지워요.':
        'School login info, Siri history, or event copies saved earlier are still on this device. We\'ll clear them the next time you sign out.',
    '저장된 학교 로그인 정보, Siri 작업 기록, 일정 사본을 모두 지우지 못했어요. 다음에 앱을 열 때 다시 시도해요.':
        'Couldn\'t clear all saved school login info, Siri history, or event copies. We\'ll try again next time you open the app.',
    '이 기기에 전송 대기 중인 익명 분석 데이터를 삭제해요.':
        'Delete anonymous analytics waiting to be sent from this device.',
    '이 기기에 전송 대기 중인 익명 분석 데이터를 삭제할까요? 이미 전송되어 집계된 데이터는 계정이나 기기와 연결되지 않아 특정 사용자를 식별하거나 되돌릴 수 없어요.':
        'Delete anonymous analytics waiting on this device? Data already sent is aggregated without an account or device link, so it cannot identify or be restored for a specific user.',
    '전송 대기 분석 데이터를 삭제했어요.': 'Analytics data waiting to be sent was deleted.',
    '위젯에서 제목 숨기기': 'Hide titles in widgets',
    '위젯에 일정 제목 대신 일정이라고만 표시해요. 이 기기에만 적용돼요.':
        'Shows “Event” instead of event titles in widgets. Applies only to this device.',
    '작업 표시줄 달력에 일정 제목 대신 일정이라고만 표시해요. 이 기기에만 적용돼요.':
        'Shows “Event” instead of event titles in the taskbar calendar. Applies only to this device.',
    '앱 잠금': 'App Lock',
    '앱을 다시 열 때 본인인지 확인해요.': 'Confirm it’s you when the app is reopened.',
    '화면만 가리기': 'Cover screen',
    'PIN 잠금': 'PIN lock',
    '기기 잠금': 'Device lock',
    '생체인식 잠금 해제': 'Biometric unlock',
    '분류': 'Categories',
    '분류 추가': 'Add category',
    '캘린더 데이터 옮기기': 'Import calendar data',
    'Apple 캘린더 또는 Google 캘린더에서 가져와요.':
        'Import from Apple Calendar or Google Calendar.',
    'Samsung 캘린더 또는 Google 캘린더에서 가져와요.':
        'Import from Samsung Calendar or Google Calendar.',
    '이전': 'Back',
    '다음': 'Next',
    'Apple로 계속': 'Continue with Apple',
    '계정 없이 시작': 'Start Without an Account',
    'Google 연결 중': 'Connecting Google',
    'Google로 계속': 'Continue with Google',
    '연결 취소': 'Cancel connection',
    '검색': 'Search',
    '오늘': 'Today',
    '음력 {date}': 'Lunar {date}',
    '빠른 보기': 'Quick View',
    '일정 추가': 'Add Event',
    '광고': 'Ad',
    '광고 동의 설정': 'Ad consent',
    '광고에 정보를 써도 되는지 다시 정해요.': 'Change whether your information may be used for ads.',
    '이전 날': 'Previous Day',
    '다음 날': 'Next Day',
    '일정 수정': 'Edit Event',
    '저장': 'Save',
    '취소': 'Cancel',
    '삭제': 'Delete',
    '수정': 'Edit',
    '제목': 'Title',
    '시간': 'Time',
    '장소': 'Location',
    '\'{name}\' 일정을 추가했어요.': 'Added \'{name}\'.',
    '\'{name}\' 템플릿을 삭제할까요? 이미 추가한 일정은 그대로 남아요.':
        'Delete the \'{name}\' template? Events already added stay as they are.',
    '(+{count}일)': '(+{count}d)',
    '{name} 바로 추가': 'Add {name} now',
    '빠른 추가': 'Quick add',
    '예: 운동': 'e.g. Workout',
    '일정 추가 화면에서 한 번에 등록할 일정을 관리해요.':
        'Manage events you can add in one tap from the add-event screen.',
    '일정 템플릿': 'Event templates',
    '저장된 템플릿이 없어요. 일정 추가·수정 화면에서 \'템플릿으로 저장\'을 눌러 주세요.':
        'No saved templates. Tap \'Save as template\' in the add or edit event screen.',
    '종일 · {count}일': 'All day · {count} days',
    '기간': 'Period',
    '당일': 'Same day',
    '{count}일간': '{count} days',
    '하루 줄이기': 'Shorten by a day',
    '하루 늘리기': 'Extend by a day',
    '즐겨찾기': 'Favorite',
    '즐겨찾기 해제': 'Remove favorite',
    '템플릿 삭제': 'Delete template',
    '템플릿 수정': 'Edit template',
    '템플릿 이름': 'Template name',
    '템플릿으로 일정을 추가하지 못했어요. 다시 시도해 주세요.':
        'Couldn\'t add the event from the template. Please try again.',
    '템플릿으로 저장': 'Save as template',
    '일정을 저장하지 못했어요. 입력한 내용은 그대로 있으니 다시 저장해 주세요.':
        'Could not save the event. What you entered is still here, so try saving again.',
    '일정을 저장하지 못했어요. 다시 시도해 주세요.': 'Could not save the event. Please try again.',
    '일정을 삭제하지 못했어요. 다시 시도해 주세요.':
        'Could not delete the event. Please try again.',
    '일정을 옮기지 못했어요. 다시 시도해 주세요.': 'Could not move the event. Please try again.',
    '템플릿을 저장하지 못했어요. 다시 시도해 주세요.':
        'Couldn\'t save the template. Please try again.',
    '템플릿을 저장했어요.': 'Template saved.',
    '앱 업데이트가 필요해서 일정을 추가할 수 없어요.':
        'An app update is required before adding events.',
    '공휴일 분류에는 일정을 추가할 수 없어요. 템플릿을 수정해서 분류를 다시 선택해 주세요.':
        'You can\'t add events to the holiday category. Edit the template and choose another category.',
    '템플릿의 분류가 삭제됐어요. 템플릿을 수정한 뒤 다시 시도해 주세요.':
        'The template\'s category was deleted. Edit the template and try again.',
    '템플릿은 최대 367일 기간까지만 저장할 수 있어요. 기간을 줄여 주세요.':
        'Templates can span at most 367 days. Shorten the period.',
    '이 날짜에는 없는 시각이라 추가하지 못했어요. 시간을 직접 정해 주세요.':
        'That time doesn\'t exist on this date, so the event wasn\'t added. Please set the time yourself.',
    '일정 알람을 쓸 수 없어서 바로 추가하지 않았어요. 알람 권한을 확인하거나 일정을 직접 추가해 주세요.':
        'The event alarm isn\'t available, so the event wasn\'t added. Check alarm permission or add the event manually.',
    '메모': 'Notes',
    '종일': 'All-day',
    '반복': 'Repeat',
    '없음': 'None',
    '완료': 'Done',
    '미완료': 'Not done',
    '기한 없는 학습 {count}개': '{count} learning items without a period',
    '학교가 학습 기간을 정하지 않아 달력 대신 여기에 보여 줘요.':
        'The school set no learning period, so these are listed here instead of on the calendar.',
    '지도 바로가기': 'Open in Maps',
    '지도를 열지 못했어요.': 'Could not open the map.',
    '링크를 열지 못했어요.': 'Could not open the link.',
    '개인정보 처리방침': 'Privacy policy',
    '이 링크는 열 수 없어요. 웹, 메일, 전화, Zoom 주소만 열 수 있어요.':
        'This link can’t be opened. Only web, email, phone, and Zoom addresses can be opened.',
    '일정 없음': 'No events',
    '{date} 시작': 'Start of {date}',
    '{date} 끝': 'End of {date}',
    '더 당기면 다음 달로 이동': 'Pull further for the next month',
    '놓으면 다음 달로 이동': 'Release for the next month',
    '더 당기면 이전 달로 이동': 'Pull further for the previous month',
    '놓으면 이전 달로 이동': 'Release for the previous month',
    '더 당기면 다음 주로 이동': 'Pull further for the next week',
    '놓으면 다음 주로 이동': 'Release for the next week',
    '더 당기면 이전 주로 이동': 'Pull further for the previous week',
    '놓으면 이전 주로 이동': 'Release for the previous week',
    '더 당기면 다음 날로 이동': 'Pull further for the next day',
    '놓으면 다음 날로 이동': 'Release for the next day',
    '더 당기면 이전 날로 이동': 'Pull further for the previous day',
    '놓으면 이전 날로 이동': 'Release for the previous day',
    '더 굴리면 다음 달로 이동': 'Keep scrolling for the next month',
    '다음 달로 이동': 'Going to the next month',
    '더 굴리면 이전 달로 이동': 'Keep scrolling for the previous month',
    '이전 달로 이동': 'Going to the previous month',
    '더 굴리면 다음 주로 이동': 'Keep scrolling for the next week',
    '다음 주로 이동': 'Going to the next week',
    '더 굴리면 이전 주로 이동': 'Keep scrolling for the previous week',
    '이전 주로 이동': 'Going to the previous week',
    '더 굴리면 다음 날로 이동': 'Keep scrolling for the next day',
    '다음 날로 이동': 'Going to the next day',
    '더 굴리면 이전 날로 이동': 'Keep scrolling for the previous day',
    '이전 날로 이동': 'Going to the previous day',
    '일정 {count}개': '{count} events',
    '검색 닫기': 'Close search',
    '현재 보기에서 검색': 'Search current view',
    'D-day 일정만 보기': 'Show only D-day events',
    '공휴일 표시': 'Show holidays',
    '공휴일 날짜 배경': 'Holiday date background',
    '공휴일 분류 색상을 날짜 배경에 표시해요.':
        'Use the holiday category color as the date background.',
    '다음 날에도 표시': 'Also show on following days',
    '월간 캘린더와 목록에서 이 일정이 걸친 날짜마다 보여 줘요. 끄면 시작 날짜에만 보여 주고, 스케줄 보기는 바뀌지 않아요.':
        'Show this event on every date it spans in the month calendar and lists. When off, it appears only on its start date. Schedule view is unchanged.',
    '분류 표시': 'Visible categories',
    '검색어 지우기': 'Clear search',
    '열기': 'Open',
    '자세히 보기': 'View details',
    '주': 'week',
    '개월': 'month',
    '년': 'year',
    '번': 'time',
    '제목을 입력해 주세요.': 'Enter a title.',
    '시작일': 'Start date',
    '종료일': 'End date',
    '시작 시간': 'Start time',
    '종료 시간': 'End time',
    '알림 직접 입력': 'Custom reminder',
    '일정 알람': 'Event alarm',
    '종일 일정 알람 시각': 'All-day alarm time',
    '알람 시각': 'Alarm time',
    '알람 직접 입력': 'Custom alarm',
    '몇 분 전에 울릴까요?': 'How many minutes before should it ring?',
    '날짜·시각 지정': 'Pick date & time',
    '일정 시각을 바꿔도 정한 알람 시각은 그대로예요.':
        'This alarm time stays the same even if the event time changes.',
    '지난 시각이라 알람이 울리지 않아요.': 'This time has passed, so the alarm will not ring.',
    '지난 시각의 알람은 울리지 않아요.': 'Alarms at times that have passed will not ring.',
    'URL / 링크': 'URL / Link',
    '날씨': 'Weather',
    '예: 흐림': 'e.g. Cloudy',
    'D-day 표시': 'Show D-day',
    '달력과 일정 목록에 D-day를 함께 보여 줘요.': 'Show D-day in the calendar and event list.',
    '제목, 메모, 장소 검색': 'Search title, notes, or location',
    '검색 결과가 없어요.': 'No results found.',
    '검색하지 못했어요. 다시 시도해 주세요.': 'Could not search. Please try again.',
    'Apple 연동 해지': 'Disconnect Apple',
    'Google 연동 해지': 'Disconnect Google',
    'D-day 알림': 'D-day reminders',
    'Daily 계정': 'Daily Account',
    'Daily 버전': 'Daily Version',
    'Daily 테스트 버전': 'Daily Test Version',
    'Google Drive 동기화': 'Google Drive Sync',
    'Google 계정': 'Google Account',
    'Google로 로그인하면 Daily 계정에 연결돼요.':
        'Signing in with Google links it to your Daily account.',
    '이 계정의 Google Drive에 일정, 설정, 시간표를 백업하고 다른 기기의 변경을 가져와요.':
        'Back up events, settings, and timetables to this account’s Google Drive, then retrieve changes from other devices.',
    '지금 동기화': 'Sync now',
    'Google 연결이 끊겼어요. 다시 연결하면 동기화가 이어져요.':
        'Google is disconnected. Reconnect to resume syncing.',
    'Google로 로그인하면 백업에 필요한 Google Drive 권한도 함께 요청해요.':
        'Google sign-in also asks for the Google Drive access needed for backup.',
    'Google 다시 연결': 'Reconnect Google',
    'Daily 계정 탈퇴': 'Delete Daily Account',
    '이 기기 데이터 모두 지우기': 'Erase All Data on This Device',
    'Apple로 로그인됨': 'Signed in with Apple',
    'Apple 로그인': 'Apple Sign-In',
    'Daily 계정에 연결된 Apple 로그인이에요.':
        'This Apple sign-in is linked to your Daily account.',
    'Apple 로그인만으로 Daily를 사용할 수 있어요.':
        'You can use Daily with Apple sign-in only.',
    'Apple 또는 Google 계정을 연결할 수 있어요.':
        'You can link an Apple or Google account.',
    '{providers} 로그인 연결됨': '{providers} sign-in linked',
    '아직 동기화 기록이 없어요.': 'No sync activity yet.',
    '백업 중': 'Backing up',
    '복원 중': 'Restoring',
    '동기화 중': 'Syncing',
    '다른 기기 변경 확인 중': 'Checking changes from other devices',
    '백업 완료': 'Backup complete',
    '동기화 완료': 'Sync complete',
    '최신 상태': 'Up to date',
    '다른 기기에서 바뀐 내용을 확인하고 있어요': 'Checking what changed on other devices',
    '동기화 완료 · 다른 기기 변경 복원':
        'Sync complete · restored changes from another device',
    'PIN 확인': 'Verify PIN',
    '계속': 'Continue',
    '기본 알림 직접 입력': 'Enter default reminder',
    '동기화 상태': 'Sync Status',
    '로그아웃': 'Sign Out',
    '아침 브리핑': 'Morning Briefing',
    '분류 삭제': 'Delete Category',
    '분류 목록에는 없지만 일정이 남은 분류예요. 숨기거나 일정을 다른 분류로 옮길 수 있어요.':
        'These categories are not in the list but still have events. You can hide them or move their events to another category.',
    '분류 수정': 'Edit Category',
    '사용자 지정 색상': 'Custom Color',
    '시간 선택': 'Choose Time',
    '시간 표시 방식': 'Time Format',
    '시스템 알림 설정 열기': 'Open System Notification Settings',
    '백업 삭제 후 해제': 'Delete backup and disconnect',
    '백업 없이 로그아웃': 'Sign out without backup',
    '백업하지 못했어요': 'Backup Failed',
    '버그 제보': 'Report a Bug',
    'Google로 로그인한 경우에만 Daily에 비공개로 제보할 수 있어요.':
        'You can send a private report to Daily only when signed in with Google.',
    'Google 로그인이 필요해요.': 'Google Sign-In Required',
    '확인': 'OK',
    '버그 제보는 Google로 로그인한 경우에만 보낼 수 있어요. 계정 설정에서 Google 계정을 연결해 주세요.':
        'Bug reports are available while using Daily with Google sign-in. Connect your Google account in Account Settings.',
    'Google 계정 이메일 {email}을 제보 연락처로 수집해요. 이메일은 제보와 함께 Daily 서버에 비공개로 저장되고 90일 뒤 삭제돼요.':
        'Your Google account email, {email}, will be collected as the report contact. It is stored privately with the report on the Daily server and deleted after 90 days.',
    '작성한 제보 내용은 공개되지 않고 Daily 서버에 비공개로 저장돼요. 로그인 정보·이메일·전화번호와 따옴표 안의 글은 저장 전에 가려져요.':
        'Your report is not published; it is stored privately on the Daily server. Login details, email addresses, phone numbers and quoted text are masked before it is stored.',
    '문제 설명': 'Problem Description',
    '재현 방법': 'Steps to Reproduce',
    '예상 동작': 'Expected Behavior',
    '실제 동작': 'Actual Behavior',
    '필수 입력 항목이에요.': 'This field is required.',
    '제보 보내기': 'Send Report',
    '버그 제보를 보냈어요.': 'Bug Report Sent',
    '제보를 받았어요. 제보 번호: {id}': 'We received your report. Report number: {id}',
    'Google 로그인 정보를 확인하지 못했어요.': 'We could not check your Google sign-in.',
    '버그 제보를 보내지 못했어요. 네트워크를 확인한 뒤 다시 시도해 주세요.':
        'We could not send the bug report. Check your network and try again.',
    'Google 로그인 상태를 확인한 뒤 다시 시도해 주세요.':
        'Check your Google sign-in status and try again.',
    '버그 제보 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.':
        'Too many bug reports were sent. Please try again shortly.',
    '버그 제보 내용을 다시 확인해 주세요.': 'Review the bug report content and try again.',
    '버그 제보 결과를 확인하지 못했어요.': 'We could not confirm the bug report result.',
    '버그 제보를 보내지 못했어요. 잠시 후 다시 시도해 주세요.':
        'We could not send the bug report. Please try again shortly.',
    '연동 해지': 'Disconnect',
    '연동만 해제': 'Disconnect only',
    '저장 내용 초기화': 'Delete saved data',
    '적용': 'Apply',
    '직접 입력': 'Custom',
    '잠금 방식 변경': 'Change Lock Method',
    '잠금 방식 선택': 'Choose Lock Method',
    '한 자리 지우기': 'Delete one digit',
    '앱 정보': 'App Information',
    '일정이 시작돼요.': 'Your event is starting.',
    '이미 시작한 일정이에요.': 'This event has already started.',
    '오늘 종일 일정이에요.': 'This is an all-day event today.',
    '{hours}시간 {minutes}분 전': '{hours} h {minutes} min before',
    '{days}일 {hours}시간 전': '{days} d {hours} h before',
    '일정 시작 {time}이에요.': 'It is {time} the event starts.',
    'D-day 일정 알림이에요.': 'This is a D-day event reminder.',
    '오늘의 일정': 'Today\'s Events',
    '오늘 등록된 일정이 없어요.': 'You have no events today.',
    ' 외 {count}개 더 있어요.': ' and {count} more.',
    '시작할 때': 'At start time',
    '{count}분 전': '{count} minutes before',
    '{count}일 전': '{count} days before',
    '{count}시간 전': '{count} hours before',
    '매일 정한 시간에 오늘 일정을 알려줘요.':
        'Shows today\'s events at the selected time each day.',
    'GitHub 페이지를 열지 못했어요.': 'Could not open the GitHub page.',
    '앱 잠금을 해제하려면 PIN을 입력해 주세요.': 'Enter your PIN to unlock the app.',
    '이 기기에서는 기기 잠금을 사용할 수 없어요.': 'Device lock isn’t available on this device.',
    '잠금 방식을 바꿀까요?': 'Change the lock method?',
    '기본 일정 알림': 'Default event reminders',
    '몇 분 전에 알릴까요?': 'How many minutes before?',
    '종일 일정 알림 시간': 'All-day reminder time',
    '종일 일정의 알림 기준 시간': 'Default reminder time for all-day events',
    '새 학기 이용권': 'New semester pass',
    '이번 학기 이용권을 살 수 있어요. 설정의 Daily 프리미엄에서 확인해 주세요.':
        'This semester\'s pass is on sale. See Daily Premium in Settings.',
    'Daily 프리미엄': 'Daily Premium',
    '이용권을 확인하고 구독을 관리해요.': 'Check your pass and manage your subscription.',
    '이용권이 필요한 기능이에요': 'This feature needs a pass',
    '이미 있는 일정과 데이터는 그대로 있어요. 새로 가져오기와 갱신만 멈춰요.':
        'Your existing events and data stay as they are. Only new imports and updates stop.',
    '이용권 보기': 'See passes',
    '설정 열기': 'Open settings',
    '이용권으로 쓰는 기능': 'Included with a pass',
    '다른 기능은 모두 무료예요.': 'Everything else is free.',
    '이용 중': 'In use',
    '이 기기에서는 구매할 수 없어요. iPhone, iPad, Mac, Android에서 같은 Google 계정으로 구독하면 여기서도 쓸 수 있어요.':
        'You can\'t buy a pass on this device. Subscribe with the same Google account on iPhone, iPad, Mac or Android to use it here too.',
    '결제 다시 확인': 'Check payment again',
    '구매 복원': 'Restore purchases',
    '구독 관리와 해지': 'Manage or cancel subscription',
    '이용약관': 'Terms of use',
    '개인정보처리방침': 'Privacy policy',
    '이용권은 지금 로그인한 Google 계정에 연결돼요. 이용권이 끝나도 일정과 가져온 데이터는 지워지지 않아요.':
        'A pass is linked to the Google account you are signed in to. Your events and imported data are not deleted when it ends.',
    '과제·퀴즈·학습 일정을 학교에서 자동으로 가져와요.':
        'Imports assignments, quizzes and learning deadlines from your school automatically.',
    'Duet 연결': 'Duet connection',
    'AI 앱과 대화하면서 Daily 일정을 확인하고 추가해요.':
        'Check and add Daily events while chatting with an AI app.',
    'iPhone과 iPad 잠금화면의 달력을 계속 갱신해요.':
        'Keeps the calendar on your iPhone and iPad Lock Screen up to date.',
    '광고 제거': 'No ads',
    '앱에 광고가 나오지 않아요.': 'Daily shows no ads.',
    '이용권은 Google 계정에 연결돼요.': 'A pass is linked to a Google account.',
    '{date}까지 이용할 수 있어요.': 'Available until {date}.',
    '이용권을 확인하고 있어요.': 'Checking your pass.',
    '이용권을 확인하지 못했어요.': 'Could not check your pass.',
    '지금 쓰는 이용권이 없어요.': 'You have no pass right now.',
    '무료체험 중이에요.': 'You are on a free trial.',
    '월간 구독을 쓰고 있어요.': 'You have a monthly subscription.',
    '연간 구독을 쓰고 있어요.': 'You have a yearly subscription.',
    '학기권을 쓰고 있어요.': 'You have a semester pass.',
    '이용권을 확인하지 못했어요. 네트워크를 확인한 뒤 다시 시도해 주세요.':
        'Could not check your pass. Check your network and try again.',
    '전부터 Daily를 써 주셔서 학교 LMS 연결, 잠금화면 월간 캘린더, 광고 제거는 계속 무료예요.':
        'Thank you for using Daily from early on. The school LMS connection, the Lock Screen Calendar and no ads stay free for you.',
    '판매 중인 이용권을 불러오지 못했어요.': 'Could not load the passes on sale.',
    '이용권 고르기': 'Choose a pass',
    '1개월 무료체험': '1-month free trial',
    '자동으로 갱신되지 않아요': 'Does not renew automatically',
    '무료체험 시작하기': 'Start free trial',
    '학기권 사기': 'Buy semester pass',
    '구독하기': 'Subscribe',
    '월간 구독': 'Monthly',
    '연간 구독': 'Yearly',
    '학기권 {count}개월': 'Semester pass, {count} months',
    '월 {price}': '{price} / month',
    '연 {price}': '{price} / year',
    '오늘 한 번만 결제해요: {price}': 'You pay once, today: {price}',
    '자동으로 갱신되지 않아요. 해지할 필요가 없어요.':
        'It does not renew automatically, so there is nothing to cancel.',
    '오늘부터 1개월은 무료예요. {date}부터 달마다 자동으로 결제돼요: {price}':
        'Free for 1 month from today. From {date} you are charged automatically every month: {price}',
    '오늘부터 1개월은 무료예요. {date}부터 해마다 자동으로 결제돼요: {price}':
        'Free for 1 month from today. From {date} you are charged automatically every year: {price}',
    '무료체험이 끝나기 24시간 전까지 해지하면 결제되지 않아요.':
        'Cancel at least 24 hours before the trial ends and you are not charged.',
    '오늘 결제하고, 해지할 때까지 달마다 자동으로 결제돼요: {price}':
        'You pay today and then automatically every month until you cancel: {price}',
    '오늘 결제하고, 해지할 때까지 해마다 자동으로 결제돼요: {price}':
        'You pay today and then automatically every year until you cancel: {price}',
    '해지는 아래 ‘구독 관리와 해지’나 Google Play의 정기 결제에서 할 수 있어요.':
        'You can cancel under "Manage or cancel subscription" below or in Google Play subscriptions.',
    '해지는 아래 ‘구독 관리와 해지’나 App Store의 구독에서 할 수 있어요. 다음 결제 24시간 전까지 해지해 주세요.':
        'You can cancel under "Manage or cancel subscription" below or in App Store subscriptions. Cancel at least 24 hours before the next charge.',
    '이용권이 없어서 기본 문구로 알려 드려요.':
        'Without a pass, briefings use the standard text.',
    '이용권이 없어서 새로 가져오지 않아요. 이미 가져온 일정은 그대로 있어요.':
        'Without a pass nothing new is imported. Events already imported stay.',
    '탈퇴해도 스토어 구독은 해지되지 않아요. Daily 프리미엄의 ‘구독 관리와 해지’에서 먼저 해지해 주세요.':
        'Deleting the account does not cancel your store subscription. Cancel it first under "Manage or cancel subscription" in Daily Premium.',
    '판매 기간이 바뀌었어요. 화면을 다시 열어 주세요.':
        'The sale period has changed. Please open this screen again.',
    '결제를 시작하지 못했어요. 잠시 후 다시 시도해 주세요.':
        'Could not start the payment. Please try again shortly.',
    '구매를 복원하지 못했어요. 잠시 후 다시 시도해 주세요.':
        'Could not restore purchases. Please try again shortly.',
    '복원할 구매가 없어요.': 'There are no purchases to restore.',
    '구매를 확인했어요.': 'Your purchase is confirmed.',
    '결제 승인을 기다리고 있어요. 승인되면 자동으로 적용돼요.':
        'Waiting for the payment to be approved. It applies automatically once approved.',
    '결제를 마치지 못했어요. 결제됐다면 구매 복원을 눌러 주세요.':
        'The payment did not finish. If you were charged, tap Restore purchases.',
    '다른 Daily 계정에 연결된 구매예요. 그 계정으로 로그인해 주세요.':
        'This purchase is linked to another Daily account. Please sign in to that account.',
    '구매를 확인하지 못했어요. 앱을 다시 켜도 그대로면 버그 제보로 알려 주세요.':
        'Could not confirm the purchase. If it stays this way after restarting the app, please send a bug report.',
    '결제는 됐지만 아직 확인하지 못했어요. 다시 결제하지 말고 ‘결제 다시 확인’을 눌러 주세요.':
        'You were charged, but the purchase is not confirmed yet. Do not pay again; tap "Check payment again".',
    '저녁 브리핑': 'Evening Briefing',
    '매일 정한 시간에 내일 일정을 알려줘요.': 'Get tomorrow\'s events at a set time every day.',
    '저녁 브리핑 시간': 'Evening briefing time',
    '내일의 일정': 'Tomorrow\'s Events',
    '내일 등록된 일정이 없어요.': 'You have no events tomorrow.',
    'AI 일정 정리': 'AI schedule summary',
    'Daily 비서': 'Daily Assistant',
    '안 읽은 정리 있음': 'unread summary',
    '아직 받은 정리가 없어요.': 'No summaries yet.',
    '다음 정리는 {time}에 와요.': 'The next one arrives on {time}.',
    '알림 설정에서 브리핑을 켜면 여기에 모여요.':
        'Turn on briefings in notification settings to collect them here.',
    'AI 일정 정리가 꺼져 있어요.': 'AI schedule summary is off.',
    '알림 설정 열기': 'Open notification settings',
    '브리핑을 AI가 읽기 쉬운 문장으로 써 줘요.':
        'AI writes your briefings in easy-to-read sentences.',
    'AI 일정 정리를 켤까요?': 'Turn on AI schedule summary?',
    '브리핑 문장을 만들려고 일정을 Daily 서버를 거쳐 Google Gemini로 보내요.':
        'To write your briefings, your events are sent to Google Gemini through the Daily server.',
    '보내요': 'Sent',
    '일정 제목과 날짜·시각, 지난 7일의 밀린 마감. 제목은 적힌 그대로 보내요.':
        'Event titles, dates and times, and overdue deadlines from the past 7 days. Titles are sent exactly as written.',
    '이것도 포함돼요': 'Also included',
    'LMS나 다른 캘린더에서 가져온 일정, 달력에서 숨긴 분류의 일정':
        'Events imported from your LMS or other calendars, and events in categories you have hidden in the calendar',
    '보내지 않아요': 'Not sent',
    '메모, 장소, 링크': 'Notes, locations and links',
    '보관': 'Storage',
    'Google이 오남용을 막으려고 55일 동안 보관하고, 해외에 저장될 수 있어요. 제품 개선에는 쓰지 않아요.':
        'Google keeps this data for 55 days to prevent misuse and may store it outside your country. It is not used to improve Google products.',
    '켜지 않아도 브리핑은 기본 문구로 받을 수 있어요. Google 로그인이 필요하고, 언제든 끌 수 있어요.':
        'If you leave this off, you still get briefings with standard text. Google sign-in is required, and you can turn this off at any time.',
    '개인정보 처리방침 보기': 'View privacy policy',
    '만 18세 이상이에요': 'I am 18 or older',
    '동의하고 켜기': 'Agree and turn on',
    '브리핑 알림 예약을 바꾸지 못했어요. 알림 권한을 확인한 뒤 다시 시도해 주세요.':
        'Could not update the briefing notifications. Check the notification permission and try again.',
    '아침 브리핑 시간': 'Morning briefing time',
    '브리핑을 받을 시간': 'Time to receive the briefing',
    'D-day 알림 직접 입력': 'Custom D-day reminder',
    'LMS 과제 마감 알림': 'LMS assignment due reminders',
    '과제 마감 알림': 'Assignment due reminders',
    'Daily에서 완료한 과제는 알리지 않아요.':
        'Assignments you mark complete in Daily are not reminded.',
    '마감 몇 시간 전부터': 'Start how many hours before the due time',
    '알림 간격': 'Reminder interval',
    '알림 횟수': 'Number of reminders',
    '마감 {h}시간 전': '{h}h before due',
    '줄이기': 'Decrease',
    '늘리기': 'Increase',
    '며칠 전에 알릴까요? 예: 7': 'How many days before? e.g. 7',
    '{min}~{max} 사이의 숫자를 입력해 주세요': 'Enter a number from {min} to {max}',
    '앱 잠금 PIN 설정': 'Set App Lock PIN',
    '잠금 방식': 'Lock method',
    '버전 {version} · 두 번 눌러 GitHub 열기':
        'Version {version} · Double-tap to open GitHub',
    '이름': 'Name',
    '색상': 'Color',
    '"{category}" 분류를 삭제할까요?': 'Delete the “{category}” category?',
    '분류의 일정을 처리하지 못해 분류를 남겼어요. 다시 시도해 주세요.':
        'Couldn\'t update this category\'s events, so the category was kept. Please try again.',
    '일정 {count}개를 삭제할까요? 삭제한 일정은 되돌릴 수 없어요.':
        'Delete {count} events? Deleted events can\'t be restored.',
    '"{category}" 분류에 일정 {count}개가 있어요. 일정을 어떻게 할까요?':
        'The “{category}” category has {count} events. What should happen to them?',
    '다른 분류로 옮기기': 'Move to another category',
    '일정도 모두 삭제': 'Delete the events too',
    '옮길 분류': 'Move to',
    'LMS 일정 {count}개는 지울 수 없어서 그대로 남겨요.':
        '{count} LMS events can\'t be deleted, so they will stay as they are.',
    'LMS 일정 {count}개는 지울 수 없어서 선택한 분류로 옮겨요.':
        '{count} LMS events can\'t be deleted, so they will move to the selected category.',
    '닫기': 'Close',
    '입력한 내용을 버릴까요?': 'Discard what you entered?',
    '저장하지 않고 닫으면 입력한 내용이 사라져요.':
        'What you entered will be lost if you close without saving.',
    '계속 편집': 'Keep editing',
    '버리기': 'Discard',
    '빨강': 'Red',
    '초록': 'Green',
    '파랑': 'Blue',
    '검색/필터': 'Search / Filter',
    '반복 종료': 'Repeat ends',
    '종료 없음': 'Never',
    '날짜 정하기': 'Set end date',
    '횟수 정하기': 'Set count',
    '반복 간격': 'Repeat interval',
    '몇 {unit}마다 반복할까요?': 'Repeat every how many {unit}?',
    '반복 간격 단위: 일': 'days',
    '반복 간격 단위: 주': 'weeks',
    '반복 간격 단위: 개월': 'months',
    '반복 간격 단위: 년': 'years',
    '반복 간격 단위: 번': 'times',
    '반복 횟수': 'Number of repeats',
    '몇 회 반복할까요?': 'How many times should it repeat?',
    '제목을 입력해야 일정을 저장할 수 있어요.': 'Enter a title before saving the event.',
    '종료일은 시작일과 같거나 이후여야 해요.':
        'The end date must be on or after the start date.',
    '종료 시간은 시작 시간보다 늦어야 해요.': 'The end time must be later than the start time.',
    '반복 간격은 1 이상이어야 해요.': 'The repeat interval must be at least 1.',
    '반복 일정에는 아직 알람을 쓸 수 없어요.':
        'Alarms aren\'t available for repeating events yet.',
    '알람 지원 상태를 확인하고 있어요.': 'Checking alarm support.',
    '이 기기에서는 일정 알람을 쓸 수 없어요.': 'Event alarms are unavailable on this device.',
    '시스템 설정에서 Daily의 알람 권한을 허용해 주세요.':
        'Allow Daily alarm access in system settings.',
    '0 이상의 숫자를 입력해 주세요.': 'Enter a number of 0 or greater.',
    '{count} 이상의 숫자를 입력해 주세요.': 'Enter a number of {count} or greater.',
    '{count} 이하의 숫자를 입력해 주세요.': 'Enter a number of {count} or less.',
    '반복 일정 수정': 'Edit Repeating Event',
    '반복 일정 이동': 'Move Repeating Event',
    '어떤 일정을 이동할까요?': 'Which events should be moved?',
    '반복 일정 삭제': 'Delete Repeating Event',
    '일정 삭제': 'Delete Event',
    '"{title}" 일정을 삭제할까요?': 'Delete “{title}”?',
    '어떤 일정을 수정할까요?': 'Which events should be edited?',
    '어떤 일정을 삭제할까요?': 'Which events should be deleted?',
    '이 일정만': 'Only This Event',
    '이 일정과 이후 일정': 'This and Future Events',
    '전체 반복': 'All Events',
    '전체 삭제': 'Delete All',
    '일정을 옮기는 중': 'Importing events',
    '{count}개 캘린더 가져오기': 'Import {count} calendars',
    '가져올 수 있는 {provider}가 없어요.': 'No calendars are available from {provider}.',
    '가져오기를 마쳤어요. {imported}개를 추가했고, {skipped}개는 이미 있어 건너뛰었어요. {failed}개는 가져오지 못했어요.':
        'Import finished. Added {imported}, skipped {skipped} duplicates, and {failed} could not be imported.',
    '읽지 못한 캘린더: {names}. 다시 가져오면 빠진 일정만 추가해요.':
        'Calendars that could not be read: {names}. Import again to add only what is missing.',
    '일정 {count}개는 반복을 가져오지 못해 한 번만 추가했어요.':
        '{count} events were added only once because their repeats couldn\'t be imported.',
    '캘린더 가져오기가 취소됐어요.': 'Calendar import was canceled.',
    '캘린더 권한 요청이 진행 중이에요.':
        'A calendar permission request is already in progress.',
    '캘린더 가져오기를 시작하지 못했어요.': 'Couldn’t start importing calendars.',
    '캘린더 권한이나 연결 상태를 확인해 주세요.':
        'Check calendar permission or connection status.',
    '가져올 캘린더를 선택해 주세요.': 'Select a calendar to import.',
    '설정에서 Daily의 캘린더 전체 접근을 허용해 주세요.':
        'Allow Daily full calendar access in Settings.',
    'Google 계정으로 로그인해 주세요.': 'Please sign in to your Google account.',
    'Google 캘린더가 응답하지 않아요. 인터넷 연결을 확인하고 다시 시도해 주세요.':
        'Google Calendar isn\'t responding. Check your internet connection and try again.',
    'Google 캘린더에서 받은 정보를 읽지 못했어요. 다시 시도해 주세요.':
        'Couldn\'t read the info from Google Calendar. Please try again.',
    '{title} 불러오기': 'Load {title}',
    '잠겨 있어요.': 'Daily is locked.',
    'PIN 입력': 'Enter PIN',
    'PIN으로 잠금 풀기': 'Unlock with PIN',
    '기기의 Face ID, Touch ID, 암호로 확인해요.':
        'Confirm with Face ID, Touch ID, or your device passcode.',
    '기기 잠금으로 풀기': 'Unlock with device lock',
    'PIN이 더 길면 이어서 입력하고, 틀렸으면 지우고 다시 입력해 주세요.':
        'If your PIN is longer, keep typing. If it’s wrong, clear it and try again.',
    '보안 저장소를 확인하지 못했어요. 다시 입력해 주세요.':
        'Couldn\'t check secure storage. Please enter it again.',
    'PIN 설정을 저장하지 못했어요. 다시 입력해 주세요.':
        'Couldn\'t save your PIN. Please enter it again.',
    'PIN이 일치하지 않아요.': 'The PINs don\'t match.',
    'Daily 잠금을 풀려면 본인 확인이 필요해요.': 'Please confirm it\'s you to unlock Daily.',
    '기기 잠금 확인을 완료하지 못했어요.': 'Couldn\'t confirm with your device lock.',
    'PIN 재설정': 'Reset PIN',
    '4자리 이상의 새 PIN을 입력해 주세요.': 'Please enter a new PIN of at least 4 digits.',
    'PIN을 한 번 더 입력해 주세요.': 'Please enter your PIN once more.',
    '저장된 PIN을 읽지 못했어요. 본인 확인 후 새 PIN을 설정해 주세요.':
        'Couldn\'t read your saved PIN. Confirm it\'s you, then set a new PIN.',
    '기기 잠금으로 확인': 'Verify with device lock',
    'Google 계정으로 확인': 'Verify with Google account',
    'Apple 계정으로 확인': 'Verify with Apple account',
    'Daily PIN을 다시 설정하려면 본인 확인이 필요해요.':
        'Please confirm it\'s you to reset your Daily PIN.',
    '연결된 계정으로 확인하지 못했어요.': 'Couldn\'t confirm with the linked account.',
    'Touch ID 또는 Apple Watch로 Daily PIN 잠금을 풀어요.':
        'Use Touch ID or Apple Watch to unlock Daily.',
    '생체인식으로 Daily PIN 잠금을 풀어요.': 'Use biometrics to unlock Daily.',
    '생체인식을 완료하지 못했어요. PIN을 입력해 주세요.':
        'Biometrics didn\'t work. Please enter your PIN.',
    '일정이 없어요.': 'No events.',
    '시작 시각 · 중지 또는 10분 후 다시 알림': 'Start time · Stop or snooze for 10 minutes',
    '{time} · 중지 또는 10분 후 다시 알림': '{time} · Stop or snooze for 10 minutes',
    'Apple 로그인 창을 여는 중이에요.': 'Opening Apple sign-in.',
    'Apple 로그인을 취소했어요.': 'Apple sign-in was canceled.',
    'Apple 로그인을 마쳤어요.': 'Apple sign-in completed.',
    'Apple 로그인을 마쳤어요. 연결된 Google Drive 동기화를 복원했어요.':
        'Apple sign-in completed. The linked Google Drive sync was restored.',
    'Apple 연동을 해지했어요.': 'Apple was disconnected.',
    'Google 로그인 창을 여는 중이에요.': 'Opening Google sign-in.',
    'Google Drive 연결을 취소했어요. 다시 연결할 수 있어요.':
        'Google Drive connection was canceled. You can connect again.',
    '앱을 벗어난 동안 화면만 가리고, 돌아오면 자동으로 해제해요.':
        'Hide content while away and unlock automatically when you return.',
    'Daily 전용 PIN으로 잠그고, 생체인식을 함께 쓸 수도 있어요.':
        'Lock with a Daily PIN and optionally use biometrics.',
    'Touch ID, Apple Watch 또는 암호로 확인해요.':
        'Confirm with Touch ID, Apple Watch, or your password.',
    '생체인식 또는 기기 잠금으로 확인해요.': 'Confirm with biometrics or the device lock.',
    '기기의 Face ID, Touch ID 또는 기기 비밀번호로 확인해요.':
        'Confirm with Face ID, Touch ID, or the device passcode.',
    '시스템 알림 설정을 열지 못했어요. 기기 설정에서 Daily 알림을 허용해 주세요.':
        'Could not open notification settings. Allow Daily notifications in system settings.',
    'Android에서는 시스템 설정 > 앱 > Daily > 알림에서 허용을 켜 주세요.':
        'On Android, turn on notifications in Settings > Apps > Daily > Notifications.',
    '종일 일정은 설정의 종일 알림 시간에 맞춰 알려 드려요.':
        'All-day events use the all-day reminder time from Settings.',
    '켜면 알림 권한을 묻고, 시작할 때 소리로 알려요.':
        'Asks for notification permission and alerts you with sound at the start.',
    '켜면 알람 권한을 묻고, 시작할 때 알림 대신 알람이 울려요.':
        'Asks for alarm permission. An alarm will ring at the start instead of a notification.',
    '선택한 시각에 소리로 알려요. 나중에 다시 울리게 할 수도 있어요.':
        'Alerts you with sound at the selected time. You can also snooze it.',
    '시작할 때 소리로 알려요. 나중에 다시 울리게 할 수도 있어요.':
        'Alerts you with sound at the start. You can also snooze it.',
    '선택한 시각에 시스템 알람이 울려요.': 'A system alarm sounds at the selected time.',
    '시작할 때 알림 대신 알람이 울려요.':
        'An alarm rings at the start instead of a notification.',
    'Google Drive에 연결했어요.': 'Google Drive connected.',
    'Google Drive와 동기화 중 · 저장된 일정을 쓸 수 있어요.':
        'Syncing with Google Drive · Saved events are available.',
    'Google Drive의 복원 정보를 확인하지 못했어요. 연결을 확인하고 다시 시도해 주세요.':
        'Couldn\'t check the restore info on Google Drive. Check your connection and try again.',
    '데이터를 업데이트하지 못했어요. 기존 데이터는 그대로예요.':
        'Couldn\'t update your data. Your existing data is unchanged.',
    '중단된 데이터 업데이트를 확인해야 해요. 기존 파일은 그대로 두었어요.':
        'An interrupted data update needs a check. Your existing files are kept.',
    '업데이트를 완료하지 못했어요.': 'Couldn\'t finish the update.',
    '일정 변경은 저장했어요. 알림이나 다른 기기 반영을 일부 마치지 못했어요.':
        'Your event change is saved. Some follow-up steps, like alerts and syncing, didn\'t finish.',
    'Apple 로그인은 iPhone, iPad, macOS에서 쓸 수 있어요.':
        'Apple sign-in works on iPhone, iPad, and macOS.',
    '이 기기에서는 Apple 로그인을 쓸 수 없어요. Apple ID 설정과 앱 권한을 확인해 주세요.':
        'Apple sign-in isn\'t available on this device. Please check your Apple ID settings and app permissions.',
    'Apple 로그인 정보에 계정이 없어요. 다시 시도해 주세요.':
        'The Apple sign-in info has no account. Please try again.',
    '이 기기에서는 Apple 로그인을 쓸 수 없어요. OS 버전과 Apple ID 설정을 확인해 주세요.':
        'Apple sign-in isn\'t available on this device. Please check the OS version and your Apple ID settings.',
    'Apple 로그인에 실패했어요. Apple ID 상태와 인터넷 연결을 확인해 주세요.':
        'Apple sign-in didn\'t work. Please check your Apple ID and internet connection.',
    'Apple 로그인 결과가 올바르지 않아요. 다시 시도해 주세요.':
        'The Apple sign-in result wasn\'t valid. Please try again.',
    'Apple 로그인을 마치지 못했어요. 다시 시도해 주세요.':
        'We couldn\'t complete Apple sign-in. Please try again.',
    '지금은 Apple 로그인 창을 열 수 없어요. 앱을 다시 열고 시도해 주세요.':
        'We can\'t open Apple sign-in right now. Please reopen the app and try again.',
    'Apple 로그인 정보를 처리하지 못했어요. 다시 시도해 주세요.':
        'We couldn\'t process the Apple sign-in info. Please try again.',
    'Apple로 로그인하지 못했어요. 잠시 후 다시 시도하거나 Google로 계속해 주세요.':
        'We couldn\'t sign you in with Apple. Try again in a moment, or continue with Google.',
    'Apple 로그인을 완료하지 못했어요. 다시 시도해 주세요.':
        'We couldn\'t finish Apple sign-in. Please try again.',
    '처리하지 못했어요. 잠시 후 다시 시도해 주세요.':
        'We could not finish that. Please try again shortly.',
    '아침 브리핑 알림 예약을 바꾸지 못했어요. 알림 권한을 확인한 뒤 다시 시도해 주세요.':
        'Could not update the morning briefing notification. Check notification permission and try again.',
    '네트워크 연결을 확인한 뒤 다시 시도해 주세요.':
        'Check your network connection and try again.',
    'Google Drive 연결이 끊겼어요. 다시 연결해 주세요.':
        'Google Drive is disconnected. Please connect again.',
    'Google Drive 권한이 부족해요. 다시 연결해서 권한을 허용해 주세요.':
        'Google Drive needs more permission. Connect again and allow access.',
    'Google Drive 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.':
        'There are too many Google Drive requests. Please try again shortly.',
    'Google Drive가 잠시 불안정해요. 잠시 후 다시 시도해 주세요.':
        'Google Drive is temporarily unstable. Try again shortly.',
    'PIN은 4자리 이상이어야 해요.': 'Your PIN needs at least 4 digits.',
    'PIN이 일치하지 않아요. 다시 입력해 주세요.':
        'The PINs don\'t match. Please enter it again.',
    '마지막 동기화: {time}': 'Last synced: {time}',
    '새 일정에 알림을 자동으로 추가하지 않아요.':
        'Do not add reminders automatically to new events.',
    'Apple 캘린더': 'Apple Calendar',
    'Samsung 캘린더': 'Samsung Calendar',
    '지도에서 열기': 'Open in Maps',
    '선택한 지도 서비스의 웹사이트가 기본 브라우저에서 열려요.':
        'The website of the map you choose opens in your default browser.',
    '카카오맵': 'KakaoMap',
    '네이버지도': 'NAVER Map',
    'Apple 지도': 'Apple Maps',
    '내 캘린더': 'My Calendar',
    '제목 없음': 'Untitled',
    'Google 로그인이 이미 진행 중이에요.': 'Google sign-in is already in progress.',
    'Google 로그인 창을 열지 못했어요. 다시 시도해 주세요.':
        'Couldn’t open the Google sign-in window. Please try again.',
    'Google 캘린더': 'Google Calendar',
    '공휴일': 'Holidays',
    '신정': 'New Year\'s Day',
    '삼일절': 'March 1st Movement Day',
    '노동절': 'Labor Day',
    '어린이날': 'Children\'s Day',
    '현충일': 'Memorial Day',
    '제헌절': 'Constitution Day',
    '광복절': 'Liberation Day',
    '개천절': 'National Foundation Day',
    '한글날': 'Hangeul Day',
    '성탄절': 'Christmas Day',
    '설날 연휴': 'Seollal Holiday',
    '설날': 'Seollal',
    '부처님 오신 날': 'Buddha\'s Birthday',
    '추석 연휴': 'Chuseok Holiday',
    '추석': 'Chuseok',
    '대체공휴일': 'Substitute Holiday',
    '반복 없음': 'Does not repeat',
    '매일': 'Daily',
    '매주': 'Weekly',
    '매월': 'Monthly',
    '매년': 'Yearly',
    '반복 종료일': 'Repeat end date',
    '{count}회': '{count} times',
    '{count}일마다': 'Every {count} day(s)',
    '{count}주마다': 'Every {count} week(s)',
    '{count}개월마다': 'Every {count} month(s)',
    '{count}년마다': 'Every {count} year(s)',
    '{count}번마다': 'Every {count} time(s)',
    'Daily 개선 참여': 'Help Improve Daily',
    '연결된 계정, Google Drive 백업, 이 기기의 일정과 설정이 모두 지워져요. 되돌릴 수 없어요.':
        'Your connected accounts, Google Drive backup, and all events and settings on this device will be deleted. This can\'t be undone.',
    'Daily를 어떻게\n시작할까요?': 'How would you like to\nstart Daily?',
    'Google 계정 연결을 해제할까요? Google Drive 백업은 그대로 두거나 함께 삭제할 수 있어요.':
        'Disconnect the Google account? You can keep or delete the Google Drive backup.',
    '학교 LMS에서 가져온 일정, 대학 설정, 시간표 화면, 일정 템플릿은 같은 계정을 다시 연결할 때까지 보이지 않아요. 지워지지는 않아요.':
        'Events from your school LMS, your university settings, the timetable screen and event templates stay hidden until you connect the same account again. They are not deleted.',
    '이 기기에 보관 중인 시간표가 있어요. 전에 연결한 Google 계정을 다시 연결하면 보여요.':
        'A timetable is kept on this device. Connect the Google account you used before to see it again.',
    'Google 연결은 앱 전용 Drive 저장 공간의 백업과 동기화, 버그 제보의 연락처, 오류 보고의 계정 확인에 써요. 일반 Drive 파일은 읽거나 바꾸지 않아요.':
        'Google access is used for backup and sync in the app-only Drive storage, the contact address of bug reports, and the account check of error reports. Daily does not read or modify regular Drive files.',
    'Google 연결은 앱 전용 Drive 저장 공간의 백업과 동기화, Google 캘린더 가져오기, 버그 제보의 연락처, 오류 보고의 계정 확인에 써요. 일반 Drive 파일은 읽거나 바꾸지 않아요.':
        'Google access is used for backup and sync in the app-only Drive storage, importing from Google Calendar, the contact address of bug reports, and the account check of error reports. Daily does not read or modify regular Drive files.',
    'Siri 단축어 추가하기': 'Add Siri Shortcut',
    'Siri나 단축어로 Daily 작업을 하면 날짜별 기록이 여기에 보여요.':
        'Actions you run in Daily with Siri or Shortcuts show up here by date.',
    'Siri와 Daily': 'Siri and Daily',
    '{month} · 일정 {count}개': '{month} · {count} events',
    '가져올 캘린더를 선택하면 일정과 기존 분류 색상을 Daily에 복사해요.':
        'Select calendars to copy their events and existing category colors into Daily.',
    '개인정보 및 잠금': 'Privacy & Lock',
    '기타': 'Other',
    'Google 계정을 연결해야 일정이 백업되고 다른 기기에서도 똑같이 보여요. 계정 없이 이 기기에서만 시작할 수도 있어요.':
        'Connect a Google account to back up your events and see them on your other devices, or start without an account on this device only.',
    'Google Drive에 연결돼 있지 않아 지금 일정은 백업되지 않아요. 로그아웃하면 이 기기의 일정과 설정이 지워지고, 백업하지 않은 내용은 되돌릴 수 없어요.':
        'Google Drive is not connected, so your current events are not backed up. Signing out deletes the events and settings on this device, and anything not backed up cannot be recovered.',
    "일정을 남기려면 먼저 Google 계정을 연결해 백업하거나, 로그아웃 대신 'Apple 연동 해지'를 눌러 주세요.":
        "To keep your events, connect a Google account and back up first, or choose 'Disconnect Apple' instead of signing out.",
    '권한 설정을 마치지 못했어요. 나중에 설정에서 다시 시도할 수 있어요.':
        'Could not complete permission setup. You can try again later in Settings.',
    '권한은 나중에 설정에서 다시 요청하거나 바꿀 수 있어요.':
        'You can request or change permissions later in Settings.',
    '기록부터 완료까지': 'From capture to completion',
    '나중에': 'Later',
    'Daily를 더 좋게 만드는 데\n참여할까요?': 'Would you like to help\nmake Daily better?',
    '동의하면 사용 흐름과 성능 문제를 익명으로 살펴봐요. 더 빠르고 안정적인 Daily를 만드는 데 써요.':
        'With your consent, we look at usage flow and performance problems anonymously. This helps make Daily faster and more reliable.',
    '마지막 단계': 'Final step',
    '말 한마디로\n일정을 관리하세요.': 'Manage your schedule\nwith your voice.',
    '버전 정보, GitHub, 버그 제보를 확인해요.':
        'View version information, GitHub, and bug reporting.',
    '분류 설정': 'Category Settings',
    '사용 흐름': 'Usage flow',
    '색상, 표시 여부, 일정 정렬 순서를 관리해요.':
        'Manage colors, visibility, and event sorting order.',
    '선택을 저장하지 못했어요. 다시 시도해 주세요.':
        'Could not save your choice. Please try again.',
    '성능 개선': 'Performance improvement',
    '시그널 단축어를 추가하면 Siri에게 일정을 묻거나 추가하고 수정할 수 있어요.':
        'Add the Signal shortcut to ask Siri about events or to add and edit them.',
    '시작 전 알림과 브리핑': 'Reminders and briefing before you start',
    '아직 Google Drive에 백업되지 않은 변경이 있을 수 있어요. 그래도 이 기기의 데이터를 삭제하고 로그아웃할까요?':
        'Some changes may not be backed up to Google Drive yet. Delete data on this device and sign out anyway?',
    '알림 및 알람 허용': 'Allow Notifications and Alarms',
    '알림과 알람을\n준비할까요?': 'Set up notifications\nand alarms?',
    '앱 정보 및 지원': 'App Info & Support',
    '언어, 테마, 글자 크기와 달력 표시 방식을 정해요.':
        'Set language, theme, text size, and calendar display options.',
    '연락처 보호': 'Contact privacy',
    '예: “시리야 시그널, 내일 오전 9시에 헬스장 일정 추가해줘.”':
        'For example: “Hey Siri, Signal, add a gym event tomorrow at 9 AM.”',
    '오늘을 더\n가볍게 정리하세요.': 'Make today\neasier to manage.',
    '오류 종류와 걸리는 시간': 'Error types and time taken',
    '월간, 주간, 일간 보기': 'Month, week, and day views',
    '이 기기의 모든 일정과 설정을 삭제하고 시작 화면으로 돌아가요.':
        'Delete all events and settings on this device, then return to the start screen.',
    '이 기기의 일정, 설정, 로그인 정보를 삭제하고 시작 화면으로 돌아가요. Google Drive 백업은 삭제하지 않아요.':
        'Delete events, settings, and sign-in information on this device, then return to the start screen. The Google Drive backup will remain.',
    '익명 분석 데이터와 앱 잠금을 관리해요.': 'Manage anonymous analytics data and app lock.',
    '익명 분석 허용': 'Allow Anonymous Analytics',
    '이 분석에는 일정 내용, 검색어, 계정 정보, 위치, 광고 식별자를 넣지 않아요. 언제든 설정에서 바꿀 수 있어요.':
        'These analytics do not include event content, search terms, account information, location, or advertising identifiers. You can change this anytime in Settings.',
    '일정 알림': 'Event reminders',
    '일정 알림과 아침 브리핑을 받으려면 알림 권한이 필요해요. 지원되는 기기에서는 일정별 알람도 쓸 수 있어요.':
        'Notification permission is required for event reminders and morning briefings. Event alarms are also available on supported devices.',
    '일정과 할 일': 'Events and to-dos',
    '일정과 할 일을 한곳에서 보고, 필요한 순간에만 알림을 받으세요.':
        'See events and to-dos in one place and get notified only when needed.',
    '일정을 불러오지 못했어요. 다시 시도해 주세요.': 'Could not load events. Please try again.',
    '지원 기기에서 선택 사용': 'Optional on supported devices',
    '표시 옵션': 'Display Options',
    '필요한 순간 놓치지 않기': 'Never miss what matters',
    '한눈에 보는 일정': 'Your schedule at a glance',
    '화면과 달력': 'Display & Calendar',
    '보기': 'View',
    '화면과 기능 사용': 'Screens and feature usage',
    '저장된 정보로 다시 로그인': 'Sign in again with saved login',
    '비밀번호 표시': 'Show password',
    '비밀번호 숨기기': 'Hide password',
    '제보 내용이 너무 길어요. 내용을 줄여 다시 시도해 주세요.':
        'The report is too long. Please shorten it and try again.',
    '학교가 공개한 주관 학과 정보가 없어요.':
        'The university has not shared hosting department info.',
    '기존 분류가 없어요. 분류를 다시 선택해 주세요.':
        'The previous category no longer exists. Please choose a category again.',
    '대학교를 선택하세요.': 'Select a university.',
    '로그인 정보 저장·변경': 'Save or change login',
    '마감': 'Due',
    '비밀번호': 'Password',
    '선택한 학사 정보': 'Selected academic info',
    '인제대학교': 'Inje University',
    '홍익대학교': 'Hongik University',
    '우송대학교': 'Woosong University',
    '선문대학교': 'Sun Moon University',
    '대전대학교': 'Daejeon University',
    '인천가톨릭대학교': 'Incheon Catholic University',
    '이화여자대학교': 'Ewha Womans University',
    '을지대학교': 'Eulji University',
    '한세대학교': 'Hansei University',
    '협성대학교': 'Hyupsung University',
    '성결대학교': 'Sungkyul University',
    '상지대학교': 'Sangji University',
    '남부대학교': 'Nambu University',
    '강남대학교': 'Kangnam University',
    '배재대학교': 'Pai Chai University',
    '서울대학교': 'Seoul National University',
    '아주대학교': 'Ajou University',
    '중앙대학교': 'Chung-Ang University',
    '세종대학교': 'Sejong University',
    '서경대학교': 'Seokyeong University',
    '다빈치캠퍼스': 'Davinci Campus',
    'Daily 완료 표시': 'Mark done in Daily',
    '초기화': 'Reset',
    '추가': 'Add',
    '대학 1개': '1 university',
    '대학 {count}개': '{count} universities',
    '단과대 정보가 없어 학과 이름으로 묶었어요':
        'No college information, grouped by department name',
    '달력, 일정, 위젯, 아침 브리핑에 시각을 표시하는 방식을 정해요.':
        'Sets how times look in the calendar, events, widgets, and morning briefing.',
    '이 기기 자동 로그인': 'Auto login on this device',
    '이 기기 자동 로그인 설정': 'Auto login settings for this device',
    '이 기기에 저장하고 자동 로그인하는 데 동의합니다.':
        'I agree to save my login on this device and sign in automatically.',
    '이 기기의 저장된 로그인 정보 삭제': 'Delete saved login on this device',
    '이전 위젯 작업의 반복 일정을 찾지 못했어요. 새로 고친 위젯에서 다시 선택해 주세요.':
        'Couldn\'t find the repeat for that earlier widget action. Please choose again in the refreshed widget.',
    '일정이 바뀌었어요. 다시 확인해 주세요.': 'The event was changed. Please check it again.',
    '자동 로그인을 잠시 멈췄어요. 비밀번호와 추가 확인 단계를 살펴본 뒤 ‘저장된 정보로 다시 로그인’을 누르거나 로그인 정보를 다시 저장해 주세요.':
        'Auto login is paused. Check your password or extra verification, then tap “Sign in again with saved login” or save your login again.',
    '저장하고 연결': 'Save and connect',
    '전체': 'All',
    '전체 학과': 'All departments',
    '전체 지역': 'All regions',
    '제목·마감·제출 상태는 학교에서 새로 가져와요. Daily의 메모·분류·알림·완료 표시는 따로 보관돼요.':
        'Title, deadline and submission status are updated from school. Daily keeps your notes, category, reminders and completion mark separately.',
    '지역 선택': 'Select region',
    '학과 선택': 'Department',
    '학과·전공 선택': 'Select department or major',
    '기타·공통': 'Other / common',
    '단과대·학과 선택': 'Select college or department',
    'Linux에서는 학교 LMS에 로그인할 수 없어요. 다른 기기에서 연결하면 일정이 동기화돼요.':
        'School LMS sign-in is not available on Linux. Connect on another device and the events will sync here.',
    '이 대학의 LMS 연결은 아직 지원하지 않아요.':
        'LMS connection for this university is not supported yet.',
    'Daily 계정 탈퇴가 끝났어요.': 'Your Daily account has been deleted.',
    'Google Drive 계정 정보를 확인하지 못했어요.':
        'Couldn\'t check your Google Drive account.',
    'Google Drive 계정 정보를 확인하지 못했어요. 다시 연결해 주세요.':
        'Couldn\'t check your Google Drive account. Please connect again.',
    'Google Drive 계정이 바뀌었어요.': 'Your Google Drive account has changed.',
    'Google Drive 권한 승인이 끝나지 않았어요. 다시 연결해 주세요.':
        'Google Drive access wasn\'t finished. Please connect again.',
    'Google Drive 권한 승인이 끝나지 않았어요. 승인 창을 닫았다면 다시 연결해 주세요.':
        'Google Drive access wasn\'t finished. If you closed the approval window, please connect again.',
    'Google Drive 권한을 확인하지 못했어요. 다시 연결해 주세요.':
        'Couldn\'t check Google Drive access. Please connect again.',
    'Google Drive 저장 공간이 부족해요. 공간을 비운 뒤 다시 동기화해 주세요.':
        'Your Google Drive is out of storage. Free up some space, then sync again.',
    'Google Drive 동기화를 마치지 못했어요. 잠시 후 다시 시도해 주세요.':
        'Couldn\'t finish syncing with Google Drive. Please try again in a moment.',
    'Google Drive 백업이 바뀌었어요. 다시 동기화해 주세요.':
        'Your Google Drive backup has changed. Please sync again.',
    'Google Drive 변경 확인 정보를 가져오지 못했어요.':
        'Couldn\'t get Google Drive change info.',
    'Google Drive 변경 확인 정보를 갱신하지 못했어요.':
        'Couldn\'t update Google Drive change info.',
    'Google Drive 설정 백업이 손상되었어요.':
        'Your Google Drive settings backup is damaged.',
    'Google Drive 연결 결과를 확인하지 못했어요. 다시 시도해 주세요.':
        'Couldn\'t check the Google Drive connection result. Please try again.',
    'Google Drive 연결 결과를 확인하지 못했어요. 이 창을 닫고 다시 시도해 주세요.':
        'Couldn\'t check the Google Drive connection result. Please close this window and try again.',
    'Google Drive 연결 설정이 아직 준비되지 않았어요.': 'Google Drive setup isn\'t ready yet.',
    'Google Drive 연결 설정이 아직 준비되지 않았어요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        'Google Drive setup isn\'t ready yet. Update the app and try again.',
    'Google Drive 연결 정보가 저장되어 있지 않아요. 다시 연결해 주세요.':
        'Your Google Drive connection isn\'t saved. Please connect again.',
    'Google Drive 연결 정보를 확인하지 못했어요. 다시 연결해 주세요.':
        'Couldn\'t check your Google Drive connection. Please connect again.',
    'Google Drive 연결 화면을 열지 못했어요. 앱을 다시 열고 연결 버튼을 눌러 주세요.':
        'Couldn\'t open the Google Drive connection screen. Reopen the app and tap Connect.',
    'Google Drive에 연결하지 못했어요. 다시 시도해 주세요.':
        'Couldn\'t connect to Google Drive. Please try again.',
    'Google Drive 연결을 마치지 못했어요. 다시 연결해 주세요.':
        'Couldn\'t finish connecting Google Drive. Please connect again.',
    'Google Drive 연결을 취소했어요.': 'You canceled the Google Drive connection.',
    'Google Drive 연결을 취소했어요. 이 창을 닫고 Daily로 돌아가 주세요.':
        'You canceled the Google Drive connection. Close this window and go back to Daily.',
    'Google Drive 연결이 끝나지 않았어요. 연결 창을 닫았다면 연결 버튼을 다시 눌러 주세요.':
        'Google Drive connection wasn\'t finished. If you closed the window, tap Connect again.',
    'Google Drive 연결이 너무 오래 걸렸어요.': 'Connecting to Google Drive took too long.',
    'Google Drive 연결이 너무 오래 걸렸어요. 네트워크를 확인한 뒤 다시 시도해 주세요.':
        'Connecting to Google Drive took too long. Check your network and try again.',
    'Google Drive 연결이 너무 오래 걸렸어요. 브라우저 창을 닫고 다시 시도해 주세요.':
        'Connecting to Google Drive took too long. Close the browser window and try again.',
    'Google Drive 일정 백업이 손상되었어요.': 'Your Google Drive event backup is damaged.',
    'Google Drive 파일의 변경 확인 정보를 받지 못했어요. 기존 데이터는 덮어쓰지 않았어요.':
        'Couldn\'t get change info for the Google Drive file. Your existing data wasn\'t overwritten.',
    'Google Drive에 연결됐어요. 이 창을 닫고 Daily로 돌아가 주세요.':
        'Connected to Google Drive. Close this window and go back to Daily.',
    'Google Drive에서 백업 파일을 찾지 못했어요. 다시 동기화해 주세요.':
        'Couldn\'t find the backup file in Google Drive. Please sync again.',
    'Google 계정 상태를 준비하지 못했어요. 앱을 다시 열고 연결 버튼을 눌러 주세요.':
        'Couldn\'t get your Google account ready. Reopen the app and tap Connect.',
    'Google 계정 연결이 취소됐거나 계정이 바뀌었어요.':
        'The Google account connection was canceled, or the account changed.',
    'Google 계정 이메일을 확인하지 못했어요.': 'Couldn\'t check your Google account email.',
    'Google 계정 정보를 볼 권한이 없어요. 다시 연결해 주세요.':
        'You don\'t have permission to see Google account info. Please connect again.',
    'Google 계정 정보를 확인하지 못했어요. 다시 연결해 주세요.':
        'Couldn\'t check your Google account info. Please connect again.',
    'Google 계정 확인이 너무 오래 걸렸어요. 다시 시도해 주세요.':
        'Checking your Google account took too long. Please try again.',
    'Google 계정이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.':
        'Your Google account is unstable right now. Please try again in a moment.',
    'Google 로그아웃 기록을 저장하지 못했어요. 다시 시도해 주세요.':
        'Couldn\'t save your Google sign-out record. Please try again.',
    'Google 로그인 정보를 기기에 안전하게 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.':
        'Couldn\'t safely save your Google sign-in info on this device. Update the app and connect again.',
    'Google 로그인 정보를 안전하게 저장하지 못했어요. 기기 보안 설정을 확인한 뒤 다시 시도해 주세요.':
        'Couldn\'t safely save your Google sign-in info. Check your device security settings and try again.',
    'Google 로그인 창이 아직 열려 있어요. 창을 닫고 다시 시도해 주세요.':
        'The Google sign-in window is still open. Close it and try again.',
    'Google 연동과 Drive 백업을 삭제했어요.': 'Google link and Drive backup deleted.',
    'Google 연동을 해지했어요. Drive 백업은 그대로 있어요.':
        'Google link removed. Your Drive backup is still there.',
    'Google 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.':
        'Too many Google requests. Please try again in a moment.',
    'LMS 일정의 계정 정보를 확인하지 못했어요.':
        'Couldn\'t check the account info for LMS events.',
    'iOS Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        'iOS Google Drive setup doesn\'t match. Update the app and try again.',
    'iOS에서 Google Drive 연결 설정이 아직 준비되지 않았어요. 지금은 이 기기에만 저장해서 쓸 수 있어요.':
        'Google Drive setup isn\'t ready yet on iOS. For now, your data is saved on this device only.',
    'iOS에서 Google 로그인 정보를 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.':
        'Couldn\'t save your Google sign-in info on iOS. Update the app and connect again.',
    'macOS에서 Google Drive 연결 설정이 아직 준비되지 않았어요. 지금은 이 기기에만 저장해서 쓸 수 있어요.':
        'Google Drive setup isn\'t ready yet on macOS. For now, your data is saved on this device only.',
    'macOS에서 Google 로그인 정보를 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.':
        'Couldn\'t save your Google sign-in info on macOS. Update the app and connect again.',
    '기기에 저장된 Google 계정의 Drive 권한을 확인하지 못했어요. 계정 상태를 확인한 뒤 다시 연결해 주세요.':
        'Couldn\'t check Drive access for the Google account on this device. Check the account and connect again.',
    '기기의 Google 설정 문제로 연결하지 못했어요. Google Play 서비스와 계정 상태를 확인해 주세요.':
        'Couldn\'t connect because of a Google setting on this device. Check Google Play services and your account.',
    '네트워크 연결이 느려서 마치지 못했어요. 연결을 확인한 뒤 다시 시도해 주세요.':
        'The network is slow, so it couldn\'t finish. Check your connection and try again.',
    '다른 기기에 더 새로운 변경이 있어 일부 백업을 미뤘어요. 복원한 뒤 다시 백업해 주세요.':
        'Another device has newer changes, so some backups were put off. Restore, then back up again.',
    '동기화를 마치지 못했어요. 잠시 후 다시 시도해 주세요.':
        'Couldn\'t finish syncing. Please try again in a moment.',
    '동기화를 취소했어요.': 'Sync was canceled.',
    '동시에 변경된 설정이 있어요. 다시 동기화해 주세요.':
        'Some settings changed at the same time. Please sync again.',
    '동시에 변경된 일정 템플릿이 있어요. 다시 동기화해 주세요.':
        'Some event templates changed at the same time. Please sync again.',
    '동시에 변경된 일정이 있어요. 다시 동기화해 주세요.':
        'Some events changed at the same time. Please sync again.',
    '동시에 변경된 잊모기가 있어요. 다시 동기화해 주세요.':
        'Some Imogi items changed at the same time. Please sync again.',
    '동시에 변경된 파일이 있어요. 다시 동기화해 주세요.':
        'Some files changed at the same time. Please sync again.',
    '로그인한 Google 계정과 Drive 권한을 허용한 계정이 달라요. 같은 계정으로 다시 연결해 주세요.':
        'The Google account you signed in with differs from the one that allowed Drive access. Connect again with the same account.',
    '이 기기 데이터를 모두 지웠어요.': 'All data on this device has been erased.',
    '아직 동기화되지 않은 변경이 남아 있어요. 다시 시도해 주세요.':
        'Some changes aren\'t synced yet. Please try again.',
    '아직 동기화되지 않은 일정 템플릿 변경이 남아 있어요. 다시 시도해 주세요.':
        'Some event template changes aren\'t synced yet. Please try again.',
    '아직 동기화되지 않은 잊모기 변경이 남아 있어요. 다시 시도해 주세요.':
        'Some Imogi changes aren\'t synced yet. Please try again.',
    '아직 합쳐지지 않은 설정 변경이 남아 있어요. 복원한 뒤 다시 백업해 주세요.':
        'Some settings changes aren\'t merged yet. Restore, then back up again.',
    '어제 일정 보기': 'View yesterday\'s events',
    '이 기기에서는 Google Drive 연결을 지원하지 않아요.':
        'Google Drive connection isn\'t supported on this device.',
    '이 기기의 저장 방식이 삭제 기록을 지원하지 않아요. 앱을 업데이트해 주세요.':
        'The way this device stores data doesn\'t support deletion records. Please update the app.',
    'PIN 대신 Touch ID 또는 Apple Watch로 잠금을 해제할 수 있어요.':
        'You can unlock with Touch ID or Apple Watch instead of the PIN.',
    'PIN 대신 생체인식으로 잠금을 해제할 수 있어요.':
        'You can unlock with biometrics instead of the PIN.',
    'PIN 대신 생체인식 또는 기기 잠금으로 잠금을 해제할 수 있어요.':
        'You can unlock with biometrics or the device lock instead of the PIN.',
    'PIN 대신 Face ID 또는 Touch ID로 잠금을 해제할 수 있어요.':
        'You can unlock with Face ID or Touch ID instead of the PIN.',
    '이 기기에서 쓸 수 있는 생체인식이 없어요.': 'No biometrics are available on this device.',
    'Apple 계정 연결을 끊을까요? 이 기기의 일정은 그대로예요.':
        'Disconnect your Apple account? The events on this device will stay as they are.',
    'iCloud 저장 기능이 추가되면 사용할 수 있어요.': 'Available once iCloud storage is added.',
    'D-day 표시가 켜진 일정에 적용해요.': 'Applies to events with D-day display turned on.',
    'PIN을 4자리 이상 입력해 주세요.': 'Enter a PIN with at least 4 digits.',
  },
  'ja': {
    '다른 앱으로 나가면 화면을 가려요.': 'ほかのアプリに切り替えると画面を隠します。',
    '앱을 열 때 {method}으로 확인해요.': 'アプリを開くときに{method}で確認します。',
    '기기 잠금으로 Daily 앱 잠금을 켜요.': '端末のロックでDailyのアプリロックをオンにします。',
    'Touch ID 또는 Apple Watch를 Daily PIN 잠금에 사용해요.':
        'Touch IDまたはApple WatchをDailyのPINロックに使用します。',
    'Daily PIN 잠금에 생체인식 잠금 해제를 사용해요.': 'DailyのPINロックに生体認証での解除を使用します。',
    'Daily 앱 잠금을 해제하려면 본인 확인이 필요해요.': 'Dailyのアプリロックを解除するには本人確認が必要です。',
    '확인 중': '確認中',
    '캘린더에 표시': 'カレンダーに表示',
    '수정 불가': '編集できません',
    '일정 검색': '予定を検索',
    '동기화 실패': '同期に失敗しました',
    '다른 기기 변경 복원 완료': 'ほかの端末の変更を復元しました',
    '다른 기기 변경 복원': 'ほかの端末の変更を復元',
    '읽을 수 없는 {names} 데이터는 건너뛰었어요': '読み取れない{names}のデータはスキップしました',
    'Google Drive에서 읽을 수 없는 {names} 데이터는 건너뛰었어요':
        'Google Driveで読み取れない{names}のデータはスキップしました',
    '읽을 수 없는 일정 파일 {count}개는 건너뛰었어요': '読み取れない予定ファイル{count}件をスキップしました',
    'Google Drive 연결이 필요합니다.': 'Google Driveへの接続が必要です。',
    'Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        'Google Driveの接続設定が正しくありません。アプリを更新してからもう一度お試しください。',
    '{platform} Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        '{platform}のGoogle Drive接続設定が正しくありません。アプリを更新してからもう一度お試しください。',
    'Google Drive 연결이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.':
        'Google Driveへの接続が一時的に不安定です。しばらくしてからもう一度お試しください。',
    '데스크톱': 'デスクトップ',
    '서울': 'ソウル',
    '인천': '仁川',
    '경기북부': '京畿北部',
    '경기남부': '京畿南部',
    '강원': '江原',
    '충북': '忠北',
    '천안아산': '天安・牙山',
    '충남': '忠南',
    '세종': '世宗',
    '대전': '大田',
    '경북': '慶北',
    '대구': '大邱',
    '전북': '全北',
    '광주': '光州',
    '전남': '全南',
    '경남': '慶南',
    '울산': '蔚山',
    '부산': '釜山',
    '제주': '済州',
    '탈퇴가 끝나지 않았어요': '退会が完了していません',
    '연동 해지가 끝나지 않았어요': '連携の解除が完了していません',
    'Drive 백업을 지우다가 멈췄어요. 이어서 탈퇴하면 남은 백업과 이 기기의 일정, 설정이 모두 지워져요.':
        'Driveのバックアップを削除している途中で止まりました。退会を続けると、残りのバックアップとこの端末の予定、設定がすべて削除されます。',
    'Drive 백업을 지우다가 멈췄어요. 이어서 해지하면 남은 백업과 Google 연동이 지워지고, 이 기기의 일정은 남아요.':
        'Driveのバックアップを削除している途中で止まりました。解除を続けると、残りのバックアップとGoogle連携が削除されます。この端末の予定は残ります。',
    '계속 사용하면 이 기기에 남은 자료를 Drive에 모두 다시 올려요.':
        'このまま使うと、この端末に残っているデータをすべてDriveに再アップロードします。',
    '마치지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.':
        '完了できませんでした。インターネット接続を確認して、もう一度お試しください。',
    '계속 사용': 'このまま使う',
    '이어서 탈퇴': '退会を続ける',
    'Google 계정에 Daily의 권한이 남아 있을 수 있어요. Google 계정의 연결된 앱 목록에서 Daily를 삭제해 주세요.':
        'GoogleアカウントにDailyの権限が残っている場合があります。Googleアカウントの接続済みアプリの一覧からDailyを削除してください。',
    'Apple 계정의 Daily 연결은 앱에서 해제할 수 없어요. 기기의 설정에서 Apple 계정의 ‘Apple로 로그인’을 열어 Daily를 삭제해 주세요.':
        'Appleアカウントとの連携はアプリから解除できません。端末の設定でAppleアカウントの「Appleでサインイン」を開き、Dailyを削除してください。',
    'Google 계정 열기': 'Googleアカウントを開く',
    '이어서 해지': '解除を続ける',
    '탈퇴나 연동 해지가 끝나지 않아 동기화를 멈췄어요.': '退会または連携の解除が完了していないため、同期を停止しました。',
    '계정 처리 기록을 저장하지 못했어요. 다시 시도해 주세요.': 'アカウント処理の記録を保存できませんでした。もう一度お試しください。',
    'ID': 'ID',
    '학교 서버에 연결하지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.':
        '学校のサーバーに接続できませんでした。インターネット接続を確認して、もう一度お試しください。',
    '학교 로그인 확인이 너무 오래 걸렸어요. 잠시 후 다시 시도해 주세요.':
        '学校のログイン確認に時間がかかりすぎました。しばらくしてからもう一度お試しください。',
    '학교에서 추가 확인을 요구했어요. 학교 로그인 화면에서 직접 로그인해 확인을 마쳐 주세요.':
        '学校から追加の確認を求められました。学校のログイン画面で自分でログインして確認を完了してください。',
    '아이디나 비밀번호가 맞지 않는다고 학교에서 알려 왔어요. 저장된 로그인 정보를 확인해 고쳐 주세요.':
        '学校からIDまたはパスワードが違うと通知されました。保存したログイン情報を確認して修正してください。',
    '학교에서 로그인이 잠시 제한됐다고 알려 왔어요. 학교 안내에 따라 제한을 푼 뒤에 다시 로그인해 주세요.':
        '学校からログインが一時的に制限されていると通知されました。学校の案内に従って解除してから、もう一度ログインしてください。',
    '학교에서 비밀번호를 바꿔 달라고 해요. 학교 사이트에서 바꾼 뒤 저장된 로그인 정보도 고쳐 주세요.':
        '学校からパスワードの変更を求められています。学校のサイトで変更してから、保存したログイン情報も修正してください。',
    '연결해 둔 학교 계정과 다른 계정으로 로그인했어요. 연결해 둔 계정으로 로그인해 주세요.':
        '連携している学校アカウントとは別のアカウントでログインしました。連携しているアカウントでログインしてください。',
    '이 학교의 로그인 방식은 앱에서 자동으로 처리할 수 없어요. 학교 로그인 화면에서 직접 로그인해 주세요.':
        'この学校のログイン方法はアプリでは自動で処理できません。学校のログイン画面で自分でログインしてください。',
    '학교 정보가 맞지 않아요. 학교를 다시 선택해 주세요.': '学校の情報が合いません。学校を選び直してください。',
    '이 컴퓨터에는 로그인 화면을 보여 줄 구성 요소가 없어요. 필요한 구성 요소를 설치한 뒤 다시 열어 주세요.':
        'このパソコンにはログイン画面を表示するための部品がありません。必要な部品をインストールしてからもう一度開いてください。',
    '앱이 열 수 없는 학교 페이지라서 불러오지 않았어요. 같은 일이 계속되면 문의해 주세요.':
        'アプリで開けない学校のページだったため読み込みませんでした。同じことが続く場合はお問い合わせください。',
    '자동 로그인을 잠시 멈췄어요. 비밀번호와 추가 확인 여부를 살펴본 뒤 로그인 정보를 다시 저장해 주세요.':
        '自動ログインを一時停止しました。パスワードと追加確認を確かめてから、ログイン情報をもう一度保存してください。',
    '이전에 학교에서 받아 주지 않은 로그인 정보라서 자동 로그인을 하지 않았어요. 로그인 정보를 고쳐 다시 저장해 주세요.':
        '以前に学校から受け付けられなかったログイン情報のため、自動ログインを行いませんでした。修正してもう一度保存してください。',
    '학교 로그인이 완료됐는지 확인하지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        '学校のログインが完了したか確認できませんでした。学校アカウントでもう一度ログインしてください。',
    '학교 로그인이 풀렸어요. 다시 로그인해 주세요.': '学校のログインが解除されました。もう一度ログインしてください。',
    '로그아웃했거나 계정이 바뀌어서 학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.':
        'ログアウトしたかアカウントが変わったため、学校のログインが解除されました。学校アカウントでもう一度ログインしてください。',
    '다른 로그인이 새로 시작되어 이전 로그인이 닫혔어요. 학교 계정으로 다시 로그인해 주세요.':
        '別のログインが新しく始まったため、以前のログインは終了しました。学校アカウントでもう一度ログインしてください。',
    '학교에 로그인되어 있지 않아요. 학교 계정으로 로그인해 주세요.': '学校にログインしていません。学校アカウントでログインしてください。',
    '로그인은 마쳤지만 학교 로그인 상태를 찾지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        'ログインは完了しましたが、学校のログイン状態が見つかりませんでした。学校アカウントでもう一度ログインしてください。',
    '저장해 둔 로그인이 다른 학교 계정의 것이라 쓰지 않았어요. 연결해 둔 계정으로 다시 로그인해 주세요.':
        '保存していたログインは別の学校アカウントのものだったため使用しませんでした。連携しているアカウントでもう一度ログインしてください。',
    '저장해 둔 학교 로그인을 학교에서 받아 주지 않았어요. 학교 계정으로 다시 로그인해 주세요.':
        '保存していた学校のログインが受け付けられませんでした。学校アカウントでもう一度ログインしてください。',
    '저장된 학교 로그인 기록이 없어요. 학교 계정으로 로그인해 주세요.':
        '保存された学校のログイン記録がありません。学校アカウントでログインしてください。',
    '일정을 가져오는 중에 학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.':
        '予定を取得している途中で学校のログインが解除されました。学校アカウントでもう一度ログインしてください。',
    '학교가 다른 주소로 안내해서 일정을 가져오지 않았어요. 학교 계정으로 다시 로그인해 주세요.':
        '学校が別のアドレスに案内したため、予定を取得しませんでした。学校アカウントでもう一度ログインしてください。',
    '다른 학교 계정으로 로그인되어 있어서 일정을 가져오지 않았어요. 연결해 둔 계정으로 다시 로그인해 주세요.':
        '別の学校アカウントでログインしているため、予定を取得しませんでした。連携しているアカウントでもう一度ログインしてください。',
    '로그인한 계정을 확인하지 못해서 로그인을 저장하지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        'ログインしたアカウントを確認できず、ログインを保存できませんでした。学校アカウントでもう一度ログインしてください。',
    '로그인은 됐지만 로그인 상태를 저장하지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        'ログインはできましたが、ログイン状態を保存できませんでした。学校アカウントでもう一度ログインしてください。',
    '앱 화면이 아직 준비되지 않아 로그인 화면을 열지 못했어요. 앱을 화면에 띄운 뒤 다시 시도해 주세요.':
        'アプリの画面がまだ準備できておらず、ログイン画面を開けませんでした。アプリを画面に表示してからもう一度お試しください。',
    '학교 로그인 화면과 연결하지 못했어요. 로그인 화면을 닫고 다시 열어 주세요.':
        '学校のログイン画面と接続できませんでした。ログイン画面を閉じてからもう一度開いてください。',
    '이 기기에서 학교 로그인 정보를 다루지 못했어요. 앱을 다시 켠 뒤 로그인해 주세요.':
        'この端末で学校のログイン情報を扱えませんでした。アプリを再起動してからログインしてください。',
    '학교 로그인 화면을 확인하지 못했어요. 로그인 화면을 다시 열어 주세요.':
        '学校のログイン画面を確認できませんでした。ログイン画面をもう一度開いてください。',
    '학교 화면이 예상과 달라 로그인 상태를 확인하지 못했어요. 잠시 후 다시 시도해 주세요.':
        '学校の画面が想定と違い、ログイン状態を確認できませんでした。しばらくしてからもう一度お試しください。',
    '학교가 다른 주소로 안내해서 로그인을 확인하지 못했어요. 잠시 후 다시 시도해 주세요.':
        '学校が別のアドレスに案内したため、ログインを確認できませんでした。しばらくしてからもう一度お試しください。',
    '퀴즈에 별도 비밀번호가 필요해서 불러오지 못했어요. 학교 사이트에서 직접 확인해 주세요.':
        'このクイズには別のパスワードが必要なため、読み込めませんでした。学校のサイトで直接確認してください。',
    '다른 학교 로그인이 진행 중이에요. 끝난 뒤에 다시 시도해 주세요.':
        '別の学校ログインが進行中です。終わってからもう一度お試しください。',
    '이 기기에서 저장된 로그인 정보를 읽거나 저장하지 못했어요. 기기 잠금을 풀고 다시 시도해 주세요.':
        'この端末で保存されたログイン情報を読み取れないか、保存できませんでした。端末のロックを解除してもう一度お試しください。',
    '학교 서버의 보안 정보를 확인하지 못했어요. 인터넷 연결과 기기 날짜를 확인해 주세요.':
        '学校サーバーのセキュリティ情報を確認できませんでした。インターネット接続と端末の日付を確認してください。',
    '학교 서버가 요청을 받아 주지 않았어요. 잠시 후 다시 시도해 주세요.':
        '学校のサーバーがリクエストを受け付けませんでした。しばらくしてからもう一度お試しください。',
    '로그인 중 문제가 생겼는데 원인은 알 수 없어요. 잠시 후 다시 시도해 주세요.':
        'ログイン中に問題が発生しましたが、原因は不明です。しばらくしてからもう一度お試しください。',
    '학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.':
        '学校のログインが解除されました。学校アカウントでもう一度ログインしてください。',
    '앱을 시작하지 못했어요': 'アプリを起動できませんでした',
    '저장된 설정을 불러오지 못했어요. 기존 설정과 일정은 그대로예요. 문제가 계속되면 문의해 주세요.':
        '保存された設定を読み込めませんでした。既存の設定と予定はそのままです。問題が続く場合はお問い合わせください。',
    '학교 정보를 동기화했어요. 일부는 확인하지 못했어요.': '大学の情報を同期しました。一部は確認できませんでした。',
    '퀴즈 {count}개의 응시 상태를 확인하지 못했어요. 기존 완료 상태는 그대로 둬요.':
        '小テスト{count}件の受験状況を確認できませんでした。既存の完了状態は保持されます。',
    '학습 정보가 부족한 항목 {count}개는 추가하지 않았어요.': '学習情報が不足している{count}件は追加していません。',
    '강좌 {count}개의 학습 정보를 확인하지 못했어요. 기존 학습 일정은 그대로 둬요.':
        '{count}科目の学習情報を確認できませんでした。既存の学習予定は保持されます。',
    '학습 시간: {learned} / 출석에 필요한 시간: {required}':
        '学習時間：{learned} / 出席に必要な時間：{required}',
    '{minutes}분 {seconds}초': '{minutes}分{seconds}秒',
    '{minutes}분': '{minutes}分',
    'LMS에서 열기': 'LMSで開く',
    '학사 관리': '学事管理',
    '학사 정보, LMS, 학사일정 및 시간표 설정': '学籍情報、LMS、学事日程、時間割の設定',
    '시간표 설정': '時間割設定',
    '학교 LMS 연결': '大学LMS連携',
    'LMS 일정 분류': 'LMS予定のカテゴリ',
    '선택한 분류로 LMS 일정을 자동으로 추가하고 동기화해요. 기존 연결 일정에도 적용돼요.':
        '選択したカテゴリにLMS予定を自動追加・同期します。既存の連携予定にも適用されます。',
    '학교 로그인': '大学のログイン',
    '연결 확인 중': '接続を確認中',
    '로그인 완료': 'ログイン完了',
    '학교에 연결하지 못했어요. 다시 시도해 주세요.': '大学に接続できませんでした。もう一度お試しください。',
    '이 로그인 방법은 앱에서 아직 지원하지 않아요.': 'このログイン方法にはまだ対応していません。',
    '학교 연결을 확인하고 있어요.': '大学への接続を確認しています。',
    '학교에서 최신 과제·퀴즈·학습 일정을 가져오고 있어요.': '大学から最新の課題・小テスト・学習予定を取得しています。',
    '학교 정보를 동기화했어요.': '大学の情報を同期しました。',
    '학교에 연결하지 못했어요. 마지막으로 확인한 정보를 보여 드려요.': '大学に接続できませんでした。前回確認した情報を表示しています。',
    '이 학교의 LMS 연결은 아직 지원하지 않아요.': 'この大学のLMS連携にはまだ対応していません。',
    '퀴즈 상태를 읽을 때 학교에 열람 기록이 남을 수 있어요.': 'クイズの状態を読み取ると、大学側に閲覧記録が残ることがあります。',
    '학교 계정으로 로그인해 연결하세요.': '大学のアカウントでログインして連携してください。',
    '학교 공식 로그인 화면에서 로그인하면 과제·퀴즈 마감을 자동으로 가져와요. 출석 조건을 확인한 학습 일정도 함께 가져와요.':
        '大学の公式ログイン画面でログインすると、課題・小テストの締切を自動で取得します。出席条件を確認できた学習予定も一緒に取得します。',
    '앱을 켜거나 돌아올 때, 그리고 쓰는 동안 5분마다 확인해요. 학교 로그인이 끝나면 다시 로그인해야 해요.':
        'アプリの起動・復帰時と、使用中は5分ごとに確認します。大学のログインが切れた場合は、再ログインが必要です。',
    '최근 확인: {time}': '最終確認：{time}',
    '마감일이 없는 항목 {count}개는 달력에 표시하지 않아요.': '締切のない{count}件はカレンダーに表示されません。',
    '학교 계정으로 로그인': '大学のアカウントでログイン',
    '학교 연결 해제': '大学との連携を解除',
    '로그인 정보를 확인하고 있어요.': 'ログイン情報を確認しています。',
    '저장된 로그인 정보를 확인하지 못했어요.': '保存されたログイン情報を確認できませんでした。',
    '저장된 로그인 정보가 없어요.': 'ログイン情報は保存されていません。',
    '연결하면 학교 LMS에서 수업명과 과제·퀴즈·학습 콘텐츠의 제목, 마감, 제출·학습 진행 상태를 읽어 일정으로 만들어요. Google Drive 동기화를 쓰면 가져온 일정과 학교 계정 번호, 연결 여부가 Google 계정의 앱 전용 저장 영역에 함께 저장돼요. 학교 비밀번호와 로그인 기록은 Drive로 보내지 않아요.':
        '接続すると、学校LMSから授業名と課題・小テスト・学習コンテンツのタイトル、締切、提出・学習進捗を読み取り、予定として作成します。Google Drive同期を使う場合、取り込んだ予定、学校のアカウント番号、接続状態がGoogleアカウントのアプリ専用領域に保存されます。学校のパスワードとログイン記録はDriveに送信されません。',
    '연결을 해제하면 이 기기에 저장된 로그인 정보와 학교 로그인 기록이 삭제되고, 새 항목을 가져오지 않아요. 이미 가져온 일정은 삭제되지 않아요. 학교 계정 번호는 다시 연결할 때까지 설정에 남아요. Drive에 저장된 데이터는 Google 계정의 앱 데이터 관리에서 삭제할 수 있어요.':
        '接続を解除すると、この端末に保存されたログイン情報と学校のログイン記録が削除され、新しい項目の取り込みが停止します。すでに取り込んだ予定は削除されません。学校のアカウント番号は、再接続するまで設定に残ります。Driveに保存されたデータは、Googleアカウントのアプリデータ管理から削除できます。',
    '제목·마감·제출 상태는 학교 기준으로 바뀌어요. 직접 완료한 일정은 학교에서 미완료여도 완료로 남아요. 메모·분류·알림은 따로 유지돼요.':
        'タイトル・締切・提出状態は学校から更新されます。手動で完了にした予定は、学校側で未完了でも未完了に戻りません。メモ・カテゴリ・通知は別途保持されます。',
    '과제': '課題',
    '일정': '予定',
    '아이디·비밀번호는 이 기기의 보안 저장소에만 저장돼요. 다른 기기로 동기화되지 않아요. 자동 로그인은 이 기기에만 적용돼요. LMS에서 가져온 일정과 학교 계정 번호, 연결 여부는 Google 계정으로 동기화돼요. 자동 로그인하면 다른 기기나 브라우저에서는 LMS가 로그아웃될 수 있어요.':
        'IDとパスワードはこの端末の安全な保存領域にのみ保存され、他の端末には同期されません。自動ログインはこの端末にのみ適用されます。LMSから取り込んだ予定、学校のアカウント番号、接続状態はGoogleアカウントで同期されます。自動ログインすると、他の端末やブラウザではLMSからログアウトされる場合があります。',
    '퀴즈': '小テスト',
    '강의': '講義',
    '학교 제출 상태: {status}': '大学での提出状況：{status}',
    '학습 진도: {percent}%': '学習進捗：{percent}%',
    '전공': '専攻',
    '부전공선택': '副専攻選択',
    '자격과목': '資格',
    '단국대학교': '檀国大学校',
    '전남대학교': '全南大学校',
    '죽전캠퍼스': '竹田キャンパス',
    '광주캠퍼스': '光州キャンパス',
    '여수캠퍼스': '麗水キャンパス',
    '공식 수업 시간': '公式の授業時間',
    '원격·시간 미정 강좌': '遠隔・時間未定の講座',
    '요일·시각이 없는 강좌예요. 추가하면 시간표 아래 원격·시간 미정 강좌에 보여요.':
        '曜日・時刻のない講座です。追加すると、時間割の下の遠隔・時間未定の講座に表示されます。',
    '시험 기간 수업은 빠져 있을 수 있어요. 실제 수업일은 학교 안내를 확인하세요.':
        '試験期間の授業は抜けている場合があります。実際の授業日は大学の案内を確認してください。',
    '일부 강좌만 있어요.': '一部の講座のみ掲載しています。',
    '학생 참고용 자료예요.': '学生向けの参考資料です。',
    '수업 시각이 공개되지 않았어요.': '授業時刻は公開されていません。',
    '최신 변경은 학교에서 확인해 주세요.': '最新の変更は大学で確認してください。',
    '시간 확인이 필요해요': '授業時間の確認が必要です',
    '시간표에 넣을 수 있는 시간 정보가 없어요. 학교에서 시간을 확인한 뒤 직접 추가해 주세요.':
        '時間割に入れられる時間情報がありません。大学で時間を確認してから手動で追加してください。',
    '전공필수': '専攻必修',
    '기초': '基礎',
    '{year}년도 {semester}': '{year}年度 {semester}',
    '여름계절학기': '夏学期',
    '겨울계절학기': '冬学期',
    '이전 학기 더 보기': '以前の学期を表示',
    '다음 학기 더 보기': '以降の学期を表示',
    '전공심화': '専攻深化',
    '전공선택': '専攻選択',
    '교직': '教職',
    '교양': '教養',
    '일반': '一般',
    'MD': 'MD',
    '미분류': '未分類',
    '공식 이수구분': '公式の履修区分',
    '비고': '備考',
    '캠퍼스 선택': 'キャンパスを選択',
    '캠퍼스': 'キャンパス',
    '과목명 · 과목코드 · 교수 · 초성 검색': '科目名・コード・教員・韓国語頭子音で検索',
    '학사 정보': '学籍情報',
    '대학교 선택': '大学を選択',
    '대학교 검색 · 초성 검색 가능': '大学名・韓国語頭子音で検索',
    'Google 계정 연결': 'Googleアカウントを連携',
    '학사일정 지원': '学事日程に対応',
    '학사일정 준비 중': '学事日程は準備中',
    '시간표 지원': '時間割に対応',
    '시간표 준비 중': '時間割は準備中',
    'LMS 지원': 'LMSに対応',
    'LMS 미지원': 'LMS非対応',
    '저장된 학사 정보': '保存した学籍情報',
    '학사 정보 설정': '学籍情報を設定',
    '학사 정보 변경': '学籍情報を変更',
    '업데이트가 필요해요': 'アップデートが必要です',
    '새 버전({version})이 나왔어요. 업데이트하기 전에는 일정 보기만 할 수 있어요. 학사일정·LMS·시간표 사용과 일정 추가·수정은 업데이트 뒤에 할 수 있어요.':
        '新しいバージョン({version})が出ました。アップデートするまでは予定を見ることだけができます。学事日程・LMS・時間割の利用と、予定の追加・編集はアップデート後にできます。',
    '새 버전이 나왔어요. 업데이트하기 전에는 일정 보기만 할 수 있어요. 학사일정·LMS·시간표 사용과 일정 추가·수정은 업데이트 뒤에 할 수 있어요.':
        '新しいバージョンが出ました。アップデートするまでは予定を見ることだけができます。学事日程・LMS・時間割の利用と、予定の追加・編集はアップデート後にできます。',
    '업데이트 받기': 'アップデートを入手',
    '새 버전({version})을 받아 뒀어요. 앱을 종료하면 설치돼요. 창만 닫으면 앱이 계속 켜져 있어 설치되지 않아요. 업데이트하기 전에는 일정 보기만 할 수 있어요.':
        '新しいバージョン（{version}）をダウンロードしました。アプリを終了するとインストールされます。ウィンドウを閉じるだけではアプリが動き続けるため、インストールされません。アップデートするまでは予定の表示のみ利用できます。',
    '종료하고 업데이트': '終了してアップデート',
    '종료하고 업데이트할까요?': '終了してアップデートしますか？',
    '저장하지 않은 내용은 사라져요. 설치가 끝나면 앱을 다시 열어 주세요.':
        '保存していない内容は失われます。インストールが終わったら、アプリをもう一度開いてください。',
    '저장 중': '保存中',
    'Google 계정을 연결하면 학사 정보를 저장하고 다른 기기에서도 쓸 수 있어요.':
        'Googleを連携すると学籍情報を保存して他の端末でも利用できます。',
    '대학 목록을 불러오지 못했어요.': '大学一覧を読み込めませんでした。',
    '학사 정보는 저장할 수 있어요. 이 대학의 학사일정·시간표 연동은 준비 중이에요.':
        '学籍情報は保存できます。この大学の学事日程・時間割連携は準備中です。',
    '학사 정보를 저장하지 못했어요. 계정 연결을 확인하고 다시 시도해 주세요.':
        '学籍情報を保存できませんでした。アカウントの連携を確認して再試行してください。',
    '학사 정보를 설정하면 지원되는 대학의 학사일정과 시간표를 쓸 수 있어요.':
        '学籍情報を設定すると対応大学の学事日程と時間割を利用できます。',
    '이 대학의 학사일정·시간표 연동은 준비 중이에요.': 'この大学の学事日程・時間割連携は準備中です。',
    '시간표 선택': '時間割を選択',
    '새 학기 시간표 만들기': '新しい学期の時間割を作成',
    '학기 기간 설정 필요': '学期の期間を設定してください',
    '학기 기간 설정': '学期の期間を設定',
    '학기 기간 수정': '学期の期間を変更',
    '학기 기간': '学期の期間',
    '기간을 설정하면 주·일간 일정에 수업이 보여요.': '期間を設定すると、週・日別の予定に授業が表示されます。',
    '시작일과 종료일 고르기': '開始日と終了日を選ぶ',
    '시작일과 종료일을 골라 주세요.': '開始日と終了日を選んでください。',
    '학기 기간을 확인하는 중이에요…': '学期の期間を確認しています…',
    '시작일과 종료일을 포함한 이 기간에만 수업이 주간·일간 캘린더에 보여요.':
        '開始日と終了日を含むこの期間だけ、週・日別カレンダーに授業が表示されます。',
    '시간표 이름 (선택)': '時間割の名前（任意）',
    '이미 저장된 학기예요. 시간표 목록에서 골라 주세요.': 'この学期は保存済みです。時間割の一覧から選んでください。',
    '1학기': '1学期',
    '2학기': '2学期',
    '{year}년': '{year}年',
    '만들기': '作成',
    '내 시간표': '自分の時間割',
    '시간표 이름': '時間割の名前',
    '시간표 이름 변경': '時間割の名前を変更',
    '강의를 추가하지 못했어요. 다시 시도해 주세요.': '授業を追加できませんでした。もう一度お試しください。',
    '겹치는 강의 제외': '重複する授業を除外',
    '시간 겹침': '時間の重複',
    '수업 {count}개': '{count}件の授業',
    '이번 주': '今週',
    '{week}주차': '第{week}週',
    '강의 검색': '授業を検索',
    '직접 추가': '手動で追加',
    '추가됨': '追加済み',
    '검색 조건 지우기': '検索条件をクリア',
    '학교 시간표에서 선택': '大学の時間割から選択',
    '서울캠퍼스': 'ソウルキャンパス',
    '천안캠퍼스': '天安キャンパス',
    '상명대학교': '祥明大学校',
    '강의 목록을 불러오지 못했어요.': '授業一覧を読み込めませんでした。',
    '이 대학의 학교 시간표는 아직 지원하지 않아요.': 'この大学の授業時間割には、まだ対応していません。',
    '게시일 없음(수집일 {date})': '掲載日なし（収集日 {date}）',
    '자료 기준일': '資料基準日',
    '{term} 자료 보기': '{term}の授業を見る',
    '이 학기의 학교 자료가 없어요. 수업은 직접 추가할 수 있어요.': 'この学期の大学データはありません。授業は手動で追加できます。',
    '학점': '単位',
    '학점 정보가 없어요. 학교 원문을 확인해 주세요.': '単位の情報がありません。大学の原文を確認してください。',
    '학과마다 학점이 달라요. 학교 원문을 확인해 주세요.': '学科によって単位が異なります。大学の原文を確認してください。',
    '강의 방식을 직접 골라 주세요.': '授業形式を選んでください。',
    '추가하기 전에 실제 수강 내역과 시간을 확인해 주세요.': '追加する前に、履修内容と時間を確認してください。',
    '시간표에 추가': '時間割に追加',
    '시간표': '時間割',
    '잊모기': 'イモギ',
    '잊지 않게 메모해 두세요.': '忘れないようにメモしておきましょう。',
    '잊으면 안 되는 일을 적어 보세요': '忘れてはいけないことを書いてください',
    '남은 잊모기가 없어요.': '残っているイモギはありません。',
    '완료한 잊모기 {count}개': '完了したイモギ {count}件',
    '미완료로 되돌리기': '未完了に戻す',
    '중요 표시': '重要にする',
    '중요 표시 해제': '重要を解除',
    '잊모기 편집': 'イモギを編集',
    '일정으로 전환': '予定に変換',
    '잊모기를 저장하지 못했어요. 다시 시도해 주세요.': 'イモギを保存できませんでした。もう一度お試しください。',
    '저장된 잊모기를 읽지 못했어요. 기존 데이터는 그대로 남아 있어요.':
        '保存されたイモギを読み込めませんでした。既存のデータはそのまま保持されます。',
    '일정으로 바꿨어요. 잊모기는 완료 목록에 남겨 뒀어요.': '予定に変換しました。イモギは完了リストに残しました。',
    '미완료 {count}개': '未完了 {count}件',
    '대면 강의': '対面授業',
    '실시간 비대면 강의': 'オンライン授業（ライブ）',
    '영상 강의': '録画授業',
    '휴강': '休講',
    '시험': '試験',
    '시험 날짜': '試験日',
    '시험 장소': '試験会場',
    '시험 추가': '試験を追加',
    '시험 일정': '試験日程',
    '학기': '学期',
    '이전 주': '前の週',
    '다음 주': '次の週',
    '시간표 모두 지우기': '時間割をすべて消す',
    '수업 추가': '授業を追加',
    '캘린더': 'カレンダー',
    '수업 수정': '授業を編集',
    '수업 삭제': '授業を削除',
    '요일 변경': '曜日の変更',
    '요일을 바꾸면 이 수업의 휴강·수업 방식 변경 {count}건이 지워져요. 새 요일에는 적용할 수 없어요. 계속할까요?':
        '曜日を変えると、この授業の休講・授業形式の変更{count}件が削除されます。新しい曜日には適用できません。続けますか？',
    '삭제하고 저장': '削除して保存',
    '다른 기기에서 지운 수업이라 저장하지 않았어요.': '他の端末で削除された授業のため、保存しませんでした。',
    '수업 시간': '授業時間',
    '수업 시간 추가': '授業時間を追加',
    '과목명': '科目名',
    '교수명': '担当教員',
    '강의실': '教室',
    '강의실 미지정': '教室未設定',
    '기본 강의 방식': '通常の授業形式',
    '기본값 사용': '通常の設定を使用',
    '이번 수업 방식': '今回の授業形式',
    '꼭 입력해 주세요.': '必ず入力してください。',
    '시간표를 읽지 못했어요. 저장된 시간표는 그대로 있어요.': '時間割を読み込めませんでした。保存済みの時間割はそのままです。',
    '시간표는 Google Drive에 저장돼요.': '時間割はGoogle Driveに保存されます。',
    '시간표를 Google Drive에 저장하고 있어요.': '時間割をGoogle Driveに保存しています。',
    '아직 동기화되지 않은 시간표 변경이 남아 있어요. 다시 시도해 주세요.':
        'まだ同期されていない時間割の変更があります。もう一度お試しください。',
    'Google Drive 시간표 데이터가 손상되었거나 지원하지 않는 형식이에요. 기존 데이터는 그대로 남아 있어요.':
        'Google Driveの時間割データが壊れているか、対応していない形式です。今のデータはそのまま残っています。',
    '동시에 변경된 시간표가 있어요. 다시 동기화해 주세요.': '同期中に時間割が変更されました。もう一度同期してください。',
    '시간표를 저장하지 못했어요. 다시 시도해 주세요.': '時間割を保存できませんでした。もう一度お試しください。',
    '이 수업과 회차별 변경을 삭제할까요?': 'この授業と各回の変更を削除しますか？',
    '{term} 수업을 모두 지울까요? 휴강과 수업 방식 변경도 함께 지워져요.':
        '{term}の授業をすべて削除しますか？休講と授業方式の変更も一緒に削除されます。',
    '날씨 예보': '天気予報',
    '장소 관리': '場所を管理',
    '자동 장소 추천': 'よく使う場所を提案',
    '장소 고정': '場所を固定',
    '고정 해제': '固定を解除',
    '{place} 삭제': '{place}を削除',
    '삭제한 장소 다시 표시': '削除した場所を戻す',
    '장소를 삭제하지 못했어요. 다시 시도해 주세요.': '場所を削除できませんでした。もう一度お試しください。',
    '장소 추천을 불러오지 못했어요. 다시 시도': '場所を取得できませんでした。再試行',
    '일정 분류 설정': '予定のカテゴリを設定',
    '사용할 분류를 미리 설정하거나 기본 분류로 시작하세요.': 'カテゴリを設定するか、標準のカテゴリで始められます。',
    '분류 설정하기': 'カテゴリを設定する',
    '기본 분류로 시작': '標準の分類で始める',
    '새로운 기능': '新機能',
    '대학교 학사일정': '大学の学事日程',
    '설정 보기': '設定を見る',
    '잠금화면에서 이번 달 일정을 확인하세요. 설정은 나중에도 할 수 있어요.':
        'ロック画面で今月の予定を確認できます。後から設定することもできます。',
    '캘린더에서 선택한 지역의 날씨를 확인하세요. 기존 설정은 그대로 유지돼요.':
        'カレンダーで選択した地域の天気を確認できます。既存の設定は維持されます。',
    '최신 일정을 확인하고 있어요.': '最新の予定を確認しています。',
    '최신 데이터를 확인하지 못했어요.': '最新のデータを確認できませんでした。',
    '최신 데이터를 확인하는 데 시간이 걸리고 있어요.': '最新のデータの確認に時間がかかっています。',
    '동기화를 계속하고 있어요. 끝나면 캘린더가 자동으로 열려요.': '同期は引き続き進行中です。完了するとカレンダーが自動的に開きます。',
    '계속 기다리기': '引き続き待つ',
    'Google Drive 연결을 확인해야 해요. 먼저 기기에 저장된 데이터로 계속해 주세요. 그다음 설정에서 연결 상태를 확인해 주세요.':
        'Google Driveの接続を確認する必要があります。まずこの端末のデータで続けてください。そのあと設定で接続状態を確認してください。',
    '동기화 데이터의 형식을 확인하지 못했어요. 다시 시도해 주세요.': '同期データの形式を確認できませんでした。もう一度お試しください。',
    '동기화 중에 연결된 계정이 바뀌었어요. 다시 시도해 주세요.': '同期中に接続されたアカウントが変更されました。もう一度お試しください。',
    '이 기기로 계속': 'この端末で続ける',
    '기기에 저장된 데이터로 계속할 수 있어요. 다른 기기의 변경은 아직 반영되지 않았을 수 있어요.':
        'この端末に保存されたデータで続けられます。ほかの端末の変更は、まだ反映されていないかもしれません。',
    '업데이트하고 있어요': 'アップデートしています',
    '업데이트를 확인하고 있어요': 'アップデートを確認しています',
    '최신 백업을 복원하고 있어요.': '最新のバックアップを復元しています。',
    '안전하게 보관할 사본을 만들고 있어요.': '安全に保管するコピーを作成しています。',
    '일정을 새 버전에 맞게 바꾸고 있어요.': '予定を新しいバージョンに合わせて更新しています。',
    '업데이트 결과를 확인하고 있어요.': '更新の結果を確認しています。',
    '업데이트한 일정을 백업하고 있어요.': '更新した予定をバックアップしています。',
    '업데이트를 마쳤어요.': '更新が完了しました。',
    '일정 파일을 읽을 수 없어요': '予定のファイルを読み込めません',
    '시간표, 잊모기, 설정은 그대로 있어요. 앱을 지우지 마세요.': '時間割、イモギ、設定はそのままです。アプリを削除しないでください。',
    '일정을 아직 열 수 없어요': '予定をまだ開けません',
    '다른 작업이 일정을 쓰고 있어요. 잠시 뒤 다시 시도해 주세요.':
        '別の処理が予定を使用しています。しばらくしてからもう一度お試しください。',
    '일정 파일 새로 만들기': '予定のファイルを新しく作成',
    '일정 파일을 새로 만들까요?': '予定のファイルを新しく作成しますか？',
    'Drive에 백업된 일정을 다시 받아요. 아직 백업하지 못한 변경은 돌아오지 않아요.':
        'Driveにバックアップされた予定をもう一度ダウンロードします。まだバックアップしていない変更は元に戻りません。',
    '이 기기에만 있던 일정은 돌아오지 않아요.': 'この端末だけにあった予定は元に戻りません。',
    '손상된 파일은 지우지 않고 이 기기에 보관해요.': '破損したファイルは削除せず、この端末に保管します。',
    '새로 만들기': '新しく作成',
    '업데이트를 완료하지 못했어요': 'アップデートを完了できませんでした',
    '다시 시도': '再試行',
    '시스템 설정에 따름': 'システム設定に従う',
    '언어': '言語',
    '설정': '設定',
    '알림 설정': '通知設定',
    '계정 설정': 'アカウント設定',
    '알림': '通知',
    '계정': 'アカウント',
    'Siri 단축어 설정': 'Siriショートカット設定',
    '잠금화면 월간 캘린더': 'ロック画面カレンダー',
    '잠금화면 설정을 열지 못했어요.': 'ロック画面の設定を開けませんでした。',
    '시그널은 Siri로 Daily에 말하는 기능이에요. 시그널 단축어를 추가하고 Siri에서 Daily 명령을 사용해요.':
        'SignalはSiriを通じてDailyに話しかける機能です。Signalショートカットを追加して、SiriからDailyの操作を使います。',
    '시그널 단축어 추가 화면을 열지 못했어요.': 'Signalショートカットの追加画面を開けませんでした。',
    'Siri 작업 기록': 'Siriアクティビティ',
    'Siri 작업 상세': 'Siri操作の詳細',
    '작업': '操作',
    '상태': '状態',
    '실행 시각': '実行日時',
    '요약': '概要',
    '결과': '結果',
    '시작': '開始',
    '종료': '終了',
    '종일 일정': '終日予定',
    '예': 'はい',
    '아니요': 'いいえ',
    '기록 전체 삭제': 'すべての履歴を削除',
    'Siri 작업 기록을 불러오지 못했어요.': 'Siriの操作履歴を読み込めませんでした。',
    'Siri 작업 기록을 지우지 못했어요. 다시 시도해 주세요.': 'Siriの操作履歴を削除できませんでした。もう一度お試しください。',
    '잠시 후 다시 시도해 주세요.': 'しばらくしてからもう一度お試しください。',
    'Siri 작업 기록 삭제': 'Siriアクティビティを削除',
    '저장된 Siri 작업 기록을 모두 지울까요?': '保存されたSiriの操作履歴をすべて削除しますか？',
    '성공': '成功',
    '실패': '失敗',
    'Siri와 자동화로 실행한 Daily 작업을 날짜별로 확인해요.':
        'Siriとオートメーションで実行したDailyの操作を日付別に確認します。',
    '날짜 선택': '日付を選択',
    '전체 날짜 보기': 'すべての日付を表示',
    '기록된 Siri 작업이 없어요.': 'Siriの操作履歴はまだありません。',
    '오늘 일정 보기': '今日の予定',
    '내일 일정 보기': '明日の予定',
    '날짜별 일정 보기': '日付別の予定',
    '다음 일정 보기': '次の予定',
    'D-day 보기': 'D-day予定',
    '달력 열기': 'カレンダーを開く',
    'Siri 작업': 'Siri操作',
    '일정은 저장했어요. 다른 기기에는 조금 뒤에 반영돼요.': '予定は保存しました。ほかの端末には少し後で反映されます。',
    '일정은 저장했어요. 연결되면 다른 기기에도 반영돼요.': '予定は保存しました。接続されるとほかの端末にも反映されます。',
    '화면': '画面',
    '테마': 'テーマ',
    '자동': '自動',
    '화이트': 'ライト',
    '다크': 'ダーク',
    '달력': 'カレンダー',
    '주 시작 요일': '週の開始曜日',
    '일': '日',
    '월': '月',
    '주 보기': '週',
    '월 보기': '月',
    '일 보기': '日',
    '음력 표시': '旧暦を表示',
    '인접한 달 날짜 표시': '隣接月の日付を表示',
    '이동 방식': '移動方法',
    '좌우 슬라이드': '左右スワイプ',
    '상하 스크롤': '上下スクロール',
    '디자인': 'デザイン',
    '캘린더 디자인': 'カレンダーのデザイン',
    '{time} 마감': '{time} 締切',
    '{date}까지': '{date}まで',
    '{count}일': '{count}日間',
    '{date}까지 · {total}일 중 {day}일째': '{date}まで · {total}日中{day}日目',
    '학습 {percent}%': '学習 {percent}%',
    '이어지는 일정': '続く予定',
    '이 날짜에 할 일을 적어 두세요.': 'この日にすることを書いておきましょう。',
    '순서 바꾸기': '順番を変更',
    '오른쪽 손잡이를 끌어 순서를 바꿔요.': '右のハンドルをドラッグして順番を変えます。',
    '순서를 저장하지 못했어요. 다시 시도해 주세요.': '順番を保存できませんでした。もう一度お試しください。',
    '더 보기': 'その他',
    '아직 수업이 없어요.': 'まだ授業がありません。',
    '학교 시간표에서 고르거나 직접 추가하세요.': '学校の時間割から選ぶか、直接追加してください。',
    '이전 해': '前の年',
    '다음 해': '次の年',
    '다른 말로 찾거나 검색어를 지워 보세요.': '別の言葉で探すか、検索語を消してみてください。',
    '두 단': '二段',
    '끄면 목록이 더 길게 보여요. 일정과 기능은 그대로예요.': 'オフにするとリストが長く表示されます。予定と機能はそのままです。',
    '두루마리': '巻物',
    'LMS {count}개 미제출': 'LMS 未提出 {count}件',
    '개인': '個人',
    '학교': '学校',
    '끝남': '終了',
    '학사일정 모두 보기': '学事日程をすべて見る',
    '이달에는 학사 기간이 없어요.': '今月の学事期間はありません。',
    '{count}일째': '{count}日目',
    '{total}일 중 {day}일째': '{total}日中{day}日目',
    '{month} 학사 기간': '{month}の学事期間',
    '학사 기간': '学事期間',
    '학기를 세로 띠로': '学期を縦の帯で',
    '학기 레일': '学期レール',
    '이어지는 목록': '続くリスト',
    '달력 접기': 'カレンダーをたたむ',
    '달력 펼치기': 'カレンダーを開く',
    '완료한 일정 {count}개 보기': '完了した予定{count}件を表示',
    '{count}개 더 보기': 'あと{count}件を表示',
    '다가오는 일정 {count}개': 'これからの予定 {count}件',
    '내일': '明日',
    '지난 일정': '過去の予定',
    '이후 일정': '以降の予定',
    '달력과 하루 목록': 'カレンダーと一日の予定',
    '목록 높이 바꾸기': 'リストの高さを変更',
    '노선': '路線',
    '기간은 가는 선': '期間は細い線',
    '언제든 바꿀 수 있어요. 일정과 설정은 그대로예요.': 'いつでも変更できます。予定と設定はそのままです。',
    '{design} 설정': '{design}の設定',
    '위쪽 화면': '上部の画面',
    '달력 위에 표시': 'カレンダーの上に表示',
    '끄면 달력이 더 크게 보여요. 일정과 기능은 그대로예요.': 'オフにするとカレンダーが大きく表示されます。予定と機能はそのままです。',
    '보여 줄 화면': '表示する画面',
    '계절 그림': '季節の絵',
    '오늘 카드': '今日のカード',
    '달마다 바뀌는 그림': '月ごとに変わる絵',
    '날짜와 다음 일정': '日付と次の予定',
    '다음 일정': '次の予定',
    '남은 일정이 없어요.': '残りの予定はありません。',
    '{total}개 중 {done}개 완료': '{total}件中{done}件完了',
    '끔': 'オフ',
    '첫 화면': '起動画面',
    '앱을 열었을 때 먼저 보여줄 화면': 'アプリ起動時に最初に表示する画面',
    '주간·일간 표시 방식': '週・日表示方式',
    '목록': 'リスト',
    '스케줄': 'スケジュール',
    '종일 일정 표시': '終日予定を表示',
    '종일 일정 숨기기': '終日予定を非表示',
    '주간': '週',
    '월간': '月',
    '일간': '日',
    '전체 UI 글자 크기': 'UI文字サイズ',
    '기본': '標準',
    '가운데': '中央',
    '일정 제목 정렬': '予定タイトルの配置',
    '일정 정렬 우선순위': '予定の並び順',
    '분류 우선': 'カテゴリ優先',
    '시간 우선': '時間優先',
    '길게 눌러 순서 변경': '長押しして並べ替え',
    '크게': '大',
    '더 크게': '特大',
    '개인정보': 'プライバシー',
    '익명 사용성 분석 허용': '匿名の利用状況分析を許可',
    '자동 오류 보고': '自動エラー報告',
    '오류가 생기면 앱 버전, 기기 정보, 개인정보를 지운 오류 내용을 Google 로그인 계정으로 확인한 뒤 Daily 서버에 비공개로 저장해 개발자가 확인해요. 일정 내용과 계정 정보는 보내지 않아요.':
        'エラーが起きると、アプリのバージョン、端末情報、個人情報を除いたエラー内容を Google ログインのアカウントで確認したうえで、開発者向けに Daily サーバーへ非公開で保存します。予定の内容とアカウント情報は送信しません。',
    '일정 내용, 검색어, 계정 정보 없이 화면과 기능 사용, 오류 범주, 성능 정보만 수집해요.':
        '予定内容、検索語、アカウント情報を含めず、画面・機能の利用、エラー分類、性能情報のみを収集します。',
    '분석 데이터 삭제': '分析データを削除',
    '분석 동의 설정을 저장하지 못했어요. 다시 시도해 주세요.': '分析への同意を保存できませんでした。もう一度お試しください。',
    '분석 수집을 잠시 멈췄어요. 저장하지 못했으니 앱을 닫기 전에 다시 시도해 주세요.':
        '現在の分析収集は停止しました。保存に失敗したため、アプリを終了する前に再試行してください。',
    '전송 대기 분석 데이터를 삭제하지 못했어요. 다시 시도해 주세요.':
        '送信待ちの分析データを削除できませんでした。もう一度お試しください。',
    '일부 이전 알림을 정리하지 못했어요. 다음 실행에서 다시 시도해요. 정리가 끝날 때까지 새 알림 예약은 잠시 멈춰요.':
        '一部の以前の通知を削除できませんでした。次回起動時に再試行します。削除完了まで新しい通知の予約は保留されます。',
    '이전에 저장한 학교 로그인 정보, Siri 작업 기록, 일정 사본이 이 기기에 남아 있어요. 다음에 로그아웃할 때 다시 지워요.':
        '以前に保存した学校のログイン情報、Siriの操作履歴、予定のコピーがこの端末に残っています。次にログアウトするときにもう一度削除します。',
    '저장된 학교 로그인 정보, Siri 작업 기록, 일정 사본을 모두 지우지 못했어요. 다음에 앱을 열 때 다시 시도해요.':
        '保存された学校のログイン情報、Siriの操作履歴、予定のコピーをすべて削除できませんでした。次にアプリを開いたときに再試行します。',
    '이 기기에 전송 대기 중인 익명 분석 데이터를 삭제해요.': 'この端末で送信待ちの匿名分析データを削除します。',
    '이 기기에 전송 대기 중인 익명 분석 데이터를 삭제할까요? 이미 전송되어 집계된 데이터는 계정이나 기기와 연결되지 않아 특정 사용자를 식별하거나 되돌릴 수 없어요.':
        'この端末で送信待ちの匿名分析データを削除しますか？送信済みデータはアカウントや端末に結び付けず集計されるため、特定ユーザーの識別や復元はできません。',
    '전송 대기 분석 데이터를 삭제했어요.': '送信待ちの分析データを削除しました。',
    '위젯에서 제목 숨기기': 'ウィジェットでタイトルを隠す',
    '위젯에 일정 제목 대신 일정이라고만 표시해요. 이 기기에만 적용돼요.':
        'ウィジェットに予定のタイトルの代わりに「予定」と表示します。この端末にのみ適用されます。',
    '작업 표시줄 달력에 일정 제목 대신 일정이라고만 표시해요. 이 기기에만 적용돼요.':
        'タスクバーのカレンダーに予定のタイトルの代わりに「予定」と表示します。この端末にのみ適用されます。',
    '앱 잠금': 'アプリロック',
    '화면만 가리기': '画面を隠す',
    'PIN 잠금': 'PINロック',
    '기기 잠금': '端末のロック',
    '생체인식 잠금 해제': '生体認証でロック解除',
    '분류': 'カテゴリ',
    '분류 추가': 'カテゴリを追加',
    '캘린더 데이터 옮기기': 'カレンダーデータを読み込む',
    '이전': '戻る',
    '다음': '次へ',
    'Apple로 계속': 'Appleで続ける',
    '계정 없이 시작': 'アカウントなしで始める',
    'Google 연결 중': 'Googleに接続中',
    'Google로 계속': 'Googleで続ける',
    '연결 취소': '接続をキャンセル',
    '검색': '検索',
    '오늘': '今日',
    '음력 {date}': '旧暦 {date}',
    '빠른 보기': 'クイック表示',
    '일정 추가': '予定を追加',
    '광고': '広告',
    '광고 동의 설정': '広告の同意設定',
    '광고에 정보를 써도 되는지 다시 정해요.': '広告に情報を使ってよいか、選び直せます。',
    '이전 날': '前日',
    '다음 날': '翌日',
    '일정 수정': '予定を編集',
    '저장': '保存',
    '취소': 'キャンセル',
    '삭제': '削除',
    '수정': '編集',
    '제목': 'タイトル',
    '시간': '時刻',
    '장소': '場所',
    '\'{name}\' 일정을 추가했어요.': '「{name}」を追加しました。',
    '\'{name}\' 템플릿을 삭제할까요? 이미 추가한 일정은 그대로 남아요.':
        'テンプレート「{name}」を削除しますか？追加済みの予定はそのまま残ります。',
    '(+{count}일)': '(+{count}日)',
    '{name} 바로 추가': '{name}をすぐ追加',
    '빠른 추가': 'クイック追加',
    '예: 운동': '例: 運動',
    '일정 추가 화면에서 한 번에 등록할 일정을 관리해요.': '予定追加画面からワンタップで登録する予定を管理します。',
    '일정 템플릿': '予定テンプレート',
    '저장된 템플릿이 없어요. 일정 추가·수정 화면에서 \'템플릿으로 저장\'을 눌러 주세요.':
        '保存されたテンプレートはありません。予定の追加・編集画面で「テンプレートとして保存」を押してください。',
    '종일 · {count}일': '終日 · {count}日間',
    '기간': '期間',
    '당일': '当日',
    '{count}일간': '{count}日間',
    '하루 줄이기': '1日短くする',
    '하루 늘리기': '1日長くする',
    '즐겨찾기': 'お気に入り',
    '즐겨찾기 해제': 'お気に入り解除',
    '템플릿 삭제': 'テンプレートを削除',
    '템플릿 수정': 'テンプレートを編集',
    '템플릿 이름': 'テンプレート名',
    '템플릿으로 일정을 추가하지 못했어요. 다시 시도해 주세요.': 'テンプレートから予定を追加できませんでした。もう一度お試しください。',
    '템플릿으로 저장': 'テンプレートとして保存',
    '일정을 저장하지 못했어요. 입력한 내용은 그대로 있으니 다시 저장해 주세요.':
        '予定を保存できませんでした。入力した内容は残っているので、もう一度保存してください。',
    '일정을 저장하지 못했어요. 다시 시도해 주세요.': '予定を保存できませんでした。もう一度お試しください。',
    '일정을 삭제하지 못했어요. 다시 시도해 주세요.': '予定を削除できませんでした。もう一度お試しください。',
    '일정을 옮기지 못했어요. 다시 시도해 주세요.': '予定を移動できませんでした。もう一度お試しください。',
    '템플릿을 저장하지 못했어요. 다시 시도해 주세요.': 'テンプレートを保存できませんでした。もう一度お試しください。',
    '템플릿을 저장했어요.': 'テンプレートを保存しました。',
    '앱 업데이트가 필요해서 일정을 추가할 수 없어요.': 'アプリのアップデートが必要なため予定を追加できません。',
    '공휴일 분류에는 일정을 추가할 수 없어요. 템플릿을 수정해서 분류를 다시 선택해 주세요.':
        '祝日カテゴリには予定を追加できません。テンプレートを編集してカテゴリを選び直してください。',
    '템플릿의 분류가 삭제됐어요. 템플릿을 수정한 뒤 다시 시도해 주세요.':
        'テンプレートのカテゴリが削除されました。テンプレートを編集してからもう一度お試しください。',
    '템플릿은 최대 367일 기간까지만 저장할 수 있어요. 기간을 줄여 주세요.':
        'テンプレートに保存できる期間は最大367日です。期間を短くしてください。',
    '이 날짜에는 없는 시각이라 추가하지 못했어요. 시간을 직접 정해 주세요.':
        'この日付には存在しない時刻のため、追加できませんでした。時間を直接指定してください。',
    '일정 알람을 쓸 수 없어서 바로 추가하지 않았어요. 알람 권한을 확인하거나 일정을 직접 추가해 주세요.':
        '予定アラームを使用できないため追加しませんでした。アラームの権限を確認するか、予定を直接追加してください。',
    '메모': 'メモ',
    '종일': '終日',
    '반복': '繰り返し',
    '없음': 'なし',
    '완료': '完了',
    '미완료': '未完了',
    '기한 없는 학습 {count}개': '期間のない学習 {count}件',
    '학교가 학습 기간을 정하지 않아 달력 대신 여기에 보여 줘요.':
        '学校が学習期間を設定していないため、カレンダーではなくここに表示します。',
    '지도 바로가기': '地図で開く',
    '지도를 열지 못했어요.': '地図を開けませんでした。',
    '링크를 열지 못했어요.': 'リンクを開けませんでした。',
    '개인정보 처리방침': 'プライバシーポリシー',
    '이 링크는 열 수 없어요. 웹, 메일, 전화, Zoom 주소만 열 수 있어요.':
        'このリンクは開けません。開けるのはウェブ、メール、電話、Zoomのアドレスだけです。',
    '일정 없음': '予定なし',
    '{date} 시작': '{date} 開始',
    '{date} 끝': '{date} 終了',
    '더 당기면 다음 달로 이동': 'さらに引くと翌月へ移動',
    '놓으면 다음 달로 이동': '離すと翌月へ移動',
    '더 당기면 이전 달로 이동': 'さらに引くと前月へ移動',
    '놓으면 이전 달로 이동': '離すと前月へ移動',
    '더 당기면 다음 주로 이동': 'さらに引くと翌週へ移動',
    '놓으면 다음 주로 이동': '離すと翌週へ移動',
    '더 당기면 이전 주로 이동': 'さらに引くと前週へ移動',
    '놓으면 이전 주로 이동': '離すと前週へ移動',
    '더 당기면 다음 날로 이동': 'さらに引くと翌日へ移動',
    '놓으면 다음 날로 이동': '離すと翌日へ移動',
    '더 당기면 이전 날로 이동': 'さらに引くと前日へ移動',
    '놓으면 이전 날로 이동': '離すと前日へ移動',
    '더 굴리면 다음 달로 이동': 'さらに回すと翌月へ移動',
    '다음 달로 이동': '翌月へ移動',
    '더 굴리면 이전 달로 이동': 'さらに回すと前月へ移動',
    '이전 달로 이동': '前月へ移動',
    '더 굴리면 다음 주로 이동': 'さらに回すと翌週へ移動',
    '다음 주로 이동': '翌週へ移動',
    '더 굴리면 이전 주로 이동': 'さらに回すと前週へ移動',
    '이전 주로 이동': '前週へ移動',
    '더 굴리면 다음 날로 이동': 'さらに回すと翌日へ移動',
    '다음 날로 이동': '翌日へ移動',
    '더 굴리면 이전 날로 이동': 'さらに回すと前日へ移動',
    '이전 날로 이동': '前日へ移動',
    '일정 {count}개': '予定{count}件',
    '검색 닫기': '検索を閉じる',
    '현재 보기에서 검색': '現在の表示を検索',
    'D-day 일정만 보기': 'D-day予定のみ表示',
    '공휴일 표시': '祝日を表示',
    '공휴일 날짜 배경': '祝日の背景',
    '공휴일 분류 색상을 날짜 배경에 표시해요.': '祝日カテゴリの色を日付の背景に表示します。',
    '다음 날에도 표시': '翌日にも表示',
    '월간 캘린더와 목록에서 이 일정이 걸친 날짜마다 보여 줘요. 끄면 시작 날짜에만 보여 주고, 스케줄 보기는 바뀌지 않아요.':
        '月間カレンダーとリストで、この予定を重なる日付ごとに表示します。オフにすると開始日のみに表示します。スケジュール表示は変わりません。',
    '분류 표시': '表示するカテゴリ',
    '검색어 지우기': '検索語を消去',
    '열기': '開く',
    '자세히 보기': '詳細を見る',
    '주': '週',
    '개월': 'か月',
    '년': '年',
    '번': '回',
    '제목을 입력해 주세요.': 'タイトルを入力してください。',
    '시작일': '開始日',
    '종료일': '終了日',
    '시작 시간': '開始時刻',
    '종료 시간': '終了時刻',
    '알림 직접 입력': '通知を直接入力',
    '일정 알람': '予定アラーム',
    '종일 일정 알람 시각': '終日予定のアラーム時刻',
    '알람 시각': 'アラーム時刻',
    '알람 직접 입력': 'アラームを直接入力',
    '몇 분 전에 울릴까요?': '何分前に鳴らしますか？',
    '날짜·시각 지정': '日時を指定',
    '일정 시각을 바꿔도 정한 알람 시각은 그대로예요.': '予定の時刻を変更しても、指定したアラーム時刻は変わりません。',
    '지난 시각이라 알람이 울리지 않아요.': '過ぎた時刻のため、アラームは鳴りません。',
    '지난 시각의 알람은 울리지 않아요.': '過ぎた時刻のアラームは鳴りません。',
    'URL / 링크': 'URL / リンク',
    '날씨': '天気',
    '예: 흐림': '例：曇り',
    'D-day 표시': 'D-dayを表示',
    '제목, 메모, 장소 검색': 'タイトル、メモ、場所を検索',
    '검색 결과가 없어요.': '検索結果はありません。',
    '검색하지 못했어요. 다시 시도해 주세요.': '検索できませんでした。もう一度お試しください。',
    'Apple 연동 해지': 'Apple連携を解除',
    'Google 연동 해지': 'Google連携を解除',
    'D-day 알림': 'D-day通知',
    'Daily 계정': 'Dailyアカウント',
    'Daily 버전': 'Dailyバージョン',
    'Daily 테스트 버전': 'Dailyテストバージョン',
    'Google Drive 동기화': 'Google Drive同期',
    'Google 계정': 'Googleアカウント',
    'Google로 로그인하면 Daily 계정에 연결돼요.': 'GoogleでログインするとDailyアカウントに連携されます。',
    '이 계정의 Google Drive에 일정, 설정, 시간표를 백업하고 다른 기기의 변경을 가져와요.':
        'このアカウントのGoogle Driveに予定・設定・時間割をバックアップしてから、ほかの端末の変更を取得します。',
    '지금 동기화': '今すぐ同期',
    'Google 연결이 끊겼어요. 다시 연결하면 동기화가 이어져요.':
        'Googleとの接続が切れました。もう一度接続すると同期を再開します。',
    'Google로 로그인하면 백업에 필요한 Google Drive 권한도 함께 요청해요.':
        'Googleでログインすると、バックアップに必要なGoogle Driveの権限も一緒に確認します。',
    'Google 다시 연결': 'Googleに再接続',
    'Daily 계정 탈퇴': 'Dailyアカウントを削除',
    '이 기기 데이터 모두 지우기': 'この端末のデータをすべて削除',
    'Apple로 로그인됨': 'Appleでサインイン済み',
    'Apple 로그인': 'Appleサインイン',
    'Daily 계정에 연결된 Apple 로그인이에요.': 'Dailyアカウントに連携されたAppleサインインです。',
    'Apple 로그인만으로 Daily를 사용할 수 있어요.': 'AppleサインインだけでDailyを利用できます。',
    'Apple 또는 Google 계정을 연결할 수 있어요.': 'AppleまたはGoogleアカウントを連携できます。',
    '{providers} 로그인 연결됨': '{providers}ログイン連携済み',
    '아직 동기화 기록이 없어요.': '同期履歴はまだありません。',
    '백업 중': 'バックアップ中',
    '복원 중': '復元中',
    '동기화 중': '同期中',
    '다른 기기 변경 확인 중': 'ほかの端末の変更を確認中',
    '백업 완료': 'バックアップ完了',
    '동기화 완료': '同期完了',
    '최신 상태': '最新の状態',
    '다른 기기에서 바뀐 내용을 확인하고 있어요': 'ほかの端末で変わった内容を確認しています',
    '동기화 완료 · 다른 기기 변경 복원': '同期完了・ほかの端末の変更を復元',
    'PIN 확인': 'PIN確認',
    '계속': '続ける',
    '기본 알림 직접 입력': 'デフォルト通知を入力',
    '동기화 상태': '同期状態',
    '로그아웃': 'ログアウト',
    '아침 브리핑': '朝のブリーフィング',
    '분류 삭제': 'カテゴリを削除',
    '분류 목록에는 없지만 일정이 남은 분류예요. 숨기거나 일정을 다른 분류로 옮길 수 있어요.':
        'カテゴリ一覧にはありませんが、予定が残っているカテゴリです。非表示にしたり、予定を別のカテゴリに移したりできます。',
    '분류 수정': 'カテゴリを編集',
    '사용자 지정 색상': 'カスタムカラー',
    '시간 선택': '時刻を選択',
    '시간 표시 방식': '時刻表示形式',
    '시스템 알림 설정 열기': 'システム通知設定を開く',
    '백업 삭제 후 해제': 'バックアップを削除して解除',
    '백업 없이 로그아웃': 'バックアップせずログアウト',
    '백업하지 못했어요': 'バックアップできませんでした',
    '버그 제보': '不具合を報告',
    'Google로 로그인한 경우에만 Daily에 비공개로 제보할 수 있어요.':
        'Googleでログインしている場合のみ、Dailyに非公開で報告できます。',
    'Google 로그인이 필요해요.': 'Googleログインが必要です',
    '확인': 'OK',
    '버그 제보는 Google로 로그인한 경우에만 보낼 수 있어요. 계정 설정에서 Google 계정을 연결해 주세요.':
        '不具合報告はGoogleログインでDailyを使用中の場合のみ登録できます。アカウント設定でGoogleアカウントを連携してください。',
    'Google 계정 이메일 {email}을 제보 연락처로 수집해요. 이메일은 제보와 함께 Daily 서버에 비공개로 저장되고 90일 뒤 삭제돼요.':
        'Googleアカウントのメールアドレス（{email}）を連絡先として収集します。報告とともにDailyサーバーに非公開で保存し、90日後に削除します。',
    '작성한 제보 내용은 공개되지 않고 Daily 서버에 비공개로 저장돼요. 로그인 정보·이메일·전화번호와 따옴표 안의 글은 저장 전에 가려져요.':
        '作成した報告内容は公開されず、Dailyサーバーに非公開で保存されます。ログイン情報・メールアドレス・電話番号・引用符内の文章は、保存前に隠されます。',
    '문제 설명': '問題の説明',
    '재현 방법': '再現手順',
    '예상 동작': '期待する動作',
    '실제 동작': '実際の動作',
    '필수 입력 항목이에요.': '必須項目です。',
    '제보 보내기': '報告を送信',
    '버그 제보를 보냈어요.': '不具合報告を送信しました',
    '제보를 받았어요. 제보 번호: {id}': '報告を受け付けました。報告番号：{id}',
    'Google 로그인 정보를 확인하지 못했어요.': 'Googleログイン情報を確認できませんでした。',
    '버그 제보를 보내지 못했어요. 네트워크를 확인한 뒤 다시 시도해 주세요.':
        '不具合報告を送れませんでした。ネットワークを確認して、もう一度お試しください。',
    'Google 로그인 상태를 확인한 뒤 다시 시도해 주세요.': 'Googleログイン状態を確認してから再試行してください。',
    '버그 제보 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.': '不具合報告が多すぎます。しばらくしてからもう一度お試しください。',
    '버그 제보 내용을 다시 확인해 주세요.': '不具合報告の内容を確認してください。',
    '버그 제보 결과를 확인하지 못했어요.': '不具合報告の結果を確認できませんでした。',
    '버그 제보를 보내지 못했어요. 잠시 후 다시 시도해 주세요.': '不具合報告を送れませんでした。しばらくしてからもう一度お試しください。',
    '연동 해지': '連携解除',
    '연동만 해제': '連携のみ解除',
    '저장 내용 초기화': '保存内容を削除',
    '적용': '適用',
    '직접 입력': 'カスタム',
    '잠금 방식 변경': 'ロック方式を変更',
    '잠금 방식 선택': 'ロック方式を選択',
    '한 자리 지우기': '1桁削除',
    '앱 정보': 'アプリ情報',
    '일정이 시작돼요.': '予定が始まります。',
    '이미 시작한 일정이에요.': 'すでに始まっている予定です。',
    '오늘 종일 일정이에요.': '今日の終日の予定です。',
    '{hours}시간 {minutes}분 전': '{hours}時間{minutes}分前',
    '{days}일 {hours}시간 전': '{days}日{hours}時間前',
    '일정 시작 {time}이에요.': '予定開始の{time}です。',
    'D-day 일정 알림이에요.': 'D-day予定のお知らせです。',
    '오늘의 일정': '今日の予定',
    '오늘 등록된 일정이 없어요.': '今日の予定はありません。',
    ' 외 {count}개 더 있어요.': ' ほか{count}件があります。',
    '시작할 때': '開始時',
    '{count}분 전': '{count}分前',
    '{count}일 전': '{count}日前',
    '{count}시간 전': '{count}時間前',
    '앱 잠금을 해제하려면 PIN을 입력해 주세요.': 'アプリのロック解除用PINを入力してください。',
    '이 기기에서는 기기 잠금을 사용할 수 없어요.': 'この端末では端末のロックを使えません。',
    '기본 일정 알림': '予定のデフォルト通知',
    '몇 분 전에 알릴까요?': '何分前に通知しますか？',
    '종일 일정 알림 시간': '終日予定の通知時刻',
    '종일 일정의 알림 기준 시간': '終日予定の基準通知時刻',
    '새 학기 이용권': '新学期パス',
    '이번 학기 이용권을 살 수 있어요. 설정의 Daily 프리미엄에서 확인해 주세요.':
        '今学期のパスを購入できます。設定のDailyプレミアムで確認してください。',
    'Daily 프리미엄': 'Dailyプレミアム',
    '이용권을 확인하고 구독을 관리해요.': 'パスの確認とサブスクリプションの管理をします。',
    '이용권이 필요한 기능이에요': 'パスが必要な機能です',
    '이미 있는 일정과 데이터는 그대로 있어요. 새로 가져오기와 갱신만 멈춰요.':
        '既存の予定とデータはそのまま残ります。新しい取り込みと更新だけが止まります。',
    '이용권 보기': 'パスを見る',
    '설정 열기': '設定を開く',
    '이용권으로 쓰는 기능': 'パスで使える機能',
    '다른 기능은 모두 무료예요.': 'その他の機能はすべて無料です。',
    '이용 중': '利用中',
    '이 기기에서는 구매할 수 없어요. iPhone, iPad, Mac, Android에서 같은 Google 계정으로 구독하면 여기서도 쓸 수 있어요.':
        'この端末では購入できません。iPhone、iPad、Mac、Androidで同じGoogleアカウントから登録すると、ここでも使えます。',
    '결제 다시 확인': '支払いを再確認',
    '구매 복원': '購入を復元',
    '구독 관리와 해지': 'サブスクリプションの管理と解約',
    '이용약관': '利用規約',
    '개인정보처리방침': 'プライバシーポリシー',
    '이용권은 지금 로그인한 Google 계정에 연결돼요. 이용권이 끝나도 일정과 가져온 데이터는 지워지지 않아요.':
        'パスは現在ログイン中のGoogleアカウントに紐づきます。パスが終了しても、予定と取り込んだデータは削除されません。',
    '과제·퀴즈·학습 일정을 학교에서 자동으로 가져와요.': '課題・小テスト・学習の予定を学校から自動で取り込みます。',
    'Duet 연결': 'Duet連携',
    'AI 앱과 대화하면서 Daily 일정을 확인하고 추가해요.': 'AIアプリと会話しながらDailyの予定を確認・追加します。',
    'iPhone과 iPad 잠금화면의 달력을 계속 갱신해요.': 'iPhoneとiPadのロック画面のカレンダーを更新し続けます。',
    '광고 제거': '広告なし',
    '앱에 광고가 나오지 않아요.': 'アプリに広告が表示されません。',
    '이용권은 Google 계정에 연결돼요.': 'パスはGoogleアカウントに紐づきます。',
    '{date}까지 이용할 수 있어요.': '{date}まで利用できます。',
    '이용권을 확인하고 있어요.': 'パスを確認しています。',
    '이용권을 확인하지 못했어요.': 'パスを確認できませんでした。',
    '지금 쓰는 이용권이 없어요.': '現在利用中のパスはありません。',
    '무료체험 중이에요.': '無料トライアル中です。',
    '월간 구독을 쓰고 있어요.': '月額プランを利用中です。',
    '연간 구독을 쓰고 있어요.': '年額プランを利用中です。',
    '학기권을 쓰고 있어요.': '学期パスを利用中です。',
    '이용권을 확인하지 못했어요. 네트워크를 확인한 뒤 다시 시도해 주세요.':
        'パスを確認できませんでした。ネットワークを確認してからもう一度お試しください。',
    '전부터 Daily를 써 주셔서 학교 LMS 연결, 잠금화면 월간 캘린더, 광고 제거는 계속 무료예요.':
        '以前からDailyをご利用いただいているため、学校LMS連携、ロック画面カレンダー、広告なしは今後も無料です。',
    '판매 중인 이용권을 불러오지 못했어요.': '販売中のパスを読み込めませんでした。',
    '이용권 고르기': 'パスを選ぶ',
    '1개월 무료체험': '1か月無料トライアル',
    '자동으로 갱신되지 않아요': '自動更新されません',
    '무료체험 시작하기': '無料トライアルを始める',
    '학기권 사기': '学期パスを購入',
    '구독하기': '登録する',
    '월간 구독': '月額プラン',
    '연간 구독': '年額プラン',
    '학기권 {count}개월': '学期パス {count}か月',
    '월 {price}': '{price}／月',
    '연 {price}': '{price}／年',
    '오늘 한 번만 결제해요: {price}': 'お支払いは本日1回のみ: {price}',
    '자동으로 갱신되지 않아요. 해지할 필요가 없어요.': '自動更新されないため、解約は不要です。',
    '오늘부터 1개월은 무료예요. {date}부터 달마다 자동으로 결제돼요: {price}':
        '本日から1か月は無料です。{date}から毎月自動で請求されます: {price}',
    '오늘부터 1개월은 무료예요. {date}부터 해마다 자동으로 결제돼요: {price}':
        '本日から1か月は無料です。{date}から毎年自動で請求されます: {price}',
    '무료체험이 끝나기 24시간 전까지 해지하면 결제되지 않아요.': 'トライアル終了の24時間前までに解約すれば請求されません。',
    '오늘 결제하고, 해지할 때까지 달마다 자동으로 결제돼요: {price}':
        '本日お支払いいただき、解約するまで毎月自動で請求されます: {price}',
    '오늘 결제하고, 해지할 때까지 해마다 자동으로 결제돼요: {price}':
        '本日お支払いいただき、解約するまで毎年自動で請求されます: {price}',
    '해지는 아래 ‘구독 관리와 해지’나 Google Play의 정기 결제에서 할 수 있어요.':
        '解約は下の「サブスクリプションの管理と解約」またはGoogle Playの定期購入から行えます。',
    '해지는 아래 ‘구독 관리와 해지’나 App Store의 구독에서 할 수 있어요. 다음 결제 24시간 전까지 해지해 주세요.':
        '解約は下の「サブスクリプションの管理と解約」またはApp Storeのサブスクリプションから行えます。次の請求の24時間前までに解約してください。',
    '이용권이 없어서 기본 문구로 알려 드려요.': 'パスがないため、標準の文面でお知らせします。',
    '이용권이 없어서 새로 가져오지 않아요. 이미 가져온 일정은 그대로 있어요.':
        'パスがないため、新しい取り込みは行いません。取り込み済みの予定はそのまま残ります。',
    '탈퇴해도 스토어 구독은 해지되지 않아요. Daily 프리미엄의 ‘구독 관리와 해지’에서 먼저 해지해 주세요.':
        '退会してもストアのサブスクリプションは解約されません。先にDailyプレミアムの「サブスクリプションの管理と解約」から解約してください。',
    '판매 기간이 바뀌었어요. 화면을 다시 열어 주세요.': '販売期間が変わりました。画面を開き直してください。',
    '결제를 시작하지 못했어요. 잠시 후 다시 시도해 주세요.': 'お支払いを開始できませんでした。しばらくしてからもう一度お試しください。',
    '구매를 복원하지 못했어요. 잠시 후 다시 시도해 주세요.': '購入を復元できませんでした。しばらくしてからもう一度お試しください。',
    '복원할 구매가 없어요.': '復元できる購入がありません。',
    '구매를 확인했어요.': '購入を確認しました。',
    '결제 승인을 기다리고 있어요. 승인되면 자동으로 적용돼요.': 'お支払いの承認を待っています。承認されると自動で適用されます。',
    '결제를 마치지 못했어요. 결제됐다면 구매 복원을 눌러 주세요.':
        'お支払いが完了しませんでした。請求された場合は「購入を復元」を押してください。',
    '다른 Daily 계정에 연결된 구매예요. 그 계정으로 로그인해 주세요.':
        '別のDailyアカウントに紐づいた購入です。そのアカウントでログインしてください。',
    '구매를 확인하지 못했어요. 앱을 다시 켜도 그대로면 버그 제보로 알려 주세요.':
        '購入を確認できませんでした。アプリを再起動しても変わらない場合は、バグ報告でお知らせください。',
    '결제는 됐지만 아직 확인하지 못했어요. 다시 결제하지 말고 ‘결제 다시 확인’을 눌러 주세요.':
        'お支払いは完了しましたが、まだ確認できていません。再度支払わずに「支払いを再確認」を押してください。',
    '저녁 브리핑': '夜のブリーフィング',
    '매일 정한 시간에 내일 일정을 알려줘요.': '毎日決めた時刻に明日の予定をお知らせします。',
    '저녁 브리핑 시간': '夜のブリーフィング時刻',
    '내일의 일정': '明日の予定',
    '내일 등록된 일정이 없어요.': '明日の予定はありません。',
    'AI 일정 정리': 'AIによる予定のまとめ',
    'Daily 비서': 'Dailyアシスタント',
    '안 읽은 정리 있음': '未読のまとめあり',
    '아직 받은 정리가 없어요.': 'まだまとめは届いていません。',
    '다음 정리는 {time}에 와요.': '次のまとめは{time}に届きます。',
    '알림 설정에서 브리핑을 켜면 여기에 모여요.': '通知設定でブリーフィングをオンにすると、ここに集まります。',
    'AI 일정 정리가 꺼져 있어요.': 'AIによる予定のまとめはオフです。',
    '알림 설정 열기': '通知設定を開く',
    '브리핑을 AI가 읽기 쉬운 문장으로 써 줘요.': 'ブリーフィングをAIが読みやすい文章で書きます。',
    'AI 일정 정리를 켤까요?': 'AIによる予定のまとめをオンにしますか？',
    '브리핑 문장을 만들려고 일정을 Daily 서버를 거쳐 Google Gemini로 보내요.':
        'ブリーフィングの文章を作るため、予定をDailyのサーバー経由でGoogle Geminiに送信します。',
    '보내요': '送信するもの',
    '일정 제목과 날짜·시각, 지난 7일의 밀린 마감. 제목은 적힌 그대로 보내요.':
        '予定のタイトルと日付・時刻、過去7日間の未完了の締切。タイトルは入力したまま送信します。',
    '이것도 포함돼요': '次の予定も含まれます',
    'LMS나 다른 캘린더에서 가져온 일정, 달력에서 숨긴 분류의 일정':
        'LMSやほかのカレンダーから取り込んだ予定、カレンダーで非表示にしたカテゴリの予定',
    '보내지 않아요': '送信しないもの',
    '메모, 장소, 링크': 'メモ、場所、リンク',
    '보관': '保管',
    'Google이 오남용을 막으려고 55일 동안 보관하고, 해외에 저장될 수 있어요. 제품 개선에는 쓰지 않아요.':
        'Googleが不正利用を防ぐために55日間保管し、国外に保存されることがあります。製品の改善には使われません。',
    '켜지 않아도 브리핑은 기본 문구로 받을 수 있어요. Google 로그인이 필요하고, 언제든 끌 수 있어요.':
        'オンにしなくても、ブリーフィングは通常の文章で届きます。Googleへのログインが必要で、いつでもオフにできます。',
    '개인정보 처리방침 보기': 'プライバシーポリシーを見る',
    '만 18세 이상이에요': '18歳以上です',
    '동의하고 켜기': '同意してオンにする',
    '브리핑 알림 예약을 바꾸지 못했어요. 알림 권한을 확인한 뒤 다시 시도해 주세요.':
        'ブリーフィング通知の予約を変更できませんでした。通知の権限を確認してからもう一度お試しください。',
    '아침 브리핑 시간': '朝のブリーフィング時刻',
    '브리핑을 받을 시간': 'ブリーフィングを受け取る時刻',
    'D-day 알림 직접 입력': 'D-day通知を直接入力',
    'LMS 과제 마감 알림': 'LMS課題の締切通知',
    '과제 마감 알림': '課題の締切通知',
    'Daily에서 완료한 과제는 알리지 않아요.': 'Dailyで完了にした課題は通知しません。',
    '마감 몇 시간 전부터': '締切の何時間前から',
    '알림 간격': '通知の間隔',
    '알림 횟수': '通知の回数',
    '마감 {h}시간 전': '締切{h}時間前',
    '줄이기': '減らす',
    '늘리기': '増やす',
    '며칠 전에 알릴까요? 예: 7': '何日前に通知しますか？例：7',
    '{min}~{max} 사이의 숫자를 입력해 주세요': '{min}〜{max}の数値を入力してください',
    '앱 잠금 PIN 설정': 'アプリロックPINを設定',
    '잠금 방식': 'ロック方式',
    '버전 {version} · 두 번 눌러 GitHub 열기': 'バージョン {version} · 2回押してGitHubを開く',
    '이름': '名前',
    '색상': '色',
    '"{category}" 분류를 삭제할까요?': '「{category}」カテゴリを削除しますか？',
    '분류의 일정을 처리하지 못해 분류를 남겼어요. 다시 시도해 주세요.':
        'カテゴリの予定を処理できなかったため、カテゴリを残しました。もう一度お試しください。',
    '일정 {count}개를 삭제할까요? 삭제한 일정은 되돌릴 수 없어요.':
        '予定{count}件を削除しますか？削除した予定は元に戻せません。',
    '"{category}" 분류에 일정 {count}개가 있어요. 일정을 어떻게 할까요?':
        '「{category}」カテゴリに予定が{count}件あります。予定をどうしますか？',
    '다른 분류로 옮기기': '別のカテゴリに移動',
    '일정도 모두 삭제': '予定もすべて削除',
    '옮길 분류': '移動先のカテゴリ',
    'LMS 일정 {count}개는 지울 수 없어서 그대로 남겨요.': 'LMSの予定{count}件は削除できないため、そのまま残します。',
    'LMS 일정 {count}개는 지울 수 없어서 선택한 분류로 옮겨요.':
        'LMSの予定{count}件は削除できないため、選択した分類に移動します。',
    '닫기': '閉じる',
    '입력한 내용을 버릴까요?': '入力した内容を破棄しますか？',
    '저장하지 않고 닫으면 입력한 내용이 사라져요.': '保存せずに閉じると、入力した内容が失われます。',
    '계속 편집': '編集を続ける',
    '버리기': '破棄',
    '빨강': '赤',
    '초록': '緑',
    '파랑': '青',
    '검색/필터': '検索／フィルタ',
    '반복 종료': '繰り返し終了',
    '종료 없음': '終了なし',
    '날짜 정하기': '日付を指定',
    '횟수 정하기': '回数を指定',
    '반복 간격': '繰り返し間隔',
    '몇 {unit}마다 반복할까요?': '何{unit}ごとに繰り返しますか？',
    '반복 간격 단위: 일': '日',
    '반복 간격 단위: 주': '週',
    '반복 간격 단위: 개월': 'か月',
    '반복 간격 단위: 년': '年',
    '반복 간격 단위: 번': '回',
    '반복 횟수': '繰り返し回数',
    '몇 회 반복할까요?': '何回繰り返しますか？',
    '제목을 입력해야 일정을 저장할 수 있어요.': '予定を保存するにはタイトルを入力してください。',
    '종료일은 시작일과 같거나 이후여야 해요.': '終了日は開始日以降にしてください。',
    '종료 시간은 시작 시간보다 늦어야 해요.': '終了時刻は開始時刻より後にしてください。',
    '반복 간격은 1 이상이어야 해요.': '繰り返し間隔は1以上にしてください。',
    '반복 일정에는 아직 알람을 쓸 수 없어요.': '繰り返しの予定ではまだアラームを使えません。',
    '알람 지원 상태를 확인하고 있어요.': 'アラーム対応状況を確認しています。',
    '이 기기에서는 일정 알람을 쓸 수 없어요.': 'この端末では予定アラームを利用できません。',
    '시스템 설정에서 Daily의 알람 권한을 허용해 주세요.': 'システム設定でDailyのアラーム権限を許可してください。',
    '반복 일정 수정': '繰り返し予定を編集',
    '반복 일정 이동': '繰り返し予定を移動',
    '어떤 일정을 이동할까요?': 'どの予定を移動しますか？',
    '반복 일정 삭제': '繰り返し予定を削除',
    '일정 삭제': '予定を削除',
    '"{title}" 일정을 삭제할까요?': '「{title}」を削除しますか？',
    '어떤 일정을 수정할까요?': 'どの予定を編集しますか？',
    '어떤 일정을 삭제할까요?': 'どの予定を削除しますか？',
    '이 일정만': 'この予定のみ',
    '이 일정과 이후 일정': 'この予定とこれ以降の予定',
    '전체 반복': 'すべての予定',
    '전체 삭제': 'すべて削除',
    '일정을 옮기는 중': '予定を読み込み中',
    '{count}개 캘린더 가져오기': '{count}個のカレンダーを読み込む',
    '가져올 수 있는 {provider}가 없어요.': '読み込める{provider}がありません。',
    '가져오기를 마쳤어요. {imported}개를 추가했고, {skipped}개는 이미 있어 건너뛰었어요. {failed}개는 가져오지 못했어요.':
        '読み込みが完了しました。{imported}件を追加し、{skipped}件は重複のためスキップしました。{failed}件は読み込めませんでした。',
    '읽지 못한 캘린더: {names}. 다시 가져오면 빠진 일정만 추가해요.':
        '読み込めなかったカレンダー: {names}。もう一度読み込むと、足りない予定だけを追加します。',
    '일정 {count}개는 반복을 가져오지 못해 한 번만 추가했어요.':
        '予定{count}件は繰り返しを読み込めなかったため、1回だけ追加しました。',
    '캘린더 가져오기가 취소됐어요.': 'カレンダーの読み込みがキャンセルされました。',
    '캘린더 권한 요청이 진행 중이에요.': 'カレンダーの権限をリクエスト中です。',
    '캘린더 가져오기를 시작하지 못했어요.': 'カレンダーの読み込みを開始できませんでした。',
    '캘린더 권한이나 연결 상태를 확인해 주세요.': 'カレンダーの権限または接続状態を確認してください。',
    '가져올 캘린더를 선택해 주세요.': '読み込むカレンダーを選択してください。',
    '설정에서 Daily의 캘린더 전체 접근을 허용해 주세요.': '設定でDailyにカレンダーへのフルアクセスを許可してください。',
    'Google 계정으로 로그인해 주세요.': 'Googleアカウントでログインしてください。',
    'Google 캘린더가 응답하지 않아요. 인터넷 연결을 확인하고 다시 시도해 주세요.':
        'Googleカレンダーが応答していません。インターネット接続を確認して、もう一度お試しください。',
    'Google 캘린더에서 받은 정보를 읽지 못했어요. 다시 시도해 주세요.':
        'Googleカレンダーから受け取った情報を読み取れませんでした。もう一度お試しください。',
    '{title} 불러오기': '{title}を読み込む',
    '잠겨 있어요.': 'ロックされています。',
    'PIN 입력': 'PINを入力',
    'PIN으로 잠금 풀기': 'PINでロック解除',
    '기기의 Face ID, Touch ID, 암호로 확인해요.': 'Face ID、Touch ID、または端末のパスコードで確認します。',
    '기기 잠금으로 풀기': '端末のロックで解除',
    '보안 저장소를 확인하지 못했어요. 다시 입력해 주세요.': 'セキュアストレージを確認できませんでした。もう一度入力してください。',
    'PIN 설정을 저장하지 못했어요. 다시 입력해 주세요.': 'PINの設定を保存できませんでした。もう一度入力してください。',
    'PIN이 일치하지 않아요.': 'PINが一致しません。',
    'Daily 잠금을 풀려면 본인 확인이 필요해요.': 'Dailyのロックを解除するには本人確認が必要です。',
    '기기 잠금 확인을 완료하지 못했어요.': '端末のロック確認を完了できませんでした。',
    'PIN 재설정': 'PINの再設定',
    '4자리 이상의 새 PIN을 입력해 주세요.': '4桁以上の新しいPINを入力してください。',
    'PIN을 한 번 더 입력해 주세요.': 'PINをもう一度入力してください。',
    '저장된 PIN을 읽지 못했어요. 본인 확인 후 새 PIN을 설정해 주세요.':
        '保存されたPINを読み取れませんでした。本人確認のあと、新しいPINを設定してください。',
    '기기 잠금으로 확인': '端末のロックで確認',
    'Google 계정으로 확인': 'Googleアカウントで確認',
    'Apple 계정으로 확인': 'Appleアカウントで確認',
    'Daily PIN을 다시 설정하려면 본인 확인이 필요해요.': 'Daily PINを再設定するには本人確認が必要です。',
    '연결된 계정으로 확인하지 못했어요.': '連携したアカウントで確認できませんでした。',
    '생체인식을 완료하지 못했어요. PIN을 입력해 주세요.': '生体認証を完了できませんでした。PINを入力してください。',
    '일정이 없어요.': '予定がありません。',
    '시작 시각 · 중지 또는 10분 후 다시 알림': '開始時刻・停止または10分後に再通知',
    '{time} · 중지 또는 10분 후 다시 알림': '{time}・停止または10分後に再通知',
    'Apple 로그인 창을 여는 중이에요.': 'Appleサインインを開いています。',
    'Apple 로그인을 취소했어요.': 'Appleサインインをキャンセルしました。',
    'Apple 로그인을 마쳤어요.': 'Appleサインインが完了しました。',
    'Apple 로그인을 마쳤어요. 연결된 Google Drive 동기화를 복원했어요.':
        'Appleサインインが完了し、連携済みのGoogle Drive同期を復元しました。',
    'Apple 연동을 해지했어요.': 'Apple連携を解除しました。',
    'Google 로그인 창을 여는 중이에요.': 'Googleログインを開いています。',
    'Google Drive 연결을 취소했어요. 다시 연결할 수 있어요.':
        'Google Drive接続をキャンセルしました。もう一度接続できます。',
    '앱을 벗어난 동안 화면만 가리고, 돌아오면 자동으로 해제해요.': 'アプリを離れている間だけ画面を隠し、戻ると自動解除します。',
    'Daily 전용 PIN으로 잠그고, 생체인식을 함께 쓸 수도 있어요.': 'Daily専用PINでロックし、生体認証も任意で利用できます。',
    'Touch ID, Apple Watch 또는 암호로 확인해요.':
        'Touch ID、Apple Watch、またはパスワードで確認します。',
    '생체인식 또는 기기 잠금으로 확인해요.': '生体認証または端末のロックで確認します。',
    '기기의 Face ID, Touch ID 또는 기기 비밀번호로 확인해요.':
        'Face ID、Touch ID、または端末のパスコードで確認します。',
    '일정 알림, 아침 브리핑, D-day 알림': '予定通知、朝のブリーフィング、D-day通知',
    'Apple, Google, 동기화 및 계정 관리': 'Apple、Google、同期、アカウント管理',
    '월 달력의 각 날짜에 음력 날짜를 함께 표시해요.': '月間カレンダーの各日に旧暦の日付も表示します。',
    '위아래 스크롤에서는 월 경계가 분명하지 않아 쓸 수 없어요.': '上下スクロールでは月の境目が分かりにくくなるため、使えません。',
    '월간 달력의 첫 주와 마지막 주에 이전·다음 달 날짜를 표시해요.': '月間カレンダーの最初と最後の週に前後の月を表示します。',
    '앱을 다시 열 때 본인인지 확인해요.': 'アプリを開き直すときに、ご本人か確認します。',
    'Apple 캘린더 또는 Google 캘린더에서 가져와요.': 'AppleカレンダーまたはGoogleカレンダーから読み込みます。',
    'Samsung 캘린더 또는 Google 캘린더에서 가져와요.': 'SamsungカレンダーまたはGoogleカレンダーから読み込みます。',
    '달력과 일정 목록에 D-day를 함께 보여 줘요.': 'カレンダーと予定一覧にD-dayを表示します。',
    '매일 정한 시간에 오늘 일정을 알려줘요.': '毎日指定した時刻に今日の予定をお知らせします。',
    'GitHub 페이지를 열지 못했어요.': 'GitHubのページを開けませんでした。',
    '잠금 방식을 바꿀까요?': 'ロック方式を変更しますか？',
    '0 이상의 숫자를 입력해 주세요.': '0以上の数値を入力してください。',
    '{count} 이상의 숫자를 입력해 주세요.': '{count}以上の数値を入力してください。',
    '{count} 이하의 숫자를 입력해 주세요.': '{count}以下の数値を入力してください。',
    'PIN이 더 길면 이어서 입력하고, 틀렸으면 지우고 다시 입력해 주세요.':
        'PINがもっと長い場合は続けて入力し、間違えた場合は消してから入力し直してください。',
    'Touch ID 또는 Apple Watch로 Daily PIN 잠금을 풀어요.':
        'Touch IDまたはApple WatchでDaily PINのロックを解除します。',
    '생체인식으로 Daily PIN 잠금을 풀어요.': '生体認証でDaily PINのロックを解除します。',
    '시스템 알림 설정을 열지 못했어요. 기기 설정에서 Daily 알림을 허용해 주세요.':
        '通知設定を開けません。OS設定でDailyの通知を許可してください。',
    'Android에서는 시스템 설정 > 앱 > Daily > 알림에서 허용을 켜 주세요.':
        'Androidでは、設定 > アプリ > Daily > 通知で許可をオンにしてください。',
    '종일 일정은 설정의 종일 알림 시간에 맞춰 알려 드려요.': '終日予定は設定の終日通知時刻に合わせてお知らせします。',
    '켜면 알림 권한을 묻고, 시작할 때 소리로 알려요.': 'オンにすると通知の権限を確認し、開始時に音でお知らせします。',
    '켜면 알람 권한을 묻고, 시작할 때 알림 대신 알람이 울려요.':
        'オンにするとアラーム権限を確認し、開始時に通知の代わりにアラームが鳴ります。',
    '선택한 시각에 소리로 알려요. 나중에 다시 울리게 할 수도 있어요.':
        '選択した時刻に音でお知らせします。後でもう一度鳴らすこともできます。',
    '시작할 때 소리로 알려요. 나중에 다시 울리게 할 수도 있어요.': '開始時に音でお知らせします。後でもう一度鳴らすこともできます。',
    '선택한 시각에 시스템 알람이 울려요.': '選択した時刻にシステムアラームが鳴ります。',
    '시작할 때 알림 대신 알람이 울려요.': '開始時に通知の代わりにアラームが鳴ります。',
    'Google Drive에 연결했어요.': 'Google Driveに接続しました。',
    'Google Drive와 동기화 중 · 저장된 일정을 쓸 수 있어요.':
        'Google Driveと同期中・保存済みの予定は利用できます。',
    'Google Drive의 복원 정보를 확인하지 못했어요. 연결을 확인하고 다시 시도해 주세요.':
        'Google Driveの復元情報を確認できませんでした。接続を確認して、もう一度お試しください。',
    '데이터를 업데이트하지 못했어요. 기존 데이터는 그대로예요.': 'データを更新できませんでした。既存のデータはそのままです。',
    '중단된 데이터 업데이트를 확인해야 해요. 기존 파일은 그대로 두었어요.':
        '中断されたデータ更新の確認が必要です。既存のファイルはそのまま残しています。',
    '업데이트를 완료하지 못했어요.': '更新を完了できませんでした。',
    '일정 변경은 저장했어요. 알림이나 다른 기기 반영을 일부 마치지 못했어요.':
        '予定の変更は保存しました。通知や同期の一部が完了しませんでした。',
    'Apple 로그인은 iPhone, iPad, macOS에서 쓸 수 있어요.':
        'AppleサインインはiPhone、iPad、macOSで使えます。',
    '이 기기에서는 Apple 로그인을 쓸 수 없어요. Apple ID 설정과 앱 권한을 확인해 주세요.':
        'この端末ではAppleサインインを使えません。Apple IDの設定とアプリの権限を確認してください。',
    'Apple 로그인 정보에 계정이 없어요. 다시 시도해 주세요.':
        'Appleサインインの情報にアカウントがありません。もう一度お試しください。',
    '이 기기에서는 Apple 로그인을 쓸 수 없어요. OS 버전과 Apple ID 설정을 확인해 주세요.':
        'この端末ではAppleサインインを使えません。OSのバージョンとApple IDの設定を確認してください。',
    'Apple 로그인에 실패했어요. Apple ID 상태와 인터넷 연결을 확인해 주세요.':
        'Appleサインインに失敗しました。Apple IDの状態とインターネット接続を確認してください。',
    'Apple 로그인 결과가 올바르지 않아요. 다시 시도해 주세요.':
        'Appleサインインの結果が正しくありません。もう一度お試しください。',
    'Apple 로그인을 마치지 못했어요. 다시 시도해 주세요.': 'Appleサインインを終えられませんでした。もう一度お試しください。',
    '지금은 Apple 로그인 창을 열 수 없어요. 앱을 다시 열고 시도해 주세요.':
        '今はAppleサインインを開けません。アプリを開き直してもう一度お試しください。',
    'Apple 로그인 정보를 처리하지 못했어요. 다시 시도해 주세요.':
        'Appleサインインの情報を処理できませんでした。もう一度お試しください。',
    'Apple로 로그인하지 못했어요. 잠시 후 다시 시도하거나 Google로 계속해 주세요.':
        'Appleでログインできませんでした。しばらくしてからもう一度試すか、Googleで続けてください。',
    'Apple 로그인을 완료하지 못했어요. 다시 시도해 주세요.': 'Appleサインインを完了できませんでした。もう一度お試しください。',
    '처리하지 못했어요. 잠시 후 다시 시도해 주세요.': '処理できませんでした。しばらくしてからもう一度お試しください。',
    '아침 브리핑 알림 예약을 바꾸지 못했어요. 알림 권한을 확인한 뒤 다시 시도해 주세요.':
        '朝のブリーフィング通知を更新できませんでした。通知の許可を確認してから再試行してください。',
    '네트워크 연결을 확인한 뒤 다시 시도해 주세요.': 'ネットワーク接続を確認して再試行してください。',
    'Google Drive 연결이 끊겼어요. 다시 연결해 주세요.':
        'Google Driveとの接続が切れました。もう一度接続してください。',
    'Google Drive 권한이 부족해요. 다시 연결해서 권한을 허용해 주세요.':
        'Google Driveの権限が足りません。もう一度接続して、権限を許可してください。',
    'Google Drive 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.':
        'Google Driveへのリクエストが多すぎます。しばらくしてからもう一度お試しください。',
    'Google Drive가 잠시 불안정해요. 잠시 후 다시 시도해 주세요.':
        'Google Driveの応答が不安定です。しばらくしてから再試行してください。',
    'PIN은 4자리 이상이어야 해요.': 'PINは4桁以上にしてください。',
    'PIN이 일치하지 않아요. 다시 입력해 주세요.': 'PINが一致しません。もう一度入力してください。',
    '마지막 동기화: {time}': '最終同期：{time}',
    '새 일정에 알림을 자동으로 추가하지 않아요.': '新しい予定に通知を自動追加しません。',
    'Apple 캘린더': 'Appleカレンダー',
    'Samsung 캘린더': 'Samsungカレンダー',
    '지도에서 열기': '地図で開く',
    '선택한 지도 서비스의 웹사이트가 기본 브라우저에서 열려요.': '選んだ地図サービスのウェブサイトが既定のブラウザーで開きます。',
    '카카오맵': 'カカオマップ',
    '네이버지도': 'NAVERマップ',
    'Apple 지도': 'Appleマップ',
    '내 캘린더': 'マイカレンダー',
    '제목 없음': 'タイトルなし',
    'Google 로그인이 이미 진행 중이에요.': 'Googleログインはすでに進行中です。',
    'Google 로그인 창을 열지 못했어요. 다시 시도해 주세요.': 'Googleログイン画面を開けませんでした。もう一度お試しください。',
    'Google 캘린더': 'Googleカレンダー',
    '공휴일': '祝日',
    '신정': '元日',
    '삼일절': '三一節',
    '노동절': '労働節',
    '어린이날': 'こどもの日',
    '현충일': '顕忠日',
    '제헌절': '制憲節',
    '광복절': '光復節',
    '개천절': '開天節',
    '한글날': 'ハングルの日',
    '성탄절': 'クリスマス',
    '설날 연휴': '旧正月連休',
    '설날': '旧正月',
    '부처님 오신 날': '釈迦誕生日',
    '추석 연휴': '秋夕連休',
    '추석': '秋夕',
    '대체공휴일': '振替休日',
    '반복 없음': '繰り返さない',
    '매일': '毎日',
    '매주': '毎週',
    '매월': '毎月',
    '매년': '毎年',
    '반복 종료일': '繰り返し終了日',
    '{count}회': '{count}回',
    '{count}일마다': '{count}日ごと',
    '{count}주마다': '{count}週ごと',
    '{count}개월마다': '{count}か月ごと',
    '{count}년마다': '{count}年ごと',
    '{count}번마다': '{count}回ごと',
    'Daily 개선 참여': 'Dailyの改善に協力',
    '연결된 계정, Google Drive 백업, 이 기기의 일정과 설정이 모두 지워져요. 되돌릴 수 없어요.':
        '連携したアカウント、Google Driveのバックアップ、この端末の予定と設定がすべて削除されます。元に戻せません。',
    'Daily를 어떻게\n시작할까요?': 'Dailyをどのように\n始めますか？',
    'Google 계정 연결을 해제할까요? Google Drive 백업은 그대로 두거나 함께 삭제할 수 있어요.':
        'Googleアカウントの連携を解除しますか？Google Driveのバックアップは保持または削除できます。',
    '학교 LMS에서 가져온 일정, 대학 설정, 시간표 화면, 일정 템플릿은 같은 계정을 다시 연결할 때까지 보이지 않아요. 지워지지는 않아요.':
        '学校のLMSから取り込んだ予定、大学の設定、時間割の画面、予定テンプレートは、同じアカウントをもう一度連携するまで表示されません。削除はされません。',
    '이 기기에 보관 중인 시간표가 있어요. 전에 연결한 Google 계정을 다시 연결하면 보여요.':
        'この端末に時間割が保管されています。以前連携していたGoogleアカウントをもう一度連携すると表示されます。',
    'Google 연결은 앱 전용 Drive 저장 공간의 백업과 동기화, 버그 제보의 연락처, 오류 보고의 계정 확인에 써요. 일반 Drive 파일은 읽거나 바꾸지 않아요.':
        'Google連携は、アプリ専用のDrive保存領域でのバックアップと同期、不具合報告の連絡先、エラー報告のアカウント確認に使います。通常のDriveファイルは読み取りも変更もしません。',
    'Google 연결은 앱 전용 Drive 저장 공간의 백업과 동기화, Google 캘린더 가져오기, 버그 제보의 연락처, 오류 보고의 계정 확인에 써요. 일반 Drive 파일은 읽거나 바꾸지 않아요.':
        'Google連携は、アプリ専用のDrive保存領域でのバックアップと同期、Googleカレンダーの読み込み、不具合報告の連絡先、エラー報告のアカウント確認に使います。通常のDriveファイルは読み取りも変更もしません。',
    'Siri 단축어 추가하기': 'Siriショートカットを追加',
    'Siri나 단축어로 Daily 작업을 하면 날짜별 기록이 여기에 보여요.':
        'SiriやショートカットでDailyの操作をすると、日付ごとにここに表示されます。',
    'Siri와 Daily': 'SiriとDaily',
    '{month} · 일정 {count}개': '{month}・予定{count}件',
    '가져올 캘린더를 선택하면 일정과 기존 분류 색상을 Daily에 복사해요.':
        '読み込むカレンダーを選ぶと、予定と既存のカテゴリの色をDailyにコピーします。',
    '개인정보 및 잠금': 'プライバシーとロック',
    '기타': 'その他',
    'Google 계정을 연결해야 일정이 백업되고 다른 기기에서도 똑같이 보여요. 계정 없이 이 기기에서만 시작할 수도 있어요.':
        'Googleアカウントを連携すると、予定がバックアップされ、ほかの端末でも同じように表示されます。アカウントなしでこの端末だけで始めることもできます。',
    'Google Drive에 연결돼 있지 않아 지금 일정은 백업되지 않아요. 로그아웃하면 이 기기의 일정과 설정이 지워지고, 백업하지 않은 내용은 되돌릴 수 없어요.':
        'Google Driveに連携していないため、今の予定はバックアップされません。ログアウトするとこの端末の予定と設定が削除され、バックアップしていない内容は元に戻せません。',
    "일정을 남기려면 먼저 Google 계정을 연결해 백업하거나, 로그아웃 대신 'Apple 연동 해지'를 눌러 주세요.":
        '予定を残すには、先にGoogleアカウントを連携してバックアップするか、ログアウトの代わりに「Apple連携を解除」を選んでください。',
    '권한 설정을 마치지 못했어요. 나중에 설정에서 다시 시도할 수 있어요.': '権限設定を完了できませんでした。後で設定から再試行できます。',
    '권한은 나중에 설정에서 다시 요청하거나 바꿀 수 있어요.': '権限は後で設定から再度要求または変更できます。',
    '기록부터 완료까지': '記録から完了まで',
    '나중에': '後で',
    'Daily를 더 좋게 만드는 데\n참여할까요?': 'Dailyをより良くするために\n参加しますか？',
    '동의하면 사용 흐름과 성능 문제를 익명으로 살펴봐요. 더 빠르고 안정적인 Daily를 만드는 데 써요.':
        '同意いただくと、利用の流れと性能の問題を匿名で確認します。Dailyをより速く安定させるために使います。',
    '마지막 단계': '最後のステップ',
    '말 한마디로\n일정을 관리하세요.': '声だけで\n予定を管理しましょう。',
    '버전 정보, GitHub, 버그 제보를 확인해요.': 'バージョン情報、GitHub、バグ報告を確認します。',
    '분류 설정': 'カテゴリ設定',
    '사용 흐름': '利用フロー',
    '색상, 표시 여부, 일정 정렬 순서를 관리해요.': '色、表示状態、予定の並び順を管理します。',
    '선택을 저장하지 못했어요. 다시 시도해 주세요.': '選択を保存できませんでした。もう一度お試しください。',
    '성능 개선': '性能改善',
    '시그널 단축어를 추가하면 Siri에게 일정을 묻거나 추가하고 수정할 수 있어요.':
        'Signalショートカットを追加すると、Siriで予定の確認・追加・編集ができます。',
    '시작 전 알림과 브리핑': '開始前の通知とブリーフィング',
    '아직 Google Drive에 백업되지 않은 변경이 있을 수 있어요. 그래도 이 기기의 데이터를 삭제하고 로그아웃할까요?':
        'Google Driveにまだバックアップされていない変更がある可能性があります。それでもこの端末のデータを削除してログアウトしますか？',
    '알림 및 알람 허용': '通知とアラームを許可',
    '알림과 알람을\n준비할까요?': '通知とアラームを\n設定しますか？',
    '앱 정보 및 지원': 'アプリ情報とサポート',
    '언어, 테마, 글자 크기와 달력 표시 방식을 정해요.': '言語、テーマ、文字サイズ、カレンダーの表示方法を設定します。',
    '연락처 보호': '連絡先の保護',
    '예: “시리야 시그널, 내일 오전 9시에 헬스장 일정 추가해줘.”':
        '例：「Siri、Signal、明日の午前9時にジムの予定を追加して。」',
    '오늘을 더\n가볍게 정리하세요.': '今日をもっと\n軽やかに整えましょう。',
    '오류 종류와 걸리는 시간': 'エラーの種類と所要時間',
    '월간, 주간, 일간 보기': '月・週・日表示',
    '이 기기의 모든 일정과 설정을 삭제하고 시작 화면으로 돌아가요.': 'この端末のすべての予定と設定を削除し、開始画面に戻ります。',
    '이 기기의 일정, 설정, 로그인 정보를 삭제하고 시작 화면으로 돌아가요. Google Drive 백업은 삭제하지 않아요.':
        'この端末の予定、設定、ログイン情報を削除して開始画面に戻ります。Google Driveのバックアップは削除しません。',
    '익명 분석 데이터와 앱 잠금을 관리해요.': '匿名分析データとアプリロックを管理します。',
    '익명 분석 허용': '匿名分析を許可',
    '이 분석에는 일정 내용, 검색어, 계정 정보, 위치, 광고 식별자를 넣지 않아요. 언제든 설정에서 바꿀 수 있어요.':
        'この分析には、予定内容、検索語、アカウント情報、位置情報、広告識別子は含まれません。設定からいつでも変更できます。',
    '일정 알림': '予定の通知',
    '일정 알림과 아침 브리핑을 받으려면 알림 권한이 필요해요. 지원되는 기기에서는 일정별 알람도 쓸 수 있어요.':
        '予定通知と朝のブリーフィングには通知権限が必要です。対応端末では予定ごとのアラームも利用できます。',
    '일정과 할 일': '予定とTodo',
    '일정과 할 일을 한곳에서 보고, 필요한 순간에만 알림을 받으세요.': '予定とTodoを一か所で確認し、必要なときだけ通知を受け取れます。',
    '일정을 불러오지 못했어요. 다시 시도해 주세요.': '予定を読み込めませんでした。もう一度お試しください。',
    '지원 기기에서 선택 사용': '対応端末で任意に使用',
    '표시 옵션': '表示オプション',
    '필요한 순간 놓치지 않기': '必要な瞬間を逃さない',
    '한눈에 보는 일정': '予定をひと目で確認',
    '화면과 달력': '表示とカレンダー',
    '보기': '表示',
    '화면과 기능 사용': '画面と機能の利用',
    '저장된 정보로 다시 로그인': '保存した情報で再ログイン',
    '비밀번호 표시': 'パスワードを表示',
    '비밀번호 숨기기': 'パスワードを隠す',
    '제보 내용이 너무 길어요. 내용을 줄여 다시 시도해 주세요.': '報告内容が長すぎます。内容を短くしてもう一度お試しください。',
    '학교가 공개한 주관 학과 정보가 없어요.': '大学が主管学科の情報を公開していません。',
    '기존 분류가 없어요. 분류를 다시 선택해 주세요.': '以前のカテゴリがありません。カテゴリを選び直してください。',
    '대학교를 선택하세요.': '大学を選択してください。',
    '로그인 정보 저장·변경': 'ログイン情報の保存・変更',
    '마감': '締切',
    '비밀번호': 'パスワード',
    '선택한 학사 정보': '選択した学籍情報',
    '인제대학교': '仁済大学校',
    '홍익대학교': '弘益大学校',
    '우송대학교': '又松大学校',
    '선문대학교': '鮮文大学校',
    '대전대학교': '大田大学校',
    '인천가톨릭대학교': '仁川カトリック大学校',
    '이화여자대학교': '梨花女子大学校',
    '을지대학교': '乙支大学校',
    '한세대학교': '漢世大学校',
    '협성대학교': '協成大学校',
    '성결대학교': '聖潔大学校',
    '상지대학교': '尚志大学校',
    '남부대학교': '南部大学校',
    '강남대학교': '江南大学校',
    '배재대학교': '培材大学校',
    '서울대학교': 'ソウル大学校',
    '아주대학교': '亜洲大学校',
    '중앙대학교': '中央大学校',
    '세종대학교': '世宗大学校',
    '서경대학교': '西京大学校',
    '다빈치캠퍼스': 'ダヴィンチキャンパス',
    'Daily 완료 표시': 'Dailyで完了にする',
    '초기화': 'リセット',
    '추가': '追加',
    '대학 1개': '大学1校',
    '대학 {count}개': '大学{count}校',
    '단과대 정보가 없어 학과 이름으로 묶었어요': '学部の情報がないため、学科名でまとめました',
    '달력, 일정, 위젯, 아침 브리핑에 시각을 표시하는 방식을 정해요.':
        'カレンダー、予定、ウィジェット、朝のブリーフィングでの時刻の表示方式を設定します。',
    '이 기기 자동 로그인': 'この端末で自動ログイン',
    '이 기기 자동 로그인 설정': 'この端末の自動ログイン設定',
    '이 기기에 저장하고 자동 로그인하는 데 동의합니다.': 'この端末に保存して自動ログインすることに同意します。',
    '이 기기의 저장된 로그인 정보 삭제': 'この端末に保存されたログイン情報を削除',
    '이전 위젯 작업의 반복 일정을 찾지 못했어요. 새로 고친 위젯에서 다시 선택해 주세요.':
        '以前のウィジェット操作の繰り返し予定が見つかりませんでした。更新したウィジェットでもう一度選んでください。',
    '일정이 바뀌었어요. 다시 확인해 주세요.': '予定が変更されました。もう一度ご確認ください。',
    '자동 로그인을 잠시 멈췄어요. 비밀번호와 추가 확인 단계를 살펴본 뒤 ‘저장된 정보로 다시 로그인’을 누르거나 로그인 정보를 다시 저장해 주세요.':
        '自動ログインを一時停止しました。パスワードや追加認証を確認し、「保存した情報で再ログイン」を押すか、ログイン情報を保存し直してください。',
    '저장하고 연결': '保存して接続',
    '전체': 'すべて',
    '전체 학과': 'すべての学科',
    '전체 지역': 'すべての地域',
    '제목·마감·제출 상태는 학교에서 새로 가져와요. Daily의 메모·분류·알림·완료 표시는 따로 보관돼요.':
        'タイトル・締切・提出状態は学校から更新されます。Dailyのメモ・カテゴリ・通知・完了表示は別に保持されます。',
    '지역 선택': '地域を選択',
    '학과 선택': '学科を選択',
    '학과·전공 선택': '学科・専攻を選択',
    '기타·공통': 'その他・共通',
    '단과대·학과 선택': '学部・学科を選択',
    'Linux에서는 학교 LMS에 로그인할 수 없어요. 다른 기기에서 연결하면 일정이 동기화돼요.':
        'Linuxでは学校のLMSにログインできません。ほかの端末で接続すると、予定が同期されます。',
    '이 대학의 LMS 연결은 아직 지원하지 않아요.': 'この大学のLMS接続はまだ対応していません。',
    'Daily 계정 탈퇴가 끝났어요.': 'Dailyアカウントの退会が完了しました。',
    'Google Drive 계정 정보를 확인하지 못했어요.': 'Google Driveのアカウント情報を確認できませんでした。',
    'Google Drive 계정 정보를 확인하지 못했어요. 다시 연결해 주세요.':
        'Google Driveのアカウント情報を確認できませんでした。もう一度連携してください。',
    'Google Drive 계정이 바뀌었어요.': 'Google Driveのアカウントが変わりました。',
    'Google Drive 권한 승인이 끝나지 않았어요. 다시 연결해 주세요.':
        'Google Driveの権限の承認が完了していません。もう一度連携してください。',
    'Google Drive 권한 승인이 끝나지 않았어요. 승인 창을 닫았다면 다시 연결해 주세요.':
        'Google Driveの権限の承認が完了していません。承認画面を閉じた場合は、もう一度連携してください。',
    'Google Drive 권한을 확인하지 못했어요. 다시 연결해 주세요.':
        'Google Driveの権限を確認できませんでした。もう一度連携してください。',
    'Google Drive 저장 공간이 부족해요. 공간을 비운 뒤 다시 동기화해 주세요.':
        'Google Driveの空き容量が不足しています。空き容量を増やしてから、もう一度同期してください。',
    'Google Drive 동기화를 마치지 못했어요. 잠시 후 다시 시도해 주세요.':
        'Google Driveとの同期を完了できませんでした。しばらくしてから、もう一度お試しください。',
    'Google Drive 백업이 바뀌었어요. 다시 동기화해 주세요.':
        'Google Driveのバックアップが変わりました。もう一度同期してください。',
    'Google Drive 변경 확인 정보를 가져오지 못했어요.': 'Google Driveの変更確認情報を取得できませんでした。',
    'Google Drive 변경 확인 정보를 갱신하지 못했어요.': 'Google Driveの変更確認情報を更新できませんでした。',
    'Google Drive 설정 백업이 손상되었어요.': 'Google Driveの設定バックアップが破損しています。',
    'Google Drive 연결 결과를 확인하지 못했어요. 다시 시도해 주세요.':
        'Google Driveの連携結果を確認できませんでした。もう一度お試しください。',
    'Google Drive 연결 결과를 확인하지 못했어요. 이 창을 닫고 다시 시도해 주세요.':
        'Google Driveの連携結果を確認できませんでした。この画面を閉じて、もう一度お試しください。',
    'Google Drive 연결 설정이 아직 준비되지 않았어요.': 'Google Driveの連携設定がまだ準備できていません。',
    'Google Drive 연결 설정이 아직 준비되지 않았어요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        'Google Driveの連携設定がまだ準備できていません。アプリを更新してから、もう一度お試しください。',
    'Google Drive 연결 정보가 저장되어 있지 않아요. 다시 연결해 주세요.':
        'Google Driveの連携情報が保存されていません。もう一度連携してください。',
    'Google Drive 연결 정보를 확인하지 못했어요. 다시 연결해 주세요.':
        'Google Driveの連携情報を確認できませんでした。もう一度連携してください。',
    'Google Drive 연결 화면을 열지 못했어요. 앱을 다시 열고 연결 버튼을 눌러 주세요.':
        'Google Driveの連携画面を開けませんでした。アプリを開き直して、連携ボタンを押してください。',
    'Google Drive에 연결하지 못했어요. 다시 시도해 주세요.':
        'Google Driveに接続できませんでした。もう一度お試しください。',
    'Google Drive 연결을 마치지 못했어요. 다시 연결해 주세요.':
        'Google Driveの連携を完了できませんでした。もう一度連携してください。',
    'Google Drive 연결을 취소했어요.': 'Google Driveの連携をキャンセルしました。',
    'Google Drive 연결을 취소했어요. 이 창을 닫고 Daily로 돌아가 주세요.':
        'Google Driveの連携をキャンセルしました。この画面を閉じて、Dailyに戻ってください。',
    'Google Drive 연결이 끝나지 않았어요. 연결 창을 닫았다면 연결 버튼을 다시 눌러 주세요.':
        'Google Driveの連携が完了していません。画面を閉じた場合は、連携ボタンをもう一度押してください。',
    'Google Drive 연결이 너무 오래 걸렸어요.': 'Google Driveへの連携に時間がかかりすぎました。',
    'Google Drive 연결이 너무 오래 걸렸어요. 네트워크를 확인한 뒤 다시 시도해 주세요.':
        'Google Driveへの連携に時間がかかりすぎました。ネットワークを確認してから、もう一度お試しください。',
    'Google Drive 연결이 너무 오래 걸렸어요. 브라우저 창을 닫고 다시 시도해 주세요.':
        'Google Driveへの連携に時間がかかりすぎました。ブラウザを閉じて、もう一度お試しください。',
    'Google Drive 일정 백업이 손상되었어요.': 'Google Driveの予定バックアップが破損しています。',
    'Google Drive 파일의 변경 확인 정보를 받지 못했어요. 기존 데이터는 덮어쓰지 않았어요.':
        'Google Driveのファイルの変更確認情報を取得できませんでした。既存のデータは上書きしていません。',
    'Google Drive에 연결됐어요. 이 창을 닫고 Daily로 돌아가 주세요.':
        'Google Driveに連携しました。この画面を閉じて、Dailyに戻ってください。',
    'Google Drive에서 백업 파일을 찾지 못했어요. 다시 동기화해 주세요.':
        'Google Driveにバックアップファイルが見つかりませんでした。もう一度同期してください。',
    'Google 계정 상태를 준비하지 못했어요. 앱을 다시 열고 연결 버튼을 눌러 주세요.':
        'Googleアカウントの準備ができませんでした。アプリを開き直して、連携ボタンを押してください。',
    'Google 계정 연결이 취소됐거나 계정이 바뀌었어요.': 'Googleアカウントの連携がキャンセルされたか、アカウントが変わりました。',
    'Google 계정 이메일을 확인하지 못했어요.': 'Googleアカウントのメールアドレスを確認できませんでした。',
    'Google 계정 정보를 볼 권한이 없어요. 다시 연결해 주세요.':
        'Googleアカウントの情報を見る権限がありません。もう一度連携してください。',
    'Google 계정 정보를 확인하지 못했어요. 다시 연결해 주세요.':
        'Googleアカウントの情報を確認できませんでした。もう一度連携してください。',
    'Google 계정 확인이 너무 오래 걸렸어요. 다시 시도해 주세요.':
        'Googleアカウントの確認に時間がかかりすぎました。もう一度お試しください。',
    'Google 계정이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.':
        'Googleアカウントが一時的に不安定です。しばらくしてから、もう一度お試しください。',
    'Google 로그아웃 기록을 저장하지 못했어요. 다시 시도해 주세요.':
        'Googleのログアウト記録を保存できませんでした。もう一度お試しください。',
    'Google 로그인 정보를 기기에 안전하게 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.':
        'Googleのログイン情報を端末に安全に保存できませんでした。アプリを更新してから、もう一度連携してください。',
    'Google 로그인 정보를 안전하게 저장하지 못했어요. 기기 보안 설정을 확인한 뒤 다시 시도해 주세요.':
        'Googleのログイン情報を安全に保存できませんでした。端末のセキュリティ設定を確認してから、もう一度お試しください。',
    'Google 로그인 창이 아직 열려 있어요. 창을 닫고 다시 시도해 주세요.':
        'Googleのログイン画面がまだ開いています。画面を閉じて、もう一度お試しください。',
    'Google 연동과 Drive 백업을 삭제했어요.': 'Googleとの連携とDriveのバックアップを削除しました。',
    'Google 연동을 해지했어요. Drive 백업은 그대로 있어요.':
        'Googleとの連携を解除しました。Driveのバックアップはそのまま残っています。',
    'Google 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.':
        'Googleへのリクエストが多すぎます。しばらくしてから、もう一度お試しください。',
    'LMS 일정의 계정 정보를 확인하지 못했어요.': 'LMSの予定のアカウント情報を確認できませんでした。',
    'iOS Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        'iOSのGoogle Drive連携の設定が合っていません。アプリを更新してから、もう一度お試しください。',
    'iOS에서 Google Drive 연결 설정이 아직 준비되지 않았어요. 지금은 이 기기에만 저장해서 쓸 수 있어요.':
        'iOSではGoogle Driveの連携設定がまだ準備できていません。今は、この端末にだけ保存して使えます。',
    'iOS에서 Google 로그인 정보를 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.':
        'iOSでGoogleのログイン情報を保存できませんでした。アプリを更新してから、もう一度連携してください。',
    'macOS에서 Google Drive 연결 설정이 아직 준비되지 않았어요. 지금은 이 기기에만 저장해서 쓸 수 있어요.':
        'macOSではGoogle Driveの連携設定がまだ準備できていません。今は、この端末にだけ保存して使えます。',
    'macOS에서 Google 로그인 정보를 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.':
        'macOSでGoogleのログイン情報を保存できませんでした。アプリを更新してから、もう一度連携してください。',
    '기기에 저장된 Google 계정의 Drive 권한을 확인하지 못했어요. 계정 상태를 확인한 뒤 다시 연결해 주세요.':
        '端末に保存されているGoogleアカウントのDrive権限を確認できませんでした。アカウントの状態を確認してから、もう一度連携してください。',
    '기기의 Google 설정 문제로 연결하지 못했어요. Google Play 서비스와 계정 상태를 확인해 주세요.':
        '端末のGoogle設定の問題で連携できませんでした。Google Play開発者サービスとアカウントの状態を確認してください。',
    '네트워크 연결이 느려서 마치지 못했어요. 연결을 확인한 뒤 다시 시도해 주세요.':
        'ネットワークが遅く、完了できませんでした。接続を確認してから、もう一度お試しください。',
    '다른 기기에 더 새로운 변경이 있어 일부 백업을 미뤘어요. 복원한 뒤 다시 백업해 주세요.':
        'ほかの端末に新しい変更があるため、一部のバックアップを見送りました。復元してから、もう一度バックアップしてください。',
    '동기화를 마치지 못했어요. 잠시 후 다시 시도해 주세요.': '同期を完了できませんでした。しばらくしてから、もう一度お試しください。',
    '동기화를 취소했어요.': '同期をキャンセルしました。',
    '동시에 변경된 설정이 있어요. 다시 동기화해 주세요.': '同時に変更された設定があります。もう一度同期してください。',
    '동시에 변경된 일정 템플릿이 있어요. 다시 동기화해 주세요.': '同時に変更された予定テンプレートがあります。もう一度同期してください。',
    '동시에 변경된 일정이 있어요. 다시 동기화해 주세요.': '同時に変更された予定があります。もう一度同期してください。',
    '동시에 변경된 잊모기가 있어요. 다시 동기화해 주세요.': '同時に変更された「イモギ」があります。もう一度同期してください。',
    '동시에 변경된 파일이 있어요. 다시 동기화해 주세요.': '同時に変更されたファイルがあります。もう一度同期してください。',
    '로그인한 Google 계정과 Drive 권한을 허용한 계정이 달라요. 같은 계정으로 다시 연결해 주세요.':
        'ログインしたGoogleアカウントと、Driveの権限を許可したアカウントが違います。同じアカウントで、もう一度連携してください。',
    '이 기기 데이터를 모두 지웠어요.': 'この端末のデータをすべて削除しました。',
    '아직 동기화되지 않은 변경이 남아 있어요. 다시 시도해 주세요.': 'まだ同期されていない変更があります。もう一度お試しください。',
    '아직 동기화되지 않은 일정 템플릿 변경이 남아 있어요. 다시 시도해 주세요.':
        'まだ同期されていない予定テンプレートの変更があります。もう一度お試しください。',
    '아직 동기화되지 않은 잊모기 변경이 남아 있어요. 다시 시도해 주세요.':
        'まだ同期されていない「イモギ」の変更があります。もう一度お試しください。',
    '아직 합쳐지지 않은 설정 변경이 남아 있어요. 복원한 뒤 다시 백업해 주세요.':
        'まだ統合されていない設定の変更があります。復元してから、もう一度バックアップしてください。',
    '어제 일정 보기': '昨日の予定を見る',
    '이 기기에서는 Google Drive 연결을 지원하지 않아요.': 'この端末ではGoogle Driveの連携に対応していません。',
    '이 기기의 저장 방식이 삭제 기록을 지원하지 않아요. 앱을 업데이트해 주세요.':
        'この端末のデータの保存方式は、削除の記録に対応していません。アプリを更新してください。',
    'PIN 대신 Touch ID 또는 Apple Watch로 잠금을 해제할 수 있어요.':
        'PINの代わりにTouch IDまたはApple Watchでロックを解除できます。',
    'PIN 대신 생체인식으로 잠금을 해제할 수 있어요.': 'PINの代わりに生体認証でロックを解除できます。',
    'PIN 대신 생체인식 또는 기기 잠금으로 잠금을 해제할 수 있어요.': 'PINの代わりに生体認証または端末のロックで解除できます。',
    'PIN 대신 Face ID 또는 Touch ID로 잠금을 해제할 수 있어요.':
        'PINの代わりにFace IDまたはTouch IDでロックを解除できます。',
    '이 기기에서 쓸 수 있는 생체인식이 없어요.': 'この端末で使える生体認証がありません。',
    'Apple 계정 연결을 끊을까요? 이 기기의 일정은 그대로예요.':
        'Appleアカウントの連携を解除しますか？この端末の予定はそのまま残ります。',
    'iCloud 저장 기능이 추가되면 사용할 수 있어요.': 'iCloud保存機能が追加されると使えます。',
    'D-day 표시가 켜진 일정에 적용해요.': 'D-day表示をオンにした予定に適用されます。',
    'PIN을 4자리 이상 입력해 주세요.': '4桁以上のPINを入力してください。',
  },
  'zh_Hant': {
    '다른 앱으로 나가면 화면을 가려요.': '切換到其他 App 時會遮住畫面。',
    '앱을 열 때 {method}으로 확인해요.': '開啟 App 時以{method}確認。',
    '기기 잠금으로 Daily 앱 잠금을 켜요.': '使用裝置鎖定開啟 Daily App 鎖定。',
    'Touch ID 또는 Apple Watch를 Daily PIN 잠금에 사용해요.':
        '將 Touch ID 或 Apple Watch 用於 Daily PIN 鎖定。',
    'Daily PIN 잠금에 생체인식 잠금 해제를 사용해요.': '將生物辨識解鎖用於 Daily PIN 鎖定。',
    'Daily 앱 잠금을 해제하려면 본인 확인이 필요해요.': '需要驗證身分才能解除 Daily App 鎖定。',
    '확인 중': '確認中',
    '캘린더에 표시': '在日曆中顯示',
    '수정 불가': '無法編輯',
    '일정 검색': '搜尋行程',
    '동기화 실패': '同步失敗',
    '다른 기기 변경 복원 완료': '已還原其他裝置的變更',
    '다른 기기 변경 복원': '已還原其他裝置的變更',
    '읽을 수 없는 {names} 데이터는 건너뛰었어요': '已略過無法讀取的{names}資料',
    'Google Drive에서 읽을 수 없는 {names} 데이터는 건너뛰었어요':
        '已略過 Google Drive 中無法讀取的{names}資料',
    '읽을 수 없는 일정 파일 {count}개는 건너뛰었어요': '已略過 {count} 個無法讀取的行程檔案',
    'Google Drive 연결이 필요합니다.': '需要連接 Google Drive。',
    'Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        'Google Drive 連線設定不正確。請更新 App 後再試一次。',
    '{platform} Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        '{platform} 的 Google Drive 連線設定不正確。請更新 App 後再試一次。',
    'Google Drive 연결이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.':
        'Google Drive 連線暫時不穩定。請稍後再試。',
    '데스크톱': '桌面版',
    '서울': '首爾',
    '인천': '仁川',
    '경기북부': '京畿北部',
    '경기남부': '京畿南部',
    '강원': '江原',
    '충북': '忠北',
    '천안아산': '天安·牙山',
    '충남': '忠南',
    '세종': '世宗',
    '대전': '大田',
    '경북': '慶北',
    '대구': '大邱',
    '전북': '全北',
    '광주': '光州',
    '전남': '全南',
    '경남': '慶南',
    '울산': '蔚山',
    '부산': '釜山',
    '제주': '濟州',
    '탈퇴가 끝나지 않았어요': '帳號退出尚未完成',
    '연동 해지가 끝나지 않았어요': '解除連結尚未完成',
    'Drive 백업을 지우다가 멈췄어요. 이어서 탈퇴하면 남은 백업과 이 기기의 일정, 설정이 모두 지워져요.':
        '刪除 Drive 備份時中斷了。若繼續退出，剩餘的備份以及此裝置上的行程與設定都會刪除。',
    'Drive 백업을 지우다가 멈췄어요. 이어서 해지하면 남은 백업과 Google 연동이 지워지고, 이 기기의 일정은 남아요.':
        '刪除 Drive 備份時中斷了。若繼續解除，剩餘的備份與 Google 連結會移除，此裝置上的行程會保留。',
    '계속 사용하면 이 기기에 남은 자료를 Drive에 모두 다시 올려요.': '若繼續使用，會將此裝置上剩餘的資料全部重新上傳到 Drive。',
    '마치지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.': '無法完成。請檢查網路連線後再試一次。',
    '계속 사용': '繼續使用',
    '이어서 탈퇴': '繼續退出',
    'Google 계정에 Daily의 권한이 남아 있을 수 있어요. Google 계정의 연결된 앱 목록에서 Daily를 삭제해 주세요.':
        '你的 Google 帳號可能仍保留 Daily 的權限。請在 Google 帳號的已連結 App 清單中移除 Daily。',
    'Apple 계정의 Daily 연결은 앱에서 해제할 수 없어요. 기기의 설정에서 Apple 계정의 ‘Apple로 로그인’을 열어 Daily를 삭제해 주세요.':
        'App 無法解除 Apple 帳號與 Daily 的連結。請在裝置設定的 Apple 帳號中開啟「使用 Apple 登入」，然後刪除 Daily。',
    'Google 계정 열기': '開啟 Google 帳號',
    '이어서 해지': '繼續解除',
    '탈퇴나 연동 해지가 끝나지 않아 동기화를 멈췄어요.': '帳號退出或解除連結尚未完成，因此已暫停同步。',
    '계정 처리 기록을 저장하지 못했어요. 다시 시도해 주세요.': '無法儲存帳號處理記錄。請再試一次。',
    'ID': 'ID',
    '학교 서버에 연결하지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.': '無法連線到學校的伺服器。請確認網路連線後再試一次。',
    '학교 로그인 확인이 너무 오래 걸렸어요. 잠시 후 다시 시도해 주세요.': '確認學校登入花了太長時間。請稍後再試一次。',
    '학교에서 추가 확인을 요구했어요. 학교 로그인 화면에서 직접 로그인해 확인을 마쳐 주세요.':
        '學校要求進行額外確認。請在學校登入畫面親自登入以完成確認。',
    '아이디나 비밀번호가 맞지 않는다고 학교에서 알려 왔어요. 저장된 로그인 정보를 확인해 고쳐 주세요.':
        '學校通知帳號或密碼不正確。請確認並修改已儲存的登入資料。',
    '학교에서 로그인이 잠시 제한됐다고 알려 왔어요. 학교 안내에 따라 제한을 푼 뒤에 다시 로그인해 주세요.':
        '學校通知登入暫時受到限制。請依學校說明解除限制後，再重新登入。',
    '학교에서 비밀번호를 바꿔 달라고 해요. 학교 사이트에서 바꾼 뒤 저장된 로그인 정보도 고쳐 주세요.':
        '學校要求您更改密碼。請先在學校網站更改，再修改已儲存的登入資料。',
    '연결해 둔 학교 계정과 다른 계정으로 로그인했어요. 연결해 둔 계정으로 로그인해 주세요.':
        '您登入的學校帳號與已連結的帳號不同。請使用已連結的帳號登入。',
    '이 학교의 로그인 방식은 앱에서 자동으로 처리할 수 없어요. 학교 로그인 화면에서 직접 로그인해 주세요.':
        '此學校的登入方式無法由 App 自動處理。請在學校登入畫面親自登入。',
    '학교 정보가 맞지 않아요. 학교를 다시 선택해 주세요.': '學校資料不符。請重新選擇學校。',
    '이 컴퓨터에는 로그인 화면을 보여 줄 구성 요소가 없어요. 필요한 구성 요소를 설치한 뒤 다시 열어 주세요.':
        '這部電腦缺少顯示登入畫面所需的元件。請安裝後再重新開啟。',
    '앱이 열 수 없는 학교 페이지라서 불러오지 않았어요. 같은 일이 계속되면 문의해 주세요.':
        '這是 App 無法開啟的學校頁面，因此未載入。若持續發生，請與我們聯絡。',
    '자동 로그인을 잠시 멈췄어요. 비밀번호와 추가 확인 여부를 살펴본 뒤 로그인 정보를 다시 저장해 주세요.':
        '已暫停自動登入。請確認密碼與額外確認後，重新儲存登入資料。',
    '이전에 학교에서 받아 주지 않은 로그인 정보라서 자동 로그인을 하지 않았어요. 로그인 정보를 고쳐 다시 저장해 주세요.':
        '這組登入資料先前未被學校接受，因此沒有自動登入。請修改後重新儲存。',
    '학교 로그인이 완료됐는지 확인하지 못했어요. 학교 계정으로 다시 로그인해 주세요.': '無法確認學校登入是否完成。請重新登入學校帳號。',
    '학교 로그인이 풀렸어요. 다시 로그인해 주세요.': '學校登入已失效。請重新登入。',
    '로그아웃했거나 계정이 바뀌어서 학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.':
        '因為已登出或帳號變更，學校登入已失效。請重新登入學校帳號。',
    '다른 로그인이 새로 시작되어 이전 로그인이 닫혔어요. 학교 계정으로 다시 로그인해 주세요.':
        '已開始新的登入，先前的登入因此結束。請重新登入學校帳號。',
    '학교에 로그인되어 있지 않아요. 학교 계정으로 로그인해 주세요.': '尚未登入學校。請登入學校帳號。',
    '로그인은 마쳤지만 학교 로그인 상태를 찾지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        '登入已完成，但找不到學校的登入狀態。請重新登入學校帳號。',
    '저장해 둔 로그인이 다른 학교 계정의 것이라 쓰지 않았어요. 연결해 둔 계정으로 다시 로그인해 주세요.':
        '已儲存的登入屬於另一個學校帳號，因此未使用。請使用已連結的帳號重新登入。',
    '저장해 둔 학교 로그인을 학교에서 받아 주지 않았어요. 학교 계정으로 다시 로그인해 주세요.':
        '學校未接受已儲存的登入。請重新登入學校帳號。',
    '저장된 학교 로그인 기록이 없어요. 학교 계정으로 로그인해 주세요.': '沒有已儲存的學校登入紀錄。請登入學校帳號。',
    '일정을 가져오는 중에 학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.': '取得行程時學校登入已失效。請重新登入學校帳號。',
    '학교가 다른 주소로 안내해서 일정을 가져오지 않았어요. 학교 계정으로 다시 로그인해 주세요.':
        '學校將 App 導向其他網址，因此未取得行程。請重新登入學校帳號。',
    '다른 학교 계정으로 로그인되어 있어서 일정을 가져오지 않았어요. 연결해 둔 계정으로 다시 로그인해 주세요.':
        '目前登入的是另一個學校帳號，因此未取得行程。請使用已連結的帳號重新登入。',
    '로그인한 계정을 확인하지 못해서 로그인을 저장하지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        '無法確認登入的帳號，因此未能儲存登入。請重新登入學校帳號。',
    '로그인은 됐지만 로그인 상태를 저장하지 못했어요. 학교 계정으로 다시 로그인해 주세요.':
        '登入成功，但無法儲存登入狀態。請重新登入學校帳號。',
    '앱 화면이 아직 준비되지 않아 로그인 화면을 열지 못했어요. 앱을 화면에 띄운 뒤 다시 시도해 주세요.':
        'App 畫面尚未就緒，無法開啟登入畫面。請將 App 切換到前景後再試一次。',
    '학교 로그인 화면과 연결하지 못했어요. 로그인 화면을 닫고 다시 열어 주세요.': '無法連接學校登入畫面。請關閉登入畫面後再重新開啟。',
    '이 기기에서 학교 로그인 정보를 다루지 못했어요. 앱을 다시 켠 뒤 로그인해 주세요.':
        '此裝置無法處理學校登入資料。請重新啟動 App 後再登入。',
    '학교 로그인 화면을 확인하지 못했어요. 로그인 화면을 다시 열어 주세요.': '無法確認學校登入畫面。請重新開啟登入畫面。',
    '학교 화면이 예상과 달라 로그인 상태를 확인하지 못했어요. 잠시 후 다시 시도해 주세요.':
        '學校畫面與預期不同，無法確認登入狀態。請稍後再試一次。',
    '학교가 다른 주소로 안내해서 로그인을 확인하지 못했어요. 잠시 후 다시 시도해 주세요.':
        '學校將 App 導向其他網址，無法確認登入。請稍後再試一次。',
    '퀴즈에 별도 비밀번호가 필요해서 불러오지 못했어요. 학교 사이트에서 직접 확인해 주세요.':
        '此測驗需要另外的密碼，因此無法載入。請直接到學校網站確認。',
    '다른 학교 로그인이 진행 중이에요. 끝난 뒤에 다시 시도해 주세요.': '另一個學校登入正在進行中。請等它完成後再試一次。',
    '이 기기에서 저장된 로그인 정보를 읽거나 저장하지 못했어요. 기기 잠금을 풀고 다시 시도해 주세요.':
        '此裝置無法讀取或儲存登入資料。請解除裝置鎖定後再試一次。',
    '학교 서버의 보안 정보를 확인하지 못했어요. 인터넷 연결과 기기 날짜를 확인해 주세요.':
        '無法確認學校伺服器的安全資訊。請確認網路連線與裝置日期。',
    '학교 서버가 요청을 받아 주지 않았어요. 잠시 후 다시 시도해 주세요.': '學校伺服器未接受此要求。請稍後再試一次。',
    '로그인 중 문제가 생겼는데 원인은 알 수 없어요. 잠시 후 다시 시도해 주세요.': '登入時發生問題，原因不明。請稍後再試一次。',
    '학교 로그인이 풀렸어요. 학교 계정으로 다시 로그인해 주세요.': '學校登入已失效。請重新登入學校帳號。',
    '앱을 시작하지 못했어요': '無法啟動 App',
    '저장된 설정을 불러오지 못했어요. 기존 설정과 일정은 그대로예요. 문제가 계속되면 문의해 주세요.':
        '無法載入已儲存的設定。既有設定與行程都沒有被重設。若問題持續，請聯絡支援。',
    '학교 정보를 동기화했어요. 일부는 확인하지 못했어요.': '學校資訊已同步。部分資訊無法確認。',
    '퀴즈 {count}개의 응시 상태를 확인하지 못했어요. 기존 완료 상태는 그대로 둬요.':
        '無法確認 {count} 個測驗的作答狀態。既有完成狀態會保留。',
    '학습 정보가 부족한 항목 {count}개는 추가하지 않았어요.': '有 {count} 個項目因學習資訊不足而未新增。',
    '강좌 {count}개의 학습 정보를 확인하지 못했어요. 기존 학습 일정은 그대로 둬요.':
        '無法確認 {count} 門課程的學習資訊。既有學習行程會保留。',
    '학습 시간: {learned} / 출석에 필요한 시간: {required}':
        '學習時間：{learned} / 出席所需時間：{required}',
    '{minutes}분 {seconds}초': '{minutes} 分 {seconds} 秒',
    '{minutes}분': '{minutes} 分',
    'LMS에서 열기': '在 LMS 中開啟',
    '학사 관리': '學務管理',
    '학사 정보, LMS, 학사일정 및 시간표 설정': '學籍資訊、LMS、校務行事曆與課表設定',
    '시간표 설정': '課表設定',
    '학교 LMS 연결': '連結學校 LMS',
    'LMS 일정 분류': 'LMS 行程分類',
    '선택한 분류로 LMS 일정을 자동으로 추가하고 동기화해요. 기존 연결 일정에도 적용돼요.':
        'LMS 行程會自動新增並同步至所選分類，也會套用至既有連結行程。',
    '학교 로그인': '學校登入',
    '연결 확인 중': '正在確認連線',
    '로그인 완료': '完成登入',
    '학교에 연결하지 못했어요. 다시 시도해 주세요.': '無法連線到學校，請再試一次。',
    '이 로그인 방법은 앱에서 아직 지원하지 않아요.': 'App 尚未支援此登入方式。',
    '학교 연결을 확인하고 있어요.': '正在確認學校連線。',
    '학교에서 최신 과제·퀴즈·학습 일정을 가져오고 있어요.': '正在從學校取得最新的作業、測驗與學習行程。',
    '학교 정보를 동기화했어요.': '學校資訊已同步。',
    '학교에 연결하지 못했어요. 마지막으로 확인한 정보를 보여 드려요.': '無法連線至學校，正在顯示上次確認的資訊。',
    '이 학교의 LMS 연결은 아직 지원하지 않아요.': '尚未支援此學校的 LMS 連線。',
    '퀴즈 상태를 읽을 때 학교에 열람 기록이 남을 수 있어요.': '讀取測驗狀態時，學校可能會留下瀏覽紀錄。',
    '학교 계정으로 로그인해 연결하세요.': '請使用學校帳號登入以建立連線。',
    '학교 공식 로그인 화면에서 로그인하면 과제·퀴즈 마감을 자동으로 가져와요. 출석 조건을 확인한 학습 일정도 함께 가져와요.':
        '在學校官方登入頁面登入後，會自動匯入作業與測驗的截止時間。已確認出席條件的學習行程也會一併匯入。',
    '앱을 켜거나 돌아올 때, 그리고 쓰는 동안 5분마다 확인해요. 학교 로그인이 끝나면 다시 로그인해야 해요.':
        'App 啟動、返回前景及使用期間每 5 分鐘會檢查更新。學校登入到期後，需要重新登入。',
    '최근 확인: {time}': '上次確認：{time}',
    '마감일이 없는 항목 {count}개는 달력에 표시하지 않아요.': '{count} 個沒有截止日期的項目不會顯示在月曆上。',
    '학교 계정으로 로그인': '使用學校帳號登入',
    '학교 연결 해제': '解除學校連線',
    '로그인 정보를 확인하고 있어요.': '正在確認登入資訊。',
    '저장된 로그인 정보를 확인하지 못했어요.': '無法讀取已儲存的登入資訊。',
    '저장된 로그인 정보가 없어요.': '尚未儲存登入資訊。',
    '연결하면 학교 LMS에서 수업명과 과제·퀴즈·학습 콘텐츠의 제목, 마감, 제출·학습 진행 상태를 읽어 일정으로 만들어요. Google Drive 동기화를 쓰면 가져온 일정과 학교 계정 번호, 연결 여부가 Google 계정의 앱 전용 저장 영역에 함께 저장돼요. 학교 비밀번호와 로그인 기록은 Drive로 보내지 않아요.':
        '連線後，Daily 會從學校 LMS 讀取課程名稱，以及作業、測驗和學習內容的標題、期限與提交或學習進度，並建立為行程。若使用 Google Drive 同步，匯入的行程、學校帳號編號和連線狀態會儲存在 Google 帳號的 App 專用區域。學校密碼與登入記錄不會傳送到 Drive。',
    '연결을 해제하면 이 기기에 저장된 로그인 정보와 학교 로그인 기록이 삭제되고, 새 항목을 가져오지 않아요. 이미 가져온 일정은 삭제되지 않아요. 학교 계정 번호는 다시 연결할 때까지 설정에 남아요. Drive에 저장된 데이터는 Google 계정의 앱 데이터 관리에서 삭제할 수 있어요.':
        '解除連線會刪除此裝置上儲存的登入資訊與學校登入記錄，並停止匯入新項目。已匯入的行程不會被刪除。學校帳號編號會保留在設定中，直到再次連線。儲存在 Drive 的資料可透過 Google 帳號的 App 資料管理刪除。',
    '제목·마감·제출 상태는 학교 기준으로 바뀌어요. 직접 완료한 일정은 학교에서 미완료여도 완료로 남아요. 메모·분류·알림은 따로 유지돼요.':
        '標題、期限和提交狀態會從學校更新。手動完成的行程不會因學校的未完成狀態而變更。備註、分類和提醒會分別保留。',
    '과제': '作業',
    '일정': '行程',
    '아이디·비밀번호는 이 기기의 보안 저장소에만 저장돼요. 다른 기기로 동기화되지 않아요. 자동 로그인은 이 기기에만 적용돼요. LMS에서 가져온 일정과 학교 계정 번호, 연결 여부는 Google 계정으로 동기화돼요. 자동 로그인하면 다른 기기나 브라우저에서는 LMS가 로그아웃될 수 있어요.':
        '帳號與密碼只會儲存在此裝置的安全儲存空間，不會同步到其他裝置。自動登入僅適用於此裝置。從 LMS 匯入的行程、學校帳號編號和連線狀態會透過 Google 帳號同步。自動登入時，其他裝置或瀏覽器上的 LMS 可能會登出。',
    '퀴즈': '測驗',
    '강의': '課程',
    '학교 제출 상태: {status}': '學校繳交狀態：{status}',
    '학습 진도: {percent}%': '學習進度：{percent}%',
    '전공': '專業',
    '부전공선택': '輔系選修',
    '자격과목': '資格',
    '단국대학교': '檀國大學',
    '전남대학교': '全南大學',
    '죽전캠퍼스': '竹田校區',
    '광주캠퍼스': '光州校區',
    '여수캠퍼스': '麗水校區',
    '공식 수업 시간': '官方上課時間',
    '원격·시간 미정 강좌': '遠距・時間未定課程',
    '요일·시각이 없는 강좌예요. 추가하면 시간표 아래 원격·시간 미정 강좌에 보여요.':
        '此課程沒有星期與時間。加入後會顯示在課表下方的遠距・時間未定課程。',
    '시험 기간 수업은 빠져 있을 수 있어요. 실제 수업일은 학교 안내를 확인하세요.': '考試期間的課可能未列入。實際上課日請查看學校公告。',
    '일부 강좌만 있어요.': '僅列出部分課程。',
    '학생 참고용 자료예요.': '僅供學生參考。',
    '수업 시각이 공개되지 않았어요.': '尚未公布上課時間。',
    '최신 변경은 학교에서 확인해 주세요.': '最新變更請向學校確認。',
    '시간 확인이 필요해요': '需要確認上課時間',
    '시간표에 넣을 수 있는 시간 정보가 없어요. 학교에서 시간을 확인한 뒤 직접 추가해 주세요.':
        '沒有可排入課表的時間資訊。請向學校確認時間後手動新增。',
    '전공필수': '必修專業',
    '기초': '基礎',
    '{year}년도 {semester}': '{year}年 {semester}',
    '여름계절학기': '夏季學期',
    '겨울계절학기': '冬季學期',
    '이전 학기 더 보기': '顯示更早學期',
    '다음 학기 더 보기': '顯示後續學期',
    '전공심화': '專業深化',
    '전공선택': '專業選修',
    '교직': '師資培育',
    '교양': '通識',
    '일반': '一般選修',
    'MD': 'MD',
    '미분류': '未分類',
    '공식 이수구분': '官方課程類別',
    '비고': '備註',
    '캠퍼스 선택': '選擇校區',
    '캠퍼스': '校區',
    '과목명 · 과목코드 · 교수 · 초성 검색': '搜尋課名、代碼、教師或韓文聲母',
    '학사 정보': '學籍資訊',
    '대학교 선택': '選擇大學',
    '대학교 검색 · 초성 검색 가능': '搜尋大學或韓文聲母',
    'Google 계정 연결': '連結 Google 帳號',
    '학사일정 지원': '支援校務行事曆',
    '학사일정 준비 중': '校務行事曆準備中',
    '시간표 지원': '支援課表',
    '시간표 준비 중': '課表準備中',
    'LMS 지원': '支援 LMS',
    'LMS 미지원': '不支援 LMS',
    '저장된 학사 정보': '已儲存的學籍資訊',
    '학사 정보 설정': '設定學籍資訊',
    '학사 정보 변경': '變更學籍資訊',
    '업데이트가 필요해요': '需要更新',
    '새 버전({version})이 나왔어요. 업데이트하기 전에는 일정 보기만 할 수 있어요. 학사일정·LMS·시간표 사용과 일정 추가·수정은 업데이트 뒤에 할 수 있어요.':
        '新版本({version})已推出。更新之前只能查看行程。更新後才能使用校務行事曆、LMS、課表，以及新增或編輯行程。',
    '새 버전이 나왔어요. 업데이트하기 전에는 일정 보기만 할 수 있어요. 학사일정·LMS·시간표 사용과 일정 추가·수정은 업데이트 뒤에 할 수 있어요.':
        '新版本已推出。更新之前只能查看行程。更新後才能使用校務行事曆、LMS、課表，以及新增或編輯行程。',
    '업데이트 받기': '取得更新',
    '새 버전({version})을 받아 뒀어요. 앱을 종료하면 설치돼요. 창만 닫으면 앱이 계속 켜져 있어 설치되지 않아요. 업데이트하기 전에는 일정 보기만 할 수 있어요.':
        '新版本（{version}）已下載完成，結束 App 後就會安裝。只關閉視窗時 App 仍在執行，不會安裝。更新前只能檢視行程。',
    '종료하고 업데이트': '結束並更新',
    '종료하고 업데이트할까요?': '要結束並更新嗎？',
    '저장하지 않은 내용은 사라져요. 설치가 끝나면 앱을 다시 열어 주세요.': '尚未儲存的內容將會遺失。安裝完成後，請重新開啟 App。',
    '저장 중': '儲存中',
    'Google 계정을 연결하면 학사 정보를 저장하고 다른 기기에서도 쓸 수 있어요.':
        '連結 Google 即可儲存學籍資訊，並在其他裝置使用。',
    '대학 목록을 불러오지 못했어요.': '無法載入大學清單。',
    '학사 정보는 저장할 수 있어요. 이 대학의 학사일정·시간표 연동은 준비 중이에요.':
        '可以儲存學籍資訊。此校的校務行事曆與課表整合尚在準備中。',
    '학사 정보를 저장하지 못했어요. 계정 연결을 확인하고 다시 시도해 주세요.': '無法儲存學籍資訊。請確認帳號連結後重試。',
    '학사 정보를 설정하면 지원되는 대학의 학사일정과 시간표를 쓸 수 있어요.': '設定學籍資訊，即可使用支援學校的校務行事曆與課表。',
    '이 대학의 학사일정·시간표 연동은 준비 중이에요.': '此校的校務行事曆與課表整合尚在準備中。',
    '시간표 선택': '選擇課表',
    '새 학기 시간표 만들기': '建立新學期課表',
    '학기 기간 설정 필요': '請設定學期期間',
    '학기 기간 설정': '設定學期期間',
    '학기 기간 수정': '修改學期期間',
    '학기 기간': '學期期間',
    '기간을 설정하면 주·일간 일정에 수업이 보여요.': '設定期間後，課程會顯示在每週和每日行程中。',
    '시작일과 종료일 고르기': '選擇開始及結束日期',
    '시작일과 종료일을 골라 주세요.': '請選擇開始及結束日期。',
    '학기 기간을 확인하는 중이에요…': '正在確認學期期間…',
    '시작일과 종료일을 포함한 이 기간에만 수업이 주간·일간 캘린더에 보여요.':
        '課程只會在此期間內顯示於每週和每日行事曆，包含開始及結束當天。',
    '시간표 이름 (선택)': '課表名稱（選填）',
    '이미 저장된 학기예요. 시간표 목록에서 골라 주세요.': '此學期已儲存，請從課表清單選取。',
    '1학기': '第一學期',
    '2학기': '第二學期',
    '{year}년': '{year}年',
    '만들기': '建立',
    '내 시간표': '我的課表',
    '시간표 이름': '課表名稱',
    '시간표 이름 변경': '重新命名課表',
    '강의를 추가하지 못했어요. 다시 시도해 주세요.': '無法新增課程，請再試一次。',
    '겹치는 강의 제외': '排除時間重疊課程',
    '시간 겹침': '時間重疊',
    '수업 {count}개': '{count} 堂課',
    '이번 주': '本週',
    '{week}주차': '第{week}週',
    '강의 검색': '搜尋課程',
    '직접 추가': '手動新增',
    '추가됨': '已加入',
    '검색 조건 지우기': '清除搜尋條件',
    '학교 시간표에서 선택': '從學校課表選擇',
    '서울캠퍼스': '首爾校區',
    '천안캠퍼스': '天安校區',
    '상명대학교': '祥明大學',
    '강의 목록을 불러오지 못했어요.': '無法載入課程清單。',
    '이 대학의 학교 시간표는 아직 지원하지 않아요.': '目前尚未支援此大學的課程表。',
    '게시일 없음(수집일 {date})': '無發布日期（收集日 {date}）',
    '자료 기준일': '資料日期',
    '{term} 자료 보기': '查看 {term} 課程',
    '이 학기의 학교 자료가 없어요. 수업은 직접 추가할 수 있어요.': '此學期沒有學校資料。可以手動新增課程。',
    '학점': '學分',
    '학점 정보가 없어요. 학교 원문을 확인해 주세요.': '沒有學分資訊，請確認學校原始資料。',
    '학과마다 학점이 달라요. 학교 원문을 확인해 주세요.': '各系所學分不同，請確認學校原始資料。',
    '강의 방식을 직접 골라 주세요.': '請自行選擇授課方式。',
    '추가하기 전에 실제 수강 내역과 시간을 확인해 주세요.': '新增前請確認實際選課紀錄與時間。',
    '시간표에 추가': '加入課表',
    '시간표': '課表',
    '잊모기': 'Imogi',
    '잊지 않게 메모해 두세요.': '記下來，就不會忘記。',
    '잊으면 안 되는 일을 적어 보세요': '寫下不能忘記的事',
    '남은 잊모기가 없어요.': '沒有剩餘的 Imogi。',
    '완료한 잊모기 {count}개': '已完成的 Imogi {count} 項',
    '미완료로 되돌리기': '改回未完成',
    '중요 표시': '標為重要',
    '중요 표시 해제': '取消重要標記',
    '잊모기 편집': '編輯 Imogi',
    '일정으로 전환': '轉換為行程',
    '잊모기를 저장하지 못했어요. 다시 시도해 주세요.': '無法儲存 Imogi，請再試一次。',
    '저장된 잊모기를 읽지 못했어요. 기존 데이터는 그대로 남아 있어요.': '無法讀取已儲存的 Imogi，現有資料將會保留。',
    '일정으로 바꿨어요. 잊모기는 완료 목록에 남겨 뒀어요.': '已轉換為行程。Imogi 已保留在完成清單中。',
    '미완료 {count}개': '未完成 {count} 項',
    '대면 강의': '實體課程',
    '실시간 비대면 강의': '線上直播課程',
    '영상 강의': '錄播課程',
    '휴강': '停課',
    '시험': '考試',
    '시험 날짜': '考試日期',
    '시험 장소': '考試地點',
    '시험 추가': '新增考試',
    '시험 일정': '考試時程',
    '학기': '學期',
    '이전 주': '上週',
    '다음 주': '下週',
    '시간표 모두 지우기': '清空課表',
    '수업 추가': '新增課程',
    '캘린더': '行事曆',
    '수업 수정': '編輯課程',
    '수업 삭제': '刪除課程',
    '요일 변경': '變更星期',
    '요일을 바꾸면 이 수업의 휴강·수업 방식 변경 {count}건이 지워져요. 새 요일에는 적용할 수 없어요. 계속할까요?':
        '變更星期後，此課程的停課／授課方式變更 {count} 筆會被刪除，無法套用到新的星期。要繼續嗎？',
    '삭제하고 저장': '刪除並儲存',
    '다른 기기에서 지운 수업이라 저장하지 않았어요.': '此課程已在其他裝置上刪除，因此未儲存。',
    '수업 시간': '上課時間',
    '수업 시간 추가': '新增上課時段',
    '과목명': '課程名稱',
    '교수명': '授課教師',
    '강의실': '教室',
    '강의실 미지정': '未指定教室',
    '기본 강의 방식': '預設授課方式',
    '기본값 사용': '使用預設值',
    '이번 수업 방식': '本次授課方式',
    '꼭 입력해 주세요.': '請務必填寫。',
    '시간표를 읽지 못했어요. 저장된 시간표는 그대로 있어요.': '無法讀取課表。已儲存的課表都還在。',
    '시간표는 Google Drive에 저장돼요.': '課表會儲存到 Google Drive。',
    '시간표를 Google Drive에 저장하고 있어요.': '正在將課表儲存到 Google Drive。',
    '아직 동기화되지 않은 시간표 변경이 남아 있어요. 다시 시도해 주세요.': '仍有尚未同步的課表變更，請再試一次。',
    'Google Drive 시간표 데이터가 손상되었거나 지원하지 않는 형식이에요. 기존 데이터는 그대로 남아 있어요.':
        'Google Drive 的課表資料已損毀，或格式不支援。現有資料會保留。',
    '동시에 변경된 시간표가 있어요. 다시 동기화해 주세요.': '同步期間課表有其他變更，請重新同步。',
    '시간표를 저장하지 못했어요. 다시 시도해 주세요.': '無法儲存課表，請再試一次。',
    '이 수업과 회차별 변경을 삭제할까요?': '要刪除此課程及各次授課變更嗎？',
    '{term} 수업을 모두 지울까요? 휴강과 수업 방식 변경도 함께 지워져요.':
        '要刪除{term}的所有課程嗎？停課與授課方式變更也會一併刪除。',
    '날씨 예보': '天氣預報',
    '장소 관리': '管理地點',
    '자동 장소 추천': '推薦常用地點',
    '장소 고정': '釘選地點',
    '고정 해제': '取消釘選',
    '{place} 삭제': '刪除{place}',
    '삭제한 장소 다시 표시': '恢復已刪除的地點',
    '장소를 삭제하지 못했어요. 다시 시도해 주세요.': '無法刪除地點，請再試一次。',
    '장소 추천을 불러오지 못했어요. 다시 시도': '無法載入地點。重試',
    '일정 분류 설정': '設定行程分類',
    '사용할 분류를 미리 설정하거나 기본 분류로 시작하세요.': '自訂分類或使用預設分類開始。',
    '분류 설정하기': '管理分類',
    '기본 분류로 시작': '使用預設分類開始',
    '새로운 기능': '新功能',
    '대학교 학사일정': '校務行事曆',
    '설정 보기': '查看設定',
    '잠금화면에서 이번 달 일정을 확인하세요. 설정은 나중에도 할 수 있어요.': '在鎖定畫面查看本月行程。也可以稍後在設定中啟用。',
    '캘린더에서 선택한 지역의 날씨를 확인하세요. 기존 설정은 그대로 유지돼요.': '在月曆查看所選地區的天氣。現有設定將保持不變。',
    '최신 일정을 확인하고 있어요.': '正在確認最新行程。',
    '최신 데이터를 확인하지 못했어요.': '無法確認最新資料。',
    '최신 데이터를 확인하는 데 시간이 걸리고 있어요.': '確認最新資料需要較長的時間。',
    '동기화를 계속하고 있어요. 끝나면 캘린더가 자동으로 열려요.': '同步仍在進行中。完成後將自動開啟行事曆。',
    '계속 기다리기': '繼續等待',
    'Google Drive 연결을 확인해야 해요. 먼저 기기에 저장된 데이터로 계속해 주세요. 그다음 설정에서 연결 상태를 확인해 주세요.':
        '需要確認 Google Drive 連線。請先使用此裝置的資料繼續，再到設定確認連線狀態。',
    '동기화 데이터의 형식을 확인하지 못했어요. 다시 시도해 주세요.': '無法確認同步資料的格式。請再試一次。',
    '동기화 중에 연결된 계정이 바뀌었어요. 다시 시도해 주세요.': '同步期間連結的帳號已變更。請再試一次。',
    '이 기기로 계속': '使用此裝置繼續',
    '기기에 저장된 데이터로 계속할 수 있어요. 다른 기기의 변경은 아직 반영되지 않았을 수 있어요.':
        '您可以使用此裝置儲存的資料繼續。其他裝置的變更可能還沒同步過來。',
    '업데이트하고 있어요': '正在更新',
    '업데이트를 확인하고 있어요': '正在檢查更新',
    '최신 백업을 복원하고 있어요.': '正在還原最新備份。',
    '안전하게 보관할 사본을 만들고 있어요.': '正在建立安全的備份副本。',
    '일정을 새 버전에 맞게 바꾸고 있어요.': '正在依新版本更新行程。',
    '업데이트 결과를 확인하고 있어요.': '正在確認更新結果。',
    '업데이트한 일정을 백업하고 있어요.': '正在備份更新後的行程。',
    '업데이트를 마쳤어요.': '更新完成了。',
    '일정 파일을 읽을 수 없어요': '無法讀取行程檔案',
    '시간표, 잊모기, 설정은 그대로 있어요. 앱을 지우지 마세요.': '課表、Imogi 和設定都還在。請不要刪除 App。',
    '일정을 아직 열 수 없어요': '目前還無法開啟行程',
    '다른 작업이 일정을 쓰고 있어요. 잠시 뒤 다시 시도해 주세요.': '其他作業正在使用行程。請稍後再試。',
    '일정 파일 새로 만들기': '建立新的行程檔案',
    '일정 파일을 새로 만들까요?': '要建立新的行程檔案嗎？',
    'Drive에 백업된 일정을 다시 받아요. 아직 백업하지 못한 변경은 돌아오지 않아요.':
        '會重新下載已備份到 Drive 的行程。尚未備份的變更無法復原。',
    '이 기기에만 있던 일정은 돌아오지 않아요.': '只存在此裝置上的行程無法復原。',
    '손상된 파일은 지우지 않고 이 기기에 보관해요.': '損壞的檔案不會刪除，會保留在此裝置上。',
    '새로 만들기': '建立新檔案',
    '업데이트를 완료하지 못했어요': '無法完成更新',
    '다시 시도': '重試',
    '시스템 설정에 따름': '依照系統設定',
    '언어': '語言',
    '설정': '設定',
    '알림 설정': '通知設定',
    '계정 설정': '帳號設定',
    '알림': '通知',
    '계정': '帳號',
    'Siri 단축어 설정': 'Siri 捷徑設定',
    '잠금화면 월간 캘린더': '鎖定畫面月曆',
    '잠금화면 설정을 열지 못했어요.': '無法開啟鎖定畫面設定。',
    '시그널은 Siri로 Daily에 말하는 기능이에요. 시그널 단축어를 추가하고 Siri에서 Daily 명령을 사용해요.':
        'Signal 是透過 Siri 對 Daily 說話的功能。加入 Signal 捷徑，以便透過 Siri 使用 Daily 指令。',
    '시그널 단축어 추가 화면을 열지 못했어요.': '無法開啟「加入 Signal 捷徑」畫面。',
    'Siri 작업 기록': 'Siri 操作記錄',
    'Siri 작업 상세': 'Siri 操作詳細',
    '작업': '操作',
    '상태': '狀態',
    '실행 시각': '執行時間',
    '요약': '摘要',
    '결과': '結果',
    '시작': '開始',
    '종료': '結束',
    '종일 일정': '全天行程',
    '예': '是',
    '아니요': '否',
    '기록 전체 삭제': '清除所有記錄',
    'Siri 작업 기록을 불러오지 못했어요.': '無法載入 Siri 操作記錄。',
    'Siri 작업 기록을 지우지 못했어요. 다시 시도해 주세요.': '無法清除 Siri 操作記錄，請再試一次。',
    '잠시 후 다시 시도해 주세요.': '請稍後再試。',
    'Siri 작업 기록 삭제': '刪除 Siri 操作記錄',
    '저장된 Siri 작업 기록을 모두 지울까요?': '要刪除所有已儲存的 Siri 操作記錄嗎？',
    '성공': '成功',
    '실패': '失敗',
    'Siri와 자동화로 실행한 Daily 작업을 날짜별로 확인해요.': '依日期查看由 Siri 與自動化執行的 Daily 操作。',
    '날짜 선택': '選擇日期',
    '전체 날짜 보기': '顯示所有日期',
    '기록된 Siri 작업이 없어요.': '目前還沒有 Siri 操作記錄。',
    '오늘 일정 보기': '今日行程',
    '내일 일정 보기': '明日行程',
    '날짜별 일정 보기': '依日期查看行程',
    '다음 일정 보기': '下一個行程',
    'D-day 보기': 'D-day 行程',
    '달력 열기': '開啟行事曆',
    'Siri 작업': 'Siri 操作',
    '일정은 저장했어요. 다른 기기에는 조금 뒤에 반영돼요.': '行程已儲存。稍後會更新到其他裝置。',
    '일정은 저장했어요. 연결되면 다른 기기에도 반영돼요.': '行程已儲存。連線後會更新到其他裝置。',
    '화면': '顯示',
    '테마': '主題',
    '자동': '自動',
    '화이트': '淺色',
    '다크': '深色',
    '달력': '行事曆',
    '주 시작 요일': '每週起始日',
    '일': '日',
    '월': '一',
    '주 보기': '週',
    '월 보기': '月',
    '일 보기': '日',
    '음력 표시': '顯示農曆',
    '인접한 달 날짜 표시': '顯示相鄰月份日期',
    '이동 방식': '導覽方式',
    '좌우 슬라이드': '左右滑動',
    '상하 스크롤': '上下捲動',
    '디자인': '設計',
    '캘린더 디자인': '行事曆設計',
    '{time} 마감': '{time} 截止',
    '{date}까지': '到 {date}',
    '{count}일': '{count} 天',
    '{date}까지 · {total}일 중 {day}일째': '到 {date} · 共 {total} 天的第 {day} 天',
    '학습 {percent}%': '學習 {percent}%',
    '이어지는 일정': '持續中的行程',
    '이 날짜에 할 일을 적어 두세요.': '寫下這一天要做的事。',
    '순서 바꾸기': '調整順序',
    '오른쪽 손잡이를 끌어 순서를 바꿔요.': '拖曳右側把手即可調整順序。',
    '순서를 저장하지 못했어요. 다시 시도해 주세요.': '無法儲存順序，請再試一次。',
    '더 보기': '更多',
    '아직 수업이 없어요.': '目前沒有課程。',
    '학교 시간표에서 고르거나 직접 추가하세요.': '請從學校課表選擇，或直接新增。',
    '이전 해': '上一年',
    '다음 해': '下一年',
    '다른 말로 찾거나 검색어를 지워 보세요.': '請換個說法搜尋，或清除搜尋字詞。',
    '두 단': '雙欄',
    '끄면 목록이 더 길게 보여요. 일정과 기능은 그대로예요.': '關閉後清單會更長。行程與功能維持不變。',
    '두루마리': '卷軸',
    'LMS {count}개 미제출': 'LMS {count} 個未提交',
    '개인': '個人',
    '학교': '學校',
    '끝남': '已結束',
    '학사일정 모두 보기': '查看全部學事行程',
    '이달에는 학사 기간이 없어요.': '本月沒有學事期間。',
    '{count}일째': '第 {count} 天',
    '{total}일 중 {day}일째': '共 {total} 天的第 {day} 天',
    '{month} 학사 기간': '{month}學事期間',
    '학사 기간': '學事期間',
    '학기를 세로 띠로': '學期以直條顯示',
    '학기 레일': '學期軌道',
    '이어지는 목록': '連續清單',
    '달력 접기': '收合月曆',
    '달력 펼치기': '展開月曆',
    '완료한 일정 {count}개 보기': '顯示 {count} 個已完成行程',
    '{count}개 더 보기': '再顯示 {count} 個',
    '다가오는 일정 {count}개': '即將到來的行程 {count} 個',
    '내일': '明天',
    '지난 일정': '過去的行程',
    '이후 일정': '之後的行程',
    '달력과 하루 목록': '月曆與當日清單',
    '목록 높이 바꾸기': '變更清單高度',
    '노선': '路線',
    '기간은 가는 선': '期間以細線顯示',
    '언제든 바꿀 수 있어요. 일정과 설정은 그대로예요.': '隨時可以更改。行程與設定維持不變。',
    '{design} 설정': '{design}設定',
    '위쪽 화면': '上方畫面',
    '달력 위에 표시': '顯示在行事曆上方',
    '끄면 달력이 더 크게 보여요. 일정과 기능은 그대로예요.': '關閉後行事曆會更大。行程與功能維持不變。',
    '보여 줄 화면': '顯示內容',
    '계절 그림': '季節圖畫',
    '오늘 카드': '今日卡片',
    '달마다 바뀌는 그림': '每月更換的圖畫',
    '날짜와 다음 일정': '日期與下一個行程',
    '다음 일정': '下一個行程',
    '남은 일정이 없어요.': '沒有剩餘行程。',
    '{total}개 중 {done}개 완료': '{total} 項中已完成 {done} 項',
    '끔': '關閉',
    '첫 화면': '啟動畫面',
    '앱을 열었을 때 먼저 보여줄 화면': '開啟 App 時最先顯示的畫面',
    '주간·일간 표시 방식': '週／日顯示方式',
    '목록': '清單',
    '스케줄': '時間表',
    '종일 일정 표시': '顯示全天行程',
    '종일 일정 숨기기': '隱藏全天行程',
    '주간': '週',
    '월간': '月',
    '일간': '日',
    '전체 UI 글자 크기': '介面文字大小',
    '기본': '預設',
    '가운데': '置中',
    '일정 제목 정렬': '行程標題對齊',
    '일정 정렬 우선순위': '行程排序優先順序',
    '분류 우선': '分類優先',
    '시간 우선': '時間優先',
    '길게 눌러 순서 변경': '長按以重新排序',
    '크게': '大',
    '더 크게': '特大',
    '개인정보': '隱私權',
    '익명 사용성 분석 허용': '允許匿名使用情況分析',
    '자동 오류 보고': '自動錯誤回報',
    '오류가 생기면 앱 버전, 기기 정보, 개인정보를 지운 오류 내용을 Google 로그인 계정으로 확인한 뒤 Daily 서버에 비공개로 저장해 개발자가 확인해요. 일정 내용과 계정 정보는 보내지 않아요.':
        '發生錯誤時，會透過 Google 登入帳號確認後，將 App 版本、裝置資訊與移除個人資料後的錯誤內容以非公開方式儲存在 Daily 伺服器供開發者查看。不會傳送行程內容與帳號資訊。',
    '일정 내용, 검색어, 계정 정보 없이 화면과 기능 사용, 오류 범주, 성능 정보만 수집해요.':
        '僅收集畫面與功能使用、錯誤分類及效能資訊，不包含行程內容、搜尋詞或帳號資訊。',
    '분석 데이터 삭제': '刪除分析資料',
    '분석 동의 설정을 저장하지 못했어요. 다시 시도해 주세요.': '無法儲存分析同意設定。請再試一次。',
    '분석 수집을 잠시 멈췄어요. 저장하지 못했으니 앱을 닫기 전에 다시 시도해 주세요.':
        '目前已停止分析收集。儲存失敗，請在關閉 App 前重試。',
    '전송 대기 분석 데이터를 삭제하지 못했어요. 다시 시도해 주세요.': '無法刪除待傳送的分析資料。請再試一次。',
    '일부 이전 알림을 정리하지 못했어요. 다음 실행에서 다시 시도해요. 정리가 끝날 때까지 새 알림 예약은 잠시 멈춰요.':
        '部分舊通知無法清除，將於下次啟動時重試。清除完成前暫停排程新提醒。',
    '이전에 저장한 학교 로그인 정보, Siri 작업 기록, 일정 사본이 이 기기에 남아 있어요. 다음에 로그아웃할 때 다시 지워요.':
        '先前儲存的學校登入資訊、Siri 操作記錄或行程副本仍留在此裝置上。下次登出時會再次清除。',
    '저장된 학교 로그인 정보, Siri 작업 기록, 일정 사본을 모두 지우지 못했어요. 다음에 앱을 열 때 다시 시도해요.':
        '無法清除所有已儲存的學校登入資訊、Siri 操作記錄或行程副本。下次開啟 App 時會再試一次。',
    '이 기기에 전송 대기 중인 익명 분석 데이터를 삭제해요.': '刪除此裝置上等待傳送的匿名分析資料。',
    '이 기기에 전송 대기 중인 익명 분석 데이터를 삭제할까요? 이미 전송되어 집계된 데이터는 계정이나 기기와 연결되지 않아 특정 사용자를 식별하거나 되돌릴 수 없어요.':
        '要刪除此裝置上等待傳送的匿名分析資料嗎？已傳送的資料不會連結帳號或裝置，且只會彙總，因此無法識別或還原特定使用者的資料。',
    '전송 대기 분석 데이터를 삭제했어요.': '已刪除等待傳送的分析資料。',
    '위젯에서 제목 숨기기': '在小工具中隱藏標題',
    '위젯에 일정 제목 대신 일정이라고만 표시해요. 이 기기에만 적용돼요.': '小工具會顯示「行程」，不顯示行程標題。僅套用於這部裝置。',
    '작업 표시줄 달력에 일정 제목 대신 일정이라고만 표시해요. 이 기기에만 적용돼요.':
        '工作列日曆會顯示「行程」，不顯示行程標題。僅套用於這部裝置。',
    '앱 잠금': 'App 鎖定',
    '화면만 가리기': '僅遮住畫面',
    'PIN 잠금': 'PIN 鎖定',
    '기기 잠금': '裝置鎖定',
    '생체인식 잠금 해제': '生物辨識解鎖',
    '분류': '分類',
    '분류 추가': '新增分類',
    '캘린더 데이터 옮기기': '匯入行事曆資料',
    '이전': '上一步',
    '다음': '下一步',
    'Apple로 계속': '使用 Apple 繼續',
    '계정 없이 시작': '不使用帳號開始',
    'Google 연결 중': '正在連接 Google',
    'Google로 계속': '使用 Google 繼續',
    '연결 취소': '取消連接',
    '검색': '搜尋',
    '오늘': '今天',
    '음력 {date}': '農曆 {date}',
    '빠른 보기': '快速檢視',
    '일정 추가': '新增行程',
    '광고': '廣告',
    '광고 동의 설정': '廣告同意設定',
    '광고에 정보를 써도 되는지 다시 정해요.': '重新選擇是否允許將資訊用於廣告。',
    '이전 날': '前一天',
    '다음 날': '後一天',
    '일정 수정': '編輯行程',
    '저장': '儲存',
    '취소': '取消',
    '삭제': '刪除',
    '수정': '編輯',
    '제목': '標題',
    '시간': '時間',
    '장소': '地點',
    '\'{name}\' 일정을 추가했어요.': '已新增「{name}」。',
    '\'{name}\' 템플릿을 삭제할까요? 이미 추가한 일정은 그대로 남아요.': '要刪除「{name}」範本嗎？已新增的行程會保留。',
    '(+{count}일)': '(+{count}天)',
    '{name} 바로 추가': '立即新增{name}',
    '빠른 추가': '快速新增',
    '예: 운동': '例如：運動',
    '일정 추가 화면에서 한 번에 등록할 일정을 관리해요.': '管理可在新增行程畫面一鍵登錄的行程。',
    '일정 템플릿': '行程範本',
    '저장된 템플릿이 없어요. 일정 추가·수정 화면에서 \'템플릿으로 저장\'을 눌러 주세요.':
        '沒有已儲存的範本。請在新增或編輯行程畫面點選「儲存為範本」。',
    '종일 · {count}일': '全天 · {count}天',
    '기간': '期間',
    '당일': '當天',
    '{count}일간': '{count}天',
    '하루 줄이기': '縮短一天',
    '하루 늘리기': '延長一天',
    '즐겨찾기': '我的最愛',
    '즐겨찾기 해제': '取消我的最愛',
    '템플릿 삭제': '刪除範本',
    '템플릿 수정': '編輯範本',
    '템플릿 이름': '範本名稱',
    '템플릿으로 일정을 추가하지 못했어요. 다시 시도해 주세요.': '無法從範本新增行程，請再試一次。',
    '템플릿으로 저장': '儲存為範本',
    '일정을 저장하지 못했어요. 입력한 내용은 그대로 있으니 다시 저장해 주세요.': '無法儲存行程。輸入的內容仍在，請再次儲存。',
    '일정을 저장하지 못했어요. 다시 시도해 주세요.': '無法儲存行程，請再試一次。',
    '일정을 삭제하지 못했어요. 다시 시도해 주세요.': '無法刪除行程，請再試一次。',
    '일정을 옮기지 못했어요. 다시 시도해 주세요.': '無法移動行程，請再試一次。',
    '템플릿을 저장하지 못했어요. 다시 시도해 주세요.': '無法儲存範本，請再試一次。',
    '템플릿을 저장했어요.': '已儲存範本。',
    '앱 업데이트가 필요해서 일정을 추가할 수 없어요.': '需要更新 App 才能新增行程。',
    '공휴일 분류에는 일정을 추가할 수 없어요. 템플릿을 수정해서 분류를 다시 선택해 주세요.':
        '無法將行程加入假日分類。請編輯範本並重新選擇分類。',
    '템플릿의 분류가 삭제됐어요. 템플릿을 수정한 뒤 다시 시도해 주세요.': '範本的分類已被刪除。請編輯範本後再試一次。',
    '템플릿은 최대 367일 기간까지만 저장할 수 있어요. 기간을 줄여 주세요.': '範本最多只能儲存 367 天的期間。請縮短期間。',
    '이 날짜에는 없는 시각이라 추가하지 못했어요. 시간을 직접 정해 주세요.': '此日期沒有這個時間，因此無法新增。請自行設定時間。',
    '일정 알람을 쓸 수 없어서 바로 추가하지 않았어요. 알람 권한을 확인하거나 일정을 직접 추가해 주세요.':
        '無法使用行程鬧鐘，因此未新增行程。請確認鬧鐘權限，或直接新增行程。',
    '메모': '備註',
    '종일': '全天',
    '반복': '重複',
    '없음': '無',
    '완료': '完成',
    '미완료': '未完成',
    '기한 없는 학습 {count}개': '無期限學習 {count} 項',
    '학교가 학습 기간을 정하지 않아 달력 대신 여기에 보여 줘요.': '學校未設定學習期間，因此列於此處而非行事曆。',
    '지도 바로가기': '在地圖中開啟',
    '지도를 열지 못했어요.': '無法開啟地圖。',
    '링크를 열지 못했어요.': '無法開啟連結。',
    '개인정보 처리방침': '隱私權政策',
    '이 링크는 열 수 없어요. 웹, 메일, 전화, Zoom 주소만 열 수 있어요.':
        '無法開啟這個連結。只能開啟網頁、郵件、電話和 Zoom 地址。',
    '일정 없음': '沒有行程',
    '{date} 시작': '{date} 開始',
    '{date} 끝': '{date} 結束',
    '더 당기면 다음 달로 이동': '繼續拉動可前往下個月',
    '놓으면 다음 달로 이동': '放開即可前往下個月',
    '더 당기면 이전 달로 이동': '繼續拉動可前往上個月',
    '놓으면 이전 달로 이동': '放開即可前往上個月',
    '더 당기면 다음 주로 이동': '繼續拉動可前往下週',
    '놓으면 다음 주로 이동': '放開即可前往下週',
    '더 당기면 이전 주로 이동': '繼續拉動可前往上週',
    '놓으면 이전 주로 이동': '放開即可前往上週',
    '더 당기면 다음 날로 이동': '繼續拉動可前往後一天',
    '놓으면 다음 날로 이동': '放開即可前往後一天',
    '더 당기면 이전 날로 이동': '繼續拉動可前往前一天',
    '놓으면 이전 날로 이동': '放開即可前往前一天',
    '더 굴리면 다음 달로 이동': '繼續滾動可前往下個月',
    '다음 달로 이동': '前往下個月',
    '더 굴리면 이전 달로 이동': '繼續滾動可前往上個月',
    '이전 달로 이동': '前往上個月',
    '더 굴리면 다음 주로 이동': '繼續滾動可前往下週',
    '다음 주로 이동': '前往下週',
    '더 굴리면 이전 주로 이동': '繼續滾動可前往上週',
    '이전 주로 이동': '前往上週',
    '더 굴리면 다음 날로 이동': '繼續滾動可前往後一天',
    '다음 날로 이동': '前往後一天',
    '더 굴리면 이전 날로 이동': '繼續滾動可前往前一天',
    '이전 날로 이동': '前往前一天',
    '일정 {count}개': '{count} 個行程',
    '검색 닫기': '關閉搜尋',
    '현재 보기에서 검색': '搜尋目前檢視',
    'D-day 일정만 보기': '僅顯示 D-day 行程',
    '공휴일 표시': '顯示國定假日',
    '공휴일 날짜 배경': '國定假日日期背景',
    '공휴일 분류 색상을 날짜 배경에 표시해요.': '使用國定假日分類顏色作為日期背景。',
    '다음 날에도 표시': '隔天也顯示',
    '월간 캘린더와 목록에서 이 일정이 걸친 날짜마다 보여 줘요. 끄면 시작 날짜에만 보여 주고, 스케줄 보기는 바뀌지 않아요.':
        '在月曆與列表中，於此行程重疊的每個日期都顯示。關閉時只在開始日期顯示，排程檢視不受影響。',
    '분류 표시': '顯示分類',
    '검색어 지우기': '清除搜尋',
    '열기': '開啟',
    '자세히 보기': '查看詳情',
    '주': '週',
    '개월': '個月',
    '년': '年',
    '번': '次',
    '제목을 입력해 주세요.': '請輸入標題。',
    '시작일': '開始日期',
    '종료일': '結束日期',
    '시작 시간': '開始時間',
    '종료 시간': '結束時間',
    '알림 직접 입력': '自訂提醒',
    '일정 알람': '行程鬧鐘',
    '종일 일정 알람 시각': '全天行程鬧鐘時間',
    '알람 시각': '鬧鐘時間',
    '알람 직접 입력': '自訂鬧鐘',
    '몇 분 전에 울릴까요?': '要提前幾分鐘響起？',
    '날짜·시각 지정': '指定日期與時間',
    '일정 시각을 바꿔도 정한 알람 시각은 그대로예요.': '即使變更行程時間，指定的鬧鐘時間也不會變。',
    '지난 시각이라 알람이 울리지 않아요.': '此時間已過，鬧鐘不會響起。',
    '지난 시각의 알람은 울리지 않아요.': '已過時間的鬧鐘不會響起。',
    'URL / 링크': 'URL / 連結',
    '날씨': '天氣',
    '예: 흐림': '例如：陰天',
    'D-day 표시': '顯示 D-day',
    '제목, 메모, 장소 검색': '搜尋標題、備註或地點',
    '검색 결과가 없어요.': '沒有搜尋結果。',
    '검색하지 못했어요. 다시 시도해 주세요.': '無法搜尋，請再試一次。',
    'Apple 연동 해지': '中斷 Apple 連結',
    'Google 연동 해지': '中斷 Google 連結',
    'D-day 알림': 'D-day 提醒',
    'Daily 계정': 'Daily 帳號',
    'Daily 버전': 'Daily 版本',
    'Daily 테스트 버전': 'Daily 測試版本',
    'Google Drive 동기화': 'Google Drive 同步',
    'Google 계정': 'Google 帳號',
    'Google로 로그인하면 Daily 계정에 연결돼요.': '使用 Google 登入時會連結至 Daily 帳號。',
    '이 계정의 Google Drive에 일정, 설정, 시간표를 백업하고 다른 기기의 변경을 가져와요.':
        '將行程、設定和課表備份至此帳號的 Google Drive，再取得其他裝置的變更。',
    '지금 동기화': '立即同步',
    'Google 연결이 끊겼어요. 다시 연결하면 동기화가 이어져요.': 'Google 連線已中斷。重新連線後會繼續同步。',
    'Google로 로그인하면 백업에 필요한 Google Drive 권한도 함께 요청해요.':
        '使用 Google 登入時，也會要求備份所需的 Google Drive 權限。',
    'Google 다시 연결': '重新連結 Google',
    'Daily 계정 탈퇴': '刪除 Daily 帳號',
    '이 기기 데이터 모두 지우기': '刪除此裝置的所有資料',
    'Apple로 로그인됨': '已使用 Apple 登入',
    'Apple 로그인': 'Apple 登入',
    'Daily 계정에 연결된 Apple 로그인이에요.': '此 Apple 登入已連結至 Daily 帳號。',
    'Apple 로그인만으로 Daily를 사용할 수 있어요.': '只使用 Apple 登入也能使用 Daily。',
    'Apple 또는 Google 계정을 연결할 수 있어요.': '可以連結 Apple 或 Google 帳號。',
    '{providers} 로그인 연결됨': '已連結 {providers} 登入',
    '아직 동기화 기록이 없어요.': '尚無同步記錄。',
    '백업 중': '正在備份',
    '복원 중': '正在還原',
    '동기화 중': '正在同步',
    '다른 기기 변경 확인 중': '正在檢查其他裝置的變更',
    '백업 완료': '備份完成',
    '동기화 완료': '同步完成',
    '최신 상태': '已是最新狀態',
    '다른 기기에서 바뀐 내용을 확인하고 있어요': '正在檢查其他裝置上的變更',
    '동기화 완료 · 다른 기기 변경 복원': '同步完成・已還原其他裝置的變更',
    'PIN 확인': '驗證 PIN',
    '계속': '繼續',
    '기본 알림 직접 입력': '輸入預設提醒',
    '동기화 상태': '同步狀態',
    '로그아웃': '登出',
    '아침 브리핑': '晨間摘要',
    '분류 삭제': '刪除分類',
    '분류 목록에는 없지만 일정이 남은 분류예요. 숨기거나 일정을 다른 분류로 옮길 수 있어요.':
        '這些分類不在清單中，但仍有行程。你可以隱藏分類，或將行程移到其他分類。',
    '분류 수정': '編輯分類',
    '사용자 지정 색상': '自訂顏色',
    '시간 선택': '選擇時間',
    '시간 표시 방식': '時間格式',
    '시스템 알림 설정 열기': '開啟系統通知設定',
    '백업 삭제 후 해제': '刪除備份並中斷連結',
    '백업 없이 로그아웃': '不備份直接登出',
    '백업하지 못했어요': '無法備份',
    '버그 제보': '回報問題',
    'Google로 로그인한 경우에만 Daily에 비공개로 제보할 수 있어요.':
        '只有使用 Google 登入時，才能向 Daily 私下回報。',
    'Google 로그인이 필요해요.': '需要 Google 登入',
    '확인': '確定',
    '버그 제보는 Google로 로그인한 경우에만 보낼 수 있어요. 계정 설정에서 Google 계정을 연결해 주세요.':
        '只有使用 Google 登入 Daily 時才能提交錯誤回報。請在帳號設定中連結 Google 帳號。',
    'Google 계정 이메일 {email}을 제보 연락처로 수집해요. 이메일은 제보와 함께 Daily 서버에 비공개로 저장되고 90일 뒤 삭제돼요.':
        '系統會收集 Google 帳號電子郵件 {email} 作為回報聯絡方式。電子郵件會與回報一起私密儲存在 Daily 伺服器，並於 90 天後刪除。',
    '작성한 제보 내용은 공개되지 않고 Daily 서버에 비공개로 저장돼요. 로그인 정보·이메일·전화번호와 따옴표 안의 글은 저장 전에 가려져요.':
        '你寫的回報內容不會公開，會私下儲存在 Daily 伺服器。登入資訊、電子郵件、電話號碼和引號內的文字，會在儲存前遮蔽。',
    '문제 설명': '問題說明',
    '재현 방법': '重現步驟',
    '예상 동작': '預期行為',
    '실제 동작': '實際行為',
    '필수 입력 항목이에요.': '此欄位為必填。',
    '제보 보내기': '傳送回報',
    '버그 제보를 보냈어요.': '已傳送錯誤回報',
    '제보를 받았어요. 제보 번호: {id}': '已收到你的回報。回報編號：{id}',
    'Google 로그인 정보를 확인하지 못했어요.': '無法確認 Google 登入資訊。',
    '버그 제보를 보내지 못했어요. 네트워크를 확인한 뒤 다시 시도해 주세요.': '無法傳送錯誤回報。請檢查網路後再試一次。',
    'Google 로그인 상태를 확인한 뒤 다시 시도해 주세요.': '請確認 Google 登入狀態後再試一次。',
    '버그 제보 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.': '錯誤回報次數過多，請稍後再試。',
    '버그 제보 내용을 다시 확인해 주세요.': '請重新檢查錯誤回報內容。',
    '버그 제보 결과를 확인하지 못했어요.': '無法確認錯誤回報結果。',
    '버그 제보를 보내지 못했어요. 잠시 후 다시 시도해 주세요.': '無法傳送錯誤回報，請稍後再試。',
    '연동 해지': '中斷連結',
    '연동만 해제': '僅中斷連結',
    '저장 내용 초기화': '刪除儲存資料',
    '적용': '套用',
    '직접 입력': '自訂',
    '잠금 방식 변경': '變更鎖定方式',
    '잠금 방식 선택': '選擇鎖定方式',
    '한 자리 지우기': '刪除一位數',
    '앱 정보': 'App 資訊',
    '일정이 시작돼요.': '行程開始了。',
    '이미 시작한 일정이에요.': '此行程已經開始。',
    '오늘 종일 일정이에요.': '今天的全天行程。',
    '{hours}시간 {minutes}분 전': '{hours} 小時 {minutes} 分鐘前',
    '{days}일 {hours}시간 전': '{days} 天 {hours} 小時前',
    '일정 시작 {time}이에요.': '現在是行程開始{time}。',
    'D-day 일정 알림이에요.': '這是 D-day 行程提醒。',
    '오늘의 일정': '今日行程',
    '오늘 등록된 일정이 없어요.': '今天沒有行程。',
    ' 외 {count}개 더 있어요.': '，另有 {count} 個。',
    '시작할 때': '開始時',
    '{count}분 전': '{count} 分鐘前',
    '{count}일 전': '{count} 天前',
    '{count}시간 전': '{count} 小時前',
    '앱 잠금을 해제하려면 PIN을 입력해 주세요.': '輸入 PIN 以解除 App 鎖定。',
    '이 기기에서는 기기 잠금을 사용할 수 없어요.': '此裝置無法使用裝置鎖定。',
    '기본 일정 알림': '預設行程提醒',
    '몇 분 전에 알릴까요?': '要提前幾分鐘提醒？',
    '종일 일정 알림 시간': '全天行程提醒時間',
    '종일 일정의 알림 기준 시간': '全天行程的預設提醒時間',
    '새 학기 이용권': '新學期方案',
    '이번 학기 이용권을 살 수 있어요. 설정의 Daily 프리미엄에서 확인해 주세요.':
        '本學期方案開始販售。請在設定的 Daily 進階版中查看。',
    'Daily 프리미엄': 'Daily 進階版',
    '이용권을 확인하고 구독을 관리해요.': '查看方案並管理訂閱。',
    '이용권이 필요한 기능이에요': '此功能需要方案',
    '이미 있는 일정과 데이터는 그대로 있어요. 새로 가져오기와 갱신만 멈춰요.': '現有行程與資料都會保留，僅停止匯入新項目與更新。',
    '이용권 보기': '查看方案',
    '설정 열기': '開啟設定',
    '이용권으로 쓰는 기능': '方案包含的功能',
    '다른 기능은 모두 무료예요.': '其他功能皆可免費使用。',
    '이용 중': '使用中',
    '이 기기에서는 구매할 수 없어요. iPhone, iPad, Mac, Android에서 같은 Google 계정으로 구독하면 여기서도 쓸 수 있어요.':
        '無法在此裝置購買。在 iPhone、iPad、Mac 或 Android 以相同的 Google 帳號訂閱後，也能在這裡使用。',
    '결제 다시 확인': '重新確認付款',
    '구매 복원': '恢復購買',
    '구독 관리와 해지': '管理與取消訂閱',
    '이용약관': '使用條款',
    '개인정보처리방침': '隱私權政策',
    '이용권은 지금 로그인한 Google 계정에 연결돼요. 이용권이 끝나도 일정과 가져온 데이터는 지워지지 않아요.':
        '方案會連結至目前登入的 Google 帳號。方案結束後，行程與已匯入的資料不會被刪除。',
    '과제·퀴즈·학습 일정을 학교에서 자동으로 가져와요.': '自動從學校匯入作業、測驗與學習行程。',
    'Duet 연결': 'Duet 連接',
    'AI 앱과 대화하면서 Daily 일정을 확인하고 추가해요.': '與 AI App 對話時查看並新增 Daily 行程。',
    'iPhone과 iPad 잠금화면의 달력을 계속 갱신해요.': '持續更新 iPhone 與 iPad 鎖定畫面上的月曆。',
    '광고 제거': '移除廣告',
    '앱에 광고가 나오지 않아요.': 'App 內不會顯示廣告。',
    '이용권은 Google 계정에 연결돼요.': '方案會連結至 Google 帳號。',
    '{date}까지 이용할 수 있어요.': '可使用至 {date}。',
    '이용권을 확인하고 있어요.': '正在確認方案。',
    '이용권을 확인하지 못했어요.': '無法確認方案。',
    '지금 쓰는 이용권이 없어요.': '目前沒有使用中的方案。',
    '무료체험 중이에요.': '正在免費試用。',
    '월간 구독을 쓰고 있어요.': '正在使用月訂閱。',
    '연간 구독을 쓰고 있어요.': '正在使用年訂閱。',
    '학기권을 쓰고 있어요.': '正在使用學期方案。',
    '이용권을 확인하지 못했어요. 네트워크를 확인한 뒤 다시 시도해 주세요.': '無法確認方案。請檢查網路後再試一次。',
    '전부터 Daily를 써 주셔서 학교 LMS 연결, 잠금화면 월간 캘린더, 광고 제거는 계속 무료예요.':
        '感謝您一直使用 Daily。學校 LMS 連接、鎖定畫面月曆與移除廣告將持續免費。',
    '판매 중인 이용권을 불러오지 못했어요.': '無法載入販售中的方案。',
    '이용권 고르기': '選擇方案',
    '1개월 무료체험': '1 個月免費試用',
    '자동으로 갱신되지 않아요': '不會自動續訂',
    '무료체험 시작하기': '開始免費試用',
    '학기권 사기': '購買學期方案',
    '구독하기': '訂閱',
    '월간 구독': '月訂閱',
    '연간 구독': '年訂閱',
    '학기권 {count}개월': '學期方案 {count} 個月',
    '월 {price}': '{price}／月',
    '연 {price}': '{price}／年',
    '오늘 한 번만 결제해요: {price}': '僅於今天付款一次：{price}',
    '자동으로 갱신되지 않아요. 해지할 필요가 없어요.': '不會自動續訂，無需取消。',
    '오늘부터 1개월은 무료예요. {date}부터 달마다 자동으로 결제돼요: {price}':
        '今天起免費 1 個月。自 {date} 起每月自動扣款：{price}',
    '오늘부터 1개월은 무료예요. {date}부터 해마다 자동으로 결제돼요: {price}':
        '今天起免費 1 個月。自 {date} 起每年自動扣款：{price}',
    '무료체험이 끝나기 24시간 전까지 해지하면 결제되지 않아요.': '在試用結束至少 24 小時前取消，就不會扣款。',
    '오늘 결제하고, 해지할 때까지 달마다 자동으로 결제돼요: {price}': '今天付款，之後每月自動扣款，直到取消為止：{price}',
    '오늘 결제하고, 해지할 때까지 해마다 자동으로 결제돼요: {price}': '今天付款，之後每年自動扣款，直到取消為止：{price}',
    '해지는 아래 ‘구독 관리와 해지’나 Google Play의 정기 결제에서 할 수 있어요.':
        '可在下方的「管理與取消訂閱」或 Google Play 的訂閱中取消。',
    '해지는 아래 ‘구독 관리와 해지’나 App Store의 구독에서 할 수 있어요. 다음 결제 24시간 전까지 해지해 주세요.':
        '可在下方的「管理與取消訂閱」或 App Store 的訂閱中取消。請在下次扣款至少 24 小時前取消。',
    '이용권이 없어서 기본 문구로 알려 드려요.': '沒有方案，因此以預設文字通知。',
    '이용권이 없어서 새로 가져오지 않아요. 이미 가져온 일정은 그대로 있어요.': '沒有方案，因此不會匯入新項目。已匯入的行程會保留。',
    '탈퇴해도 스토어 구독은 해지되지 않아요. Daily 프리미엄의 ‘구독 관리와 해지’에서 먼저 해지해 주세요.':
        '刪除帳號不會取消商店訂閱。請先在 Daily 進階版的「管理與取消訂閱」中取消。',
    '판매 기간이 바뀌었어요. 화면을 다시 열어 주세요.': '販售期間已變更，請重新開啟此畫面。',
    '결제를 시작하지 못했어요. 잠시 후 다시 시도해 주세요.': '無法開始付款，請稍後再試一次。',
    '구매를 복원하지 못했어요. 잠시 후 다시 시도해 주세요.': '無法恢復購買，請稍後再試一次。',
    '복원할 구매가 없어요.': '沒有可恢復的購買項目。',
    '구매를 확인했어요.': '已確認您的購買。',
    '결제 승인을 기다리고 있어요. 승인되면 자동으로 적용돼요.': '正在等待付款核准，核准後會自動套用。',
    '결제를 마치지 못했어요. 결제됐다면 구매 복원을 눌러 주세요.': '付款未完成。若已扣款，請點選「恢復購買」。',
    '다른 Daily 계정에 연결된 구매예요. 그 계정으로 로그인해 주세요.': '此購買已連結至其他 Daily 帳號，請登入該帳號。',
    '구매를 확인하지 못했어요. 앱을 다시 켜도 그대로면 버그 제보로 알려 주세요.':
        '無法確認購買。若重新開啟 App 後仍相同，請透過問題回報告訴我們。',
    '결제는 됐지만 아직 확인하지 못했어요. 다시 결제하지 말고 ‘결제 다시 확인’을 눌러 주세요.':
        '已扣款但尚未完成確認。請勿再次付款，請點選「重新確認付款」。',
    '저녁 브리핑': '晚間摘要',
    '매일 정한 시간에 내일 일정을 알려줘요.': '每天在設定的時間通知明天的行程。',
    '저녁 브리핑 시간': '晚間摘要時間',
    '내일의 일정': '明日行程',
    '내일 등록된 일정이 없어요.': '明天沒有行程。',
    'AI 일정 정리': 'AI 行程整理',
    'Daily 비서': 'Daily 助理',
    '안 읽은 정리 있음': '有未讀的整理',
    '아직 받은 정리가 없어요.': '還沒有收到整理。',
    '다음 정리는 {time}에 와요.': '下一則整理將於 {time} 送達。',
    '알림 설정에서 브리핑을 켜면 여기에 모여요.': '在通知設定開啟簡報後，就會集中在這裡。',
    'AI 일정 정리가 꺼져 있어요.': 'AI 行程整理已關閉。',
    '알림 설정 열기': '開啟通知設定',
    '브리핑을 AI가 읽기 쉬운 문장으로 써 줘요.': '由 AI 將摘要寫成容易閱讀的句子。',
    'AI 일정 정리를 켤까요?': '要開啟 AI 行程整理嗎？',
    '브리핑 문장을 만들려고 일정을 Daily 서버를 거쳐 Google Gemini로 보내요.':
        '為了撰寫摘要，你的行程會透過 Daily 伺服器傳送至 Google Gemini。',
    '보내요': '會傳送',
    '일정 제목과 날짜·시각, 지난 7일의 밀린 마감. 제목은 적힌 그대로 보내요.':
        '行程標題與日期、時間，以及過去 7 天內未完成的截止事項。標題會依原文傳送。',
    '이것도 포함돼요': '也包含',
    'LMS나 다른 캘린더에서 가져온 일정, 달력에서 숨긴 분류의 일정': '從 LMS 或其他行事曆匯入的行程，以及在行事曆中隱藏的分類的行程',
    '보내지 않아요': '不會傳送',
    '메모, 장소, 링크': '備註、地點和連結',
    '보관': '保存',
    'Google이 오남용을 막으려고 55일 동안 보관하고, 해외에 저장될 수 있어요. 제품 개선에는 쓰지 않아요.':
        'Google 為防止濫用會保存 55 天，資料可能儲存在國外。不會用於改善產品。',
    '켜지 않아도 브리핑은 기본 문구로 받을 수 있어요. Google 로그인이 필요하고, 언제든 끌 수 있어요.':
        '即使不開啟，仍會收到以一般文字撰寫的摘要。需要登入 Google，並可隨時關閉。',
    '개인정보 처리방침 보기': '查看隱私權政策',
    '만 18세 이상이에요': '我已年滿 18 歲',
    '동의하고 켜기': '同意並開啟',
    '브리핑 알림 예약을 바꾸지 못했어요. 알림 권한을 확인한 뒤 다시 시도해 주세요.':
        '無法變更摘要通知的排程。請確認通知權限後再試一次。',
    '아침 브리핑 시간': '晨間摘要時間',
    '브리핑을 받을 시간': '接收摘要的時間',
    'D-day 알림 직접 입력': '自訂 D-day 提醒',
    'LMS 과제 마감 알림': 'LMS 作業截止提醒',
    '과제 마감 알림': '作業截止提醒',
    'Daily에서 완료한 과제는 알리지 않아요.': '在 Daily 中標記為完成的作業不會提醒。',
    '마감 몇 시간 전부터': '截止前幾小時開始',
    '알림 간격': '提醒間隔',
    '알림 횟수': '提醒次數',
    '마감 {h}시간 전': '截止前 {h} 小時',
    '줄이기': '減少',
    '늘리기': '增加',
    '며칠 전에 알릴까요? 예: 7': '要提前幾天提醒？例如 7',
    '{min}~{max} 사이의 숫자를 입력해 주세요': '請輸入 {min} 到 {max} 之間的數字',
    '앱 잠금 PIN 설정': '設定 App 鎖定 PIN',
    '잠금 방식': '鎖定方式',
    '버전 {version} · 두 번 눌러 GitHub 열기': '版本 {version} · 按兩下開啟 GitHub',
    '이름': '名稱',
    '색상': '顏色',
    '"{category}" 분류를 삭제할까요?': '要刪除「{category}」分類嗎？',
    '분류의 일정을 처리하지 못해 분류를 남겼어요. 다시 시도해 주세요.': '無法處理此分類的行程，因此保留了分類。請再試一次。',
    '일정 {count}개를 삭제할까요? 삭제한 일정은 되돌릴 수 없어요.': '要刪除 {count} 個行程嗎？刪除的行程無法復原。',
    '"{category}" 분류에 일정 {count}개가 있어요. 일정을 어떻게 할까요?':
        '「{category}」分類中有 {count} 個行程。要如何處理這些行程？',
    '다른 분류로 옮기기': '移到其他分類',
    '일정도 모두 삭제': '一併刪除行程',
    '옮길 분류': '移至分類',
    'LMS 일정 {count}개는 지울 수 없어서 그대로 남겨요.': '{count} 個 LMS 行程無法刪除，將維持原狀。',
    'LMS 일정 {count}개는 지울 수 없어서 선택한 분류로 옮겨요.': '{count} 個 LMS 行程無法刪除，將移至所選分類。',
    '닫기': '關閉',
    '입력한 내용을 버릴까요?': '要捨棄輸入的內容嗎？',
    '저장하지 않고 닫으면 입력한 내용이 사라져요.': '如果不儲存就關閉，輸入的內容會消失。',
    '계속 편집': '繼續編輯',
    '버리기': '捨棄',
    '빨강': '紅色',
    '초록': '綠色',
    '파랑': '藍色',
    '검색/필터': '搜尋／篩選',
    '반복 종료': '重複結束',
    '종료 없음': '永不',
    '날짜 정하기': '指定日期',
    '횟수 정하기': '指定次數',
    '반복 간격': '重複間隔',
    '몇 {unit}마다 반복할까요?': '每幾{unit}重複一次？',
    '반복 간격 단위: 일': '天',
    '반복 간격 단위: 주': '週',
    '반복 간격 단위: 개월': '個月',
    '반복 간격 단위: 년': '年',
    '반복 간격 단위: 번': '次',
    '반복 횟수': '重複次數',
    '몇 회 반복할까요?': '要重複幾次？',
    '제목을 입력해야 일정을 저장할 수 있어요.': '請輸入標題後再儲存行程。',
    '종료일은 시작일과 같거나 이후여야 해요.': '結束日期必須等於或晚於開始日期。',
    '종료 시간은 시작 시간보다 늦어야 해요.': '結束時間必須晚於開始時間。',
    '반복 간격은 1 이상이어야 해요.': '重複間隔必須至少為 1。',
    '반복 일정에는 아직 알람을 쓸 수 없어요.': '重複行程目前還不能使用鬧鐘。',
    '알람 지원 상태를 확인하고 있어요.': '正在檢查鬧鐘支援狀態。',
    '이 기기에서는 일정 알람을 쓸 수 없어요.': '此裝置無法使用行程鬧鐘。',
    '시스템 설정에서 Daily의 알람 권한을 허용해 주세요.': '請在系統設定中允許 Daily 使用鬧鐘。',
    '반복 일정 수정': '編輯重複行程',
    '반복 일정 이동': '移動重複行程',
    '어떤 일정을 이동할까요?': '要移動哪些行程？',
    '반복 일정 삭제': '刪除重複行程',
    '일정 삭제': '刪除行程',
    '"{title}" 일정을 삭제할까요?': '要刪除「{title}」嗎？',
    '어떤 일정을 수정할까요?': '要編輯哪些行程？',
    '어떤 일정을 삭제할까요?': '要刪除哪些行程？',
    '이 일정만': '僅此行程',
    '이 일정과 이후 일정': '此行程及之後的行程',
    '전체 반복': '所有行程',
    '전체 삭제': '全部刪除',
    '일정을 옮기는 중': '正在匯入行程',
    '{count}개 캘린더 가져오기': '匯入 {count} 個行事曆',
    '가져올 수 있는 {provider}가 없어요.': '沒有可匯入的{provider}。',
    '가져오기를 마쳤어요. {imported}개를 추가했고, {skipped}개는 이미 있어 건너뛰었어요. {failed}개는 가져오지 못했어요.':
        '匯入完成。已新增 {imported} 個，{skipped} 個重複已略過，{failed} 個無法匯入。',
    '읽지 못한 캘린더: {names}. 다시 가져오면 빠진 일정만 추가해요.':
        '無法讀取的行事曆：{names}。再次匯入時只會新增缺少的行程。',
    '일정 {count}개는 반복을 가져오지 못해 한 번만 추가했어요.': '{count} 個行程無法匯入重複設定，因此只新增了一次。',
    '캘린더 가져오기가 취소됐어요.': '已取消匯入行事曆。',
    '캘린더 권한 요청이 진행 중이에요.': '正在要求行事曆權限。',
    '캘린더 가져오기를 시작하지 못했어요.': '無法開始匯入行事曆。',
    '캘린더 권한이나 연결 상태를 확인해 주세요.': '請檢查行事曆權限或連線狀態。',
    '가져올 캘린더를 선택해 주세요.': '請選擇要匯入的行事曆。',
    '설정에서 Daily의 캘린더 전체 접근을 허용해 주세요.': '請在「設定」中允許 Daily 完整存取行事曆。',
    'Google 계정으로 로그인해 주세요.': '請登入 Google 帳號。',
    'Google 캘린더가 응답하지 않아요. 인터넷 연결을 확인하고 다시 시도해 주세요.':
        'Google 日曆沒有回應。請檢查網路連線後再試一次。',
    'Google 캘린더에서 받은 정보를 읽지 못했어요. 다시 시도해 주세요.': '無法讀取 Google 日曆傳來的資訊。請再試一次。',
    '{title} 불러오기': '載入 {title}',
    '잠겨 있어요.': '目前已鎖定。',
    'PIN 입력': '輸入 PIN',
    'PIN으로 잠금 풀기': '使用 PIN 解鎖',
    '기기의 Face ID, Touch ID, 암호로 확인해요.': '使用 Face ID、Touch ID 或裝置密碼來確認。',
    '기기 잠금으로 풀기': '使用裝置鎖定解鎖',
    '보안 저장소를 확인하지 못했어요. 다시 입력해 주세요.': '無法確認安全儲存空間。請再輸入一次。',
    'PIN 설정을 저장하지 못했어요. 다시 입력해 주세요.': '無法儲存 PIN 設定。請再輸入一次。',
    'PIN이 일치하지 않아요.': 'PIN 不一致。',
    'Daily 잠금을 풀려면 본인 확인이 필요해요.': '解除 Daily 鎖定需要先確認是您本人。',
    '기기 잠금 확인을 완료하지 못했어요.': '無法完成裝置鎖定確認。',
    'PIN 재설정': '重設 PIN',
    '4자리 이상의 새 PIN을 입력해 주세요.': '請輸入至少 4 位數的新 PIN。',
    'PIN을 한 번 더 입력해 주세요.': '請再輸入一次 PIN。',
    '저장된 PIN을 읽지 못했어요. 본인 확인 후 새 PIN을 설정해 주세요.':
        '無法讀取已儲存的 PIN。確認是您本人後，請設定新的 PIN。',
    '기기 잠금으로 확인': '使用裝置鎖定驗證',
    'Google 계정으로 확인': '使用 Google 帳號驗證',
    'Apple 계정으로 확인': '使用 Apple 帳號驗證',
    'Daily PIN을 다시 설정하려면 본인 확인이 필요해요.': '重設 Daily PIN 需要先確認是您本人。',
    '연결된 계정으로 확인하지 못했어요.': '無法使用已連結的帳號確認。',
    '생체인식을 완료하지 못했어요. PIN을 입력해 주세요.': '無法完成生物辨識。請輸入 PIN。',
    '일정이 없어요.': '沒有行程。',
    '시작 시각 · 중지 또는 10분 후 다시 알림': '開始時間・停止或延後 10 分鐘提醒',
    '{time} · 중지 또는 10분 후 다시 알림': '{time}・停止或延後 10 分鐘提醒',
    'Apple 로그인 창을 여는 중이에요.': '正在開啟 Apple 登入。',
    'Apple 로그인을 취소했어요.': '已取消 Apple 登入。',
    'Apple 로그인을 마쳤어요.': 'Apple 登入完成。',
    'Apple 로그인을 마쳤어요. 연결된 Google Drive 동기화를 복원했어요.':
        'Apple 登入完成，已恢復連結的 Google Drive 同步。',
    'Apple 연동을 해지했어요.': '已中斷 Apple 連結。',
    'Google 로그인 창을 여는 중이에요.': '正在開啟 Google 登入。',
    'Google Drive 연결을 취소했어요. 다시 연결할 수 있어요.': '已取消 Google Drive 連線，您可以重新連線。',
    '앱을 벗어난 동안 화면만 가리고, 돌아오면 자동으로 해제해요.': '離開 App 時隱藏內容，返回時自動解除。',
    'Daily 전용 PIN으로 잠그고, 생체인식을 함께 쓸 수도 있어요.': '使用 Daily 專用 PIN 鎖定，也可選擇搭配生物辨識。',
    'Touch ID, Apple Watch 또는 암호로 확인해요.': '使用 Touch ID、Apple Watch 或密碼確認。',
    '생체인식 또는 기기 잠금으로 확인해요.': '使用生物辨識或裝置鎖定確認。',
    '기기의 Face ID, Touch ID 또는 기기 비밀번호로 확인해요.': '使用 Face ID、Touch ID 或裝置密碼確認。',
    '일정 알림, 아침 브리핑, D-day 알림': '行程提醒、晨間摘要與 D-day 提醒',
    'Apple, Google, 동기화 및 계정 관리': 'Apple、Google、同步與帳號管理',
    '월 달력의 각 날짜에 음력 날짜를 함께 표시해요.': '在月份行事曆的每個日期旁顯示農曆日期。',
    '위아래 스크롤에서는 월 경계가 분명하지 않아 쓸 수 없어요.': '上下捲動時月份邊界會不清楚，所以無法使用。',
    '월간 달력의 첫 주와 마지막 주에 이전·다음 달 날짜를 표시해요.': '在月份行事曆的第一週與最後一週顯示相鄰月份。',
    '앱을 다시 열 때 본인인지 확인해요.': '重新開啟 App 時會確認是不是本人。',
    'Apple 캘린더 또는 Google 캘린더에서 가져와요.': '從 Apple 行事曆或 Google 日曆匯入。',
    'Samsung 캘린더 또는 Google 캘린더에서 가져와요.': '從 Samsung 行事曆或 Google 日曆匯入。',
    '달력과 일정 목록에 D-day를 함께 보여 줘요.': '在行事曆與行程列表中顯示 D-day。',
    '매일 정한 시간에 오늘 일정을 알려줘요.': '每天在指定時間顯示今日行程。',
    'GitHub 페이지를 열지 못했어요.': '無法開啟 GitHub 頁面。',
    '잠금 방식을 바꿀까요?': '要變更鎖定方式嗎？',
    '0 이상의 숫자를 입력해 주세요.': '請輸入大於或等於 0 的數字。',
    '{count} 이상의 숫자를 입력해 주세요.': '請輸入大於或等於 {count} 的數字。',
    '{count} 이하의 숫자를 입력해 주세요.': '請輸入小於或等於 {count} 的數字。',
    'PIN이 더 길면 이어서 입력하고, 틀렸으면 지우고 다시 입력해 주세요.':
        '如果 PIN 更長，請繼續輸入；如果輸入錯誤，請清除後重新輸入。',
    'Touch ID 또는 Apple Watch로 Daily PIN 잠금을 풀어요.':
        '使用 Touch ID 或 Apple Watch 解除 Daily PIN 鎖定。',
    '생체인식으로 Daily PIN 잠금을 풀어요.': '使用生物辨識解除 Daily PIN 鎖定。',
    '시스템 알림 설정을 열지 못했어요. 기기 설정에서 Daily 알림을 허용해 주세요.':
        '無法開啟通知設定，請在系統設定中允許 Daily 通知。',
    'Android에서는 시스템 설정 > 앱 > Daily > 알림에서 허용을 켜 주세요.':
        '在 Android 上，請到「設定 > 應用程式 > Daily > 通知」開啟允許。',
    '종일 일정은 설정의 종일 알림 시간에 맞춰 알려 드려요.': '全天行程會依照設定中的全天提醒時間通知。',
    '켜면 알림 권한을 묻고, 시작할 때 소리로 알려요.': '開啟後會詢問通知權限，並在開始時以聲音提醒。',
    '켜면 알람 권한을 묻고, 시작할 때 알림 대신 알람이 울려요.': '開啟後會詢問鬧鐘權限，開始時會以鬧鐘代替通知。',
    '선택한 시각에 소리로 알려요. 나중에 다시 울리게 할 수도 있어요.': '在選定時間以聲音提醒，也可以稍後再次提醒。',
    '시작할 때 소리로 알려요. 나중에 다시 울리게 할 수도 있어요.': '開始時以聲音提醒，也可以稍後再次提醒。',
    '선택한 시각에 시스템 알람이 울려요.': '系統鬧鐘會在選定時間響起。',
    '시작할 때 알림 대신 알람이 울려요.': '開始時會以鬧鐘代替通知。',
    'Google Drive에 연결했어요.': 'Google Drive 連線完成。',
    'Google Drive와 동기화 중 · 저장된 일정을 쓸 수 있어요.':
        '正在與 Google Drive 同步 · 可使用已儲存的行程。',
    'Google Drive의 복원 정보를 확인하지 못했어요. 연결을 확인하고 다시 시도해 주세요.':
        '無法確認 Google Drive 的還原資訊。請檢查連線後再試一次。',
    '데이터를 업데이트하지 못했어요. 기존 데이터는 그대로예요.': '無法更新資料。現有資料沒有變動。',
    '중단된 데이터 업데이트를 확인해야 해요. 기존 파일은 그대로 두었어요.': '需要確認被中斷的資料更新。現有檔案都已保留。',
    '업데이트를 완료하지 못했어요.': '無法完成更新。',
    '일정 변경은 저장했어요. 알림이나 다른 기기 반영을 일부 마치지 못했어요.': '行程變更已儲存。部分後續處理（如提醒與同步）尚未完成。',
    'Apple 로그인은 iPhone, iPad, macOS에서 쓸 수 있어요.':
        'Apple 登入可在 iPhone、iPad 和 macOS 上使用。',
    '이 기기에서는 Apple 로그인을 쓸 수 없어요. Apple ID 설정과 앱 권한을 확인해 주세요.':
        '此裝置無法使用 Apple 登入。請確認 Apple ID 設定和 App 權限。',
    'Apple 로그인 정보에 계정이 없어요. 다시 시도해 주세요.': 'Apple 登入資訊中沒有帳號。請再試一次。',
    '이 기기에서는 Apple 로그인을 쓸 수 없어요. OS 버전과 Apple ID 설정을 확인해 주세요.':
        '此裝置無法使用 Apple 登入。請確認系統版本和 Apple ID 設定。',
    'Apple 로그인에 실패했어요. Apple ID 상태와 인터넷 연결을 확인해 주세요.':
        'Apple 登入失敗。請確認 Apple ID 狀態和網路連線。',
    'Apple 로그인 결과가 올바르지 않아요. 다시 시도해 주세요.': 'Apple 登入的結果不正確。請再試一次。',
    'Apple 로그인을 마치지 못했어요. 다시 시도해 주세요.': 'Apple 登入未能完成。請再試一次。',
    '지금은 Apple 로그인 창을 열 수 없어요. 앱을 다시 열고 시도해 주세요.':
        '目前無法開啟 Apple 登入。請重新開啟 App 後再試。',
    'Apple 로그인 정보를 처리하지 못했어요. 다시 시도해 주세요.': '無法處理 Apple 登入資訊。請再試一次。',
    'Apple로 로그인하지 못했어요. 잠시 후 다시 시도하거나 Google로 계속해 주세요.':
        '無法使用 Apple 登入。請稍後再試，或使用 Google 繼續。',
    'Apple 로그인을 완료하지 못했어요. 다시 시도해 주세요.': '無法完成 Apple 登入。請再試一次。',
    '처리하지 못했어요. 잠시 후 다시 시도해 주세요.': '無法完成，請稍後再試一次。',
    '아침 브리핑 알림 예약을 바꾸지 못했어요. 알림 권한을 확인한 뒤 다시 시도해 주세요.':
        '無法更新晨間摘要通知，請確認通知權限後再試。',
    '네트워크 연결을 확인한 뒤 다시 시도해 주세요.': '請檢查網路連線後再試。',
    'Google Drive 연결이 끊겼어요. 다시 연결해 주세요.': 'Google Drive 連線已中斷。請重新連線。',
    'Google Drive 권한이 부족해요. 다시 연결해서 권한을 허용해 주세요.':
        'Google Drive 權限不足。請重新連線並允許存取。',
    'Google Drive 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.': 'Google Drive 的要求太多了，請稍後再試。',
    'Google Drive가 잠시 불안정해요. 잠시 후 다시 시도해 주세요.': 'Google Drive 回應不穩定，請稍後再試。',
    'PIN은 4자리 이상이어야 해요.': 'PIN 至少需要 4 位數。',
    'PIN이 일치하지 않아요. 다시 입력해 주세요.': 'PIN 不一致。請再輸入一次。',
    '마지막 동기화: {time}': '上次同步：{time}',
    '새 일정에 알림을 자동으로 추가하지 않아요.': '不會自動為新行程加入提醒。',
    'Apple 캘린더': 'Apple 行事曆',
    'Samsung 캘린더': 'Samsung 行事曆',
    '지도에서 열기': '在地圖中開啟',
    '선택한 지도 서비스의 웹사이트가 기본 브라우저에서 열려요.': '所選地圖服務的網站會在預設瀏覽器中開啟。',
    '카카오맵': 'KakaoMap',
    '네이버지도': 'NAVER 地圖',
    'Apple 지도': 'Apple 地圖',
    '내 캘린더': '我的行事曆',
    '제목 없음': '無標題',
    'Google 로그인이 이미 진행 중이에요.': 'Google 登入已在進行中。',
    'Google 로그인 창을 열지 못했어요. 다시 시도해 주세요.': '無法開啟 Google 登入視窗，請再試一次。',
    'Google 캘린더': 'Google 日曆',
    '공휴일': '國定假日',
    '신정': '元旦',
    '삼일절': '三一節',
    '노동절': '勞動節',
    '어린이날': '兒童節',
    '현충일': '顯忠日',
    '제헌절': '制憲節',
    '광복절': '光復節',
    '개천절': '開天節',
    '한글날': '韓文日',
    '성탄절': '聖誕節',
    '설날 연휴': '春節連假',
    '설날': '春節',
    '부처님 오신 날': '佛誕日',
    '추석 연휴': '秋夕連假',
    '추석': '秋夕',
    '대체공휴일': '補假',
    '반복 없음': '不重複',
    '매일': '每天',
    '매주': '每週',
    '매월': '每月',
    '매년': '每年',
    '반복 종료일': '重複結束日期',
    '{count}회': '{count} 次',
    '{count}일마다': '每 {count} 天',
    '{count}주마다': '每 {count} 週',
    '{count}개월마다': '每 {count} 個月',
    '{count}년마다': '每 {count} 年',
    '{count}번마다': '每 {count} 次',
    'Daily 개선 참여': '協助改善 Daily',
    '연결된 계정, Google Drive 백업, 이 기기의 일정과 설정이 모두 지워져요. 되돌릴 수 없어요.':
        '已連結的帳號、Google Drive 備份，以及此裝置上的行程與設定都會刪除。此操作無法復原。',
    'Daily를 어떻게\n시작할까요?': '要如何\n開始使用 Daily？',
    'Google 계정 연결을 해제할까요? Google Drive 백업은 그대로 두거나 함께 삭제할 수 있어요.':
        '要中斷 Google 帳號連結嗎？您可以保留或一併刪除 Google Drive 備份。',
    '학교 LMS에서 가져온 일정, 대학 설정, 시간표 화면, 일정 템플릿은 같은 계정을 다시 연결할 때까지 보이지 않아요. 지워지지는 않아요.':
        '從學校 LMS 匯入的行程、大學設定、課表畫面和行程範本，在重新連結同一個帳號之前不會顯示，但不會被刪除。',
    '이 기기에 보관 중인 시간표가 있어요. 전에 연결한 Google 계정을 다시 연결하면 보여요.':
        '此裝置上保留著課表。重新連結之前使用的 Google 帳號就會顯示。',
    'Google 연결은 앱 전용 Drive 저장 공간의 백업과 동기화, 버그 제보의 연락처, 오류 보고의 계정 확인에 써요. 일반 Drive 파일은 읽거나 바꾸지 않아요.':
        'Google 連結用於 App 專用 Drive 儲存空間的備份與同步、問題回報的聯絡方式，以及錯誤回報的帳號確認，不會讀取或修改一般 Drive 檔案。',
    'Google 연결은 앱 전용 Drive 저장 공간의 백업과 동기화, Google 캘린더 가져오기, 버그 제보의 연락처, 오류 보고의 계정 확인에 써요. 일반 Drive 파일은 읽거나 바꾸지 않아요.':
        'Google 連結用於 App 專用 Drive 儲存空間的備份與同步、從 Google 日曆匯入、問題回報的聯絡方式，以及錯誤回報的帳號確認，不會讀取或修改一般 Drive 檔案。',
    'Siri 단축어 추가하기': '加入 Siri 捷徑',
    'Siri나 단축어로 Daily 작업을 하면 날짜별 기록이 여기에 보여요.':
        '用 Siri 或捷徑操作 Daily 後，記錄會依日期顯示在這裡。',
    'Siri와 Daily': 'Siri 與 Daily',
    '{month} · 일정 {count}개': '{month} · {count} 個行程',
    '가져올 캘린더를 선택하면 일정과 기존 분류 색상을 Daily에 복사해요.':
        '選取要匯入的行事曆後，會將行程與既有分類顏色複製到 Daily。',
    '개인정보 및 잠금': '隱私與鎖定',
    '기타': '其他',
    'Google 계정을 연결해야 일정이 백업되고 다른 기기에서도 똑같이 보여요. 계정 없이 이 기기에서만 시작할 수도 있어요.':
        '連結 Google 帳號後，行程會備份，並在其他裝置上顯示相同內容。也可以不使用帳號，僅在此裝置開始。',
    'Google Drive에 연결돼 있지 않아 지금 일정은 백업되지 않아요. 로그아웃하면 이 기기의 일정과 설정이 지워지고, 백업하지 않은 내용은 되돌릴 수 없어요.':
        '尚未連結 Google Drive，因此目前的行程不會備份。登出後會刪除此裝置上的行程與設定，未備份的內容無法復原。',
    "일정을 남기려면 먼저 Google 계정을 연결해 백업하거나, 로그아웃 대신 'Apple 연동 해지'를 눌러 주세요.":
        '若要保留行程，請先連結 Google 帳號並備份，或改選「中斷 Apple 連結」而不要登出。',
    '권한 설정을 마치지 못했어요. 나중에 설정에서 다시 시도할 수 있어요.': '無法完成權限設定。稍後可在「設定」中重試。',
    '권한은 나중에 설정에서 다시 요청하거나 바꿀 수 있어요.': '稍後可在「設定」中再次要求或變更權限。',
    '기록부터 완료까지': '從記錄到完成',
    '나중에': '稍後',
    'Daily를 더 좋게 만드는 데\n참여할까요?': '要一起讓 Daily\n變得更好嗎？',
    '동의하면 사용 흐름과 성능 문제를 익명으로 살펴봐요. 더 빠르고 안정적인 Daily를 만드는 데 써요.':
        '若您同意，我們會匿名查看使用流程與效能問題，用來讓 Daily 更快速、更穩定。',
    '마지막 단계': '最後一步',
    '말 한마디로\n일정을 관리하세요.': '用一句話\n管理您的行程。',
    '버전 정보, GitHub, 버그 제보를 확인해요.': '查看版本資訊、GitHub 與錯誤回報。',
    '분류 설정': '分類設定',
    '사용 흐름': '使用流程',
    '색상, 표시 여부, 일정 정렬 순서를 관리해요.': '管理顏色、顯示狀態與行程排序。',
    '선택을 저장하지 못했어요. 다시 시도해 주세요.': '無法儲存您的選擇，請再試一次。',
    '성능 개선': '效能改善',
    '시그널 단축어를 추가하면 Siri에게 일정을 묻거나 추가하고 수정할 수 있어요.':
        '加入 Signal 捷徑後，可以透過 Siri 查詢、新增或修改行程。',
    '시작 전 알림과 브리핑': '開始前提醒與摘要',
    '아직 Google Drive에 백업되지 않은 변경이 있을 수 있어요. 그래도 이 기기의 데이터를 삭제하고 로그아웃할까요?':
        '可能仍有尚未備份到 Google Drive 的變更。仍要刪除此裝置上的資料並登出嗎？',
    '알림 및 알람 허용': '允許通知與鬧鐘',
    '알림과 알람을\n준비할까요?': '要設定通知\n與鬧鐘嗎？',
    '앱 정보 및 지원': 'App 資訊與支援',
    '언어, 테마, 글자 크기와 달력 표시 방식을 정해요.': '設定語言、主題、文字大小與行事曆顯示方式。',
    '연락처 보호': '聯絡資訊保護',
    '예: “시리야 시그널, 내일 오전 9시에 헬스장 일정 추가해줘.”':
        '例如：「Siri，Signal，新增明天上午 9 點的健身房行程。」',
    '오늘을 더\n가볍게 정리하세요.': '更輕鬆地\n整理今天。',
    '오류 종류와 걸리는 시간': '錯誤類型與所需時間',
    '월간, 주간, 일간 보기': '月、週、日檢視',
    '이 기기의 모든 일정과 설정을 삭제하고 시작 화면으로 돌아가요.': '刪除此裝置上的所有行程與設定，然後返回開始畫面。',
    '이 기기의 일정, 설정, 로그인 정보를 삭제하고 시작 화면으로 돌아가요. Google Drive 백업은 삭제하지 않아요.':
        '刪除此裝置上的行程、設定與登入資訊，然後返回開始畫面。Google Drive 備份不會刪除。',
    '익명 분석 데이터와 앱 잠금을 관리해요.': '管理匿名分析資料與 App 鎖定。',
    '익명 분석 허용': '允許匿名分析',
    '이 분석에는 일정 내용, 검색어, 계정 정보, 위치, 광고 식별자를 넣지 않아요. 언제든 설정에서 바꿀 수 있어요.':
        '此分析不包含行程內容、搜尋字詞、帳號資訊、位置或廣告識別碼。您可以隨時在「設定」中變更。',
    '일정 알림': '行程提醒',
    '일정 알림과 아침 브리핑을 받으려면 알림 권한이 필요해요. 지원되는 기기에서는 일정별 알람도 쓸 수 있어요.':
        '行程提醒與晨間摘要需要通知權限。支援的裝置也可使用個別行程鬧鐘。',
    '일정과 할 일': '行程與待辦事項',
    '일정과 할 일을 한곳에서 보고, 필요한 순간에만 알림을 받으세요.': '在同一處查看行程與待辦事項，並只在需要時接收通知。',
    '일정을 불러오지 못했어요. 다시 시도해 주세요.': '無法載入行程。請再試一次。',
    '지원 기기에서 선택 사용': '可在支援的裝置選用',
    '표시 옵션': '顯示選項',
    '필요한 순간 놓치지 않기': '不錯過重要時刻',
    '한눈에 보는 일정': '一眼掌握行程',
    '화면과 달력': '顯示與行事曆',
    '보기': '顯示',
    '화면과 기능 사용': '畫面與功能使用',
    '저장된 정보로 다시 로그인': '以已儲存的資訊重新登入',
    '비밀번호 표시': '顯示密碼',
    '비밀번호 숨기기': '隱藏密碼',
    '제보 내용이 너무 길어요. 내용을 줄여 다시 시도해 주세요.': '回報內容過長，請縮短後再試一次。',
    '학교가 공개한 주관 학과 정보가 없어요.': '學校尚未公開開課系所資訊。',
    '기존 분류가 없어요. 분류를 다시 선택해 주세요.': '原分類已不存在，請重新選擇分類。',
    '대학교를 선택하세요.': '請選擇大學。',
    '로그인 정보 저장·변경': '儲存／變更登入資訊',
    '마감': '截止',
    '비밀번호': '密碼',
    '선택한 학사 정보': '已選擇的學籍資訊',
    '인제대학교': '仁濟大學',
    '홍익대학교': '弘益大學',
    '우송대학교': '又松大學',
    '선문대학교': '鮮文大學',
    '대전대학교': '大田大學',
    '인천가톨릭대학교': '仁川天主教大學',
    '이화여자대학교': '梨花女子大學',
    '을지대학교': '乙支大學',
    '한세대학교': '漢世大學',
    '협성대학교': '協成大學',
    '성결대학교': '聖潔大學',
    '상지대학교': '尚志大學',
    '남부대학교': '南部大學',
    '강남대학교': '江南大學',
    '배재대학교': '培材大學',
    '서울대학교': '首爾大學',
    '아주대학교': '亞洲大學',
    '중앙대학교': '中央大學',
    '세종대학교': '世宗大學',
    '서경대학교': '西京大學',
    '다빈치캠퍼스': '達文西校區',
    'Daily 완료 표시': '在 Daily 標記完成',
    '초기화': '重設',
    '추가': '新增',
    '대학 1개': '1 所大學',
    '대학 {count}개': '{count} 所大學',
    '단과대 정보가 없어 학과 이름으로 묶었어요': '沒有學院資料，已依系所名稱分組',
    '달력, 일정, 위젯, 아침 브리핑에 시각을 표시하는 방식을 정해요.': '設定日曆、行程、小工具和早晨簡報中的時間顯示方式。',
    '이 기기 자동 로그인': '此裝置自動登入',
    '이 기기 자동 로그인 설정': '此裝置自動登入設定',
    '이 기기에 저장하고 자동 로그인하는 데 동의합니다.': '我同意在此裝置儲存登入資訊並自動登入。',
    '이 기기의 저장된 로그인 정보 삭제': '刪除此裝置已儲存的登入資訊',
    '이전 위젯 작업의 반복 일정을 찾지 못했어요. 새로 고친 위젯에서 다시 선택해 주세요.':
        '找不到先前小工具操作的重複行程。請在重新整理後的小工具再選一次。',
    '일정이 바뀌었어요. 다시 확인해 주세요.': '行程已變更。請再確認一次。',
    '자동 로그인을 잠시 멈췄어요. 비밀번호와 추가 확인 단계를 살펴본 뒤 ‘저장된 정보로 다시 로그인’을 누르거나 로그인 정보를 다시 저장해 주세요.':
        '自動登入已暫停。請確認密碼或額外驗證後，按「以已儲存的資訊重新登入」，或再次儲存登入資訊。',
    '저장하고 연결': '儲存並連線',
    '전체': '全部',
    '전체 학과': '全部系所',
    '전체 지역': '全部地區',
    '제목·마감·제출 상태는 학교에서 새로 가져와요. Daily의 메모·분류·알림·완료 표시는 따로 보관돼요.':
        '標題、期限與提交狀態會由學校更新。Daily 的備註、分類、提醒與完成標記會另外保留。',
    '지역 선택': '選擇地區',
    '학과 선택': '選擇系所',
    '학과·전공 선택': '選擇系所／主修',
    '기타·공통': '其他・共同',
    '단과대·학과 선택': '選擇學院／系所',
    'Linux에서는 학교 LMS에 로그인할 수 없어요. 다른 기기에서 연결하면 일정이 동기화돼요.':
        '在 Linux 上無法登入學校 LMS。在其他裝置上連線後，行程會同步到這裡。',
    '이 대학의 LMS 연결은 아직 지원하지 않아요.': '尚未支援此大學的 LMS 連線。',
    'Daily 계정 탈퇴가 끝났어요.': 'Daily 帳號已刪除。',
    'Google Drive 계정 정보를 확인하지 못했어요.': '無法確認 Google Drive 帳號資訊。',
    'Google Drive 계정 정보를 확인하지 못했어요. 다시 연결해 주세요.':
        '無法確認 Google Drive 帳號資訊。請重新連結。',
    'Google Drive 계정이 바뀌었어요.': 'Google Drive 帳號已變更。',
    'Google Drive 권한 승인이 끝나지 않았어요. 다시 연결해 주세요.': 'Google Drive 權限尚未完成授權。請重新連結。',
    'Google Drive 권한 승인이 끝나지 않았어요. 승인 창을 닫았다면 다시 연결해 주세요.':
        'Google Drive 權限尚未完成授權。如果已關閉授權視窗，請重新連結。',
    'Google Drive 권한을 확인하지 못했어요. 다시 연결해 주세요.': '無法確認 Google Drive 權限。請重新連結。',
    'Google Drive 저장 공간이 부족해요. 공간을 비운 뒤 다시 동기화해 주세요.':
        'Google Drive 儲存空間不足。請釋出空間後再同步一次。',
    'Google Drive 동기화를 마치지 못했어요. 잠시 후 다시 시도해 주세요.':
        '無法完成與 Google Drive 的同步。請稍後再試。',
    'Google Drive 백업이 바뀌었어요. 다시 동기화해 주세요.': 'Google Drive 備份已變更。請再同步一次。',
    'Google Drive 변경 확인 정보를 가져오지 못했어요.': '無法取得 Google Drive 的變更確認資訊。',
    'Google Drive 변경 확인 정보를 갱신하지 못했어요.': '無法更新 Google Drive 的變更確認資訊。',
    'Google Drive 설정 백업이 손상되었어요.': 'Google Drive 的設定備份已損毀。',
    'Google Drive 연결 결과를 확인하지 못했어요. 다시 시도해 주세요.':
        '無法確認 Google Drive 的連結結果。請再試一次。',
    'Google Drive 연결 결과를 확인하지 못했어요. 이 창을 닫고 다시 시도해 주세요.':
        '無法確認 Google Drive 的連結結果。請關閉此視窗後再試一次。',
    'Google Drive 연결 설정이 아직 준비되지 않았어요.': 'Google Drive 連線設定尚未準備好。',
    'Google Drive 연결 설정이 아직 준비되지 않았어요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        'Google Drive 連線設定尚未準備好。請更新 App 後再試一次。',
    'Google Drive 연결 정보가 저장되어 있지 않아요. 다시 연결해 주세요.':
        '尚未儲存 Google Drive 的連結資訊。請重新連結。',
    'Google Drive 연결 정보를 확인하지 못했어요. 다시 연결해 주세요.':
        '無法確認 Google Drive 的連結資訊。請重新連結。',
    'Google Drive 연결 화면을 열지 못했어요. 앱을 다시 열고 연결 버튼을 눌러 주세요.':
        '無法開啟 Google Drive 連結畫面。請重新開啟 App，再點選連結按鈕。',
    'Google Drive에 연결하지 못했어요. 다시 시도해 주세요.': '無法連線到 Google Drive。請再試一次。',
    'Google Drive 연결을 마치지 못했어요. 다시 연결해 주세요.': '無法完成 Google Drive 的連結。請重新連結。',
    'Google Drive 연결을 취소했어요.': '已取消 Google Drive 的連結。',
    'Google Drive 연결을 취소했어요. 이 창을 닫고 Daily로 돌아가 주세요.':
        '已取消 Google Drive 的連結。請關閉此視窗，回到 Daily。',
    'Google Drive 연결이 끝나지 않았어요. 연결 창을 닫았다면 연결 버튼을 다시 눌러 주세요.':
        'Google Drive 連結尚未完成。如果已關閉視窗，請再點選一次連結按鈕。',
    'Google Drive 연결이 너무 오래 걸렸어요.': '連結 Google Drive 花了太久時間。',
    'Google Drive 연결이 너무 오래 걸렸어요. 네트워크를 확인한 뒤 다시 시도해 주세요.':
        '連結 Google Drive 花了太久時間。請確認網路後再試一次。',
    'Google Drive 연결이 너무 오래 걸렸어요. 브라우저 창을 닫고 다시 시도해 주세요.':
        '連結 Google Drive 花了太久時間。請關閉瀏覽器視窗後再試一次。',
    'Google Drive 일정 백업이 손상되었어요.': 'Google Drive 的行程備份已損毀。',
    'Google Drive 파일의 변경 확인 정보를 받지 못했어요. 기존 데이터는 덮어쓰지 않았어요.':
        '無法取得 Google Drive 檔案的變更確認資訊。現有資料未被覆寫。',
    'Google Drive에 연결됐어요. 이 창을 닫고 Daily로 돌아가 주세요.':
        '已連結 Google Drive。請關閉此視窗，回到 Daily。',
    'Google Drive에서 백업 파일을 찾지 못했어요. 다시 동기화해 주세요.':
        '在 Google Drive 找不到備份檔案。請再同步一次。',
    'Google 계정 상태를 준비하지 못했어요. 앱을 다시 열고 연결 버튼을 눌러 주세요.':
        '無法準備好 Google 帳號。請重新開啟 App，再點選連結按鈕。',
    'Google 계정 연결이 취소됐거나 계정이 바뀌었어요.': 'Google 帳號的連結已取消，或帳號已變更。',
    'Google 계정 이메일을 확인하지 못했어요.': '無法確認 Google 帳號的電子郵件。',
    'Google 계정 정보를 볼 권한이 없어요. 다시 연결해 주세요.': '沒有查看 Google 帳號資訊的權限。請重新連結。',
    'Google 계정 정보를 확인하지 못했어요. 다시 연결해 주세요.': '無法確認 Google 帳號資訊。請重新連結。',
    'Google 계정 확인이 너무 오래 걸렸어요. 다시 시도해 주세요.': '確認 Google 帳號花了太久時間。請再試一次。',
    'Google 계정이 잠시 불안정해요. 잠시 후 다시 시도해 주세요.': 'Google 帳號暫時不穩定。請稍後再試。',
    'Google 로그아웃 기록을 저장하지 못했어요. 다시 시도해 주세요.': '無法儲存 Google 登出記錄。請再試一次。',
    'Google 로그인 정보를 기기에 안전하게 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.':
        '無法將 Google 登入資訊安全地儲存在此裝置。請更新 App 後重新連結。',
    'Google 로그인 정보를 안전하게 저장하지 못했어요. 기기 보안 설정을 확인한 뒤 다시 시도해 주세요.':
        '無法安全地儲存 Google 登入資訊。請確認裝置的安全設定後再試一次。',
    'Google 로그인 창이 아직 열려 있어요. 창을 닫고 다시 시도해 주세요.': 'Google 登入視窗仍開著。請關閉視窗後再試一次。',
    'Google 연동과 Drive 백업을 삭제했어요.': '已刪除 Google 連結與 Drive 備份。',
    'Google 연동을 해지했어요. Drive 백업은 그대로 있어요.': '已解除 Google 連結。Drive 備份仍然保留。',
    'Google 요청이 너무 많아요. 잠시 후 다시 시도해 주세요.': 'Google 的請求太多。請稍後再試。',
    'LMS 일정의 계정 정보를 확인하지 못했어요.': '無法確認 LMS 行程的帳號資訊。',
    'iOS Google Drive 연결 설정이 맞지 않아요. 앱을 업데이트한 뒤 다시 시도해 주세요.':
        'iOS 的 Google Drive 連線設定不符。請更新 App 後再試一次。',
    'iOS에서 Google Drive 연결 설정이 아직 준비되지 않았어요. 지금은 이 기기에만 저장해서 쓸 수 있어요.':
        'iOS 上的 Google Drive 連線設定尚未準備好。目前只能儲存在此裝置使用。',
    'iOS에서 Google 로그인 정보를 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.':
        '無法在 iOS 儲存 Google 登入資訊。請更新 App 後重新連結。',
    'macOS에서 Google Drive 연결 설정이 아직 준비되지 않았어요. 지금은 이 기기에만 저장해서 쓸 수 있어요.':
        'macOS 上的 Google Drive 連線設定尚未準備好。目前只能儲存在此裝置使用。',
    'macOS에서 Google 로그인 정보를 저장하지 못했어요. 앱을 업데이트한 뒤 다시 연결해 주세요.':
        '無法在 macOS 儲存 Google 登入資訊。請更新 App 後重新連結。',
    '기기에 저장된 Google 계정의 Drive 권한을 확인하지 못했어요. 계정 상태를 확인한 뒤 다시 연결해 주세요.':
        '無法確認此裝置上 Google 帳號的 Drive 權限。請確認帳號狀態後重新連結。',
    '기기의 Google 설정 문제로 연결하지 못했어요. Google Play 서비스와 계정 상태를 확인해 주세요.':
        '因為裝置上的 Google 設定問題而無法連結。請確認 Google Play 服務與帳號狀態。',
    '네트워크 연결이 느려서 마치지 못했어요. 연결을 확인한 뒤 다시 시도해 주세요.': '網路太慢，無法完成。請確認連線後再試一次。',
    '다른 기기에 더 새로운 변경이 있어 일부 백업을 미뤘어요. 복원한 뒤 다시 백업해 주세요.':
        '其他裝置有較新的變更，所以部分備份先暫緩。請先還原，再重新備份。',
    '동기화를 마치지 못했어요. 잠시 후 다시 시도해 주세요.': '無法完成同步。請稍後再試。',
    '동기화를 취소했어요.': '已取消同步。',
    '동시에 변경된 설정이 있어요. 다시 동기화해 주세요.': '有設定同時被變更。請再同步一次。',
    '동시에 변경된 일정 템플릿이 있어요. 다시 동기화해 주세요.': '有行程範本同時被變更。請再同步一次。',
    '동시에 변경된 일정이 있어요. 다시 동기화해 주세요.': '有行程同時被變更。請再同步一次。',
    '동시에 변경된 잊모기가 있어요. 다시 동기화해 주세요.': '有Imogi同時被變更。請再同步一次。',
    '동시에 변경된 파일이 있어요. 다시 동기화해 주세요.': '有檔案同時被變更。請再同步一次。',
    '로그인한 Google 계정과 Drive 권한을 허용한 계정이 달라요. 같은 계정으로 다시 연결해 주세요.':
        '登入的 Google 帳號與允許 Drive 權限的帳號不同。請用同一個帳號重新連結。',
    '이 기기 데이터를 모두 지웠어요.': '已刪除此裝置的所有資料。',
    '아직 동기화되지 않은 변경이 남아 있어요. 다시 시도해 주세요.': '還有尚未同步的變更。請再試一次。',
    '아직 동기화되지 않은 일정 템플릿 변경이 남아 있어요. 다시 시도해 주세요.': '還有尚未同步的行程範本變更。請再試一次。',
    '아직 동기화되지 않은 잊모기 변경이 남아 있어요. 다시 시도해 주세요.': '還有尚未同步的Imogi變更。請再試一次。',
    '아직 합쳐지지 않은 설정 변경이 남아 있어요. 복원한 뒤 다시 백업해 주세요.': '還有尚未合併的設定變更。請先還原，再重新備份。',
    '어제 일정 보기': '查看昨天的行程',
    '이 기기에서는 Google Drive 연결을 지원하지 않아요.': '此裝置不支援 Google Drive 連結。',
    '이 기기의 저장 방식이 삭제 기록을 지원하지 않아요. 앱을 업데이트해 주세요.': '此裝置的儲存方式不支援刪除記錄。請更新 App。',
    'PIN 대신 Touch ID 또는 Apple Watch로 잠금을 해제할 수 있어요.':
        '可用 Touch ID 或 Apple Watch 代替 PIN 解鎖。',
    'PIN 대신 생체인식으로 잠금을 해제할 수 있어요.': '可用生物辨識代替 PIN 解鎖。',
    'PIN 대신 생체인식 또는 기기 잠금으로 잠금을 해제할 수 있어요.': '可用生物辨識或裝置鎖定代替 PIN 解鎖。',
    'PIN 대신 Face ID 또는 Touch ID로 잠금을 해제할 수 있어요.':
        '可用 Face ID 或 Touch ID 代替 PIN 解鎖。',
    '이 기기에서 쓸 수 있는 생체인식이 없어요.': '此裝置沒有可用的生物辨識。',
    'Apple 계정 연결을 끊을까요? 이 기기의 일정은 그대로예요.': '要中斷 Apple 帳號連結嗎？此裝置上的行程會維持不變。',
    'iCloud 저장 기능이 추가되면 사용할 수 있어요.': 'iCloud 儲存功能推出後即可使用。',
    'D-day 표시가 켜진 일정에 적용해요.': '套用於已開啟 D-day 顯示的行程。',
    'PIN을 4자리 이상 입력해 주세요.': '請輸入至少 4 位數的 PIN。',
  },
};
