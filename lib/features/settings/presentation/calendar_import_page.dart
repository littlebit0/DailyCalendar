import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../core/analytics/product_analytics.dart';
import '../../../core/calendar_import/calendar_import_models.dart';
import '../../../core/calendar_import/calendar_import_service.dart';
import '../../../core/calendar_import/google_calendar_source.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/support/unexpected_failure.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/update/update_required_view.dart';

class CalendarImportPage extends ConsumerStatefulWidget {
  const CalendarImportPage({super.key});

  @override
  ConsumerState<CalendarImportPage> createState() => _CalendarImportPageState();
}

class _CalendarImportPageState extends ConsumerState<CalendarImportPage> {
  final _calendars = <ImportableCalendar>[];
  final _selected = <String>{};
  var _nativeBusy = false;
  var _googleBusy = false;
  var _importBusy = false;
  String? _message;
  late final CalendarImportService _importService;

  @override
  void initState() {
    super.initState();
    _importService = ref.read(calendarImportServiceProvider);
  }

  @override
  void dispose() {
    // An import that is still running ends the session itself.
    if (!_importBusy) _importService.endGoogleImportSession();
    super.dispose();
  }

  CalendarImportProvider? get _nativeProvider =>
      switch (defaultTargetPlatform) {
        TargetPlatform.iOS => CalendarImportProvider.apple,
        TargetPlatform.android => CalendarImportProvider.samsung,
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final nativeProvider = _nativeProvider;
    final selectedCalendars = _calendars
        .where((calendar) => _selected.contains(calendar.selectionKey))
        .toList(growable: false);
    return Scaffold(
      backgroundColor: DailyUi.pageBackground(context),
      appBar: DailyNavigationBar(title: context.tr('캘린더 데이터 옮기기')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              DailyUi.isDesktop ? 24 : 16,
              8,
              DailyUi.isDesktop ? 24 : 16,
              110,
            ),
            children: [
              DailyInfoCallout(
                icon: Icons.move_to_inbox_outlined,
                title: context.tr('캘린더 데이터 옮기기'),
                text: context.tr('가져올 캘린더를 선택하면 일정과 기존 분류 색상을 Daily에 복사해요.'),
              ),
              if (nativeProvider != null) ...[
                const SizedBox(height: 8),
                _ImportSourceSection(
                  title: _providerLabel(context, nativeProvider),
                  icon: nativeProvider == CalendarImportProvider.apple
                      ? Icons.apple
                      : Icons.calendar_month_outlined,
                  busy: _nativeBusy,
                  onLoad: _loadNativeCalendars,
                  calendars: _calendars
                      .where((calendar) => calendar.provider == nativeProvider)
                      .toList(growable: false),
                  selected: _selected,
                  onChanged: _setSelected,
                ),
              ],
              const SizedBox(height: 8),
              _ImportSourceSection(
                title: _providerLabel(context, CalendarImportProvider.google),
                icon: Icons.account_circle_outlined,
                busy: _googleBusy,
                onLoad: _loadGoogleCalendars,
                calendars: _calendars
                    .where(
                      (calendar) =>
                          calendar.provider == CalendarImportProvider.google,
                    )
                    .toList(growable: false),
                selected: _selected,
                onChanged: _setSelected,
              ),
              if (_message != null) ...[
                const SizedBox(height: 14),
                DailyInfoCallout(
                  icon: Icons.info_outline_rounded,
                  text: _message!,
                ),
              ],
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: DailyUi.pageBackground(context),
            border: Border(top: BorderSide(color: DailyUi.separator(context))),
          ),
          child: Center(
            // Without it the button area takes the whole screen (#1430).
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  DailyUi.isDesktop ? 24 : 16,
                  10,
                  DailyUi.isDesktop ? 24 : 16,
                  12,
                ),
                child: DailyPrimaryButton(
                  onPressed: selectedCalendars.isEmpty || _importBusy
                      ? null
                      : () => _import(selectedCalendars),
                  icon: Icons.move_to_inbox_outlined,
                  busy: _importBusy,
                  label: _importBusy
                      ? context.tr('일정을 옮기는 중')
                      : context.tr(
                          '{count}개 캘린더 가져오기',
                          args: {'count': selectedCalendars.length},
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _loadNativeCalendars() async {
    setState(() {
      _nativeBusy = true;
      _message = null;
    });
    try {
      final values = await _importService.listNativeCalendars();
      _replaceProvider(_nativeProvider, values);
    } on Object catch (error, stack) {
      _showError(error, stack);
    } finally {
      if (mounted) {
        setState(() => _nativeBusy = false);
      }
    }
  }

  Future<void> _loadGoogleCalendars() async {
    setState(() {
      _googleBusy = true;
      _message = null;
    });
    try {
      final values = await _importService.listGoogleCalendars();
      _replaceProvider(CalendarImportProvider.google, values);
    } on Object catch (error, stack) {
      _showError(error, stack);
    } finally {
      if (mounted) {
        setState(() => _googleBusy = false);
      } else {
        _importService.endGoogleImportSession();
      }
    }
  }

  void _replaceProvider(
    CalendarImportProvider? provider,
    List<ImportableCalendar> values,
  ) {
    if (!mounted || provider == null) {
      return;
    }
    setState(() {
      _calendars.removeWhere((calendar) => calendar.provider == provider);
      _calendars.addAll(values);
      _selected.removeWhere(
        (key) =>
            key.startsWith('${provider.name}:') &&
            !values.any((calendar) => calendar.selectionKey == key),
      );
      _message = values.isEmpty
          ? context.tr(
              '가져올 수 있는 {provider}가 없어요.',
              args: {'provider': _providerLabel(context, provider)},
            )
          : null;
    });
  }

  void _setSelected(ImportableCalendar calendar, bool selected) {
    setState(() {
      if (selected) {
        _selected.add(calendar.selectionKey);
      } else {
        _selected.remove(calendar.selectionKey);
      }
    });
  }

  Future<void> _import(List<ImportableCalendar> calendars) async {
    if (blockedByRequiredUpdate(context, ref)) return;
    setState(() {
      _importBusy = true;
      _message = null;
    });
    // Taken before the await: the page can be left while an import runs.
    final analytics = ref.read(productAnalyticsProvider);
    final settingsNotifier = ref.read(appSettingsProvider.notifier);
    final settingsRepository = ref.read(settingsRepositoryProvider);
    final driveSync = ref.read(googleDriveSyncServiceProvider);
    var importFinished = false;
    try {
      final result = await _importService.importCalendars(calendars);
      importFinished = true;
      _recordImportUsage(analytics, AnalyticsOutcome.succeeded);
      // The imported events are saved whether or not the page is still open.
      settingsNotifier.state = settingsRepository.load();
      unawaited(driveSync.backupNow().catchError((_) {}));
      if (!mounted) {
        return;
      }
      setState(() {
        final summary = context.tr(
          '가져오기를 마쳤어요. {imported}개를 추가했고, {skipped}개는 이미 있어 건너뛰었어요. {failed}개는 가져오지 못했어요.',
          args: {
            'imported': result.imported,
            'skipped': result.skipped,
            'failed': result.failed,
          },
        );
        _message = [
          summary,
          if (result.failedCalendars.isNotEmpty)
            context.tr(
              '읽지 못한 캘린더: {names}. 다시 가져오면 빠진 일정만 추가해요.',
              args: {'names': result.failedCalendars.join(', ')},
            ),
          if (result.unsupportedRecurrence > 0)
            context.tr(
              '{count}개 일정은 지원하지 않는 반복 조건이 있어요. 한 번만 가져오고 원래 규칙은 그대로 저장했어요.',
              args: {'count': result.unsupportedRecurrence},
            ),
        ].join('\n');
      });
    } on CalendarImportCancelled {
      _recordImportUsage(analytics, AnalyticsOutcome.canceled);
      if (mounted) showUpdateRequiredNotice(context, ref);
    } on Object catch (error, stack) {
      // An error after the import itself finished is not an import failure.
      if (!importFinished) _recordImportUsage(analytics, AnalyticsOutcome.failed);
      _showError(error, stack);
    } finally {
      if (mounted) {
        setState(() => _importBusy = false);
      } else {
        _importService.endGoogleImportSession();
      }
    }
  }

  /// One record per import action. Not measured: reading the calendar list or
  /// opening this page, so a missing record is not a zero-use signal.
  void _recordImportUsage(ProductAnalytics analytics, AnalyticsOutcome outcome) {
    unawaited(
      analytics
          .record(
            AnalyticsRecord.featureUsed(
              AnalyticsFeature.calendarImport,
              outcome: outcome,
            ),
          )
          .catchError((_) {}),
    );
  }

  void _showError(Object error, StackTrace stack) {
    if (!mounted) {
      return;
    }
    final known = switch (error) {
      CalendarImportException(:final message) => message,
      PlatformException(:final code) => switch (code) {
        'bad_arguments' => '가져올 캘린더를 선택해 주세요.',
        'calendar_permission_denied' => '설정에서 Daily의 캘린더 전체 접근을 허용해 주세요.',
        'calendar_permission_busy' => '캘린더 권한 요청이 진행 중이에요.',
        'calendar_permission_failed' => '캘린더 권한이나 연결 상태를 확인해 주세요.',
        'calendar_import_busy' => '캘린더 가져오기를 시작하지 못했어요.',
        'calendar_import_cancelled' => '캘린더 가져오기가 취소됐어요.',
        _ => null,
      },
      _ => null,
    };
    final message = known != null
        ? context.tr(known)
        : unexpectedFailureNotice(
            context,
            ref,
            error,
            stack,
            feature: 'calendar_import',
          );
    setState(() => _message = message);
  }
}

String _providerLabel(BuildContext context, CalendarImportProvider provider) =>
    switch (provider) {
      CalendarImportProvider.apple => context.tr('Apple 캘린더'),
      CalendarImportProvider.samsung => context.tr('Samsung 캘린더'),
      CalendarImportProvider.google => context.tr('Google 캘린더'),
    };

class _ImportSourceSection extends StatelessWidget {
  const _ImportSourceSection({
    required this.title,
    required this.icon,
    required this.busy,
    required this.onLoad,
    required this.calendars,
    required this.selected,
    required this.onChanged,
  });

  final String title;
  final IconData icon;
  final bool busy;
  final VoidCallback onLoad;
  final List<ImportableCalendar> calendars;
  final Set<String> selected;
  final void Function(ImportableCalendar calendar, bool selected) onChanged;

  @override
  Widget build(BuildContext context) {
    return DailyGroupedSection(
      label: title,
      children: [
        DailySettingsRow(
          title: context.tr('{title} 불러오기', args: {'title': title}),
          leading: DailySettingsIcon(icon: icon),
          trailing: busy
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  Icons.refresh_rounded,
                  color: DailyUi.primaryForeground(context),
                ),
          onTap: busy ? null : onLoad,
        ),
        for (final calendar in calendars)
          CheckboxListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            value: selected.contains(calendar.selectionKey),
            title: Text(calendar.title),
            subtitle: calendar.accountName?.trim().isNotEmpty ?? false
                ? Text(calendar.accountName!)
                : null,
            secondary: calendar.colorValue == null
                ? null
                : Container(
                    width: 10,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Color(calendar.colorValue!),
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
            onChanged: busy
                ? null
                : (value) => onChanged(calendar, value ?? false),
          ),
      ],
    );
  }
}
