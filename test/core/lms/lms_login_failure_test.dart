import 'dart:async';
import 'dart:io';

import 'package:daily/core/analytics/product_analytics.dart';
import 'package:daily/core/lms/lms_web_session.dart';
import 'package:daily/core/localization/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'login errors expose fixed causes and never arbitrary exception details',
    () {
      expect(
        LmsLoginFailure.fromError(const SocketException('secret-cookie')),
        LmsLoginFailure.network,
      );
      expect(
        LmsLoginFailure.fromError(TimeoutException('private-id')),
        LmsLoginFailure.timedOut,
      );
      expect(
        LmsLoginFailure.fromError(
          const HandshakeException('secret-certificate'),
        ),
        LmsLoginFailure.certificate,
      );
      expect(
        LmsLoginFailure.fromError(
          const LmsWebSessionException(LmsWebSessionError.secureStorage),
        ),
        LmsLoginFailure.secureStorage,
      );
      for (final type in [
        WebResourceErrorType.SERVER_CERTIFICATE_UNTRUSTED,
        WebResourceErrorType.FAILED_SSL_HANDSHAKE,
      ]) {
        expect(
          LmsLoginFailure.fromError(
            WebResourceError(type: type, description: 'private-school-error'),
          ),
          LmsLoginFailure.certificate,
        );
      }
      expect(
        LmsLoginFailure.fromError(
          WebResourceError(
            type: WebResourceErrorType.TIMEOUT,
            description: 'private-url',
          ),
        ),
        LmsLoginFailure.timedOut,
      );
      expect(
        LmsLoginFailure.fromError(StateError('private-password')).message,
        isNot(contains('private-password')),
      );
      expect(
        LmsLoginFailure.fromError(
          const LmsWebSessionException(
            LmsWebSessionError.authenticationRequired,
          ),
        ),
        LmsLoginFailure.authenticationUnconfirmed,
      );
      expect(
        LmsLoginFailure.fromSchoolCode('private-server-text'),
        LmsLoginFailure.unsupportedForm,
      );
    },
  );

  test(
    'all safe reasons are localized in every supported non-Korean locale',
    () {
      for (final locale in [
        const Locale('en'),
        const Locale('ja'),
        const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      ]) {
        final l10n = AppLocalizations(locale);
        for (final failure in LmsLoginFailure.values) {
          expect(
            l10n.text(failure.message),
            isNot(failure.message),
            reason: '${locale.languageCode}/${failure.name}',
          );
        }
      }
    },
  );

  group('failure points stay distinct (#1254)', () {
    test('the app, the analytics values and the receiver list agree', () {
      final names = LmsLoginFailure.values.map((value) => value.name).toSet();
      expect(names, analyticsLmsCauseValues);
      final receiver = File('tool/analytics_receiver.py').readAsStringSync();
      final block = RegExp(
        r'"lmsCause": \{(.*?)\},',
        dotAll: true,
      ).firstMatch(receiver)!.group(1)!;
      final allowed = RegExp(
        r'"(\w+)"',
      ).allMatches(block).map((m) => m.group(1)!).toSet();
      expect(allowed, names);
    });

    test('no session error code reaches unknown', () {
      for (final code in LmsWebSessionError.values) {
        expect(
          LmsLoginFailure.fromError(LmsWebSessionException(code)),
          isNot(LmsLoginFailure.unknown),
          reason: code.name,
        );
      }
    });

    test('an exact failure point wins over the coarse code', () {
      for (final failure in LmsLoginFailure.values) {
        expect(
          LmsLoginFailure.fromError(
            LmsWebSessionException(
              LmsWebSessionError.invalidResponse,
              failure: failure,
            ),
          ),
          failure,
        );
      }
    });

    test('codes that used to merge are thrown with their own point', () {
      final source = File(
        'lib/core/lms/lms_web_session.dart',
      ).readAsStringSync();
      final merged = RegExp(
        r'LmsWebSessionError\.(authenticationRequired|unsupported|'
        r'disallowedRequest|viewUnavailable|viewMismatch|viewAmbiguous|'
        r'invalidResponse)',
      );
      final throwSites = RegExp(
        r'LmsWebSessionException\(([^;]*?)\)(?:;|,\n)',
        dotAll: true,
      ).allMatches(source);
      final bare = [
        for (final site in throwSites)
          if (merged.hasMatch(site.group(1)!) &&
              !site.group(1)!.contains('failure:'))
            site.group(1)!.replaceAll(RegExp(r'\s+'), ' '),
      ];
      expect(bare, isEmpty);
    });

    test('sync errors map to a fixed cause, never unknown', () {
      expect(
        LmsLoginFailure.fromSyncError(
          const LmsWebSessionException(
            LmsWebSessionError.authenticationRequired,
            failure: LmsLoginFailure.readRedirect,
          ),
        ),
        LmsLoginFailure.readRedirect,
      );
      expect(
        LmsLoginFailure.fromSyncError(StateError('school text')),
        LmsLoginFailure.parsedLoginForm,
      );
    });
  });
}
