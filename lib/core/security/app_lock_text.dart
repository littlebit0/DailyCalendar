import 'package:flutter/foundation.dart';

/// What the app-lock screens say about unlocking on [platform] (#1543). Each
/// names only what that device has, in line with `BiometricAuthService`.
/// These are translation keys; show them with `context.tr`.

/// Under '생체인식 잠금 해제', which stands in for the PIN.
String biometricUnlockDescription(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.iOS => 'PIN 대신 Face ID 또는 Touch ID로 잠금을 해제할 수 있어요.',
      TargetPlatform.macOS => 'PIN 대신 Touch ID 또는 Apple Watch로 잠금을 해제할 수 있어요.',
      // Windows Hello also accepts the device PIN.
      TargetPlatform.windows => 'PIN 대신 생체인식 또는 기기 잠금으로 잠금을 해제할 수 있어요.',
      _ => 'PIN 대신 생체인식으로 잠금을 해제할 수 있어요.',
    };

/// The system lock in the list of lock methods.
String systemLockDescription(TargetPlatform platform) => switch (platform) {
  TargetPlatform.iOS => '기기의 Face ID, Touch ID 또는 기기 비밀번호로 확인해요.',
  TargetPlatform.macOS => 'Touch ID, Apple Watch 또는 암호로 확인해요.',
  _ => '생체인식 또는 기기 잠금으로 확인해요.',
};

/// The system lock on the lock screen itself.
String systemLockScreenDescription(TargetPlatform platform) =>
    platform == TargetPlatform.iOS
    ? '기기의 Face ID, Touch ID, 암호로 확인해요.'
    : systemLockDescription(platform);
