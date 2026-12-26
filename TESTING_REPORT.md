# Amethyst Ecos — Notification and background execution testing report

Date of this pass: 2026-12-25 (environment: Fedora 45 XFCE, Flutter 3.50.3,
Dart 3.14.3, Android SDK 36).

This report lists only what was actually executed and observed in this
environment. A successful build is not reported as a runtime test.

## Commands run

| Check | Result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed .` | Pass |
| `flutter analyze` | Pass, no issues |
| `flutter test` | Pass, full suite + 10 new notification/background tests |
| `flutter build linux --release` | Pass |
| `tool/package_linux.sh` (RPM and DEB) | Pass, new packages written to `dist/1.0.0/linux/` |
| `flutter build apk --release` | Pass (local debug-signed when no release key is configured) |
| Windows build | Not run: no Windows host or Visual Studio toolchain here |

## Automated tests added (`test/notification_background_test.dart`)

Verified by execution:

- Notification engine master switch and per-category filters suppress events
  without changing anything else.
- Unique event keys are delivered once per process; non-unique presence events
  collapse inside their cooldown and repeat after it.
- A denied OS permission still raises the in-app event and skips native
  delivery.
- Native delivery failure retries a bounded number of times.
- Background preference: onboarding choice persists across a restart; existing
  users with no stored choice are asked once; notification settings and
  category switches persist.
- Loopback two-controller test: invitation notification reaches the recipient;
  accepted-invitation notification reaches the inviter; a message notifies the
  receiver and never the sender; with the receiver's table open but the app in
  the background, the message still notifies and stays unread; with
  notifications disabled, the message is still stored with no banner.
- Widget test: an existing user with no saved preference sees **Keep Amethyst
  Ecos Connected** once and reaches the shell after **Not Now**.

## Linux (Fedora 45 XFCE)

Verified in this environment:

- Release bundle starts as a normal user with an isolated home directory.
- Sending the window close request (`wmctrl -c`) hides the window and the
  process stays alive; the network engine logs show the TCP listener and UDP
  discovery still active.
- Starting with `--background` creates no visible window and the process stays
  alive.
- A fresh profile with no stored choice has no `~/.config/autostart` entry.

Not verified interactively in this environment:

- Clicking the tray icon and tray menu items (Open, Exit). The app has no
  input automation tool here, and the tray icon was not confirmed visually.
- Delivery and click routing of a real desktop notification through
  `xfce4-notifyd` triggered by an ecosystem event. The daemon is running, but
  the end-to-end UI click path was not exercised.
- Autostart log-in cycle (writing the file through Settings and logging in
  again).
- File-sharing and device-presence notification display on screen.

## Android

Verified:

- Release APK compiles with the new channels, notification permission status
  and `BackgroundService` foreground service.
- The manifest declares `FOREGROUND_SERVICE`,
  `FOREGROUND_SERVICE_CONNECTED_DEVICE`, `CHANGE_NETWORK_STATE` and
  `CHANGE_WIFI_STATE`.

Not verified:

- Installation or runtime on a physical phone or emulator.
- Permission dialog, channel grouping, notification display, foreground
  service start/stop, battery restriction behaviour, or process survival after
  leaving the app.

## Windows

Not verified in this environment. The runner source now has tray icon
creation, hide-on-close, tray menu Open/status/Exit, balloon notifications and
Registry autostart. It was not compiled here because Visual Studio and the
Windows SDK are not available on Linux. A Windows build and runtime pass
remain required before claiming Windows support for these changes.

## Known operating system limitations

- Notifications are local only. If the app process is stopped, no notification
  can be produced; there is no push or cloud relay by design.
- Android can stop background work for battery management; a force-stop always
  stops the app and its foreground service.
- Android has no automatic startup at boot in this app.
- A Linux desktop without a system tray cannot show the tray icon; closing the
  window still hides it and the process keeps running.
- A Linux desktop without a notification daemon cannot display native
  notifications; in-app banners still work.
- Windows notification display depends on the system notification settings
  for the app.
