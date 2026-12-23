import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/account_removal.dart';
import '../../../core/localization/app_localizations.dart';
import '../application/account_removal_service.dart';

/// Covers the app while a withdrawal or unlinking that already began deleting
/// the Drive backup is unfinished, and asks whether to finish it.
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
    return ValueListenableBuilder<AccountRemoval?>(
      valueListenable: service.interrupted,
      child: widget.child,
      builder: (context, removal, child) => Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(excluding: removal != null, child: child!),
          if (removal != null)
            BlockSemantics(child: _prompt(context, service, removal)),
        ],
      ),
    );
  }

  Widget _prompt(
    BuildContext context,
    AccountRemovalService service,
    AccountRemoval removal,
  ) {
    final theme = Theme.of(context);
    final delete = removal.kind == AccountRemovalKind.delete;
    return Material(
      color: theme.colorScheme.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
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
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    onPressed: _busy ? null : () => _run(service.resume),
                    child: Text(context.tr(delete ? '이어서 탈퇴' : '이어서 해지')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
