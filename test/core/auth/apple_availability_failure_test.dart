import 'package:daily/core/auth/apple_sign_in_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('a failed availability check reads as unavailable (#1334)', () async {
    SharedPreferences.setMockInitialValues({});
    var requested = false;
    final service = AppleSignInService(
      settingsRepository: SettingsRepository(
        preferences: await SharedPreferences.getInstance(),
      ),
      targetPlatform: TargetPlatform.iOS,
      availabilityChecker: () async => throw PlatformException(code: 'broken'),
      credentialRequester: ({required scopes}) async {
        requested = true;
        throw StateError('must not be asked');
      },
    );

    expect(await service.isAvailable(), isFalse);
    await expectLater(
      service.signIn(),
      throwsA(
        isA<AppleSignInException>().having(
          (error) => error.message,
          'message',
          startsWith('이 기기에서는 Apple 로그인을 쓸 수 없어요.'),
        ),
      ),
    );
    expect(requested, isFalse);
  });
}
