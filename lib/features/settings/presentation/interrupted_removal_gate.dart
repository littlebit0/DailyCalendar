import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/auth/account_removal.dart';
import '../../../core/localization/app_localizations.dart';
import '../application/account_removal_service.dart';

/// Covers the app while a withdrawal or unlinking that already began deleting
/// the Drive backup is unfinished, and asks whether to finish it. After a
/// finished withdrawal it shows how to remove what Google or Apple still keeps.
class InterruptedRemovalGate extends ConsumerStatefulWidget {
  const InterruptedRemovalGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<InterruptedRemovalGate> createState() =>
      _InterruptedRemovalGateState();
}

class _InterruptedRemovalGateState
    extends ConsumerState<InterruptedRemovalGate> {
  var _busy = false;
  var _failed = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    var failed = false;
    try {
      await action();
    } on Object {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(accountRemovalServiceProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([service.interrupted, service.accessLeft]),
      child: widget.child,
      builder: (context, child) {
        final removal = service.interrupted.value;
        final left = service.accessLeft.value;
        final prompt = removal != null
            ? _prompt(context, service, removal)
            : left != null
            ? _accessLeft(context, service, left)
            : null;
        return Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(excluding: prompt != null, child: child!),
            if (prompt != null) BlockSemantics(child: prompt),
          ],
        );
      },
    );
  }

  Widget _accessLeft(
    BuildContext context,
    AccountRemovalService service,
    ({bool google, bool apple}) left,
  ) => _page(context, [
    Text(
      context.tr('Daily 계정 탈퇴가 끝났어요.'),
      style: Theme.of(context).textTheme.headlineSmall,
    ),
    if (left.google) ...[
      const SizedBox(height: 12),
      Text(
        context.tr(
          'Google 계정에 Daily의 권한이 남아 있을 수 있어요. Google 계정의 연결된 앱 목록에서 Daily를 삭제해 주세요.',
        ),
      ),
      TextButton(
        onPressed: () => launchUrl(
          Uri.https('myaccount.google.com', '/connections'),
          mode: LaunchMode.externalApplication,
        ).then((_) {}, onError: (_) {}),
        child: Text(context.tr('Google 계정 열기')),
      ),
    ],
    if (left.apple) ...[
      const SizedBox(height: 12),
      Text(
        context.tr(
          'Apple 계정의 Daily 연결은 앱에서 해제할 수 없어요. 기기의 설정에서 Apple 계정의 ‘Apple로 로그인’을 열어 Daily를 삭제해 주세요.',
        ),
      ),
    ],
    const SizedBox(height: 24),
    FilledButton(
      onPressed: () => service.accessLeft.value = null,
      child: Text(context.tr('확인')),
    ),
  ]);

  Widget _prompt(
    BuildContext context,
    AccountRemovalService service,
    AccountRemoval removal,
  ) {
    final theme = Theme.of(context);
    final delete = removal.kind == AccountRemovalKind.delete;
    return _page(context, [
      Text(
        context.tr(delete ? '탈퇴가 끝나지 않았어요' : '연동 해지가 끝나지 않았어요'),
        style: theme.textTheme.headlineSmall,
      ),
      const SizedBox(height: 12),
      Text(
        context.tr(
          delete
              ? 'Drive 백업을 지우다가 멈췄어요. 이어서 탈퇴하면 남은 백업과 이 기기의 일정, 설정이 모두 지워져요.'
              : 'Drive 백업을 지우다가 멈췄어요. 이어서 해지하면 남은 백업과 Google 연동이 지워지고, 이 기기의 일정은 남아요.',
        ),
      ),
      const SizedBox(height: 8),
      Text(context.tr('계속 사용하면 이 기기에 남은 자료를 Drive에 모두 다시 올려요.')),
      if (_failed) ...[
        const SizedBox(height: 12),
        Text(
          context.tr('마치지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.'),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      ],
      const SizedBox(height: 24),
      FilledButton(
        onPressed: _busy ? null : () => _run(service.keepUsing),
        child: Text(context.tr('계속 사용')),
      ),
      const SizedBox(height: 8),
      TextButton(
        style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
        onPressed: _busy ? null : () => _run(service.resume),
        child: Text(context.tr(delete ? '이어서 탈퇴' : '이어서 해지')),
      ),
    ]);
  }

  Widget _page(BuildContext context, List<Widget> children) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ),
    ),
  );
}
