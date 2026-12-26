import 'package:daily/core/calendar/event_display_filter.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/event_command_harness.dart';
import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

/// #1579: a category is deleted or renamed on one device while another, which
/// has not received that yet, changes an event of it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final work = EventCategory.custom(label: '업무', colorValue: 0xff335577);
  final start = DateTime(2027, 3, 2, 9);
  late SyncDevice a;
  late SyncDevice b;

  Future<List<EventCategory>> unlisted(SyncDevice device) async =>
      device.commands.unlistedCategories(
        await device.repository.watchCategoryValues().first,
        device.settings.load().categories,
      );

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    final drive = FakeAppDataDrive();
    a = await SyncDevice.create('A', drive, eventsOnly: false);
    b = await SyncDevice.create('B', drive, eventsOnly: false);
    await a.settings.ensureCategory(work);
    await a.commands.save(
      harnessEvent('report', start).copyWith(category: work),
    );
    await settle([a, b]);
    expect(b.settings.load().categories, contains(work));
    expect(await unlisted(b), isEmpty);
  });

  test(
    'a deleted category that kept an event can be hidden and moved',
    () async {
      await a.commands.moveCategoryEvents(work, EventCategory.basic);
      await a.settings.updateLatest(
        (latest) => latest.copyWith(
          categories: [
            for (final item in latest.categories)
              if (item != work) item,
          ],
        ),
      );
      await b.commands.setCompleted(await b.event('report'), true);
      await settle([a, b]);

      for (final device in [a, b]) {
        expect(device.settings.load().categories, isNot(contains(work)));
        final left = await unlisted(device);
        expect(left.map((category) => (category.id, category.label)), [
          (work.id, '업무'),
        ], reason: device.name);
        await device.settings.setCategoryHidden(work.id, true);
        final settings = device.settings.load();
        final event = await device.event('report');
        expect(filterVisibleCalendarEvents([event], settings, ''), isEmpty);
        expect(
          calendarDisplayFilterActive(settings, '', unlisted: left),
          isTrue,
        );
      }

      await a.commands.moveCategoryEvents(work, EventCategory.basic);
      await settle([a, b]);
      for (final device in [a, b]) {
        expect((await device.event('report')).category, EventCategory.basic);
        expect((await device.event('report')).completed, isTrue);
        expect(await unlisted(device), isEmpty);
      }
    },
  );

  test('a renamed category shows its new name everywhere', () async {
    final renamed = work.copyWith(label: '회사');
    await a.settings.updateLatest(
      (latest) => latest.copyWith(
        categories: [
          for (final item in latest.categories) item == work ? renamed : item,
        ],
      ),
    );
    await a.commands.updateCategoryUsage(previous: work, updated: renamed);
    await b.commands.setCompleted(await b.event('report'), true);
    await b.commands.save(harnessEvent('new', start).copyWith(category: work));
    await settle([a, b]);

    for (final device in [a, b]) {
      expect(await unlisted(device), isEmpty, reason: device.name);
      final settings = device.settings.load();
      for (final id in ['report', 'new']) {
        final event = await device.event(id);
        expect(settings.currentCategory(event.category).label, '회사');
        expect(filterVisibleCalendarEvents([event], settings, '회사'), [event]);
        expect(filterVisibleCalendarEvents([event], settings, '업무'), isEmpty);
      }
    }
  });

  test('a category only another account uses is not shown', () async {
    final other = EventCategory.custom(label: '남의 과제', colorValue: 1);
    await a.repository.save(
      harnessEvent('lms:other', start).copyWith(
        category: other,
        lms: LmsEventMetadata(
          schoolId: 'smu',
          ownerId: 'other@example.com',
          lmsUserId: '1',
          courseId: '2',
          courseTitle: 'course',
          activityType: 'assignment',
          activityId: '3',
          sourceUrl: 'https://ecampus.smu.ac.kr/mod/assign/view.php?id=3',
        ),
      ),
    );
    expect(await unlisted(a), isEmpty);
  });
}
