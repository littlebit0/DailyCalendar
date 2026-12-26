import 'package:daily/core/auth/google_account.dart';
import 'package:daily/core/sync/google_drive_auth_service.dart';
import 'package:daily/core/sync/google_drive_sync_service.dart';
import 'package:daily/core/sync/synced_document.dart';
import 'package:daily/features/events/domain/event_category.dart';
import 'package:daily/features/events/domain/event_template.dart';
import 'package:daily/features/imogi/data/imogi_store.dart';
import 'package:daily/features/timetable/domain/timetable_term.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/fake_app_data_drive.dart';
import '../../support/sync_device.dart';

typedef _Document = ({
  String label,
  String conflict,
  SyncedDocumentStore Function(SyncDevice device) store,
  Future<void> Function(SyncDevice device, String name) add,
  Set<String> Function(SyncDevice device) names,
});

final _documents = <String, _Document>{
  timetableDriveFile: (
    label: '시간표',
    conflict: '동시에 변경된 시간표가 있어요. 다시 동기화해 주세요.',
    store: (device) => device.settings.timetableStore,
    add: (device, name) => device.settings.timetableStore.createTerm(
      2026,
      name,
      period: TimetablePeriod(
        start: DateTime(2026, 9),
        end: DateTime(2026, 12, 21),
      ),
    ),
    names: (device) => {
      for (final term in device.settings.timetableStore.terms) term.semester,
    },
  ),
  imogiDriveFile: (
    label: '잊모기',
    conflict: '동시에 변경된 잊모기가 있어요. 다시 동기화해 주세요.',
    store: (device) => device.settings.imogiStore,
    add: (device, name) => device.settings.imogiStore.add(name),
    names: (device) => {
      for (final item in device.settings.imogiStore.items) item.title,
    },
  ),
  templatesDriveFile: (
    label: '일정 템플릿',
    conflict: '동시에 변경된 일정 템플릿이 있어요. 다시 동기화해 주세요.',
    store: (device) => device.settings.eventTemplates,
    add: (device, name) => device.settings.eventTemplates.save(
      EventTemplate(
        id: name,
        name: name,
        title: name,
        startMinutes: 540,
        endMinutes: 600,
        categoryId: EventCategory.basic.id,
      ),
    ),
    names: (device) => {
      for (final item in device.settings.eventTemplates.templates) item.name,
    },
  ),
};

/// #1339: the documents with one Drive file each all follow the same steps.
void main() {
  for (final MapEntry(key: file, value: document) in _documents.entries) {
    group(document.label, () {
      late FakeAppDataDrive drive;
      late SyncDevice phone;
      late SyncDevice pc;

      setUp(() async {
        drive = FakeAppDataDrive();
        phone = await SyncDevice.create('phone', drive, eventsOnly: false);
        pc = await SyncDevice.create('pc', drive, eventsOnly: false);
        await document.add(phone, '1');
        await phone.sync();
        await pc.sync();
        expect(document.names(pc), {'1'});
        drive.writes.clear();
      });

      test('a file changed during an upload is merged, not replaced', () async {
        await document.add(phone, '2');
        await document.add(pc, '여름');
        drive.intercept = (request) async {
          if (request.method == 'PUT') {
            drive.intercept = null;
            await pc.service.syncPendingChangesNow();
          }
          return null;
        };
        await phone.service.syncPendingChangesNow();
        expect(drive.writes, [file, file]);
        expect(document.names(phone), {'1', '2', '여름'});
        await pc.sync();
        expect(document.names(pc), {'1', '2', '여름'});
        expect(await phone.service.hasPendingChanges(), isFalse);
      });

      test('endless conflicts keep the change pending', () async {
        await document.add(phone, '2');
        var attempts = 0;
        drive.intercept = (request) {
          if (request.method != 'PUT') return null;
          attempts++;
          return http.Response('', 412);
        };
        await expectLater(
          phone.service.syncPendingChangesNow(),
          throwsA(
            isA<GoogleDriveSyncException>()
                .having((error) => error.message, 'message', document.conflict)
                .having((error) => error.retryable, 'retryable', isTrue),
          ),
        );
        expect(attempts, 4);
        expect(drive.writes, isEmpty);
        expect(document.store(phone).hasPendingSync, isTrue);
        expect(document.names(phone), {'1', '2'});
      });

      test('a change made during its upload stays pending', () async {
        await document.add(phone, '2');
        drive.intercept = (request) async {
          if (request.method == 'PUT') {
            drive.intercept = null;
            await document.add(phone, '여름');
          }
          return null;
        };
        await expectLater(
          phone.service.syncPendingChangesNow(),
          throwsA(
            isA<GoogleDriveSyncException>().having(
              (error) => error.message,
              'message',
              '아직 동기화되지 않은 ${document.label} 변경이 남아 있어요. 다시 시도해 주세요.',
            ),
          ),
        );
        expect(document.store(phone).hasPendingSync, isTrue);
        await phone.service.syncPendingChangesNow();
        await pc.sync();
        expect(document.names(pc), {'1', '2', '여름'});
      });

      /// Links another account while [device] downloads the document.
      void switchAccountDuringDownload(SyncDevice device) {
        final id = drive.files.entries
            .singleWhere((entry) => entry.value.name == file)
            .key;
        drive.intercept = (request) async {
          if (request.url.path == '/drive/v3/files/$id') {
            drive.intercept = null;
            await device.settings.saveGoogleAccount(
              const GoogleAccount(email: 'b@example.com'),
            );
          }
          return null;
        };
      }

      test('an account change stops an upload before it writes', () async {
        final before = drive.payload(file);
        await document.add(phone, '2');
        switchAccountDuringDownload(phone);
        await expectLater(
          phone.service.syncPendingChangesNow(),
          throwsA(isA<GoogleDriveAuthException>()),
        );
        expect(drive.intercept, isNull);
        expect(drive.writes, isEmpty);
        expect(drive.payload(file), before);
        await phone.settings.saveGoogleAccount(
          const GoogleAccount(email: 'a@example.com'),
        );
        expect(document.store(phone).hasPendingSync, isTrue);
        expect(document.names(phone), {'1', '2'});
      });

      test('an account change stops a download before it is merged', () async {
        await document.add(phone, '2');
        await phone.sync();
        switchAccountDuringDownload(pc);
        await expectLater(
          pc.service.checkForRemoteChangesNow(),
          throwsA(isA<GoogleDriveAuthException>()),
        );
        expect(drive.intercept, isNull);
        expect(document.names(pc), isNot(contains('2')));
        await pc.settings.saveGoogleAccount(
          const GoogleAccount(email: 'a@example.com'),
        );
        expect(document.names(pc), {'1'});
        // The cursor did not move, so the next check reads the file again.
        await pc.service.checkForRemoteChangesNow();
        expect(document.names(pc), {'1', '2'});
      });

      test('only a change that a screen or widget shows counts as '
          'restored', () async {
        await document.add(phone, '2');
        await phone.sync();
        await pc.service.checkForRemoteChangesNow();
        expect(document.names(pc), {'1', '2'});
        expect(
          pc.service.statusNotifier.value.message,
          document.store(pc) is ImogiStore ? '최신 상태' : '다른 기기 변경 복원 완료',
        );
      });
    });
  }
}
