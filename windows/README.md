# Lumi Lite for Windows

Native Windows port of Lumi Lite: **C# · .NET 9 · WinUI 3 (Windows App SDK 1.8)**. No Electron, no WebView-rendered UI, no subprocesses, no polling loops.

```text
windows/
├── LumiLite.sln
├── LumiLite.Core/    net9.0 class library — platform-agnostic, fully unit-tested
├── LumiLite.App/     net9.0-windows10.0.19041.0 WinUI 3 app (unpackaged, self-contained)
└── LumiLite.Tests/   xUnit tests for LumiLite.Core
```

## What lives where

| Area | `LumiLite.Core` (tested on any OS) | `LumiLite.App` (Windows only) |
| --- | --- | --- |
| Floating pill | `EdgeDocking` (4-edge magnetic snap, taskbar-aware work area, inclusive hitbox), `PillLayoutEngine`, `HoverIntentController` (1.0 s dwell / 0.40 s collapse), `PointerInteractionTracker` | Borderless `OverlappedPresenter` (always on top), tool window (no taskbar/Alt+Tab), `SetWindowRgn` rounded shape so everything outside the pill is click-through |
| Lumi mascot | Deadline tiers (`U4` thresholds), calm mode, cinematic card rules, 5 presets, body-band palette | Gradient orb rendering |
| Media | `LrcParser`, `TrackNormalizer`, `LrcLibClient`, `PlaybackClock` | SMTC `GlobalSystemMediaTransportControlsSessionManager` (event-driven) |
| Weather | `RainEnsembleEngine` (BMKG + Open-Meteo ensemble), `OpenMeteoParser`, `BmkgParser` | Today tab rain headline |
| SeeLumi Social | GoTrue auth, PKCE + 127.0.0.1 loopback listener, `AuthenticatedExecutor` (HTTP 401 → refresh once → retry once → sign out), study payload clamps, leaderboard and streaks | DPAPI-encrypted session store |
| Campus | SSO UI CAS XML (XXE-safe), Moodle REST (SCELE / eLOK), Edunex answer rules, WebView2 domain allowlists, SIX read-only guard | Moodle Security Key sync |

## Build

```powershell
cd windows
dotnet test LumiLite.Tests/LumiLite.Tests.csproj
dotnet build LumiLite.App/LumiLite.App.csproj -c Release -r win-x64 -p:Platform=x64
```

`LumiLite.Core` and its tests also build and run on macOS/Linux (`dotnet test`). The WinUI 3 app needs Windows 10 1809+ to build and run. CI (`.github/workflows/windows.yml`) runs the tests and builds and publishes x64 and ARM64 artifacts on `windows-latest`.

## Privacy

Secrets (SeeLumi session, Moodle security key) are encrypted with DPAPI for the current Windows user under `%LOCALAPPDATA%\LumiLite`. Passwords are never stored. Campus sync talks directly to official campus servers.
