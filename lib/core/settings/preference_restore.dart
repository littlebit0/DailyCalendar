import 'package:shared_preferences/shared_preferences.dart';

/// Puts [value] back under [key] after a failed write. SharedPreferences
/// updates its memory cache before the platform write, so without this the
/// value that was never saved is read again in the same run.
Future<void> restorePreference(
  SharedPreferences preferences,
  String key,
  Object? value,
) async {
  try {
    switch (value) {
      case null:
        await preferences.remove(key);
      case String value:
        await preferences.setString(key, value);
      case int value:
        await preferences.setInt(key, value);
      case double value:
        await preferences.setDouble(key, value);
      case bool value:
        await preferences.setBool(key, value);
      case List<String> value:
        await preferences.setStringList(key, value);
    }
  } catch (_) {
    // The failed operation still propagates. SharedPreferences restores its
    // in-memory old value before attempting this best-effort native rollback.
  }
}
