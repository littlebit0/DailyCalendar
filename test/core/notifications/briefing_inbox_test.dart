import 'package:daily/core/notifications/briefing_inbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

DateTime _at(int day, int hour) => DateTime(2026, 10, day, hour);

void main() {
  late SharedPreferences preferences;
  late DateTime now;
  String? owner;
  BriefingInbox open() =>
      BriefingInbox(preferences, readOwner: () => owner, now: () => now);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    now = _at(1, 7);
    owner = 'a@example.com';
  });

  test('received and read survive a restart', () async {
    final inbox = open();
    await inbox.replacePending([
      (id: 1, at: _at(1, 21), text: '저녁'),
      (id: 1, at: _at(1, 8), text: '아침'),
    ]);
    expect(inbox.hasUnread, isFalse);
    expect(inbox.next, _at(1, 8));

    now = _at(1, 8);
    expect(open().received.single.text, '아침');
    expect(open().hasUnread, isTrue);
    await inbox.markRead();
    expect(open().hasUnread, isFalse);
    now = _at(1, 22);
    expect(open().received.map((m) => m.text), ['아침', '저녁']);
    expect(open().hasUnread, isTrue);
  });

  test('one cancelled just before its time was not received', () async {
    final inbox = open();
    await inbox.replacePending([(id: 1, at: _at(1, 8), text: '받은 문장')]);
    now = _at(1, 8);
    await inbox.replacePending([
      (id: 1, at: _at(2, 8), text: '내일'),
    ], since: _at(1, 7));
    expect(inbox.received, isEmpty);

    now = _at(2, 9);
    await inbox.replacePending(const []);
    expect(inbox.received.single.text, '내일');
  });

  test(
    'each account sees its own, but a pending one is the device\'s',
    () async {
      final inbox = open();
      await inbox.replacePending([
        (id: 1, at: _at(1, 8), text: 'a의 정리'),
        (id: 1, at: _at(2, 8), text: 'a의 다음 정리'),
      ]);
      now = _at(1, 9);
      owner = 'b@example.com';
      expect(inbox.received, isEmpty);
      await inbox.replacePending([(id: 1, at: _at(2, 8), text: 'b의 정리')]);
      now = _at(2, 9);
      expect(inbox.received.single.text, 'b의 정리');
      owner = 'A@example.com';
      expect(inbox.received.single.text, 'a의 정리');

      await inbox.clear();
      expect(inbox.received, isEmpty);
      expect(preferences.getKeys(), isEmpty);
    },
  );

  test('only a cancelled one that is still to come is dropped', () async {
    final inbox = open();
    await inbox.replacePending([
      (id: 1, at: _at(1, 8), text: '받음'),
      (id: 1, at: _at(2, 8), text: '취소됨'),
      (id: 2, at: _at(2, 21), text: '예약됨'),
    ]);
    now = _at(1, 9);
    await inbox.dropPending({1});
    now = _at(3, 8);
    expect(inbox.received.map((m) => m.text), ['받음', '예약됨']);
  });

  test('30 days are kept', () async {
    final inbox = open();
    await inbox.replacePending([(id: 1, at: _at(1, 8), text: '오래된 정리')]);
    now = _at(31, 8);
    expect(inbox.received, hasLength(1));
    now = _at(31, 9);
    expect(inbox.received, isEmpty);
    await inbox.replacePending(const []);
    expect(preferences.getKeys(), isEmpty);
  });

  test('an unreadable record starts empty', () async {
    await preferences.setString('briefingInbox.v1', '{"a":1}');
    expect(open().received, isEmpty);
  });
}
