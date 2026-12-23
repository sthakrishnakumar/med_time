# MedTime

Standalone offline Flutter app for household medicine reminders. MedTime stores the household in a private Sembast database unless you choose to export a copy. There is no account, server, remote backup or network permission required for normal use. Removing the app can delete the schedule and history. The database is protected by the device sandbox and is not separately encrypted.

## Backup and restore

Open **Profiles → Backup & restore**. Choose **Export backup** and select a private destination in the system file picker. The unencrypted MedTime JSON file contains every profile, active and paused medicine, schedule, instruction, and saved dose record, including snoozes. Anyone with the file can read those details. Choose local storage to keep it on this device. A cloud provider selected in the picker may upload the file.

Choose **Import backup** to select a MedTime JSON file up to 16 MiB. Check the creation time and counts against the current household. **Replace all data** replaces the entire local household, including history. Export the current household first if you want to keep it. Cancelling or selecting a malformed or unsupported file leaves existing data intact.

The same version 1 format works on Android and iOS. Times follow the local clock. Restoring rebuilds the alarm queue from the imported schedule. Device permissions do not transfer. Open the bell icon to review permissions and test a reminder on the receiving device.

## Development

Built with Flutter 3.44.1 and Dart 3.12.1. Use the committed pubspec.lock for reproducible builds. Flutter localizations pins intl to 0.20.2 with this SDK. Run flutter pub outdated before changing versions.

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

Use flutter build apk --debug for a sideloadable Android test build. Use flutter build ios --simulator --debug for Apple Silicon. Xcode 27 requires an iOS 15 deployment target. The debug simulator configuration selects arm64 to keep Flutter's framework preparation step on a single architecture. A physical iOS build needs your own signing team and bundle identifier. Release signing and store submission are outside this prototype.

Regenerate launcher icons from the vector mark with flutter test tool/launcher.dart. Capture the empty and populated dashboard in build/ with flutter test --dart-define=MEDTIME_FONTS=<Flutter SDK>/bin/cache/artifacts/material_fonts test/widget_test.dart, using your local SDK path.

## How the code fits together

- lib/domain.dart contains calendar recurrence, stable dose identity and notification projection. A two-day gap after Monday skips Tuesday and Wednesday. Weekly follows the selected weekday. Monthly rules can clamp unavailable dates or omit them. Clamped dates that coincide create a single dose per time.
- lib/repository.dart serializes changes through a Riverpod notifier. Each household snapshot is saved before refreshing alarms. A failed sync displays a diagnostic without discarding the edit. History retains the latest action and the original description for each logged dose. Undo removes that action.
- lib/main.dart owns the app lifecycle and navigation. lib/dashboard.dart renders the selected day's dose list. lib/editor.dart validates a private draft and previews the dates. lib/design.dart holds theme tokens and vector art.
- Android uses AlarmManager and a broadcast receiver in MainActivity.kt. It arms one queue entry at a time and restores the next future entry after a reboot. RingingService loops the bundled chime on the alarm audio stream for up to 60 seconds. The alarm screen offers Snooze 5 min, Stop and View details. A notification tap silences the ring and opens the matching doses. The Stop button only silences it. Playback requires visible controls. If Android restricts background service startup, the receiver falls back to a notification. Without exact alarm access the app warns and uses inexact scheduling.
- iOS uses AlarmKit when authorized on iOS 26 or later. Earlier versions and denied alarm requests use a 24-second notification chime if authorized. This fallback respects Silent mode and Focus. The test on iOS 26+ requests AlarmKit access and reports denied permission instead of substituting a notification. AlarmKit presents its own Stop and five-minute Snooze controls. Stop requests the matching dose view and does not record intake. Use the app for Taken, Skip and Snooze.
- A simultaneous group has one private OS alert and separate in-app dose records. Alarm mode takes precedence if anyone in the group requested it. Native messages contain no medicine or profile names.

Regenerate the shared PCM chime with `python3 tool/alarm_tone.py`. Keep the output under 30 seconds for the iOS notification fallback. Stop and rebuild the app after native code or bundled sound changes.

## Reliability and device checks

The queue covers the next 366 days or 512 grouped times, whichever comes first. iOS limits may shorten it further. The app refreshes on startup, resume and edits. Reopen regularly and after travel, clock or permission changes. Do not rely on this prototype as a sole reminder. Test sound on each device.

1. Save a dose a few minutes ahead. Allow notifications and exact alarms or AlarmKit as offered. Review the bell screen. Use its diagnostic alarm, then verify a real scheduled dose.
2. Check normal, silent and vibrate modes with the screen locked. Separately try Do Not Disturb with alarms allowed and blocked, and zero alarm volume. Do not expect audible delivery when blocked. On Android 14 or newer, enable Full-screen alarms in the bell settings. Lock the device and check that the alarm screen appears, that Snooze rings again after five minutes, and that Stop closes the screen. Android may show a heads-up notification while another app is in use. The alarm screen keeps personal details behind the device lock.
3. Close the app without force-stopping it. On Android reboot, unlock and check the next scheduled dose. Verify paused, removed and rescheduled entries do not ring at their old times.
4. Give two profiles the same time. Record one dose and snooze the other. Reopen and verify that the original recurrence is unchanged and that history reflects each action separately.
5. Test a late-night snooze, a DST change, February 29, and the 30th and 31st in short months. Revoke access, return to the app, restore permissions and repeat the test.

