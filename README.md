<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/logo-light.svg">
    <img alt="Lumi LITE" src="assets/logo-light.svg" width="320">
  </picture>

  <p><strong>Native macOS notch companion for Indonesian university students — 120 FPS ProMotion, ~0% idle overhead.</strong></p>

  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-000000?style=flat-square&logo=apple" alt="macOS 14+">
    <img src="https://img.shields.io/badge/Swift-Native%20SwiftUI%20%2B%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="Native Swift">
    <img src="https://img.shields.io/badge/Tests-84%20Passing-16A34A?style=flat-square" alt="84 Tests Passing">
    <img src="https://img.shields.io/badge/Windows-10%2B%20WinUI%203-0078D4?style=flat-square&logo=windows" alt="Windows 10+">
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

**Lumi Lite** rebuilds the notch productivity experience from the ground up in pure **Swift, SwiftUI, and AppKit** — no Electron runtime, no Chromium background process, and no idle polling loops. It wraps around the hardware notch on MacBook Pro displays (120 Hz ProMotion) and switches cleanly to a draggable floating pill on non-notch Macs such as MacBook Air M1.

## Engineering Guardrails

Every build is checked by automated static audits against five strict rules:

| Guardrail | Implementation |
| --- | --- |
| **100% Native UI** | Pure SwiftUI + AppKit `NSPanel` (`statusBar + 3`) with viewport-culled Canvas rendering |
| **Zero Subprocesses** | No `Process`, `osascript`, or `pmset` calls — CoreAudio, IOKit, and `SMAppService` directly |
| **Zero Cursor Polling** | Event-driven `NSTrackingArea` with 1.0 s dwell guard and single point-in-time hitbox check |
| **Zero Idle Render Loops** | No `TimelineView`, no `repeatForever`, and procedural pixel mascot timer stops automatically when idle |
| **App Nap Friendly** | Never disables macOS App Nap permanently; background LMS sync and Realtime disconnect on sleep/lock |

## Campus Support

Switch campuses or UI faculties anytime from **Settings → Campus & Accounts** (protected by a 2-step confirmation flow with optional Keychain cleanup).

| Campus | LMS / Assignments | Class Schedule | Status |
| --- | --- | --- | --- |
| **Universitas Indonesia (UI)** | **Fasilkom (default):** SCELE + optional EMAS 3<br>**Non-Fasilkom:** EMAS 3 + optional SCELE | SLCM (ephemeral SSO sync) | Active |
| **Universitas Gadjah Mada (UGM)** | eLOK (Moodle REST / Security Key) | SIMASTER (ephemeral CAS sync) | Beta |
| **Institut Teknologi Bandung (ITB)** | Edunex + optional Microsoft Teams Assignments | SIX (read-only ephemeral sync) | Beta |

> **Security & Privacy Model:** Academic sync connects directly from your Mac to official campus servers. Plaintext passwords are never saved to disk or Keychain. Session tokens live in your local macOS Keychain, and ephemeral `WKWebView` instances destroy their non-persistent data store and references immediately after sync finishes.

## Feature Overview

* **Notch Shell & Floating Pill:** Deliberate 1.0 s hover dwell prevents accidental opening while clicking browser tabs; auto-collapses to the thin resting pill (`0.40 s`) when leaving the panel or switching apps/Spaces; free drag-to-reposition with magnetic snap back to notch.
* **Academic Deadlines & Daily Briefing:** Aggregates upcoming tasks into the 40×36 pixel-art mascot's urgency alerts (`DeadlineAlertState`) and a wake-up briefing card with scrollable agenda lists.
* **Multi-Day Weather & Rain Ensemble:** Combines BMKG and Open-Meteo (`past_days=2` + `forecast_days=7`) into a scrollable curve supporting 2-finger trackpad pan and mouse-wheel horizontal scrub while hovering the chart, plus contextual rain heads-ups before your next class.
* **Now Playing & Synced Lyrics:** Event-driven Spotify/Apple Music monitoring with live artwork color extraction and LRCLIB synced lyrics marquee.
* **Focus, Utilities & Social:** Built-in Pomodoro timer, drag-and-drop File Shelf, Clipboard History, local-first Study Streak tracker, and optional SeeLumi social sync (`Friends`, `Leaderboard`, `Groups`) with automatic offline fallback.

## Build from Source

**Requirements:** macOS 14 (Sonoma) or newer, Apple Silicon, Xcode Command Line Tools (Swift 5.10+).

```bash
git clone https://github.com/xvierpalopo/LumiLite.git
cd LumiLite

# Run unit test suite
swift test

# Build and bundle macOS .app
bash scripts/bundle-app.sh

# Launch
open build/LumiLite.app
```

## Windows Version

A native Windows port lives in [`windows/`](windows/README.md) (**C# · .NET 9 · WinUI 3 / Windows App SDK**) with feature parity: one-door campus SSO through an ephemeral WebView2 window (UI SLCM + SCELE/EMAS 3, UGM eLOK + SIMASTER, ITB SIX + Edunex + Teams), a single Academic tab (`Jadwal | Tugas`), Liquid Glass themes with a live transparency slider, Lumi's pixel eyes with idle micro-animations, multi-day weather with proactive alerts, Pomodoro, File Shelf, clipboard history, volume, launch at login, and SeeLumi Friends/Ranks/Groups/Stats with realtime presence. Platform-agnostic logic sits in a unit-tested `LumiLite.Core` library; CI builds x64 and ARM64 on `windows-latest`.

```powershell
cd windows
dotnet test LumiLite.Tests/LumiLite.Tests.csproj
dotnet build LumiLite.App/LumiLite.App.csproj -c Release -r win-x64 -p:Platform=x64
```

## Roadmap

- [x] **macOS Native App:** Notch shell, floating pill, media/lyrics, multi-day weather, Pomodoro, File Shelf, Clipboard, UI/UGM/ITB academic providers, local + SeeLumi social study tracking.
- [ ] **Live Campus Runtime Verification:** End-to-end tests with real UGM (eLOK/SIMASTER) and ITB (Edunex/Teams/SIX) accounts.
- [ ] **White-Box Security Audit:** Full review of Keychain attributes, WKWebView domain allowlists, and OAuth PKCE loopback listener.
- [x] **Windows Native Version (`windows/`):** C# (.NET 9 + WinUI 3 / Windows App SDK) with macOS feature parity, including ephemeral WebView2 campus sync (SLCM, SCELE, EMAS 3, eLOK, SIMASTER, SIX, Edunex, Teams) and GitHub Actions CI (`windows-latest`, x64 + ARM64).

## License

Released under the [MIT License](LICENSE).
