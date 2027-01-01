import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/daily_ui.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/domain/event_category.dart';
import '../application/friends_service.dart';
import '../application/sharing_service.dart';
import '../data/friends_api.dart';
import '../domain/sharing.dart';
import 'friends_failure.dart';
import 'friends_page.dart';

/// What of an event a friend sees under [rule].
String shareRuleLabel(BuildContext context, ShareRule rule) => rule.detail
    ? [
        context.tr('제목과 시간'),
        if (rule.location) context.tr('장소'),
        if (rule.memo) context.tr('메모'),
        if (rule.url) 'URL',
      ].join(', ')
    : context.tr('시간만');

/// [latest]'s settings with another one for [event], unless another device
/// changed that one since the user saw [seen]. With neither [rule] nor [hide]
/// the other settings decide, so those must not have changed either.
ShareSettings _withEvent(
  ShareGrant seen,
  ShareGrant latest,
  CalendarEvent event, {
  ShareRule? rule,
  bool hide = false,
}) {
  final key = latest.eventKey(event.id);
  final seenKey = seen.eventKey(event.id);
  String others(ShareSettings settings, String key) =>
      jsonEncode(settings.withEvent(key).toJson());
  if (latest.settings.ownSetting(key) != seen.settings.ownSetting(seenKey) ||
      rule == null &&
          !hide &&
          others(latest.settings, key) != others(seen.settings, seenKey)) {
    throw const FriendsException(FriendsException.grantChanged);
  }
  return latest.settings.withEvent(key, rule: rule, hide: hide);
}

String _dateLabel(BuildContext context, CalendarEvent event) => [
  DateFormat.yMMMd(
    Localizations.localeOf(context).toLanguageTag(),
  ).format(event.startAt),
  if (event.recurrence.isRepeating) context.tr('반복'),
].join(' · ');

/// Loading, a failure with a retry, or [builder] with what was loaded. Saving
/// blocks the page and shows what the server has afterwards.
abstract class _SharingState<W extends ConsumerStatefulWidget, T>
    extends ConsumerState<W> {
  late final SharingService sharing = ref.read(sharingServiceProvider)!;

  T? _data;
  Object? _failure;
  var _busy = false;

  Future<T> load();
  String title(BuildContext context);
  List<Widget> builder(BuildContext context, T data);

  @override
  void initState() {
    super.initState();
    unawaited(run(() async {}));
  }

  Future<void> run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    Object? failure;
    T? data;
    try {
      await action();
    } on Object catch (error) {
      failure = error;
    }
    try {
      data = await load();
    } on Object catch (error) {
      failure ??= error;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failure = failure;
      // A failed read keeps showing what is known.
      _data = data ?? _data;
    });
  }

  /// Null while something is being saved.
  VoidCallback? unlessBusy(VoidCallback action) => _busy ? null : action;

  Future<void> _openFriends() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const FriendsPage()));
    if (mounted) await run(() async {});
  }

  Widget friendsButton(BuildContext context) => DailyPrimaryButton(
    key: const ValueKey('sharing-open-friends'),
    label: context.tr('친구 화면 열기'),
    onPressed: unlessBusy(_openFriends),
  );

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final failure = _failure;
    final signedOut = switch (failure) {
      FriendsException(code: FriendsException.unauthorized) => true,
      _ => false,
    };
    return Scaffold(
      backgroundColor: DailyUi.pageBackground(context),
      appBar: DailyNavigationBar(title: title(context)),
      body: data == null && failure == null
          ? const Center(child: CircularProgressIndicator.adaptive())
          : DailyAdaptiveBody(
              child: ListView(
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (failure != null) ...[
                    DailyInfoCallout(
                      icon: signedOut
                          ? Icons.group_outlined
                          : Icons.error_outline_rounded,
                      color: signedOut ? DailyUi.primary : DailyUi.destructive,
                      text: signedOut
                          ? context.tr('친구 화면에서 로그인하고 친구를 추가하면 공유할 수 있어요.')
                          : friendsFailureText(context, failure),
                    ),
                    const SizedBox(height: 12),
                    if (signedOut)
                      friendsButton(context)
                    else
                      DailyPrimaryButton(
                        label: context.tr('다시 시도'),
                        onPressed: unlessBusy(() => run(() async {})),
                      ),
                    const SizedBox(height: 12),
                  ],
                  if (data != null && !signedOut) ...builder(context, data),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }
}

/// One change, which leaves the rest of the rule as it is where it is saved.
typedef _RuleChange = ShareRule Function(ShareRule rule);

/// Chooses what of an event is shown: only the time, or the title and more.
List<Widget> _ruleRows(
  BuildContext context,
  ShareRule rule,
  ValueChanged<_RuleChange>? onChanged,
) => [
  for (final detail in const [false, true])
    _ChoiceRow(
      key: ValueKey('sharing-level-${detail ? 'detail' : 'busy'}'),
      title: context.tr(detail ? '제목과 시간' : '시간만'),
      subtitle: detail ? null : context.tr('제목 없이 바쁜 시간으로만 보여요.'),
      selected: rule.detail == detail,
      onTap: onChanged == null
          ? null
          : () => onChanged((rule) => rule.copyWith(detail: detail)),
    ),
  if (rule.detail)
    for (final (name, label, value, change) in [
      (
        'location',
        context.tr('장소'),
        rule.location,
        (ShareRule rule, bool value) => rule.copyWith(location: value),
      ),
      (
        'memo',
        context.tr('메모'),
        rule.memo,
        (ShareRule rule, bool value) => rule.copyWith(memo: value),
      ),
      (
        'url',
        'URL',
        rule.url,
        (ShareRule rule, bool value) => rule.copyWith(url: value),
      ),
    ])
      _SwitchRow(
        key: ValueKey('sharing-field-$name'),
        title: label,
        value: value,
        onChanged: onChanged == null
            ? null
            : (value) => onChanged((rule) => change(rule, value)),
      ),
];

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      child: DailySettingsRow(
        title: title,
        subtitle: subtitle,
        onTap: onTap,
        trailing: Icon(
          selected ? Icons.check_circle_rounded : Icons.circle_outlined,
          color: selected ? Theme.of(context).colorScheme.primary : null,
        ),
      ),
    ),
  );
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.leading,
  });

  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: DailySettingsRow(
      title: title,
      leading: leading,
      trailing: Switch.adaptive(value: value, onChanged: onChanged),
    ),
  );
}

typedef _FriendSharing = ({
  ShareGrant grant,
  List<CalendarEvent> included,
  List<CalendarEvent> hidden,
});

/// What one friend sees of the user's calendar.
class FriendSharingPage extends ConsumerStatefulWidget {
  const FriendSharingPage({required this.friend, super.key});

  final Person friend;

  @override
  ConsumerState<FriendSharingPage> createState() => _FriendSharingPageState();
}

class _FriendSharingPageState
    extends _SharingState<FriendSharingPage, _FriendSharing> {
  @override
  String title(BuildContext context) =>
      context.tr('{name}님에게 공유', args: {'name': widget.friend.nickname});

  @override
  Future<_FriendSharing> load() async {
    final grant = await sharing.grantFor(widget.friend.uid);
    final listed = await sharing.listed(grant);
    return (grant: grant, included: listed.included, hidden: listed.hidden);
  }

  void _save(
    ShareGrant grant,
    ShareSettings Function(ShareGrant grant) change,
  ) => unawaited(run(() => sharing.save(grant, change)));

  /// Every category at once when [category] is null.
  Future<void> _setCategory(
    ShareGrant grant,
    EventCategory? category,
    bool shared,
  ) async {
    if (shared) {
      final events = await sharing.shareableIn(category);
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => _CategoryDialog(
          category: category,
          rule: grant.settings.rule,
          // One that is hidden stays hidden.
          events: [
            for (final event in events)
              if (!grant.settings.hidden.contains(grant.eventKey(event.id)))
                event,
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final shown = '${grant.settings.rule.toJson()}';
    _save(grant, (grant) {
      // The user agreed to show this much, not more.
      if (shared && '${grant.settings.rule.toJson()}' != shown) {
        throw const FriendsException(FriendsException.grantChanged);
      }
      final key = category == null
          ? grant.allCategoriesKey
          : grant.categoryKey(category.id);
      final categories = grant.settings.categories;
      return grant.settings.copyWith(
        categories: shared
            ? {...categories, key}
            : categories.where((other) => other != key).toSet(),
      );
    });
  }

  @override
  List<Widget> builder(BuildContext context, _FriendSharing data) {
    final grant = data.grant;
    final settings = grant.settings;
    final all = settings.categories.contains(grant.allCategoriesKey);
    final categories = ref.watch(
      appSettingsProvider.select((settings) => settings.categories),
    );
    Widget event(CalendarEvent event, String subtitle, String action) =>
        DailySettingsRow(
          title: event.title,
          subtitle: subtitle,
          trailing: TextButton(
            key: ValueKey('sharing-clear-${event.id}'),
            onPressed: unlessBusy(
              () => _save(grant, (latest) => _withEvent(grant, latest, event)),
            ),
            child: Text(action),
          ),
        );
    return [
      ValueListenableBuilder(
        valueListenable: sharing.failure,
        builder: (context, failure, _) {
          if (settings.sharesNothing) return const SizedBox.shrink();
          final text = failure != null
              ? friendsFailureText(context, failure)
              : sharing.waitsForDrive
              ? context.tr('Google Drive 동기화를 마치면 일정을 올려요.')
              : null;
          return text == null
              ? const SizedBox.shrink()
              : DailyInfoCallout(icon: Icons.cloud_off_outlined, text: text);
        },
      ),
      DailyGroupedSection(
        label: context.tr('계속 공유할 분류'),
        footer: context.tr(
          all
              ? '앞으로 추가하는 일정과 분류도 모두 보여요. LMS 일정은 공유하지 않아요.'
              : '켠 분류에 앞으로 넣는 일정도 보여요. LMS 일정은 공유하지 않아요.',
        ),
        children: [
          _SwitchRow(
            key: const ValueKey('sharing-all'),
            title: context.tr('모든 일정'),
            value: all,
            onChanged: _busy
                ? null
                : (value) => unawaited(_setCategory(grant, null, value)),
          ),
          for (final category in categories)
            if (!all && category.id != EventCategory.holiday.id)
              _SwitchRow(
                key: ValueKey('sharing-category-${category.id}'),
                leading: Icon(
                  Icons.circle,
                  size: 14,
                  color: Color(category.colorValue),
                ),
                title: context.l10n.categoryName(
                  id: category.id,
                  label: category.label,
                ),
                value: settings.categories.contains(
                  grant.categoryKey(category.id),
                ),
                onChanged: _busy
                    ? null
                    : (value) =>
                          unawaited(_setCategory(grant, category, value)),
              ),
        ],
      ),
      DailyGroupedSection(
        label: context.tr('분류를 공유할 때 보이는 내용'),
        footer: context.tr('분류 이름, 알림, 완료 여부는 보이지 않아요.'),
        children: _ruleRows(
          context,
          settings.rule,
          _busy
              ? null
              : (change) => _save(
                  grant,
                  (grant) => grant.settings.copyWith(
                    rule: change(grant.settings.rule),
                  ),
                ),
        ),
      ),
      if (data.included.isNotEmpty)
        DailyGroupedSection(
          label: context.tr('따로 공유한 일정'),
          children: [
            for (final item in data.included)
              event(
                item,
                '${_dateLabel(context, item)} · '
                '${shareRuleLabel(context, settings.included[grant.eventKey(item.id)]!)}',
                context.tr('해제'),
              ),
          ],
        ),
      if (data.hidden.isNotEmpty)
        DailyGroupedSection(
          label: context.tr('숨긴 일정'),
          children: [
            for (final item in data.hidden)
              event(item, _dateLabel(context, item), context.tr('숨기기 해제')),
          ],
        ),
    ];
  }
}

/// Shows what a friend is about to see before a category is shared.
class _CategoryDialog extends StatelessWidget {
  const _CategoryDialog({
    required this.category,
    required this.rule,
    required this.events,
  });

  /// Null for every category.
  final EventCategory? category;
  final ShareRule rule;
  final List<CalendarEvent> events;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(switch (category) {
      null => context.tr('모든 일정을 공유할까요?'),
      final category => context.tr(
        '"{category}" 분류를 공유할까요?',
        args: {
          'category': context.l10n.categoryName(
            id: category.id,
            label: category.label,
          ),
        },
      ),
    }),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(
              category == null
                  ? '앞으로 추가하는 일정과 분류도 모두 보여요.'
                  : '앞으로 이 분류에 넣는 일정도 보여요.',
            ),
          ),
          const SizedBox(height: 8),
          Text(
            context.tr(
              '보이는 내용: {content}',
              args: {'content': shareRuleLabel(context, rule)},
            ),
          ),
          const SizedBox(height: 12),
          Text(
            context.tr('지금 보일 일정 {count}개', args: {'count': events.length}),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: events.length,
              itemBuilder: (context, index) => ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(events[index].title),
                subtitle: Text(_dateLabel(context, events[index])),
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text(context.tr('취소')),
      ),
      TextButton(
        key: const ValueKey('sharing-category-confirm'),
        onPressed: () => Navigator.pop(context, true),
        child: Text(context.tr('공유')),
      ),
    ],
  );
}

/// Who sees one event.
class EventSharingPage extends ConsumerStatefulWidget {
  const EventSharingPage({required this.event, super.key});

  final CalendarEvent event;

  @override
  ConsumerState<EventSharingPage> createState() => _EventSharingPageState();
}

class _EventSharingPageState
    extends _SharingState<EventSharingPage, List<(Person, ShareResolver)>> {
  @override
  String title(BuildContext context) => context.tr('친구에게 공유');

  @override
  Future<List<(Person, ShareResolver)>> load() async {
    final (_, lists) = await ref.read(friendsServiceProvider)!.load();
    final grants = await sharing.grants();
    final resolvers = await sharing.resolvers([
      for (final friend in lists.friends)
        grants[friend.uid] ?? ShareGrant.none(friend.uid),
    ]);
    return [
      for (final (index, friend) in lists.friends.indexed)
        (friend, resolvers[index]),
    ];
  }

  Future<void> _choose(Person friend, ShareResolver resolver) async {
    final change = await Navigator.of(context).push<_EventChoice>(
      MaterialPageRoute(
        builder: (_) => _EventChoicePage(
          event: widget.event,
          friend: friend,
          resolver: resolver,
        ),
      ),
    );
    if (change == null || !mounted) return;
    await run(
      () => sharing.save(
        resolver.grant,
        (latest) => _withEvent(
          resolver.grant,
          latest,
          widget.event,
          rule: change.rule,
          hide: change.hide,
        ),
      ),
    );
  }

  @override
  List<Widget> builder(
    BuildContext context,
    List<(Person, ShareResolver)> data,
  ) {
    if (data.isEmpty) {
      return [
        DailyInfoCallout(
          icon: Icons.group_outlined,
          text: context.tr('아직 친구가 없어요. 친구를 추가하면 일정을 공유할 수 있어요.'),
        ),
        const SizedBox(height: 12),
        friendsButton(context),
      ];
    }
    return [
      DailyGroupedSection(
        label: widget.event.title,
        footer: widget.event.recurrence.isRepeating
            ? context.tr('반복 일정은 모든 날짜를 함께 공유해요.')
            : null,
        children: [
          for (final (friend, resolver) in data)
            DailySettingsRow(
              key: ValueKey('sharing-friend-${friend.uid}'),
              title: friend.nickname,
              subtitle: switch (resolver.resolve(widget.event)) {
                null => context.tr('공유 안 함'),
                (:final rule, of: _) => context.tr(
                  '공유 중 · {content}',
                  args: {'content': shareRuleLabel(context, rule)},
                ),
              },
              onTap: unlessBusy(() => unawaited(_choose(friend, resolver))),
            ),
        ],
      ),
    ];
  }
}

/// With neither a rule nor [hide], the event follows its category or series.
typedef _EventChoice = ({ShareRule? rule, bool hide});

class _EventChoicePage extends StatefulWidget {
  const _EventChoicePage({
    required this.event,
    required this.friend,
    required this.resolver,
  });

  final CalendarEvent event;
  final Person friend;
  final ShareResolver resolver;

  @override
  State<_EventChoicePage> createState() => _EventChoicePageState();
}

enum _Choice { inherited, none, own }

class _EventChoicePageState extends State<_EventChoicePage> {
  late final _grant = widget.resolver.grant;
  late final _key = _grant.eventKey(widget.event.id);

  /// What the friend sees without a setting for this event itself.
  late final _inherited = widget.resolver
      .resolve(widget.event, inherited: true)
      ?.rule;
  late var _choice = _grant.settings.included.containsKey(_key)
      ? _Choice.own
      : _inherited == null || _grant.settings.hidden.contains(_key)
      ? _Choice.none
      : _Choice.inherited;
  late var _rule = _grant.settings.included[_key] ?? const ShareRule();

  void _submit() => Navigator.pop<_EventChoice>(context, (
    rule: _choice == _Choice.own ? _rule : null,
    // One hidden before stays so, also while nothing else would show it.
    hide:
        _choice == _Choice.none &&
        (_inherited != null || _grant.settings.hidden.contains(_key)),
  ));

  @override
  Widget build(BuildContext context) {
    final shown = switch (_choice) {
      _Choice.inherited => _inherited,
      _Choice.none => null,
      _Choice.own => _rule,
    };
    return Scaffold(
      backgroundColor: DailyUi.pageBackground(context),
      appBar: DailyNavigationBar(
        title: context.tr(
          '{name}님에게 공유',
          args: {'name': widget.friend.nickname},
        ),
      ),
      body: DailyAdaptiveBody(
        child: ListView(
          children: [
            DailyGroupedSection(
              label: context.tr('이 일정'),
              children: [
                if (_inherited case final rule?)
                  _ChoiceRow(
                    key: const ValueKey('sharing-choice-inherited'),
                    title: context.tr('분류나 반복 일정의 설정대로'),
                    subtitle: shareRuleLabel(context, rule),
                    selected: _choice == _Choice.inherited,
                    onTap: () => setState(() => _choice = _Choice.inherited),
                  ),
                _ChoiceRow(
                  key: const ValueKey('sharing-choice-none'),
                  title: context.tr('공유 안 함'),
                  selected: _choice == _Choice.none,
                  onTap: () => setState(() => _choice = _Choice.none),
                ),
                _ChoiceRow(
                  key: const ValueKey('sharing-choice-own'),
                  title: context.tr('이 일정만 따로 공유'),
                  selected: _choice == _Choice.own,
                  onTap: () => setState(() => _choice = _Choice.own),
                ),
              ],
            ),
            if (_choice == _Choice.own)
              DailyGroupedSection(
                label: context.tr('보이는 내용'),
                children: _ruleRows(
                  context,
                  _rule,
                  (change) => setState(() => _rule = change(_rule)),
                ),
              ),
            if (shown != null)
              DailyGroupedSection(
                label: context.tr('친구에게 이렇게 보여요'),
                children: [_Preview(event: widget.event, rule: shown)],
              ),
            const SizedBox(height: 16),
            DailyPrimaryButton(
              key: const ValueKey('sharing-choice-save'),
              label: context.tr('저장'),
              onPressed: _submit,
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

/// The very content that is uploaded, so the preview cannot promise less.
class _Preview extends StatelessWidget {
  const _Preview({required this.event, required this.rule});

  final CalendarEvent event;
  final ShareRule rule;

  @override
  Widget build(BuildContext context) {
    final content = sharedContent(event, rule, timeZone: null);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final time = event.allDay
        ? context.tr('종일')
        : '${DateFormat.jm(locale).format(event.startAt)} - '
              '${DateFormat.jm(locale).format(event.endAt)}';
    return DailySettingsRow(
      key: const ValueKey('sharing-preview'),
      title: content['title'] as String? ?? context.tr('바쁨'),
      subtitle: [
        '${_dateLabel(context, event)} · $time',
        for (final field in const ['location', 'memo', 'url'])
          ?content[field] as String?,
      ].join('\n'),
    );
  }
}
