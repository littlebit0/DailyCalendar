import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../di/app_providers.dart';
import '../localization/app_localizations.dart';
import '../theme/daily_ui.dart';
import '../widgets/dialog_actions.dart';
import 'app_update_service.dart';

final _releasePage = Uri.parse(
  'https://github.com/littlebit0/DailyCalendar/releases/latest',
);

/// Opens where this platform's update comes from: the App Store page from the
/// last lookup, Play (app first, then web), or the GitHub release, which also
/// has the Linux packages.
Future<void> _openUpdatePage() async {
  final pages = <Uri>[];
  switch (updateSourceFor(defaultTargetPlatform)) {
    case UpdateSource.appStore:
      final preferences = await SharedPreferences.getInstance();
      final page = preferences.getString(AppUpdateService.storeUrlKey);
      if (page != null) {
        pages.addAll(appStoreAppPages(Uri.parse(page), defaultTargetPlatform));
      }
    case UpdateSource.play:
      pages.addAll([
        Uri.parse('market://details?id=com.littlebit0.dailycalendar'),
        Uri.parse(
          'https://play.google.com/store/apps/details?id=com.littlebit0.dailycalendar',
        ),
      ]);
    case UpdateSource.apt:
    case UpdateSource.github:
      pages.add(_releasePage);
  }
  for (final page in pages) {
    try {
      if (await launchUrl(page, mode: LaunchMode.externalApplication)) return;
    } on Object {
      // Try the next page; the explanation stays on screen either way.
    }
  }
}

/// Answered by windows/runner/flutter_window.cpp with the tray menu's exit.
const _appExitChannel = MethodChannel('daily/app_exit');

/// Ends the app so that the prepared update installs. Always asks first: this
/// notice can lie on top of an editor or a draft that is not saved.
Future<void> _exitAndUpdate(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(dialogContext.tr('종료하고 업데이트할까요?')),
      content: Text(
        dialogContext.tr('저장하지 않은 내용은 사라져요. 설치가 끝나면 앱을 다시 열어 주세요.'),
      ),
      actions: dialogActions(dialogContext, [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(dialogContext.tr('취소')),
        ),
        FilledButton(
          key: const ValueKey('update-exit-confirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(dialogContext.tr('종료하고 업데이트')),
        ),
      ]),
    ),
  );
  if (confirmed != true) return;
  try {
    await _appExitChannel.invokeMethod<void>('exit');
  } on Object {
    await _openUpdatePage();
  }
}

/// Rebuilds when the update finishes downloading while the notice is open.
class _PreparedUpdate extends ConsumerWidget {
  const _PreparedUpdate({required this.builder});

  /// Gets the version that installs on exit, or null when there is none.
  final Widget Function(BuildContext context, String? prepared) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ValueListenableBuilder<String?>(
        valueListenable: ref.watch(preparedUpdateVersionProvider),
        builder: (context, prepared, _) => builder(context, prepared),
      );
}

String _preparedMessage(BuildContext context, String version) => context.tr(
  '새 버전({version})을 받아 뒀어요. 앱을 종료하면 설치돼요. 창만 닫으면 앱이 계속 켜져 있어 설치되지 않아요. 업데이트하기 전에는 일정 보기만 할 수 있어요.',
  args: {'version': version},
);

/// Play reports only a versionCode, so Android names no version number.
String _updateMessage(BuildContext context, String version) =>
    updateSourceFor(defaultTargetPlatform) == UpdateSource.play
    ? context.tr(
        '새 버전이 나왔어요. 업데이트하기 전에는 일정 보기만 할 수 있어요. 학사일정·LMS·시간표 사용과 일정 추가·수정은 업데이트 뒤에 할 수 있어요.',
      )
    : context.tr(
        '새 버전({version})이 나왔어요. 업데이트하기 전에는 일정 보기만 할 수 있어요. 학사일정·LMS·시간표 사용과 일정 추가·수정은 업데이트 뒤에 할 수 있어요.',
        args: {'version': version},
      );

/// Replaces [child] while this build is older than the latest release.
/// Only viewing events stays available; school features and editing do not.
class UpdateRequiredGate extends ConsumerWidget {
  const UpdateRequiredGate({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<String?>(
      valueListenable: ref.watch(requiredUpdateVersionProvider),
      builder: (context, version, _) =>
          version == null ? child : UpdateRequiredView(version: version),
    );
  }
}

/// Full-page variant for routes that are already open when a release is found.
class UpdateRequiredPageGate extends ConsumerWidget {
  const UpdateRequiredPageGate({
    super.key,
    required this.title,
    required this.child,
  });
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<String?>(
      valueListenable: ref.watch(requiredUpdateVersionProvider),
      builder: (context, version, _) => version == null
          ? child
          : Scaffold(
              backgroundColor: DailyUi.pageBackground(context),
              appBar: DailyNavigationBar(title: title),
              body: UpdateRequiredView(version: version),
            ),
    );
  }
}

class UpdateRequiredView extends StatelessWidget {
  const UpdateRequiredView({super.key, required this.version});
  final String version;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.system_update_alt_rounded, size: 36),
            const SizedBox(height: 16),
            Text(
              context.tr('업데이트가 필요해요'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            _PreparedUpdate(
              builder: (context, prepared) => Text(
                prepared == null
                    ? _updateMessage(context, version)
                    : _preparedMessage(context, prepared),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 16),
            _PreparedUpdate(
              builder: (context, prepared) => FilledButton(
                key: const ValueKey('update-required-open'),
                onPressed: prepared == null
                    ? _openUpdatePage
                    : () => _exitAndUpdate(context),
                child: Text(
                  context.tr(prepared == null ? '업데이트 받기' : '종료하고 업데이트'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// True while this build must be updated before school features or editing.
bool updateRequired(WidgetRef ref) =>
    ref.read(requiredUpdateVersionProvider).value != null;

/// True (after telling the user) when editing must wait for the update.
bool blockedByRequiredUpdate(BuildContext context, WidgetRef ref) {
  if (!updateRequired(ref)) return false;
  showUpdateRequiredNotice(context, ref);
  return true;
}

/// [blockedByRequiredUpdate] for dialogs and forms built outside a Consumer.
/// Call it while [context] is mounted.
bool blockedByRequiredUpdateIn(BuildContext context) {
  final version = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(requiredUpdateVersionProvider).value;
  if (version == null) return false;
  _showNotice(context, version);
  return true;
}

/// Explains the restriction; usable after an await only behind `context.mounted`.
void showUpdateRequiredNotice(BuildContext context, WidgetRef ref) {
  final version = ref.read(requiredUpdateVersionProvider).value;
  if (version != null) _showNotice(context, version);
}

void _showNotice(BuildContext context, String version) {
  showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(dialogContext.tr('업데이트가 필요해요')),
      content: _PreparedUpdate(
        builder: (context, prepared) => Text(
          prepared == null
              ? _updateMessage(context, version)
              : _preparedMessage(context, prepared),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(dialogContext.tr('닫기')),
        ),
        _PreparedUpdate(
          builder: (context, prepared) => FilledButton(
            key: const ValueKey('update-notice-open'),
            onPressed: prepared == null
                ? () {
                    _openUpdatePage();
                    Navigator.of(dialogContext).pop();
                  }
                : () => _exitAndUpdate(context),
            child: Text(context.tr(prepared == null ? '업데이트 받기' : '종료하고 업데이트')),
          ),
        ),
      ],
    ),
  );
}
