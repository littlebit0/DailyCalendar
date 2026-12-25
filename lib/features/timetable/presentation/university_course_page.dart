import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/update/update_required_view.dart';
import '../../../core/academic/university_support_policy.dart';
import '../../../core/widgets/smooth_mouse_wheel_scroll_controller.dart';
import '../domain/course_organization.dart';
import '../data/timetable_store.dart';
import '../data/university_catalog.dart';
import '../domain/timetable.dart';
import '../domain/timetable_term.dart';
import '../domain/timetable_colors.dart';
import '../domain/university_course.dart';
import 'timetable_term_picker.dart';

/// A full-screen host for callers that do not have a timetable preview beside it.
class UniversityCoursePage extends StatelessWidget {
  const UniversityCoursePage({
    super.key,
    required this.store,
    this.loadCatalog = UniversityCatalog.load,
    this.initialCampus,
    this.university = 'smu',
  });
  final Future<List<UniversityDataset>> Function() loadCatalog;
  final TimetableStore store;
  final String? initialCampus;
  final String university;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('학교 시간표에서 선택'))),
    body: SafeArea(
      top: false,
      child: UniversityCoursePanel(
        store: store,
        loadCatalog: loadCatalog,
        initialCampus: initialCampus,
        university: university,
        onAdd: (course, mode) async {
          if (blockedByRequiredUpdateIn(context)) return false;
          await store.save(
            TimetableClass.fromJson({
              ...course.toTimetable(id: const Uuid().v4(), mode: mode).toJson(),
              'colorValue': selectNewCourseColor(store.activeClasses),
            }),
          );
          return true;
        },
      ),
    ),
  );
}

/// Search results expand in place. A candidate is not saved until the user
/// chooses a lecture mode and confirms the addition.
class UniversityCoursePanel extends StatefulWidget {
  const UniversityCoursePanel({
    super.key,
    required this.store,
    this.loadCatalog = UniversityCatalog.load,
    required this.onAdd,
    this.onPreviewChanged,
    this.initialCampus,
    this.university = 'smu',
  });
  final TimetableStore store;
  final Future<List<UniversityDataset>> Function() loadCatalog;
  final Future<bool> Function(UniversityCourse, LectureMode) onAdd;
  final ValueChanged<UniversityCourse?>? onPreviewChanged;
  final String? initialCampus;
  final String university;

  @override
  State<UniversityCoursePanel> createState() => _UniversityCoursePanelState();
}

class _UniversityCoursePanelState extends State<UniversityCoursePanel> {
  Object? _preparedKey, _filterKey, _unitKey;
  List<UniversityCourse> _unitCourses = [];
  List<String> _unitCategories = [];
  _PreparedCourses? _prepared;
  List<TimetableClass>? _conflictInputs;
  Map<String, List<TimetableClass>> _conflicts = {};
  (List<String>, String?, List<UniversityCourse>)? _filterResult;
  Map<String, String?> _catalogCampuses = {};
  int _catalogGeneration = 0;
  List<String> get _campuses => _catalogCampuses.isNotEmpty
      ? _catalogCampuses.keys.toList()
      : switch (widget.university) {
          'dku' => const ['jukjeon', 'cheonan'],
          'cau' => const ['seoul', 'davinci'],
          'jnu' => const ['gwangju', 'yeosu'],
          'smu' => const ['seoul', 'cheonan'],
          _ => const ['main'],
        };

  Future<List<UniversityDataset>> _loadCatalog() async {
    final generation = ++_catalogGeneration;
    if (!UniversitySupportPolicy.timetableAvailable(widget.university)) {
      return const [];
    }
    final datasets = await (widget.loadCatalog == UniversityCatalog.load
        ? UniversityCatalog.load(university: widget.university)
        : widget.loadCatalog());
    final campuses = <String, String?>{};
    for (final dataset in datasets.where(
      (d) => d.university == widget.university,
    )) {
      final previous = campuses[dataset.campus];
      if (previous != null &&
          dataset.campusName != null &&
          previous != dataset.campusName) {
        throw const FormatException('Conflicting catalog campus names');
      }
      campuses[dataset.campus] = dataset.campusName ?? previous;
    }
    if (mounted && generation == _catalogGeneration) {
      setState(() {
        _catalogCampuses = campuses;
        if (!_campuses.contains(_campus)) {
          _campus = _campuses.first;
          _organization = null;
          _sourceDepartment = null;
          _category = null;
          _resetSelection();
        }
      });
    }
    return datasets;
  }

  late Future<List<UniversityDataset>> _catalog = _loadCatalog();
  final _search = TextEditingController();
  late String _campus = widget.initialCampus ?? _campuses.first;
  CourseOrganization? _organization;
  String? _sourceDepartment;
  final _scroll = SmoothMouseWheelScrollController();
  String? _category;
  String _query = '';
  bool _hideConflicts = false;
  bool _filtersVisible = false;
  UniversityCourse? _selected;
  bool _adding = false;
  late int _year = widget.store.activeYear;
  late String _semester = widget.store.activeSemester;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_storeChanged);
  }

  @override
  void didUpdateWidget(covariant UniversityCoursePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_storeChanged);
      widget.store.addListener(_storeChanged);
      // A new host owns its preview; do not notify it during this build.
      _year = widget.store.activeYear;
      _semester = widget.store.activeSemester;
      _organization = null;
      _sourceDepartment = null;
      _resetSelection();
    }
    if (oldWidget.loadCatalog != widget.loadCatalog ||
        oldWidget.university != widget.university) {
      _catalogCampuses = {};
      _catalog = _loadCatalog();
    }
    if (oldWidget.initialCampus != widget.initialCampus ||
        oldWidget.university != widget.university) {
      _campus = widget.initialCampus ?? _campuses.first;
      _organization = null;
      _sourceDepartment = null;
      _category = null;
      _resetSelection();
    }
  }

  void _storeChanged() {
    final termChanged =
        _year != widget.store.activeYear ||
        _semester != widget.store.activeSemester;
    final selectedWasSaved =
        _selected != null &&
        widget.store.activeClasses.any(
          (course) => course.sourceId == _selected!.sourceId,
        );
    final clearPreview = _selected != null && (termChanged || selectedWasSaved);
    setState(() {
      if (termChanged) {
        _year = widget.store.activeYear;
        _semester = widget.store.activeSemester;
        _organization = null;
        _sourceDepartment = null;
        _category = null;
      }
      if (termChanged) _resetSelection();
    });
    if (clearPreview) widget.onPreviewChanged?.call(null);
  }

  void _resetSelection() {
    _selected = null;
  }

  void _changeFilter(VoidCallback update) {
    if (_adding) return;
    final hadPreview = _selected != null;
    setState(() {
      update();
      _resetSelection();
    });
    if (hadPreview) widget.onPreviewChanged?.call(null);
  }

  void _select(UniversityCourse course) {
    if (_adding) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _selected = _selected?.sourceId == course.sourceId ? null : course;
      _filtersVisible = false;
    });
    final alreadyAdded = widget.store.activeClasses.any(
      (saved) => saved.sourceId == _selected?.sourceId,
    );
    widget.onPreviewChanged?.call(alreadyAdded ? null : _selected);
  }

  Future<bool> _add(UniversityCourse course, LectureMode mode) async {
    if (_adding) return false;
    setState(() => _adding = true);
    try {
      final success = await widget.onAdd(course, mode);
      if (success && mounted) widget.onPreviewChanged?.call(null);
      return success;
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_storeChanged);
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _campusName(String campus) =>
      _catalogCampuses[campus] ??
      context.tr(switch (campus) {
        'seoul' => '서울캠퍼스',
        'jukjeon' => '죽전캠퍼스',
        'davinci' => '다빈치캠퍼스',
        'gwangju' => '광주캠퍼스',
        'yeosu' => '여수캠퍼스',
        'cheonan' => '천안캠퍼스',
        'main' => '전체',
        _ => campus,
      });

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_adding,
    child: AbsorbPointer(
      absorbing: _adding,
      child: FutureBuilder<List<UniversityDataset>>(
        future: _catalog,
        builder: (context, snapshot) {
          if (!UniversitySupportPolicy.timetableAvailable(widget.university)) {
            return _CatalogMessage(
              icon: Icons.school_outlined,
              message: context.tr('이 대학의 학교 시간표는 아직 지원하지 않아요.'),
            );
          }
          // A replacement future can retain the previous school snapshot.
          // Its campus and category filters are no longer valid while loading.
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _CatalogMessage(
              icon: Icons.cloud_off_outlined,
              message: context.tr('강의 목록을 불러오지 못했어요.'),
              action: TextButton.icon(
                onPressed: () {
                  final catalog = _loadCatalog();
                  setState(() {
                    _catalog = catalog;
                  });
                },
                icon: const Icon(Icons.refresh),
                label: Text(context.tr('다시 시도')),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return _catalogView(snapshot.data!);
        },
      ),
    ),
  );

  void _selectOrganization(CourseOrganization? unit) => _changeFilter(() {
    _organization = unit;
    _sourceDepartment = null;
    _category = null;
  });

  // Department lookup contains major courses for every supported school. A
  // college's own choice holds every course it opens, either as a mapped
  // college-hosted organization or under an unmapped raw label of its name.
  bool _matchesUnit(UniversityCourse course) =>
      (_organization == null ||
          (_organization!.isCollegeHosted
              ? course.matchesOrganization(_organization!) ||
                    _opensUnderCollegeLabel(course, _organization!.college!)
              : course.matchesOrganization(_organization!) &&
                    course.isMajorForOrganization(_organization!))) &&
      (_sourceDepartment == null ||
          (course.departments.contains(_sourceDepartment) &&
              course.isMajorForSourceDepartment(_sourceDepartment!)));

  static bool _opensUnderCollegeLabel(
    UniversityCourse course,
    String college,
  ) =>
      course.departments.contains(college) &&
      !course.offeringOrganizations.any((unit) => unit.sourceLabel == college);

  List<String> _classificationLabels(UniversityCourse course) {
    if (_organization case final CourseOrganization unit
        when unit.isCollegeHosted && !course.matchesOrganization(unit)) {
      return course.classificationLabelsFor(unit.college);
    }
    if (_sourceDepartment case final String department) {
      return course.majorClassificationLabelsForSourceDepartment(department);
    }
    if (_organization case final CourseOrganization unit
        when !unit.isCollegeHosted) {
      return course.majorClassificationLabelsForOrganization(unit);
    }
    return course.classificationLabelsForOrganization(_organization);
  }

  /// Shown without an expandable parent: no published parent, or a college
  /// that runs only its own courses.
  bool _isTopLevel(_OrganizationGroup group) =>
      group.title == null || group.departments.isEmpty;

  /// One college's own choice (named after the college) and its departments.
  List<Widget> _organizationChips(_OrganizationGroup group) => [
    if (group.directCollege ?? group.directSourceLabel
        case final String college)
      ChoiceChip(
        key: ValueKey('course-college-direct-$college'),
        label: Text(college),
        selected:
            _organization?.isCollegeHosted == true &&
            _organization?.college == college,
        onSelected: (selected) => _selectOrganization(
          selected
              ? CourseOrganization(
                  college: college,
                  department: null,
                  sourceLabel: college,
                )
              : null,
        ),
      ),
    for (final unit in group.departments)
      ChoiceChip(
        key: ValueKey('course-department-${unit.key}'),
        label: Text(unit.department!),
        selected: _organization?.key == unit.key,
        onSelected: (selected) => _selectOrganization(selected ? unit : null),
      ),
  ];

  Widget _sourceChip(String label) => ChoiceChip(
    key: ValueKey('course-source-$label'),
    label: Text(label),
    selected: _sourceDepartment == label,
    onSelected: (selected) => _selectSourceLabel(selected ? label : null),
  );

  void _selectSourceLabel(String? label) => _changeFilter(() {
    _organization = null;
    _sourceDepartment = label;
    _category = null;
  });

  /// The term stays the user's choice: only this tap moves the timetable to it.
  Widget _latestTermButton((int, String) term) => FilledButton.tonal(
    key: const ValueKey('course-open-latest-term'),
    onPressed: () => widget.store.selectTerm(term.$1, term.$2),
    child: Text(
      context.tr(
        '{term} 자료 보기',
        args: {'term': timetableTermLabel(context, term.$1, term.$2)},
      ),
    ),
  );

  Widget _catalogView(List<UniversityDataset> catalog) {
    final theme = Theme.of(context);
    final key = (catalog, widget.university, _campus, _year, _semester);
    if (_preparedKey != key) {
      _preparedKey = key;
      _prepared = _PreparedCourses(
        catalog,
        widget.university,
        _campus,
        _year,
        _semester,
      );
      _conflictInputs = null;
    }
    final prepared = _prepared!;
    final datasets = prepared.datasets;
    final all = prepared.all;
    final organizationGroups = prepared.organizationGroups;
    final sourceDepartments = prepared.sourceDepartments;
    final saved = widget.store.activeClasses;
    if (!listEquals(_conflictInputs, saved)) {
      _conflictInputs = List.of(saved);
      _conflicts = {
        for (final course in all)
          course.sourceId: _conflictingClasses(course, saved),
      };
    }
    final conflicts = _conflicts;
    final unitKey = (prepared, _organization, _sourceDepartment);
    if (_unitKey != unitKey) {
      _unitKey = unitKey;
      _unitCourses = all.where(_matchesUnit).toList();
      final availableLabels = _unitCourses
          .expand(_classificationLabels)
          .toSet();
      _unitCategories = <String>[
        for (final category in CourseCategory.values)
          if (availableLabels.remove(category.label)) category.label,
        ...(availableLabels.toList()..sort()),
      ];
    }
    final filterKey = (
      prepared,
      _organization,
      _sourceDepartment,
      _category,
      _hideConflicts,
      _query,
      conflicts,
    );
    if (_filterKey != filterKey) {
      _filterKey = filterKey;
      final categoryLabels = _unitCategories;
      final activeCategory = categoryLabels.contains(_category)
          ? _category
          : null;
      final query = _query.trim().toLowerCase();
      final words = query.isEmpty
          ? const <String>[]
          : query.split(RegExp(r'\s+'));
      final courses = _unitCourses.where((course) {
        if (activeCategory != null &&
            !_classificationLabels(course).contains(activeCategory)) {
          return false;
        }
        if (_hideConflicts && conflicts[course.sourceId]!.isNotEmpty) {
          return false;
        }
        return words.isEmpty || prepared.search[course]!.matches(words);
      }).toList();
      if (query.isNotEmpty) {
        final ranks = {
          for (final course in courses) course: course.queryRank(query),
        };
        courses.sort((a, b) {
          final ranked = ranks[a]!.compareTo(ranks[b]!);
          if (ranked != 0) return ranked;
          final title = a.title.compareTo(b.title);
          if (title != 0) return title;
          final code = a.code.compareTo(b.code);
          if (code != 0) return code;
          return (int.tryParse(a.section) ?? 0).compareTo(
            int.tryParse(b.section) ?? 0,
          );
        });
      }
      _filterResult = (categoryLabels, activeCategory, courses);
    }
    final (categoryLabels, activeCategory, courses) = _filterResult!;
    final addedIds = saved
        .map((course) => course.sourceId)
        .whereType<String>()
        .toSet();
    final courseIndices = {
      for (final (index, course) in courses.indexed)
        'course-card-${course.sourceId}': index,
    };
    final hasFilters =
        _organization != null ||
        _sourceDepartment != null ||
        activeCategory != null ||
        _hideConflicts ||
        _campus != (widget.initialCampus ?? _campuses.first);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('course-search'),
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => FocusScope.of(context).unfocus(),
                  decoration: InputDecoration(
                    hintText: context.tr('과목명 · 과목코드 · 교수 · 초성 검색'),
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: context.tr('검색어 지우기'),
                            onPressed: () => _changeFilter(() {
                              _search.clear();
                              _query = '';
                            }),
                            icon: const Icon(Icons.close, size: 18),
                          ),
                    filled: true,
                    fillColor: theme.colorScheme.surfaceContainerLow,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (value) => _changeFilter(() => _query = value),
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: (MediaQuery.sizeOf(context).width * .22).clamp(120, 240),
                child: FilledButton.tonal(
                  key: const ValueKey('course-filters-toggle'),
                  onPressed: () =>
                      setState(() => _filtersVisible = !_filtersVisible),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    backgroundColor: hasFilters
                        ? theme.colorScheme.primaryContainer
                        : null,
                  ),
                  child: Text(context.tr('학과 선택')),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: CustomScrollView(
            key: const ValueKey('university-course-panel'),
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            context.tr(switch (widget.university) {
                              'inje' => '인제대학교',
                              'hongik' => '홍익대학교',
                              'wsu' => '우송대학교',
                              'sunmoon' => '선문대학교',
                              'dju' => '대전대학교',
                              'iccu' => '인천가톨릭대학교',
                              'ewha' => '이화여자대학교',
                              'eulji' => '을지대학교',
                              'hansei' => '한세대학교',
                              'hyupsung' => '협성대학교',
                              'sungkyul' => '성결대학교',
                              'sangji' => '상지대학교',
                              'nambu' => '남부대학교',
                              'kangnam' => '강남대학교',
                              'pcu' => '배재대학교',
                              'dku' => '단국대학교',
                              'jnu' => '전남대학교',
                              'smu' => '상명대학교',
                              'snu' => '서울대학교',
                              'ajou' => '아주대학교',
                              'cau' => '중앙대학교',
                              'sejong' => '세종대학교',
                              'sku' => '서경대학교',
                              _ => widget.university,
                            }),
                            style: theme.textTheme.labelMedium,
                          ),
                          DropdownButton<String>(
                            key: const ValueKey('course-campus'),
                            value: _campus,
                            isDense: true,
                            underline: const SizedBox.shrink(),
                            style: theme.textTheme.labelMedium,
                            items: [
                              for (final campus in _campuses)
                                DropdownMenuItem(
                                  value: campus,
                                  child: Text(_campusName(campus)),
                                ),
                            ],
                            onChanged: (value) {
                              if (value == null || value == _campus) return;
                              FocusScope.of(context).unfocus();
                              _changeFilter(() {
                                _campus = value;
                                _organization = null;
                                _sourceDepartment = null;
                                _category = null;
                              });
                            },
                          ),
                        ],
                      ),
                      if (categoryLabels.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          key: const ValueKey('course-category-row'),
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final label in <String?>[
                                null,
                                ...categoryLabels,
                              ])
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    key: ValueKey(
                                      'course-category-${label == null ? 'all' : _categoryForLabel(label)?.name ?? 'native-$label'}',
                                    ),
                                    selected: activeCategory == label,
                                    showCheckmark: false,
                                    visualDensity: VisualDensity.compact,
                                    label: label == null
                                        ? Text(context.tr('전체'))
                                        : CourseCategoryLabel(
                                            category:
                                                _categoryForLabel(label) ??
                                                CourseCategory.unknown,
                                            label: label,
                                          ),
                                    onSelected: (_) =>
                                        _changeFilter(() => _category = label),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                      ],
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            '$_year $_semester${context.tr('학기')}',
                            style: theme.textTheme.labelSmall,
                          ),
                          Text(
                            context.tr(
                              '수업 {count}개',
                              args: {'count': courses.length},
                            ),
                            key: const ValueKey('course-results-count'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          if (datasets.isNotEmpty)
                            Tooltip(
                              message: datasets
                                  .map((d) => d.sourceUrl)
                                  .join('\n'),
                              child: Text(
                                '${context.tr('자료 기준일')}: ${datasets.map((d) => d.publishedDate).toSet().join(', ')}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          if (_organization != null ||
                              _sourceDepartment != null ||
                              activeCategory != null ||
                              _hideConflicts)
                            Text(
                              [
                                _organization?.label ?? _sourceDepartment,
                                if (activeCategory != null)
                                  context.tr(activeCategory),
                                if (_hideConflicts) context.tr('겹치는 강의 제외'),
                              ].whereType<String>().join(' · '),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                        ],
                      ),
                      for (final notice
                          in datasets
                              .map((d) => d.sourceNotice)
                              .where((n) => n.isNotEmpty)
                              .toSet())
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            context.tr(notice),
                            key: const ValueKey('course-source-notice'),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      if (_filtersVisible) ...[
                        const SizedBox(height: 12),
                        if (_organization != null || _sourceDepartment != null)
                          ActionChip(
                            key: const ValueKey('course-organization-reset'),
                            label: Text(context.tr('전체 주관')),
                            avatar: const Icon(Icons.close, size: 16),
                            onPressed: () => _selectOrganization(null),
                          ),
                        if (organizationGroups.isNotEmpty ||
                            sourceDepartments.isNotEmpty) ...[
                          Text(
                            context.tr(
                              organizationGroups.any((group) => group.hasDirect)
                                  ? '단과대·학과 선택'
                                  : '학과·전공 선택',
                            ),
                            style: theme.textTheme.labelLarge,
                          ),
                          // Units without a parent stand on their own: departments
                          // with no published college, colleges that only run
                          // their own courses, and source opening labels.
                          if (organizationGroups.any(_isTopLevel) ||
                              sourceDepartments.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    for (final group
                                        in organizationGroups.where(
                                          _isTopLevel,
                                        ))
                                      ..._organizationChips(group),
                                    for (final label in sourceDepartments)
                                      _sourceChip(label),
                                  ],
                                ),
                              ),
                            ),
                          for (final group in organizationGroups.where(
                            (group) => !_isTopLevel(group),
                          ))
                            ExpansionTile(
                              key: ValueKey(
                                'course-college-departments-${group.title}',
                              ),
                              title: Text(group.title!),
                              subtitle:
                                  group.departments.any(
                                    (unit) => unit.affiliationUnconfirmed,
                                  )
                                  ? Text(context.tr('소속을 확인하지 못해 이름으로 나눴어요'))
                                  : null,
                              expansionAnimationStyle:
                                  MediaQuery.disableAnimationsOf(context)
                                  ? AnimationStyle.noAnimation
                                  : const AnimationStyle(
                                      duration: Duration(milliseconds: 180),
                                      curve: Curves.easeOutCubic,
                                    ),
                              initiallyExpanded:
                                  _organization != null &&
                                  _organization?.displayGroup == group.title,
                              tilePadding: EdgeInsets.zero,
                              childrenPadding: const EdgeInsets.only(
                                bottom: 12,
                              ),
                              children: [
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: _organizationChips(group),
                                  ),
                                ),
                              ],
                            ),
                        ] else
                          Text(context.tr('학교가 공개한 주관 학과 정보가 없어요.')),
                        CheckboxListTile(
                          key: const ValueKey('course-hide-conflicts'),
                          value: _hideConflicts,
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(context.tr('겹치는 강의 제외')),
                          onChanged: (value) => _changeFilter(
                            () => _hideConflicts = value ?? false,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (all.isEmpty || courses.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _CatalogMessage(
                    icon: all.isEmpty
                        ? Icons.calendar_month_outlined
                        : Icons.search_off,
                    message: context.tr(
                      all.isEmpty
                          ? '이 학기의 학교 자료가 없어요. 수업은 직접 추가할 수 있어요.'
                          : '검색 결과가 없어요.',
                    ),
                    action: all.isEmpty
                        ? prepared.latestTerm == null
                              ? null
                              : _latestTermButton(prepared.latestTerm!)
                        : TextButton(
                            onPressed: () => _changeFilter(() {
                              _search.clear();
                              _query = '';
                              _organization = null;
                              _sourceDepartment = null;
                              _category = null;
                              _hideConflicts = false;
                            }),
                            child: Text(context.tr('검색 조건 지우기')),
                          ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  sliver: SliverList.builder(
                    itemCount: courses.length,
                    findChildIndexCallback: (key) => key is ValueKey<String>
                        ? courseIndices[key.value]
                        : null,
                    itemBuilder: (context, index) {
                      final course = courses[index];
                      final added = addedIds.contains(course.sourceId);
                      final selected = _selected?.sourceId == course.sourceId;
                      return _CourseCard(
                        key: ValueKey('course-card-${course.sourceId}'),
                        course: course,
                        added: added,
                        selected: selected,
                        conflicting: conflicts[course.sourceId]!.isNotEmpty,
                        categories: _classificationLabels(course),
                        onTap: () => _select(course),
                        details: selected
                            ? _CourseDetails(
                                key: ValueKey(
                                  'course-expanded-${course.sourceId}',
                                ),
                                course: course,
                                added: added,
                                conflicting: conflicts[course.sourceId]!,
                                onAdd: _add,
                              )
                            : null,
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CourseDetails extends StatefulWidget {
  const _CourseDetails({
    super.key,
    required this.course,
    required this.added,
    required this.conflicting,
    required this.onAdd,
  });
  final UniversityCourse course;
  final bool added;
  final List<TimetableClass> conflicting;
  final Future<bool> Function(UniversityCourse, LectureMode) onAdd;

  @override
  State<_CourseDetails> createState() => _CourseDetailsState();
}

class _CourseDetailsState extends State<_CourseDetails>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  LectureMode? _selectedMode;
  bool _modeRequired = false;
  bool _adding = false;
  bool _addFailed = false;

  Future<void> _add(UniversityCourse course) async {
    if (_adding || widget.added || !course.canAddToTimetable) return;
    final mode = _selectedMode;
    if (mode == null) {
      setState(() => _modeRequired = true);
      return;
    }
    setState(() {
      _adding = true;
      _addFailed = false;
    });
    var success = false;
    try {
      success = await widget.onAdd(course, mode);
    } catch (_) {
      // A rejected write keeps the selected mode and course available for retry.
    }
    if (!mounted) return;
    setState(() {
      _adding = false;
      _addFailed = !success;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _details(widget.course, widget.conflicting);
  }

  Widget _details(UniversityCourse course, List<TimetableClass> conflicting) {
    final theme = Theme.of(context);
    return Padding(
      key: ValueKey('course-details-${course.sourceId}'),
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 20),
          Text(
            course.departments.join(' · '),
            style: theme.textTheme.bodySmall,
          ),
          if (course.departmentClassifications.values.any(
                (v) => v.trim().isNotEmpty,
              ) ||
              course.sourceClassification.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(context.tr('공식 이수구분'), style: theme.textTheme.labelSmall),
            if (course.departmentClassifications.isEmpty)
              Text(
                course.sourceClassification,
                style: theme.textTheme.bodySmall,
              ),
            for (final entry in course.departmentClassifications.entries.where(
              (e) => e.value.trim().isNotEmpty,
            ))
              Text(
                '${entry.key}: ${entry.value}',
                style: theme.textTheme.bodySmall,
              ),
          ],
          const SizedBox(height: 6),
          if (course.credits != null)
            Text(
              '${context.tr('학점')}: ${_creditText(course.credits!)}',
              style: theme.textTheme.bodySmall,
            )
          else ...[
            Text(
              context.tr('학과마다 학점이 달라요. 학교 원문을 확인해 주세요.'),
              style: theme.textTheme.bodySmall,
            ),
            for (final entry in course.departmentCredits.entries)
              Text(
                '${entry.key}: ${_creditText(entry.value)}',
                style: theme.textTheme.bodySmall,
              ),
          ],
          if (course.sourceSchedule.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(context.tr('공식 수업 시간'), style: theme.textTheme.labelSmall),
            Text(course.sourceSchedule, style: theme.textTheme.bodySmall),
          ],
          if (course.sourceClassroom.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(context.tr('강의실'), style: theme.textTheme.labelSmall),
            Text(course.sourceClassroom, style: theme.textTheme.bodySmall),
          ],
          if (!course.canAddToTimetable) ...[
            const SizedBox(height: 10),
            Text(
              context.tr(
                '시간표에 넣을 수 있는 시간 정보가 없어요. 학교에서 시간을 확인한 뒤 직접 추가해 주세요.',
              ),
              key: ValueKey('course-schedule-unavailable-${course.sourceId}'),
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (course.canAddToTimetable && !course.hasSchedulableMeetings) ...[
            const SizedBox(height: 10),
            Text(
              context.tr('요일·시각이 없는 강좌예요. 추가하면 시간표 아래 원격·시간 미정 강좌에 보여요.'),
              key: ValueKey('course-untimed-${course.sourceId}'),
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (course.remarks.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(context.tr('비고'), style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(
              course.remarks,
              key: ValueKey('course-remarks-${course.sourceId}'),
              style: theme.textTheme.bodyMedium,
            ),
          ],
          if (!widget.added &&
              conflicting.isNotEmpty &&
              _selectedMode != LectureMode.video) ...[
            const SizedBox(height: 10),
            Text(
              '${context.tr('시간 겹침')}: ${conflicting.map((c) => c.title).join(', ')}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          if (!widget.added && course.canAddToTimetable) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<LectureMode>(
              key: ValueKey('course-mode-${course.sourceId}'),
              initialValue: _selectedMode,
              decoration: InputDecoration(
                labelText: context.tr('기본 강의 방식'),
                border: const OutlineInputBorder(),
                errorText: _modeRequired
                    ? context.tr('강의 방식을 직접 골라 주세요.')
                    : null,
                errorMaxLines: 2,
                contentPadding: const EdgeInsets.all(12),
              ),
              isExpanded: true,
              items: [
                for (final mode in LectureMode.values.where(
                  (mode) =>
                      mode != LectureMode.cancelled && mode != LectureMode.exam,
                ))
                  DropdownMenuItem(
                    value: mode,
                    child: Text(context.tr(lectureModeLabel(mode))),
                  ),
              ],
              onChanged: _adding
                  ? null
                  : (value) => setState(() {
                      _selectedMode = value;
                      _modeRequired = false;
                    }),
            ),
            const SizedBox(height: 10),
            Text(
              context.tr('추가하기 전에 실제 수강 내역과 시간을 확인해 주세요.'),
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (_addFailed && !widget.added) ...[
            const SizedBox(height: 8),
            Text(
              context.tr('강의를 추가하지 못했어요. 다시 시도해 주세요.'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: ValueKey('course-add-${course.sourceId}'),
              onPressed: _adding || widget.added || !course.canAddToTimetable
                  ? null
                  : () => _add(course),
              icon: _adding
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(widget.added ? Icons.check : Icons.add, size: 18),
              label: Text(context.tr(widget.added ? '추가됨' : '시간표에 추가')),
            ),
          ),
        ],
      ),
    );
  }
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({
    super.key,
    required this.course,
    required this.added,
    required this.selected,
    required this.conflicting,
    required this.categories,
    this.onTap,
    this.details,
  });
  final UniversityCourse course;
  final Widget? details;
  final bool added, selected, conflicting;
  final List<String> categories;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? colors.surfaceContainerLow : colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              expanded: selected,
              child: ListTile(
                key: ValueKey(course.sourceId),
                contentPadding: const EdgeInsets.fromLTRB(14, 2, 12, 2),
                title: Text(
                  course.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final category in categories)
                            CourseCategoryLabel(
                              category:
                                  _categoryForLabel(category) ??
                                  CourseCategory.unknown,
                              label: category,
                            ),
                          Text(
                            course.codeAndSection,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${course.professor}${course.credits == null ? '' : ' · ${_creditText(course.credits!)}${context.tr('학점')}'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      for (final meeting in timetableDisplayMeetings(
                        course.meetings,
                      ))
                        Text(
                          _meetingText(context, meeting),
                          style: theme.textTheme.bodySmall,
                        ),
                      if (!course.hasSchedulableMeetings)
                        Text(
                          context.tr('시간 확인이 필요해요'),
                          style: theme.textTheme.bodySmall,
                        ),
                      if (added || conflicting)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            context.tr(added ? '추가됨' : '시간 겹침'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: added ? colors.primary : colors.error,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                trailing: Icon(
                  selected ? Icons.expand_less : Icons.expand_more,
                  color: colors.primary,
                ),
                onTap: onTap,
              ),
            ),
            AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              alignment: Alignment.topCenter,
              child: details ?? const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }
}

CourseCategory? _categoryForLabel(String label) {
  for (final category in CourseCategory.values) {
    if (category.label == label) return category;
  }
  return null;
}

/// Fixed hues and readable text identify categories in both themes.
Color courseCategoryColor(CourseCategory category) => switch (category) {
  CourseCategory.major => const Color(0xff657faf),
  CourseCategory.certification => const Color(0xffaa6d74),
  CourseCategory.requiredMajor => const Color(0xff9b6188),
  CourseCategory.foundation => const Color(0xff7b8444),
  CourseCategory.advancedMajor => const Color(0xff8c66bf),
  CourseCategory.electiveMajor => const Color(0xff467ec5),
  CourseCategory.minorMajor => const Color(0xff7582a4),
  CourseCategory.teaching => const Color(0xffbf7153),
  CourseCategory.generalEducation => const Color(0xff488979),
  CourseCategory.requiredGeneralEducation => const Color(0xff39816e),
  CourseCategory.electiveGeneralEducation => const Color(0xff668b48),
  CourseCategory.general => const Color(0xff7a8190),
  CourseCategory.microDegree => const Color(0xff9c7c35),
  CourseCategory.unknown => const Color(0xff7d7d7d),
};

class CourseCategoryLabel extends StatelessWidget {
  const CourseCategoryLabel({super.key, required this.category, this.label});
  final CourseCategory category;
  final String? label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          color: courseCategoryColor(category),
          shape: BoxShape.circle,
        ),
      ),
      const SizedBox(width: 5),
      Text(
        context.tr(label ?? category.label),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    ],
  );
}

class _CatalogMessage extends StatelessWidget {
  const _CatalogMessage({
    required this.icon,
    required this.message,
    this.action,
  });
  final IconData icon;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 28,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 8),
          Text(message, textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 8), action!],
        ],
      ),
    ),
  );
}

/// Saved classes whose lessons collide with [course] on a real date.
@visibleForTesting
List<TimetableClass> conflictingClasses(
  UniversityCourse course,
  List<TimetableClass> saved,
) => _conflictingClasses(course, saved);

/// Two weekly lessons can only collide on a date inside both teaching periods.
/// A missing period means the whole term, so it never rules a collision out.
bool _periodsShareWeekday(
  TimetablePeriod? first,
  TimetablePeriod? second,
  int weekday,
) {
  if (first == null || second == null) return true;
  final start = first.start.isAfter(second.start) ? first.start : second.start;
  final end = first.end.isBefore(second.end) ? first.end : second.end;
  for (var day = start, i = 0; !day.isAfter(end) && i < 7; i++) {
    if (day.weekday == weekday) return true;
    day = DateTime(day.year, day.month, day.day + 1);
  }
  return false;
}

List<TimetableClass> _conflictingClasses(
  UniversityCourse course,
  List<TimetableClass> saved,
) => saved
    .where(
      (existing) =>
          existing.sourceId != course.sourceId &&
          existing.defaultMode != LectureMode.video &&
          existing.meetings.any(
            (meeting) => course.meetings.any(
              (candidate) =>
                  meeting.weekday == candidate.weekday &&
                  (meeting.date != null ||
                      candidate.date != null ||
                      _periodsShareWeekday(
                        existing.period,
                        course.period,
                        meeting.weekday,
                      )) &&
                  (meeting.date == null ||
                      candidate.date == null ||
                      meeting.date == candidate.date) &&
                  (candidate.date == null ||
                      existing.period == null ||
                      existing.period!.contains(candidate.teachingDate!)) &&
                  (meeting.date == null ||
                      course.period == null ||
                      course.period!.contains(meeting.teachingDate!)) &&
                  // Published times decide a collision; the half-hour slot
                  // values would join lessons that only share a grid row.
                  meeting.originalStartMinute < candidate.originalEndMinute &&
                  candidate.originalStartMinute < meeting.originalEndMinute,
            ),
          ),
    )
    .toList();

String _meetingText(BuildContext context, ClassMeeting meeting) {
  final day = DateFormat.E(
    Localizations.localeOf(context).toLanguageTag(),
  ).format(DateTime(2026, 1, 5 + meeting.weekday - 1));
  return '$day ${_time(meeting.startMinute)}–${_time(meeting.endMinute)}${meeting.classroom.isEmpty ? '' : ' · ${meeting.classroom}'}';
}

String _time(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';
String _creditText(num value) => value == value.roundToDouble()
    ? value.toInt().toString()
    : value.toString();

class _PreparedCourses {
  _PreparedCourses(
    List<UniversityDataset> catalog,
    String university,
    String campus,
    int year,
    String semester,
  ) {
    datasets = catalog
        .where(
          (d) =>
              d.universityId == university &&
              d.campus == campus &&
              d.courses.any(
                (c) => c.academicYear == year && c.semester == semester,
              ),
        )
        .toList();
    all = datasets
        .expand((d) => d.courses)
        .where((c) => c.academicYear == year && c.semester == semester)
        .toList();
    if (all.isEmpty) {
      final terms = {
        for (final dataset in catalog)
          if (dataset.universityId == university && dataset.campus == campus)
            for (final course in dataset.courses)
              (course.academicYear, course.semester),
      }.toList()..sort(compareTermsNewestFirst);
      latestTerm = terms.firstOrNull;
    }
    final organizations = <String, CourseOrganization>{
      for (final course in all)
        for (final unit in course.offeringOrganizations)
          if (unit.isCollegeHosted || course.isMajorForOrganization(unit))
            '${unit.key}\u0000${unit.displayGroup}': unit,
    }.values.toList()..sort((a, b) => a.label.compareTo(b.label));
    colleges =
        organizations
            .where((unit) => unit.isCollegeHosted)
            .map((unit) => unit.college)
            .whereType<String>()
            .toSet()
            .toList()
          ..sort();
    final departmentGroups = <String?, List<CourseOrganization>>{};
    for (final unit in organizations.where((unit) => unit.department != null)) {
      (departmentGroups[unit.displayGroup] ??= []).add(unit);
    }
    // A college appears once: its direct-hosting choice and its departments
    // share one parent instead of separate college and department lists.
    organizationGroups = [
      if (departmentGroups[null] case final ungrouped?)
        _OrganizationGroup(null, null, ungrouped),
      for (final title in {
        ...colleges,
        ...departmentGroups.keys.whereType<String>(),
      }.toList()..sort())
        _OrganizationGroup(
          title,
          colleges.contains(title) ? title : null,
          departmentGroups[title] ?? const [],
        ),
    ];
    // Preserve source filters where no verified academic organization exists.
    // Cohort and administration labels remain literal, without guessed parents.
    sourceDepartments =
        all
            .expand(
              (course) => course.departments.where(
                (label) =>
                    course.isMajorForSourceDepartment(label) &&
                    !course.offeringOrganizations.any(
                      (unit) => unit.sourceLabel == label,
                    ),
              ),
            )
            .where((label) => label.trim().isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    // A raw opening label naming a college shown above is that college's own
    // offering, whatever its classification. It joins the college's own choice
    // instead of a separate source filter; other unrepresented labels stay
    // literal.
    final groupTitles = organizationGroups
        .map((group) => group.title)
        .whereType<String>()
        .toSet();
    final collegeLabels = {
      for (final course in all)
        for (final label in course.departments)
          if (groupTitles.contains(label) &&
              !course.offeringOrganizations.any(
                (unit) => unit.sourceLabel == label,
              ))
            label,
    };
    sourceDepartments = sourceDepartments
        .where((label) => !collegeLabels.contains(label))
        .toList();
    organizationGroups = [
      for (final group in organizationGroups)
        collegeLabels.contains(group.title)
            ? _OrganizationGroup(
                group.title,
                group.directCollege,
                group.departments,
                directSourceLabel: group.title,
              )
            : group,
    ];
    search = {
      for (final course in all) course: UniversityCourseSearchText(course),
    };
  }
  late final List<UniversityDataset> datasets;
  late final List<UniversityCourse> all;

  /// Latest term this campus publishes, when the chosen term has no courses.
  (int, String)? latestTerm;
  late final List<String> colleges;
  late List<String> sourceDepartments;
  late List<_OrganizationGroup> organizationGroups;
  late final Map<UniversityCourse, UniversityCourseSearchText> search;
}

/// A college or official program family shown as one expandable parent.
class _OrganizationGroup {
  const _OrganizationGroup(
    this.title,
    this.directCollege,
    this.departments, {
    this.directSourceLabel,
  });

  /// Null for departments without any published parent.
  final String? title;

  /// Set when the college itself directly hosts courses.
  final String? directCollege;
  final List<CourseOrganization> departments;

  /// Set when the college's own courses are published only under its name as
  /// a raw opening label rather than as a college-hosted organization.
  final String? directSourceLabel;
  bool get hasDirect => directCollege != null || directSourceLabel != null;
}
