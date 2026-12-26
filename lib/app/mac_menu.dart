import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../features/settings/presentation/settings_page.dart';

const _channel = MethodChannel('daily/mac_menu');

bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

/// Shows the macOS menu bar in the language the app uses, which can differ from
/// the system language the menu file would follow.
class MacMenuLanguage extends StatefulWidget {
  const MacMenuLanguage({super.key, required this.child});

  final Widget child;

  @override
  State<MacMenuLanguage> createState() => _MacMenuLanguageState();
}

class _MacMenuLanguageState extends State<MacMenuLanguage> {
  String? _sent;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _send();
  }

  @override
  void didUpdateWidget(MacMenuLanguage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _send();
  }

  void _send() {
    final language = Localizations.localeOf(context).languageCode;
    if (!_supported || _sent == language) return;
    _sent = language;
    unawaited(
      _channel
          .invokeMethod<void>('setLanguage', language)
          .catchError((Object _) => _sent = null),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
