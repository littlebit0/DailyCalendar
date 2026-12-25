import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../features/settings/presentation/settings_page.dart';

const _channel = MethodChannel('daily/mac_menu');

bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

String? _menuLanguage;

/// Shows the macOS menu bar in the language the app uses, which can differ from
/// the system language the menu file would follow.
void updateMacMenuLanguage(Locale locale) {
  if (!_supported || _menuLanguage == locale.languageCode) return;
  _menuLanguage = locale.languageCode;
  unawaited(
    _channel
        .invokeMethod<void>('setLanguage', locale.languageCode)
        .catchError((Object _) => _menuLanguage = null),
  );
}

/// Opens the settings from "Settings…" (⌘,) in the macOS menu bar while the
/// home screen is there. Replies whether they could be opened: [locked] keeps
/// them behind the lock screen.
class MacSettingsMenu extends StatefulWidget {
  const MacSettingsMenu({super.key, required this.locked, required this.child});

  final bool Function(BuildContext context) locked;
  final Widget child;

  @override
  State<MacSettingsMenu> createState() => _MacSettingsMenuState();
}

class _MacSettingsMenuState extends State<MacSettingsMenu> {
  @override
  void initState() {
    super.initState();
    if (_supported) _channel.setMethodCallHandler(_handle);
  }

  @override
  void dispose() {
    if (_supported) _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<bool> _handle(MethodCall call) async {
    if (call.method != 'openSettings') throw MissingPluginException();
    if (!mounted || widget.locked(context)) return false;
    openSettingsPage(context);
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
