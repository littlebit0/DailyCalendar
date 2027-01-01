import 'package:flutter/material.dart';

import '../../../core/auth/apple_sign_in_service.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/sync/google_drive_auth_service.dart';
import '../data/friends_api.dart';

/// The sentence for a failure.
String friendsFailureText(
  BuildContext context,
  Object error,
) => switch (error) {
  FriendsException(:final code) => context.tr(switch (code) {
    FriendsException.network => '친구 서버에 연결하지 못했어요. 인터넷 연결을 확인한 뒤 다시 시도해 주세요.',
    FriendsException.unauthorized => '로그인이 풀렸어요. 다시 로그인해 주세요.',
    'invalid_credential' => '로그인 정보를 확인하지 못했어요. 다시 로그인해 주세요.',
    'invalid_nickname' => '쓸 수 없는 이름이에요. 1~50자로 다시 입력해 주세요.',
    'code_not_found' => '친구 코드를 찾을 수 없어요. 코드를 다시 확인해 주세요.',
    'own_code' => '내 친구 코드예요. 친구의 코드를 입력해 주세요.',
    'invite_not_found' => '쓸 수 없는 초대예요. 친구에게 새 초대를 받아 주세요.',
    FriendsException.inviteNotSent => '초대를 보내지 못했어요. 링크를 복사해서 보내 주세요.',
    'own_invite' => '내가 보낸 초대예요. 친구에게 보내 주세요.',
    'blocked_by_you' => '내가 차단한 사람이에요. 차단을 해제한 뒤 추가해 주세요.',
    'too_many_friends' => '친구가 200명이라 더 추가할 수 없어요.',
    'too_many_requests_pending' => '기다리는 요청이 너무 많아요. 보낸 요청을 취소한 뒤 다시 시도해 주세요.',
    'too_many_blocks' => '차단한 사람이 너무 많아 더 차단할 수 없어요.',
    'friend_unavailable' => '상대가 지금은 친구를 더 받을 수 없어요.',
    FriendsException.shareFull =>
      '공유할 일정이 너무 많아 일부를 올리지 못했어요. 공유하는 분류를 줄여 주세요.',
    FriendsException.grantChanged => '다른 기기에서 공유 설정을 바꿨어요. 다시 시도해 주세요.',
    FriendsException.notFriends => '이제 친구가 아니에요.',
    'request_not_found' => '요청이 취소되었어요.',
    'too_many_requests' => '너무 여러 번 시도했어요. 잠시 뒤 다시 시도해 주세요.',
    'identity_in_use' => '이 계정은 다른 친구 프로필에서 쓰고 있어요.',
    _ => '친구 서버에 문제가 있어요. 잠시 뒤 다시 시도해 주세요.',
  }),
  AppleSignInException(:final message) ||
  GoogleDriveAuthException(:final message) => context.l10n.notice(message),
  _ => context.tr('친구 서버에 문제가 있어요. 잠시 뒤 다시 시도해 주세요.'),
};
