import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/daily_ui.dart';
import '../application/friends_service.dart';
import '../application/invites.dart';
import '../application/received_service.dart';
import '../data/friends_api.dart';
import 'friends_failure.dart';
import 'sharing_pages.dart';

String _providerName(FriendSignIn provider) => switch (provider) {
  FriendSignIn.google => 'Google',
  FriendSignIn.apple => 'Apple',
};

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('취소')),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: DailyUi.destructive),
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class FriendsPage extends ConsumerStatefulWidget {
  const FriendsPage({super.key});

  @override
  ConsumerState<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends ConsumerState<FriendsPage> {
  late final FriendsService _service = ref.read(friendsServiceProvider)!;

  var _loading = true;
  var _busy = false;
  var _signedIn = false;
  Object? _failure;
  FriendProfile? _me;
  FriendLists? _lists;

  @override
  void initState() {
    super.initState();
    unawaited(_load().then((_) => _acceptInvite()));
  }

  Future<void> _load() async {
    Object? failure;
    var signedIn = false;
    (FriendProfile, FriendLists)? loaded;
    try {
      signedIn = await _service.signedIn();
      if (signedIn) loaded = await _service.load();
    } on Object catch (error) {
      failure = error;
      if (error case FriendsException(code: FriendsException.unauthorized)) {
        signedIn = false;
      }
    }
    if (!mounted) return;
    unawaited(ref.read(receivedServiceProvider)?.sync());
    setState(() {
      _loading = false;
      _signedIn = signedIn;
      _failure = failure;
      if (loaded != null) {
        _me = loaded.$1;
        _lists = loaded.$2;
      }
      if (!signedIn) _me = _lists = null;
    });
  }

  /// Runs one action at a time, then shows what the server has now. [done] is
  /// the message of a success, or null for none.
  Future<void> _run<T>(
    Future<T> Function() action, {
    String? Function(T result)? done,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    String? message;
    var succeeded = false;
    try {
      final result = await action();
      message = done?.call(result);
      succeeded = true;
    } on Object catch (error) {
      if (mounted) message = friendsFailureText(context, error);
    }
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    if (message != null) _notify(message);
    // Signing in or naming the profile may be what an invitation waited for.
    if (succeeded) await _acceptInvite();
  }

  /// Uses the invitation that opened the app, once this profile can.
  Future<void> _acceptInvite() async {
    if (!mounted || _me?.nickname == null) return;
    final invites = ref.read(pendingInviteProvider.notifier);
    final token = ref.read(pendingInviteProvider);
    if (token == null) return;
    final l10n = context.l10n;
    await _run(() async {
      try {
        final person = await _service.acceptInvite(token);
        invites.finish(token);
        return person;
      } on FriendsException catch (error) {
        // It stays for the next refresh or the sign-in that is needed first.
        if (error.code != FriendsException.network &&
            error.code != FriendsException.unauthorized) {
          invites.finish(token);
        }
        rethrow;
      }
    }, done: (person) => _nowFriends(l10n, person));
  }

  static String _nowFriends(AppLocalizations l10n, Person person) =>
      l10n.text('{name}님과 친구가 되었어요.', args: {'name': person.nickname});

  Future<void> _invite() async {
    final way = await showModalBottomSheet<_InviteWay>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final way in _InviteWay.values)
              if (way.available)
                ListTile(
                  key: ValueKey('friends-invite-${way.name}'),
                  leading: Icon(way.icon),
                  title: Text(context.tr(way.label)),
                  onTap: () => Navigator.pop(context, way),
                ),
          ],
        ),
      ),
    );
    if (way == null || !mounted) return;
    final text = context.tr('Daily에서 친구가 되어 일정을 함께 봐요.');
    final button = context.tr('친구 되기');
    final copied = context.tr('초대 링크를 복사했어요. 7일 동안 쓸 수 있어요.');
    await _run(() async {
      final invite = await _service.createInvite();
      switch (way) {
        case _InviteWay.kakao:
          await inviteByKakao(invite, text: text, button: button);
        case _InviteWay.message:
          await inviteByMessage('$text\n${invite.link}');
        case _InviteWay.link:
          await Clipboard.setData(ClipboardData(text: '${invite.link}'));
      }
    }, done: (_) => way == _InviteWay.link ? copied : null);
  }

  void _notify(String message) => ScaffoldMessenger.of(context)
    ..removeCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  /// Only for an account without a name of its own.
  Future<void> _editName() async {
    final name = await _ask(
      title: context.tr('이름'),
      hint: context.tr('친구에게 보일 이름'),
      action: context.tr('저장'),
      initial: _me?.nickname ?? '',
      maxLength: 50,
    );
    if (name != null) await _run(() => _service.setNickname(name));
  }

  Future<void> _addFriend() async {
    final sent = context.tr('친구 요청을 보냈어요. 상대가 수락하면 친구가 돼요.');
    final l10n = context.l10n;
    final code = await _ask(
      title: context.tr('친구 추가'),
      hint: context.tr('친구 코드 또는 초대 링크'),
      action: context.tr('추가'),
      capitals: true,
    );
    if (code == null) return;
    await _run(() async {
      final invite = inviteTokenIn(code);
      return invite == null
          ? await _service.request(code)
          : (true, await _service.acceptInvite(invite));
    }, done: (result) => result.$1 ? _nowFriends(l10n, result.$2) : sent);
  }

  Future<String?> _ask({
    required String title,
    required String hint,
    required String action,
    String initial = '',
    int? maxLength,
    bool capitals = false,
  }) => showDialog<String>(
    context: context,
    builder: (_) => _TextDialog(
      title: title,
      hint: hint,
      action: action,
      initial: initial,
      maxLength: maxLength,
      capitals: capitals,
    ),
  );

  Future<void> _copyCode(String code) async {
    final message = context.tr('친구 코드를 복사했어요.');
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) _notify(message);
  }

  Future<void> _renewCode() async {
    final confirmed = await _confirm(
      context,
      title: context.tr('친구 코드 새로 만들기'),
      text: context.tr(
        '지금 코드와 이미 보낸 초대로는 더 이상 나를 추가할 수 없어요. 이미 친구인 사람은 그대로예요.',
      ),
      action: context.tr('새로 만들기'),
    );
    if (confirmed) await _run(_service.renewCode);
  }

  Future<void> _remove(Person person) async {
    final confirmed = await _confirm(
      context,
      title: context.tr('친구 삭제'),
      text: context.tr(
        '{name}님을 친구에서 삭제할까요? 서로 공유한 일정도 더 이상 보이지 않아요.',
        args: {'name': person.nickname},
      ),
      action: context.tr('삭제'),
    );
    if (confirmed) await _run(() => _service.removeFriend(person));
  }

  Future<void> _block(Person person) async {
    final confirmed = await _confirm(
      context,
      title: context.tr('차단'),
      text: context.tr(
        '{name}님을 차단할까요? 친구 관계와 공유가 끊기고, 지금 내 친구 코드로 요청을 보낼 수 없어요. 상대에게 알리지 않아요.',
        args: {'name': person.nickname},
      ),
      action: context.tr('차단'),
    );
    if (confirmed) await _run(() => _service.block(person));
  }

  Future<void> _deleteProfile() async {
    final confirmed = await _confirm(
      context,
      title: context.tr('친구 프로필 삭제'),
      text: context.tr(
        '이름, 친구 코드, 친구와 차단 목록, 공유한 일정을 서버에서 지워요. 되돌릴 수 없어요. Daily의 일정과 설정은 그대로예요.',
      ),
      action: context.tr('삭제'),
    );
    if (confirmed) await _run(_service.deleteProfile);
  }

  Future<void> _openSharing(Person person) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => FriendSharingPage(friend: person)),
    );
    if (mounted) await _load();
  }

  Future<void> _openBlocked() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const BlockedPeoplePage()));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: DailyUi.pageBackground(context),
      appBar: DailyNavigationBar(
        title: context.tr('친구'),
        actions: [
          if (_signedIn && !_loading)
            IconButton(
              tooltip: context.tr('새로고침'),
              onPressed: _busy ? null : () => _run(() async {}),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator.adaptive())
          : DailyAdaptiveBody(
              child: ListView(
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_failure case final failure?) ...[
                    DailyInfoCallout(
                      icon: Icons.error_outline_rounded,
                      color: DailyUi.destructive,
                      text: friendsFailureText(context, failure),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (!_signedIn)
                    ..._signInSection(context)
                  else if (_me case final me?)
                    ..._profile(context, me, _lists!)
                  else
                    DailyPrimaryButton(
                      label: context.tr('다시 시도'),
                      onPressed: _busy ? null : () => _run(() async {}),
                    ),
                ],
              ),
            ),
    );
  }

  List<Widget> _signInSection(BuildContext context) {
    final available = _service.available;
    return [
      if (ref.watch(pendingInviteProvider) != null) ...[
        DailyInfoCallout(
          icon: Icons.mail_outline_rounded,
          text: context.tr('친구의 초대를 받았어요. 로그인하면 바로 친구가 돼요.'),
        ),
        const SizedBox(height: 12),
      ],
      DailyInfoCallout(
        icon: Icons.group_outlined,
        title: context.tr('친구를 추가해 보세요'),
        text: context.tr(
          available.isEmpty
              ? '친구를 추가하려면 먼저 설정의 계정에서 Google 또는 Apple로 로그인해 주세요.'
              : '친구에게는 계정의 이름이 보여요. 이름, 친구 목록, 공유한 일정은 Daily 서버에 저장해요. 이메일은 저장하지 않고 친구에게 보이지 않아요.',
        ),
      ),
      for (final provider in available) ...[
        const SizedBox(height: 12),
        DailyPrimaryButton(
          key: ValueKey('friends-sign-in-${provider.name}'),
          label: context.tr(
            '{provider} 계정으로 시작',
            args: {'provider': _providerName(provider)},
          ),
          onPressed: _busy ? null : () => _run(() => _service.signIn(provider)),
        ),
      ],
    ];
  }

  List<Widget> _profile(
    BuildContext context,
    FriendProfile me,
    FriendLists lists,
  ) {
    final received = {
      for (final calendar in ref.watch(friendCalendarsProvider))
        calendar.uid: calendar.events.length,
    };
    final code = me.friendCode;
    final named = me.nickname != null && code != null;
    final linkable = _service.available.where(
      (provider) => !me.providers.contains(provider.name),
    );
    VoidCallback? unlessBusy(VoidCallback action) => _busy ? null : action;
    return [
      if (!named) ...[
        DailyInfoCallout(
          icon: Icons.badge_outlined,
          text: context.tr('계정에 이름이 없어요. 친구에게 보일 이름을 입력해 주세요.'),
        ),
        const SizedBox(height: 12),
        DailyPrimaryButton(
          key: const ValueKey('friends-set-name'),
          label: context.tr('이름 입력'),
          onPressed: unlessBusy(_editName),
        ),
      ] else ...[
        DailyGroupedSection(
          label: context.tr('내 프로필'),
          children: [
            DailySettingsRow(
              key: const ValueKey('friends-name'),
              title: me.nickname!,
              subtitle: context.tr('친구에게 보일 이름'),
              // Also when the server refused the account's name.
              onTap: _service.accountName == me.nickname
                  ? null
                  : unlessBusy(_editName),
            ),
            DailySettingsRow(
              title: '${code.substring(0, 5)} ${code.substring(5)}',
              subtitle: context.tr('친구 코드'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: context.tr('친구 코드 복사'),
                    onPressed: () => _copyCode(code),
                    icon: const Icon(Icons.copy_rounded),
                  ),
                  IconButton(
                    tooltip: context.tr('친구 코드 새로 만들기'),
                    onPressed: unlessBusy(_renewCode),
                    icon: const Icon(Icons.autorenew_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        DailyPrimaryButton(
          key: const ValueKey('friends-invite'),
          label: context.tr('친구 초대'),
          icon: Icons.person_add_alt_1_rounded,
          onPressed: unlessBusy(_invite),
        ),
        TextButton(
          key: const ValueKey('friends-add'),
          onPressed: unlessBusy(_addFriend),
          child: Text(context.tr('친구 코드나 초대 링크 입력')),
        ),
        if (lists.incoming.isNotEmpty)
          DailyGroupedSection(
            label: context.tr('받은 요청'),
            children: [
              for (final person in lists.incoming)
                DailySettingsRow(
                  title: person.nickname,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        key: ValueKey('friends-accept-${person.uid}'),
                        onPressed: unlessBusy(
                          () => _run(() => _service.accept(person)),
                        ),
                        child: Text(context.tr('수락')),
                      ),
                      _PersonMenu(
                        person: person,
                        enabled: !_busy,
                        actions: [
                          (
                            context.tr('거절'),
                            () => _run(() => _service.removeRequest(person)),
                          ),
                          (context.tr('차단'), () => _block(person)),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        DailyGroupedSection(
          label: context.tr(
            '친구 {count}명',
            args: {'count': lists.friends.length},
          ),
          children: [
            if (lists.friends.isEmpty)
              DailySettingsRow(
                title: context.tr('아직 친구가 없어요'),
                subtitle: context.tr('초대를 보내면 받은 사람이 눌러 바로 친구가 돼요.'),
              ),
            for (final person in lists.friends)
              DailySettingsRow(
                key: ValueKey('friends-share-${person.uid}'),
                title: person.nickname,
                subtitle: [
                  context.tr('공유 설정'),
                  if (received[person.uid] case final count? when count > 0)
                    context.tr('받은 일정 {count}개', args: {'count': count}),
                ].join(' · '),
                onTap: unlessBusy(() => _openSharing(person)),
                trailing: _PersonMenu(
                  person: person,
                  enabled: !_busy,
                  actions: [
                    (context.tr('친구 삭제'), () => _remove(person)),
                    (context.tr('차단'), () => _block(person)),
                  ],
                ),
              ),
          ],
        ),
        if (lists.outgoing.isNotEmpty)
          DailyGroupedSection(
            label: context.tr('보낸 요청'),
            children: [
              for (final person in lists.outgoing)
                DailySettingsRow(
                  title: person.nickname,
                  subtitle: context.tr('수락을 기다리고 있어요.'),
                  trailing: TextButton(
                    key: ValueKey('friends-cancel-${person.uid}'),
                    onPressed: unlessBusy(
                      () => _run(() => _service.removeRequest(person)),
                    ),
                    child: Text(context.tr('요청 취소')),
                  ),
                ),
            ],
          ),
      ],
      DailyGroupedSection(
        label: context.tr('관리'),
        children: [
          for (final provider in linkable)
            DailySettingsRow(
              key: ValueKey('friends-link-${provider.name}'),
              title: context.tr(
                '{provider} 로그인 연결',
                args: {'provider': _providerName(provider)},
              ),
              subtitle: context.tr('어느 계정으로 로그인해도 같은 친구 프로필을 써요.'),
              onTap: unlessBusy(() => _run(() => _service.link(provider))),
            ),
          DailySettingsRow(
            key: const ValueKey('friends-blocked'),
            title: context.tr('차단한 사람'),
            onTap: unlessBusy(_openBlocked),
          ),
          DailySettingsRow(
            key: const ValueKey('friends-delete-profile'),
            title: context.tr('친구 프로필 삭제'),
            destructive: true,
            onTap: unlessBusy(_deleteProfile),
          ),
        ],
      ),
      const SizedBox(height: 24),
    ];
  }
}

enum _InviteWay {
  kakao('카카오톡으로 보내기', Icons.chat_bubble_rounded),
  message('문자 메시지로 보내기', Icons.sms_outlined),
  link('초대 링크 복사', Icons.link_rounded);

  const _InviteWay(this.label, this.icon);

  final String label;
  final IconData icon;

  bool get available => switch (this) {
    kakao => canInviteByKakao,
    message => canInviteByMessage,
    link => true,
  };
}

class _PersonMenu extends StatelessWidget {
  const _PersonMenu({
    required this.person,
    required this.enabled,
    required this.actions,
  });

  final Person person;
  final bool enabled;
  final List<(String label, VoidCallback run)> actions;

  @override
  Widget build(BuildContext context) => PopupMenuButton<VoidCallback>(
    key: ValueKey('friends-menu-${person.uid}'),
    tooltip: context.tr('더 보기'),
    enabled: enabled,
    icon: const Icon(Icons.more_horiz),
    onSelected: (run) => run(),
    itemBuilder: (_) => [
      for (final (label, run) in actions)
        PopupMenuItem(value: run, child: Text(label)),
    ],
  );
}

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.hint,
    required this.action,
    required this.initial,
    required this.maxLength,
    required this.capitals,
  });

  final String title;
  final String hint;
  final String action;
  final String initial;
  final int? maxLength;
  final bool capitals;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isNotEmpty) Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      autocorrect: false,
      enableSuggestions: !widget.capitals,
      maxLength: widget.maxLength,
      textCapitalization: widget.capitals
          ? TextCapitalization.characters
          : TextCapitalization.none,
      decoration: InputDecoration(hintText: widget.hint),
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('취소')),
      ),
      ValueListenableBuilder(
        valueListenable: _controller,
        builder: (_, value, _) => TextButton(
          onPressed: value.text.trim().isEmpty ? null : _submit,
          child: Text(widget.action),
        ),
      ),
    ],
  );
}

class BlockedPeoplePage extends ConsumerStatefulWidget {
  const BlockedPeoplePage({super.key});

  @override
  ConsumerState<BlockedPeoplePage> createState() => _BlockedPeoplePageState();
}

class _BlockedPeoplePageState extends ConsumerState<BlockedPeoplePage> {
  late final FriendsService _service = ref.read(friendsServiceProvider)!;
  late Future<List<Person>> _people = _service.blocked();
  var _busy = false;

  Future<void> _unblock(Person person) async {
    setState(() => _busy = true);
    try {
      await _service.unblock(person);
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendsFailureText(context, error))),
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _people = _service.blocked();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: DailyUi.pageBackground(context),
    appBar: DailyNavigationBar(title: context.tr('차단한 사람')),
    body: FutureBuilder(
      future: _people,
      builder: (context, snapshot) {
        final people = snapshot.data;
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator.adaptive());
        }
        return DailyAdaptiveBody(
          child: ListView(
            children: [
              if (people == null) ...[
                DailyInfoCallout(
                  icon: Icons.error_outline_rounded,
                  color: DailyUi.destructive,
                  text: friendsFailureText(context, snapshot.error!),
                ),
                const SizedBox(height: 12),
                DailyPrimaryButton(
                  label: context.tr('다시 시도'),
                  onPressed: () => setState(() => _people = _service.blocked()),
                ),
              ] else if (people.isEmpty)
                DailyInfoCallout(
                  icon: Icons.block_rounded,
                  text: context.tr('차단한 사람이 없어요.'),
                )
              else
                DailyGroupedSection(
                  footer: context.tr('차단을 해제해도 다시 친구가 되지는 않아요.'),
                  children: [
                    for (final person in people)
                      DailySettingsRow(
                        title: person.nickname,
                        trailing: TextButton(
                          key: ValueKey('friends-unblock-${person.uid}'),
                          onPressed: _busy ? null : () => _unblock(person),
                          child: Text(context.tr('차단 해제')),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );
      },
    ),
  );
}
