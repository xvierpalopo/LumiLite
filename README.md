<div align="center">
  <img src="assets/AppIcon-1024.png" alt="Lumi Lite icon" width="112">

  <h1>Lumi Lite</h1>

  <p><strong>Your class schedule, deadlines and weather, tucked into the notch.</strong></p>

  <p>
    A native companion for Indonesian university students.<br>
    It syncs classes and assignments from UI, UGM and ITB, and keeps the weather, your music and a focus timer one hover away.
  </p>

  <p>
    <img src="https://img.shields.io/badge/version-1.1.1-2f6f5e?style=flat-square" alt="Version 1.1.1">
    <a href="https://github.com/xvierpalopo/LumiLite/actions/workflows/windows.yml"><img src="https://img.shields.io/github/actions/workflow/status/xvierpalopo/LumiLite/windows.yml?branch=main&style=flat-square&label=Windows%20tests&logo=windows" alt="Windows test status"></a>
    <img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-000000?style=flat-square&logo=apple" alt="macOS 14 or newer on Apple Silicon">
    <img src="https://img.shields.io/badge/Windows-10%20%7C%2011%20x64-0078D4?style=flat-square&logo=windows" alt="Windows 10 and 11, x64">
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2563EB?style=flat-square" alt="MIT license"></a>
  </p>

  <p>
    <a href="#install">Install</a> ·
    <a href="#screens">Screens</a> ·
    <a href="#campus-support">Campus support</a> ·
    <a href="#what-has-been-tested">What has been tested</a> ·
    <a href="CHANGELOG.md">Changelog</a>
  </p>

  <img src="assets/showcase-hero.png" alt="The Lumi Lite panel open under the MacBook notch: a greeting, the current temperature, two assignments due soon and the page dock" width="860">
</div>

Lumi Lite sits in the MacBook notch, or in a small pill you can drag to any screen edge. Hover over it and a panel opens with today's classes, the next deadline, the rain forecast and whatever is playing. Move away and it folds back into a strip with Lumi's pixel eyes.

The macOS app is Swift and SwiftUI, the Windows app is C# and WinUI 3. Neither uses Electron, and both wait for system events instead of polling.

## Install

| Platform | Needs | How |
| --- | --- | --- |
| macOS | macOS 14+, Apple Silicon | Download the [`.dmg`](https://github.com/xvierpalopo/LumiLite/releases/latest/download/LumiLite-macOS-arm64.dmg) or [build it](#build-from-source) |
| Windows | Windows 10 1809+ or 11, x64 | See [Releases](https://github.com/xvierpalopo/LumiLite/releases), or build `LumiLite-Setup.exe` with [one script](#build-from-source) |

> [!NOTE]
> The newest packaged release is still **v0.1.0-beta**. Version 1.1.1, described here, is on `main` and has to be built from source until its release is published.

The builds have no paid Apple or Microsoft certificate, so both systems warn you the first time.

- **macOS** says the app "is damaged" or comes from an unidentified developer. Drag it to Applications, run `xattr -cr /Applications/LumiLite.app` in Terminal, and open it again.
- **Windows** shows "Windows protected your PC". Click **More info**, then **Run anyway**. The 1.1.1 installer works offline and doesn't ask for an administrator.

## Screens

### macOS

<table>
  <tr>
    <td width="50%"><img src="assets/screens/macos-classes.png" alt="Classes page with the next class highlighted and a day picker"><br><sub>Classes, with the next one on top</sub></td>
    <td width="50%"><img src="assets/screens/macos-due.png" alt="Due page listing assignments grouped by tomorrow and this week"><br><sub>Assignments grouped by when they are due</sub></td>
  </tr>
  <tr>
    <td><img src="assets/screens/macos-weather.png" alt="Weather page with the current temperature, rain outlook and hourly line"><br><sub>Rain outlook from BMKG and Open-Meteo</sub></td>
    <td><img src="assets/screens/macos-playing.png" alt="Now playing page with synced lyrics"><br><sub>Now playing with synced lyrics</sub></td>
  </tr>
  <tr>
    <td><img src="assets/screens/macos-calendar.png" alt="Month calendar with markers for classes and deadlines"><br><sub>Classes and deadlines in one calendar</sub></td>
    <td><img src="assets/screens/macos-light.png" alt="Today page in the light theme"><br><sub>Light theme</sub></td>
  </tr>
</table>

### Windows

<table>
  <tr>
    <td width="33%"><img src="assets/screens/windows-weather.png" alt="Windows weather tab with a nine-day chart"><br><sub>Weather, two days back and a week ahead</sub></td>
    <td width="33%"><img src="assets/screens/windows-academic.png" alt="Windows Academic tab set to ITB, before the first sync"><br><sub>Academic tab, set to ITB</sub></td>
    <td width="33%"><img src="assets/screens/windows-light.png" alt="Windows Settings tab in the light theme"><br><sub>Settings in the light theme</sub></td>
  </tr>
</table>

<sub>The macOS screens are rendered by the app with made-up classes and a made-up song. The Windows screens were captured on the Windows machine that runs the automated tests.</sub>

## What it does

| | macOS | Windows |
| --- | :---: | :---: |
| Class schedule and assignments | ✓ | ✓ |
| Exams, inbox, grades and forum from campus systems | ✓ | |
| Rain, heat and UV alerts, once a day each | ✓ | ✓ |
| Now playing with synced lyrics | ✓ | ✓ |
| Pomodoro timer and study streak | ✓ | ✓ |
| Countdown and stopwatch | ✓ | |
| Clipboard history and file shelf | ✓ | ✓ |
| To-do, notes, calendar and teleprompter | ✓ | |
| Friends, study groups and ranks through SeeLumi | ✓ | ✓ |
| Chat and voice calls through SeeLumi | ✓ | |
| Dark, Light and Liquid Glass themes | ✓ | ✓ |

On macOS, now playing reads Spotify and Apple Music. On Windows it follows any app that reports to the system media controls. Lyrics come from LRCLIB.

## Campus support

| Campus | Schedule | Assignments | Sign-in |
| --- | --- | --- | --- |
| UI, Fasilkom | SLCM | SCELE, optional EMAS 3 | SSO UI, then once more on SCELE and EMAS 3 |
| UI, other faculties | SLCM on Windows, not yet on macOS | EMAS 3 | SSO UI for SLCM, and the EMAS 3 login page |
| UGM | SIMASTER | eLOK | SSO UGM once |
| ITB | SIX | Edunex, optional Microsoft Teams | Microsoft account of ITB once |

SCELE and EMAS 3 have their own login page and don't pick up the SSO UI session, so UI students type their password again there.

You sign in on the official campus page, inside a temporary window. On Windows the window also shows which site is asking. Lumi reads your schedule and tasks, then deletes the window's data. If one service fails, the tasks saved from the others stay.

## Privacy

- Lumi Lite never stores your password.
- Session tokens go into the macOS Keychain. On Windows they are encrypted with DPAPI under `%LOCALAPPDATA%\LumiLite`.
- The sign-in window only opens pages on an allowlist of campus domains.
- Campus sync talks to the campus servers directly.
- With "Share my study time" off, your study minutes stay on your computer.

## What has been tested

| | Result |
| --- | --- |
| macOS unit tests | 409 pass |
| Windows core unit tests | 246 pass |
| Windows app on Windows Server 2025 | Installs, opens every tab, loads the UI, UGM and ITB login pages, quits and uninstalls without errors |
| Syncing with a real student account | Not verified for UI, UGM or ITB in 1.1.1 |
| Windows 10, Windows on ARM, several monitors | Not tested |

The Windows check runs in [CI](.github/workflows/windows.yml) whenever the Windows code changes. If something breaks for you, [open an issue](https://github.com/xvierpalopo/LumiLite/issues). On Windows, attach `%LOCALAPPDATA%\LumiLite\crash.log` if it exists.

## Build from source

macOS, with the Xcode Command Line Tools (Swift 5.10+):

```bash
git clone https://github.com/xvierpalopo/LumiLite.git
cd LumiLite
swift test
bash scripts/bundle-app.sh release
open build/LumiLite.app
```

Windows, with the .NET 9 SDK. The script installs Inno Setup if it is missing:

```powershell
git clone https://github.com/xvierpalopo/LumiLite.git
cd LumiLite
pwsh windows\scripts\build-installer.ps1 -Version 1.1.1
# windows\dist\LumiLite-Setup.exe
```

If `swift test` complains about a module cache path, the folder was moved after an earlier build. Delete `.build` and run it again.

## Project layout

```text
Sources/LumiLite/       macOS app: notch window and SwiftUI pages
Sources/LumiLiteCore/   macOS logic: campus, weather, media, social
Tests/                  macOS tests
windows/                Windows app, core library, tests and installer
scripts/                macOS packaging
.github/workflows/      Windows checks and the release build
```

[`windows/README.md`](windows/README.md) describes the Windows project in detail. Pushing a `v*` tag runs [`release.yml`](.github/workflows/release.yml), which tests both apps and attaches the packages to a GitHub Release.

## License and credits

[MIT](LICENSE). Lumi Lite is an independent project inspired by SeeLumi and has no affiliation with the SeeLumi team. Weather data comes from BMKG and Open-Meteo, lyrics from LRCLIB.
