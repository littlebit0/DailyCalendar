import 'dart:convert';
import 'dart:io';

import 'package:daily/core/sync/settings_sync_document.dart';
import 'package:daily/features/events/data/event_template_store.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_draft.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _workout = EventCategory(
  id: 'workout',
  label: '운동',
  colorValue: 0xff10b981,
);

EventTemplate _template({
  String id = 't1',
  String name = '운동',
  bool allDay = false,
  int start = 19 * 60,
  int endOffset = 0,
  int end = 20 * 60,
}) => EventTemplate(
  id: id,
  name: name,
  title: name,
  allDay: allDay,
  startMinutes: start,
  endDayOffset: endOffset,
  endMinutes: end,
  categoryId: _workout.id,
  reminderMinutesBeforeList: const [10],
);

/// 02:00-03:00 on 2026-03-08 does not exist in DST zones such as
/// America/New_York. The tests below assert different results with and without
/// that gap; CI runs this file once more with TZ=America/New_York.
final _hasSpringGap = DateTime(2026, 3, 8, 2, 30).hour != 2;

void main() {
  test(
    'the DST run really has the 2026-03-08 gap',
    () => expect(_hasSpringGap, isTrue),
    // Shown as skipped elsewhere, so a run without the DST assertions is
    // visible instead of silently passing.
    skip: Platform.environment['TZ'] == 'America/New_York'
        ? false
        : 'DST-gap assertions need TZ=America/New_York',
  );

  group('EventTemplate dates', () {
    test('a timed template lands on the selected day at its saved time', () {
      final draft = _template().draftOn(DateTime(2026, 10, 30, 8), _workout);
      expect(draft.startAt, DateTime(2026, 10, 30, 19));
      expect(draft.endAt, DateTime(2026, 10, 30, 20));
      expect(draft.category, _workout);
      expect(draft.colorValue, _workout.colorValue);
      expect(draft.reminderMinutesBeforeList, [10]);
      expect(draft.recurrence.frequency, RecurrenceFrequency.none);
    });

    test('a template whose times vanish in a DST gap is not applied', () {
      final gapTemplate = _template(start: 2 * 60 + 30, end: 3 * 60);
      final day = DateTime(2026, 3, 8);
      final draft = gapTemplate.draftOn(day, _workout);
      // Only DST zones (e.g. America/New_York) have the gap; elsewhere the
      // draft stays valid and must be returned.
      expect(draft.endAt.isAfter(draft.startAt), !_hasSpringGap);
      if (!_hasSpringGap) {
        expect(gapTemplate.validDraftOn(day, _workout), isNotNull);
      } else {
        expect(gapTemplate.validDraftOn(day, _workout), isNull);
      }
      expect(_template().validDraftOn(day, _workout), isNotNull);
    });

    test('editing seeds a day on which the saved times exist', () {
      final gapTemplate = _template(start: 2 * 60 + 30, end: 4 * 60);
      final from = DateTime(2026, 3, 8);
      final day = gapTemplate.representableDayFrom(from);
      final draft = gapTemplate.draftOn(day, _workout);
      expect(draft.startAt.hour * 60 + draft.startAt.minute, 2 * 60 + 30);
      expect(draft.endAt.hour, 4);
      // Outside DST zones the requested day is kept.
      if (!_hasSpringGap) {
        expect(day, from);
      } else {
        expect(day, DateTime(2026, 3, 9));
      }
      expect(
        EventTemplate.fromDraft(draft, id: 't1', name: '운동').startMinutes,
        2 * 60 + 30,
      );
    });

    test('an overnight template keeps its end on the following day', () {
      final draft = _template(
        start: 23 * 60,
        endOffset: 1,
        end: 60,
      ).draftOn(DateTime(2026, 12, 31), _workout);
      expect(draft.startAt, DateTime(2026, 12, 31, 23));
      expect(draft.endAt, DateTime(2027, 1, 1, 1));
    });

    test('an all-day multi-day template uses an exclusive end date', () {
      final draft = _template(
        allDay: true,
        endOffset: 2,
      ).draftOn(DateTime(2026, 2, 27, 15), _workout);
      expect(draft.allDay, isTrue);
      expect(draft.startAt, DateTime(2026, 2, 27));
      expect(draft.endAt, DateTime(2026, 3, 2));
    });

    test('saving from a draft keeps only offsets and drops recurrence', () {
      final source = EventDraft(
        title: ' 야간 근무 ',
        memo: '메모',
        location: '본관',
        url: 'https://example.com',
        weather: '흐림',
        startAt: DateTime(2026, 3, 7, 22, 30),
        endAt: DateTime(2026, 3, 8, 6, 15),
        category: _workout,
        reminderMinutesBeforeList: const [30, 0],
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.daily),
        showDday: true,
      );
      final template = EventTemplate.fromDraft(source, id: 'x', name: '근무');
      expect(template.title, '야간 근무');
      expect(template.startMinutes, 22 * 60 + 30);
      expect(template.endDayOffset, 1);
      expect(template.endMinutes, 6 * 60 + 15);
      expect(template.reminderMinutesBeforeList, [0, 30]);
      // Applied months later, across a different DST period, it keeps the
      // same wall-clock times.
      final draft = template.draftOn(DateTime(2026, 11, 1), _workout);
      expect(draft.startAt, DateTime(2026, 11, 1, 22, 30));
      expect(draft.endAt, DateTime(2026, 11, 2, 6, 15));
      expect(draft.weather, isNull);
      expect(draft.memo, '메모');
      expect(draft.location, '본관');
      expect(draft.url, 'https://example.com');
      expect(draft.showDday, isTrue);
      expect(draft.recurrence.frequency, RecurrenceFrequency.none);
    });

    test('an all-day draft is stored as its number of extra days', () {
      final template = EventTemplate.fromDraft(
        EventDraft(
          title: '여행',
          startAt: DateTime(2026, 5, 1),
          endAt: DateTime(2026, 5, 4),
          allDay: true,
          category: _workout,
        ),
        id: 'trip',
        name: '여행',
      );
      expect(template.endDayOffset, 2);
      expect(template.startMinutes, 0);
    });

    test('a span longer than a template can hold is kept, not shortened', () {
      final template = EventTemplate.fromDraft(
        EventDraft(
          title: '장기',
          startAt: DateTime(2026, 1, 1),
          endAt: DateTime(2028, 1, 1),
          allDay: true,
          category: _workout,
        ),
        id: 'long',
        name: '장기',
      );
      expect(template.endDayOffset, 729);
      expect(template.isValid, isFalse);
    });

    test('an all-day span ending on a DST change keeps its day count', () {
      final template = EventTemplate.fromDraft(
        EventDraft(
          title: '주말',
          startAt: DateTime(2026, 3, 7),
          endAt: DateTime(2026, 3, 9),
          allDay: true,
          category: _workout,
        ),
        id: 'weekend',
        name: '주말',
      );
      expect(template.endDayOffset, 1);
    });

    test(
      'json round trip keeps every copied field; invalid data is refused',
      () {
        final template = _template().copyWith(favorite: true);
        final restored = EventTemplate.tryFromJson(
          jsonDecode(jsonEncode(template.toJson())),
        )!;
        expect(restored.toJson(), template.toJson());
        expect(EventTemplate.tryFromJson({'id': 'a'}), isNull);
        expect(
          EventTemplate.tryFromJson({
            ...template.toJson(),
            'endDayOffset': EventTemplate.maxDaySpan + 1,
          }),
          isNull,
        );
        expect(
          EventTemplate.tryFromJson(
            _template(start: 20 * 60, end: 19 * 60).toJson(),
          ),
          isNull,
        );
      },
    );
  });

  group('EventTemplate following-day display (#791)', () {
    test('keeps the choice through draft, JSON and a new draft', () {
      final night = EventDraft(
        title: '야간 근무',
        startAt: DateTime(2026, 10, 30, 22),
        endAt: DateTime(2026, 10, 31, 6),
        category: _workout,
        showOvernightOnFollowingDays: false,
      );
      final template = EventTemplate.fromDraft(night, id: 'n', name: '야간');
      expect(template.showOvernightOnFollowingDays, isFalse);
      expect(template.toJson()['showOvernightOnFollowingDays'], isFalse);
      final restored = EventTemplate.tryFromJson(
        jsonDecode(jsonEncode(template.toJson())),
      )!;
      expect(restored.showOvernightOnFollowingDays, isFalse);
      expect(
        restored
            .draftOn(DateTime(2026, 11, 2), _workout)
            .showOvernightOnFollowingDays,
        isFalse,
      );
      expect(
        restored.copyWith(favorite: true).showOvernightOnFollowingDays,
        isFalse,
      );
    });

    test('documents without the key (4.1.0) read as on', () {
      final json = _template().toJson();
      expect(json, isNot(contains('showOvernightOnFollowingDays')));
      expect(
        EventTemplate.tryFromJson(json)!.showOvernightOnFollowingDays,
        isTrue,
      );
    });
  });

  group('EventTemplate alarm trigger (#776)', () {
    EventDraft alarmDraft({int before = 0, DateTime? customAt}) => EventDraft(
      title: '회의',
      startAt: DateTime(2026, 3, 7, 19),
      endAt: DateTime(2026, 3, 7, 20),
      category: _workout,
      alarmEnabled: true,
      alarmMinutesBefore: before,
      alarmCustomAt: customAt,
    );

    test('"N분 전" is copied into events made from the template', () {
      final template = EventTemplate.fromDraft(
        alarmDraft(before: 10),
        id: 'm',
        name: '회의',
      );
      final draft = template.draftOn(DateTime(2026, 11, 2), _workout);
      expect(draft.alarmEnabled, isTrue);
      expect(draft.alarmMinutesBefore, 10);
      expect(draft.alarmCustomAt, isNull);
      expect(
        draft
            .toEvent(id: 'e', now: DateTime(2026), deviceId: 'd')
            .alarmFireTimes
            .first,
        DateTime(2026, 11, 2, 18, 50),
      );
    });

    test('a custom alarm keeps its wall-clock time and day offset', () {
      final template = EventTemplate.fromDraft(
        alarmDraft(customAt: DateTime(2026, 3, 6, 21, 30)),
        id: 'm',
        name: '회의',
      );
      expect(template.alarmCustomDayOffset, -1);
      expect(template.alarmCustomMinutes, 21 * 60 + 30);
      // Applied across a month end and a DST period: the day before, 21:30.
      final draft = template.draftOn(DateTime(2026, 11, 1), _workout);
      expect(draft.alarmCustomAt, DateTime(2026, 10, 31, 21, 30));
      // Editing the template round-trips the same rule.
      final edited = EventTemplate.fromDraft(draft, id: 'm', name: '회의');
      expect(edited.toJson(), template.toJson());
    });

    test('editing seeds a day on which the custom alarm time exists', () {
      // Run under a DST zone (e.g. TZ=America/New_York) to cover the gap on
      // 2026-03-08; elsewhere the requested day is kept.
      for (final allDay in [false, true]) {
        final template = EventTemplate(
          id: 'g',
          name: '알람',
          title: '알람',
          allDay: allDay,
          startMinutes: 19 * 60,
          endMinutes: 20 * 60,
          categoryId: _workout.id,
          alarmEnabled: true,
          alarmCustomDayOffset: 0,
          alarmCustomMinutes: 2 * 60 + 30,
        );
        final from = DateTime(2026, 3, 8);
        final day = template.representableDayFrom(from);
        final customAt = template.draftOn(day, _workout).alarmCustomAt!;
        expect(customAt.hour * 60 + customAt.minute, 2 * 60 + 30);
        expect(DateTime(customAt.year, customAt.month, customAt.day), day);
        if (!_hasSpringGap) {
          expect(day, from);
        } else {
          expect(day, DateTime(2026, 3, 9));
        }
        final edited = EventTemplate.fromDraft(
          template.draftOn(day, _workout),
          id: 'g',
          name: '알람',
        );
        expect(edited.alarmCustomDayOffset, 0);
        expect(edited.alarmCustomMinutes, 2 * 60 + 30);
      }
    });

    test('json round trip keeps the alarm trigger', () {
      for (final template in [
        EventTemplate.fromDraft(alarmDraft(before: 1440), id: 'a', name: 'a'),
        EventTemplate.fromDraft(
          alarmDraft(customAt: DateTime(2026, 3, 9, 8)),
          id: 'b',
          name: 'b',
        ),
      ]) {
        final restored = EventTemplate.tryFromJson(
          jsonDecode(jsonEncode(template.toJson())),
        )!;
        expect(restored.alarmMinutesBefore, template.alarmMinutesBefore);
        expect(restored.alarmCustomDayOffset, template.alarmCustomDayOffset);
        expect(restored.alarmCustomMinutes, template.alarmCustomMinutes);
      }
    });

    test('documents without the new keys keep ringing at the start', () {
      final legacy = {
        'id': 'old',
        'name': '예전',
        'title': '예전',
        'allDay': false,
        'startMinutes': 9 * 60,
        'endDayOffset': 0,
        'endMinutes': 10 * 60,
        'categoryId': _workout.id,
        'reminderMinutesBeforeList': [10],
        'showDday': false,
        'alarmEnabled': true,
        'allDayAlarmMinutes': 9 * 60,
        'favorite': false,
      };
      final template = EventTemplate.tryFromJson(legacy)!;
      final draft = template.draftOn(DateTime(2026, 11, 2), _workout);
      expect(draft.alarmMinutesBefore, 0);
      expect(draft.alarmCustomAt, isNull);
      // A template without an alarm trigger writes exactly the old keys.
      expect(template.toJson(), legacy);
    });
  });

  group('EventTemplateStore', () {
    late SharedPreferences preferences;
    String? owner;
    late DateTime now;

    EventTemplateStore store() => EventTemplateStore(
      preferences,
      readOwner: () => owner,
      deviceId: () async => 'device-a',
      now: () => now,
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      preferences = await SharedPreferences.getInstance();
      owner = 'Tester@Example.com';
      now = DateTime.utc(2026, 11, 5, 9);
    });

    test(
      'save, reorder and delete persist and mark the bucket pending',
      () async {
        final templates = store();
        await templates.save(_template(id: 'a', name: 'A'));
        await templates.save(_template(id: 'b', name: 'B'));
        expect(templates.templates.map((t) => t.id), ['a', 'b']);
        expect(templates.hasPendingSync, isTrue);

        await templates.reorder(['b', 'a']);
        expect(store().templates.map((t) => t.id), ['b', 'a']);

        await templates.delete('b');
        expect(store().templates.map((t) => t.id), ['a']);
        // The deletion is kept as a register so other devices remove it too.
        final register = templates
            .syncDocument()
            .fields[EventTemplateStore.templateKey('b')]!;
        expect(register.value, isNull);
        expect(register.changedAt, isNotNull);
      },
    );

    test('accounts never see or merge each other\'s templates', () async {
      final templates = store();
      await templates.save(_template(id: 'a'));
      owner = 'other@example.com';
      expect(templates.templates, isEmpty);
      expect(templates.hasPendingSync, isFalse);
      await templates.save(_template(id: 'b'));
      owner = null;
      expect(templates.templates, isEmpty);
      owner = 'tester@example.com';
      expect(templates.templates.map((t) => t.id), ['a']);
    });

    test(
      'remote merge is last-writer-wins and acknowledgement clears pending',
      () async {
        final templates = store();
        await templates.save(_template(id: 'a', name: 'local'));
        final local = templates.syncDocument();
        final remote = const SettingsSyncDocument().withField(
          EventTemplateStore.templateKey('a'),
          SettingsSyncValue(
            _template(id: 'a', name: 'remote').toJson(),
            now.add(const Duration(minutes: 1)),
            'device-b',
          ),
        );
        final merged = local.merge(remote);
        await templates.acknowledgeSyncDocument(merged);
        expect(templates.templates.single.name, 'remote');
        expect(templates.hasPendingSync, isFalse);

        // A newer remote write carrying the alarm trigger keeps it.
        final withAlarm = EventTemplate.tryFromJson({
          ..._template(id: 'a', name: 'remote').toJson(),
          'alarmMinutesBefore': 30,
          'alarmCustomDayOffset': 0,
          'alarmCustomMinutes': 18 * 60,
        })!;
        await templates.mergeSyncDocument(
          merged.withField(
            EventTemplateStore.templateKey('a'),
            SettingsSyncValue(
              withAlarm.toJson(),
              now.add(const Duration(minutes: 2)),
              'device-b',
            ),
          ),
        );
        final stored = store().templates.single;
        expect(stored.alarmMinutesBefore, 30);
        expect(stored.alarmCustomDayOffset, 0);
        expect(stored.alarmCustomMinutes, 18 * 60);

        // An older remote write does not undo a newer local delete.
        now = now.add(const Duration(minutes: 5));
        await templates.delete('a');
        await templates.mergeSyncDocument(merged);
        expect(templates.templates, isEmpty);
        expect(templates.hasPendingSync, isTrue);
      },
    );

    test('unreadable stored data is never overwritten', () async {
      await preferences.setString(EventTemplateStore.storageKey, '{broken');
      final templates = store();
      expect(templates.templates, isEmpty);
      expect(templates.loadError, isFormatException);
      expect(templates.hasPendingSync, isTrue);
      await expectLater(templates.save(_template()), throwsFormatException);
      expect(preferences.getString(EventTemplateStore.storageKey), '{broken');
    });

    test(
      'updating a template does not touch drafts already built from it',
      () async {
        final templates = store();
        await templates.save(_template(id: 'a', name: '운동'));
        final draft = templates.templates.single.draftOn(
          DateTime(2026, 10, 30),
          _workout,
        );
        await templates.save(
          _template(id: 'a', name: '수영', start: 6 * 60, end: 7 * 60),
        );
        await templates.delete('a');
        expect(draft.title, '운동');
        expect(draft.startAt, DateTime(2026, 10, 30, 19));
      },
    );
  });

  group('EventTemplateStore older-client rewrites (#821)', () {
    late SharedPreferences preferences;
    late DateTime now;

    EventTemplateStore store() => EventTemplateStore(
      preferences,
      readOwner: () => 'tester@example.com',
      deviceId: () async => 'device-new',
      now: () => now,
    );

    // Five alarm times and "다음 날에도 표시" off: both unknown to 4.1.0.
    EventTemplate rich({String id = 'rich', String name = '야간 근무'}) =>
        EventTemplate(
          id: id,
          name: name,
          title: '근무',
          startMinutes: 22 * 60,
          endDayOffset: 1,
          endMinutes: 6 * 60,
          categoryId: _workout.id,
          alarmEnabled: true,
          alarmMinutesBeforeList: const [0, 10, 30, 60],
          alarmCustomTimes: const [(dayOffset: -1, minutes: 21 * 60)],
          showOvernightOnFollowingDays: false,
        );

    /// What 4.1.0 writes after editing [template]: only the keys it knows.
    Map<String, Object?> legacyJson(EventTemplate template) => template.toJson()
      ..remove('alarmMinutesBeforeList')
      ..remove('alarmCustomTimes')
      ..remove('showOvernightOnFollowingDays');

    Future<void> remoteWrite(
      EventTemplateStore templates,
      String id,
      Object? value, {
      Duration after = const Duration(minutes: 1),
      String device = 'device-old',
    }) => templates.mergeSyncDocument(
      templates.syncDocument().withField(
        EventTemplateStore.templateKey(id),
        SettingsSyncValue(value, now.add(after), device),
      ),
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      preferences = await SharedPreferences.getInstance();
      now = DateTime.utc(2026, 11, 9, 9);
    });

    test('a 4.1.0 rename keeps the alarms and following-day choice', () async {
      final templates = store();
      await templates.save(rich());
      await templates.save(rich(id: 'other', name: '다른 템플릿'));
      final renamed = legacyJson(rich().copyWith(name: '새 이름'));
      await remoteWrite(templates, 'rich', renamed);

      final byId = {for (final t in store().templates) t.id: t};
      final restored = byId['rich']!;
      expect(restored.name, '새 이름');
      expect(restored.showOvernightOnFollowingDays, isFalse);
      expect(restored.alarmMinutesBeforeList, [0, 10, 30, 60]);
      expect(restored.alarmCustomTimes, [(dayOffset: -1, minutes: 21 * 60)]);
      expect(
        byId['other']!.toJson(),
        rich(id: 'other', name: '다른 템플릿').toJson(),
      );

      // A favorite toggle on 4.1.0 is the same kind of rewrite.
      await remoteWrite(
        templates,
        'rich',
        legacyJson(rich().copyWith(name: '새 이름', favorite: true)),
        after: const Duration(minutes: 2),
      );
      final favorite = store().templates.firstWhere((t) => t.id == 'rich');
      expect(favorite.favorite, isTrue);
      expect(favorite.alarmMinutesBeforeList, hasLength(4));
      expect(favorite.showOvernightOnFollowingDays, isFalse);

      // Saving it again on this version writes every value back out.
      now = now.add(const Duration(minutes: 5));
      await templates.save(favorite.copyWith(name: '최종'));
      final main =
          templates
                  .syncDocument()
                  .fields[EventTemplateStore.templateKey('rich')]!
                  .value
              as Map;
      expect(main['alarmMinutesBeforeList'], [0, 10, 30, 60]);
      expect(main['showOvernightOnFollowingDays'], isFalse);
    });

    test(
      'a 4.1.0 content edit keeps its single representative alarm',
      () async {
        final templates = store();
        await templates.save(rich());
        final edited = legacyJson(
          EventTemplate(
            id: 'rich',
            name: '새 이름',
            title: '근무',
            startMinutes: 22 * 60,
            endDayOffset: 1,
            endMinutes: 6 * 60,
            categoryId: _workout.id,
            alarmEnabled: true,
            alarmMinutesBefore: 15,
          ),
        );
        await remoteWrite(templates, 'rich', edited);
        final result = store().templates.single;
        expect(result.alarmMinutesBeforeList, [15]);
        expect(result.alarmCustomTimes, isEmpty);
        expect(result.showOvernightOnFollowingDays, isTrue);
      },
    );

    test('a same-name single-alarm write is not undone (4.1.1 edit)', () async {
      final templates = store();
      await templates.save(rich());
      // Only the earliest alarm left and the display turned back on, name kept.
      final single = EventTemplate.tryFromJson(legacyJson(rich()))!;
      expect(single.alarmCustomTimes, hasLength(1));
      await remoteWrite(
        templates,
        'rich',
        single.toJson(),
        device: 'device-411',
      );
      final result = store().templates.single;
      expect(result.alarmMinutesBeforeList, isEmpty);
      expect(result.alarmCustomTimes, hasLength(1));
      expect(result.showOvernightOnFollowingDays, isTrue);
    });

    test('a newer edit from this version wins over the kept copy', () async {
      final templates = store();
      await templates.save(rich());
      await remoteWrite(
        templates,
        'rich',
        legacyJson(rich().copyWith(name: 'B')),
      );
      // Another current device turns the display on and keeps two alarms.
      final next = EventTemplate(
        id: 'rich',
        name: 'C',
        title: '근무',
        startMinutes: 22 * 60,
        endDayOffset: 1,
        endMinutes: 6 * 60,
        categoryId: _workout.id,
        alarmEnabled: true,
        alarmMinutesBeforeList: const [0, 30],
      );
      final at = now.add(const Duration(minutes: 3));
      await templates.mergeSyncDocument(
        templates
            .syncDocument()
            .withField(
              EventTemplateStore.templateKey('rich'),
              SettingsSyncValue(next.toJson(), at, 'device-c'),
            )
            .withField(
              EventTemplateStore.fullTemplateKey('rich'),
              SettingsSyncValue(next.toJson(), at, 'device-c'),
            ),
      );
      expect(store().templates.single.toJson(), next.toJson());
    });

    test(
      'a save matching the older rewrite still advances both copies',
      () async {
        final templates = store();
        await templates.save(rich());
        final renamed = legacyJson(rich().copyWith(name: 'B'));
        await remoteWrite(templates, 'rich', renamed);
        // The user keeps only the representative alarm and turns the display
        // on: the main register value is unchanged, the kept copy is not.
        now = now.add(const Duration(minutes: 5));
        await templates.save(EventTemplate.tryFromJson(renamed)!);
        final document = templates.syncDocument();
        final main = document.fields[EventTemplateStore.templateKey('rich')]!;
        final full =
            document.fields[EventTemplateStore.fullTemplateKey('rich')]!;
        expect(main.changedAt, full.changedAt);
        expect(main.deviceId, 'device-new');

        // A delayed 4.1.0 alarm edit from before that save loses to it.
        final delayed = Map<String, Object?>.from(renamed)
          ..['alarmMinutesBefore'] = 45
          ..remove('alarmCustomDayOffset')
          ..remove('alarmCustomMinutes');
        await remoteWrite(
          templates,
          'rich',
          delayed,
          // Between the 4.1.0 rename (+1 min) and this save (+5 min).
          after: const Duration(minutes: -2),
        );
        final result = store().templates.single;
        expect(result.alarmMinutesBefore, isNot(45));
        expect(result.toJson(), EventTemplate.tryFromJson(renamed)!.toJson());
      },
    );

    test('a 4.1.0 delete still deletes', () async {
      final templates = store();
      await templates.save(rich());
      await remoteWrite(templates, 'rich', null);
      expect(store().templates, isEmpty);
    });

    test('this version removes the kept copy with the template', () async {
      final templates = store();
      await templates.save(rich());
      now = now.add(const Duration(minutes: 1));
      await templates.delete('rich');
      expect(
        templates
            .syncDocument()
            .fields[EventTemplateStore.fullTemplateKey('rich')]!
            .value,
        isNull,
      );
    });
  });

  group('EventTemplate several alarm times (#784)', () {
    final source = EventDraft(
      title: '회의',
      startAt: DateTime(2026, 3, 7, 19),
      endAt: DateTime(2026, 3, 7, 20),
      category: _workout,
      alarmEnabled: true,
      alarmMinutesBeforeList: const [0, 30],
      alarmCustomAtList: [DateTime(2026, 3, 6, 21, 30)],
    );

    test('stores, applies and round-trips every trigger', () {
      final template = EventTemplate.fromDraft(source, id: 'm', name: '회의');
      expect(template.alarmMinutesBeforeList, [0, 30]);
      expect(template.alarmCustomTimes, [
        (dayOffset: -1, minutes: 21 * 60 + 30),
      ]);
      // Legacy keys hold the earliest trigger: the day-before custom time.
      final json = template.toJson();
      expect(json['alarmCustomDayOffset'], -1);
      expect(json['alarmCustomMinutes'], 21 * 60 + 30);
      expect(json['alarmMinutesBeforeList'], [0, 30]);
      final restored = EventTemplate.tryFromJson(jsonDecode(jsonEncode(json)))!;
      expect(restored.toJson(), json);

      final draft = restored.draftOn(DateTime(2026, 11, 2), _workout);
      expect(
        draft
            .toEvent(id: 'e', now: DateTime(2026), deviceId: 'd')
            .alarmFireTimes,
        [
          DateTime(2026, 11, 1, 21, 30),
          DateTime(2026, 11, 2, 18, 30),
          DateTime(2026, 11, 2, 19),
        ],
      );
      expect(
        EventTemplate.fromDraft(draft, id: 'm', name: '회의').toJson(),
        json,
      );
    });

    test('older documents and legacy-only edits read as one alarm', () {
      final json = EventTemplate.fromDraft(
        source,
        id: 'm',
        name: '회의',
      ).toJson();
      final older = Map<String, Object?>.from(json)
        ..remove('alarmMinutesBeforeList')
        ..remove('alarmCustomTimes');
      final olderTemplate = EventTemplate.tryFromJson(older)!;
      expect(olderTemplate.alarmCustomTimes, hasLength(1));
      expect(olderTemplate.alarmMinutesBeforeList, isEmpty);

      final edited = Map<String, Object?>.from(json)
        ..remove('alarmCustomDayOffset')
        ..remove('alarmCustomMinutes')
        ..['alarmMinutesBefore'] = 15;
      final editedTemplate = EventTemplate.tryFromJson(edited)!;
      expect(editedTemplate.alarmMinutesBeforeList, [15]);
      expect(editedTemplate.alarmCustomTimes, isEmpty);
      expect(
        editedTemplate.toJson(),
        isNot(contains('alarmMinutesBeforeList')),
      );
    });
  });
}
