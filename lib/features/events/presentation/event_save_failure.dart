import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../application/event_command_service.dart';
import '../domain/event_draft.dart';

/// Tells the user in one place that a change to an event was not stored.
///
/// Capture it before the first await: the page that started the change can be
/// gone when the write fails.
class EventChangeNotice {
  EventChangeNotice.of(BuildContext context)
    : _messenger = ScaffoldMessenger.maybeOf(context),
      _l10n = context.l10n;

  final ScaffoldMessengerState? _messenger;
  final AppLocalizations _l10n;

  void show(String message) {
    final messenger = _messenger;
    if (messenger == null || !messenger.mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(_l10n.text(message))));
  }

  void showChanged() => show('일정이 바뀌었어요. 다시 확인해 주세요.');
}

const eventSaveFailureMessage = '일정을 저장하지 못했어요. 입력한 내용은 그대로 있으니 다시 저장해 주세요.';

/// Stores [draft]. While the write fails, [reopen] shows the editor again with
/// what was entered, or tells the user when the page is gone ([canReopen]).
///
/// [save] throws only when nothing was written; a failed reminder or sync
/// after the write is retried by [EventCommandService] and never reopens the
/// editor.
Future<void> saveEditorDraft(
  EventDraft draft, {
  required EventChangeNotice notice,
  required Future<void> Function(EventDraft draft) save,
  required bool Function() canReopen,
  required Future<EventDraft?> Function(EventDraft failed) reopen,
}) async {
  for (EventDraft? current = draft; current != null;) {
    try {
      await save(current);
      return;
    } on EventEditTargetGone {
      notice.showChanged();
      return;
    } on Object {
      if (!canReopen()) {
        notice.show('일정을 저장하지 못했어요. 다시 시도해 주세요.');
        return;
      }
      current = await reopen(current);
    }
  }
}
