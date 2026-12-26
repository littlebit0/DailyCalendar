import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/widgets/calendar_widget_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:daily/features/events/data/owner_scoped_event_repository.dart';
import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/domain/recurrence_rule.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _owner = 'student@example.com';
const _category = EventCategory(id: 'work', label: 'Work', colorValue: 1);
const _hidden = EventCategory(id: 'secret', label: 'Secret', colorValue: 2);

CalendarEvent _event(
  String id,
  DateTime start, {
  EventCategory category = _category,
  bool showDday = false,
  RecurrenceRule recurrence = const RecurrenceRule(),
}) => CalendarEvent(
  id: id,
  title: id,
  startAt: start,
  endAt: start.add(const Duration(hours: 1)),
  allDay: false,
  category: category,
  colorValue: category.colorValue,
  showDday: showDday,
  recurrence: recurrence,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

LmsEventMetadata _lms(String owner, String id) => LmsEventMetadata(
  schoolId: 'smu',
  ownerId: owner,
  lmsUserId: '1',
  courseId: '2',
  courseTitle: 'course',
  activityType: 'assignment',
  activityId: id,
  sourceUrl: 'https://ecampus.smu.ac.kr/mod/assign/view.php?id=$id',
);

/// Counts the reads of every stored event.
class _Repository extends DriftEventRepository {
  _Repository(super.database);
  var fullReads = 0;

  @override
  Future<List<CalendarEvent>> allEventsForSync() {
    fullReads++;
    return super.allEventsForSync();
  }
}

/// The same rows without the widget query, as before #1574.
class _FullRead extends Fake implements EventRepository {
  _FullRead(this.delegate);
  final EventRepository delegate;

  @override
  Future<List<CalendarEvent>> eventsInRange(DateTime from, DateTime to) =>
      delegate.eventsInRange(from, to);
  @override
  Future<List<CalendarEvent>> allEventsForSync() => delegate.allEventsForSync();
}

/// #1574: a widget refresh reads the D-day and LMS events, not every event.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 9, 26, 12);

  setUpAll(initializeDateFormatting);

  test('the widget query gives the same payload with fewer rows', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveGoogleAccount(const GoogleAccount(email: _owner));
    final loaded = settings.load();
    await settings.save(
      loaded.copyWith(
        categories: [...loaded.categories, _category, _hidden],
        hiddenCategoryIds: [_hidden.id],
      ),
    );
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = _Repository(database);
    await repository.saveAllAtomically([
      _event('today', now),
      for (var day = 1; day <= 300; day++)
        _event('past $day', DateTime(2025, 1, day)),
      _event('dday', DateTime(2027), showDday: true),
      _event(
        'yearly dday',
        DateTime(2020, 12, 25),
        showDday: true,
        recurrence: const RecurrenceRule(frequency: RecurrenceFrequency.yearly),
      ),
      _event('hidden dday', DateTime(2027), category: _hidden, showDday: true),
      _event(
        'deleted dday',
        DateTime(2027),
        showDday: true,
      ).copyWith(deletedAt: now),
      _event('lms:mine', now).copyWith(lms: _lms(_owner, '1')),
      _event('lms:past', DateTime(2025)).copyWith(lms: _lms(_owner, '2')),
      _event(
        'lms:deleted',
        now,
      ).copyWith(lms: _lms(_owner, '3'), deletedAt: now),
      _event(
        'lms:other',
        now,
        showDday: true,
      ).copyWith(lms: _lms('other@example.com', '4')),
    ]);

    const channel = MethodChannel('daily/widget_event_query_test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Object? sent;
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent = call.arguments;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    String? owner() => settings.dailyAccount()?.googleAccount?.email;
    Future<Map<Object?, Object?>> payload(EventRepository source) async {
      final service = CalendarWidgetService(
        eventRepository: OwnerScopedEventRepository(source, owner),
        settingsRepository: settings,
        targetPlatform: TargetPlatform.macOS,
        channel: channel,
        isEventVisible: (event) => event.isVisibleToOwner(owner()),
      );
      await service.refresh(now: now);
      service.dispose();
      return Map.of(sent! as Map);
    }

    final before = await payload(_FullRead(repository));
    expect(repository.fullReads, 1);
    final after = await payload(repository);
    expect(repository.fullReads, 1);
    expect(after, before);

    expect((after['lmsVisibility'] as Map)['eventIds'], [
      'lms:mine',
      'lms:past',
    ]);
    final text = '$after';
    expect(text, contains('yearly dday'));
    expect(text, isNot(contains('lms:other')));
    expect(text, isNot(contains('hidden dday')));
    expect(
      {for (final event in await repository.widgetEvents()) event.id},
      {
        'dday',
        'yearly dday',
        'hidden dday',
        'lms:mine',
        'lms:past',
        'lms:other',
      },
    );
  });
}
