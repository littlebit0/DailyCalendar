import 'dart:convert';

import 'package:daily/core/calendar_import/calendar_import_models.dart';
import 'package:daily/core/calendar_import/calendar_import_service.dart';
import 'package:daily/core/calendar_import/google_calendar_source.dart';
import 'package:daily/core/calendar_import/native_calendar_source.dart';
import 'package:daily/core/notifications/notification_service.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/sync_service.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/data/app_database.dart';
import 'package:daily/features/events/data/drift_event_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

ImportableCalendar _calendar(
  String id, [
  CalendarImportProvider provider = CalendarImportProvider.google,
]) => ImportableCalendar(id: id, title: '$id 이름', provider: provider);

final _google = [_calendar('good'), _calendar('bad'), _calendar('empty')];

/// #1357
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsRepository settings;
  late DriftEventRepository repository;
  late _FakeAuth auth;
  late http.Response Function(Uri uri) bad;
  late Object? nativeError;
  late List<String> initialCategories;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'onboardingCompleted': true});
    settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    repository = DriftEventRepository(database);
    auth = _FakeAuth();
    nativeError = null;
    initialCategories = [for (final c in settings.load().categories) c.id];
  });

  CalendarImportService service() => CalendarImportService(
    nativeSource: _NativeSource(() => nativeError),
    googleSource: GoogleCalendarSource(
      authService: auth,
      httpClient: MockClient((request) async {
        final id = request.url.pathSegments[3];
        return switch (id) {
          'bad' => bad(request.url),
          'good' => _events(['good-1']),
          _ => _events(const []),
        };
      }),
    ),
    eventRepository: repository,
    eventCommandService: EventCommandService(
      repository: repository,
      settingsRepository: settings,
      notificationService: _SilentNotificationService(),
      syncService: _SilentSyncService(),
    ),
    settingsRepository: settings,
  );

  Future<List<String>> titles() async =>
      [for (final event in await repository.allEventsForSync()) event.title]
        ..sort();

  List<String> addedCategories() => [
    for (final category in settings.load().categories)
      if (!initialCategories.contains(category.id)) category.label,
  ];

  for (final (label, response, prompts) in [
    ('404', _error(404, 'notFound'), 0),
    ('request limit', _error(403, 'rateLimitExceeded'), 0),
    ('no access', _error(403, 'forbidden'), 0),
    ('missing permission', _error(403, 'insufficientPermissions'), 1),
    ('429', _error(429, 'rateLimitExceeded'), 0),
    ('500', http.Response('oops', 500), 0),
    ('unreadable', http.Response('<html>', 200), 0),
  ]) {
    test('$label: the other calendars are still imported', () async {
      bad = (_) => response;
      final native = _calendar('device', CalendarImportProvider.samsung);
      final result = await service().importCalendars([..._google, native]);

      expect((result.imported, result.failed), (2, 0));
      expect(result.failedCalendars, ['bad 이름']);
      expect(await titles(), ['device-1', 'good-1']);
      // A calendar that was read keeps its category even without events.
      expect(
        addedCategories(),
        unorderedEquals(['good 이름', 'empty 이름', 'device 이름']),
      );
      expect(auth.prompts, prompts);
    });
  }

  test('a calendar read only up to its first page is not saved', () async {
    bad = (uri) => uri.queryParameters.containsKey('pageToken')
        ? http.Response('oops', 500)
        : _events(['bad-1'], nextPageToken: 'next');
    final result = await service().importCalendars(_google);
    expect(result.failedCalendars, ['bad 이름']);
    expect(await titles(), ['good-1']);

    // The next try adds only what was missing.
    bad = (_) => _events(['bad-1']);
    final retry = await service().importCalendars(_google);
    expect((retry.imported, retry.skipped), (1, 1));
    expect(retry.failedCalendars, isEmpty);
    expect(await titles(), ['bad-1', 'good-1']);
  });

  test('a device calendar failure keeps the Google events', () async {
    nativeError = PlatformException(code: 'calendar_permission_denied');
    final native = _calendar('device', CalendarImportProvider.samsung);
    final result = await service().importCalendars([_calendar('good'), native]);
    expect(result.failedCalendars, ['device 이름']);
    expect(await titles(), ['good-1']);
    expect(addedCategories(), ['good 이름']);
  });

  test(
    'when nothing can be read the error is shown and nothing changes',
    () async {
      bad = (_) => _error(404, 'notFound');
      await expectLater(
        service().importCalendars([_calendar('bad')]),
        throwsA(isA<CalendarImportException>()),
      );
      nativeError = PlatformException(code: 'calendar_permission_denied');
      await expectLater(
        service().importCalendars([
          _calendar('bad'),
          _calendar('device', CalendarImportProvider.samsung),
        ]),
        throwsA(isA<PlatformException>()),
      );
      expect(await titles(), isEmpty);
      expect(addedCategories(), isEmpty);
    },
  );
}

http.Response _error(int status, String reason) => http.Response(
  jsonEncode({
    'error': {
      'code': status,
      'errors': [
        {'reason': reason},
      ],
    },
  }),
  status,
);

http.Response _events(List<String> ids, {String? nextPageToken}) =>
    http.Response(
      jsonEncode({
        'nextPageToken': ?nextPageToken,
        'items': [
          for (final id in ids)
            {
              'id': id,
              'summary': id,
              'start': {'dateTime': '2020-11-02T09:00:00Z'},
              'end': {'dateTime': '2020-11-02T10:00:00Z'},
            },
        ],
      }),
      200,
    );

class _FakeAuth extends GoogleDriveAuthService {
  _FakeAuth() : super(useDesktopOAuth: false);

  var prompts = 0;

  @override
  Future<Map<String, String>?> authorizationHeadersForScopes(
    Iterable<String> requestedScopes, {
    bool promptIfNecessary = false,
  }) async {
    if (promptIfNecessary) prompts += 1;
    return const {'Authorization': 'Bearer test-token'};
  }
}

class _NativeSource extends NativeCalendarSource {
  _NativeSource(this.error);

  final Object? Function() error;

  @override
  Future<List<ExternalCalendarEvent>> loadEvents(
    Iterable<ImportableCalendar> calendars,
  ) async {
    final failure = error();
    if (failure != null) throw failure;
    return [
      for (final calendar in calendars)
        ExternalCalendarEvent(
          sourceId: '${calendar.id}-1',
          calendarId: calendar.id,
          provider: calendar.provider,
          title: '${calendar.id}-1',
          startAt: DateTime(2020, 11, 2, 9),
          endAt: DateTime(2020, 11, 2, 10),
          allDay: false,
        ),
    ];
  }
}

class _SilentNotificationService implements NotificationService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _SilentSyncService implements SyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}
