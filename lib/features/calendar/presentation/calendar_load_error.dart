import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';

/// Shown where the events of [range] would be when they cannot be read. The
/// error itself is never shown.
class CalendarLoadError extends ConsumerWidget {
  const CalendarLoadError({super.key, required this.range});

  final CalendarRange range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
