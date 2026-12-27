import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/theme/daily_ui.dart';
import '../../calendar/widgets/calendar_top_screen.dart';

/// Stores a design choice. It stays on this device, so nothing is backed up.
Future<void> _save(
  BuildContext context,
  WidgetRef ref,
  AppSettings Function(AppSettings settings) change,
) async {
  final repository = ref.read(settingsRepositoryProvider);
  final notifier = ref.read(appSettingsProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  final failure = context.tr('선택을 저장하지 못했어요. 다시 시도해 주세요.');
  try {
    await repository.updateLatest(change);
  } on Object {
    messenger.showSnackBar(SnackBar(content: Text(failure)));
  }
  notifier.state = repository.load();
}

/// Where the calendar design is chosen.
class DesignSettingsPage extends ConsumerWidget {
  const DesignSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    return Scaffold(
      backgroundColor: DailyUi.pageBackground(context),
      appBar: DailyNavigationBar(title: context.tr('디자인')),
      body: DailyAdaptiveBody(
        child: ListView(
          children: [
            DailySectionLabel(context.tr('캘린더 디자인')),
            Wrap(
              spacing: 12,
              runSpacing: 16,
              children: [
                for (final design in DailyDesign.values)
                  _DesignChoice(
                    design: design,
                    selected: settings.design == design,
                    onTap: () => unawaited(
                      _save(
                        context,
                        ref,
                        (latest) => latest.copyWith(design: design),
                      ),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(5, 12, 5, 24),
              child: Text(
                context.tr('언제든 바꿀 수 있어요. 일정과 설정은 그대로예요.'),
                style: TextStyle(
                  color: DailyUi.secondaryText(context),
                  fontSize: 13,
                ),
              ),
            ),
            if (settings.design != DailyDesign.classic)
              DailyGroupedSection(
                label: context.tr(
                  '{design} 설정',
                  args: {'design': context.tr(settings.design.label)},
                ),
                children: [
                  ListTile(
                    key: const ValueKey('top-screen-settings'),
                    leading: const DailySettingsIcon(
                      icon: Icons.wallpaper_outlined,
                    ),
                    title: Text(context.tr('위쪽 화면')),
                    subtitle: Text(
                      context.tr(_topScreenName(settings.calendarTopScreen)),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => const TopScreenSettingsPage(),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

String _topScreenName(CalendarTopScreen screen) => switch (screen) {
  CalendarTopScreen.off => '끔',
  CalendarTopScreen.season => '계절 그림',
  CalendarTopScreen.today => '오늘 카드',
};

/// What is shown above the month on a phone.
class TopScreenSettingsPage extends ConsumerWidget {
  const TopScreenSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screen = ref.watch(
      appSettingsProvider.select((settings) => settings.calendarTopScreen),
    );
    void select(CalendarTopScreen value) => unawaited(
      _save(
        context,
        ref,
        (latest) => latest.copyWith(calendarTopScreen: value),
      ),
    );
    return Scaffold(
      backgroundColor: DailyUi.pageBackground(context),
      appBar: DailyNavigationBar(title: context.tr('위쪽 화면')),
      body: DailyAdaptiveBody(
        child: ListView(
          children: [
            DailyGroupedSection(
              footer: context.tr(
                DailyDesignTokens.of(context)?.design == DailyDesign.scroll
                    ? '끄면 목록이 더 길게 보여요. 일정과 기능은 그대로예요.'
                    : '끄면 달력이 더 크게 보여요. 일정과 기능은 그대로예요.',
              ),
              children: [
                SwitchListTile.adaptive(
                  key: const ValueKey('top-screen-enabled'),
                  title: Text(context.tr('달력 위에 표시')),
                  value: screen != CalendarTopScreen.off,
                  onChanged: (value) => select(
                    value ? CalendarTopScreen.season : CalendarTopScreen.off,
                  ),
                ),
              ],
            ),
            if (screen != CalendarTopScreen.off) ...[
              const SizedBox(height: 24),
              DailyGroupedSection(
                label: context.tr('보여 줄 화면'),
                children: [
                  for (final (value, detail) in const [
                    (CalendarTopScreen.season, '달마다 바뀌는 그림'),
                    (CalendarTopScreen.today, '날짜와 다음 일정'),
                  ])
                    ListTile(
                      key: ValueKey('top-screen-${value.name}'),
                      title: Text(context.tr(_topScreenName(value))),
                      subtitle: Text(context.tr(detail)),
                      selected: screen == value,
                      trailing: screen == value
                          ? const Icon(Icons.check_rounded)
                          : null,
                      onTap: () => select(value),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DesignChoice extends StatelessWidget {
  const _DesignChoice({
    required this.design,
    required this.selected,
    required this.onTap,
  });

  final DailyDesign design;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: InkWell(
      key: ValueKey('design-${design.name}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        width: 156,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            children: [
              Container(
                height: 176,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    width: selected ? 2.5 : 1,
                    color: selected
                        ? DailyUi.accent(context)
                        : DailyUi.separator(context),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: ExcludeSemantics(
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _PreviewPainter(
                      design: design,
                      month: DateTime.now().month,
                      brightness: Theme.of(context).brightness,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (selected) ...[
                    const Icon(Icons.check_circle_rounded, size: 18),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(
                      context.tr(design.label),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                context.tr(switch (design) {
                  DailyDesign.classic => '지금까지 쓰던 화면',
                  DailyDesign.line => '기간은 가는 선',
                  DailyDesign.twoPane => '달력과 하루 목록',
                  DailyDesign.scroll => '이어지는 목록',
                  DailyDesign.rail => '학기를 세로 띠로',
                }),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: DailyUi.secondaryText(context),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A small sketch of the month screen in [design].
class _PreviewPainter extends CustomPainter {
  const _PreviewPainter({
    required this.design,
    required this.month,
    required this.brightness,
  });

  final DailyDesign design;
  final int month;
  final Brightness brightness;

  static const _events = [
    Color(0xffe08a00),
    Color(0xff2563eb),
    Color(0xff0d9488),
    Color(0xff8b3fd1),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final dark = brightness == Brightness.dark;
    final tokens = DailyDesignTokens.forDesign(design, brightness);
    final fill = Paint();
    void box(
      double x,
      double y,
      double w,
      double h,
      Color color, [
      double r = 0,
    ]) => canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
      fill..color = color,
    );
    final background =
        tokens?.background ?? (dark ? Colors.black : const Color(0xfff5f5fa));
    final ink = tokens?.ink ?? (dark ? Colors.white : const Color(0xff202024));
    final line = tokens?.line ?? (dark ? Colors.white24 : Colors.black12);
    box(0, 0, size.width, size.height, background);
    final classic = design == DailyDesign.classic;
    var top = 34.0;
    if (classic) {
      box(10, 13, 44, 8, ink, 3);
      box(
        6,
        28,
        size.width - 12,
        size.height - 62,
        dark ? const Color(0xff1c1c1e) : Colors.white,
        6,
      );
    } else {
      SeasonPainter(
        month: month,
        dark: dark,
      ).paint(canvas, Size(size.width, 52));
      box(10, 22, 34, 12, Colors.white, 3);
      top = 58;
    }
    if (design == DailyDesign.scroll) {
      final dot = (size.width - 20) / 7;
      for (var i = 0; i < 21; i++) {
        final today = i == 18;
        final x = 10 + (i % 7) * dot;
        final y = top + 4 + (i ~/ 7) * 9;
        box(
          x,
          y,
          today ? 7 : 5,
          today ? 7 : 5,
          today ? tokens!.mark : ink.withValues(alpha: 0.35),
          today ? 1.5 : 2.5,
        );
      }
      for (var row = 0; row < 4; row++) {
        final y = top + 38 + row * 17;
        box(10, y - 5, size.width - 20, 0.8, line);
        box(10, y, 9, 8, row == 0 ? tokens!.mark : ink, 2);
        box(26, y + 1, 46 - (row % 2) * 14, 5, ink.withValues(alpha: 0.6), 2);
        canvas.drawCircle(
          Offset(size.width - 13, y + 4),
          2.8,
          Paint()
            ..color = _events[row]
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
      box(8, size.height - 26, size.width - 40, 18, tokens!.soft, 9);
      box(10, size.height - 24, 14, 14, tokens.accent, 7);
      box(size.width - 27, size.height - 26, 18, 18, tokens.accent, 9);
      return;
    }
    final twoPane = design == DailyDesign.twoPane;
    final pane = twoPane ? size.height - 80 : size.height;
    final height = ((twoPane ? pane : size.height - 34) - top) / 4;
    final rail = design == DailyDesign.rail;
    // The rail stands before the days.
    final left = rail ? 28.0 : 8.0;
    final column = (size.width - left - 8) / 7;
    if (rail) {
      for (final (lane, from, to) in const [(0, 0.3, 4.0), (1, 2.2, 4.0)]) {
        final y = top + from * height;
        final x = 5.0 + lane * 11;
        box(x, y, 9, (to - from) * height - 4, tokens!.soft, 2);
        box(
          x,
          y,
          9,
          (to - from) * height - 4,
          _events[0].withValues(alpha: 0.3),
          2,
        );
        box(x, y, 1.6, (to - from) * height - 4, _events[0], 1);
      }
    }
    for (var week = 0; week < 4; week++) {
      final y = top + week * height;
      if (!classic) box(rail ? left : 0, y - 2, size.width, 0.8, line);
      for (var day = 0; day < 7; day++) {
        box(
          left + day * column + 2,
          y + 1,
          5,
          4,
          ink.withValues(alpha: 0.6),
          1,
        );
      }
      final color = _events[week];
      if (twoPane) {
        for (var day = week; day < 7; day += 2) {
          canvas.drawCircle(
            Offset(left + day * column + 4.5, y + 8),
            1.5,
            fill..color = _events[(day + week) % 4],
          );
        }
        continue;
      }
      if (classic) {
        box(
          left + column,
          y + 7,
          column * 3,
          5,
          color.withValues(alpha: 0.4),
          2,
        );
      } else if (rail) {
        box(
          left + column * ((week + 3) % 6),
          y + 7,
          column - 2,
          4,
          color.withValues(alpha: 0.4),
          2,
        );
      } else {
        box(left + column, y + 9, column * 4, 1.5, color);
        canvas.drawCircle(
          Offset(left + column, y + 9.7),
          2.2,
          fill..color = color,
        );
      }
      box(
        left + column * ((week * 2) % 6),
        y + 13,
        column - 2,
        4,
        _events[(week + 1) % 4].withValues(alpha: 0.4),
        2,
      );
    }
    final accent = tokens?.accent ?? DailyUi.primary;
    if (twoPane) {
      box(0, pane, size.width, 90, tokens!.group, 12);
      box(size.width / 2 - 8, pane + 4, 16, 2, tokens.dim, 1);
      box(10, pane + 11, 26, 7, ink, 2);
      canvas.drawCircle(
        Offset(size.width - 15, pane + 15),
        6,
        fill..color = accent,
      );
      for (var row = 0; row < 2; row++) {
        box(10, pane + 26 + row * 12, 2, 8, _events[row + 1], 1);
        box(
          16,
          pane + 28 + row * 12,
          54 - row * 14,
          4,
          ink.withValues(alpha: 0.7),
          2,
        );
      }
      box(8, size.height - 26, size.width - 16, 18, tokens.surface, 9);
      box(size.width / 2 - 22, size.height - 24, 44, 14, tokens.soft, 7);
      box(size.width / 2 - 7, size.height - 24, 14, 14, accent, 7);
      return;
    }
    if (classic) {
      box(size.width / 2 - 44, size.height - 24, 88, 14, line, 7);
      box(size.width / 2 - 14, size.height - 23, 14, 12, accent, 6);
    } else {
      box(8, size.height - 26, size.width - 40, 18, tokens!.soft, 9);
      box(10, size.height - 24, 14, 14, accent, 7);
      box(size.width - 27, size.height - 26, 18, 18, accent, 9);
    }
  }

  @override
  bool shouldRepaint(_PreviewPainter oldDelegate) =>
      oldDelegate.design != design ||
      oldDelegate.month != month ||
      oldDelegate.brightness != brightness;
}
