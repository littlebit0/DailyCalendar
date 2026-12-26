import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../di/app_providers.dart';
import '../localization/app_localizations.dart';
import 'error_report_service.dart';

/// Reports a failure no screen has its own wording for and returns the notice
/// to show. The exception text is for developers, so it only goes to the report.
String unexpectedFailureNotice(
  BuildContext context,
  WidgetRef ref,
  Object error,
  StackTrace stack, {
  required String feature,
}) {
  ref
      .read(errorReportServiceProvider)
      ?.record(
        error,
        stack,
        feature: feature,
        severity: ErrorReportSeverity.nonFatal,
      );
  return context.tr('처리하지 못했어요. 잠시 후 다시 시도해 주세요.');
}
