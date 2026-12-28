import '../../features/events/domain/calendar_event.dart';
import '../../features/events/domain/event_category.dart';
import '../academic/academic_profile.dart';

/// LMS 과제 마감 알림: 마감 [hoursBefore]시간 전부터 [intervalHours]시간 간격으로 [count]번.
class LmsDueReminder {
  const LmsDueReminder({
    this.enabled = false,
    this.hoursBefore = 24,
    this.intervalHours = 6,
    this.count = 2,
  });

  static const maxHoursBefore = 168;
  static const maxCount = 10;

  final bool enabled;
  final int hoursBefore;
  final int intervalHours;
  final int count;

  /// 사용자가 정한 값에서 만든 "마감 몇 분 전" 목록. 꺼져 있으면 비어 있다.
  List<int> get minutesBefore {
    if (!enabled) return const [];
    final minutes = <int>{};
    for (var i = 0; i < count; i++) {
      final hours = hoursBefore - i * intervalHours;
      if (hours < 0) break;
      minutes.add(hours * 60);
    }
    return minutes.toList()..sort();
  }

  LmsDueReminder copyWith({
    bool? enabled,
    int? hoursBefore,
    int? intervalHours,
    int? count,
  }) => LmsDueReminder(
    enabled: enabled ?? this.enabled,
    hoursBefore: hoursBefore ?? this.hoursBefore,
    intervalHours: intervalHours ?? this.intervalHours,
    count: count ?? this.count,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'hoursBefore': hoursBefore,
    'intervalHours': intervalHours,
    'count': count,
  };

  factory LmsDueReminder.fromJson(Object? json) {
    if (json is! Map) return const LmsDueReminder();
    int value(String key, int fallback, int min, int max) {
      final raw = json[key];
      return raw is int ? raw.clamp(min, max) : fallback;
    }

    return LmsDueReminder(
      enabled: json['enabled'] == true,
      hoursBefore: value('hoursBefore', 24, 1, maxHoursBefore),
      intervalHours: value('intervalHours', 6, 1, maxHoursBefore),
      count: value('count', 2, 1, maxCount),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LmsDueReminder &&
      other.enabled == enabled &&
      other.hoursBefore == hoursBefore &&
      other.intervalHours == intervalHours &&
      other.count == count;

  @override
  int get hashCode => Object.hash(enabled, hoursBefore, intervalHours, count);
}

enum AppLanguage {
  system,
  korean,
  english,
  japanese,
  traditionalChinese;

  static AppLanguage fromName(String? name) {
    return AppLanguage.values.firstWhere(
      (language) => language.name == name,
      orElse: () => AppLanguage.system,
    );
  }
}

enum AppThemeMode {
  system('자동'),
  light('화이트'),
  dark('다크');

  const AppThemeMode(this.label);

  final String label;

  static AppThemeMode fromName(String? name) {
    return AppThemeMode.values.firstWhere(
      (mode) => mode.name == name,
      orElse: () => AppThemeMode.system,
    );
  }
}

/// Appearance the user picks in the settings. Only finished designs are here.
enum DailyDesign {
  line('노선'),
  twoPane('두 단'),
  scroll('두루마리'),
  rail('학기 레일');

  const DailyDesign(this.label);

  final String label;

  static DailyDesign fromName(String? name) => DailyDesign.values.firstWhere(
    (design) => design.name == name,
    // Nothing stored, or the first appearance, which is gone (#1869).
    orElse: () => DailyDesign.line,
  );
}

/// What a month calendar shows above the grid on a phone.
enum CalendarTopScreen {
  off,
  season,
  today;

  static CalendarTopScreen fromName(String? name) =>
      CalendarTopScreen.values.firstWhere(
        (screen) => screen.name == name,
        orElse: () => CalendarTopScreen.season,
      );
}

enum MonthNavigationMode {
  horizontal('좌우 슬라이드'),
  vertical('상하 스크롤');

  const MonthNavigationMode(this.label);

  final String label;

  static MonthNavigationMode fromName(String? name) {
    return MonthNavigationMode.values.firstWhere(
      (mode) => mode.name == name,
      orElse: () => MonthNavigationMode.horizontal,
    );
  }
}

enum AppTextSize {
  basic('기본', 0.8),
  large('크게', 1.0),
  extraLarge('더 크게', 1.15);

  const AppTextSize(this.label, this.scale);

  final String label;
  final double scale;

  static AppTextSize fromName(String? name) {
    return AppTextSize.values.firstWhere(
      (size) => size.name == name,
      orElse: () => AppTextSize.basic,
    );
  }
}

enum CalendarViewMode {
  week('주간'),
  month('월간'),
  day('일간');

  const CalendarViewMode(this.label);

  final String label;

  static CalendarViewMode fromName(String? name) {
    return CalendarViewMode.values.firstWhere(
      (mode) => mode.name == name,
      orElse: () => CalendarViewMode.week,
    );
  }
}

enum AppStartView {
  calendar,
  quickView;

  static AppStartView fromName(String? name) {
    return AppStartView.values.firstWhere(
      (view) => view.name == name,
      orElse: () => AppStartView.calendar,
    );
  }
}

enum WeekDayLayoutMode {
  list,
  schedule;

  static WeekDayLayoutMode fromName(String? name) {
    return WeekDayLayoutMode.values.firstWhere(
      (mode) => mode.name == name,
      orElse: () => WeekDayLayoutMode.list,
    );
  }
}

enum CalendarEventTitleAlignment {
  leading,
  center;

  static CalendarEventTitleAlignment fromName(String? name) {
    return CalendarEventTitleAlignment.values.firstWhere(
      (alignment) => alignment.name == name,
      orElse: () => CalendarEventTitleAlignment.leading,
    );
  }
}

enum CalendarEventSortPriority {
  category,
  time;

  static CalendarEventSortPriority fromName(String? name) {
    return CalendarEventSortPriority.values.firstWhere(
      (priority) => priority.name == name,
      orElse: () => CalendarEventSortPriority.time,
    );
  }
}

class CalendarManualEventOrder {
  const CalendarManualEventOrder({
    required this.eventKeys,
    required this.updatedAt,
    required this.deviceId,
  });

  final List<String> eventKeys;
  final DateTime updatedAt;
  final String deviceId;

  Map<String, Object?> toJson() => {
    'eventKeys': eventKeys,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'deviceId': deviceId,
  };

  static CalendarManualEventOrder? fromJson(Object? value) {
    if (value is! Map) {
      return null;
    }
    final json = Map<String, Object?>.from(value);
    final updatedAt = DateTime.tryParse(json['updatedAt'] as String? ?? '');
    if (updatedAt == null) {
      return null;
    }
    return CalendarManualEventOrder(
      eventKeys: (json['eventKeys'] as List? ?? const <Object?>[])
          .whereType<String>()
          .where((key) => key.trim().isNotEmpty)
          .toSet()
          .toList(growable: false),
      updatedAt: updatedAt.toLocal(),
      deviceId: json['deviceId'] as String? ?? '',
    );
  }
}

enum AppLockMethod {
  noPin('화면만 가리기'),
  appPin('PIN 잠금'),
  system('기기 잠금');

  const AppLockMethod(this.label);

  final String label;

  static AppLockMethod fromName(
    String? name, {
    bool legacyBiometricsEnabled = false,
  }) {
    return AppLockMethod.values.firstWhere(
      (method) => method.name == name,
      orElse: () =>
          legacyBiometricsEnabled ? AppLockMethod.system : AppLockMethod.appPin,
    );
  }
}

class AppSettings {
  AppSettings({
    int? defaultReminderMinutes = 60,
    List<int>? defaultReminderMinutesList,
    this.allDayReminderHour = 9,
    this.allDayReminderMinute = 0,
    this.morningBriefingHour = 8,
    this.morningBriefingMinute = 0,
    this.morningBriefingEnabled = true,
    this.eveningBriefingHour = 21,
    this.eveningBriefingMinute = 0,
    this.eveningBriefingEnabled = false,
    this.aiDigestEnabled = false,
    this.weekStartsOnMonday = false,
    this.showLunarDates = true,
    this.showAdjacentMonthDates = true,
    this.onboardingCompleted = false,
    this.aiEnabled = false,
    this.aiOnlyForComplexInput = true,
    this.blockSensitiveAi = true,
    this.categories = _defaultCategories,
    this.dDayReminderOffsets = const [-7, -3, -1, 0],
    this.lmsDueReminder = const LmsDueReminder(),
    this.appTextSize = AppTextSize.basic,
    this.appStartView = AppStartView.calendar,
    this.defaultCalendarView = CalendarViewMode.week,
    this.weekDayLayoutMode = WeekDayLayoutMode.list,
    this.calendarEventTitleAlignment = CalendarEventTitleAlignment.leading,
    this.calendarEventSortPriority = CalendarEventSortPriority.time,
    this.calendarManualEventOrders = const <String, CalendarManualEventOrder>{},
    this.hiddenCategoryIds = const <String>[],
    this.calendarShowHolidays = true,
    this.calendarHolidayBackgroundEnabled = true,
    this.calendarDdayOnly = false,
    this.appLockEnabled = false,
    this.appLockBiometricsEnabled = false,
    this.appLockMethod = AppLockMethod.noPin,
    this.widgetHideTitles = false,
    this.use24HourTime = true,
    this.themeMode = AppThemeMode.system,
    this.design = DailyDesign.line,
    this.calendarTopScreen = CalendarTopScreen.season,
    this.monthNavigationMode = MonthNavigationMode.horizontal,
    this.language = AppLanguage.system,
    this.academicProfile,
  }) : defaultReminderMinutesList = normalizeReminderMinutes(
         defaultReminderMinutesList ??
             (defaultReminderMinutes == null
                 ? const <int>[]
                 : <int>[defaultReminderMinutes]),
       );

  static const _defaultCategories = <EventCategory>[
    EventCategory.basic,
    EventCategory.holiday,
  ];

  final List<int> defaultReminderMinutesList;
  int get defaultReminderMinutes => defaultReminderMinutesList.isEmpty
      ? 60
      : defaultReminderMinutesList.first;
  final int allDayReminderHour;
  final int allDayReminderMinute;
  final int morningBriefingHour;
  final int morningBriefingMinute;
  final bool morningBriefingEnabled;

  /// The evening briefing about the next day, and whether the user agreed to
  /// send event titles and times to Google Gemini for the briefing text. Kept
  /// on this device, and off in builds without a digest server.
  final int eveningBriefingHour;
  final int eveningBriefingMinute;
  final bool eveningBriefingEnabled;
  final bool aiDigestEnabled;

  bool get anyBriefingEnabled =>
      morningBriefingEnabled || eveningBriefingEnabled;

  final bool weekStartsOnMonday;
  final bool showLunarDates;
  final bool showAdjacentMonthDates;
  final bool onboardingCompleted;
  final bool aiEnabled;
  final bool aiOnlyForComplexInput;
  final bool blockSensitiveAi;
  final List<EventCategory> categories;
  final List<int> dDayReminderOffsets;
  final LmsDueReminder lmsDueReminder;
  final AppTextSize appTextSize;
  final AppStartView appStartView;
  final CalendarViewMode defaultCalendarView;
  final WeekDayLayoutMode weekDayLayoutMode;
  final CalendarEventTitleAlignment calendarEventTitleAlignment;
  final CalendarEventSortPriority calendarEventSortPriority;
  final Map<String, CalendarManualEventOrder> calendarManualEventOrders;
  final List<String> hiddenCategoryIds;
  final bool calendarShowHolidays;
  final bool calendarHolidayBackgroundEnabled;
  final bool calendarDdayOnly;

  final bool appLockEnabled;
  final bool appLockBiometricsEnabled;
  final AppLockMethod appLockMethod;

  /// Home screen widgets and the Windows tray calendar show a substitute for
  /// event titles (#1363). Kept on this device, like the app lock.
  final bool widgetHideTitles;
  final bool use24HourTime;
  final AppThemeMode themeMode;

  /// The design and its top screen stay on this device, like the language.
  final DailyDesign design;
  final CalendarTopScreen calendarTopScreen;
  final MonthNavigationMode monthNavigationMode;
  final AppLanguage language;
  final AcademicProfile? academicProfile;

  AppSettings copyWith({
    int? defaultReminderMinutes,
    List<int>? defaultReminderMinutesList,
    int? allDayReminderHour,
    int? allDayReminderMinute,
    int? morningBriefingHour,
    int? morningBriefingMinute,
    bool? morningBriefingEnabled,
    int? eveningBriefingHour,
    int? eveningBriefingMinute,
    bool? eveningBriefingEnabled,
    bool? aiDigestEnabled,
    bool? weekStartsOnMonday,
    bool? showLunarDates,
    bool? showAdjacentMonthDates,
    bool? onboardingCompleted,
    bool? aiEnabled,
    bool? aiOnlyForComplexInput,
    bool? blockSensitiveAi,
    List<EventCategory>? categories,
    List<int>? dDayReminderOffsets,
    LmsDueReminder? lmsDueReminder,
    AppTextSize? appTextSize,
    AppStartView? appStartView,
    CalendarViewMode? defaultCalendarView,
    WeekDayLayoutMode? weekDayLayoutMode,
    CalendarEventTitleAlignment? calendarEventTitleAlignment,
    CalendarEventSortPriority? calendarEventSortPriority,
    Map<String, CalendarManualEventOrder>? calendarManualEventOrders,
    List<String>? hiddenCategoryIds,
    bool? calendarShowHolidays,
    bool? calendarHolidayBackgroundEnabled,
    bool? calendarDdayOnly,
    bool? appLockEnabled,
    bool? appLockBiometricsEnabled,
    AppLockMethod? appLockMethod,
    bool? widgetHideTitles,
    bool? use24HourTime,
    AppThemeMode? themeMode,
    DailyDesign? design,
    CalendarTopScreen? calendarTopScreen,
    MonthNavigationMode? monthNavigationMode,
    AppLanguage? language,
    AcademicProfile? academicProfile,
    bool clearAcademicProfile = false,
  }) {
    return AppSettings(
      defaultReminderMinutesList:
          defaultReminderMinutesList ??
          (defaultReminderMinutes == null
              ? this.defaultReminderMinutesList
              : <int>[defaultReminderMinutes]),
      allDayReminderHour: allDayReminderHour ?? this.allDayReminderHour,
      allDayReminderMinute: allDayReminderMinute ?? this.allDayReminderMinute,
      morningBriefingHour: morningBriefingHour ?? this.morningBriefingHour,
      morningBriefingMinute:
          morningBriefingMinute ?? this.morningBriefingMinute,
      morningBriefingEnabled:
          morningBriefingEnabled ?? this.morningBriefingEnabled,
      eveningBriefingHour: eveningBriefingHour ?? this.eveningBriefingHour,
      eveningBriefingMinute:
          eveningBriefingMinute ?? this.eveningBriefingMinute,
      eveningBriefingEnabled:
          eveningBriefingEnabled ?? this.eveningBriefingEnabled,
      aiDigestEnabled: aiDigestEnabled ?? this.aiDigestEnabled,
      weekStartsOnMonday: weekStartsOnMonday ?? this.weekStartsOnMonday,
      showLunarDates: showLunarDates ?? this.showLunarDates,
      showAdjacentMonthDates:
          showAdjacentMonthDates ?? this.showAdjacentMonthDates,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      aiEnabled: aiEnabled ?? this.aiEnabled,
      aiOnlyForComplexInput:
          aiOnlyForComplexInput ?? this.aiOnlyForComplexInput,
      blockSensitiveAi: blockSensitiveAi ?? this.blockSensitiveAi,
      categories: categories ?? this.categories,
      dDayReminderOffsets: dDayReminderOffsets ?? this.dDayReminderOffsets,
      lmsDueReminder: lmsDueReminder ?? this.lmsDueReminder,
      appTextSize: appTextSize ?? this.appTextSize,
      appStartView: appStartView ?? this.appStartView,
      defaultCalendarView: defaultCalendarView ?? this.defaultCalendarView,
      weekDayLayoutMode: weekDayLayoutMode ?? this.weekDayLayoutMode,
      calendarEventTitleAlignment:
          calendarEventTitleAlignment ?? this.calendarEventTitleAlignment,
      calendarEventSortPriority:
          calendarEventSortPriority ?? this.calendarEventSortPriority,
      calendarManualEventOrders:
          calendarManualEventOrders ?? this.calendarManualEventOrders,
      hiddenCategoryIds: hiddenCategoryIds ?? this.hiddenCategoryIds,
      calendarShowHolidays: calendarShowHolidays ?? this.calendarShowHolidays,
      calendarHolidayBackgroundEnabled:
          calendarHolidayBackgroundEnabled ??
          this.calendarHolidayBackgroundEnabled,
      calendarDdayOnly: calendarDdayOnly ?? this.calendarDdayOnly,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      appLockBiometricsEnabled:
          appLockBiometricsEnabled ?? this.appLockBiometricsEnabled,
      appLockMethod: appLockMethod ?? this.appLockMethod,
      widgetHideTitles: widgetHideTitles ?? this.widgetHideTitles,
      use24HourTime: use24HourTime ?? this.use24HourTime,
      themeMode: themeMode ?? this.themeMode,
      design: design ?? this.design,
      calendarTopScreen: calendarTopScreen ?? this.calendarTopScreen,
      monthNavigationMode: monthNavigationMode ?? this.monthNavigationMode,
      language: language ?? this.language,
      academicProfile: clearAcademicProfile
          ? null
          : academicProfile ?? this.academicProfile,
    );
  }

  /// [category] with the name it has now: an event another device changed
  /// before a rename arrived keeps the old name under the same id (#1579).
  EventCategory currentCategory(EventCategory category) =>
      categories.where((item) => item.id == category.id).firstOrNull ??
      category;

  EventCategory get holidayCategory => categories.firstWhere(
    (category) => category.id == EventCategory.holiday.id,
    orElse: () => EventCategory.holiday,
  );
}
