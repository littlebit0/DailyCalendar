# Privacy, Security, and Consent Notes

Current release baseline: `3.3.1`.

This document is the pre-release checklist for Daily's current data handling.
It is not legal advice; it is the engineering baseline that should be reviewed
before public distribution.

## Data Stored Locally

- Calendar events: title, dates, times, all-day flag, recurrence, category,
  memo, location, URL, optional weather note, reminders, D-day display flag,
  sync metadata, and soft-delete timestamps.
- Unreleased timetable work (#74/#75): an offline cache of course titles,
  professors, meeting days/times and classrooms, notes, colors, lecture modes,
  session exceptions, source IDs, academic terms/date periods, timetable names, and sync
  metadata/deletion records. These fields also sync when Google Drive is linked.
- App settings: reminder defaults, week start day, lunar-date display, category
  definitions, D-day reminder offsets, onboarding completion, default calendar
  view, calendar filters, calendar display preferences, and AI feature toggles.
- Unreleased academic profile: stable university and campus IDs, school/campus
  names and degree group selected by the user. The linked Google account's
  AppData settings document stores this profile; the device keeps an offline
  cache. Login offers selection or Later, and account settings allow editing.
  Switching or unlinking Google accounts retains each inactive academic profile
  and its pending field revision in a local account-scoped cache. Reconnecting
  that account restores it; another account cannot upload it. Explicit local
  data reset removes the inactive caches too.
  Daily does not infer school membership from an email address or collect a
  university password, student number, department or enrollment history.
  Public university-directory and course data are bundled from documented
  official sources. Directory search is local and sends no search text to a
  school or third-party search service.
- App lock PIN, when enabled, is stored locally through platform secure storage
  and is not included in Google Drive sync files.
- Linked Apple and Google account metadata is stored locally in secure app
  preferences to restore the user's chosen sign-in state. Daily does not yet
  operate a backend account-linking service.
- The in-app AI and voice input is gone (#1344). A Gemini API key that an
  earlier version stored is deleted from secure storage at the first start.

## Anonymous Usage Analytics

- Default state: disabled. Consent is a device-local setting and is not synced
  through Google Drive.
- Allowed data: screen/feature enum, success state, categorized error code,
  bounded duration and slow-frame count, app version, platform, OS major.
- Forbidden data: calendar content, search/free text, account metadata, tokens,
  precise location, advertising IDs, persistent user or device IDs.
- Identity boundary: the session UUID is memory-only. Queued event UUIDs exist
  only for delivery deduplication and are removed after transmission.
- Local retention: maximum 200 events and seven days. Disabling collection or
  selecting delete removes the queue immediately.
- Network isolation: analytics errors are swallowed outside the calendar and
  Drive synchronization paths. Analytics never changes an event or sync result.
- Server boundary: the receiver repeats strict schema validation, stores daily
  aggregate groups for 90 days, and never persists request bodies, session IDs,
  event IDs, accounts, or network addresses. Dedupe hashes expire after seven
  days. Since issue 1253 it also writes one file per accepted event holding the
  server receive time (to the second), build, platform, OS major and the
  allowlisted attributes. These files are deleted after 90 days.
- Transport: production builds must set an HTTPS `DAILY_ANALYTICS_ENDPOINT`.
  HTTP is accepted only for localhost debug tests.

See [Anonymous Analytics Deployment](ANALYTICS_DEPLOYMENT.md) for server and
release configuration.

## Authenticated Bug Reports

- Availability: only while a verified Google account is actively signed in.
- Explicit action: no report is sent until the user reviews and submits the
  in-app form.
- Collected data: the user-entered report, app version/build, platform, OS
  version, and verified Google email address.
- Token boundary: the Google bearer token is used only against Google's UserInfo
  endpoint and is never persisted or logged.
- Public/private boundary: reports are never published and no GitHub issue is
  created. The receiver masks the report text and stores it privately with the
  verified contact email (`bug-reports-state.sqlite` and
  `bug-reports-YYYY-MM-DD.json`). The app shows a report ID.
- Server storage: directory mode `0700`, file mode `0600`, and 90 days on
  `/mnt/storage/daily-analytics`. Files left by the earlier GitHub-issue version
  are only deleted, on their original 365-day schedule.
- Analytics per-item files (`analytics-events/`, `error-report-events/`) are
  kept 90 days by the date in the file name (UTC), then deleted automatically.
- Abuse control: each verified Google subject is limited to five reports per
  hour. No GitHub credential is used.

## Friends And Event Sharing (#76)

- Availability: only in builds with `DAILY_FRIENDS_ENDPOINT`, and only after the
  user presses the start button on the Friends screen.
- Server: `social-server/` with Firestore collections `social_*`. What is kept
  and for how long is in `social-server/README.md` and the privacy policy. Change
  the policy together with the server.
- The app works out what each friend may see. What is not shared is never sent,
  and the server refuses fields that the sharing settings hide.
- Received events are shown only on the friend's page. They stay out of the
  user's calendar, the event database and Drive, in
  `friend_calendars.json`, and are deleted with the friend session.
- Logout ends the session and keeps the server profile; the dialog says so.
  Withdrawal deletes the server profile before the accounts are removed.
- There is no reporting or blocking (the user's decision, 2026-12-28): people can
  only see what a friend chose to share, and removing a friend ends it. App Store
  Review Guideline 1.2 asks apps with user-generated content for both, so review
  may ask for them.

Before distributing a build with the endpoint, declare in App Store Connect, as
linked to the user, not used for tracking, and for `App Functionality`:

- `Contact Info > Name`
- `Identifiers > User ID`
- `User Content > Other User Content` (shared events)

Declare the same in Google Play's Data safety form (name, user IDs, calendar
events) and give an account-deletion URL.

## Ads

- Ads are in the code but hidden from everyone (`adsAllowedProvider` is false).
  Version `4.3.1` does not contain them.
- Platforms: AdMob banners on iOS, iPadOS and Android. None on macOS, Windows
  or Linux.
- Requests: always `nonPersonalizedAds: true`. No calendar content, search text
  or account data is passed (`lib/features/ads/google_banner.dart`).
- Android: the manifest removes `AD_ID`, `ACCESS_ADSERVICES_AD_ID` and
  `ACCESS_ADSERVICES_TOPICS`, which the ads library adds.
- iOS: `AppDelegate` turns off `coarseLocationCollectionEnabled`. There is no
  App Tracking Transparency prompt, so the IDFA is not available.
- Android location: treat the library as using the approximate location given for
  the weather. Its 9.0.0 release notes (2016) say it fills in the location for
  apps with the permission, no later note takes that back, and Google documents
  no setting to turn it off (#1940). Daily never asks for precise location.
- Store answers for the first version with ads:
  [App Store](STORE_SUBMISSION.md#광고가-들어간-버전의-앱-개인정보-답변-초안),
  [Google Play](GOOGLE_PLAY_SUBMISSION.md#광고가-들어간-버전의-play-console-답변-초안).

## App Store Connect Update For Analytics

Before distributing a build with a configured analytics endpoint:

- Do not mark this data as used to track you. Daily does not combine it across
  apps or websites, and it contains no advertising identifiers.
- Declare `Usage Data > Product Interaction` as collected for `Analytics`.
- Mark it as not linked to the user's identity.
- For this analytics data, do not select advertising, marketing,
  personalization, or third-party tracking purposes. The ads library's data is
  declared separately; see "Ads" above.
- Keep the privacy-policy URL pointing to the policy that contains the optional
  analytics section above.

For a build that includes authenticated bug reporting, also declare:

- `Contact Info > Email Address` as collected, linked to the user, and used for
  `App Functionality`/customer support.
- User-entered bug-report text under the applicable `User Content` support
  category, linked to the user and used only for app functionality/support.
- Do not mark either category as tracking or advertising data.

## Google Drive Sync

- Sync uses the Google Drive `appDataFolder` scope:
  `https://www.googleapis.com/auth/drive.appdata`.
- The app stores private v2 JSON files in the user's app data folder:
  `daily-sync-v2-event-{eventId}.json` for each event and
  `daily-sync-v2-settings.json` for non-secret app settings.
- `daily-sync-v2-timetable.json` stores the timetable fields listed above,
  including user-entered course notes.
- Sync files do not include the local app lock PIN.
- The app does not request access to the user's visible Drive files.
- Google Drive AppData sync files are not yet end-to-end encrypted. Treat that
  as a blocker before storing highly sensitive content.

## User Consent Text Needed Before Public Release

Use this wording as the basis for the OAuth consent screen and store listing:

```text
Daily stores your calendar events and app settings on your device. If you sign
in with Google, Daily saves private app-data files in your Google Drive app
data folder so your devices can restore and sync your data. Daily does not
read, list, or modify your visible Google Drive files.
```

Required public links before production OAuth release:

- Privacy policy URL
- Support email
- App homepage or support page
- Data deletion instructions

## Data Deletion

Users must be able to:

- Delete local events from the app.
- Log out from Settings, which returns the app to the welcome flow.
- Use the in-app membership withdrawal action, which deletes the Google Drive
  app-data backup when available, clears local events/settings, signs out, and
  returns to the welcome flow.
- Delete the app's Google Drive app-data files from their Google account if
  manual removal is needed.

## Security Hardening Still Needed

- Add optional encryption for Google Drive AppData sync files.
- Continue release-device testing of PIN, biometric, and system authentication
  unlock paths on iOS and macOS.
- Re-test with a fresh Google account after publishing the OAuth app to
  production.

## Korea Holiday Source

Korean public holidays and substitute holiday rules are based on the current
`관공서의 공휴일에 관한 규정` in the National Law Information Center:

- https://law.go.kr/LSW/lsLinkCommonInfo.do?chrClsCd=010202&lsJoLnkSeq=1018770085
- https://law.go.kr/LSW/lsLinkCommonInfo.do?chrClsCd=010202&lsJoLnkSeq=1027161473
