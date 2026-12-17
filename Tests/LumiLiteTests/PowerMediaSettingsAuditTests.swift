import AppKit
import Foundation
import Testing
@testable import LumiLiteCore

@Suite("Power, Media, Mascot & Settings Audit (Track 2A)")
struct PowerMediaSettingsAuditTests {

    // MARK: - P-01 & C3-08: ClipboardHistoryStore

    @Test("Clipboard auto-clear timer is one-shot and only active when entries exist")
    @MainActor
    func clipboardAutoClearOneShotLifecycle() {
        let store = ClipboardHistoryStore()
        store.configure(enabled: false, paused: false, skipSecrets: true, autoClearMinutes: 5)
        #expect(store.hasActivePollTimer == false)
        #expect(store.hasActiveAutoClearTimer == false)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(store.record(text: "hello world", now: now) == true)
        #expect(store.hasActiveAutoClearTimer == true)

        store.clear()
        #expect(store.hasActiveAutoClearTimer == false)
        store.stop()
    }

    @Test("Clipboard pause/resume suspends timers without mutating user isPaused and purges expired on wake")
    @MainActor
    func clipboardPauseResumeLifecycle() {
        let store = ClipboardHistoryStore()
        store.configure(enabled: true, paused: false, skipSecrets: true, autoClearMinutes: 5)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        _ = store.record(text: "meeting notes", now: t0)

        #expect(store.hasActivePollTimer == true)
        #expect(store.hasActiveAutoClearTimer == true)

        store.pause()
        #expect(store.isSuspended == true)
        #expect(store.isPaused == false)
        #expect(store.hasActivePollTimer == false)
        #expect(store.hasActiveAutoClearTimer == false)

        // Wake 10 minutes later: expired entry is purged and poll timer resumes.
        store.resume(now: t0.addingTimeInterval(600))
        #expect(store.isSuspended == false)
        #expect(store.entries.isEmpty == true)
        #expect(store.hasActivePollTimer == true)
        #expect(store.hasActiveAutoClearTimer == false)
        store.stop()
    }

    @Test("Clipboard secret filter allows ordinary URLs and paths while blocking PEM keys and Bearer tokens")
    func clipboardSecretFilterAccuracy() {
        // Ordinary URLs and file paths must not be dropped by password heuristics.
        #expect(ClipboardHistoryStore.shouldSkipSecret("https://scele.cs.ui.ac.id/course/view.php?id=4201") == false)
        #expect(ClipboardHistoryStore.shouldSkipSecret("https://github.com/org/Repo_Name/pull/123") == false)
        #expect(ClipboardHistoryStore.shouldSkipSecret("/Users/evans/Documents/Tugas_2026/Report_v1.pdf") == false)
        #expect(ClipboardHistoryStore.shouldSkipSecret("~/Projects/LumiLite/README.md") == false)

        // Credentials, PEM private keys, and Bearer tokens must be blocked.
        let pem = """
        -----BEGIN RSA PRIVATE KEY-----
        MIIEowIBAAKCAQEA7VJTUt9Us8cKjMzEfYyjiWA4R4/M2bS1GB4t7x1k2f3g4h5i
        -----END RSA PRIVATE KEY-----
        """
        #expect(ClipboardHistoryStore.shouldSkipSecret(pem) == true)
        #expect(ClipboardHistoryStore.shouldSkipSecret("Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.abc.def") == true)
        #expect(ClipboardHistoryStore.shouldSkipSecret("Authorization: Bearer super_secret_token_98765") == true)
        #expect(ClipboardHistoryStore.shouldSkipSecret("https://admin:SuperPass123!@example.com/private") == true)
        #expect(ClipboardHistoryStore.shouldSkipSecret("sk-live-1234567890abcdef") == true)
    }

    // MARK: - C1-04: Bounded Caches

    @Test("LRCLIBClient bounds memoryCache with LRU eviction")
    func lrclibMemoryCacheBoundedLRU() async {
        let client = LRCLIBClient(maxMemoryCacheEntries: 3)
        func makeResult(_ name: String) -> LyricsResult {
            LyricsResult(trackName: name, artistName: "Artist", duration: 180, syncedLines: [], plainLyrics: name)
        }

        await client.cacheResultForTesting(title: "Track 1", artist: "Artist", result: makeResult("Track 1"))
        await client.cacheResultForTesting(title: "Track 2", artist: "Artist", result: makeResult("Track 2"))
        await client.cacheResultForTesting(title: "Track 3", artist: "Artist", result: makeResult("Track 3"))
        #expect(await client.memoryCacheCount == 3)

        // Adding a 4th entry evicts the oldest ("Track 1").
        await client.cacheResultForTesting(title: "Track 4", artist: "Artist", result: makeResult("Track 4"))
        #expect(await client.memoryCacheCount == 3)
        #expect(await client.hasMemoryCached(title: "Track 1", artist: "Artist") == false)
        #expect(await client.hasMemoryCached(title: "Track 4", artist: "Artist") == true)
    }

    // MARK: - C2-01, C2-02: NowPlayingState & NowPlayingMonitor

    @Test("NowPlayingTrack identityKey excludes duration so jitter does not reset lyrics")
    func trackIdentityKeyIgnoresDuration() {
        let a = NowPlayingTrack(title: "Nights", artist: "Frank Ocean", duration: 307.0, source: .spotify)
        let b = NowPlayingTrack(title: "Nights", artist: "Frank Ocean", duration: 308.4, source: .spotify)
        #expect(a.identityKey == b.identityKey)

        let other = NowPlayingTrack(title: "Pink + White", artist: "Frank Ocean", duration: 307.0, source: .spotify)
        #expect(a.identityKey != other.identityKey)
    }

    @Test("NowPlayingMonitor tracks Automation -1743 denial independently per player")
    @MainActor
    func perPlayerAutomationDenial() {
        let monitor = NowPlayingMonitor()
        #expect(monitor.isAutomationDenied(for: .spotify) == false)
        #expect(monitor.isAutomationDenied(for: .appleMusic) == false)

        monitor.recordAutomationErrorForTesting(-1743, source: .spotify)
        #expect(monitor.isAutomationDenied(for: .spotify) == true)
        #expect(monitor.isAutomationDenied(for: .appleMusic) == false)

        // Non -1743 errors must not permanently deny automation.
        monitor.recordAutomationErrorForTesting(-1712, source: .appleMusic)
        #expect(monitor.isAutomationDenied(for: .appleMusic) == false)
    }

    @Test("NowPlayingMonitor delimiter preserves track metadata containing double pipes")
    @MainActor
    func unitSeparatorPreservesPipeMetadata() {
        let sep = "\u{1F}"
        let payload = ["playing", "A || B (Live)", "Artist || Guest", "Album || Deluxe", "210", "45.5"].joined(separator: sep)
        let parts = NowPlayingMonitor.parseDelimitedFields(payload)
        #expect(parts.count == 6)
        #expect(parts[1] == "A || B (Live)")
        #expect(parts[2] == "Artist || Guest")
        #expect(parts[3] == "Album || Deluxe")
    }

    @Test("NowPlayingMonitor rejects stale 4s drift check after user Seek or Back")
    @MainActor
    func driftCheckRejectsStaleEpochAfterControl() {
        let monitor = NowPlayingMonitor()
        let track = NowPlayingTrack(title: "Song", artist: "Artist", duration: 200, source: .spotify)
        monitor.applyStateForTesting(
            state: NowPlayingState(track: track, playbackState: .playing, anchorPosition: 50, anchorDate: Date())
        )

        let epochBeforeSeek = monitor.currentControlEpoch
        monitor.seek(to: 12)
        #expect(monitor.currentControlEpoch != epochBeforeSeek)
        #expect(monitor.shouldAcceptResyncResult(capturedEpoch: epochBeforeSeek, isDriftCheck: true) == false)
        #expect(monitor.shouldAcceptResyncResult(capturedEpoch: monitor.currentControlEpoch, isDriftCheck: true) == true)
        #expect(monitor.shouldAcceptResyncResult(capturedEpoch: epochBeforeSeek, isDriftCheck: false) == true)
    }

    @Test("NowPlayingMonitor downsamples oversized artwork data to bounded dimensions")
    func artworkDownsamplingReducesPixelSize() throws {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 512,
            pixelsHigh: 512,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let pngData = try #require(rep.representation(using: .png, properties: [:]))
        let downsampled = try #require(NowPlayingMonitor.downsampleArtwork(data: pngData, maxPixelSize: 160))
        #expect(downsampled.size.width <= 160)
        #expect(downsampled.size.height <= 160)
    }

    // MARK: - C6-02: LumiPixelRenderer Idle Cache Key

    @Test("LumiPixelRenderer canonical cache key prevents idle frame cache thrashing across ticks")
    func mascotIdleCacheKeyStability() {
        LumiPixelRenderer.clearRenderCache()
        let base = LumiRenderInput(body: false, fxList: [], tick: 0, elapsedSeconds: 0)
        let key0 = LumiPixelRenderer.cacheKey(for: base)

        for tick in 0..<200 {
            var frame = base
            frame.tick = tick
            frame.elapsedSeconds = Double(tick) * 0.08
            #expect(LumiPixelRenderer.cacheKey(for: frame) == key0)
            _ = LumiPixelRenderer.renderCGImage(state: frame)
        }
        #expect(LumiPixelRenderer.renderCacheCount == 1)

        // Full-body idle only varies on 1-bit shimmer parity (at most 2 cache entries across 200 ticks).
        LumiPixelRenderer.clearRenderCache()
        let bodyBase = LumiRenderInput(body: true, arms: "down", fxList: [], tick: 0, elapsedSeconds: 0)
        for tick in 0..<200 {
            var frame = bodyBase
            frame.tick = tick
            frame.elapsedSeconds = Double(tick) * 0.08
            _ = LumiPixelRenderer.renderCGImage(state: frame)
        }
        #expect(LumiPixelRenderer.renderCacheCount <= 2)
    }

    // MARK: - C6-01 & C6-03: SettingsCatalog Wiring, Search & Indonesian Copy

    @Test("SettingsCatalog hides unimplemented toggles while keeping wired classMode and Leave Lumi search")
    func settingsCatalogWiringAndSearch() throws {
        let ids = Set(SettingsCatalog.items.map(\.id))
        #expect(!ids.contains("popBrightness"))
        #expect(!ids.contains("followLocation"))
        #expect(!ids.contains("nextClass"))
        #expect(!ids.contains("wellbeing"))
        #expect(!ids.contains("lumiSpeak"))
        #expect(ids.contains("classMode"))

        let quitEN = try #require(SettingsCatalog.search("leave lumi"))
        #expect(quitEN[.general]?.contains(where: { $0.id == "quit" }) == true)
        let quitID = try #require(SettingsCatalog.search("keluar"))
        #expect(quitID[.general]?.contains(where: { $0.id == "quit" }) == true)
    }

    @Test("Every SettingsCatalog item with an English detail has an Indonesian detailID")
    func settingsCatalogIndonesianDetailsComplete() {
        for item in SettingsCatalog.items where !item.detail.isEmpty {
            #expect(!item.detailID.isEmpty, "Missing detailID for \(item.id)")
            #expect(item.detail(isID: true) == item.detailID)
            #expect(item.detail(isID: false) == item.detail)
        }
    }
}
