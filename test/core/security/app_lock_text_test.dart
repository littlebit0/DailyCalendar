import 'package:daily/core/localization/app_localizations.dart';
import 'package:daily/core/security/app_lock_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// The app lock names only what each device has (#1543).
void main() {
  final all = [
    biometricUnlockDescription,
    systemLockDescription,
    systemLockScreenDescription,
  ];
  List<String> texts(TargetPlatform platform) => [
    for (final describe in all) describe(platform),
  ];

  test('each platform describes its own unlock', () {
    expect(texts(TargetPlatform.iOS), [
      'PIN 대신 Face ID 또는 Touch ID로 잠금을 해제할 수 있어요.',
      '기기의 Face ID, Touch ID 또는 기기 비밀번호로 확인해요.',
      '기기의 Face ID, Touch ID, 암호로 확인해요.',
    ]);
    expect(texts(TargetPlatform.macOS), [
      'PIN 대신 Touch ID 또는 Apple Watch로 잠금을 해제할 수 있어요.',
      'Touch ID, Apple Watch 또는 암호로 확인해요.',
      'Touch ID, Apple Watch 또는 암호로 확인해요.',
    ]);
    // Android takes biometrics alone in place of the PIN, Windows also takes
    // the device lock.
    expect(
      biometricUnlockDescription(TargetPlatform.android),
      isNot(contains('기기 잠금')),
    );
    expect(
      biometricUnlockDescription(TargetPlatform.windows),
      contains('기기 잠금'),
    );
  });

  test('no Apple names off Apple devices, in any language', () {
    for (final platform in TargetPlatform.values) {
      for (final locale in AppLocalizations.supportedLocales) {
        for (final korean in texts(platform)) {
          final text = AppLocalizations(locale).text(korean);
          if (locale.languageCode != 'ko') expect(text, isNot(korean));
          if (platform != TargetPlatform.iOS) {
            expect(text, isNot(contains('Face ID')), reason: '$platform');
          }
          if (platform != TargetPlatform.iOS &&
              platform != TargetPlatform.macOS) {
            expect(text, isNot(contains('Touch ID')), reason: '$platform');
          }
        }
      }
    }
  });
}
