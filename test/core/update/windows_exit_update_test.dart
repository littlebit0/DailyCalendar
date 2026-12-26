import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:daily/core/di/app_providers.dart';
import 'package:daily/core/update/app_update_service.dart';
import 'package:daily/core/update/update_required_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// PowerShell runs the real helper script. CI images include it, so a missing
/// one there must fail instead of skipping.
final bool _noPowerShell = () {
  if (Platform.environment['CI'] == 'true') return false;
  try {
    return Process.runSync('pwsh', ['-v']).exitCode != 0;
  } on ProcessException {
    return true;
  }
}();

const _setupBytes = [0x4d, 0x5a, 1, 2, 3];

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('daily-exit-test-');
  });
  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  List<String> folders() => [
    for (final entry in root.listSync())
      if (entry is Directory) entry.uri.pathSegments.reversed.elementAt(1),
  ];

  /// A service whose helper only writes what the Windows helper writes.
  AppUpdateService service(
    String Function() latest, {
    List<Directory>? prepared,
    bool Function()? downloadFails,
  }) => AppUpdateService(
    enabled: true,
    currentVersion: () async => '4.3.1',
    installationEligible: () async => true,
    temporaryRoot: root,
    prepareAfterExit: (installer, _, _) async {
      prepared?.add(installer.parent);
      await File('${installer.parent.path}/in-use').writeAsString('');
      await File('${installer.parent.path}/ready').writeAsString('ready');
    },
    client: MockClient((request) async {
      if (request.url.host != 'api.github.com') {
        if (downloadFails?.call() ?? false) return http.Response('', 503);
        return http.Response.bytes(_setupBytes, 200);
      }
      final name = 'daily-windows-${latest()}-setup.exe';
      return http.Response(
        jsonEncode({
          'tag_name': 'v${latest()}',
          'assets': [
            {
              'name': name,
              'browser_download_url':
                  'https://github.com/littlebit0/DailyCalendar/releases/download/v${latest()}/$name',
              'digest': 'sha256:${sha256.convert(_setupBytes)}',
            },
          ],
        }),
        200,
      );
    }),
  );

  test('restarting without installing keeps one download folder', () async {
    for (var start = 0; start < 4; start++) {
      final updates = service(() => '4.4.0');
      await updates.checkAndInstallIfAvailable();
      expect(updates.preparedVersion.value, '4.4.0');
      expect(folders(), hasLength(1));
    }
    // Also when the update was installed another way in the meantime.
    await service(() => '4.3.1').checkAndInstallIfAvailable();
    expect(folders(), isEmpty);
  });

  test('cleaning up leaves folders that are or may be in use', () async {
    Future<Directory> folder(String name) =>
        Directory('${root.path}/$name').create();
    // A directory in place of the lock file cannot be deleted as a file, like
    // a file that another Windows process holds open.
    final locked = await folder('daily-update-locked');
    await Directory('${locked.path}/in-use').create();
    await File('${locked.path}/setup.exe').writeAsString('x');
    final legacy = await folder('daily-update-legacy');
    await File('${legacy.path}/ready').writeAsString('ready');
    final oldLegacy = await folder('daily-update-old-legacy');
    await File('${oldLegacy.path}/ready').writeAsString('ready');
    await File(
      '${oldLegacy.path}/ready',
    ).setLastModified(DateTime.now().subtract(const Duration(days: 2)));
    await File(
      '${(await folder('daily-update-interrupted')).path}/setup.exe',
    ).writeAsString('x');
    await folder('other');
    await File('${root.path}/daily-update-result.txt').writeAsString('x');

    await removeStaleUpdateFolders(root);

    expect(
      folders(),
      unorderedEquals(['daily-update-locked', 'daily-update-legacy', 'other']),
    );
    expect(File('${locked.path}/setup.exe').existsSync(), isTrue);
    expect(File('${root.path}/daily-update-result.txt').existsSync(), isTrue);
  });

  test('a newer release replaces the version waiting for the exit', () async {
    var latest = '4.4.0';
    var fails = false;
    final prepared = <Directory>[];
    final updates = service(
      () => latest,
      prepared: prepared,
      downloadFails: () => fails,
    );
    await updates.checkAndInstallIfAvailable();
    latest = '4.5.0';
    fails = true;
    await updates.checkAndInstallIfAvailable();
    // 4.4.0 must not install any more, even though 4.5.0 is not ready.
    expect(updates.preparedVersion.value, isNull);
    expect(File('${prepared.single.path}/ready').existsSync(), isFalse);

    fails = false;
    await updates.checkAndInstallIfAvailable();
    expect(updates.preparedVersion.value, '4.5.0');
    expect(prepared, hasLength(2));
    expect(File('${prepared.last.path}/ready').existsSync(), isTrue);
  });

  group('the helper script', () {
    /// Runs the script against a stand-in app process, registry and installer.
    /// Returns the recorded result and whether the installer was started.
    Future<({String result, bool installed})> run({
      String installedVersion = '4.3.1',
      String version = '4.4.0',
      String? applicationPath,
      Future<void> Function(Directory folder)? beforeExit,
      Future<void> Function(Directory folder, File installedVersion)? afterExit,
    }) async {
      final folder = await root.createTemp('daily-update-');
      final setup = File('${folder.path}/setup.exe');
      await setup.writeAsBytes(_setupBytes);
      final registry = File('${root.path}/version');
      await registry.writeAsString(installedVersion);
      final started = File('${root.path}/started');
      if (started.existsSync()) await started.delete();
      final result = File('${root.path}/result.txt');
      final app = await Process.start('sleep', ['60']);
      final script = windowsDeferredInstallScript(
        processId: app.pid,
        version: version,
        applicationPath: applicationPath ?? '/nowhere/DailyCalendar',
        installerPath: setup.path,
        expectedSha256: '${sha256.convert(_setupBytes)}',
        readyPath: '${folder.path}/ready',
        resultPath: result.path,
      );
      final helper = File('${root.path}/helper.ps1');
      await helper.writeAsString('''
function Get-ItemProperty { param(\$LiteralPath)
  [pscustomobject]@{ DisplayVersion = [IO.File]::ReadAllText('${registry.path}') } }
function Start-Process { param(\$FilePath, \$ArgumentList, [switch]\$Wait, [switch]\$PassThru)
  [IO.File]::WriteAllText('${started.path}', \$FilePath)
  [pscustomobject]@{ ExitCode = 0 } }
$script''');
      final process = await Process.start('pwsh', [
        '-NoProfile',
        '-NonInteractive',
        '-File',
        helper.path,
      ]);
      final errors = process.stderr.transform(utf8.decoder).join();
      process.stdout.drain<void>();
      final ready = File('${folder.path}/ready');
      while (!ready.existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(File('${folder.path}/in-use').existsSync(), isTrue);
      await beforeExit?.call(folder);
      app.kill();
      await app.exitCode;
      if (afterExit != null) {
        await afterExit(folder, registry);
      }
      expect(await process.exitCode, 0, reason: await errors);
      expect(folder.existsSync(), isFalse);
      return (
        result: (await result.readAsString()).split(' ').skip(1).join(' '),
        installed: started.existsSync(),
      );
    }

    test('installs a newer version after the exit', () async {
      expect(await run(), (result: 'exit code 0', installed: true));
    });

    test('never installs the same or an older version', () async {
      for (final installed in ['4.4.0', '4.10.0']) {
        expect(await run(installedVersion: installed), (
          result: 'already installed: $installed',
          installed: false,
        ));
      }
    });

    test('installs nothing once a newer version took its place', () async {
      expect(
        await run(
          beforeExit: (folder) => File('${folder.path}/ready').delete(),
        ),
        (result: 'replaced by a newer version', installed: false),
      );
    });

    test('leaves an app that was opened again alone', () async {
      final again = File('${root.path}/DailyCalendar');
      // Not a copy of `sleep`: on newer systems that is one binary for every
      // tool, which exits at once under another name. This waits for input.
      await Process.run('cp', ['/bin/bash', again.path]);
      final running = await Process.start(again.path, ['-c', 'read -r _']);
      try {
        expect(await run(applicationPath: again.path), (
          result: 'the app is running again',
          installed: false,
        ));
      } finally {
        running.kill();
        await running.exitCode;
      }
    });

    test('waits for an installer the person started', () async {
      final setup = await Process.start('pwsh', [
        '-NoProfile',
        '-Command',
        r"$m = [System.Threading.Mutex]::new($false, 'Global\DailyCalendarSetup');"
            r"[Console]::WriteLine('open'); $null = [Console]::ReadLine(); $m.Dispose()",
      ]);
      await setup.stdout
          .transform(utf8.decoder)
          .firstWhere((text) => text.contains('open'));
      expect(
        await run(
          afterExit: (folder, installedVersion) async {
            await Future<void>.delayed(const Duration(seconds: 2));
            expect(folder.existsSync(), isTrue, reason: 'must still wait');
            expect(File('${root.path}/started').existsSync(), isFalse);
            await installedVersion.writeAsString('4.5.0');
            setup.stdin.writeln();
            await setup.exitCode;
          },
        ),
        (result: 'already installed: 4.5.0', installed: false),
      );
    });
  }, skip: _noPowerShell ? 'needs PowerShell (pwsh)' : false);

  group('the update notice', () {
    const channel = MethodChannel('daily/app_exit');
    final calls = <String>[];

    Future<ValueNotifier<String?>> pump(WidgetTester tester) async {
      calls.clear();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final prepared = ValueNotifier<String?>(null);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            requiredUpdateVersionProvider.overrideWithValue(
              ValueNotifier<String?>('4.4.0'),
            ),
            preparedUpdateVersionProvider.overrideWithValue(prepared),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  const TextField(key: ValueKey('draft')),
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () => blockedByRequiredUpdateIn(context),
                      child: const Text('save'),
                    ),
                  ),
                  const Expanded(child: UpdateRequiredView(version: '4.4.0')),
                ],
              ),
            ),
          ),
        ),
      );
      return prepared;
    }

    testWidgets('offers the exit as soon as the update is ready', (
      tester,
    ) async {
      final prepared = await pump(tester);
      expect(find.text('업데이트 받기'), findsOneWidget);
      expect(find.text('종료하고 업데이트'), findsNothing);
      prepared.value = '4.4.0';
      await tester.pump();
      expect(find.text('업데이트 받기'), findsNothing);
      expect(find.textContaining('앱을 종료하면 설치돼요'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('update-required-open')));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(find.byKey(const ValueKey('update-exit-confirm')));
      await tester.pumpAndSettle();
      expect(calls, ['exit']);
    });

    testWidgets('keeps unsaved text until the person decides', (tester) async {
      final prepared = await pump(tester);
      await tester.enterText(find.byKey(const ValueKey('draft')), '회의');
      await tester.tap(find.text('save'));
      await tester.pumpAndSettle();
      // The notice was opened first and the download finished later.
      expect(find.text('업데이트 받기'), findsNWidgets(2));
      prepared.value = '4.4.0';
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('update-notice-open')));
      await tester.pumpAndSettle();
      expect(find.textContaining('저장하지 않은 내용은 사라져요'), findsOneWidget);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('닫기'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text('회의'), findsOneWidget);
    });
  });
}
