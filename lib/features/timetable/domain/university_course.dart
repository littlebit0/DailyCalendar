import 'timetable.dart';
import 'timetable_term.dart';
import 'course_organization.dart';

enum CourseCategory {
  major('전공'),
  requiredMajor('전필'),
  certification('자격'),
  foundation('기초'),
  advancedMajor('전심'),
  electiveMajor('전선'),
  minorMajor('부선'),
  teaching('교직'),
  generalEducation('교양'),
  requiredGeneralEducation('교필'),
  electiveGeneralEducation('교선'),
  general('일반'),
  microDegree('MD'),
  unknown('미분류');

  const CourseCategory(this.label);
  final String label;
}

CourseCategory courseCategory(String classification) {
  final compact = classification.replaceAll(RegExp(r'\s+'), '');
  if (compact == '교필' ||
      compact == '교필영어' ||
      compact == '교양(소양필수)' ||
      compact.contains('교양필수') ||
      compact.startsWith('필수교양')) {
    return CourseCategory.requiredGeneralEducation;
  }
  if (compact == '교선' ||
      classification.trim().startsWith('교선 ') ||
      compact == '교선핵심' ||
      compact == '교선일반' ||
      compact.contains('교양선택') ||
      compact.contains('선택교양')) {
    return CourseCategory.electiveGeneralEducation;
  }
  return switch (classification.trim()) {
    '01 청람인성' ||
    '02 청람역량(창의융합)' ||
    '03 청람역량(안전보건환경)' ||
    '04 청람역량(다문화시민소통상담)' ||
    '05 청람탐구(인간과 삶)' ||
    '06 청람탐구(사회와 문화)' ||
    '07 청람탐구(자연과 과학)' ||
    '08 청람탐구(예술과 스포츠)' => CourseCategory.generalEducation,
    '21 교직이론' || '22 교직소양' || '23 교육실습' => CourseCategory.teaching,
    '30 전공심화(유아)' ||
    '31 교과교육기본' ||
    '32 교과교육선택' ||
    '33 교과내용기본' ||
    '34 교과내용선택' ||
    '35 전공기본(유아)' ||
    '37 전공기본(초등)' ||
    '38 전공선택(초등)' ||
    '39 전공심화(초등)' ||
    '61 전공기본(특수)' ||
    '62 전공선택(특수)' ||
    '63 전공기본(중등특수)' ||
    '64 교과교육' ||
    '81 융합' => CourseCategory.major,
    '52 군사학' => CourseCategory.general,
    '복필' ||
    '전필' ||
    '전공필수' ||
    '설계(건축)(필)' ||
    '건축적사고(건축)(필)' ||
    '기술(건축)(필)' ||
    '실무(건축)(필)' => CourseCategory.requiredMajor,
    '기초과목' ||
    '학문기초' ||
    '전공기초' ||
    '전공(기초)' ||
    '대학기초' ||
    '공학기초' ||
    '기필' ||
    '기선' ||
    '기전' ||
    '전기' ||
    '기초(자연)' => CourseCategory.foundation,
    '전심' || '1전심' || '전공심화' || '전공(심화)' => CourseCategory.advancedMajor,
    '복선' ||
    '전선' ||
    '전공선택' ||
    '복전선' ||
    '1전선' ||
    'SW선택' ||
    '융합선택' ||
    'SW융합선택' => CourseCategory.electiveMajor,
    '이중(부)전공' ||
    '이중(제2)' ||
    '전공과목' ||
    '전공' ||
    '융합전공' ||
    '공학전공' ||
    '전공공통' ||
    '연계전공' ||
    '핵심전공' ||
    '전공(핵심)' ||
    '핵심(화학)' ||
    'POSE-AI(AI)' ||
    'POSE-AI(English)' ||
    'POSE-AI(Open Source)' ||
    '자유전공' => CourseCategory.major,
    '교직' ||
    '교직과목' ||
    '교직전공' ||
    '교직과정' ||
    '교직필수' ||
    '1교직' => CourseCategory.teaching,
    '부선' => CourseCategory.minorMajor,
    '평교' || '문화예술교육사' => CourseCategory.certification,
    '확대교양: 국제화' ||
    '일반교양: 사회와역사' ||
    '개신기초교양: 정보문해' ||
    '개신기초교양: 의사소통' ||
    '균교' ||
    '확교' ||
    '효원핵심교양' ||
    '효원균형교양' ||
    '효원창의교양' ||
    '전문교양' ||
    '교양(소양)' ||
    '교양(균형)' ||
    '교양(기초)' ||
    '교양(소양필수)' ||
    '교양과목' ||
    '영역별교양' ||
    '공학인증교양' ||
    '교선' ||
    '선필교' ||
    '일교' ||
    '교필' ||
    '계교' ||
    '교양필수' ||
    '공통교양필수' ||
    '학문기초교양필수' ||
    '균형교양필수' ||
    '교양선택' ||
    '교양선택(4영역)' ||
    '교양선택(6영역)' ||
    '교양' ||
    '공통교양' ||
    '균형교양' ||
    '글로컬교양' ||
    '일반교양' ||
    '기초교양' ||
    '핵심교양' ||
    '자유교양' ||
    '필수교양' ||
    '선택교양' ||
    '세계시민역량' ||
    '자기주도역량' ||
    '의사소통역량' ||
    '문제해결역량' ||
    '전문지식역량' ||
    '자원·정보·기술활용역량' ||
    '인문/사회' ||
    '예술/융합' ||
    '자연/공학/SDGs' ||
    'SW/AI' ||
    'Language & Humanities' ||
    'Social & Regional Studies' ||
    'Arts & Sports' ||
    'Science & SDGs' ||
    'Mathematics & SW·AI' ||
    'Management' ||
    '사회봉사교과' ||
    '컨소시엄' => CourseCategory.generalEducation,
    '일선과목' ||
    '일선' ||
    '일반선택' ||
    '자유선택' ||
    '군사학' ||
    'ROTC' ||
    '군필' ||
    '자선' ||
    '군사' ||
    '군사학' => CourseCategory.general,
    '1MD' || '마이크로디그리(영어)' || 'MD전선' => CourseCategory.microDegree,
    _ => CourseCategory.unknown,
  };
}

class UniversityCourse {
  UniversityCourse.fromJson(Map<String, dynamic> json)
    : sourceId = json['sourceId'] as String,
      sourceIdAliases = List<String>.unmodifiable(
        json['sourceIdAliases'] as List? ?? const [],
      ),
      campus = json['campus'] as String,
      academicYear = json['academicYear'] as int,
      semester = json['semester'] as String,
      code = json['courseCode'] as String,
      title = json['courseName'] as String,
      titleAliases = List<String>.unmodifiable(
        json['courseNameAliases'] as List? ?? const [],
      ),
      section = json['section'] as String,
      professor = json['professor'] as String,
      sourceSchedule = json['sourceSchedule'] as String? ?? '',
      sourceClassroom = json['sourceClassroom'] as String? ?? '',
      scheduleStatus = json['scheduleStatus'] as String?,
      sourceClassification = json['classification'] as String? ?? '',
      sourceClassificationGroup = json['classificationGroup'] as String? ?? '',
      sourceRemarks = json['remarks'] as String? ?? '',
      _appRemarks = (json['appRemarks'] as Map?)?['remarks'] as String?,
      _appDepartmentRemarks = switch (json['appRemarks']) {
        {'departmentRemarks': final Map remarks} =>
          Map<String, String>.unmodifiable(Map<String, String>.from(remarks)),
        _ => null,
      },
      period = json['period'] == null
          ? null
          : TimetablePeriod.fromJson(
              Map<String, dynamic>.from(json['period'] as Map),
            ),
      credits = (json['credits'] as num?)?.toDouble(),
      departmentCredits = Map<String, num>.from(
        json['departmentCredits'] as Map,
      ),
      departmentClassifications = Map<String, String>.unmodifiable(
        Map<String, String>.from(
          json['departmentClassifications'] as Map? ?? const {},
        ),
      ),
      departmentRemarks = Map<String, String>.unmodifiable(
        Map<String, String>.from(json['departmentRemarks'] as Map? ?? const {}),
      ),
      departments = List<String>.unmodifiable(json['departments'] as List),
      offeringOrganizations = List<CourseOrganization>.unmodifiable([
        for (final unit in json['offeringOrganizations'] as List? ?? const [])
          CourseOrganization.fromJson(Map<String, dynamic>.from(unit as Map)),
      ]),
      meetings = List<ClassMeeting>.unmodifiable([
        for (final (index, meeting) in (json['schedules'] as List).indexed)
          ClassMeeting.fromJson({
            ...Map<String, dynamic>.from(meeting as Map),
            'id': 'meeting-$index',
          }),
      ]),
      _publishedMeetingModes = _readPublishedMeetingModes(
        json['schedules'] as List,
      ) {
    if (sourceId.isEmpty ||
        title.isEmpty ||
        titleAliases.any((value) => value.trim().isEmpty) ||
        (departments.isEmpty &&
            sourceClassification.trim().isEmpty &&
            code.trim().isEmpty) ||
        (scheduleStatus != null &&
            scheduleStatus != 'scheduled' &&
            scheduleStatus != 'unscheduled' &&
            scheduleStatus != 'unrecognized') ||
        (meetings.isEmpty &&
            scheduleStatus != 'unscheduled' &&
            scheduleStatus != 'unrecognized') ||
        _publishedMeetingModes.keys.any(
          (index) => meetings[index].date == null,
        ) ||
        meetings.any(
          (m) =>
              !m.isValid ||
              (m.date != null &&
                  period != null &&
                  !period!.contains(m.teachingDate!)),
        )) {
      throw const FormatException('Invalid university course');
    }
  }
  final String sourceId, campus, semester, code, title, section, professor;

  /// Identities of the per-department rows this course was merged from. A class
  /// saved from one of them is the same class (#1394).
  final List<String> sourceIdAliases;
  bool isSavedAs(TimetableClass saved) =>
      saved.sourceId == sourceId || sourceIdAliases.contains(saved.sourceId);

  /// Alternate names published for the same native offering, never joined into its title.
  final List<String> titleAliases;

  /// School-level source notes when no department was published.
  final String sourceRemarks;

  /// Remarks without the notes written while converting the source data.
  /// Present only when [sourceRemarks] or [departmentRemarks] hold such notes.
  final String? _appRemarks;
  final Map<String, String>? _appDepartmentRemarks;
  final String sourceSchedule;
  final String sourceClassroom;
  final String? scheduleStatus;

  /// Institution-wide offerings can publish a category without a department.
  final String sourceClassification;
  final String sourceClassificationGroup;
  final TimetablePeriod? period;
  bool get hasSchedulableMeetings => meetings.isNotEmpty;

  /// Courses the school publishes without weekday or time can still be added;
  /// the timetable lists them separately. Unparsed schedules stay unaddable.
  bool get canAddToTimetable =>
      hasSchedulableMeetings || scheduleStatus == 'unscheduled';
  final int academicYear;
  final double? credits;
  final Map<String, num> departmentCredits;

  /// Exact classification text from the official row for each department.
  /// Cross-listed courses may be advanced in one department and elective in another.
  final Map<String, String> departmentClassifications;

  /// Original remarks for each published department row, including line breaks.
  /// Empty values mean the source row has no remarks, not unrestricted enrollment.
  final Map<String, String> departmentRemarks;
  final List<String> departments;
  final List<CourseOrganization> offeringOrganizations;

  bool matchesOrganization(CourseOrganization organization) =>
      offeringOrganizations.any((unit) => unit.key == organization.key);
  final List<ClassMeeting> meetings;
  final Map<int, LectureMode> _publishedMeetingModes;
  String get codeAndSection => code.isEmpty
      ? (section.isEmpty ? '' : '분반 $section')
      : (section.isEmpty ? code : '$code-$section');

  /// Source remarks as kept in the dataset, including conversion notes.
  String get remarks => _joinRemarks(sourceRemarks, departmentRemarks);

  /// Remarks the school wrote, for the course details and the class memo.
  String get displayRemarks => _joinRemarks(
    _appRemarks ?? sourceRemarks,
    _appDepartmentRemarks ?? departmentRemarks,
  );

  static String _joinRemarks(String common, Map<String, String> byDepartment) {
    if (byDepartment.isEmpty) return common;
    final values = byDepartment.values.toSet();
    if (values.length == 1) return values.single;
    return byDepartment.entries
        .where((entry) => entry.value.trim().isNotEmpty)
        .map((entry) => '${entry.key}\n${entry.value}')
        .join('\n\n');
  }

  Iterable<String> _classificationsFor(String? department) {
    return departmentClassifications.isEmpty &&
            sourceClassification.trim().isNotEmpty
        ? [sourceClassification]
        : department == null
        ? departmentClassifications.values
        : [
            if (departmentClassifications[department] case final String code)
              code,
          ];
  }

  CourseCategory _categoryFor(String classification) {
    final university = sourceId.split(RegExp(r'[/\-]')).first;
    return switch ((university, classification)) {
      ('daegu', '공통' || '균형') => CourseCategory.generalEducation,
      ('daegu', '자유') => CourseCategory.general,
      ('jeju', 'JNU소양' || '글로벌자율전공') => CourseCategory.generalEducation,
      ('hanbat', '심선' || '심필') => CourseCategory.advancedMajor,
      _ => courseCategory(classification),
    };
  }

  /// Only published classifications form filters. Unknown native labels remain
  /// literal instead of becoming an invented "unclassified" category.
  List<String> classificationLabelsFor([String? department]) =>
      _labelsFor(_classificationsFor(department));

  List<String> _labelsFor(Iterable<String> classifications) => classifications
      .map((raw) {
        final category = _categoryFor(raw);
        return category == CourseCategory.unknown ? raw.trim() : category.label;
      })
      .where((label) => RegExp(r'[A-Za-z0-9가-힣]').hasMatch(label))
      .toSet()
      .toList();

  Iterable<String> _organizationClassifications(CourseOrganization unit) {
    final classifications = <String>{};
    for (final owner in offeringOrganizations.where(
      (owner) => owner.key == unit.key,
    )) {
      if (departmentClassifications[owner.sourceLabel] case final String raw) {
        classifications.add(raw);
      }
    }
    // Native course-wide classification is valid only if no matching query
    // classification exists; never borrow another department's classification.
    if (classifications.isEmpty && sourceClassification.trim().isNotEmpty) {
      classifications.add(sourceClassification);
    }
    if (classifications.isEmpty &&
        departmentClassifications.values.toSet().length == 1) {
      classifications.addAll(departmentClassifications.values);
    }
    return classifications;
  }

  List<String> classificationLabelsForOrganization(CourseOrganization? unit) =>
      unit == null
      ? classificationLabelsFor()
      : _labelsFor(_organizationClassifications(unit));

  /// Department lookup lists the courses a department opens for its students.
  /// General education and teaching courses remain in whole search even if the
  /// department directly opens them. A course without any published
  /// classification is listed too, but never called a major.
  bool isListedForOrganization(CourseOrganization unit) =>
      unit.isDepartment &&
      (_hasNoClassification ||
          _organizationClassifications(unit).any(_isListedClassification));

  bool isListedForSourceDepartment(String department) =>
      _hasNoClassification ||
      _classificationsFor(department).any(_isListedClassification);

  /// Another department's classification still counts as published, so it is
  /// neither borrowed nor treated as missing.
  bool get _hasNoClassification =>
      sourceClassification.trim().isEmpty &&
      departmentClassifications.values.every((value) => value.trim().isEmpty);

  bool isMajorForOrganization(CourseOrganization unit) =>
      _organizationClassifications(unit).any(_isMajorClassification);

  bool isMajorForSourceDepartment(String department) =>
      _classificationsFor(department).any(_isMajorClassification);

  List<String> listedClassificationLabelsForOrganization(
    CourseOrganization unit,
  ) => _labelsFor(
    _organizationClassifications(unit).where(_isListedClassification),
  );

  List<String> listedClassificationLabelsForSourceDepartment(
    String department,
  ) => _labelsFor(
    _classificationsFor(department).where(_isListedClassification),
  );

  /// Courses a department opens outside its major: Hanbat's special program
  /// (capstone design, career guidance) and Suwon's career seminars. They keep
  /// the school's own label and are never presented as major courses.
  bool _isListedClassification(String raw) =>
      _isMajorClassification(raw) ||
      switch ((sourceId.split(RegExp(r'[/\-]')).first, raw.trim())) {
        ('hanbat', '특필' || '특선') || ('suwon', '전취') => true,
        _ => false,
      };

  bool _isMajorClassification(String raw) {
    final school = sourceId.split(RegExp(r'[/\-]')).first;
    // Official curriculum legends: UIC MR/ME/MB are majors, CC is common;
    // Baekseok groups below are its published major curriculum stages.
    final nativeMajor = switch ((school, raw.trim())) {
      ('yonsei', 'MR' || 'ME' || 'MB' || '학필' || '학선') => true,
      // KOREATECH graduation rules: faculty-common required/elective are
      // major categories 07/08. Kyonggi publishes the same native abbreviations
      // in its major timetable and minimum major-credit requirements.
      ('koreatech' || 'kyonggi', '학필' || '학선') => true,
      ('baekseok', '기초교과군' || '핵심교과군' || '심화교과군' || '응용교과군') => true,
      // Seokyeong prints 융합 only in the tables titled "<name> 융합전공",
      // so it is that convergence major's own course classification.
      ('sku', '융합') => true,
      // SKKU's major credit table by department splits major courses into
      // 전공코어, 전공심화 and 실험실습.
      // https://eng.skku.edu/_res/skku/etc/y220218.pdf
      ('skku', '실험실습') => true,
      // Konyang 2026 curricula (https://www.konyang.ac.kr/prog/curriculum/kor/
      // sub06_01_04_04/list.do, e.g. 기업소프트웨어학부) list 제1전공 courses
      // in the "전공 교과목 일람표" under 구분 기본·심화; 68212A is "기본"
      // there and "제1기본" in the public syllabus list. 학칙 시행세칙 제49조:
      // "전공과목 중 기본과정과목".
      ('konyang', '제1기본') => true,
      _ => false,
    };
    // A literal curriculum-stage label can have an official course-wide
    // major group. Use it only for that exact label, never to override a
    // different department's published general-education classification.
    final publishedMajorGroup =
        sourceClassificationGroup == '전공' &&
        raw.trim() == sourceClassification.trim() &&
        _categoryFor(raw) == CourseCategory.unknown;
    return nativeMajor ||
        publishedMajorGroup ||
        isMajorClassificationLabel(raw) ||
        const {
          CourseCategory.major,
          CourseCategory.requiredMajor,
          CourseCategory.advancedMajor,
          CourseCategory.electiveMajor,
          CourseCategory.minorMajor,
          CourseCategory.microDegree,
        }.contains(_categoryFor(raw));
  }

  static bool isMajorClassificationLabel(String label) {
    if (label.contains('교양') ||
        label.contains('교직') ||
        const ['교필', '교선', '교양', '교직', '일반', '자격'].contains(label)) {
      return false;
    }
    return const [
          '전공',
          '전필',
          '전선',
          '전심',
          '부선',
          'MD',
          '전기',
          '기전',
          '전핵',
        ].contains(label) ||
        label.contains('전공') ||
        RegExp(r'^(?:[1-9]\s*)?전(?:필|선|심|핵|기)(?:$|[\s(/-])').hasMatch(label);
  }

  List<CourseCategory> categoriesFor([String? department]) {
    final classifications = _classificationsFor(department);
    final categories = classifications.map(_categoryFor).toSet().toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    return categories.isEmpty ? [CourseCategory.unknown] : categories;
  }

  bool matchesQuery(String query) {
    final normalized = query.trim().toLowerCase();
    return normalized.isEmpty ||
        UniversityCourseSearchText(
          this,
        ).matches(normalized.split(RegExp(r'\s+')));
  }

  int queryRank(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return 0;
    // Titles keep the published text; some end in spaces that no one types.
    if (codeAndSection.toLowerCase() == normalized ||
        [
          title,
          ...titleAliases,
        ].any((value) => value.trim().toLowerCase() == normalized)) {
      return 0;
    }
    if ([
          title,
          ...titleAliases,
        ].any((value) => value.toLowerCase().startsWith(normalized)) ||
        codeAndSection.toLowerCase().startsWith(normalized)) {
      return 1;
    }
    if ([
      title,
      ...titleAliases,
    ].any((value) => value.toLowerCase().contains(normalized))) {
      return 2;
    }
    return 3;
  }

  // The user's default applies where the school has not explicitly published
  // a delivery mode for an exact dated session.
  TimetableClass toTimetable({required String id, required LectureMode mode}) =>
      TimetableClass(
        id: id,
        title: title,
        academicYear: academicYear,
        semester: semester,
        professor: professor,
        note: displayRemarks,
        meetings: meetings,
        defaultMode: mode,
        sourceType: 'universityDataset',
        sourceId: sourceId,
        period: period,
        overrides: {
          for (final entry in _publishedMeetingModes.entries)
            '${meetings[entry.key].id}/${meetings[entry.key].date}':
                entry.value,
        },
      );
}

Map<int, LectureMode> _readPublishedMeetingModes(List schedules) {
  final modes = <int, LectureMode>{};
  for (final (index, schedule) in schedules.indexed) {
    final raw = (schedule as Map)['deliveryMode'];
    if (raw == null) continue;
    // Untimed video windows cannot be represented as timed class meetings.
    final mode = switch (raw) {
      'inPerson' => LectureMode.inPerson,
      'liveOnline' => LectureMode.liveOnline,
      _ => throw const FormatException('Invalid published meeting mode'),
    };
    modes[index] = mode;
  }
  return Map.unmodifiable(modes);
}

String _hangulInitials(String value) {
  const initials = 'ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ';
  return String.fromCharCodes(
    value.runes.map((rune) {
      if (rune >= 0xac00 && rune <= 0xd7a3) {
        return initials.codeUnitAt((rune - 0xac00) ~/ 588);
      }
      return rune;
    }),
  );
}

/// Reused by a catalog page; lifetime is bounded by its selected dataset.
class UniversityCourseSearchText {
  UniversityCourseSearchText(UniversityCourse course)
    : text =
          ('${course.title} ${course.titleAliases.join(' ')} ${course.codeAndSection} ${course.professor} '
                  '${course.sourceClassification} '
                  '${course.departmentClassifications.values.join(' ')} '
                  '${course.categoriesFor().map((c) => c.label).join(' ')} '
                  '${course.sourceClassroom} ${course.meetings.map((m) => m.classroom).join(' ')}')
              .toLowerCase() {
    initials = _hangulInitials(text);
  }
  final String text;
  late final String initials;
  bool matches(List<String> normalizedWords) => normalizedWords.every(
    (word) => text.contains(word) || initials.contains(word),
  );
}
