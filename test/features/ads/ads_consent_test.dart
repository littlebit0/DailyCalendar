import 'package:daily/features/ads/ads_consent.dart';
import 'package:flutter_test/flutter_test.dart';

class _Tool extends ConsentTool {
  final calls = <String>[];
  var updateFails = false;
  var formFails = false;
  var allowed = true;

  @override
  Future<void> update() async {
    calls.add('update');
    if (updateFails) throw StateError('offline');
  }

  @override
  Future<void> showFormIfRequired() async {
    calls.add('form');
    if (formFails) throw StateError('no form');
  }

  @override
  Future<bool> canRequestAds() async {
    calls.add('allowed');
    return allowed;
  }

  @override
  Future<bool> optionsRequired() async {
    calls.add('options');
    return true;
  }
}

void main() {
  late _Tool tool;
  late AdsConsent consent;
  setUp(() => consent = AdsConsent(tool = _Tool()));

  test('asks once, then only checks the answer before each ad', () async {
    expect(await consent.mayRequestAds(), isTrue);
    expect(tool.calls, ['update', 'form', 'allowed']);
    tool.allowed = false;
    expect(await consent.mayRequestAds(), isFalse);
    expect(tool.calls, ['update', 'form', 'allowed', 'allowed']);
  });

  test(
    'a form closed without an answer means no ads and no new form',
    () async {
      tool.allowed = false;
      expect(await consent.mayRequestAds(), isFalse);
      expect(await consent.mayRequestAds(), isFalse);
      expect(tool.calls.where((call) => call == 'form'), hasLength(1));
    },
  );

  test(
    'a failed check means no ads, and the next request tries again',
    () async {
      tool.updateFails = true;
      expect(await consent.mayRequestAds(), isFalse);
      expect(await consent.optionsRequired(), isFalse);
      expect(tool.calls, ['update', 'update']);
      tool
        ..updateFails = false
        ..formFails = true;
      expect(await consent.mayRequestAds(), isFalse);
      tool.formFails = false;
      expect(await consent.mayRequestAds(), isTrue);
      expect(tool.calls.where((call) => call == 'form'), hasLength(2));
    },
  );

  test('the settings do not bring up the form', () async {
    expect(await consent.optionsRequired(), isTrue);
    expect(tool.calls, ['update', 'options']);
  });
}
