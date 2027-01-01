import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/apple_sign_in_service.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/sync/google_drive_auth_service.dart';
import '../../../core/theme/daily_ui.dart';
import '../application/friends_service.dart';
import '../data/friends_api.dart';

/// The sentence for a failure.
String _failureText(BuildContext context, Object error) => switch (error) {
  FriendsException(:final code) => context.tr(switch (code) {
    FriendsException.network => '친구 서버에 연결하지 못했어요. 인터넷 연결을 확인한 뒤 다시 시도해 주세요.',
    FriendsException.unauthorized => '로그인이 풀렸어요. 다시 로그인해 주세요.',
    'invalid_credential' => '로그인 정보를 확인하지 못했어요. 다시 로그인해 주세요.',
    'invalid_nickname' => '쓸 수 없는 닉네임이에요. 1~20자로 다시 정해 주세요.',
    'code_not_found' => '친구 코드를 찾을 수 없어요. 코드를 다시 확인해 주세요.',
    'own_code' => '내 친구 코드예요. 친구의 코드를 입력해 주세요.',
    'blocked_by_you' => '내가 차단한 사람이에요. 차단을 해제한 뒤 추가해 주세요.',
    'too_many_friends' => '친구가 200명이라 더 추가할 수 없어요.',
    'too_many_requests_pending' => '기다리는 요청이 너무 많아요. 보낸 요청을 취소한 뒤 다시 시도해 주세요.',
    'too_many_blocks' => '차단한 사람이 너무 많아 더 차단할 수 없어요.',
    'friend_unavailable' => '상대가 지금은 친구를 더 받을 수 없어요.',
    'request_not_found' => '요청이 취소되었어요.',
    'too_many_requests' => '너무 여러 번 시도했어요. 잠시 뒤 다시 시도해 주세요.',
    'identity_in_use' => '이 계정은 다른 친구 프로필에서 쓰고 있어요.',
    _ => '친구 서버에 문제가 있어요. 잠시 뒤 다시 시도해 주세요.',
  }),
  AppleSignInException(:final message) ||
  GoogleDriveAuthException(:final message) => context.l10n.notice(message),
  _ => context.tr('친구 서버에 문제가 있어요. 잠시 뒤 다시 시도해 주세요.'),
};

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
    unawaited(_load());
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
    try {
      final result = await action();
      message = done?.call(result);
    } on Object catch (error) {
      if (mounted) message = _failureText(context, error);
    }
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    if (message != null) _notify(message);
  }

  void _notify(String message) => ScaffoldMessenger.of(context)
    ..removeCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _editNickname() async {
    final nickname = await _ask(
      title: context.tr('닉네임'),
      hint: context.tr('친구에게 보일 이름'),
      action: context.tr('저장'),
      initial: _me?.nickname ?? '',
      maxLength: 20,
    );
    if (nickname != null) await _run(() => _service.setNickname(nickname));
  }

  Future<void> _addFriend() async {
    final sent = context.tr('친구 요청을 보냈어요. 상대가 수락하면 친구가 돼요.');
    final l10n = context.l10n;
    final code = await _ask(
      title: context.tr('친구 추가'),
      hint: context.tr('친구 코드 10자리'),
      action: context.tr('요청 보내기'),
      capitals: true,
    );
    if (code == null) return;
    await _run(
      () => _service.request(code),
      done: (result) => result.$1
          ? l10n.text('{name}님과 친구가 되었어요.', args: {'name': result.$2.nickname})
          : sent,
    );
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
      text: context.tr('지금 코드로는 더 이상 나를 추가할 수 없어요. 이미 친구인 사람은 그대로예요.'),
      action: context.tr('새로 만들기'),
    );
    if (confirmed) await _run(_service.renewCode);
  }

  Future<void> _remove(Person person) async {
    final confirmed = await _confirm(
      context,
      title: context.tr('친구 삭제'),
      text: context.tr('{name}님을 친구에서 삭제할까요?', args: {'name': person.nickname}),
      action: context.tr('삭제'),
    );
    if (confirmed) await _run(() => _service.removeFriend(person));
  }

  Future<void> _block(Person person) async {
    final confirmed = await _confirm(
      context,
      title: context.tr('차단'),
      text: context.tr(
        '{name}님을 차단할까요? 친구 관계가 끊기고, 지금 내 친구 코드로 요청을 보낼 수 없어요. 상대에게 알리지 않아요.',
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
        '닉네임, 친구 코드, 친구와 차단 목록을 서버에서 지워요. 되돌릴 수 없어요. Daily의 일정과 설정은 그대로예요.',
      ),
      action: context.tr('삭제'),
    );
    if (confirmed) await _run(_service.deleteProfile);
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
                      text: _failureText(context, failure),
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
      DailyInfoCallout(
        icon: Icons.group_outlined,
        title: context.tr('친구를 추가해 보세요'),
        text: context.tr(
          available.isEmpty
              ? '친구를 추가하려면 먼저 설정의 계정에서 Google 또는 Apple로 로그인해 주세요.'
              : '닉네임과 친구 목록은 Daily 서버에 저장해요. 이메일은 저장하지 않고 친구에게 보이지 않아요.',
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
          text: context.tr('친구에게 보일 닉네임을 정하면 친구 코드가 생겨요.'),
        ),
        const SizedBox(height: 12),
        DailyPrimaryButton(
          key: const ValueKey('friends-set-nickname'),
          label: context.tr('닉네임 정하기'),
          onPressed: unlessBusy(_editNickname),
        ),
      ] else ...[
        DailyGroupedSection(
          label: context.tr('내 프로필'),
          children: [
            DailySettingsRow(
              key: const ValueKey('friends-nickname'),
              title: me.nickname!,
              subtitle: context.tr('닉네임'),
              onTap: unlessBusy(_editNickname),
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
          key: const ValueKey('friends-add'),
          label: context.tr('친구 추가'),
          icon: Icons.person_add_alt_1_rounded,
          onPressed: unlessBusy(_addFriend),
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
                subtitle: context.tr('친구 코드를 알려 주거나 친구의 코드를 입력해 보세요.'),
              ),
            for (final person in lists.friends)
              DailySettingsRow(
                title: person.nickname,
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_failureText(context, error))));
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
                  text: _failureText(context, snapshot.error!),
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
