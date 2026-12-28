import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/calendar/calendar_period_label.dart';
import '../../../core/calendar/event_display_filter.dart';
import '../../../core/calendar/korean_lunar_calendar.dart';
import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/settings/app_settings.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/time/calendar_clock.dart';
import '../../../core/weather/weather_widgets.dart';
import '../../events/domain/calendar_event.dart';
import '../../friends/domain/friend_calendar.dart';
import '../application/calendar_day_events.dart';
import 'semester_rail.dart';

/// The picture or the today card above a month, drawn from the top
/// edge of the screen. [toolbar] keeps the header's own buttons.
class CalendarTopScreenHeader extends StatelessWidget {
  const CalendarTopScreenHeader({
    super.key,
    required this.screen,
    required this.month,
    required this.toolbar,
    required this.title,
    this.fold = 0,
  });

  final CalendarTopScreen screen;
  final DateTime month;
  final Widget toolbar;

  /// The month name under the toolbar of the season picture.
  final String title;

  /// 0 is the whole screen, 1 leaves the toolbar and one line of the card.
  final double fold;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final today = screen == CalendarTopScreen.today;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: today
          ? Container(
              key: const ValueKey('calendar-top-screen-today'),
              decoration: BoxDecoration(
                color: tokens.hero,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(28),
                ),
              ),
              padding: EdgeInsets.only(top: top),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  toolbar,
                  _TodayCard(fold: fold),
                ],
              ),
            )
          : SizedBox(
              key: const ValueKey('calendar-top-screen-season'),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ExcludeSemantics(
                      child: CustomPaint(
                        painter: SeasonPainter(
                          month: month.month,
                          dark: Theme.of(context).brightness == Brightness.dark,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.only(top: top),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        toolbar,
                        _Folded(
                          fold: fold,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(18, 0, 18, 46),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Row(
                                spacing: 12,
                                children: [
                                  if (tokens.design == DailyDesign.rail)
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 150,
                                      ),
                                      child: _SeasonTitle(title),
                                    )
                                  else
                                    Flexible(child: _SeasonTitle(title)),
                                  if (tokens.design == DailyDesign.rail)
                                    const Expanded(
                                      child: SemesterProgress(
                                        style: SemesterProgressStyle.picture,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Container(
                          height: 24 - 12 * fold,
                          decoration: BoxDecoration(
                            color: tokens.background,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(24),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// The month over the picture, smaller where it does not fit.
class _SeasonTitle extends StatelessWidget {
  const _SeasonTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(
      title,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 46,
        height: 1.1,
        fontWeight: FontWeight.w800,
        letterSpacing: -1.8,
      ),
    ),
  );
}

/// The next event of [events] that is still open at [now], and how many of the
/// day's events are done. Holidays and events of friends are not things to do.
({CalendarEvent? next, int done, int total}) todayCardSummary(
  Iterable<CalendarEvent> events,
  DateTime now,
) {
  final own = events
      .where((event) => !event.holiday && !isFriendEvent(event))
      .toList();
  final open = own.where((event) => !event.completed).toList()
    ..sort((a, b) => a.startAt.compareTo(b.startAt));
  final upcoming = open.where(
    (event) => !event.allDay && !event.startAt.isBefore(now),
  );
  // Without a later start, one that still runs or lasts all day is next.
  final running = open.where((event) => event.endAt.isAfter(now));
  return (
    next: upcoming.firstOrNull ?? running.firstOrNull,
    done: own.length - open.length,
    total: own.length,
  );
}

class _TodayCard extends ConsumerWidget {
  const _TodayCard({required this.fold});

  final double fold;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = CalendarClock.todayOf(context);
    final settings = ref.watch(appSettingsProvider);
    final events = filterVisibleCalendarEvents(
      calendarEventsForDay(
        ref.watch(eventsInRangeProvider(calendarDayRange(today))).value ??
            const [],
        today,
      ),
      settings,
      '',
    );
    return CalendarMinuteTicker(
      builder: (context, now) =>
          _content(context, today, now, settings, events),
    );
  }

  Widget _content(
    BuildContext context,
    DateTime today,
    DateTime now,
    AppSettings settings,
    List<CalendarEvent> events,
  ) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final summary = todayCardSummary(events, now);
    final next = summary.next;
    final weather = WeatherScope.of(context)?.forDate(today);
    final lunar = settings.showLunarDates
        ? const KoreanLunarCalendar().fromSolar(today)
        : null;
    const small = TextStyle(color: Colors.white, fontSize: 13, height: 1.35);
    final temperatures = [
      if (weather?.low != null) '${weather!.low!.round()}°',
      if (weather?.high != null) '${weather!.high!.round()}°',
    ].join(' / ');
    final nextTime = next == null
        ? context.tr('오늘')
        : '${context.tr('다음 일정')} · ${next.allDay ? context.tr('종일') : calendarTimeLabel(next.startAt, locale: locale, use24HourTime: settings.use24HourTime)}';
    final nextTitle = next?.title ?? context.tr('남은 일정이 없어요.');
    final card = Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          SizedBox(
            width: 132,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 92,
                  child: FittedBox(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${today.day}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 98,
                        height: 1,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -6,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  [
                    DateFormat.EEEE(locale).format(today),
                    if (lunar != null)
                      context.tr('음력 {date}', args: {'date': lunar.shortLabel}),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: small.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  nextTime,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: small,
                ),
                Text(
                  nextTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (next?.location?.trim() case final place?
                    when place.isNotEmpty)
                  Text(
                    place,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        summary.total == 0
                            ? context.tr('일정 없음')
                            : context.tr(
                                '{total}개 중 {done}개 완료',
                                args: {
                                  'total': summary.total,
                                  'done': summary.done,
                                },
                              ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (weather != null) ...[
                      Icon(
                        weatherIcon(weather.condition),
                        size: 16,
                        color: Colors.white,
                        semanticLabel: conditionLabel(
                          context,
                          weather.condition,
                        ),
                      ),
                      const SizedBox(width: 3),
                      Text(temperatures, style: small),
                    ],
                  ],
                ),
                if (summary.total > 0) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      minHeight: 4,
                      value: summary.done / summary.total,
                      color: Colors.white,
                      backgroundColor: const Color(0x59ffffff),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    if (fold == 0) return card;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Folded(fold: fold, child: card),
        _Folded(
          fold: 1 - fold,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
            child: Text.rich(
              TextSpan(
                text: '$nextTime ',
                children: [
                  TextSpan(
                    text: nextTitle,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: small.copyWith(fontSize: 15),
            ),
          ),
        ),
      ],
    );
  }
}

/// [child] with [fold] of its height taken away.
class _Folded extends StatelessWidget {
  const _Folded({required this.fold, required this.child});

  final double fold;
  final Widget child;

  @override
  Widget build(BuildContext context) => fold == 0
      ? child
      : fold == 1
      ? const SizedBox(width: double.infinity)
      : ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: 1 - fold,
            child: Opacity(opacity: 1 - fold, child: child),
          ),
        );
}

/// A landscape for each month. The sky stays dark enough for white text.
class SeasonPainter extends CustomPainter {
  const SeasonPainter({required this.month, required this.dark});

  final int month;
  final bool dark;

  // Sky top, sky bottom, far hills, near ground, plants.
  static const _colors = <int, List<int>>{
    1: [0xff1b2f52, 0xff48709b, 0xff6d90b3, 0xffeef4fa, 0xff2a5068],
    2: [0xff2b3560, 0xff69709f, 0xff8b8fb8, 0xffeceff8, 0xff4a4f7c],
    3: [0xff2f5068, 0xff5b8794, 0xff7fa89f, 0xffb9d3a8, 0xffe2a9bd],
    4: [0xff34527c, 0xff6f86ad, 0xff8fae9a, 0xffa9cb95, 0xfff2b9cb],
    5: [0xff1f5f7c, 0xff4d8ba0, 0xff62a083, 0xff8cc07c, 0xff3c8059],
    6: [0xff1d5568, 0xff3f8390, 0xff4b8f74, 0xff6fb07d, 0xff2b6e55],
    7: [0xff0f4c7d, 0xff2f80ab, 0xff3f93b6, 0xffe9d9ae, 0xff237095],
    8: [0xff123f73, 0xff3a76a8, 0xff3c8cae, 0xffe6d2a2, 0xff1f668c],
    9: [0xff33456d, 0xff80728c, 0xff9b8573, 0xffd3b36b, 0xffa8793a],
    10: [0xff4a3550, 0xff9b5f52, 0xffa9694a, 0xffcf9250, 0xffb44a2c],
    11: [0xff39324a, 0xff7a5a58, 0xff83675b, 0xffb08e6c, 0xff7d4a33],
    12: [0xff17304f, 0xff3c6c93, 0xff5d88aa, 0xffeaf2f8, 0xff1f4a63],
  };

  static bool _snowy(int month) => month == 12 || month <= 2;

  @override
  void paint(Canvas canvas, Size size) {
    final colors = [
      for (final value in _colors[month]!)
        dark ? Color.lerp(Color(value), Colors.black, 0.5)! : Color(value),
    ];
    // Drawn on a 402 x 250 board that covers the header from its bottom edge.
    final scale = math.max(size.width / 402, size.height / 250);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate((size.width - 402 * scale) / 2, size.height - 250 * scale);
    canvas.scale(scale);
    const board = Rect.fromLTWH(0, 0, 402, 250);
    canvas.drawRect(
      board,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors.sublist(0, 2),
        ).createShader(board),
    );
    canvas.drawCircle(
      const Offset(318, 166),
      19,
      Paint()..color = const Color(0xebf4efd9),
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, 196)
        ..lineTo(64, 150)
        ..lineTo(104, 180)
        ..lineTo(162, 128)
        ..lineTo(228, 188)
        ..lineTo(280, 154)
        ..lineTo(402, 216)
        ..lineTo(402, 250)
        ..lineTo(0, 250)
        ..close(),
      Paint()..color = colors[2],
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, 214)
        ..cubicTo(60, 188, 122, 192, 182, 210)
        ..cubicTo(242, 228, 322, 224, 402, 196)
        ..lineTo(402, 250)
        ..lineTo(0, 250)
        ..close(),
      Paint()..color = colors[3],
    );
    final plant = Paint()..color = colors[4];
    for (final (x, y) in const [
      (34.0, 206.0),
      (52.0, 212.0),
      (350.0, 196.0),
      (368.0, 190.0),
      (330.0, 204.0),
    ]) {
      if (_snowy(month)) {
        canvas.drawPath(
          Path()
            ..moveTo(x, y - 34)
            ..relativeLineTo(11, 18)
            ..relativeLineTo(-6, 0)
            ..relativeLineTo(9, 16)
            ..relativeLineTo(-28, 0)
            ..relativeLineTo(9, -16)
            ..relativeLineTo(-6, 0)
            ..close(),
          plant,
        );
      } else {
        canvas.drawRect(Rect.fromLTWH(x - 1.5, y - 16, 3, 16), plant);
        canvas.drawOval(
          Rect.fromCenter(center: Offset(x, y - 24), width: 22, height: 26),
          plant,
        );
      }
    }
    // Snow in winter, petals in spring and leaves in autumn.
    final falling = _snowy(month)
        ? const Color(0xb3ffffff)
        : month == 3 || month == 4
        ? const Color(0xccf8d3df)
        : month >= 9 && month <= 11
        ? const Color(0xb3e8b27a)
        : null;
    if (falling != null) {
      final paint = Paint()..color = falling;
      for (var i = 0; i < 34; i++) {
        canvas.drawCircle(
          Offset((i * 73) % 402, (i * 47) % 190),
          1 + (i % 3) * 0.6,
          paint,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(SeasonPainter oldDelegate) =>
      oldDelegate.month != month || oldDelegate.dark != dark;
}
