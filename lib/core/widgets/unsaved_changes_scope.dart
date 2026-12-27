import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/app_localizations.dart';
import 'close_own_route.dart';
import 'dialog_actions.dart';

/// Asks before the back button, Esc or an outside tap closes an editor whose
/// input would be lost, and keeps it open while it saves.
class UnsavedChangesScope extends StatelessWidget {
  const UnsavedChangesScope({
    super.key,
    required this.saving,
    required this.hasChanges,
    required this.child,
  });

  final bool saving;
  final bool Function() hasChanges;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop || saving) return;
      unawaited(closeEditor(context, hasChanges: hasChanges()));
    },
    child: child,
  );
}

/// Closes the editor that [context] belongs to, after asking when it
/// [hasChanges].
Future<void> closeEditor(
  BuildContext context, {
  required bool hasChanges,
}) async {
  if (hasChanges) {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('입력한 내용을 버릴까요?')),
        content: Text(context.tr('저장하지 않고 닫으면 입력한 내용이 사라져요.')),
        actions: dialogActions(context, [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('계속 편집')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('버리기')),
          ),
        ]),
      ),
    );
    if (discard != true) return;
  }
  if (context.mounted) closeOwnRoute(context);
}
