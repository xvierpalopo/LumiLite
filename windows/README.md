# Lumi Lite for Windows

Native Windows port of Lumi Lite: **C# · .NET 9 · WinUI 3 (Windows App SDK 1.8)**. No Electron, no WebView-rendered UI, no subprocesses, no polling loops. WebView2 appears only in the short-lived campus sign-in window.

## Download and install

Grab `LumiLite-Setup.exe` from the [Releases page](https://github.com/xvierpalopo/LumiLite/releases) and run it.

1. Windows asks for administrator approval once (UAC). Setup needs it to install Microsoft runtimes for the whole PC.
2. Click **Next** through the wizard. You can tick **Create a desktop shortcut** and **Launch Lumi Lite when I sign in to Windows**.
3. If the PC is missing the **.NET 9 Desktop Runtime (x64)** or the **Windows App Runtime 1.8 (x64)**, setup downloads them from Microsoft and installs them quietly. Already installed? It skips them.
4. Leave **Launch Lumi Lite** ticked on the last page and click **Finish**.

The installer is a few MB because the app relies on those shared runtimes rather than carrying its own copy. To update, run a newer `LumiLite-Setup.exe` over the old one; it closes a running Lumi Lite first. To remove it, go to **Settings → Apps → Installed apps → Lumi Lite → Uninstall**. Your settings and saved sign-ins in `%LOCALAPPDATA%\LumiLite` stay unless you delete that folder.

The build isn't signed with a paid certificate, so SmartScreen may show "Windows protected your PC": click **More info**, then **Run anyway**. Campus sign-in needs the WebView2 Runtime, which Windows 11 already includes. Each release lists the installer's SHA-256 in `LumiLite-Setup.exe.sha256`. Windows 11 on ARM runs the x64 build through emulation.

### If setup can't download the runtimes

Without internet, or if a download is blocked, setup tells you which runtime is missing and asks whether to continue. Install them by hand, then start Lumi Lite again:

- .NET 9 Desktop Runtime (x64): <https://dotnet.microsoft.com/download/dotnet/9.0>
- Windows App Runtime 1.8 (x64): <https://aka.ms/windowsappsdk/1.8/latest/windowsappruntimeinstall-x64.exe>

### If Lumi Lite doesn't open

Lumi Lite no longer exits silently. A startup failure shows an error dialog and writes the details to `%LOCALAPPDATA%\LumiLite\crash.log`. Paste that path into File Explorer's address bar to open it, and attach the file when you [open an issue](https://github.com/xvierpalopo/LumiLite/issues).

This build compiles and passes its unit tests in CI but hasn't been tested much on real Windows desktops yet, so reports help.

## Project layout

```text
windows/
├── LumiLite.sln
├── LumiLite.Core/    net9.0 class library, platform-agnostic and fully unit-tested
├── LumiLite.App/     net9.0-windows10.0.19041.0 WinUI 3 app (unpackaged, framework-dependent)
└── LumiLite.Tests/   xUnit tests for LumiLite.Core
```

## What lives where

| Area | `LumiLite.Core` (tested on any OS) | `LumiLite.App` (Windows only) |
| --- | --- | --- |
| Floating pill | `EdgeDocking` (4-edge magnetic snap, taskbar-aware work area), `PillLayoutEngine`, `HoverIntentController` (0.45 s dwell, 0.15–3 s; single click opens at once), `PointerInteractionTracker` | Borderless always-on-top tool window, `SetWindowRgn` click-through shape, symmetric side tab when docked left or right |
| Theme | `ThemeRules`: Dark / Light / Liquid Glass / Liquid Glass Light, transparency clamp 15–85 % (default 68 %, presets Frosted / Clear / Crystal), light-surface scrim floor, high-contrast text tokens | `DesktopAcrylicController` / `MicaController` with live tint updates and a solid fallback when unsupported; no drop shadows |
| Lumi mascot | Original 5×3 pixel eye sprites, adaptive eye ink (`#17171c` / `#0d0f14` on light surfaces), `IdleEyeMicroAnimator` (one-shot every 1.8–3.6 s: ~73 % glance, ~27 % 175 ms blink), deadline tiers | Pixel-cell rendering; the animator stops on lock, sleep, expand or hide |
| Academic | `CampusSyncPlanner` (UI Fasilkom: SLCM + SCELE + optional EMAS 3; Non-Fasilkom: SLCM + EMAS 3, no SCELE; UGM: eLOK + SIMASTER; ITB: SIX + Edunex + optional Teams), dot-boundary `HostAllowlist`, SIMASTER positive-proof detection + 8-column parser, SLCM / SIX / Moodle AJAX + DOM / Teams / Edunex parsers, `WeeklyScheduleView`, two-step `CampusSwitchFlow` | `EphemeralWebSyncWindow`: new `%TEMP%` user-data folder + InPrivate profile per sync, allowlist checked on every navigation, frame and message, folder deleted on success, failure, timeout or window close. One Academic tab: `Jadwal` (Today / Week, Sen–Sab, sync status, active semester, Sync Now) and `Tugas` |
| Weather | `RainEnsembleEngine` (BMKG + six-model Open-Meteo), `past_days=2` + `forecast_days=7` daily parse, `BmkgLocator` (Nominatim + wilayah.id ADM4, 7-day / 3 km cache), `ProactiveWeatherEvaluator` (Rainy / Hot / High UV, once per day) | Interactive daily chart, auto-expanding alert banner, three Preview Alert buttons |
| Utilities | `PomodoroTimer` (25 / 5 / 15, long break every 4), `ClipboardHistory` (10 items, secrets skipped, 5-minute auto-clear), `FileShelf`, `LaunchAtLogin` | Core Audio `IAudioEndpointVolume` callbacks, `AddClipboardFormatListener` (`WM_CLIPBOARDUPDATE`), WTS lock/unlock and power events through one window subclass, drag-and-drop shelf, `HKCU\…\Run` |
| SeeLumi Social | GoTrue auth, PKCE + 127.0.0.1 loopback, `AuthenticatedExecutor`, `SeeLumiRealtimeClient` (Phoenix Channels presence, heartbeat only while connected, paused on lock/sleep), friends / groups / leaderboard. With `shareStudy` off: zero `study_days` requests | Friends / Ranks / Groups / Stats with automatic fallback to Local Study Tracking Only |

## Build

```powershell
cd windows
dotnet test LumiLite.Tests/LumiLite.Tests.csproj --configuration Release
dotnet build LumiLite.App/LumiLite.App.csproj -c Release -r win-x64 -p:Platform=x64
```

To build the installer on a Windows PC (needs the .NET 9 SDK; installs Inno Setup 6 via winget or choco if `iscc` is missing):

```powershell
pwsh windows\scripts\build-installer.ps1 -Version 1.2.3
# -> windows\dist\LumiLite-Setup.exe and LumiLite-Setup.exe.sha256
```

The script fails early if the Windows App SDK major.minor in `LumiLite.App.csproj`, `Program.cs` and `installer/LumiLite.iss` don't match. When you bump `Microsoft.WindowsAppSDK`, update all three, including the runtime version `8000.x.y.0` listed in `WindowsAppSDK-VersionInfo.json` of the `Microsoft.WindowsAppSDK.Runtime` package.

`LumiLite.Core` and its tests also build and run on macOS/Linux. The WinUI 3 app needs Windows 10 1809+ and the WebView2 Runtime (preinstalled on Windows 11). CI (`.github/workflows/windows.yml`) runs the tests, builds x64 and ARM64, and runs static guardrails (no subprocess, no `Thread.Sleep`, no wildcard bind). `.github/workflows/release.yml` (on a `v*` tag, or **Run workflow** in the Actions tab to test without a tag) builds `LumiLite-Setup.exe` and, for tags, attaches it to the GitHub Release.

## Privacy

Secrets (SeeLumi session, Edunex token, optional Moodle security key) are encrypted with DPAPI (`ProtectedData`, CurrentUser) under `%LOCALAPPDATA%\LumiLite`. Settings and the offline schedule cache hold no credentials, and nothing is logged. Passwords are never stored: you sign in on the official campus pages, and the sign-in window's profile is erased afterwards. Switching campus asks twice and offers to delete the previous campus's saved sign-in data.
