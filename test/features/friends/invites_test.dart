import 'package:daily/features/friends/application/invites.dart';
import 'package:daily/features/friends/data/friends_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const token = 'AbCdEfGhIjKlMnOpQr-_12';

  test('an invitation is found in links and messages, and nothing else', () {
    for (final text in [
      'https://friends.test/invite#$token',
      'Daily에서 친구가 되어요.\nhttps://friends.test/base/invite#$token\n',
      'dailycalendar://invite/$token',
      'kakao0123abc://kakaolink?invite=$token',
      'kakao0123abc://kakaolink?a=b&invite=$token&c=d',
    ]) {
      expect(inviteTokenIn(text), token, reason: text);
    }
    for (final text in [
      'ABCDE23456',
      token,
      'https://friends.test/invite',
      'https://friends.test/invite#${token}x',
      'dailycalendar://invite/short',
      'daily-wallpaper://callback?invite=$token',
    ]) {
      expect(inviteTokenIn(text), isNull, reason: text);
    }
  });

  test('the KakaoTalk message has a button that opens the app', () {
    final link = Uri.parse('https://friends.test/invite#$token');
    final json = kakaoInvite(
      FriendInvite(token: token, link: link),
      text: '함께 봐요',
      button: '친구 되기',
    ).toJson();
    expect(json['text'], '함께 봐요');
    final button = (json['buttons']! as List).single as Map;
    expect(button['title'], '친구 되기');
    expect(button['link'], {
      'web_url': '$link',
      'mobile_web_url': '$link',
      'android_execution_params': 'invite=$token',
      'ios_execution_params': 'invite=$token',
    });
  });
}
