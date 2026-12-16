import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/di/app_providers.dart';
import '../../../core/lms/lms_models.dart';
import '../../../core/lms/lms_sync_service.dart';
import '../../../core/lms/lms_web_session.dart';
import '../../../core/localization/app_localizations.dart';

class LmsEventStatus extends ConsumerWidget {
  const LmsEventStatus({super.key, required this.metadata});
  final LmsEventMetadata metadata;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(lmsControllerProvider).sync;
    final type = switch (metadata.activityType) {
      'assignment' => '과제',
      'quiz' => '퀴즈',
      'lecture' => '강의',
      _ => '일정',
    };
    final last = sync.lastSuccess;
    final hasLearningValues =
        type == '강의' &&
        (metadata.learnedSeconds != null || metadata.progressPercent != null);
    // The time this lecture's own values were confirmed (kept across restarts).
    // Without a record, fall back to the whole sync's time and result.
    final learningChecked = hasLearningValues
        ? sync.learningCheckedAt(metadata)
        : null;
    final learningStale = learningChecked != null
        ? last != null &&
              learningChecked.isBefore(last.subtract(const Duration(minutes: 1)))
        : sync.lastResult?.learningCoverageIncomplete == true;
    final shown = learningChecked ?? last;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'LMS · ${context.tr(type)}',
            style: Theme.of(context).textTheme.labelMedium,
          ),
          // The title shows a shortened course name; keep the school's full one.
          if (metadata.courseTitle.trim().isNotEmpty)
            Text(metadata.courseTitle),
          if (metadata.submissionStatus != null)
            Text(
              context.tr(
                '학교 제출 상태: {status}',
                args: {'status': metadata.submissionStatus!},
              ),
            ),
          if (metadata.progressPercent != null)
            Text(
              context.tr(
                '학습 진도: {percent}%',
                args: {'percent': metadata.progressPercent!},
              ),
            ),
          if (metadata.learnedSeconds != null &&
              metadata.requiredLearningSeconds != null)
            Text(
              context.tr(
                '학습 시간: {learned} / 출석에 필요한 시간: {required}',
                args: {
                  'learned': _learningTime(context, metadata.learnedSeconds!),
                  'required': _learningTime(
                    context,
                    metadata.requiredLearningSeconds!,
                  ),
                },
              ),
            ),
          if (sync.state == LmsSyncState.needsLogin)
            Text(
              context.tr(
                sync.needsLoginFailure?.message ??
                    LmsLoginFailure.needsLoginDefaultMessage,
              ),
            ),
          if (sync.state == LmsSyncState.fallback)
            Text(context.tr('학교에 연결하지 못했어요. 마지막으로 확인한 정보를 보여 드려요.')),
          if (hasLearningValues && learningStale)
            // The last sync kept the earlier learning values for what it could
            // not read; the time below is when this item was last confirmed.
            Text(
              context.tr('일부 학습 정보를 확인하지 못했어요. 위 정보는 이전 값일 수 있어요.'),
              style: Theme.of(context).textTheme.labelSmall,
            ),
          if (shown != null)
            Text(
              context.tr(
                '최근 확인: {time}',
                args: {
                  'time': DateFormat.yMd(
                    context.l10n.locale.toLanguageTag(),
                  ).add_Hm().format(shown.toLocal()),
                },
              ),
              style: Theme.of(context).textTheme.labelSmall,
            ),
        ],
      ),
    );
  }

  String _learningTime(BuildContext context, int seconds) => context.tr(
    '{minutes}분 {seconds}초',
    args: {'minutes': seconds ~/ 60, 'seconds': seconds % 60},
  );
}
