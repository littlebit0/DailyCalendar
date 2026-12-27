import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/di/app_providers.dart';
import '../../../core/lms/lms_models.dart';
import '../../../core/localization/app_localizations.dart';

/// The school's kind and status of an LMS event for one-line lists.
List<String> lmsShortStatus(BuildContext context, LmsEventMetadata metadata) {
  final type = context.tr(switch (metadata.activityType) {
    'assignment' => '과제',
    'quiz' => '퀴즈',
    'lecture' => '강의',
    _ => '일정',
  });
  return [
    'LMS $type',
    ?metadata.submissionStatus,
    if (metadata.progressPercent != null)
      context.tr(
        '학습 {percent}%',
        args: {
          'percent': NumberFormat.decimalPattern(
            context.l10n.locale.toLanguageTag(),
          ).format(metadata.progressPercent),
        },
      ),
  ];
}

/// One line of LMS status for an event, e.g. `과제 · 미제출 · 최근 확인: 12/11 14:30`.
///
/// Connection, re-login and partial-learning notices are not repeated per
/// event; the LMS settings page shows them once.
class LmsEventStatus extends ConsumerWidget {
  const LmsEventStatus({
    super.key,
    required this.metadata,
    this.compact = false,
  });
  final LmsEventMetadata metadata;

  /// Quick view: only the kind and the submission status (lecture progress).
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(lmsControllerProvider).sync;
    final type = context.tr(switch (metadata.activityType) {
      'assignment' => '과제',
      'quiz' => '퀴즈',
      'lecture' => '강의',
      _ => '일정',
    });
    final isLecture = metadata.activityType == 'lecture';
    final hasLearningValues =
        isLecture &&
        (metadata.learnedSeconds != null || metadata.progressPercent != null);
    // The time this lecture's own values were confirmed (kept across restarts),
    // so an older value shows its older time. Otherwise the whole sync's time.
    final shown =
        (hasLearningValues ? sync.learningCheckedAt(metadata) : null) ??
        sync.lastSuccess;
    final locale = context.l10n.locale.toLanguageTag();
    final learned = metadata.learnedSeconds;
    final required = metadata.requiredLearningSeconds;
    final hasTime = learned != null && required != null;

    final parts = <String>[type];
    final spoken = <String>['LMS · $type'];
    if (metadata.submissionStatus != null) {
      parts.add(metadata.submissionStatus!);
      spoken.add(
        context.tr(
          '학교 제출 상태: {status}',
          args: {'status': metadata.submissionStatus!},
        ),
      );
    }
    if (metadata.progressPercent != null) {
      final percent = NumberFormat.decimalPattern(
        locale,
      ).format(metadata.progressPercent);
      parts.add('$percent%');
      spoken.add(context.tr('학습 진도: {percent}%', args: {'percent': percent}));
    }
    // Quick view shows learning time only when a lecture has no progress.
    if (hasTime && (!compact || metadata.progressPercent == null)) {
      parts.add('${_minutes(context, learned)}/${_minutes(context, required)}');
      spoken.add(
        context.tr(
          '학습 시간: {learned} / 출석에 필요한 시간: {required}',
          args: {
            'learned': _learningTime(context, learned),
            'required': _learningTime(context, required),
          },
        ),
      );
    }
    if (!compact && shown != null) {
      final local = shown.toLocal();
      parts.add(
        context.tr(
          '최근 확인: {time}',
          args: {'time': DateFormat.Md(locale).add_Hm().format(local)},
        ),
      );
      spoken.add(
        context.tr(
          '최근 확인: {time}',
          args: {'time': DateFormat.yMd(locale).add_Hm().format(local)},
        ),
      );
    }
    final style = compact
        ? Theme.of(context).textTheme.labelMedium
        : Theme.of(context).textTheme.bodyMedium;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 2 : 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // The title shows a shortened course name; the detail view keeps
          // the school's full one (#1276).
          if (!compact && metadata.courseTitle.trim().isNotEmpty)
            Text(metadata.courseTitle),
          Semantics(
            label: spoken.join(', '),
            excludeSemantics: true,
            child: Text(
              parts.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
    );
  }

  String _minutes(BuildContext context, int seconds) =>
      context.tr('{minutes}분', args: {'minutes': seconds ~/ 60});

  String _learningTime(BuildContext context, int seconds) => context.tr(
    '{minutes}분 {seconds}초',
    args: {'minutes': seconds ~/ 60, 'seconds': seconds % 60},
  );
}
