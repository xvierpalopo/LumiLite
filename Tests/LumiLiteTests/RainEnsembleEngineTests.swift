import Foundation
import Testing
@testable import LumiLiteCore

@Suite("RainEnsembleEngine")
struct RainEnsembleEngineTests {
    @Test("Merges Open-Meteo and BMKG within 90 minute window")
    func mergeCombinesOpenMeteoAndBMKGWithin90MinWindow() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let omSlots = [
            OpenMeteoMinuteSlot(date: base, modelPrecipitationsMM: [0.2, 0.3, 0.4, 0.5, 0.1, 0.0])
        ]
        // tp = 2.4 mm/3h => 2.4 / 12 = 0.20 mm/15m
        let bmkgSlots = [
            BMKGForecastSlot(date: base.addingTimeInterval(1800), precipitation3hMM: 2.4, weatherCode: 61, descriptionEN: "Light Rain")
        ]

        let merged = RainEnsembleEngine.merge(openMeteoSlots: omSlots, bmkgSlots: bmkgSlots)
        #expect(merged.count == 1)
        #expect(merged[0].sourceCount == 7)
        // Sorted: [0.0, 0.1, 0.2, 0.2, 0.3, 0.4, 0.5] => median = 0.2, wet (>= 0.12) = 5/7
        #expect(abs(merged[0].medianMM - 0.2) < 0.001)
        #expect(abs(merged[0].chance - (5.0 / 7.0)) < 0.001)
        #expect(merged[0].isWet)
    }

    @Test("Single dry slot bridges but two dry slots split sessions")
    func singleDrySlotBridgesButTwoDrySlotsSplitSessions() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        func slot(_ idx: Int, mm: Double, chance: Double = 0.85) -> MergedRainSlot {
            MergedRainSlot(date: base.addingTimeInterval(Double(idx) * 900), medianMM: mm, chance: chance, sourceCount: 7)
        }

        let slots = [
            slot(0, mm: 0.5),
            slot(1, mm: 0.0, chance: 0.0),
            slot(2, mm: 1.0),
            slot(3, mm: 0.0, chance: 0.0),
            slot(4, mm: 0.0, chance: 0.0),
            slot(5, mm: 2.0)
        ]

        let windows = RainEnsembleEngine.detectRainWindows(from: slots)
        #expect(windows.count == 2)
        #expect(windows[0].intensity == .moderate)
        #expect(windows[0].isConfident)
        #expect(windows[1].intensity == .heavy)
    }

    @Test("Produces umbrella class alert when class overlaps rain window")
    func umbrellaClassAlertWhenClassOverlapsRainWindow() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let window = RainWindow(
            start: now.addingTimeInterval(3600),
            end: now.addingTimeInterval(7200),
            peakRateMMPerHour: 4.5,
            maxChance: 0.85,
            intensity: .moderate
        )
        let alert = RainEnsembleEngine.buildAlert(
            windows: [window],
            now: now,
            upcomingClassName: "Sistem Operasi",
            upcomingClassStart: now.addingTimeInterval(4500)
        )

        #expect(alert.umbrellaClassPrompt == "Bring an umbrella to Sistem Operasi")
    }
}
