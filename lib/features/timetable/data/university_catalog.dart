import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import '../domain/university_course.dart';
import 'course_organization_directory.dart';

class UniversityDataset {
  UniversityDataset.fromJson(
    Map<String, dynamic> json, {
    CourseOrganizationDirectory? organizationDirectory,
  }) : universityId = json['universityId'] as String? ?? 'smu',
       campus = json['campus'] as String,
       campusName = json['campusName'] as String?,
       publishedDate = json['publishedDate'] as String,
       collectedDate = json['collectedDate'] as String?,
       notices = List<String>.unmodifiable(
         json['notices'] as List? ?? const [],
       ),
       sourceUrl = json['sourceUrl'] as String,
       courses = List.unmodifiable(
         (json['courses'] as List).map(
           (c) => UniversityCourse.fromJson({
             ...organizationDirectory?.apply(
                   Map<String, dynamic>.from(c as Map),
                 ) ??
                 Map<String, dynamic>.from(c as Map),
             'appRemarks': (json['appRemarks'] as Map?)?[c['sourceId']],
           }),
         ),
       ) {
    if ((json['schemaVersion'] != 1 && json['schemaVersion'] != 2) ||
        (json['schemaVersion'] == 1 &&
            courses.any((c) => c.meetings.any((m) => m.date != null))) ||
        universityId.trim().isEmpty ||
        (campusName != null && campusName!.trim().isEmpty) ||
        courses.any(
          (c) =>
              c.campus != campus ||
              c.academicYear != json['academicYear'] ||
              c.semester != json['semester'],
        ) ||
        courses
                .expand((c) => [c.sourceId, ...c.sourceIdAliases])
                .toSet()
                .length !=
            courses.fold<int>(
              courses.length,
              (count, c) => count + c.sourceIdAliases.length,
            )) {
      throw const FormatException('Invalid university dataset');
    }
  }

  /// [publishedDate] is empty when the school gives none; [collectedDate] is
  /// then the day the data was read, when recorded.
  final String universityId, campus, publishedDate, sourceUrl;
  final String? collectedDate;

  /// Short app wording about the dataset. How it was collected stays in the
  /// dataset's `sourceNotice`, which the app does not read.
  final List<String> notices;
  final String? campusName;
  String get university => universityId;
  final List<UniversityCourse> courses;
}

class UniversityCatalog {
  static Future<List<UniversityDataset>> load({
    AssetBundle? bundle,
    String? university,
  }) async {
    final assets = bundle ?? rootBundle;
    final files =
        jsonDecode(await assets.loadString('assets/timetable/catalog.json'))
            as List;
    // Raw JSON is read uncached so it is released after parsing, and one
    // isolate both decodes and builds it. File names start with the school id,
    // which the isolate checks against each file's own universityId.
    final texts = <String>[];
    final organizationTexts = <String, String>{};
    for (final path in files.cast<String>()) {
      final name = path.split('/').last;
      if (university != null && !name.startsWith('$university-')) {
        continue;
      }
      texts.add(await assets.loadString(path, cache: false));
      final school = name.split('-').first;
      organizationTexts[school] ??= await assets.loadString(
        'assets/timetable/organizations/$school.json',
        cache: false,
      );
    }
    if (texts.isEmpty) return [];
    return compute(_buildDatasets, (texts, organizationTexts, university));
  }
}

List<UniversityDataset> _buildDatasets(
  (List<String>, Map<String, String>, String?) input,
) {
  final (datasetTexts, texts, university) = input;
  final organizations = <String, CourseOrganizationDirectory>{};
  for (final entry in texts.entries) {
    final directory = CourseOrganizationDirectory.fromJson(
      jsonDecode(entry.value) as Map<String, dynamic>,
    );
    if (directory.university != entry.key) {
      throw const FormatException('Organization university mismatch');
    }
    organizations[entry.key] = directory;
  }
  final datasets = <UniversityDataset>[];
  for (final text in datasetTexts) {
    final json = jsonDecode(text) as Map<String, dynamic>;
    final organization =
        organizations[json['universityId'] as String? ?? 'smu'];
    if (organization == null) {
      throw const FormatException(
        'Catalog file name does not match its school',
      );
    }
    final dataset = UniversityDataset.fromJson(
      json,
      organizationDirectory: organization,
    );
    if (university != null && dataset.university != university) {
      throw const FormatException('Catalog university does not match its file');
    }
    datasets.add(dataset);
  }
  return datasets;
}
