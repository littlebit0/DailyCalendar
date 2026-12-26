import 'package:daily/features/timetable/domain/university_course.dart';

/// Major labels the course filter cannot place under an official unit.
class OrganizationGaps {
  /// Major source labels with no matching offering organization.
  final raw = <String>{};

  /// Major departments with neither a college nor a group.
  final orphans = <String>{};

  /// Collects [course]. Pass [campus] to prefix each entry with it.
  void add(UniversityCourse course, {String? campus}) {
    final prefix = campus == null ? '' : '$campus ';
    for (final label in course.departments) {
      if (course.isMajorForSourceDepartment(label) &&
          !course.offeringOrganizations.any((o) => o.sourceLabel == label)) {
        raw.add('$prefix$label');
      }
    }
    for (final o in course.offeringOrganizations) {
      if (o.department != null &&
          o.college == null &&
          o.group == null &&
          course.isMajorForOrganization(o)) {
        orphans.add('$prefix${o.department}');
      }
    }
  }
}
