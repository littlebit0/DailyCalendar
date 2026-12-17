import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/lms/lms_controller.dart';
import 'package:daily/core/lms/lms_models.dart';
import 'package:daily/core/lms/lms_sync_service.dart';
import 'package:daily/core/lms/lms_web_session.dart';
import 'package:daily/core/settings/settings_repository.dart';
import 'package:daily/features/events/application/event_command_service.dart';
import 'package:daily/features/events/domain/event_repository.dart';
import 'package:daily/features/events/presentation/lms_event_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repository extends Fake implements EventRepository {}

class _Commands extends Fake implements EventCommandService {}

class _NoSession extends LmsWebSession {
  _NoSession(String owner, String school)
    : super(ownerId: owner, schoolId: school);
}

LmsEventMetadata _lecture() => LmsEventMetadata(
  schoolId: 'smu',
  ownerId: 'student@example.com',
  lmsUserId: '70001',
  courseId: '1',
  courseTitle: '강좌',
  activityType: 'lecture',
  activityId: '10',
  sourceUrl: 'https://example.com/mod/vod/view.php?id=10',
  dueAt: DateTime.utc(2026, 10, 20),
  learnedSeconds: 317,
  requiredLearningSeconds: 3000,
);

LmsEventMetadata _assignment() => LmsEventMetadata(
  schoolId: 'smu',
  ownerId: 'student@example.com',
  lmsUserId: '70001',
  courseId: '1',
  courseTitle: '강좌',
  activityType: 'assignment',
  activityId: '11',
  sourceUrl: 'https://example.com/mod/assign/view.php?id=11',
  dueAt: DateTime.utc(2026, 10, 20),
  submissionStatus: '미제출',
);

String _shortTime(DateTime value) =>
    DateFormat.Md('ko').add_Hm().format(value.toLocal());

void main() {
  setUpAll(initializeDateFormatting);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<LmsController> pump(
    WidgetTester tester,
    LmsEventMetadata metadata,
    LmsSyncResult? result, {
    bool compact = false,
  }) async {
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    final controller = LmsController(
      settings: settings,
      repository: _Repository(),
      commands: _Commands(),
      createSession: (owner, school) => _NoSession(owner, school),
    );
    controller.sync.lastResult = result;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          lmsControllerProvider.overrideWith((ref) => controller),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: LmsEventStatus(metadata: metadata, compact: compact),
          ),
        ),
      ),
    );
    return controller;
  }

  Future<void> stamp(
    WidgetTester tester,
    LmsController controller,
    LmsEventMetadata metadata,
    DateTime confirmed,
    DateTime syncSuccess,
  ) async {
    final settings = SettingsRepository(
      preferences: await SharedPreferences.getInstance(),
    );
    await settings.saveLmsLearningCheckedAt(
      {LmsSyncService.eventId(metadata): confirmed},
      ownerId: metadata.ownerId,
      schoolId: metadata.schoolId,
      lmsUserId: metadata.lmsUserId,
    );
    controller.sync.lastSuccess = syncSuccess;
  }

  testWidgets('detail shows an assignment on one line', (tester) async {
    final controller = await pump(tester, _assignment(), null);
    controller.sync.lastSuccess = DateTime.utc(2026, 12, 11, 5, 30);
    controller.sync.notifyListeners();
    await tester.pump();
    expect(
      find.text(
        '과제 · 미제출 · 최근 확인: ${_shortTime(DateTime.utc(2026, 12, 11, 5, 30))}',
      ),
      findsOneWidget,
    );
    final text = tester.widget<Text>(find.textContaining('과제 ·'));
    expect(text.maxLines, 1);
    // The full course name stays in the detail view (#1276).
    expect(find.text('강좌'), findsOneWidget);
  });

  testWidgets('quick view shows only the kind and submission status', (
    tester,
  ) async {
    final controller = await pump(tester, _assignment(), null, compact: true);
    controller.sync.lastSuccess = DateTime.utc(2026, 12, 11, 5, 30);
    controller.sync.notifyListeners();
    await tester.pump();
    expect(find.text('과제 · 미제출'), findsOneWidget);
    expect(find.text('강좌'), findsNothing);
  });

  testWidgets(
    'a lecture shows progress and learning time; quick view progress only',
    (tester) async {
      final lecture = LmsEventMetadata.fromJson({
        ..._lecture().toJson(),
        'progressPercent': 72,
        'learnedSeconds': 1500,
      });
      await pump(tester, lecture, null);
      expect(find.text('강의 · 72% · 25분/50분'), findsOneWidget);
      await pump(tester, lecture, null, compact: true);
      expect(find.text('강의 · 72%'), findsOneWidget);
    },
  );

  testWidgets(
    'a lecture without progress keeps its learning time in quick view',
    (tester) async {
      await pump(tester, _lecture(), null, compact: true);
      expect(find.text('강의 · 5분/50분'), findsOneWidget);
    },
  );

  testWidgets('empty values leave only the kind', (tester) async {
    await pump(
      tester,
      LmsEventMetadata.fromJson({
        ..._assignment().toJson(),
        'activityType': 'quiz',
        'submissionStatus': null,
      }),
      null,
    );
    expect(find.text('퀴즈'), findsOneWidget);
  });

  testWidgets('screen readers hear the full status', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, _lecture(), null, compact: true);
    expect(
      find.bySemanticsLabel('LMS · 강의, 학습 시간: 5분 17초 / 출석에 필요한 시간: 50분 0초'),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets(
    'an older lecture shows its own confirmation time, no extra note',
    (tester) async {
      final lecture = _lecture();
      final controller = await pump(tester, lecture, null);
      await stamp(
        tester,
        controller,
        lecture,
        DateTime.utc(2026, 10, 1, 12),
        DateTime.utc(2026, 10, 5, 12),
      );
      controller.sync.notifyListeners();
      await tester.pump();
      expect(
        find.text(
          '강의 · 5분/50분 · 최근 확인: ${_shortTime(DateTime.utc(2026, 10, 1, 12))}',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('일부 학습 정보'), findsNothing);
    },
  );
}
