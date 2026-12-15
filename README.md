<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/logo-light.svg">
    <img alt="Lumi LITE" src="assets/logo-light.svg" width="320">
  </picture>

  <p><strong>A small notch and floating-pill companion for Indonesian university students, native on macOS and Windows.</strong></p>

  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-000000?style=flat-square&logo=apple" alt="macOS 14+">
    <img src="https://img.shields.io/badge/Windows-10%2F11%20x64%20%7C%20ARM64-0078D4?style=flat-square&logo=windows" alt="Windows 10/11">
    <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift">
    <img src="https://img.shields.io/badge/C%23-.NET%209%20%2B%20WinUI%203-512BD4?style=flat-square&logo=dotnet&logoColor=white" alt=".NET 9">
    <img src="https://img.shields.io/badge/License-MIT-2563EB?style=flat-square" alt="MIT License">
  </p>
</div>

---

<!-- Setelah ambil screenshot LumiLite.app, simpan di assets/showcase.png lalu buka komentar di bawah -->
<!--
<div align="center">
  <img src="assets/showcase.png" alt="Lumi Lite Preview" width="760">
</div>
-->

<img src="assets/AppIcon-1024.png" alt="Lumi Lite app icon" width="96" align="right">

**Lumi Lite** sits at the top of your screen and shows what you need between classes: today's schedule, upcoming assignments, the weather, and a timer. On a MacBook with a notch it wraps around the notch; everywhere else it becomes a pill you can drag to any edge. The macOS app is Swift, SwiftUI and AppKit. The Windows app is C#, .NET 9 and WinUI 3. Neither one ships Electron or a bundled browser.

## Download

**[Lumi Lite v0.1.0-beta](https://github.com/xvierpalopo/LumiLite/releases/tag/v0.1.0-beta)** is the first release with both platforms. All builds are on the [Releases page](https://github.com/xvierpalopo/LumiLite/releases).

| Platform | Requirements | File |
| --- | --- | --- |
| macOS | macOS 14 or newer, Apple Silicon | [`LumiLite-macOS-arm64.dmg`](https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/LumiLite-macOS-arm64.dmg) or [`.zip`](https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/LumiLite-macOS-arm64.zip) |
| Windows (Intel/AMD) | Windows 10 or 11, x64 | [`LumiLite-Windows-x64.zip`](https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/LumiLite-Windows-x64.zip) |
| Windows (ARM) | Windows 11 on ARM64 | [`LumiLite-Windows-arm64.zip`](https://github.com/xvierpalopo/LumiLite/releases/download/v0.1.0-beta/LumiLite-Windows-arm64.zip) |

SHA-256 checksums are attached to the release as `SHA256SUMS-macos.txt` and `SHA256SUMS-windows.txt`.

### First launch

Lumi Lite is open source and isn't signed with a paid Apple or Microsoft certificate, so both systems will warn you the first time.

**macOS.** Open the `.dmg` and drag `LumiLite.app` into Applications (or unzip the `.zip` and move the app there). If macOS says the app "is damaged" or comes from an "unidentified developer", run this once in Terminal and open the app again:

```bash
xattr -cr /Applications/LumiLite.app
```

**Windows.** Extract the whole `.zip` to a folder you keep, such as `Documents\LumiLite`, and run `LumiLite.exe` from inside it. Don't run it from inside the zip preview, because the app needs the files next to it. If SmartScreen shows "Windows protected your PC", click **More info** and then **Run anyway**. Campus sign-in uses the WebView2 Runtime, which Windows 11 already has; on Windows 10 you may need to [install it](https://developer.microsoft.com/microsoft-edge/webview2/).

## Status

- **macOS:** tested directly on a Mac.
- **Windows:** compiles for x64 and ARM64 and passes 234 unit tests in CI, but nobody has run it live on a Windows desktop yet. Expect rough edges, and please [open an issue](https://github.com/xvierpalopo/LumiLite/issues) if something breaks.
- **Campus sync:** UI is the main supported campus. UGM and ITB are labelled Beta: the sync code is in place, but live sync with real UGM and ITB accounts hasn't been verified end to end yet.

## Features

- **Notch or floating pill.** Wraps the notch on MacBook Pro, or floats as a pill that docks magnetically to any of the four screen edges. It opens after a short hover so it doesn't pop up when you reach for a browser tab, and folds back when you move away.
- **Themes.** Dark, Light and Liquid Glass, with a transparency slider from 15% to 85%. Lumi's pixel eyes switch ink colour to stay readable on light and dark backgrounds.
- **One sign-in for your campus.** Pick your campus once and sign in on its official page. Lumi Lite fills a single Academic tab with two views, `Jadwal` (schedule) and `Tugas` (assignments).

  | Campus | Assignments | Schedule | Status |
  | --- | --- | --- | --- |
  | Universitas Indonesia, Fasilkom | SCELE + optional EMAS 3 | SLCM | Active |
  | Universitas Indonesia, non-Fasilkom | EMAS 3 + optional SCELE | SLCM | Active |
  | Universitas Gadjah Mada | eLOK | SIMASTER | Beta |
  | Institut Teknologi Bandung | Edunex + optional Microsoft Teams | SIX | Beta |

- **Weather.** A multi-day forecast that combines Open-Meteo and BMKG, plus heads-ups for rain, heat and high UV before your next class.
- **Study tracking.** A local study streak tracker, plus optional SeeLumi sync for friends, a leaderboard and groups. If you're offline or signed out, it falls back to local tracking only.
- **Small utilities.** Pomodoro timer, clipboard history, and a File Shelf for dragging files between apps.
- **Media (macOS).** Now Playing for Spotify and Apple Music with synced lyrics from LRCLIB.
- **Light on battery.** Updates are driven by system events instead of polling loops, animations stop when the panel is idle, and sync and realtime connections pause when the computer sleeps or locks.

## Privacy

Campus sync talks directly from your computer to your campus servers; there is no Lumi Lite server in between. Your campus password is never saved. You type it on the official sign-in page inside a temporary browser window, and that window's data is deleted when sync finishes. Session tokens are kept in the macOS Keychain, or encrypted with DPAPI under `%LOCALAPPDATA%\LumiLite` on Windows. Switching campus asks twice and offers to delete the old campus's saved sign-in.

## Build from source

### macOS

Requires macOS 14 or newer on Apple Silicon and Xcode Command Line Tools with Swift 5.10 or newer.

```bash
git clone https://github.com/xvierpalopo/LumiLite.git
cd LumiLite

swift test                         # unit tests
bash scripts/bundle-app.sh release # builds build/LumiLite.app
open build/LumiLite.app
```

### Windows

Requires the .NET 9 SDK. The app itself needs Windows 10 1809 or newer.

```powershell
git clone https://github.com/xvierpalopo/LumiLite.git
cd LumiLite\windows

dotnet test LumiLite.Tests/LumiLite.Tests.csproj --configuration Release
dotnet publish LumiLite.App/LumiLite.App.csproj -c Release -r win-x64 -p:Platform=x64 --self-contained true -o publish/win-x64
.\publish\win-x64\LumiLite.exe
```

Use `-r win-arm64 -p:Platform=ARM64` for ARM devices. More detail on the Windows project layout is in [`windows/README.md`](windows/README.md).

### Releases

Pushing a tag like `v0.2.0` runs [`.github/workflows/release.yml`](.github/workflows/release.yml). It tests both apps, builds the macOS `.dmg`/`.zip` and the Windows x64/ARM64 `.zip` files, and attaches them with checksums to a GitHub Release. Tags containing `-beta` or `-rc` are published as pre-releases.

## Roadmap

- [x] macOS app: notch and floating pill, media and lyrics, multi-day weather, Pomodoro, File Shelf, clipboard, UI/UGM/ITB academic sync, local and SeeLumi study tracking.
- [x] Windows app (`windows/`): C#, .NET 9 and WinUI 3 with the same features, CI for x64 and ARM64.
- [x] Downloadable builds on GitHub Releases for both platforms.
- [ ] Live testing of the Windows build on real Windows desktops.
- [ ] End-to-end checks with real UGM (eLOK, SIMASTER) and ITB (Edunex, Teams, SIX) accounts.
- [ ] Security review of Keychain attributes, WebView domain allowlists and the OAuth PKCE loopback listener.

## License

Released under the [MIT License](LICENSE).
