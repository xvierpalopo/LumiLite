<div align="center">
  <img src="assets/AppIcon-1024.png" alt="Lumi Lite icon" width="128">

  <h1>Lumi Lite</h1>

  <p><strong>Your class schedule, deadlines and weather, tucked into the notch.</strong></p>

  <p>
    A native notch and floating-pill companion for Indonesian university students: Swift and SwiftUI on macOS, C# and WinUI 3 on Windows, no Electron.<br>
    It syncs schedules and assignments from UI, UGM and ITB, and keeps the weather, your music and a focus timer one hover away.
  </p>

  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-000000?style=flat-square&logo=apple" alt="macOS 14+ Apple Silicon">
    <img src="https://img.shields.io/badge/Windows-10%2F11%20x64%20%7C%20ARM64-0078D4?style=flat-square&logo=windows" alt="Windows 10/11 x64 and ARM64">
    <img src="https://img.shields.io/badge/Swift%20%2F%20.NET%209-native-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift and .NET 9">
    <img src="https://img.shields.io/badge/License-MIT-2563EB?style=flat-square" alt="MIT License">
  </p>

  <p>
    <a href="https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/LumiLite-macOS-arm64.dmg"><img src="https://img.shields.io/badge/Download-macOS-111111?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS"></a>
    <a href="https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/LumiLite-Windows-x64.zip"><img src="https://img.shields.io/badge/Download-Windows-0078D4?style=for-the-badge&logo=windows&logoColor=white" alt="Download for Windows"></a>
    <a href="https://github.com/xvierpalopo/LumiLite/releases/tag/v0.1.0-beta"><img src="https://img.shields.io/badge/All-Releases-6D28D9?style=for-the-badge&logo=github&logoColor=white" alt="All releases"></a>
  </p>

  <br>

  <img src="assets/showcase-hero.png" alt="Lumi Lite expanded from the notch, showing today's classes, a rain alert and a five-day forecast, with the collapsed pill docked to the right edge" width="820">

  <p><em>The expanded panel on macOS with sample data. The small pill on the right is Lumi docked to the screen edge.</em></p>
</div>

## What Lumi Lite does

Lumi Lite stays open all day, from morning lectures to late assignments, so it's built to cost as little as possible. There's no Electron or bundled browser engine: the macOS app is SwiftUI and AppKit, the Windows app is WinUI 3, and both react to system events instead of polling.

When you hover over the notch (or the pill, on screens without one), the panel opens with today's classes, the next deadline, the weather for the next few days and whatever is playing. Move the pointer away and it folds back into a thin strip with Lumi's pixel eyes.

## Get started

The current release is **[v0.1.0-beta](https://github.com/xvierpalopo/LumiLite/releases/tag/v0.1.0-beta)**.

| Platform | Requirements | Download |
| --- | --- | --- |
| macOS | macOS 14+, Apple Silicon | [`.dmg`](https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/LumiLite-macOS-arm64.dmg) · [`.zip`](https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/LumiLite-macOS-arm64.zip) |
| Windows x64 | Windows 10 or 11 | [`LumiLite-Windows-x64.zip`](https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/LumiLite-Windows-x64.zip) |
| Windows ARM64 | Windows 11 on ARM | [`LumiLite-Windows-arm64.zip`](https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/LumiLite-Windows-arm64.zip) |

SHA-256 checksums: [`SHA256SUMS-macos.txt`](https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/SHA256SUMS-macos.txt) and [`SHA256SUMS-windows.txt`](https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/SHA256SUMS-windows.txt).

### First launch

The builds aren't signed with a paid Apple or Microsoft certificate, so both systems warn you once.

**macOS.** Drag `LumiLite.app` from the `.dmg` into Applications. If macOS says the app "is damaged" or is from an "unidentified developer", run this in Terminal and open it again:

```bash
xattr -cr /Applications/LumiLite.app
```

**Windows.** Extract the whole `.zip` to a folder you'll keep and run `LumiLite.exe` inside it (not from the zip preview). If SmartScreen says "Windows protected your PC", click **More info**, then **Run anyway**. Campus sign-in needs the WebView2 Runtime, which Windows 11 already has; on Windows 10 you may have to [install it](https://developer.microsoft.com/microsoft-edge/webview2/).

## Highlights

**Notch, pill and four-edge docking.** On a MacBook with a notch, the panel grows out of it. Elsewhere Lumi is a pill you can drag anywhere; let go near the top, bottom, left or right edge and it snaps there, turning into a slim side tab on the left and right.

**Liquid Glass, Light and Dark.** Pick a solid theme or Liquid Glass, and set its transparency anywhere from 15% to 85%. Lumi's eyes change ink colour to stay readable on light backgrounds, and every few seconds they glance or blink once, then sit still.

**One sign-in for your campus.** Choose your campus, sign in on its official page, and the Academic tab fills in two views, `Jadwal` (schedule) and `Tugas` (tasks). Sign-in happens in a throwaway browser window whose data is deleted when sync ends.

| Campus | Tasks | Schedule | Status |
| --- | --- | --- | --- |
| UI, Fasilkom | SCELE + optional EMAS 3 | SLCM | Active |
| UI, non-Fasilkom | EMAS 3 + optional SCELE | SLCM | Active |
| UGM | eLOK | SIMASTER | Beta |
| ITB | Edunex + optional Microsoft Teams | SIX | Beta |

**Multi-day weather with alerts.** The forecast combines Open-Meteo and BMKG. When rain, heat or high UV is coming, the panel opens on its own once that day to tell you, ideally before you leave for class.

**Media, focus and small tools.** Now Playing with synced lyrics from LRCLIB (Spotify and Apple Music on macOS, any app that reports to Windows media controls on Windows), a Pomodoro timer, clipboard history and a File Shelf for dragging files between apps. Study time feeds a local streak; you can also join friends, groups and a leaderboard through SeeLumi. With `shareStudy` off, nothing about your study days leaves the computer, and if you're signed out or offline, tracking just stays local.

## How it works

1. **Native shell.** The panel is an `NSPanel` on macOS and a borderless always-on-top window on Windows. Neither runs a web view for its UI.
2. **Events, not loops.** Hover, media, volume, clipboard, sleep and lock changes arrive as system callbacks. There's no subprocess polling and no animation loop running while the panel is idle.
3. **Short-lived sign-in.** Campus sync opens a temporary WebView with a fresh profile, checks every navigation against an allowlist of campus domains, reads your schedule and tasks, then deletes the profile. Your password is never saved.
4. **Secrets stay local.** Session tokens go into the macOS Keychain, or are encrypted with DPAPI under `%LOCALAPPDATA%\LumiLite` on Windows. Sync connects straight to campus servers; there is no Lumi Lite server in between.

## Status & what is still beta

- **macOS** has been tested directly on a Mac.
- **Windows** builds for x64 and ARM64 and passes 234 unit tests in CI, but it hasn't been run live on a Windows desktop yet. If something breaks, please [open an issue](https://github.com/xvierpalopo/LumiLite/issues).
- **UGM and ITB** sync is Beta. The code is in place, but it hasn't been verified end to end with real student accounts.

## Build from source

**macOS** (macOS 14+, Apple Silicon, Xcode Command Line Tools with Swift 5.10+):

```bash
git clone https://github.com/xvierpalopo/LumiLite.git
cd LumiLite
swift test
bash scripts/bundle-app.sh release
open build/LumiLite.app
```

**Windows** (.NET 9 SDK, Windows 10 1809+):

```powershell
git clone https://github.com/xvierpalopo/LumiLite.git
cd LumiLite\windows
dotnet test LumiLite.Tests/LumiLite.Tests.csproj --configuration Release
dotnet publish LumiLite.App/LumiLite.App.csproj -c Release -r win-x64 -p:Platform=x64 --self-contained true -o publish/win-x64
```

Use `-r win-arm64 -p:Platform=ARM64` for ARM. The Windows project layout is described in [`windows/README.md`](windows/README.md). Pushing a `v*` tag runs [`release.yml`](.github/workflows/release.yml), which tests and packages both platforms and attaches the files to a GitHub Release.

## License & acknowledgments

Lumi Lite is released under the [MIT License](LICENSE).

It grew out of the SeeLumi ecosystem and borrows its idea of a small companion that keeps student life in view. Thanks to the SeeLumi community, and to Open-Meteo, BMKG and LRCLIB for the open data the app relies on.
