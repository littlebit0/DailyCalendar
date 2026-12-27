import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';

/// Shown where the events of [range] would be when they cannot be read. The
/// error itself is never shown.
class CalendarLoadError extends ConsumerWidget {
  const CalendarLoadError({super.key, required this.range});

  final CalendarRange range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = DailyDesignTokens.of(context);
    if (tokens != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 440),
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: tokens.line),
              boxShadow: const [
                BoxShadow(color: Color(0x1f000000), blurRadius: 24),
              ],
            ),
            child: Row(
              spacing: 10,
              children: [
                const Icon(Icons.cloud_off_outlined, color: DailyUi.warning),
                Expanded(
                  child: Text(
                    context.tr('일정을 불러오지 못했어요. 다시 시도해 주세요.'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: () => ref.invalidate(eventsInRangeProvider(range)),
                  child: Text(context.tr('다시 시도')),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.tr('일정을 불러오지 못했어요. 다시 시도해 주세요.'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => ref.invalidate(eventsInRangeProvider(range)),
              child: Text(context.tr('다시 시도')),
            ),
          ],
        ),
      ),
    );
  }
}
