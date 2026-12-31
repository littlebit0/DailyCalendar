import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether this person may see ads. Only true once it is certain that they
/// neither subscribe, nor are in a trial, nor are an existing user: while that
/// is still being checked, or the check failed, this stays false.
///
/// Until the subscription check overrides it nobody sees ads. The define shows
/// Google's test ads in a development build.
final adsAllowedProvider = Provider<bool>(
  (ref) => const bool.fromEnvironment('DAILY_SHOW_TEST_ADS'),
);
