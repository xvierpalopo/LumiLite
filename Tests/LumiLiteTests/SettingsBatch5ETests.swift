import Foundation
import Testing
@testable import LumiLiteCore

// MARK: - Semver

@Suite("5E · SemanticVersion")
struct SemanticVersionTests {
    @Test func parsesTagsAndBundleStrings() throws {
        #expect(SemanticVersion("v1.2.3") == SemanticVersion(major: 1, minor: 2, patch: 3))
        #expect(SemanticVersion("0.1") == SemanticVersion(major: 0, minor: 1, patch: 0))
        #expect(SemanticVersion("V2") == SemanticVersion(major: 2))
        #expect(SemanticVersion("1.0.0-beta.2+exp.sha") == SemanticVersion(major: 1, prerelease: ["beta", "2"]))
        #expect(SemanticVersion(" 0.1.0-beta ")?.isPrerelease == true)
    }

    @Test func rejectsGarbage() {
        for bad in ["", "v", "1.2.3.4", "1..2", "a.b.c", "1.2.x", "1.0.0-", "1.0.0-beta..1", "١.٢.٣"] {
            #expect(SemanticVersion(bad) == nil, "\(bad)")
        }
    }

    @Test func ordersPerSemver2() throws {
        let ordered = ["1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta", "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0", "1.0.1", "1.1.0", "2.0.0"]
            .map { SemanticVersion($0)! }
        for (a, b) in zip(ordered, ordered.dropFirst()) {
            #expect(a < b, "\(a) < \(b)")
            #expect(!(b < a))
        }
        #expect(SemanticVersion("0.1.0-beta")! < SemanticVersion("v0.1.0")!)
        #expect(SemanticVersion("1.10.0")! > SemanticVersion("1.9.9")!)
    }
}

// MARK: - GitHub release parsing

private func releaseJSON(tag: String, prerelease: Bool = false, draft: Bool = false, html: String? = nil, assets: [(String, String)] = []) -> String {
    let page = html ?? "https://github.com/xvierpalopo/LumiLite/releases/tag/\(tag)"
    let assetJSON = assets.map { #"{"name":"\#($0.0)","browser_download_url":"\#($0.1)"}"# }.joined(separator: ",")
    return ###"{"tag_name":"\###(tag)","name":"Lumi Lite \###(tag)","body":"## What's new\r\n- **Settings** sidebar\n* Updates page\n\n---\nThanks","html_url":"\###(page)","draft":\###(draft),"prerelease":\###(prerelease),"published_at":"2026-12-01T10:00:00Z","assets":[\###(assetJSON)]}"###
}

@Suite("5E · GitHub release parsing")
struct GitHubReleaseParserTests {
    @Test func parsesLatestWithDMG() throws {
        let json = releaseJSON(tag: "v0.2.0", assets: [
            ("LumiLite-macOS-arm64.zip", "https://github.com/xvierpalopo/LumiLite/releases/download/v0.2.0/LumiLite-macOS-arm64.zip"),
            ("LumiLite-macOS-arm64.dmg", "https://github.com/xvierpalopo/LumiLite/releases/download/v0.2.0/LumiLite-macOS-arm64.dmg")
        ])
        let release = try #require(try GitHubReleaseParser.parseRelease(Data(json.utf8)))
        #expect(release.version == SemanticVersion("0.2.0"))
        #expect(release.dmgURL?.lastPathComponent == "LumiLite-macOS-arm64.dmg")
        #expect(release.pageURL.absoluteString.hasSuffix("/releases/tag/v0.2.0"))
        #expect(release.publishedAt != nil)
        #expect(release.notesSummary() == "What's new\n• Settings sidebar\n• Updates page\nThanks")
    }

    @Test func untrustedLinksAreDropped() throws {
        let evil = releaseJSON(tag: "v9.9.9", html: "https://evil.example/LumiLite", assets: [("x.dmg", "https://github.com/xvierpalopo/LumiLite/releases/download/v9/x.dmg")])
        #expect(try GitHubReleaseParser.parseRelease(Data(evil.utf8)) == nil)

        let otherRepoAsset = releaseJSON(tag: "v1.0.0", assets: [("x.dmg", "https://github.com/someone/Else/releases/download/v1/x.dmg")])
        #expect(try GitHubReleaseParser.parseRelease(Data(otherRepoAsset.utf8))?.dmgURL == nil)
        #expect(GitHubReleaseParser.trustedURL("http://github.com/xvierpalopo/LumiLite/releases") == nil)
        #expect(GitHubReleaseParser.trustedURL("https://github.com.evil.io/xvierpalopo/LumiLite/") == nil)
    }

    @Test func newestSkipsDraftsAndPrefersStable() throws {
        let list = "[" + [
            releaseJSON(tag: "v0.3.0-beta", prerelease: true),
            releaseJSON(tag: "v0.4.0", draft: true),
            releaseJSON(tag: "v0.2.1"),
            releaseJSON(tag: "v0.2.0")
        ].joined(separator: ",") + "]"
        let releases = try GitHubReleaseParser.parseReleaseList(Data(list.utf8))
        #expect(releases.count == 3)
        #expect(GitHubReleaseParser.newest(in: releases, includePrereleases: false)?.tagName == "v0.2.1")
        #expect(GitHubReleaseParser.newest(in: releases, includePrereleases: true)?.tagName == "v0.3.0-beta")
        let onlyBeta = releases.filter(\.isPrerelease)
        #expect(GitHubReleaseParser.newest(in: onlyBeta, includePrereleases: false)?.tagName == "v0.3.0-beta")
    }
}

// MARK: - UpdateChecker (network stubbed)

private final class StubServer: @unchecked Sendable {
    var routes: [String: (Int, String)] = [:]
    var error: URLError?
    private(set) var requests: [URLRequest] = []
    private let lock = NSLock()

    func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        lock.lock(); requests.append(request); lock.unlock()
        if let error { throw error }
        let key = request.url!.path + (request.url!.query.map { "?" + $0 } ?? "")
        let (code, body) = routes[key] ?? (404, "{}")
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}

private let latestPath = "/repos/xvierpalopo/LumiLite/releases/latest"
private let listPath = "/repos/xvierpalopo/LumiLite/releases?per_page=10"

@MainActor
private func makeChecker(_ version: String, _ server: StubServer, defaults: UserDefaults? = nil, now: @escaping () -> Date = Date.init) -> UpdateChecker {
    let d = defaults ?? UserDefaults(suiteName: "lumilite-updates-\(UUID().uuidString)")!
    return UpdateChecker(currentVersion: version, defaults: d, now: now, fetch: { try await server.fetch($0) })
}

@Suite("5E · UpdateChecker")
@MainActor
struct UpdateCheckerTests {
    @Test func reportsUpdateAvailable() async throws {
        let server = StubServer()
        server.routes[latestPath] = (200, releaseJSON(tag: "v0.2.0"))
        let checker = makeChecker("0.1.0", server)
        checker.check()
        #expect(checker.status == .checking)
        await checker.waitForCheck()
        #expect(checker.availableRelease?.tagName == "v0.2.0")
        #expect(checker.status.title(currentVersion: "0.1.0") == "v0.2.0 available")
        let request = try #require(server.requests.first)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.url == GitHubReleaseParser.latestURL)
    }

    @Test func upToDateWhenSameOrOlder() async {
        let server = StubServer()
        server.routes[latestPath] = (200, releaseJSON(tag: "v0.1.0"))
        let checker = makeChecker("0.1.0", server)
        checker.check(); await checker.waitForCheck()
        #expect(checker.status == .upToDate)
        #expect(checker.status.title(currentVersion: "0.1.0") == "You're up to date")
    }

    @Test func notFoundFallsBackToPrereleases() async {
        let server = StubServer()
        server.routes[listPath] = (200, "[" + releaseJSON(tag: "v0.1.0-beta", prerelease: true) + "]")
        let older = makeChecker("0.0.9", server)
        older.check(); await older.waitForCheck()
        #expect(older.availableRelease?.tagName == "v0.1.0-beta")

        let empty = StubServer()
        empty.routes[listPath] = (200, "[]")
        let none = makeChecker("0.1.0", empty)
        none.check(); await none.waitForCheck()
        #expect(none.status == .noRelease)
    }

    @Test func betaBuildSeesNewerBeta() async {
        let server = StubServer()
        server.routes[latestPath] = (200, releaseJSON(tag: "v0.1.0"))
        server.routes[listPath] = (200, "[" + releaseJSON(tag: "v0.2.0-beta", prerelease: true) + "]")
        let checker = makeChecker("0.1.0-beta", server)
        checker.check(); await checker.waitForCheck()
        #expect(checker.availableRelease?.tagName == "v0.2.0-beta")
    }

    @Test func offlineAndErrorsAreHonest() async {
        let offline = StubServer()
        offline.error = URLError(.notConnectedToInternet)
        let a = makeChecker("0.1.0", offline)
        a.check(); await a.waitForCheck()
        #expect(a.status == .offline)

        let limited = StubServer()
        limited.routes[latestPath] = (403, "{}")
        let b = makeChecker("0.1.0", limited)
        b.check(); await b.waitForCheck()
        if case .failed = b.status {} else { Issue.record("expected failed, got \(b.status)") }

        let broken = StubServer()
        broken.routes[latestPath] = (200, "not json")
        let c = makeChecker("0.1.0", broken)
        c.check(); await c.waitForCheck()
        #expect(c.status == .failed("Couldn't read the release info"))
    }

    @Test func checkIfStaleUsesCacheAndNoPolling() async {
        let server = StubServer()
        server.routes[latestPath] = (200, releaseJSON(tag: "v0.2.0"))
        let defaults = UserDefaults(suiteName: "lumilite-updates-\(UUID().uuidString)")!
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let checker = makeChecker("0.1.0", server, defaults: defaults, now: { clock })
        checker.checkIfStale(); await checker.waitForCheck()
        #expect(server.requests.count == 1)

        clock.addTimeInterval(60)
        checker.checkIfStale(); await checker.waitForCheck()
        #expect(server.requests.count == 1, "fresh cache: no second request")

        // A new launch restores the cached answer without touching the network.
        let relaunched = makeChecker("0.1.0", server, defaults: defaults, now: { clock })
        #expect(relaunched.availableRelease?.tagName == "v0.2.0")
        #expect(server.requests.count == 1)

        clock.addTimeInterval(UpdateChecker.cacheLifetime + 1)
        relaunched.checkIfStale(); await relaunched.waitForCheck()
        #expect(server.requests.count == 2)

        // Cache from another app version is ignored.
        let upgraded = makeChecker("0.2.0", server, defaults: defaults, now: { clock })
        #expect(upgraded.status == .idle)
    }

    @Test func secondTapWhileCheckingIsIgnored() async {
        let server = StubServer()
        server.routes[latestPath] = (200, releaseJSON(tag: "v0.1.0"))
        let checker = makeChecker("0.1.0", server)
        checker.check(); checker.check(); checker.check()
        await checker.waitForCheck()
        #expect(server.requests.count == 1)
    }
}

// MARK: - Settings catalog

@Suite("5E · Settings catalog (5 categories, 14 groups)")
struct SettingsCatalogTests {
    @Test func structureMatchesLumi() {
        #expect(SettingsCatalog.categories.map(\.title) == ["General", "Appearance", "Sound and calls", "Pages", "Privacy"])
        #expect(SettingsCatalog.categories.map(\.colorHex) == ["#8e8e93", "#0a84ff", "#ff453a", "#ff9f0a", "#30d158"])
        let groupIDs = SettingsCatalog.categories.flatMap(\.groups)
        #expect(groupIDs.count == 14)
        #expect(Set(groupIDs).count == 14)
        #expect(Set(groupIDs) == Set(SettingsGroupID.allCases))
        #expect(SettingsCatalog.visibleGroups(in: .general).map(\.title) == ["General", "Updates"], "Experiments stays hidden like Lumi v1.0.5")
        #expect(SettingsCatalog.visibleGroups(in: .appearance).map(\.title) == ["Appearance", "Resting pill", "System pop-ups", "Size", "Motion"])
        #expect(SettingsCatalog.visibleGroups(in: .soundAndCalls).map(\.title) == ["Sound", "Calls"])
        #expect(SettingsCatalog.visibleGroups(in: .privacy).map(\.title) == ["Study and focus", "Chat privacy", "Clipboard privacy"])
        for group in SettingsCatalog.groups { #expect(SettingsCatalog.category(group.category).groups.contains(group.id)) }
    }

    @Test func hintsMatchLumi() {
        #expect(SettingsCatalog.group(.general).hint == "Startup, setup guide, Lumi and weather")
        #expect(SettingsCatalog.group(.sound).hint == "Sound effects, typing and message sounds")
        #expect(SettingsCatalog.group(.studyAndFocus).hint == "Focus, class and break reminders")
        #expect(SettingsCatalog.group(.updates).hint == "Check for a new version")
        #expect(SettingsCatalog.group(.calls).hint == "Your microphone and speaker")
    }

    @Test func previouslyMissingItemsAreInTheRightGroups() {
        let placement: [String: SettingsGroupID] = [
            "setupGuide": .general, "checkUpdates": .updates, "eqColor": .restingPill, "chatAnim": .motion,
            "messageSound": .sound, "microphone": .calls, "speaker": .calls, "deviceNames": .calls,
            "shareStudy": .studyAndFocus, "readReceipts": .chatPrivacy
        ]
        for (id, group) in placement {
            #expect(SettingsCatalog.items.first { $0.id == id }?.group == group, "\(id)")
        }
        #expect(Set(SettingsCatalog.items.map(\.id)).count == SettingsCatalog.items.count, "item ids unique")
        for group in SettingsCatalog.groups where !group.isHidden {
            #expect(!SettingsCatalog.items(in: group.id).isEmpty, "\(group.id) has searchable items")
        }
    }

    @Test func lumiLiteExtrasLiveInsideLumiGroups() {
        let extras = SettingsCatalog.items.filter(\.isLumiLiteExtra)
        #expect(Set(extras.map(\.id)) == ["campusAccounts", "glassClarity", "hoverPeek", "marquee"])
        #expect(extras.allSatisfy { !SettingsCatalog.group($0.group).isHidden })
        // Docking, launch at login and weather alerts are searchable from their Lumi rows.
        #expect(SettingsCatalog.search("magnetic")?[.restingPill]?.map(\.id) == ["position"])
        #expect(SettingsCatalog.search("smappservice")?[.general]?.map(\.id) == ["openAtLogin"])
        #expect(SettingsCatalog.search("bmkg")?[.general]?.map(\.id) == ["weatherAlerts"])
        #expect(SettingsCatalog.search("sibangku")?[.general]?.map(\.id) == ["campusAccounts"])
    }

    @Test func searchAcrossLanguagesAndCategories() throws {
        #expect(SettingsCatalog.search("   ") == nil)
        #expect(SettingsCatalog.search("read receipts")?.keys.sorted { $0.rawValue < $1.rawValue } == [.chatPrivacy])
        #expect(SettingsCatalog.search("tanda dibaca")?[.chatPrivacy]?.first?.id == "readReceipts")
        #expect(SettingsCatalog.search("MIKROFON")?[.calls]?.first?.id == "microphone")
        // Category name narrows: "privacy clipboard" → only clipboard privacy group.
        let hits = try #require(SettingsCatalog.orderedSearchGroups("privacy pause"))
        #expect(hits.map(\.0.id) == [.clipboardPrivacy])
        // Ordered like the sidebar.
        let equalizer = try #require(SettingsCatalog.orderedSearchGroups("colour"))
        #expect(equalizer.map(\.0.id).first == .appearance)
        #expect(SettingsCatalog.search("zzzz-nothing")?.isEmpty == true, "empty → 'No settings match'")
        #expect(SettingsCatalog.search("experiments")?.isEmpty == true, "hidden group never matches")
    }
}

// MARK: - Glass unification & equalizer colour

@Suite("5E · Glass + Liquid Glass unification")
struct GlassTransparencyTests {
    @Test func mapsBothScalesConsistently() {
        #expect(GlassTransparency.lumiOpacity(forTransparency: 0.15) == 0.95)
        #expect(GlassTransparency.lumiOpacity(forTransparency: 0.85) == 0.70)
        #expect(GlassTransparency.transparency(forLumiOpacity: 0.95) == 0.15)
        #expect(GlassTransparency.transparency(forLumiOpacity: 0.70) == 0.85)
        #expect(GlassTransparency.transparency(forLumiOpacity: 0.80) == 0.57)
        for t in stride(from: 0.15, through: 0.85, by: 0.05) {
            let back = GlassTransparency.transparency(forLumiOpacity: GlassTransparency.lumiOpacity(forTransparency: t))
            #expect(abs(back - t) < 0.005)
        }
        #expect(GlassTransparency.transparency(forLumiOpacity: .nan) == LumiSettings.defaultLiquidGlassTransparency)
        #expect(GlassTransparency.lumiOpacity(forTransparency: 5) == 0.70, "clamped")
    }

    @Test func migrationKeepsUserChoice() {
        #expect(GlassTransparency.migrated(storedTransparency: 0.40, storedLumiOpacity: 0.95) == 0.40, "saved Liquid Glass wins")
        #expect(GlassTransparency.migrated(storedTransparency: nil, storedLumiOpacity: 0.70) == 0.85, "Lumi-only file converted")
        #expect(GlassTransparency.migrated(storedTransparency: nil, storedLumiOpacity: nil) == LumiSettings.defaultLiquidGlassTransparency)
        #expect(GlassTransparency.migrated(storedTransparency: 0.01, storedLumiOpacity: nil) == LumiSettings.minLiquidGlassTransparency)
    }

    @Test func clarityPresets() {
        #expect(GlassTransparency.Clarity.allCases.map { $0.title(isID: false) } == ["Frosted", "Clear", "Crystal"])
        #expect(GlassTransparency.clarity(for: LumiSettings.defaultLiquidGlassTransparency) == .clear)
        #expect(GlassTransparency.clarity(for: 0.26) == .frosted)
        #expect(GlassTransparency.clarity(for: 0.50) == nil)
        #expect(GlassTransparency.Clarity.allCases.allSatisfy { GlassTransparency.range.contains($0.transparency) })
        #expect(GlassTransparency.percentLabel(0.684) == "68%")
    }
}

@Suite("5E · Equalizer colour")
struct EqualizerColorTests {
    @Test func choiceRoundTrip() {
        #expect(EqualizerColorChoice(raw: "art") == .album)
        #expect(EqualizerColorChoice(raw: "accent") == .accent)
        #expect(EqualizerColorChoice(raw: "#F472B6") == .custom("#f472b6"))
        #expect(EqualizerColorChoice(raw: "abc") == .custom("#aabbcc"))
        #expect(EqualizerColorChoice(raw: "rainbow") == .album, "invalid value falls back to the default")
        #expect(EqualizerColorChoice.custom("#123456").raw == "#123456")
    }

    @Test func customWinsOverMatchAccentToMusic() {
        let custom = EqualizerColorResolver.resolve(eqColor: "#ff0000", accentHex: "#4ade80", accentFromMusic: true, isMusicPlaying: true, dominantHue: 200)
        #expect(custom == RGBColorComponents(r: 1, g: 0, b: 0))
    }

    @Test func albumUsesArtworkThenAccent() {
        let art = EqualizerColorResolver.resolve(eqColor: "art", accentHex: "#4ade80", accentFromMusic: false, isMusicPlaying: true, dominantHue: 120)
        #expect(art == RGBColorComponents.fromHSL(hue: 120, saturation: 0.90, lightness: 0.70))
        let noArt = EqualizerColorResolver.resolve(eqColor: "art", accentHex: "#60a5fa", accentFromMusic: false, isMusicPlaying: true, dominantHue: nil)
        #expect(noArt == RGBColorComponents.fromHex("#60a5fa"))
    }

    @Test func accentFollowsMusicOnlyWhenEnabledAndPlaying() {
        let following = EqualizerColorResolver.resolve(eqColor: "accent", accentHex: "#60a5fa", accentFromMusic: true, isMusicPlaying: true, dominantHue: 30)
        #expect(following == RGBColorComponents.fromHSL(hue: 30, saturation: 0.78, lightness: 0.62))
        let paused = EqualizerColorResolver.resolve(eqColor: "accent", accentHex: "#60a5fa", accentFromMusic: true, isMusicPlaying: false, dominantHue: 30)
        #expect(paused == RGBColorComponents.fromHex("#60a5fa"))
        let off = EqualizerColorResolver.resolve(eqColor: "accent", accentHex: "#60a5fa", accentFromMusic: false, isMusicPlaying: true, dominantHue: 30)
        #expect(off == RGBColorComponents.fromHex("#60a5fa"))
    }
}

// MARK: - Setup tour

@Suite("5E · Setup guide tour")
struct SetupTourTests {
    @Test func coversTheMainInteractions() {
        let ids = SetupTour.steps.map(\.id)
        for required in ["open", "dock", "peek", "campus", "today", "settings"] { #expect(ids.contains(required)) }
        #expect(Set(ids).count == ids.count)
        #expect(SetupTour.steps.allSatisfy { !$0.title(isID: true).isEmpty && !$0.body(isID: true).isEmpty })
        #expect(SetupTour.steps.first { $0.id == "campus" }?.body.contains("SIBANGKU") == true)
    }

    @Test func progressClamps() {
        var p = SetupTourProgress()
        #expect(p.isFirst)
        p.back()
        #expect(p.index == 0)
        for _ in 0..<50 { p.next() }
        #expect(p.isLast)
        #expect(p.step.id == SetupTour.steps.last?.id)
        #expect(SetupTourProgress(index: 99).isLast)
    }

    @Test func completionIsRemembered() {
        let d = UserDefaults(suiteName: "lumilite-tour-\(UUID().uuidString)")!
        #expect(!SetupTourRecord.isCompleted(d))
        SetupTourRecord.markCompleted(d)
        #expect(SetupTourRecord.isCompleted(d))
    }
}

// MARK: - LumiSettings migration & wiring state

@Suite("5E · LumiSettings migration and new settings state")
struct LumiSettingsBatch5ETests {
    @Test func lumiOnlyGlassOpacityMigratesToUnifiedTransparency() throws {
        let lumiShaped = Data(#"{"theme":"glass","glassOpacity":0.70}"#.utf8)
        let decoded = try JSONDecoder().decode(LumiSettings.self, from: lumiShaped)
        #expect(decoded.theme == .glass)
        #expect(decoded.liquidGlassTransparency == 0.85)
        #expect(decoded.glassOpacity == 0.70)
    }

    @Test func savedLiquidGlassWinsAndOpacityFollowsIt() throws {
        let saved = Data(#"{"liquidGlassTransparency":0.25,"glassOpacity":0.70}"#.utf8)
        var decoded = try JSONDecoder().decode(LumiSettings.self, from: saved)
        #expect(decoded.liquidGlassTransparency == 0.25)
        #expect(decoded.glassOpacity == GlassTransparency.lumiOpacity(forTransparency: 0.25))
        decoded.liquidGlassTransparency = 0.85
        #expect(decoded.glassOpacity == 0.70, "one source of truth: opacity tracks transparency")
        let roundTrip = try JSONDecoder().decode(LumiSettings.self, from: JSONEncoder().encode(decoded))
        #expect(roundTrip.liquidGlassTransparency == 0.85)
    }

    @Test func emptyFileKeepsLumiDefaultsForNewKeys() throws {
        let decoded = try JSONDecoder().decode(LumiSettings.self, from: Data("{}".utf8))
        #expect(decoded.eqColor == "art")
        #expect(decoded.chatAnim == .slide)
        #expect(decoded.messageSound)
        #expect(decoded.readReceipts)
        #expect(decoded.callMicId.isEmpty && decoded.callSpeakerId.isEmpty)
        #expect(decoded.liquidGlassTransparency == LumiSettings.defaultLiquidGlassTransparency)
    }

    @Test func customEqualizerColourSurvivesRoundTrip() throws {
        var s = LumiSettings()
        s.eqColor = EqualizerColorChoice.custom("#f472b6").raw
        let back = try JSONDecoder().decode(LumiSettings.self, from: JSONEncoder().encode(s))
        #expect(EqualizerColorChoice(raw: back.eqColor) == .custom("#f472b6"))
    }
}

@Suite("5E · Pages › Campus sub-pages")
struct CampusPagesVisibilityTests {
    @Test func fasilkomOffersAllLumiCampusPagesAndHidesPerToggle() {
        var s = LumiSettings()
        let all = CampusSubPage.visiblePages(campus: .ui, uiFacultyMode: .fasilkom, hiddenPages: s.hiddenPages)
        #expect(Array(all.prefix(4)) == [.classes, .due, .exams, .inbox])

        s.setCampusSubPage(.exams, visible: false)
        s.setCampusSubPage(.inbox, visible: false)
        s.setCampusSubPage(.inbox, visible: false)
        #expect(s.hiddenPages.filter { $0 == "inbox" }.count == 1, "no duplicates")
        let filtered = CampusSubPage.visiblePages(campus: .ui, uiFacultyMode: .fasilkom, hiddenPages: s.hiddenPages)
        #expect(!filtered.contains(.exams) && !filtered.contains(.inbox))
        #expect(s.isPageVisible(.deadlines), "campus dock page stays while Classes/Due are on")

        s.setCampusSubPage(.exams, visible: true)
        #expect(s.isCampusSubPageVisible(.exams))
    }

    @Test func hidingClassesAndDueHidesTheCampusDockPage() {
        var s = LumiSettings()
        s.setCampusSubPage(.classes, visible: false)
        #expect(s.isPageVisible(.deadlines))
        s.setCampusSubPage(.due, visible: false)
        #expect(!s.isPageVisible(.deadlines))
    }

    @Test func itbHasNoMoodlePages() {
        #expect(CampusSubPage.visiblePages(campus: .itb, uiFacultyMode: .fasilkom, hiddenPages: []) == [.classes, .due])
    }
}

@Suite("5E · Calls device selection")
struct CallDeviceSelectionTests {
    let devices = [AudioDevice(uid: "BuiltInMic", name: "MacBook Pro Microphone"), AudioDevice(uid: "USB-1", name: "Yeti")]

    @Test func resolvesSavedUID() {
        #expect(CallDeviceSelection.resolve(savedUID: "", in: devices) == .systemDefault)
        #expect(CallDeviceSelection.resolve(savedUID: "USB-1", in: devices) == .device(devices[1]))
        #expect(CallDeviceSelection.resolve(savedUID: "gone", in: devices) == .missing(uid: "gone"))
    }

    @Test func engineGetsNameOrDefault() {
        #expect(CallDeviceSelection.resolve(savedUID: "USB-1", in: devices).engineLabel == "Yeti")
        #expect(CallDeviceSelection.resolve(savedUID: "gone", in: devices).engineLabel == nil, "unplugged → system default")
        #expect(CallDeviceSelection.systemDefault.engineLabel == nil)
    }

    @Test func liveHALEnumerationIsWellFormed() {
        // Real CoreAudio read (no permission needed). CI machines may have no devices: only shape is asserted.
        for device in AudioDeviceCatalog.devices(.input) + AudioDeviceCatalog.devices(.output) {
            #expect(!device.uid.isEmpty && !device.name.isEmpty)
        }
        #expect(AudioDeviceCatalog.name(forUID: "", direction: .input) == nil)
    }
}

@Suite("5E · Chat privacy persistence")
@MainActor
struct ChatPrivacyPersistenceTests {
    @Test func readReceiptsPersistInPrivacyFlags() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lumilite-5e-\(UUID().uuidString)")
        let tracker = LocalStudyTrackerStore(directoryURL: dir)
        #expect(tracker.privacy.readReceipts)
        tracker.setReadReceipts(false)
        #expect(!tracker.privacy.readReceipts)
        let reloaded = LocalStudyTrackerStore(directoryURL: dir)
        #expect(!reloaded.privacy.readReceipts)
        try? FileManager.default.removeItem(at: dir)
    }
}
