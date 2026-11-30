import 'package:daily/core/lms/lms_web_session.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    show UserPreferredContentMode;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS 웹뷰는 데스크톱 화면을 요청한다', () {
    final s = LmsWebSession.buildLmsWebViewSettings(
      isAndroid: false,
      isIOS: true,
    );
    expect(s.preferredContentMode, UserPreferredContentMode.DESKTOP);
    expect(s.javaScriptEnabled, isTrue);
    expect(s.incognito, isTrue);
  });

  test('Android 웹뷰도 데스크톱 화면을 요청하고 incognito는 쓰지 않는다', () {
    final s = LmsWebSession.buildLmsWebViewSettings(
      isAndroid: true,
      isIOS: false,
    );
    expect(s.preferredContentMode, UserPreferredContentMode.DESKTOP);
    expect(s.incognito, isFalse);
  });

  test('macOS·Windows는 화면 모드를 바꾸지 않는다', () {
    final s = LmsWebSession.buildLmsWebViewSettings(
      isAndroid: false,
      isIOS: false,
    );
    expect(s.preferredContentMode, isNull);
  });
}
