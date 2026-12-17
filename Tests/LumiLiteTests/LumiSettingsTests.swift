import Foundation
import Testing
@testable import LumiLiteCore

@Suite("LumiSettings & ClipboardPrivacy")
@MainActor
struct LumiSettingsTests {
    @Test("Default settings match lumi-ui-spec.md 1:1")
    func defaultSettingsMatchSpec() {
        let s = LumiSettings()

        // Appearance
        #expect(s.theme == .dark)
        #expect(s.glassTint == .auto)
        // 5E: Lumi's glassOpacity is derived from the single Liquid Glass transparency.
        #expect(abs(s.glassOpacity - GlassTransparency.lumiOpacity(forTransparency: LumiSettings.defaultLiquidGlassTransparency)) < 0.001)
        #expect(abs(s.liquidGlassTransparency - LumiSettings.defaultLiquidGlassTransparency) < 0.001)
        #expect(abs(LumiSettings.defaultLiquidGlassTransparency - 0.68) < 0.001)
        #expect(s.glassColor == .none)
        #expect(abs(s.glassShine - 1.0) < 0.001)
        #expect(s.gradientPreset == .accent)
        #expect(abs(s.gradientGrain - 0.32) < 0.001)
        #expect(s.accentHex == "#4ade80")
        #expect(s.accentFromMusic == true)

        // System pop-ups
        #expect(s.popVolume == true)
        #expect(s.popBrightness == true)
        #expect(s.popLockKeys == true)
        #expect(s.popCharging == true)

        // Resting pill
        #expect(s.idle == .lyrics)
        #expect(s.idleBars == true)
        #expect(s.eqStyle == .bars)
        #expect(s.eqColor == "art")
        #expect(s.clockSize == 15)
        #expect(abs(s.lyricOffset - 0.35) < 0.001)

        // Size (macOS defaults 480x304)
        #expect(abs(s.scale - 1.0) < 0.001)
        #expect(s.cardW == 480)
        #expect(s.cardFit == false)
        #expect(s.cardH == 304)

        // Motion & Sound
        #expect(s.anim == .bouncy)
        #expect(s.tabAnim == .slide)
        #expect(s.uiSounds == true)
        #expect(s.soundPack == .mech)
        #expect(abs(s.soundVolume - 1.0) < 0.001)
        #expect(s.typingSounds == true)

        // Pages (prompter, apps, shelf hidden by default)
        #expect(s.hiddenPages == ["prompter", "apps", "shelf"])
        #expect(!s.isPageVisible(.shelf))
        #expect(!s.isPageVisible(.apps))
        #expect(!s.isPageVisible(.prompter))
        #expect(s.isPageVisible(.settings))
        #expect(s.isPageVisible(.media))

        // Study & focus
        #expect(s.focusMute == true)
        #expect(s.classPill == true)
        #expect(s.classMode == true)
        #expect(s.deadlineAlert == true)
        #expect(s.wellbeing == true)
        #expect(s.pomodoro == PomodoroSettings(focus: 25, short: 5, long: 15, every: 4))

        // Clipboard privacy
        #expect(s.clipPaused == false)
        #expect(s.clipMask == false)
        #expect(s.clipSkipSecrets == true)
        #expect(s.clipAutoClear == 5)

        // General & Lumi
        #expect(s.language == .en)
        #expect(s.lumi == true)
        #expect(s.lumiNudges == true)
        #expect(s.lumiClock == true)
        #expect(s.lumiCalm == false)
        #expect(s.hideInFullscreen == true)
        #expect(s.smartMode == false)
        #expect(s.clock24 == true)
        #expect(s.fahrenheit == false)
        #expect(s.keepOpen == false)
        #expect(s.lumiLook == .classicDefault)
    }

    @Test("SettingsStore persists changes and enforces spec side effects")
    func settingsStorePersistenceAndSideEffects() throws {
        let suiteName = "com.lumilite.tests.settings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: defaults, key: "test.settings")
        // Choosing manual accent disables accentFromMusic
        store.setAccentHex("#60a5fa")
        #expect(store.settings.accentHex == "#60a5fa")
        #expect(store.settings.accentFromMusic == false)

        // Enabling studyPlan unhides calendar
        store.setPageVisible(.calendar, visible: false)
        #expect(!store.settings.isPageVisible(.calendar))
        store.setStudyPlan(true)
        #expect(store.settings.isPageVisible(.calendar))

        // Settings page can never be hidden
        store.setPageVisible(.settings, visible: false)
        #expect(store.settings.isPageVisible(.settings))

        // CallMe capped at 24 characters
        store.setCallMe("123456789012345678901234567890")
        #expect(store.settings.callMe.count == 24)

        // Reloading restores persisted values
        let reloaded = SettingsStore(userDefaults: defaults, key: "test.settings")
        #expect(reloaded.settings.accentHex == "#60a5fa")
        #expect(reloaded.settings.accentFromMusic == false)
        #expect(reloaded.settings.callMe.count == 24)
    }

    @Test("LiquidGlassTransparency clamps out-of-range/NaN values and persists via SettingsStore")
    func liquidGlassTransparencyClampingAndPersistence() throws {
        #expect(abs(LumiSettings.clampedLiquidGlassTransparency(-0.5) - LumiSettings.minLiquidGlassTransparency) < 0.0001)
        #expect(abs(LumiSettings.clampedLiquidGlassTransparency(1.5) - LumiSettings.maxLiquidGlassTransparency) < 0.0001)
        #expect(abs(LumiSettings.clampedLiquidGlassTransparency(.nan) - LumiSettings.defaultLiquidGlassTransparency) < 0.0001)
        #expect(abs(LumiSettings.clampedLiquidGlassTransparency(.infinity) - LumiSettings.defaultLiquidGlassTransparency) < 0.0001)
        #expect(abs(LumiSettings.clampedLiquidGlassTransparency(0.52) - 0.52) < 0.0001)

        let legacyData = Data("{\"theme\":\"glass\"}".utf8)
        let decodedLegacy = try JSONDecoder().decode(LumiSettings.self, from: legacyData)
        #expect(abs(decodedLegacy.liquidGlassTransparency - LumiSettings.defaultLiquidGlassTransparency) < 0.0001)

        let outOfRangeData = Data("{\"liquidGlassTransparency\":2.5}".utf8)
        let decodedClamped = try JSONDecoder().decode(LumiSettings.self, from: outOfRangeData)
        #expect(abs(decodedClamped.liquidGlassTransparency - LumiSettings.maxLiquidGlassTransparency) < 0.0001)

        let suiteName = "com.lumilite.tests.glass.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: defaults, key: "test.glass.settings")
        store.setLiquidGlassTransparency(0.82)
        #expect(abs(store.settings.liquidGlassTransparency - 0.82) < 0.0001)

        let reloaded = SettingsStore(userDefaults: defaults, key: "test.glass.settings")
        #expect(abs(reloaded.settings.liquidGlassTransparency - 0.82) < 0.0001)

        reloaded.resetLiquidGlassTransparency()
        #expect(abs(reloaded.settings.liquidGlassTransparency - LumiSettings.defaultLiquidGlassTransparency) < 0.0001)
    }

    @Test("ClipboardHistoryStore enforces secret skipping, max 10 items, 600 chars, and auto-clear")
    func clipboardPrivacyRules() {
        let store = ClipboardHistoryStore()
        store.configure(enabled: false, paused: true, skipSecrets: true, autoClearMinutes: 5)
        #expect(!store.hasActivePollTimer)

        // Known secret prefixes & strong passwords must be skipped
        #expect(!store.record(text: "sk-proj-1234567890abcdef"))
        #expect(!store.record(text: "ghp_secretToken123456789"))
        #expect(!store.record(text: "AKIAIOSFODNN7EXAMPLE"))
        #expect(!store.record(text: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"))
        #expect(!store.record(text: "P@ssw0rd!2026"))
        #expect(store.entries.isEmpty)

        // Normal text is kept and capped at 600 chars and 10 items
        let longText = String(repeating: "a ", count: 400)
        #expect(store.record(text: longText))
        #expect(store.entries[0].text.count <= ClipboardHistoryStore.maxCharacters)

        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 1...12 {
            #expect(store.record(text: "clipboard item \(i)", now: baseDate))
        }
        #expect(store.entries.count == ClipboardHistoryStore.maxItems)

        // Auto-clear purges entries older than 5 minutes
        store.purgeExpired(now: baseDate.addingTimeInterval(6 * 60))
        #expect(store.entries.isEmpty)
        #expect(!store.hasActiveAutoClearTimer)
    }
}
