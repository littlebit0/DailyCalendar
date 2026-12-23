import 'package:daily/features/events/domain/calendar_event.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/frequent_places.dart';
import 'package:daily/features/events/presentation/frequent_places_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late FrequentPlaces store;
  final now = DateTime(2026, 9, 16);
  CalendarEvent event(String id, String place, {bool deleted = false}) =>
      CalendarEvent(
        id: id,
        title: id,
        startAt: now,
        endAt: now.add(const Duration(hours: 1)),
        allDay: false,
        category: EventCategory.values.first,
        colorValue: 0xff123456,
        createdAt: now,
        updatedAt: now,
        location: place,
        deletedAt: deleted ? now : null,
      );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = FrequentPlaces(await SharedPreferences.getInstance());
  });
  test(
    'pins first, frequency next, normalize whitespace, exclude deletions',
    () async {
      await store.update(pinned: [' Home ', 'Home']);
      expect(
        store.recommend([
          event('1', 'Office'),
          event('2', ' Office '),
          event('3', 'Cafe'),
          event('4', 'Deleted', deleted: true),
        ]),
        ['Home', 'Office', 'Cafe'],
      );
    },
  );
  test(
    'disable automation retains pins; hidden recommendations stay hidden',
    () async {
      await store.update(pinned: ['Home'], hidden: ['Office']);
      expect(store.recommend([event('1', 'Office')]), ['Home']);
      await store.update(automatic: false);
      expect(store.recommend([event('2', 'Cafe')]), ['Home']);
      await store.clear();
      expect(store.pinned, isEmpty);
    },
  );
  test('duplicate recurring source does not multiply recommendation count', () {
    expect(
      store.recommend([
        event('1', 'Office'),
        event('1', 'Office'),
        event('2', 'Cafe'),
        event('3', 'Cafe'),
      ]).first,
      'Cafe',
    );
  });
  testWidgets('tap recommendation fills field without editing saved events', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final saved = event('1', 'Office');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FrequentPlacesField(
            store: store,
            loadEvents: () async => [saved],
            controller: controller,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Office'));
    expect(controller.text, 'Office');
    expect(saved.location, 'Office');
    expect(tester.testTextInput.isVisible, isFalse);
  });

  test('remove unpins and stops recommending; events keep location (#1298)', () async {
    final saved = event('1', 'Office');
    await store.update(pinned: ['Home', 'Office']);
    await store.remove(' Office ');
    await store.remove('Home');
    expect(store.pinned, isEmpty);
    expect(store.recommend([saved, event('2', 'Cafe')]), ['Cafe']);
    expect(saved.location, 'Office');
    // Survives a reload of the stored settings.
    final reloaded = FrequentPlaces(await SharedPreferences.getInstance());
    expect(reloaded.recommend([saved]), isEmpty);
    // Restoring brings the automatic recommendation back.
    await reloaded.update(hidden: []);
    expect(reloaded.recommend([saved]), ['Office']);
  });

  test('failed remove keeps the previous list (#1298)', () async {
    final failing = _FailingPreferences(await SharedPreferences.getInstance());
    final places = FrequentPlaces(failing);
    await places.update(pinned: ['Home']);
    failing.fail = true;
    await expectLater(places.remove('Home'), throwsStateError);
    expect(places.pinned, ['Home']);
    expect(places.hidden, isEmpty);
    expect(places.recommend([event('1', 'Office')]), ['Home', 'Office']);
  });

  Future<void> pumpField(
    WidgetTester tester,
    FrequentPlaces places,
    List<CalendarEvent> events,
    TextEditingController controller,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FrequentPlacesField(
            store: places,
            loadEvents: () async => events,
            controller: controller,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('chip delete button removes the place, chip tap still fills (#1298)', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await store.update(pinned: ['Home']);
    final saved = event('1', 'Office');
    await pumpField(tester, store, [saved, event('2', 'Cafe')], controller);
    await tester.tap(find.text('Cafe'));
    expect(controller.text, 'Cafe');
    await tester.tap(find.byTooltip('Office 삭제'));
    await tester.pumpAndSettle();
    expect(find.text('Office'), findsNothing);
    await tester.tap(find.byTooltip('Home 삭제'));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsNothing);
    expect(store.pinned, isEmpty);
    expect(saved.location, 'Office');
    expect(controller.text, 'Cafe');

    // The manager sheet no longer lists it and can bring it back.
    await tester.tap(find.byTooltip('장소 관리'));
    await tester.pumpAndSettle();
    expect(find.text('Office'), findsNothing);
    await tester.tap(find.text('삭제한 장소 다시 표시'));
    await tester.pumpAndSettle();
    expect(find.text('Office'), findsWidgets);
  });

  testWidgets('failed chip delete keeps the chip and says so (#1298)', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final failing = _FailingPreferences(await SharedPreferences.getInstance())
      ..fail = true;
    await pumpField(
      tester,
      FrequentPlaces(failing),
      [event('1', 'Office')],
      controller,
    );
    await tester.tap(find.byTooltip('Office 삭제'));
    await tester.pumpAndSettle();
    expect(find.text('Office'), findsOneWidget);
    expect(find.text('장소를 삭제하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
  });

  test('one recommendation reads the settings once (#190)', () async {
    final counting = _CountingPreferences(await SharedPreferences.getInstance());
    final places = FrequentPlaces(counting);
    await places.update(pinned: ['Home'], hidden: ['Gym']);
    counting.reads = 0;
    final events = [
      for (var i = 0; i < 200; i++) event('$i', i.isEven ? 'Office' : 'Gym'),
    ];
    expect(places.recommend(events), ['Home', 'Office']);
    expect(counting.reads, 1);
    // A hidden or pinned change is seen by the very next call.
    await places.update(hidden: []);
    expect(places.recommend(events), ['Home', 'Gym', 'Office']);
  });
}

class _CountingPreferences implements SharedPreferences {
  _CountingPreferences(this._delegate);
  final SharedPreferences _delegate;
  var reads = 0;

  @override
  String? getString(String key) {
    reads++;
    return _delegate.getString(key);
  }

  @override
  Future<bool> setString(String key, String value) =>
      _delegate.setString(key, value);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Mirrors a failed disk write: the real cache takes the value, the save fails.
class _FailingPreferences implements SharedPreferences {
  _FailingPreferences(this._delegate);
  final SharedPreferences _delegate;
  var fail = false;

  @override
  String? getString(String key) => _delegate.getString(key);

  @override
  Future<bool> setString(String key, String value) async {
    final saved = await _delegate.setString(key, value);
    return saved && !fail;
  }

  @override
  Future<bool> remove(String key) async {
    final removed = await _delegate.remove(key);
    return removed && !fail;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
