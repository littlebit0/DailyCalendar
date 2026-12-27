import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/di/app_providers.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/daily_design.dart';
import '../../../core/time/calendar_clock.dart';
import '../../events/domain/calendar_event.dart';
import '../../events/presentation/design_event_row.dart';
import '../application/calendar_day_events.dart';
import '../widgets/calendar_week_strip.dart';

/// The redesigned search: it covers the calendar and lists results by day.
class DesignSearchPage extends ConsumerWidget {
  const DesignSearchPage({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.results,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClose,
    required this.onEventSelected,
  });

  final TextEditingController controller;
  final FocusNode focusNode;

  /// Null before a query; completes with null when the search failed.
  final Future<List<CalendarEvent>?>? results;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;
  final VoidCallback onClose;
  final ValueChanged<CalendarEvent> onEventSelected;

  void _clear() {
    controller.clear();
    onChanged('');
    focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = DailyDesignTokens.of(context)!;
    final lms = ref.watch(lmsControllerProvider);
    return ColoredBox(
      key: const ValueKey('design-search-page'),
      color: tokens.background,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 4, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: DesignSearchField(
                        controller: controller,
                        focusNode: focusNode,
                        hint: context.tr('제목, 메모, 장소 검색'),
                        onChanged: onChanged,
                        onSubmitted: onSubmitted,
                        onClear: _clear,
                      ),
                    ),
                    TextButton(
                      onPressed: onClose,
                      style: TextButton.styleFrom(
                        foregroundColor: tokens.ink,
                        minimumSize: const Size(48, 48),
                      ),
                      child: Text(
                        context.tr('닫기'),
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (results != null)
                Expanded(
                  child: FutureBuilder<List<CalendarEvent>?>(
                    future: results,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting &&
                          !snapshot.hasData) {
                        return const Align(
                          alignment: Alignment.topCenter,
                          child: LinearProgressIndicator(minHeight: 2),
                        );
                      }
                      final found = snapshot.data;
                      if (snapshot.hasError || found == null) {
                        return _Message(
                          icon: Icons.error_outline_rounded,
                          title: context.tr('검색하지 못했어요. 다시 시도해 주세요.'),
                          action: context.tr('다시 시도'),
                          onAction: onSubmitted,
                        );
                      }
                      final events = found.where(lms.isEventVisible).toList();
                      if (events.isEmpty) {
                        return _Message(
                          icon: Icons.search_rounded,
                          title: context.tr('검색 결과가 없어요.'),
                          detail: context.tr('다른 말로 찾거나 검색어를 지워 보세요.'),
                          action: context.tr('검색어 지우기'),
                          onAction: _clear,
                        );
                      }
                      return _results(context, tokens, events);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _results(
    BuildContext context,
    DailyDesignTokens tokens,
    List<CalendarEvent> events,
  ) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final year = CalendarClock.todayOf(context).year;
    final days = <DateTime, List<CalendarEvent>>{};
    for (final event in events) {
      days.putIfAbsent(calendarDateOnly(event.startAt), () => []).add(event);
    }
    final dates = days.keys.toList();
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        8,
        MediaQuery.paddingOf(context).bottom + 16,
      ),
      itemCount: dates.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              context.tr('일정 {count}개', args: {'count': events.length}),
              style: TextStyle(fontSize: 13, color: tokens.sub),
            ),
          );
        }
        final day = dates[index - 1];
        return DesignDayBlock(
          day: day,
          caption: day.year == year
              ? DateFormat.MMM(locale).format(day)
              : DateFormat('yy.M').format(day),
          child: Column(
            children: [
              for (final event in days[day]!)
                DesignEventRow(
                  event: event,
                  onTap: () => onEventSelected(event),
                  onCompletedChanged: onSubmitted,
                ),
            ],
          ),
        );
      },
    );
  }
}

/// A pill-shaped search field with a clear button.
class DesignSearchField extends StatelessWidget {
  const DesignSearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    required this.onClear,
    this.onSubmitted,
    this.focusNode,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback? onSubmitted;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    focusNode: focusNode,
    textInputAction: TextInputAction.search,
    onChanged: onChanged,
    onSubmitted: (_) => onSubmitted?.call(),
    style: const TextStyle(fontSize: 17),
    decoration: InputDecoration(
      hintText: hint,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(vertical: 11),
      prefixIcon: const Icon(Icons.search_rounded, size: 22),
      suffixIcon: ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) => value.text.isEmpty
            ? const SizedBox.shrink()
            : IconButton(
                tooltip: context.tr('검색어 지우기'),
                onPressed: onClear,
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
      ),
      border: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
        borderSide: BorderSide.none,
      ),
      enabledBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
        borderSide: BorderSide.none,
      ),
      focusedBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.action,
    required this.onAction,
    this.detail,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final tokens = DailyDesignTokens.of(context)!;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(icon, size: 48, color: tokens.dim),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            if (detail case final detail?) ...[
              const SizedBox(height: 6),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: tokens.sub),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton(
              onPressed: onAction,
              style: FilledButton.styleFrom(
                backgroundColor: tokens.soft,
                foregroundColor: tokens.ink,
                minimumSize: const Size(190, 48),
                shape: const StadiumBorder(),
              ),
              child: Text(action),
            ),
          ],
        ),
      ),
    );
  }
}
