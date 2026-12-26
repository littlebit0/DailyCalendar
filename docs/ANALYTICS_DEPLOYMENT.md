# Analytics And Bug Report Deployment

Daily ships a first-party, aggregate-only analytics receiver. It is optional;
without `DAILY_ANALYTICS_ENDPOINT`, the app sends no analytics network request.

## Ubuntu Receiver

The Ubuntu receiver uses only the Python standard library. Copy
`tool/analytics_receiver.py` to the host and run:

```bash
DAILY_ANALYTICS_BIND=127.0.0.1 \
DAILY_ANALYTICS_PORT=8787 \
DAILY_ANALYTICS_DATA_DIR=/var/lib/daily-analytics \
python3 tool/analytics_receiver.py
```

For a per-user systemd deployment, install `deploy/daily-analytics.service`
under `~/.config/systemd/user/`, enable it with `systemctl --user enable --now
daily-analytics`, and enable lingering for that service account so the receiver
starts after a reboot without an interactive login.

Run it under a dedicated unprivileged system user. Put an HTTPS reverse proxy
in front of `127.0.0.1:8787`, disable request-body and access logging for the
ingestion path, and expose only:

- `POST /v1/events`
- `POST /v1/bug-reports`
- `POST /v1/error-reports`
- `GET /health`

The receiver limits a request to 64 KiB and 25 events, applies an in-memory
per-address rate limit, revalidates the allowlist, and never logs request
bodies. Counters and delivery dedupe hashes (SHA-256 of the event ID only) are
kept in `analytics-state.sqlite` and updated in one transaction per request.
The readable report `analytics-YYYY-MM-DD.json` is rebuilt from the day's
counters. Counters and day files expire after 90 days and dedupe hashes after
seven days: with every accepted batch, at start and every 6 hours, so they also
expire when no event arrives.
Earlier `analytics-*.json` / `dedupe-*.json` files are imported once on the
first request after the upgrade.

### Per-item files

Each newly counted analytics event also gets its own file in
`analytics-events/`, and each error report that adds occurrences gets one in
`error-report-events/`. Names are `YYYY-MM-DD_HHMMSS.json` in UTC (a second
file in the same second gets `_2`, `_3`...); add 9 hours for Korean time. A
file holds the server receive time, build/platform/OS major and the event
attributes (or the masked report); never the event ID, session ID or account.
Retried or duplicate deliveries create no second file. The day files and
`*.sqlite` state stay as they were. Per-item files are kept 90 days: at start
and every 6 hours the receiver deletes files whose name date (UTC) is more
than 90 days old (`DAILY_ANALYTICS_EVENT_RETENTION_DAYS` changes the number).
Names that are not a date are kept. The log shows only the number deleted. **Deploy order: receiver first, then the app** (an older
receiver rejects batches with fields it does not know).

## Authenticated Bug Reports

The bug-report endpoint is separate from anonymous analytics. It runs only when
the user explicitly submits the in-app form and is available only while Daily
has an active Google session.

The app sends its Google bearer token to `/v1/bug-reports`. The receiver uses it
once with Google's OpenID Connect UserInfo endpoint, requires a verified email,
and never writes the bearer token to disk or logs. Reports are not published
and no GitHub credential is used: the receiver masks the report text with the
same rules as automatic error reports and stores it privately, like the error
reports, in separate files of the same data directory:
`bug-reports-state.sqlite` (one row per report: report ID, receive time, masked
title/description/steps/expected/actual, app version, build, platform, OS and
the verified contact email) and the readable day copy
`bug-reports-YYYY-MM-DD.json` (UTC day of receipt). Both are `0600` in a `0700`
directory and expire after 90 days. The app shows the report ID instead of an
issue link. Each Google identity is limited to five accepted reports per hour;
a retry with the same `Idempotency-Key` returns the same report ID.

Files written by the earlier GitHub-issue version
(`bug-report-contacts/`, `bug-report-requests/`) are no longer created; the
receiver keeps deleting them on their original 365-day schedule. The former
`~/.config/daily/bug-report.env` (`DAILY_GITHUB_TOKEN`) is no longer read and
can be deleted on the host, and the token revoked.

## App Build

Use the public HTTPS ingestion URL only in a release build:

```bash
./tool/flutter.sh build ipa --release \
  --dart-define=DAILY_ANALYTICS_ENDPOINT=https://analytics.example.com/v1/events \
  --dart-define=DAILY_BUG_REPORT_ENDPOINT=https://analytics.example.com/v1/bug-reports
```

Use the same `--dart-define` for the macOS build. A missing endpoint is a valid
privacy-safe configuration: consent can still be disabled or cleared, and no
network transmission occurs.

## Current Production Receiver

- Public endpoint: `https://littlebit.tail6514a4.ts.net/v1/events`
- Bug-report endpoint: `https://littlebit.tail6514a4.ts.net/v1/bug-reports`
- Error-report endpoint: `https://littlebit.tail6514a4.ts.net/v1/error-reports`
- Health endpoint: `https://littlebit.tail6514a4.ts.net/health`
- Ubuntu service: `daily-analytics.service` (user systemd service)
- Receiver source: `~/.local/lib/daily-analytics/analytics_receiver.py`
- Aggregate storage: `/mnt/storage/daily-analytics` (HDD)
- Public HTTPS: Tailscale Funnel to `127.0.0.1:8787`

The `3.3.1` iOS and macOS App Store artifacts in
`dist/transporter-upload/3.3.1` include this endpoint. Collection remains off
until the user explicitly enables anonymous usage analytics in Daily.

## Verification

1. Leave `익명 사용성 분석 허용` off and verify that no ingestion request is
   received.
2. Turn it on and use calendar views, event editing, search, filters, and manual
   sync.
3. Verify the receiver aggregate contains only allowlisted enums and numeric
   measurements.
4. Confirm that no aggregate or dedupe file contains a session ID, event ID,
   account, calendar content, search text, token, or network address.
5. Disconnect the receiver, create events, and verify calendar and Drive sync
   still succeed while the bounded analytics queue waits independently.
6. Turn analytics off or use `분석 데이터 삭제` and verify the local queue is
   removed.
7. With a Google-signed-in test account, submit a bug report and verify that the
   app shows a report ID and that no GitHub issue is created.
8. Confirm that `bug-reports-YYYY-MM-DD.json` is mode `0600`, contains that report
   ID, the masked text and the verified email, and never contains the bearer
   token.

Automated coverage for these boundaries is in:

- `test/core/analytics/privacy_analytics_service_test.dart`
- `test/core/analytics/app_events_example_test.dart`: writes down everything the
  app can send; `test/tool/analytics_receiver_test.py` reads the same file
- `test/core/support/bug_report_service_test.dart`
- `test/tool/analytics_receiver_test.py`

## Test app version separation

Packages ending in `.test` retain their actual installed version and report
`appVersion` as `<version>-test` (for example, `4.0.0-test`). Production packages
continue reporting the numeric version. The app and the receiver accept
only this optional suffix and aggregate the two versions separately. The app's
settings label identifies a test version without changing its bundle identity,
version number, analytics consent, or user data.

Update the deployed Python receiver before installing an app that sends the test
suffix. Existing records without the suffix cannot be retroactively classified
as production or test.

## Reading durations (#151)

Durations are capped at 120000 ms. Apps that send `durationTruncated: true` ran
longer than the cap; a record with `durationMs` 120000 and no flag is exactly
120 s **only if it came from an app that already sends the flag**. Records from
older apps (and everything collected before this change) cannot tell exact 120 s
from longer, so treat their 120000 values as "at least 120 s" and do not average
them as true durations. `durationTruncated` is optional and only ever `true`; the
receiver must be deployed before the app that sends it, or the batch is rejected.

`durationTruncated: true` is only valid together with `durationMs` 120000 (the cap),
in both receivers. `phase` on `event_save_*` is optional so that apps released before
it existed (which send neither field) are still accepted when the receiver is
deployed first.

## Frame health (#150)

`frame_summary` replaces per-batch `slow_interaction_detected`/`frame_batch` records
for new apps (old records stay valid). Each event covers one window of foreground
frames (up to 3600 frames or 10 minutes, or earlier at `flush`/refresh-rate change):
`frameCount`, `slowFrameCount`, the longest frame `durationMs`, `refreshRateHz` and
`buildMode`. A frame is slow when its total span exceeds **two display periods at the
actual refresh rate**, so `slowFrameCount / frameCount` is comparable across 60, 120
and 144 Hz screens. Frames while the app is not resumed are not counted. `debug` and
`profile` windows should be excluded from release-quality statistics. Synthetic
`FrameTiming` tests verify the rule; real jank on devices needs a profile/release
measurement. Deploy the receiver before the app, as for every new event name.

## Startup (#149)

`app_load_completed` is unchanged: it ends when the data migration finishes (measured
from the bootstrap widget) and says nothing about the calendar being visible. Two new
`startup_milestone` events, each sent once per process, measure from the start of the
Dart `main`, whose first statement starts the clock (OS process launch and native splash time are not included):
`firstCalendarFrame` (first frame after the calendar page itself mounts, so the loading and announcement screens in front of it are not mistaken for it; a start that is hidden behind the app lock records no `firstCalendarFrame`, because the time would include entering the PIN) and
`localCalendarReady` (the month, week and day providers have loaded the local
events; external sync, LMS and Drive do not delay it, and local-only and Apple-only users, who skip the startup sync, report it too). A failed local load sends no
`localCalendarReady`. Earlier `app_load_completed` records keep their meaning.
Deploy the receiver before the app.

## Sync attempts (#152)

Every `sync_started` now ends in exactly one terminal event while the app keeps
running: `sync_succeeded`, `sync_failed` (failed or canceled), or the new
`sync_abandoned` (`reason: sessionChanged`, the account or session changed under the
sync). `sync_abandoned` is not a failure of the sync and must not be counted in a
failure rate. Automatic retries carry an optional `attempt` (2-6); the first attempt
has none, so `sync_started` without `attempt` counts logical syncs and the rest are
retries of them. No attempt identifier or other linking value is sent.

A started sync with no terminal event in the same period is **unknown**, not failed:
it may be still running, cut off by the app being closed, or lost with the pending
queue (200 events / 7 days) or an unreachable receiver. Compute
`unknown = started - (succeeded + failed + abandoned)` over a window that excludes
the most recent minutes, and never treat it as a failure. Deploy the receiver first.

## Sync stage times (#787)

`sync_succeeded` and `sync_failed` may carry `backupMs`, `changesMs`, `downloadMs`
and `applyMs`: the time one run spent uploading local changes, reading the Drive
change feed (or start token), downloading Drive files, and merging them into local
data. Only stages the run entered are sent. Each is an integer 0-120000 ms, capped
without a separate flag. Older apps send none of them, and the receiver must accept
both shapes. They carry no file names, counts or other content.

## Feature usage (#153)

`feature_used` records only the features below, so **a missing record is never
evidence of zero use**. The event's `outcome` means:

| feature | measured | `succeeded` | `canceled` | `failed` |
|---|---|---|---|---|
| `search` | search panel opened | panel opened (not a search result) | - | - |
| `filter` | filter sheet closed | at least one filter changed (query, hidden categories, holidays, D-day only) | closed with no net change | - |
| `widget` | queued widget Todo actions handled by the app | the app acknowledged at least one queued action: it was applied, **or dropped** because its event or recurring occurrence no longer exists (so this overstates completion changes) | - | - |
| `calendarImport` | an import run from the import page | the run finished without error | - | the run threw |
| `map` | **not measured**: the native chooser reports "handled" for both opening a map and dismissing the dialog | - | - | - |
| `siri` | **not measured**: Siri intents run in the OS/extension without the Dart app | - | - | - |

Search text, imported event content, locations and Siri phrases are never recorded.
Records written before this change used `succeeded` for every filter-sheet close;
that older meaning is not reinterpreted. Receivers need no change (existing enums).

## LMS login (#259)

`lms_login` records one login outcome as fixed codes only: `method` (`manual` = the
official login screen, including its own automatic completion check; `automatic` =
the stored account), `stage` (`credentials`, `prepare`, `authentication`, `session`),
`result` (`succeeded`, `failed`, `skipped`, `canceled`), plus `cause` (required for
`failed`; the `LmsLoginFailure` codes, `unknown` when unsure) or `skipReason`
(required for `skipped`: `noCredentials`, `paused`, `attemptLimit`). Skips and
cancellations are never failures. A skipped automatic login is reported once per
account/school/reason per process. Nothing else is collected: no account, ID, name,
cookie, token, URL, form value, page content or exception/platform message ever
enters the event, the queue or the server files; the app maps errors to the fixed
codes at the source and both validators reject any other value. Drive sync failures
stay in `sync_failed`. `cause` such as `timedOut` or `authenticationUnconfirmed` does
not mean the password is wrong; only `credentialsRejected` reports the school's own
wrong-credentials message. Deploy the receiver before the app.

#1254 adds `method` `sync`, the `sync*` stages and the finer `cause` codes listed in
`docs/LMS_FAILURE_CAUSES.md`; a receiver that does not know them rejects the whole
batch, so **deploy the receiver allow-list first and release the app afterwards**.

## Automatic Error Reports

`POST /v1/error-reports` takes the app's sanitized error reports. It verifies
the Google access token like `/v1/bug-reports` (the account is hashed for rate
limiting only and never stored), masks the text again, rejects debug builds,
limits each account to 30 requests an hour and stores at most 200 distinct
errors a day. Nothing is published and no GitHub token is used.

Storage follows the analytics receiver, in the same data directory but in
separate files: `error-reports-state.sqlite` keeps one row per UTC day and
fingerprint (severity, feature, error type, masked message and top stack
frames, first/last occurrence, occurrence count) and one row per build/OS
environment under it; `error-reports-YYYY-MM-DD.json` is the readable copy of
that day, rewritten after each accepted report. Both are 0600 and deleted after
90 days. Delivery IDs (the app's `Idempotency-Key`) are kept 7 days so a retry
after a lost response adds only new occurrences. Override the app endpoint with
`--dart-define=DAILY_ERROR_REPORT_ENDPOINT=...`.

### From stored reports to GitHub issues

The receiver never creates issues. The intended flow is:

1. The app sends masked error reports to `/v1/error-reports`.
2. The receiver writes `/mnt/storage/daily-analytics/error-reports-YYYY-MM-DD.json`
   on the Ubuntu host (UTC day, same directory as `analytics-YYYY-MM-DD.json`).
3. Claude reads that file, checks the reports (real bug or noise, already filed,
   anything left unmasked) and writes the GitHub issue with the user.

Reading follows the analytics reports: there is no download endpoint, and as
of 2026-10-13 Claude had no SSH access to the host. The user copies the file
(for example `scp <host>:/mnt/storage/daily-analytics/error-reports-2026-11-07.json .`)
or pastes its contents, and Claude reads that copy.

Each day file is enough on its own to write an issue:

```json
{
  "schemaVersion": 1,
  "day": "2026-11-07",
  "reports": [
    {
      "fingerprint": "0123456789abcdef",
      "severity": "fatal",
      "feature": "drive_sync",
      "errorType": "StateError",
      "message": "Bad state: ... (masked)",
      "stackTrace": "#0 ... (top 15 frames, masked)",
      "firstOccurredAt": "2026-11-07T00:00:00.000Z",
      "lastOccurredAt": "2026-11-07T00:01:00.000Z",
      "lifecycle": "resumed",
      "occurrences": 3,
      "environments": [
        {
          "version": "6.1.0", "buildNumber": "100", "environment": "production",
          "platform": "macOS", "deviceType": "desktop", "osVersion": "Version 27.2",
          "locale": "ko-KR", "timeZone": "UTC+09:00",
          "driveLinked": true, "lmsConnected": false, "lastDriveSyncAt": null,
          "occurrences": 3
        }
      ]
    }
  ]
}
```

The same fingerprint on several days means the same bug kept happening; search
open issues for the fingerprint before filing a new one, and put the
fingerprint in the issue body.

Deploying a receiver change: copy `tool/analytics_receiver.py` to
`~/.local/lib/daily-analytics/` on the Ubuntu host and run
`systemctl --user restart daily-analytics.service`.

### Schema changes: deploy the receiver first

The receiver validates every event in a batch and answers
`400 {"error":"invalid_schema"}` for the whole batch when one event carries an
attribute it does not know (for example the `backupMs`, `changesMs`,
`downloadMs` and `applyMs` sync stage times from #792 against the v4.1.0
receiver, #818). Since #818 the app splits a rejected batch and resends the
halves, so only the events the receiver actually refuses are dropped. Events
with the new attribute are still lost until the receiver accepts them.

Before publishing an app build that adds an analytics event or attribute:

1. Deploy `tool/analytics_receiver.py` from the release commit as described above.
2. On the Ubuntu host, confirm the deployed copy matches the repository:
   `sha256sum ~/.local/lib/daily-analytics/analytics_receiver.py` against
   `shasum -a 256 tool/analytics_receiver.py` at the release commit.
3. Run `python3 -m unittest discover -s test/tool -p "*receiver_test.py"` from
   the repository root; it includes a batch mixing the new attribute with older events.
4. After the release, check that the day's aggregate counts both the new event
   and ordinary events such as `screen_view`.
