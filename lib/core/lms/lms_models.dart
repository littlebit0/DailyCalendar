import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:html/dom.dart' show Document;
import 'package:html/parser.dart' as html_parser;

/// Browser response location is retained so relative LMS links resolve safely.
class LmsHtmlPage {
  LmsHtmlPage({required this.url, required this.html});

  final Uri url;
  final String html;

  /// Parsed once and shared by the identity checks and the parsers, which must
  /// not change it: a large page takes tens of milliseconds on the UI isolate.
  late final Document document = _parse();

  @visibleForTesting
  static int parses = 0;

  Document _parse() {
    parses++;
    return html_parser.parse(html);
  }
}

/// The address a link on a school page points to; null when it is not a valid
/// address. School pages carry links typed by anyone, and one broken link must
/// not make the whole page unreadable.
Uri? resolveLmsLink(Uri base, String href) {
  try {
    return base.resolve(href);
  } on FormatException {
    return null;
  }
}

String normalizeLmsOwner(String owner) => owner.trim().toLowerCase();

// Only formats verified with real course names; anything else stays as is.
final _lmsCourseTitlePatterns = [
  // SMU: `[천안] 회로망론Ⅰ (HBJN2149 (1)) [2학기]`, optionally a trailing `NEW`.
  RegExp(
    r'^\[[^\[\]]+\]\s*(.+?)\s*\([A-Z]{2,}\d{3,}\s*\(\d+\)\)\s*\[[^\[\]]*학기\]\s*(?:NEW)?$',
  ),
  // Gachon: `드론과 로보틱스 (14189_001)`.
  RegExp(r'^(.+?)\s*\(\d{4,}_\d{2,}\)$'),
];

/// The course name without campus, course code/section and semester labels.
/// Returns [title] unchanged for unrecognized formats or an empty result.
String lmsShortCourseTitle(String title) {
  final raw = title.trim();
  for (final pattern in _lmsCourseTitlePatterns) {
    final name = pattern.firstMatch(raw)?.group(1)?.trim();
    if (name != null && name.isNotEmpty) return name;
  }
  return raw;
}

/// Calendar title of an LMS activity: `과목명 활동명`.
String lmsEventTitle(String courseTitle, String activityTitle) =>
    '${lmsShortCourseTitle(courseTitle)} $activityTitle';

/// School source data and explicit personal completion travel with the event.
/// Fetch timestamps and credentials belong only to the device connection.
class LmsEventMetadata {
  LmsEventMetadata({
    this.provider = 'coursemos',
    required this.schoolId,
    required String ownerId,
    required this.lmsUserId,
    required this.courseId,
    required this.courseTitle,
    required this.activityType,
    required this.activityId,
    required this.sourceUrl,
    DateTime? openAt,
    DateTime? dueAt,
    this.submissionStatus,
    this.progressPercent,
    this.sourceCompleted,
    this.manuallyCompleted = false,
    this.requiredLearningSeconds,
    this.learnedSeconds,
    this.attendanceStatus,
    this.pastFinalSyncCount = 0,
  }) : ownerId = normalizeLmsOwner(ownerId),
       openAt = openAt?.toUtc(),
       dueAt = dueAt?.toUtc() {
    if ([
      provider,
      schoolId,
      this.ownerId,
      lmsUserId,
      courseId,
      activityId,
    ].any((value) => value.trim().isEmpty)) {
      throw const FormatException('Missing LMS source identity');
    }
    if (!const {
      'assignment',
      'quiz',
      'lecture',
      'calendar',
    }.contains(activityType)) {
      throw const FormatException('Invalid LMS activity type');
    }
    final uri = Uri.tryParse(sourceUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Invalid LMS source URL');
    }
    if (requiredLearningSeconds != null && requiredLearningSeconds! <= 0 ||
        learnedSeconds != null && learnedSeconds! < 0) {
      throw const FormatException('Invalid LMS learning duration');
    }
    if (progressPercent != null &&
        (!progressPercent!.isFinite ||
            progressPercent! < 0 ||
            progressPercent! > 100)) {
      throw const FormatException('Invalid LMS progress');
    }
    if (pastFinalSyncCount < 0 || pastFinalSyncCount > 1) {
      throw const FormatException('Invalid LMS final sync count');
    }
  }

  final String provider;
  final String schoolId;
  final String ownerId;
  final String lmsUserId;
  final String courseId;
  final String courseTitle;
  final String activityType;
  final String activityId;
  final String sourceUrl;
  final DateTime? openAt;
  final DateTime? dueAt;
  final String? submissionStatus;
  final double? progressPercent;
  final bool? sourceCompleted;

  /// Explicit user completion; independent of the school submission state.
  final bool manuallyCompleted;
  final int? requiredLearningSeconds;
  final int? learnedSeconds;
  final String? attendanceStatus;

  /// 1 once the school state was reflected after the due date became past;
  /// later syncs then leave this item's source fields alone (issue #372).
  /// It travels with the event so restores and other devices keep it.
  final int pastFinalSyncCount;

  bool belongsToOwner(String? owner) =>
      owner != null && normalizeLmsOwner(owner) == ownerId;

  Map<String, Object?> toJson() => {
    'provider': provider,
    'schoolId': schoolId,
    'ownerId': ownerId,
    'lmsUserId': lmsUserId,
    'courseId': courseId,
    'courseTitle': courseTitle,
    'activityType': activityType,
    'activityId': activityId,
    'sourceUrl': sourceUrl,
    'openAt': openAt?.toIso8601String(),
    'dueAt': dueAt?.toIso8601String(),
    'submissionStatus': submissionStatus,
    'progressPercent': progressPercent,
    if (sourceCompleted != null) 'sourceCompleted': sourceCompleted,
    if (manuallyCompleted) 'manuallyCompleted': true,
    if (requiredLearningSeconds != null)
      'requiredLearningSeconds': requiredLearningSeconds,
    if (learnedSeconds != null) 'learnedSeconds': learnedSeconds,
    if (attendanceStatus != null) 'attendanceStatus': attendanceStatus,
    if (pastFinalSyncCount != 0) 'pastFinalSyncCount': pastFinalSyncCount,
  };

  factory LmsEventMetadata.fromJson(Map<String, Object?> json) {
    String string(String key) {
      final value = json[key];
      if (value is! String) throw FormatException('Invalid LMS $key');
      return value;
    }

    DateTime? date(String key) {
      final value = json[key];
      if (value == null) return null;
      final parsed = value is String ? DateTime.tryParse(value) : null;
      if (parsed == null) throw FormatException('Invalid LMS $key');
      return parsed.toUtc();
    }

    int? duration(String key) {
      final value = json[key];
      if (value != null && value is! int) {
        throw FormatException('Invalid LMS $key');
      }
      return value as int?;
    }

    final manual = json['manuallyCompleted'];
    if (manual != null && manual is! bool) {
      throw const FormatException('Invalid LMS manual completion');
    }
    final completed = json['sourceCompleted'];
    final attendance = json['attendanceStatus'];
    if (completed != null && completed is! bool ||
        attendance != null && attendance is! String) {
      throw const FormatException('Invalid LMS activity state');
    }
    final finalSync = json['pastFinalSyncCount'];
    if (finalSync != null && finalSync is! int) {
      throw const FormatException('Invalid LMS final sync count');
    }
    final progress = json['progressPercent'];
    final status = json['submissionStatus'];
    if (progress != null && progress is! num ||
        status != null && status is! String) {
      throw const FormatException('Invalid LMS activity state');
    }
    return LmsEventMetadata(
      provider: string('provider'),
      schoolId: string('schoolId'),
      ownerId: string('ownerId'),
      lmsUserId: string('lmsUserId'),
      courseId: string('courseId'),
      courseTitle: string('courseTitle'),
      activityType: string('activityType'),
      activityId: string('activityId'),
      sourceUrl: string('sourceUrl'),
      openAt: date('openAt'),
      dueAt: date('dueAt'),
      submissionStatus: status as String?,
      progressPercent: (progress as num?)?.toDouble(),
      sourceCompleted: completed as bool?,
      manuallyCompleted: manual as bool? ?? false,
      requiredLearningSeconds: duration('requiredLearningSeconds'),
      learnedSeconds: duration('learnedSeconds'),
      attendanceStatus: attendance as String?,
      pastFinalSyncCount: finalSync as int? ?? 0,
    );
  }

  LmsEventMetadata copyWith({
    String? provider,
    String? schoolId,
    String? ownerId,
    String? lmsUserId,
    String? courseId,
    String? courseTitle,
    String? activityType,
    String? activityId,
    String? sourceUrl,
    DateTime? openAt,
    DateTime? dueAt,
    String? submissionStatus,
    double? progressPercent,
    bool? sourceCompleted,
    bool? manuallyCompleted,
    int? requiredLearningSeconds,
    int? learnedSeconds,
    String? attendanceStatus,
    int? pastFinalSyncCount,
    bool clearSourceCompleted = false,
    bool clearLearningDurations = false,
    bool clearAttendanceStatus = false,
    bool clearOpenAt = false,
    bool clearDueAt = false,
    bool clearSubmissionStatus = false,
    bool clearProgressPercent = false,
  }) => LmsEventMetadata(
    provider: provider ?? this.provider,
    schoolId: schoolId ?? this.schoolId,
    ownerId: ownerId ?? this.ownerId,
    lmsUserId: lmsUserId ?? this.lmsUserId,
    courseId: courseId ?? this.courseId,
    courseTitle: courseTitle ?? this.courseTitle,
    activityType: activityType ?? this.activityType,
    activityId: activityId ?? this.activityId,
    sourceUrl: sourceUrl ?? this.sourceUrl,
    openAt: clearOpenAt ? null : openAt ?? this.openAt,
    dueAt: clearDueAt ? null : dueAt ?? this.dueAt,
    submissionStatus: clearSubmissionStatus
        ? null
        : submissionStatus ?? this.submissionStatus,
    sourceCompleted: clearSourceCompleted
        ? null
        : sourceCompleted ?? this.sourceCompleted,
    manuallyCompleted: manuallyCompleted ?? this.manuallyCompleted,
    requiredLearningSeconds: clearLearningDurations
        ? null
        : requiredLearningSeconds ?? this.requiredLearningSeconds,
    learnedSeconds: clearLearningDurations
        ? null
        : learnedSeconds ?? this.learnedSeconds,
    attendanceStatus: clearAttendanceStatus
        ? null
        : attendanceStatus ?? this.attendanceStatus,
    progressPercent: clearProgressPercent
        ? null
        : progressPercent ?? this.progressPercent,
    pastFinalSyncCount: pastFinalSyncCount ?? this.pastFinalSyncCount,
  );

  String get fingerprint =>
      sha256.convert(utf8.encode(jsonEncode(toJson()))).toString();

  @override
  bool operator ==(Object other) =>
      other is LmsEventMetadata && fingerprint == other.fingerprint;

  @override
  int get hashCode => fingerprint.hashCode;
}
