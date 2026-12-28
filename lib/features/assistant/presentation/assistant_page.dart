import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_period_label.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/notifications/briefing_inbox.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../settings/presentation/settings_page.dart';

Route<void>? _assistantRoute;

/// Opens the assistant's messages, at the one [at] names when given.
/// A page that is already open is replaced, so it shows the tapped message.
void openAssistantPage(BuildContext context, {BriefingRef? at}) {
  final navigator = Navigator.of(context);
  final open = _assistantRoute;
  final route = MaterialPageRoute<void>(builder: (_) => AssistantPage(at: at));
  _assistantRoute = route;
  if (open != null && open.isActive) {
    navigator.popUntil((route) => route == open);
    unawaited(navigator.pushReplacement(route));
  } else {
    unawaited(navigator.push(route));
  }
}

/// [AssistantView] as a page of its own, for windows without a side bar.
class AssistantPage extends StatelessWidget {
  const AssistantPage({super.key, this.at});

  final BriefingRef? at;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: DailyDesignTokens.of(context).background,
    appBar: DailyNavigationBar(
      title: context.tr('Daily 비서'),
      backgroundColor: DailyDesignTokens.of(context).background,
    ),
    body: SafeArea(top: false, child: AssistantView(at: at)),
  );
}

/// The briefings Daily sent, as a conversation nobody can answer. It opens at
/// the one [at] names, else at the newest.
class AssistantView extends ConsumerStatefulWidget {
  const AssistantView({super.key, this.at});

  final BriefingRef? at;

  @override
  ConsumerState<AssistantView> createState() => _AssistantViewState();
}

class _AssistantViewState extends ConsumerState<AssistantView> {
  late final BriefingInbox _inbox;
  final _tapped = GlobalKey();
  late final AppLifecycleListener _lifecycle;
  var _hidden = false;

  @override
  void initState() {
    super.initState();
    _inbox = ref.read(settingsRepositoryProvider).briefingInbox
      ..addListener(_read);
    _lifecycle = AppLifecycleListener(onResume: _readAfterFrame);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _tapped.currentContext;
      if (target != null) {
        unawaited(Scrollable.ensureVisible(target, alignment: 0.5));
      }
    });
  }

  /// Also runs when a page over this one or the app lock comes or goes.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hidden =
        ModalRoute.isCurrentOf(context) == false ||
        !TickerMode.valuesOf(context).enabled;
    _readAfterFrame();
  }

  /// The app lock covers the page in the first frame after coming back.
  void _readAfterFrame() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _read());

  @override
  void dispose() {
    _lifecycle.dispose();
    _inbox.removeListener(_read);
    super.dispose();
  }

  /// Everything on screen is read, also what arrives while it is open. Behind
  /// another page or app, or the app lock, it stays unread.
  void _read() {
    if (!mounted) return;
    setState(() {});
    final state = WidgetsBinding.instance.lifecycleState;
    if (_hidden ||
        (state ?? AppLifecycleState.resumed) != AppLifecycleState.resumed) {
      return;
    }
    unawaited(_inbox.markRead().catchError((_) {}));
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final messages = _inbox.received;
    final next = _inbox.next;
    final locale = Localizations.localeOf(context).toLanguageTag();
    String clock(DateTime at) => calendarTimeLabel(
      at,
      locale: locale,
      use24HourTime: settings.use24HourTime,
    );
    final secondary = TextStyle(
      fontSize: 13,
      height: 1.4,
      color: DailyUi.secondaryText(context),
    );
    final rows = <Widget>[];
    DateTime? day;
    var targetFound = false;
    for (final message in messages) {
      final at = message.at;
      if (day == null || !DateUtils.isSameDay(day, at)) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 12),
            child: Semantics(
              header: true,
              child: Text(
                DateFormat.yMMMMEEEEd(locale).format(at),
                textAlign: TextAlign.center,
                style: secondary,
              ),
            ),
          ),
        );
      }
      day = at;
      final target = !targetFound && (id: message.id, at: at) == widget.at;
      targetFound |= target;
      rows.add(
        _Bubble(
          key: target ? _tapped : null,
          text: message.text,
          time: clock(at),
        ),
      );
    }

    return Column(
      children: [
        Expanded(
          child: messages.isEmpty
              ? _Empty(
                  next: next == null
                      ? context.tr('알림 설정에서 브리핑을 켜면 여기에 모여요.')
                      : context.tr(
                          '다음 정리는 {time}에 와요.',
                          args: {
                            'time':
                                '${DateFormat.MMMMEEEEd(locale).format(next)} ${clock(next)}',
                          },
                        ),
                )
              : Align(
                  alignment: Alignment.topCenter,
                  // Reversed, so it opens at the newest one.
                  child: SingleChildScrollView(
                    reverse: true,
                    child: DailyAdaptiveBody(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: rows,
                      ),
                    ),
                  ),
                ),
        ),
        if (!settings.aiDigestEnabled || !settings.anyBriefingEnabled)
          DailyAdaptiveBody(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (settings.anyBriefingEnabled)
                  Text(
                    context.tr('AI 일정 정리가 꺼져 있어요.'),
                    textAlign: TextAlign.center,
                    style: secondary,
                  ),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsPage.notifications(),
                    ),
                  ),
                  child: Text(context.tr('알림 설정 열기')),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.time, super.key});

  final String text;
  final String time;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: tokens.mark,
              foregroundColor: tokens.onMark,
              child: const Icon(assistantIcon, size: 16),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    constraints: const BoxConstraints(maxWidth: 520),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.field,
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(4),
                        topRight: Radius.circular(18),
                        bottomLeft: Radius.circular(18),
                        bottomRight: Radius.circular(18),
                      ),
                    ),
                    child: Text(
                      text,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.5,
                        color: tokens.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      time,
                      style: TextStyle(
                        fontSize: 12,
                        color: DailyUi.secondaryText(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 24),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.next});

  final String next;

  @override
  Widget build(BuildContext context) {
    final secondary = DailyUi.secondaryText(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(assistantIcon, size: 36, color: secondary),
            const SizedBox(height: 14),
            Text(
              context.tr('아직 받은 정리가 없어요.'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: DailyDesignTokens.of(context).ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              next,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, height: 1.45, color: secondary),
            ),
          ],
        ),
      ),
    );
  }
}

const assistantIcon = Icons.chat_bubble_outline_rounded;

/// The dot of something new, at the corner of [child].
class AssistantUnreadDot extends StatelessWidget {
  const AssistantUnreadDot({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) => Badge(
    key: const ValueKey('assistant-unread-dot'),
    smallSize: 8,
    backgroundColor: Theme.of(context).colorScheme.error,
    child: child,
  );
}

/// Opens [AssistantPage]; a dot says something new arrived.
class AssistantButton extends ConsumerWidget {
  const AssistantButton({required this.size, super.key});

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inbox = ref.watch(settingsRepositoryProvider).briefingInbox;
    return ListenableBuilder(
      listenable: inbox,
      builder: (context, _) {
        final unread = inbox.hasUnread;
        final name = context.tr('Daily 비서');
        return Stack(
          children: [
            DailyIconAction(
              tooltip: unread ? '$name, ${context.tr('안 읽은 정리 있음')}' : name,
              onPressed: () => openAssistantPage(context),
              icon: assistantIcon,
              size: size,
              borderless: true,
            ),
            if (unread)
              PositionedDirectional(
                top: size * 0.2,
                end: size * 0.2,
                child: const IgnorePointer(child: AssistantUnreadDot()),
              ),
          ],
        );
      },
    );
  }
}
