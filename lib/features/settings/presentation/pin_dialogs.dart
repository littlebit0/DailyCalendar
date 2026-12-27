import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/daily_ui.dart';
import 'settings_dialog_title.dart';

Future<String?> showPinSetupDialog({
  required BuildContext context,
  required String title,
}) async {
  return showDialog<String>(
    context: context,
    builder: (context) => _PinSetupDialog(title: title),
  );
}

Future<bool?> showPinVerificationDialog({
  required BuildContext context,
  required int? expectedLength,
  required Future<bool> Function(String pin) verifier,
}) {
  return showDialog<bool>(
    context: context,
    builder: (context) => _PinVerificationDialog(
      expectedLength: expectedLength,
      verifier: verifier,
    ),
  );
}

class _PinSetupDialog extends StatefulWidget {
  const _PinSetupDialog({required this.title});

  final String title;

  @override
  State<_PinSetupDialog> createState() => _PinSetupDialogState();
}

class _PinSetupDialogState extends State<_PinSetupDialog> {
  var _pin = '';
  String? _firstPin;
  var _error = '';

  bool get _confirming => _firstPin != null;

  void _appendDigit(String digit) {
    setState(() {
      _pin += digit;
      _error = '';
    });
  }

  void _removeDigit() {
    if (_pin.isEmpty) {
      return;
    }
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = '';
    });
  }

  void _continue() {
    if (!_confirming) {
      if (_pin.length < 4) {
        setState(() => _error = context.tr('PIN은 4자리 이상이어야 해요.'));
        return;
      }
      setState(() {
        _firstPin = _pin;
        _pin = '';
        _error = '';
      });
      return;
    }
    if (_pin != _firstPin) {
      setState(() {
        _pin = '';
        _error = context.tr('PIN이 일치하지 않아요. 다시 입력해 주세요.');
      });
      return;
    }
    Navigator.of(context).pop(_pin);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      insetPadding: _pinDialogInsets(context),
      backgroundColor: DailyUi.pageBackground(context),
      surfaceTintColor: Colors.transparent,
      shape: DailyUi.popupShape(context),
      title: settingsDialogTitle(
        widget.title,
        Icons.lock_outline_rounded,
        color: DailyUi.success,
      ),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _confirming
                  ? context.tr('PIN을 한 번 더 입력해 주세요.')
                  : context.tr('PIN을 4자리 이상 입력해 주세요.'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            _PinEntryDots(filledCount: _pin.length, showOnlyFilled: true),
            SizedBox(
              height: 22,
              child: Text(
                _error,
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
            _SecurePinKeypad(onDigit: _appendDigit, onBackspace: _removeDigit),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('취소')),
        ),
        FilledButton(
          onPressed: _continue,
          style: FilledButton.styleFrom(
            backgroundColor: DailyUi.accent(context),
            foregroundColor: DailyUi.onAccent(context),
          ),
          child: Text(context.tr(_confirming ? '설정' : '다음')),
        ),
      ],
    );
  }
}

class _PinVerificationDialog extends StatefulWidget {
  const _PinVerificationDialog({
    required this.expectedLength,
    required this.verifier,
  });

  final int? expectedLength;
  final Future<bool> Function(String pin) verifier;

  @override
  State<_PinVerificationDialog> createState() => _PinVerificationDialogState();
}

class _PinVerificationDialogState extends State<_PinVerificationDialog> {
  static const _legacyCheckDelay = Duration(milliseconds: 700);

  Timer? _legacyTimer;
  var _pin = '';
  var _checking = false;
  var _error = '';

  @override
  void dispose() {
    _legacyTimer?.cancel();
    super.dispose();
  }

  void _appendDigit(String digit) {
    _legacyTimer?.cancel();
    if (_checking ||
        (widget.expectedLength != null &&
            _pin.length >= widget.expectedLength!)) {
      return;
    }
    setState(() {
      _pin += digit;
      _error = '';
    });
    if (widget.expectedLength != null && _pin.length == widget.expectedLength) {
      unawaited(_verify());
    } else if (widget.expectedLength == null && _pin.length >= 4) {
      _legacyTimer = Timer(_legacyCheckDelay, () => unawaited(_verify()));
    }
  }

  void _removeDigit() {
    _legacyTimer?.cancel();
    if (_checking || _pin.isEmpty) {
      return;
    }
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = '';
    });
  }

  Future<void> _verify() async {
    if (_checking || _pin.isEmpty) {
      return;
    }
    final pin = _pin;
    setState(() => _checking = true);
    try {
      final verified = await widget.verifier(pin);
      if (!mounted || !ModalRoute.of(context)!.isCurrent) return;
      if (verified) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _pin = '';
        _error = context.tr('PIN이 일치하지 않아요.');
      });
    } on Object {
      if (!mounted || !ModalRoute.of(context)!.isCurrent) return;
      setState(() {
        _pin = '';
        _error = context.tr('보안 저장소를 확인하지 못했어요. 다시 입력해 주세요.');
      });
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      insetPadding: _pinDialogInsets(context),
      backgroundColor: DailyUi.pageBackground(context),
      surfaceTintColor: Colors.transparent,
      shape: DailyUi.popupShape(context),
      title: settingsDialogTitle(
        context.tr('PIN 확인'),
        Icons.lock_open_rounded,
        color: DailyUi.success,
      ),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.tr('앱 잠금을 해제하려면 PIN을 입력해 주세요.')),
            const SizedBox(height: 18),
            _PinEntryDots(
              filledCount: _pin.length,
              expectedCount: widget.expectedLength,
            ),
            SizedBox(
              height: 22,
              child: Text(
                _error,
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
            _SecurePinKeypad(
              enabled: !_checking,
              onDigit: _appendDigit,
              onBackspace: _removeDigit,
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _checking ? null : () => Navigator.of(context).pop(false),
          child: Text(context.tr('취소')),
        ),
      ],
    );
  }
}

/// Whether a PIN dialog has to save height, as on a phone in landscape. Every
/// supported phone is taller than this in portrait.
bool _isShortForPin(BuildContext context) =>
    MediaQuery.sizeOf(context).height < 500;

EdgeInsets _pinDialogInsets(BuildContext context) => EdgeInsets.symmetric(
  horizontal: 40,
  vertical: _isShortForPin(context) ? 8 : 24,
);

class _PinEntryDots extends StatelessWidget {
  const _PinEntryDots({
    required this.filledCount,
    this.expectedCount,
    this.showOnlyFilled = false,
  });

  final int filledCount;
  final int? expectedCount;
  final bool showOnlyFilled;

  @override
  Widget build(BuildContext context) {
    final count = showOnlyFilled
        ? filledCount
        : expectedCount ?? (filledCount > 6 ? filledCount : 6);
    return Wrap(
      key: const ValueKey('pin-entry-dots'),
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: List.generate(count, (index) {
        final filled = index < filledCount;
        return Container(
          key: ValueKey('pin-entry-dot-$index'),
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: filled
                ? Theme.of(context).colorScheme.primary
                : Colors.transparent,
            border: Border.all(color: Theme.of(context).colorScheme.outline),
            shape: BoxShape.circle,
          ),
        );
      }),
    );
  }
}

class _SecurePinKeypad extends StatelessWidget {
  const _SecurePinKeypad({
    required this.onDigit,
    required this.onBackspace,
    this.enabled = true,
  });

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    const digits = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0'];
    // Rows keep a 44-pixel touch height when the screen is short.
    final keyShape = _isShortForPin(context) ? 100 / 44 : 1.45;
    final keys = [
      for (final digit in digits)
        digit.isEmpty
            ? const SizedBox.shrink()
            : TextButton(
                onPressed: enabled ? () => onDigit(digit) : null,
                child: Text(
                  digit,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
      IconButton(
        tooltip: context.tr('한 자리 지우기'),
        onPressed: enabled ? onBackspace : null,
        icon: const Icon(Icons.backspace_outlined),
      ),
    ];
    // Not a GridView: the dialog scrolls, and a nested viewport cannot report
    // the height the dialog asks for.
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var start = 0; start < keys.length; start += 3)
          Row(
            children: [
              for (final key in keys.sublist(start, start + 3))
                Expanded(
                  child: AspectRatio(aspectRatio: keyShape, child: key),
                ),
            ],
          ),
      ],
    );
  }
}
