# Changelog

Dates are in Western Indonesia Time. Version numbers follow [Semantic Versioning](https://semver.org/).

## 1.1.1 (2026-12-25)

First version whose Windows installer builds, and the first one opened on a real Windows desktop.

### Fixed on macOS and Windows

- Rain, heat and UV alerts no longer warn about hours that already passed. At 21:37 the app could still say "high chance of rain later today" next to "No rain expected".

### Fixed on macOS

- Shortcuts to Classes from Today and Calendar opened the Due page if the campus page had not been opened yet.

### Fixed on Windows: installer and app

- `LumiLite-Setup.exe` builds again. An invalid message name in `LumiLite.iss` had stopped every build.
- Dropdowns in Settings stay open when the pointer moves onto them.
- Files can be dropped on the pill. Before, the panel closed as soon as you picked a file up in Explorer.
- A second launch no longer adds a second pill.
- The light line around the panel is gone.
- Quitting no longer writes an error to `crash.log`.
- A service that is missing on the PC, such as audio, no longer stops the ones after it.
- Changing the default audio device can no longer freeze the app.
- "Today" and time-left labels update when the panel opens, for example after a night asleep.

### Fixed on Windows: campus sync

- UI and UGM: assignments that are not open yet were treated as submitted and hidden.
- UGM: sign-in continues from eLOK to SIMASTER by itself.
- ITB: Edunex tasks stay visible offline, and three Microsoft and ITB sign-in hosts are now allowed.
- ITB: a refused request for one course no longer signs you out of Edunex.
- When one service fails, the tasks saved from the others stay.
- Two courses with the same task title and due time now show as two tasks.
- Sync errors appear next to Sync Now instead of only in Settings.
- Closing the sign-in window early keeps the services that already finished.

### Changed on Windows

- The sign-in window fits small screens, says when a page is still loading, and names the site asking for your password.
- UI students outside Fasilkom use an EMAS 3 security key instead of a SCELE one.

### Tests

- New CI job: installs the setup on Windows Server 2025, opens every tab, loads the UI, UGM and ITB login pages, quits and uninstalls.
- 409 macOS tests and 246 Windows core tests.

## 1.1.0 (2026-12-17)

Tagged, but its release build failed, so no packages were published.

### Added on macOS

- Campus pages for exams, inbox, grades and forum.
- To-do lists, notes that can float on the desktop, a calendar and a teleprompter.
- Countdown and stopwatch next to the Pomodoro timer, and a study page.
- Friends, groups, study ranks, chat and voice calls through SeeLumi.
- One sign-in window per campus.

### Added on Windows

- A single offline installer with .NET 9 and the Windows App SDK inside.

### Fixed

- Lyric timing, and text contrast on Liquid Glass.

## 0.1.0-beta (2026-12-15)

First release for macOS and Windows: class schedule, assignments, weather, now playing, Pomodoro, clipboard history and file shelf.

## 0.1.0 (2026-12-14)

First macOS build.
