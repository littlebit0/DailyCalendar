# Daily Privacy Policy

Effective date: 2026-12-28

Current app release baseline: `4.3.1`.

Daily is a personal calendar app. This policy explains what data the app uses
and how it is handled.

## Data Stored On Your Device

Daily can be used without signing in. In local mode, calendar events, settings,
notification preferences, and related app data are stored on your device.

## Optional Google Drive Connection And Sync

Google Drive connection is optional. If you connect a Google account for Drive
sync, Daily uses Google Drive AppData to back up and sync app-specific data such
as calendar events, settings, D-day entries, and deletion tombstones.

Daily does not read, modify, or manage your regular Google Drive files. Sync
data is stored in the app-specific Google Drive AppData area.

Deleted event bodies may be compacted after their final planned date has passed.
Minimal event IDs and deletion timestamps remain to prevent stale devices from
restoring deleted events. Existing safety snapshots and Drive revision history
may still retain older content. Undeleted historical events are not purged by
this cleanup.

## Optional Weather And Academic Calendars

Weather display is off by default. You may choose a Korean region manually or
explicitly allow approximate location to select a nearby forecast region.
Daily requests Korea Meteorological Administration forecasts using the region's
grid, not raw device coordinates or account identity. The service receives the
usual network connection information, including the requesting IP address.
Daily does not collect location for analytics or background tracking, and does
not put it in ad requests itself. See "Ads" below for what Google's ads software
processes on its own.
Forecast preferences and bounded caches remain on the device.

University calendar imports request public academic-calendar records from the
selected university's official website. Daily does not send personal schedules
or account credentials to that website. Imported events can be backed up through
the optional Drive connection; subscription preferences remain device-local.

## Optional School LMS Connection

The school LMS connection is optional and requires a Google login in Daily.
You authenticate on your school's official login page. Daily reads course
names and the titles, deadlines, submission status and learning progress of
assignments, quizzes and learning content, and turns them into events.

Daily does not submit assignments, and it does not start or submit quiz
attempts. To read your quiz status, Daily opens quiz pages with your school
login. Your school may record this as you viewing the quiz, which can mark a
quiz as complete if viewing is its completion condition. If an unfinished
attempt is already past its time limit, opening the page may also make the
school process it, for example by submitting it.

On your device only: if you choose "save login for this device", your school
username and password are stored in the operating system's secure storage
(Keychain or Android encrypted storage) and are not synced to other devices.
School session cookies are also kept in secure storage on the device. This
saving is a separate, explicit choice, and Daily's own servers never receive
your school credentials.

Through Google Drive sync (if you use it): events imported from the LMS (with
their source identifiers and completion state), your school user number and
whether the connection is enabled are stored in the Daily AppData area of your
Google account, like other synced data. School passwords, cookies and session
data are never written to Drive.

Disconnecting the school: deletes the saved login and school session on that
device and stops new imports. Events already imported are not deleted and the
school user number stays in settings until you connect again. "Delete saved
login on this device" removes only the saved username and password.

Daily does not currently let you delete an individual LMS event. Events
imported from the LMS are removed only together with all other events on the
device, in Settings:

- "Sign Out" deletes all events and settings on this device. The Daily AppData
  backup in Google Drive stays, so the events return if you sign in again with
  the same Google account.
- "Delete Daily Account" deletes the events and settings on this device and also
  the Daily AppData backup in Google Drive.
- "Reset Local Data" replaces "Delete Daily Account" only while no Google or
  Apple account is linked. It deletes the events and settings on this device.

You can also delete Drive data through your Google account's app data
management. Existing Drive revision history and safety snapshots may retain
older content.

## Optional Friends And Event Sharing

This section applies to app versions that show Friends in Settings. The feature
is off until you press the start button on the Friends screen. If you never do,
nothing described here is sent, except that deleting your Daily account asks the
friend server whether a profile belongs to your Google account.

What Daily's friend server keeps, on Google Cloud:

- Your name, taken from your Google or Apple account. If the account has no
  name, the one you type. Friends, and people you send a request to or receive
  one from, see it.
- One-way hashes of your Google or Apple account ID and of your sign-in session.
  Your email address, Google access token and Apple sign-in token are used only
  to check who you are and are not stored.
- Your friend code, friends and friend requests.
- What you choose to share with each friend: the time of each event and, only if
  you choose them, its title, location, notes and link, together with your
  sharing settings. An event shared as busy is sent without its title. Events
  that you do not share are not sent.
- Counters that limit how often you can send requests and invitations.

Shared events are not end-to-end encrypted: the developer, who runs the server,
could technically read them. Do not share what must stay secret.

A friend's device keeps a copy of what you share so that it can be shown without
a connection. The copy is removed the next time that device connects after you
stop sharing. What a friend has already seen or saved cannot be taken back.

Invitations: whoever opens an invitation you sent becomes your friend without
another confirmation, for 7 days or until you create a new friend code. They see
no events until you choose what to share. If you send it through KakaoTalk or a
messaging app, that service handles the message under its own policy.

How long it is kept, and how to delete it:

- Removing a friend deletes what you shared with each other at once.
  Sharing less deletes what is no longer shared.
- An invitation expires after 7 days and a sign-in session after 90 days without
  use. Identifiers of events that were deleted or are no longer shared, without
  their contents, are kept for at least 60 days so that an old device cannot
  bring them back.
- "Delete friend profile" on the Friends screen, or "Delete Daily Account" in
  Settings, deletes everything above.
- "Sign Out" ends the session on that device and removes what friends share from
  it. Your friend profile and the events you already shared stay on the server
  and visible to your friends, so that you can sign in again. Delete your friend
  profile first if you do not want that.
- If you use Daily only with an Apple account, "Delete Daily Account" can delete
  the friend profile only on a device where you are signed in to Friends. On any
  other device, sign in on the Friends screen first, or contact the address
  below.

The server's own log lines contain no names, codes or event contents. Your
network address is held in memory for up to one minute to limit sign-in
attempts, and Google Cloud may record ordinary network information, such as the
requesting IP address, in its request logs.

## Optional Claude Connector

Daily has a separate connector server that lets Claude, an AI assistant made by
Anthropic, read and change your Daily events. It is used only if you add the
connector in Claude and approve it on Google's sign-in page. The Daily app does
not use this server, and the developer can limit which Google accounts may
connect.

What it accesses: with the Google Drive AppData permission you approve, the
server reads your Daily event files and your category names, and creates,
changes or marks events as deleted when Claude asks it to. It cannot read your
regular Google Drive files. The event details that Claude requests (such as
titles, notes, locations and times) and your category names are sent to Claude,
where Anthropic's own terms and privacy policy apply.

What it keeps, on Google Cloud:

- Your Google refresh token, encrypted, so that Claude can stay connected. It is
  replaced when you connect again. It has no automatic expiry, but it stops
  working when you remove Daily's access in your Google Account.
- Your Google account ID with the connection records that Claude uses. Access
  records work for one hour and renewal records for 30 days. Expired records can
  no longer be used but are not deleted on a schedule.
- The connector registration that Claude creates, which has no personal data.

Event contents are held only in the memory of the running server to answer
faster and are not written to its database. The server's own log lines contain
only the number of files and the time taken. Google Cloud may record ordinary
network information, such as the requesting IP address, in its request logs.

To stop the connector, remove it in Claude and remove Daily's access at
https://myaccount.google.com/connections. Removing Daily's access there can also
disconnect Google Drive sync in the Daily app until you connect again. To have
the stored connection records deleted, contact the address below.

## Data Use

Daily uses your data only to provide app functionality, including calendar
display, reminders and alarms, widgets, calendar import, backup, restore,
cross-device sync, and sharing with the friends you choose.

Daily does not sell personal data and does not use your calendar, account, or
search data for ads or third-party tracking.

## Ads

Version `4.3.1` and earlier show no ads. Later versions can show banner ads on
iPhone, iPad, and Android to people who do not have a Daily subscription. There
are no ads during a subscription or free trial, for existing users who keep ad
removal for free, or on Mac and Windows.

The ads come from Google AdMob. Daily asks only for non-personalized ads, which
are not based on your past behavior. They can use general information such as
your approximate area (for example, your city). Daily does not put events,
notes, search text, your name, email address, or other account information in an
ad request.

To show ads, measure them, and prevent fraud, the Google Mobile Ads software in
the app sends the following to Google by itself:

- your IP address, which Google may use to estimate your general location;
- how you interact with the app and the ads, such as app launches, taps, and
  the ads you have seen;
- diagnostic and performance information, such as crash logs, app launch time,
  and energy usage; and
- device or app identifiers. Daily does not ask for permission to track you on
  iPhone and iPad, so the software cannot read the device's advertising
  identifier there. On Android, Daily removes the permission to read the
  advertising ID.

On iPhone and iPad, Daily turns off the ads software's use of the location
permission you may have given for the weather. Google offers no such setting on
Android: if you allowed your approximate location there for the weather, the ads
software may also use it.

Where the law requires consent, such as in Europe, Google's consent form appears
before the first ad is requested. You can change your choice in Settings >
Privacy & Lock > Ad consent.

Google handles this information under its own
[privacy policy](https://policies.google.com/privacy) and explains its use at
https://policies.google.com/technologies/partner-sites.

## Optional Anonymous Usage Analytics

Anonymous usage analytics is off by default. You may turn it on or off at any
time in Settings > Privacy.

When enabled, Daily may collect screen and calendar-view usage, whether major
features such as event editing, search, filters, widgets, and sync succeed or
fail, categorized error codes, interaction duration, slow-frame counts, app
version, platform, and the operating system major version.

Daily does not include calendar titles, notes, locations, links, search text,
free-form input, names, email addresses, Apple or Google account information,
authentication tokens, precise location, advertising identifiers, or a
persistent device identifier in analytics.

Analytics events use a random session identifier that exists only for the
current app process. Offline events are kept on the device for no more than
seven days and the queue is limited to 200 events. The receiver validates an
allowlist again and stores two things for up to 90 days:

- one record for each analytics event, with the time the server received it, the
  app version, platform, operating-system major version, the event name and its
  allowlisted values (for example which screen was opened, whether it succeeded,
  and how long it took); and
- daily totals calculated from those events.

To avoid counting a repeated delivery twice, it also keeps a hash of each event
identifier for seven days. It does not store session identifiers, the event
identifiers themselves, network addresses, or raw request bodies, and the
records contain no account or device identifier.

## User-Submitted Bug Reports

The in-app bug-report form is available only to users with an active Google
login. When you explicitly submit a report, Daily sends the report text, app
version, build number, platform, operating-system version, and the current
Google access token to Daily's support receiver.

The receiver uses the access token only to request your Google account identity
from Google's OpenID Connect UserInfo service. It requires a verified email
address and does not store or log the access token. Reports are not published.
Before storing, the receiver masks tokens, cookies, passwords, email addresses,
phone numbers, long IDs, URL query strings, home-folder user names and quoted
text in the report, using the same rules as automatic error reports. The masked
report, the app environment and the verified email (kept so the developer can
contact you) are stored privately on Daily's Ubuntu server and deleted after 90
days. The app shows a report ID after submission.

Contact files kept by an earlier version that posted reports as public GitHub
issues are deleted no later than 365 days after they were written.
Bug-report submission is a support feature and is independent of the optional
anonymous analytics setting.

## Automatic Error Reports

Automatic error reports are on by default and can be turned off at any time in
Settings > Privacy > Automatic error reports. Turning them off also deletes
reports still waiting on the device. Debug builds never send them.

When Daily hits an unhandled error, a framework error, or a failed Google Drive
sync, it records the error type, the feature where it happened, the top stack
frames, the error message, how often it happened, the app lifecycle state, app
version and build number, build environment, platform, device type
(mobile/desktop), operating-system version, locale, UTC offset, whether Google
Drive and the LMS are connected, and the time of the last Drive sync. Event
titles, notes, account names, email addresses, school or LMS details, and
calendar content are not collected.

Before a report leaves the device, and again on the receiver, Daily masks access
and refresh tokens, cookies and session IDs, passwords, email addresses, the
user-name part of home-folder paths, URL query strings, UUIDs and long IDs,
phone numbers, and quoted text in error messages.

Reports are sent only while a Google account is signed in to Daily; until then
they wait on the device (at most 20, for at most 7 days). Daily sends the same
error at most once every 6 hours and at most 10 reports a day. The receiver
verifies the Google access token the same way as for bug reports, keeps a hash
of the account ID only for rate limiting, and does not store the token or the
email address. Reports are not published: the receiver stores them privately
on Daily's Ubuntu server, separately from the anonymous analytics records,
grouped per day and per distinct error with occurrence counts and the app and
OS environments seen. Stored reports are kept for no more than 90 days.

## Data Sharing

The Daily app sends calendar data to a Daily server only if you share events with
friends as described above; those friends then receive what you chose. When Google
sync is enabled, data is transmitted to Google Drive AppData through Google
APIs under your Google account. Only if you connect the optional Claude
connector described above does a Daily server read and change those events, and
send the ones Claude requests to Claude. If you explicitly enable anonymous
usage analytics, the allowlisted anonymous events described above are sent to
Daily's analytics receiver. They are not combined with calendar,
account, advertising, or third-party data.

In versions that show ads, Google also receives the information listed under
"Ads".

When you explicitly submit a bug report, Google receives the one-time UserInfo
request needed to verify the signed-in account. The report and the verified
email stay on Daily's support receiver and are not shared with GitHub or any
other third party.

Automatic error reports, described above, are not shared with GitHub or any
other third party; they stay on Daily's server.

## Deleting Data

You can delete local app data from the app's settings. You can also disconnect
or delete Daily's Google Drive AppData through Google account and Drive app data
management options. How to delete what the friend server keeps is described under
"Optional Friends And Event Sharing" above.

Turning anonymous analytics off stops collection and removes analytics waiting
on the device. Settings also provides a separate delete action for queued
analytics. The event records and daily totals already received contain no
account or persistent device identifier, so they cannot be found or deleted as
one specific user's history. They are deleted after 90 days.

To request deletion of a stored bug report and its contact email, contact the
address below and include the report ID shown in the app. Issues created under
the earlier version can still be redacted on request with their GitHub issue
number.

## Contact

For privacy questions or support, contact:

littlebits12n@gmail.com
