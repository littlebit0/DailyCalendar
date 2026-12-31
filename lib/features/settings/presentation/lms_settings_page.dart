import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/update/update_required_view.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/lms/lms_controller.dart';
import '../../../core/lms/lms_models.dart';
import '../../../core/lms/lms_sync_service.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/lms/lms_web_session.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/premium/premium_entitlement.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/widgets/smooth_mouse_wheel_scroll_controller.dart';
import '../../events/domain/event_category.dart';
import 'lms_login_page.dart';
import 'premium_page.dart';

class LmsSettingsPage extends ConsumerStatefulWidget {
  const LmsSettingsPage({super.key});
  @override
  ConsumerState<LmsSettingsPage> createState() => _LmsSettingsPageState();
}

class _LmsSettingsPageState extends ConsumerState<LmsSettingsPage> {
  final _scrollController = SmoothMouseWheelScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  bool _opening = false;
  bool _failed = false;
  LmsLoginFailure? _failureReason;
  bool _savingCategory = false;
  bool _savingLogin = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (!mounted) return;
      final controller = ref.read(lmsControllerProvider);
      unawaited(controller.refresh());
      // A stopped refresh does not read it, and it must stay deletable.
      if (!ref.read(premiumControllerProvider).allows(PremiumFeature.lms)) {
        unawaited(controller.loadLocalLoginInfo());
      }
    });
  }

  Future<void> _login() async {
    setState(() {
      _opening = true;
      _failed = false;
      _failureReason = null;
    });
    final controller = ref.read(lmsControllerProvider);
    try {
      final session = await controller.prepareLogin();
      if (!mounted) return;
      if (session == null) throw StateError('School changed');
      final connected = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (routeContext) => UpdateRequiredPageGate(
            title: routeContext.tr('학교 LMS 연결'),
            child: LmsLoginPage(
              session: session,
              analytics: ref.read(productAnalyticsProvider),
            ),
          ),
        ),
      );
      if (connected == true) await controller.loginCompleted(session);
    } catch (error) {
      if (mounted) {
        setState(() {
          _failed = true;
          _failureReason = LmsLoginFailure.fromError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _saveDueReminder(LmsDueReminder value) async {
    final repository = ref.read(settingsRepositoryProvider);
    final current = ref.read(appSettingsProvider);
    try {
      await repository.save(
        current.copyWith(lmsDueReminder: value),
        changedFrom: current,
      );
    } on Object {
      if (!mounted) return;
      ref.read(appSettingsProvider.notifier).state = repository.load();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('선택을 저장하지 못했어요. 다시 시도해 주세요.'))),
      );
      return;
    }
    if (!mounted) return;
    ref.read(appSettingsProvider.notifier).state = repository.load();
    unawaited(
      ref
          .read(googleDriveSyncServiceProvider)
          .queueSettingsBackup()
          .catchError((_) {}),
    );
    if (!value.enabled || current.lmsDueReminder.enabled) return;
    try {
      await ref.read(askForNotificationPermissionProvider)();
    } on Object {
      // The choice is kept; the reminders wait for the permission.
    }
  }

  Future<void> _configureAutomaticLogin() async {
    final controller = ref.read(lmsControllerProvider);
    final owner = ref
        .read(settingsRepositoryProvider)
        .dailyAccount()
        ?.googleAccount
        ?.email;
    final school = controller.schoolId;
    final values = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const _LocalLmsLoginDialog(),
    );
    if (values == null || !mounted) return;
    if (owner !=
            ref
                .read(settingsRepositoryProvider)
                .dailyAccount()
                ?.googleAccount
                ?.email ||
        school != controller.schoolId) {
      return;
    }
    setState(() {
      _savingLogin = true;
      _failed = false;
      _failureReason = null;
    });
    try {
      await controller.saveAutomaticLogin(values.$1, values.$2);
    } catch (error) {
      if (mounted) {
        setState(() {
          _failed = true;
          _failureReason = LmsLoginFailure.fromError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _savingLogin = false);
    }
  }

  Future<void> _retrySavedLogin() async {
    setState(() {
      _savingLogin = true;
      _failed = false;
      _failureReason = null;
    });
    try {
      await ref.read(lmsControllerProvider).retryAutomaticLogin();
    } catch (error) {
      if (mounted) {
        setState(() {
          _failed = true;
          _failureReason = LmsLoginFailure.fromError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _savingLogin = false);
    }
  }

  Future<void> _removeAutomaticLogin() async {
    setState(() {
      _savingLogin = true;
      _failed = false;
      _failureReason = null;
    });
    try {
      await ref.read(lmsControllerProvider).removeAutomaticLogin();
    } catch (error) {
      if (mounted) {
        setState(() {
          _failed = true;
          _failureReason = LmsLoginFailure.fromError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _savingLogin = false);
    }
  }

  Future<void> _selectCategory(String? id) async {
    if (id == null || _savingCategory) return;
    final repository = ref.read(settingsRepositoryProvider);
    final profile = repository.load().academicProfile;
    final owner = repository.dailyAccount()?.googleAccount?.email;
    if (profile == null || owner == null) return;
    setState(() {
      _savingCategory = true;
      _failed = false;
      _failureReason = null;
    });
    try {
      await repository.saveAcademicProfile(
        profile.withLmsCategory(id),
        expectedGoogleEmail: owner,
      );
      if (!mounted) return;
      ref.read(appSettingsProvider.notifier).state = repository.load();
      unawaited(
        ref
            .read(googleDriveSyncServiceProvider)
            .queueSettingsBackup()
            .catchError((_) {}),
      );
      await ref.read(lmsControllerProvider).sync.applyConfiguredCategory();
    } catch (error) {
      if (mounted) {
        setState(() {
          _failed = true;
          _failureReason = LmsLoginFailure.fromError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _savingCategory = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final controller = ref.watch(lmsControllerProvider);
    final locked = !ref
        .watch(premiumControllerProvider)
        .allows(PremiumFeature.lms);
    final hasGoogle =
        ref.read(settingsRepositoryProvider).dailyAccount()?.googleAccount !=
        null;
    final sync = controller.sync;
    final loginAvailable = LmsController.loginAvailable;
    final busy =
        _opening ||
        _savingLogin ||
        controller.restoring ||
        sync.state == LmsSyncState.loading;
    final categories = settings.categories.where((c) => !c.locked).toList();
    final selectedCategory =
        categories
            .where((c) => c.id == settings.academicProfile?.lmsCategoryId)
            .firstOrNull
            ?.id ??
        categories.where((c) => c.id == EventCategory.basic.id).firstOrNull?.id;
    final result = sync.lastResult;
    final last = sync.lastSuccess;
    final status = locked
        ? '이용권이 없어서 새로 가져오지 않아요. 이미 가져온 일정은 그대로 있어요.'
        : controller.restoring
        ? '학교 연결을 확인하고 있어요.'
        : switch (sync.state) {
            LmsSyncState.loading => '학교에서 최신 과제·퀴즈·학습 일정을 가져오고 있어요.',
            LmsSyncState.ready =>
              result?.hasUnverifiedInformation == true
                  ? '학교 정보를 동기화했어요. 일부는 확인하지 못했어요.'
                  : '학교 정보를 동기화했어요.',
            LmsSyncState.fallback => '학교에 연결하지 못했어요. 마지막으로 확인한 정보를 보여 드려요.',
            LmsSyncState.needsLogin =>
              sync.needsLoginFailure?.message ??
                  LmsLoginFailure.needsLoginDefaultMessage,
            LmsSyncState.unsupported => '이 학교의 LMS 연결은 아직 지원하지 않아요.',
            LmsSyncState.idle => '학교 계정으로 로그인해 연결하세요.',
          };
    return UpdateRequiredPageGate(
      title: context.tr('학교 LMS 연결'),
      child: Scaffold(
        backgroundColor: DailyUi.pageBackground(context),
        appBar: DailyNavigationBar(title: context.tr('학교 LMS 연결')),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsets.all(20),
                children: [
                  DailyGroupedSection(
                    children: [
                      DailySettingsRow(
                        leading: const DailySettingsIcon(
                          icon: Icons.school_outlined,
                        ),
                        title:
                            settings.academicProfile?.displayName ??
                            context.tr('학사 정보'),
                        subtitle: context.tr('학교 LMS 연결'),
                      ),
                    ],
                  ),
                  if (locked) ...[
                    const SizedBox(height: 12),
                    DailyGroupedSection(
                      children: [
                        DailySettingsRow(
                          key: const ValueKey('lms-premium-locked'),
                          leading: const DailySettingsIcon(
                            icon: Icons.workspace_premium_outlined,
                          ),
                          title: context.tr('이용권이 필요한 기능이에요'),
                          subtitle: context.tr('이용권 보기'),
                          onTap: () => openPremiumPage(context),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (!hasGoogle)
                    Text(context.tr('Google 계정으로 로그인해 주세요.'))
                  else if (!controller.supported)
                    Text(context.tr('이 대학의 LMS 연결은 아직 지원하지 않아요.'))
                  else ...[
                    if (!loginAvailable)
                      Text(
                        context.tr(
                          'Linux에서는 학교 LMS에 로그인할 수 없어요. 다른 기기에서 연결하면 일정이 동기화돼요.',
                        ),
                        key: const ValueKey('lms-login-unavailable'),
                      )
                    else ...[
                      Text(
                        context.tr(
                          '학교 공식 로그인 화면에서 로그인하면 과제·퀴즈 마감을 자동으로 가져와요. 출석 조건을 확인한 학습 일정도 함께 가져와요.',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        context.tr(
                          '연결하면 학교 LMS에서 수업명과 과제·퀴즈·학습 콘텐츠의 제목, 마감, 제출·학습 진행 상태를 읽어 일정으로 만들어요. Google Drive 동기화를 쓰면 가져온 일정과 학교 계정 번호, 연결 여부가 Google 계정의 앱 전용 저장 영역에 함께 저장돼요. 학교 비밀번호와 로그인 기록은 Drive로 보내지 않아요.',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(context.tr('퀴즈 상태를 읽을 때 학교에 열람 기록이 남을 수 있어요.')),
                      const SizedBox(height: 12),
                      Text(
                        context.tr(
                          '앱을 켜거나 돌아올 때, 그리고 쓰는 동안 5분마다 확인해요. 학교 로그인이 끝나면 다시 로그인해야 해요.',
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    // Without a login page only an already saved login is
                    // shown, to be deleted.
                    if (loginAvailable || controller.localLoginUsername != null)
                      DailyGroupedSection(
                        label: context.tr('이 기기 자동 로그인'),
                        footer: context.tr(_localLoginNotice),
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const DailySettingsIcon(
                                      icon: Icons.lock_outline,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            context.tr('ID'),
                                            style: Theme.of(
                                              context,
                                            ).textTheme.labelLarge,
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            controller.localLoginLoading
                                                ? context.tr(
                                                    '로그인 정보를 확인하고 있어요.',
                                                  )
                                                : controller
                                                      .localLoginReadFailed
                                                ? context.tr(
                                                    '저장된 로그인 정보를 확인하지 못했어요.',
                                                  )
                                                : controller
                                                          .localLoginUsername ??
                                                      context.tr(
                                                        '저장된 로그인 정보가 없어요.',
                                                      ),
                                            key: const ValueKey(
                                              'lms-local-login-username',
                                            ),
                                            style: Theme.of(
                                              context,
                                            ).textTheme.bodyLarge,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                if (controller.lastLoginFailure != null) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    context.tr(
                                      controller.lastLoginFailure!.message,
                                    ),
                                    key: const ValueKey(
                                      'lms-login-failure-reason',
                                    ),
                                  ),
                                ],
                                if (loginAvailable &&
                                    controller.automaticLoginPaused) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    context.tr(
                                      '자동 로그인을 잠시 멈췄어요. 비밀번호와 추가 확인 단계를 살펴본 뒤 ‘저장된 정보로 다시 로그인’을 누르거나 로그인 정보를 다시 저장해 주세요.',
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 16),
                                if (loginAvailable)
                                  OutlinedButton.icon(
                                    key: const ValueKey(
                                      'lms-local-login-configure',
                                    ),
                                    onPressed:
                                        busy ||
                                            locked ||
                                            controller.localLoginLoading
                                        ? null
                                        : _configureAutomaticLogin,
                                    icon: const Icon(Icons.edit_outlined),
                                    label: Text(context.tr('로그인 정보 저장·변경')),
                                  ),
                                // Not while connected: a retry only signs in again
                                // when the school session has ended.
                                if (loginAvailable &&
                                    controller.localLoginUsername != null &&
                                    !controller.connected)
                                  FilledButton.tonalIcon(
                                    key: const ValueKey(
                                      'lms-local-login-retry',
                                    ),
                                    onPressed:
                                        busy ||
                                            locked ||
                                            controller.localLoginLoading
                                        ? null
                                        : _retrySavedLogin,
                                    icon: const Icon(Icons.login_rounded),
                                    label: Text(context.tr('저장된 정보로 다시 로그인')),
                                  ),
                                if (controller.localLoginUsername != null)
                                  TextButton.icon(
                                    key: const ValueKey(
                                      'lms-local-login-remove',
                                    ),
                                    onPressed:
                                        busy || controller.localLoginLoading
                                        ? null
                                        : _removeAutomaticLogin,
                                    style: TextButton.styleFrom(
                                      foregroundColor: DailyUi.destructive,
                                    ),
                                    icon: const Icon(Icons.delete_outline),
                                    label: Text(
                                      context.tr('이 기기의 저장된 로그인 정보 삭제'),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 20),
                    DailyGroupedSection(
                      label: context.tr('LMS 일정 분류'),
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              DropdownButtonFormField<String>(
                                key: ValueKey('lms-category-$selectedCategory'),
                                initialValue: selectedCategory,
                                isExpanded: true,
                                decoration: InputDecoration(
                                  labelText: context.tr('LMS 일정 분류'),
                                  border: const OutlineInputBorder(),
                                ),
                                items: [
                                  for (final category in categories)
                                    DropdownMenuItem(
                                      value: category.id,
                                      child: Text(
                                        context.l10n.categoryName(
                                          id: category.id,
                                          label: category.label,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                                onChanged: _savingCategory
                                    ? null
                                    : _selectCategory,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                context.tr(
                                  '선택한 분류로 LMS 일정을 자동으로 추가하고 동기화해요. 기존 연결 일정에도 적용돼요.',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _LmsDueReminderSection(
                      value: settings.lmsDueReminder,
                      onChanged: _saveDueReminder,
                    ),
                    if (!loginAvailable && _failed) ...[
                      const SizedBox(height: 20),
                      Text(
                        context.tr(
                          _failureReason?.message ??
                              '처리하지 못했어요. 잠시 후 다시 시도해 주세요.',
                        ),
                      ),
                    ],
                    if (loginAvailable) ...[
                      const SizedBox(height: 20),
                      DailyGroupedSection(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (busy || _savingCategory)
                                  const LinearProgressIndicator(),
                                const SizedBox(height: 12),
                                Text(
                                  context.tr(status),
                                  key: const ValueKey('lms-sync-status'),
                                ),
                                if (last != null)
                                  Text(
                                    context.tr(
                                      '최근 확인: {time}',
                                      args: {
                                        'time': DateFormat.yMd(
                                          context.l10n.locale.toLanguageTag(),
                                        ).add_Hm().format(last.toLocal()),
                                      },
                                    ),
                                  ),
                                if (result != null)
                                  Text(
                                    [
                                      context.tr(
                                        '수업 {count}개',
                                        args: {'count': result.courses},
                                      ),
                                      context.tr(
                                        '일정 {count}개',
                                        args: {
                                          'count':
                                              result.activities -
                                              result.unscheduled,
                                        },
                                      ),
                                    ].join(' · '),
                                  ),
                                if (result != null && result.unscheduled > 0)
                                  Text(
                                    context.tr(
                                      '마감일이 없는 항목 {count}개는 달력에 표시하지 않아요.',
                                      args: {'count': result.unscheduled},
                                    ),
                                  ),
                                if (result != null &&
                                    result.undatedLearning.isNotEmpty)
                                  _UndatedLearningList(
                                    items: result.undatedLearning,
                                  ),
                                if ((result?.learningCoverageIncomplete ==
                                        true ||
                                    (result?.unresolvedQuizStatuses ?? 0) >
                                        0)) ...[
                                  const SizedBox(height: 12),
                                  DecoratedBox(
                                    key: const ValueKey(
                                      'lms-learning-coverage-notice',
                                    ),
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.outlineVariant,
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          if (result!
                                                  .unresolvedLearningActivities >
                                              0)
                                            Text(
                                              context.tr(
                                                '학습 정보가 부족한 항목 {count}개는 추가하지 않았어요.',
                                                args: {
                                                  'count': result
                                                      .unresolvedLearningActivities,
                                                },
                                              ),
                                            ),
                                          if (result.unresolvedQuizStatuses > 0)
                                            Text(
                                              context.tr(
                                                '퀴즈 {count}개의 응시 상태를 확인하지 못했어요. 기존 완료 상태는 그대로 둬요.',
                                                args: {
                                                  'count': result
                                                      .unresolvedQuizStatuses,
                                                },
                                              ),
                                            ),
                                          if (result.failedLearningCourses > 0)
                                            Text(
                                              context.tr(
                                                '강좌 {count}개의 학습 정보를 확인하지 못했어요. 기존 학습 일정은 그대로 둬요.',
                                                args: {
                                                  'count': result
                                                      .failedLearningCourses,
                                                },
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                                if (_failed)
                                  Text(
                                    context.tr(
                                      (controller.lastLoginFailure ??
                                                  _failureReason)
                                              ?.message ??
                                          '학교에 연결하지 못했어요. 다시 시도해 주세요.',
                                    ),
                                  ),
                                const SizedBox(height: 20),
                                if (!controller.connected ||
                                    controller.needsLogin)
                                  FilledButton.icon(
                                    key: const ValueKey('lms-connect'),
                                    onPressed: busy || locked ? null : _login,
                                    icon: const Icon(Icons.school_outlined),
                                    label: Text(context.tr('학교 계정으로 로그인')),
                                  )
                                else ...[
                                  FilledButton.icon(
                                    onPressed: busy || locked
                                        ? null
                                        : () => controller.refresh(force: true),
                                    icon: const Icon(Icons.sync),
                                    label: Text(context.tr('지금 동기화')),
                                  ),
                                  const SizedBox(height: 8),
                                  OutlinedButton(
                                    onPressed: busy
                                        ? null
                                        : controller.disconnect,
                                    child: Text(context.tr('학교 연결 해제')),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        context.tr(
                          '연결을 해제하면 이 기기에 저장된 로그인 정보와 학교 로그인 기록이 삭제되고, 새 항목을 가져오지 않아요. 이미 가져온 일정은 삭제되지 않아요. 학교 계정 번호는 다시 연결할 때까지 설정에 남아요. Drive에 저장된 데이터는 Google 계정의 앱 데이터 관리에서 삭제할 수 있어요.',
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      context.tr(
                        '제목·마감·제출 상태는 학교 기준으로 바뀌어요. 직접 완료한 일정은 학교에서 미완료여도 완료로 남아요. 메모·분류·알림은 따로 유지돼요.',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LmsDueReminderSection extends StatelessWidget {
  const _LmsDueReminderSection({required this.value, required this.onChanged});
  final LmsDueReminder value;
  final ValueChanged<LmsDueReminder> onChanged;

  Widget _stepper(
    BuildContext context, {
    required String label,
    required int current,
    required int min,
    required int max,
    required ValueChanged<int> onSelected,
  }) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        tooltip: context.tr('줄이기'),
        onPressed: current > min ? () => onSelected(current - 1) : null,
        icon: const Icon(Icons.remove_circle_outline),
      ),
      SizedBox(
        width: 32,
        child: Text('$current', textAlign: TextAlign.center),
      ),
      IconButton(
        tooltip: context.tr('늘리기'),
        onPressed: current < max ? () => onSelected(current + 1) : null,
        icon: const Icon(Icons.add_circle_outline),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return DailyGroupedSection(
      label: context.tr('LMS 과제 마감 알림'),
      children: [
        SwitchListTile(
          title: Text(context.tr('과제 마감 알림')),
          subtitle: Text(
            context.tr('Daily에서 완료한 과제는 알리지 않아요.'),
          ),
          value: value.enabled,
          onChanged: (enabled) => onChanged(value.copyWith(enabled: enabled)),
        ),
        if (value.enabled)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              children: [
                _stepper(
                  context,
                  label: context.tr('마감 몇 시간 전부터'),
                  current: value.hoursBefore,
                  min: 1,
                  max: LmsDueReminder.maxHoursBefore,
                  onSelected: (v) => onChanged(value.copyWith(hoursBefore: v)),
                ),
                _stepper(
                  context,
                  label: context.tr('알림 간격'),
                  current: value.intervalHours,
                  min: 1,
                  max: LmsDueReminder.maxHoursBefore,
                  onSelected: (v) =>
                      onChanged(value.copyWith(intervalHours: v)),
                ),
                _stepper(
                  context,
                  label: context.tr('알림 횟수'),
                  current: value.count,
                  min: 1,
                  max: LmsDueReminder.maxCount,
                  onSelected: (v) => onChanged(value.copyWith(count: v)),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value.minutesBefore
                        .map((m) => context.tr('마감 {h}시간 전', args: {'h': m ~/ 60}))
                        .join(', '),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

const _localLoginNotice =
    '아이디·비밀번호는 이 기기의 보안 저장소에만 저장돼요. 다른 기기로 동기화되지 않아요. 자동 로그인은 이 기기에만 적용돼요. LMS에서 가져온 일정과 학교 계정 번호, 연결 여부는 Google 계정으로 동기화돼요. 자동 로그인하면 다른 기기나 브라우저에서는 LMS가 로그아웃될 수 있어요.';

class _LocalLmsLoginDialog extends StatefulWidget {
  const _LocalLmsLoginDialog();
  @override
  State<_LocalLmsLoginDialog> createState() => _LocalLmsLoginDialogState();
}

class _LocalLmsLoginDialogState extends State<_LocalLmsLoginDialog>
    with WidgetsBindingObserver {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  static const _passwordInputChannel = MethodChannel('daily/password_input');

  @override
  void initState() {
    super.initState();
    _passwordFocus.addListener(_passwordFocusChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  /// Only what is being typed can be shown, and it hides again when the app
  /// leaves the foreground.
  var _showPassword = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _showPassword) {
      setState(() => _showPassword = false);
    }
  }

  void _passwordFocusChanged() {
    // EditableText attaches its platform client during this frame. Restrict
    // that active native editor afterwards, before the next keyboard input.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_setEnglishInput(_passwordFocus.hasFocus));
    });
  }

  Future<void> _setEnglishInput(bool enabled) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) return;
    try {
      await _passwordInputChannel.invokeMethod<bool>(
        'setEnglishInput',
        enabled,
      );
    } on MissingPluginException {
      // Other hosts and old runners do not provide the Mac input context.
    } on PlatformException {
      // Preserve exact credential input if native input context is unavailable.
    }
  }

  bool _consent = false;
  late final Listenable _loginFields = Listenable.merge([_username, _password]);
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _passwordFocus.removeListener(_passwordFocusChanged);
    unawaited(_setEnglishInput(false));
    _passwordFocus.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('이 기기 자동 로그인 설정')),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.tr(_localLoginNotice)),
            const SizedBox(height: 16),
            // The fields are a username/password pair for the system password
            // chooser. They are never offered back to it for saving: the login
            // stays in this device's secure storage only (cancel on dispose).
            AutofillGroup(
              onDisposeAction: AutofillContextAction.cancel,
              child: Column(
                children: [
                  TextField(
                    controller: _username,
                    key: const ValueKey('lms-local-username'),
                    autocorrect: false,
                    enableSuggestions: false,
                    autofillHints: const [AutofillHints.username],
                    decoration: InputDecoration(labelText: context.tr('ID')),
                    textInputAction: TextInputAction.next,
                  ),
                  TextField(
                    controller: _password,
                    focusNode: _passwordFocus,
                    key: const ValueKey('lms-local-password'),
                    obscureText: !_showPassword,
                    keyboardType: TextInputType.visiblePassword,
                    textInputAction: TextInputAction.done,
                    smartQuotesType: SmartQuotesType.disabled,
                    smartDashesType: SmartDashesType.disabled,
                    enableIMEPersonalizedLearning: false,
                    enableInlinePrediction: false,
                    autocorrect: false,
                    enableSuggestions: false,
                    autofillHints: const [AutofillHints.password],
                    decoration: InputDecoration(
                      labelText: context.tr('비밀번호'),
                      suffixIcon: IconButton(
                        key: const ValueKey('lms-local-password-visibility'),
                        tooltip: context.tr(
                          _showPassword ? '비밀번호 숨기기' : '비밀번호 표시',
                        ),
                        icon: Icon(
                          _showPassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                        onPressed: () =>
                            setState(() => _showPassword = !_showPassword),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            CheckboxListTile(
              value: _consent,
              contentPadding: EdgeInsets.zero,
              key: const ValueKey('lms-local-consent'),
              title: Text(context.tr('이 기기에 저장하고 자동 로그인하는 데 동의합니다.')),
              onChanged: (value) => setState(() => _consent = value == true),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('취소')),
      ),
      ListenableBuilder(
        listenable: _loginFields,
        builder: (context, _) => FilledButton(
          key: const ValueKey('lms-local-save'),
          onPressed:
              !_consent ||
                  _username.text.trim().isEmpty ||
                  _password.text.isEmpty
              ? null
              : () => Navigator.pop(context, (
                  _username.text.trim(),
                  _password.text,
                )),
          child: Text(context.tr('저장하고 연결')),
        ),
      ),
    ],
  );
}

/// Learning the school gave no period: shown here, never as calendar events.
class _UndatedLearningList extends StatelessWidget {
  const _UndatedLearningList({required this.items});
  final List<LmsUndatedLearning> items;

  String _time(BuildContext context, int seconds) => context.tr(
    '{minutes}분 {seconds}초',
    args: {'minutes': seconds ~/ 60, 'seconds': seconds % 60},
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('lms-undated-learning'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr('기한 없는 학습 {count}개', args: {'count': items.length}),
            style: theme.textTheme.titleSmall,
          ),
          Text(
            context.tr('학교가 학습 기간을 정하지 않아 달력 대신 여기에 보여 줘요.'),
            style: theme.textTheme.bodySmall,
          ),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(lmsEventTitle(item.courseTitle, item.title)),
                  Text(
                    [
                      context.tr(item.completed ? '완료' : '미완료'),
                      if (item.learnedSeconds != null)
                        context.tr(
                          '학습 시간: {learned} / 출석에 필요한 시간: {required}',
                          args: {
                            'learned': _time(context, item.learnedSeconds!),
                            'required': _time(
                              context,
                              item.requiredLearningSeconds,
                            ),
                          },
                        ),
                    ].join(' · '),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
