import 'package:flutter/material.dart';
import '../../../core/update/update_required_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/academic/academic_calendar_service.dart';
import '../../../core/academic/academic_source.dart';
import '../../../core/academic/academic_store.dart';
import '../../../core/academic/academic_strings.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/settings/settings_repository.dart';
import '../../../core/theme/daily_ui.dart';
import '../../../core/widgets/dialog_actions.dart';
import '../../events/domain/event_category.dart';
import 'category_color_picker.dart';
import 'academic_profile_page.dart';
import '../../../core/localization/app_localizations.dart';

typedef _PreviewAccount = ({
  SettingsRepository repository,
  String? accountId,
  String? googleEmail,
  int generation,
});

class AcademicCalendarPage extends ConsumerStatefulWidget {
  const AcademicCalendarPage({super.key});
  @override
  ConsumerState<AcademicCalendarPage> createState() =>
      _AcademicCalendarPageState();
}

class _AcademicCalendarPageState extends ConsumerState<AcademicCalendarPage> {
  int _year = DateTime.now().year;
  AcademicPreview? _preview;
  _PreviewAccount? _previewAccount;
  int _previewRequest = 0;
  final _selected = <String>{};
  final _draftColors = <String, int>{};
  bool _pickingColor = false;
  bool _localError = false;

  _PreviewAccount get _currentAccount {
    final repository = ref.read(settingsRepositoryProvider);
    final account = repository.dailyAccount();
    return (
      repository: repository,
      accountId: repository.hasStoredDailyAccount ? account?.id : null,
      googleEmail: account?.googleAccount?.email.trim().toLowerCase(),
      generation: repository.academicStore.generation,
    );
  }

  bool _isCurrentPreview(String sourceId, _PreviewAccount? account) =>
      account != null &&
      account == _currentAccount &&
      ref.read(academicSourceIdProvider) == sourceId;

  void _clearPreview() {
    _previewRequest++;
    _preview = null;
    _previewAccount = null;
    _selected.clear();
  }

  String text(AcademicText key, [Map<String, Object> args = const {}]) =>
      academicText(context, key, args);
  String date(DateTime value) =>
      DateFormat.yMd(Localizations.localeOf(context).toString()).format(value);

  Future<void> _pickColor(AcademicSource source, int current) async {
    if (_pickingColor) return;
    _pickingColor = true;
    final repository = ref.read(settingsRepositoryProvider);
    final generation = repository.academicStore.generation;
    try {
      final color = await showCategoryColorPicker(context, current);
      if (!mounted ||
          color == null ||
          generation != repository.academicStore.generation) {
        return;
      }
      final categoryExists = repository.load().categories.any(
        (c) => c.id == AcademicCalendarService.categoryId(source.id),
      );
      if (categoryExists) {
        await _perform(
          () => ref
              .read(academicCalendarServiceProvider)
              .setCategoryColor(source.id, color),
        );
      } else {
        setState(() => _draftColors[source.id] = color);
      }
    } finally {
      _pickingColor = false;
    }
  }

  /// Returns whether [action] ran and completed without an error.
  Future<bool> _perform(Future<void> Function() action) async {
    // A dialog can outlive the gate that replaced this page underneath it.
    if (blockedByRequiredUpdate(context, ref)) return false;
    setState(() => _localError = false);
    try {
      await action();
      return true;
    } on Object {
      if (mounted) setState(() => _localError = true);
      return false;
    } finally {
      if (mounted) {
        ref.read(appSettingsProvider.notifier).state = ref
            .read(settingsRepositoryProvider)
            .load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    ref.listen(academicSourceIdProvider, (previous, next) {
      if (previous != next) setState(_clearPreview);
    });
    final profile = settings.academicProfile;
    final sourceId = ref.watch(academicSourceIdProvider);
    final service = ref.watch(academicCalendarServiceProvider);
    return UpdateRequiredPageGate(
      title: text(AcademicText.title),
      child: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final source = service.sources
              .where((s) => s.id == sourceId)
              .firstOrNull;
          if (source == null) {
            if (!service.subscriptions.keys.any(service.canManage)) {
              return Scaffold(
                appBar: DailyNavigationBar(title: text(AcademicText.title)),
                body: sourceId == null
                    ? const UpdateRequiredGate(
                        child: AcademicFeatureGate(
                          calendar: true,
                          child: SizedBox.shrink(),
                        ),
                      )
                    : Center(child: Text(text(AcademicText.unavailable))),
              );
            }
            return Scaffold(
              backgroundColor: DailyUi.pageBackground(context),
              appBar: DailyNavigationBar(title: text(AcademicText.title)),
              body: DailyAdaptiveBody(
                child: ListView(
                  children: [
                    if (service.busy) const LinearProgressIndicator(),
                    Padding(
                      key: const ValueKey('academic-source-missing'),
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        text(
                          sourceId == null
                              ? AcademicText.notSupported
                              : AcademicText.unavailable,
                        ),
                      ),
                    ),
                    // Disconnect or removal failures must stay visible here too.
                    if (service.unavailable || _localError)
                      Padding(
                        key: const ValueKey('academic-operation-failed'),
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          text(AcademicText.unavailable),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ..._subscriptionSection(service, settings),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            );
          }
          final preview = _preview;
          final currentPreview =
              preview != null &&
                  _isCurrentPreview(preview.source.id, _previewAccount)
              ? preview
              : null;
          final color =
              settings.categories
                  .where(
                    (c) =>
                        c.id == AcademicCalendarService.categoryId(source.id),
                  )
                  .firstOrNull
                  ?.colorValue ??
              _draftColors[source.id] ??
              EventCategory.basic.colorValue;
          final result = service.result;
          return Scaffold(
            backgroundColor: DailyUi.pageBackground(context),
            appBar: DailyNavigationBar(title: text(AcademicText.title)),
            body: DailyAdaptiveBody(
              child: ListView(
                children: [
                  if (service.busy) const LinearProgressIndicator(),
                  ListTile(
                    key: const ValueKey('academic-school'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(profile!.displayName),
                    subtitle: Text(context.tr('저장된 학사 정보')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: service.busy
                        ? null
                        : () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute<bool>(
                                builder: (_) => const AcademicProfilePage(),
                              ),
                            );
                            if (mounted) setState(_clearPreview);
                          },
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    key: const ValueKey('academic-year'),
                    initialValue: _year,
                    decoration: InputDecoration(
                      labelText: text(AcademicText.year),
                    ),
                    items: [
                      for (
                        var year = DateTime.now().year - 1;
                        year <= DateTime.now().year + 1;
                        year++
                      )
                        DropdownMenuItem(value: year, child: Text('$year')),
                    ],
                    onChanged: service.busy
                        ? null
                        : (value) => setState(() {
                            _year = value!;
                            _clearPreview();
                          }),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    text(AcademicText.yearRange, {'year': _year}),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  ListTile(
                    key: ValueKey('academic-color-${source.id}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(text(AcademicText.categoryColor)),
                    trailing: IconButton(
                      tooltip: text(AcademicText.categoryColor),
                      onPressed: service.busy
                          ? null
                          : () => _pickColor(source, color),
                      icon: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Color(color),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Theme.of(context).colorScheme.outline,
                          ),
                        ),
                      ),
                    ),
                    onTap: service.busy
                        ? null
                        : () => _pickColor(source, color),
                  ),
                  const SizedBox(height: 8),
                  DailyPrimaryButton(
                    key: const ValueKey('academic-preview'),
                    label: text(AcademicText.preview),
                    icon: Icons.school_outlined,
                    onPressed: service.busy
                        ? null
                        : () => _perform(() async {
                            final account = _currentAccount;
                            final request = ++_previewRequest;
                            final preview = await service.preview(
                              source,
                              _year,
                            );
                            if (!mounted ||
                                request != _previewRequest ||
                                !_isCurrentPreview(source.id, account)) {
                              return;
                            }
                            setState(() {
                              _preview = preview;
                              _previewAccount = account;
                              _selected
                                ..clear()
                                ..addAll(
                                  preview.events
                                      .map((e) => e.sourceId)
                                      .toSet()
                                      .difference(
                                        service.excludedSourceIds(
                                          source.id,
                                          preview.events,
                                        ),
                                      ),
                                );
                            });
                          }),
                  ),
                  TextButton.icon(
                    onPressed: () => _perform(() async {
                      if (!await launchUrl(
                        source.website,
                        mode: LaunchMode.externalApplication,
                      )) {
                        throw StateError('Cannot open source');
                      }
                    }),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(text(AcademicText.source)),
                  ),
                  if (service.unavailable || _localError)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        text(AcademicText.unavailable),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (result != null) ...[
                    Text(
                      text(AcademicText.result, {
                        'added': result.added,
                        'updated': result.updated,
                      }),
                    ),
                    if (result.preserved > 0)
                      Text(
                        text(AcademicText.preserved, {
                          'count': result.preserved,
                        }),
                      ),
                    if (result.failed > 0)
                      Text(text(AcademicText.failed, {'count': result.failed})),
                    if (result.supplementMissing && currentPreview == null)
                      Text(text(AcademicText.supplementMissing)),
                  ],
                  if (currentPreview case final preview?) ...[
                    const Divider(height: 32),
                    if (preview.supplementMissing)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(text(AcademicText.supplementMissing)),
                      ),
                    Text(
                      text(AcademicText.selection, {'count': _selected.length}),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      text(AcademicText.selectionNote),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(text(AcademicText.selectAll)),
                      value: _selected.length == preview.events.length,
                      onChanged: service.busy
                          ? null
                          : (value) => setState(() {
                              _selected.clear();
                              if (value == true) {
                                _selected.addAll(
                                  preview.events.map((e) => e.sourceId),
                                );
                              }
                            }),
                    ),
                    for (final event in preview.events)
                      CheckboxListTile(
                        key: ValueKey('academic-event-${event.sourceId}'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(event.title),
                        secondary: Icon(
                          Icons.circle,
                          size: 12,
                          color: Color(color),
                        ),
                        subtitle: Text(
                          '${date(event.start)} – ${date(DateTime(event.end.year, event.end.month, event.end.day - 1))}',
                        ),
                        value: _selected.contains(event.sourceId),
                        onChanged: service.busy
                            ? null
                            : (value) => setState(() {
                                if (value == true) {
                                  _selected.add(event.sourceId);
                                } else {
                                  _selected.remove(event.sourceId);
                                }
                              }),
                      ),
                  ],
                  if (service.subscriptions.keys.any(service.canManage))
                    ..._subscriptionSection(service, settings),
                  const SizedBox(height: 32),
                ],
              ),
            ),
            bottomNavigationBar: currentPreview == null
                ? null
                : SafeArea(
                    top: false,
                    child: Align(
                      heightFactor: 1,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                          child: DailyPrimaryButton(
                            key: const ValueKey('academic-import'),
                            label: text(AcademicText.importSelected),
                            icon: Icons.download_outlined,
                            busy: service.busy,
                            onPressed: service.busy || _selected.isEmpty
                                ? null
                                : () => _perform(() async {
                                    if (!identical(_preview, currentPreview) ||
                                        !_isCurrentPreview(
                                          currentPreview.source.id,
                                          _previewAccount,
                                        )) {
                                      setState(_clearPreview);
                                      return;
                                    }
                                    await service.importSelection(
                                      currentPreview,
                                      Set.of(_selected),
                                      colorValue:
                                          _draftColors[currentPreview
                                              .source
                                              .id],
                                    );
                                    if (mounted) setState(_clearPreview);
                                  }),
                          ),
                        ),
                      ),
                    ),
                  ),
          );
        },
      ),
    );
  }

  /// Saved subscriptions stay manageable even when no adapter is registered.
  List<Widget> _subscriptionSection(
    AcademicCalendarService service,
    AppSettings settings,
  ) => [
    const Divider(height: 32),
    Text(
      text(AcademicText.connected),
      style: Theme.of(context).textTheme.titleMedium,
    ),
    // Another account's subscriptions stay stored but are not shown here.
    for (final entry in service.subscriptions.entries)
      if (service.canManage(entry.key)) ...[
        _subscriptionHeader(
          _subscriptionName(service, settings, entry.key),
          entry.value,
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(text(AcademicText.show)),
          value: !settings.hiddenCategoryIds.contains(
            AcademicCalendarService.categoryId(entry.key),
          ),
          onChanged: service.busy
              ? null
              // Applied to the latest hidden list, not a snapshot read here.
              : (show) => _perform(
                  () => ref
                      .read(settingsRepositoryProvider)
                      .setCategoryHidden(
                        AcademicCalendarService.categoryId(entry.key),
                        !show,
                      ),
                ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            // Retained subscriptions whose adapter is not
            // registered yet keep only disconnect and removal.
            if (service.sources.any((s) => s.id == entry.key))
              TextButton.icon(
                onPressed: service.busy
                    ? null
                    : () => _perform(() => service.refresh(entry.key)),
                icon: const Icon(Icons.refresh),
                label: Text(text(AcademicText.refresh)),
              ),
            TextButton.icon(
              onPressed: service.busy
                  ? null
                  : () => _perform(
                      () => service.setEnabled(entry.key, !entry.value.enabled),
                    ),
              icon: Icon(entry.value.enabled ? Icons.link_off : Icons.link),
              label: Text(
                text(
                  entry.value.enabled
                      ? AcademicText.disconnect
                      : AcademicText.reconnect,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: service.busy
                  ? null
                  : () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(text(AcademicText.remove)),
                          content: Text(text(AcademicText.removeConfirm)),
                          actions: dialogActions(context, [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: Text(text(AcademicText.cancel)),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: Text(text(AcademicText.remove)),
                            ),
                          ]),
                        ),
                      );
                      if (confirmed != true || !mounted) return;
                      final removed = await _perform(
                        () => service.removeImported(entry.key),
                      );
                      if (removed && mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            key: const ValueKey('academic-removed'),
                            content: Text(text(AcademicText.removed)),
                          ),
                        );
                      }
                    },
              icon: const Icon(Icons.delete_outline),
              label: Text(text(AcademicText.remove)),
            ),
          ],
        ),
      ],
  ];

  /// Adapter name, else the category label saved when events were imported.
  String _subscriptionName(
    AcademicCalendarService service,
    AppSettings settings,
    String universityId,
  ) =>
      service.sources.where((s) => s.id == universityId).firstOrNull?.name ??
      settings.categories
          .where(
            (c) => c.id == AcademicCalendarService.categoryId(universityId),
          )
          .firstOrNull
          ?.label ??
      universityId;

  Widget _subscriptionHeader(String name, AcademicSubscription subscription) =>
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$name · ${subscription.year}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              subscription.lastSuccess == null
                  ? text(AcademicText.never)
                  : text(AcademicText.lastUpdated, {
                      'date': date(subscription.lastSuccess!),
                    }),
            ),
            if (subscription.enabled) Text(text(AcademicText.automatic)),
            if (subscription.failed)
              Text(
                text(AcademicText.unavailable),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      );
}
