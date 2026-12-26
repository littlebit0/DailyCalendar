# Linux Installation and Updates

## Installation

Target: Ubuntu/Debian graphical desktops with APT, systemd, GTK 3, a Secret
Service keyring and a default browser. `.deb` is not a universal Linux format.
amd64 is built on Ubuntu 22.04 (intended for Ubuntu 22.04+/Debian 12+);
arm64 is built on Ubuntu 24.04 (intended for Ubuntu 24.04+/Debian 13+).
Other distributions and headless/WSL installations are not verified targets.

Download the matching architecture from the
[latest release](https://github.com/littlebit0/DailyCalendar/releases/latest),
then install with APT so dependencies are resolved. Replace `VERSION` with the
version in the file name:

```sh
dpkg --print-architecture
sudo apt install ./daily-linux-VERSION-1-amd64.deb
# ARM64 instead:
sudo apt install ./daily-linux-VERSION-1-arm64.deb
```

Only install the file matching the computer's architecture. App files reside
in `/opt/dailycalendar`, the launcher is `/usr/bin/dailycalendar`, and the
application menu name is **Daily**. Installation does not launch the app.

## Automatic Updates

First installation enables `dailycalendar-update.timer`. It checks 15 minutes
after boot, then every 6 hours, with up to 30 minutes of random delay. It
updates Daily and required dependencies, not the entire OS. A package hold is
respected. Network/signature/hash failures keep the existing installation.
Running Daily defers the update; the updater never force-closes it. The launcher
holds a shared runtime lock and the updater takes it exclusively while it replaces
files, protecting against a launch/update race. Starting Daily during that step
waits for the updater to release the lock. Checking the source and downloading
the package do not hold the lock, so Daily starts at once; the updater then
leaves the downloaded package for the next check. Close Daily before a manual
APT upgrade.

```sh
systemctl status dailycalendar-update.timer
journalctl -u dailycalendar-update.service
sudo systemctl start dailycalendar-update.service
sudo systemctl disable --now dailycalendar-update.timer
# Re-enable:
sudo systemctl enable --now dailycalendar-update.timer
```

Upgrades preserve an explicitly disabled timer, source configuration and user
files. Package removal does not delete calendars, settings or credentials.
`apt remove dailycalendar` keeps the source and its public key together for
reinstallation; `apt purge dailycalendar` removes both. Removal stops the update
timer but keeps its enabled/disabled choice, so reinstalling after `apt remove`
starts an enabled timer again; purge drops that choice. Active Daily reminder
timers are disabled on removal without deleting private reminder data.

Installed update configuration:

- `/etc/apt/sources.list.d/dailycalendar.sources`
- `/etc/apt/preferences.d/dailycalendar`
- `/usr/share/keyrings/dailycalendar-archive-keyring.asc`
- `/usr/lib/systemd/system/dailycalendar-update.timer`
- `/usr/lib/dailycalendar/update`

The signed `InRelease` authenticates package indices; SHA-256 checksums in the
indices authenticate downloaded packages. The key is scoped to Daily's source,
not globally trusted. Other package names from this source have negative pin
priority. Initial installation relies on the trusted GitHub download; subsequent
updates use APT signature verification. Never use `trusted=yes` or disable
signature checks to work around errors.

## Platform Scope

- Linux uses the shared calendar and v2 Google Drive per-event layout. Version
  3.5.0 adds unified conflict rules, per-field settings revisions and compact
  deletion records. Update all clients on the same account to 3.5.0; see
  [sync compatibility and verification](SYNC_MERGE_RULES.md).
- Google login uses the existing desktop OAuth loopback flow and the default
  browser. Tokens use Secret Service storage. Automatic sync does not open login.
- Apple login, Siri, Apple widgets, AlarmKit and native biometric/system unlock
  are not Linux features. Daily's own PIN lock remains available.
- Connecting a school LMS is not available: its login page needs a web view that
  `flutter_inappwebview` does not provide on Linux. The LMS settings page says so
  and hides the login controls; a login saved earlier can still be deleted. LMS
  events connected on another device arrive through Google Drive sync.
- Scheduled notifications use `dailycalendar-reminders.timer` in the logged-in
  user's systemd session. The app enables it during notification initialization.
  It checks every 30 seconds, including after Daily closes. Desktop Do Not
  Disturb still applies. This is not a wake-from-sleep alarm or exact-second timer.
- Private reminder records live in `$XDG_DATA_HOME/dailycalendar/reminders`
  (default `~/.local/share/dailycalendar/reminders`). Calendar content is passed
  over stdin, never command-line arguments. Missed reminders older than five
  minutes expire rather than producing a burst of old notifications.
- Real desktop UI, Google sign-in and notification delivery are separate from
  package/CI verification and must be reported independently.

## Maintainer Releases

`release-linux.yml` builds release bundles for amd64/arm64, derives native ABI
dependencies and creates `.deb` packages. Both builds must succeed before it
publishes Linux assets to the existing product release and signed archive.
Apple, Android and Windows assets are not replaced.

`release-installers.yml` first calls the Linux workflow with `stage_only: true`
and collects all platform installers into a draft. Only after the complete
product release is published does the Linux workflow advance the APT channel.
The Linux app therefore reads the channel's `Packages` index, not the GitHub
release, to decide when an update is required. An index that `InRelease` does
not list yet does not count.

The archive lives in the `linux-apt` **prerelease**, which does not become the
latest product release. Published product releases trigger the workflow. For
releases created by `GITHUB_TOKEN`, which do not trigger further release events,
dispatch the Linux workflow explicitly with the matching tag and revision.
Publishing stops unless the newest `Platform Builds` run of the tag's commit
succeeded; a `stage_only` run only builds and skips that check.
The checkout's `pubspec.yaml` must match that tag.

Debian versions progress as `3.5.0-1`, `3.5.0-2`, then `3.5.1-1`. The suffix is
the Linux package revision, not a Daily display-version change. Published `.deb`
files are immutable: increment the revision for a rebuild. Old packages remain
available. GitHub asset replacement is not atomic; an in-flight APT hash mismatch
fails closed and retries later. The signed manifest is uploaded last.

GitHub encrypted secrets: `LINUX_APT_SIGNING_KEY` and the existing desktop build
configuration `GOOGLE_DESKTOP_CLIENT_SECRET` (not confidential once shipped; see
`docs/GOOGLE_DRIVE_SYNC_SETUP.md`). Public archive fingerprint:
`1C86509FAC07FB37DA9F0B6EE52E84ACEAE49AD4`.
Keep the private key outside git and back it up securely. Do not regenerate it
for each release; rotation requires a trust transition through the old key.

The isolated CI test checks signed install/upgrade, tampered-signature rejection,
running-app deferral, package holds, disabled-timer preservation, binary identity
and user-file preservation. It does not launch Daily or touch a developer's apps.

## Verification Record (2026-09-16)

- Product tag `v3.5.0`, source `cf9607781995e87f595321f41902f85631450479`.
- [Complete product build](https://github.com/littlebit0/DailyCalendar/actions/runs/35096496706)
  staged both Linux installers with Apple, Android and Windows before publication.
  All seven product installers passed downloaded SHA-256 and version checks.
- [Signed APT publication](https://github.com/littlebit0/DailyCalendar/actions/runs/35097289398)
  passed both builds, 548 Flutter tests (one existing skip), 11 Linux Python
  tests and the amd64 signed installation/update test. Public InRelease signature
  verification and APT downloads of both 3.5.0-1 packages matched their build.
- APT is a separate rebuild of the same source; existing versioned-release
  installers are not replaced. APT hashes:
  amd64 `a2a1f63edaa6c9b89e45fbfe77ade5f2c9d574b38858834400a33096372c2ef5`;
  arm64 `143fed688eb009d459f8c74aadabdf75be99398ba1e93290242208e8f8d93a6a`.
  Product-release hashes are in its `SHA256SUMS` asset.
- No app launch or real desktop/auth/notification test. ARM64 installation and
  Debian-specific execution remain unverified beyond build/download checks.

## Previous Verification (2026-09-11)

- Source: `46dfcb81451bb02f8612cce5e9c25aad10037526`.
- [Release workflow](https://github.com/littlebit0/DailyCalendar/actions/runs/34595769597):
  amd64 and arm64 Release builds, packaging and publication succeeded.
- 372 Flutter tests passed (1 existing skip); 11 Linux Python tests passed.
- amd64 APT integration passed: bad signature rejection, running-app lock,
  package hold, masked/disabled timer preservation, real package upgrade,
  installed binary equality, removal/purge and SQLite file preservation.
- Public signed APT indices and downloads of both architectures passed; their
  SHA-256 values matched the built installers and local downloaded copies.
- amd64: 11,718,576 bytes;
  `0c6bdbcaa92fa359ec0d34245ca306fd6b967a3f4e4dcfcf961eaa9f6d1e30f1`.
- arm64: 10,884,868 bytes;
  `b338d7ba3dcd3cd712e594ab5fefb6fbc2b4009f0ca92e4741a94cc73f9fe4a4`.
- No app launch, real desktop UI/auth/notification test or developer-device
  installation was performed. ARM64 installation/upgrade execution and Debian
  distro-specific execution remain unverified (build/download checks passed).

References: [Flutter Linux](https://docs.flutter.dev/platform-integration/linux/building),
[APT sources](https://manpages.debian.org/testing/apt/sources.list.5.en.html),
[APT verification](https://manpages.debian.org/testing/apt/apt-secure.8.en.html).
