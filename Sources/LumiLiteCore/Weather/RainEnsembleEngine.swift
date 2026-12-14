import Foundation

public enum RainEnsembleEngine {
    public static let wetThresholdMMPer15Min: Double = 0.12
    public static let confidentChanceThreshold: Double = 0.7
    public static let bmkgMatchWindowSeconds: TimeInterval = 5400 // 90 minutes
    public static let slotDurationSeconds: TimeInterval = 900 // 15 minutes

    public static func merge(
        openMeteoSlots: [OpenMeteoMinuteSlot],
        bmkgSlots: [BMKGForecastSlot]
    ) -> [MergedRainSlot] {
        openMeteoSlots.compactMap { omSlot -> MergedRainSlot? in
            var sources = omSlot.modelPrecipitationsMM

            if let nearestBMKG = findNearestBMKG(for: omSlot.date, in: bmkgSlots) {
                let bmkg15Min = max(nearestBMKG.precipitation3hMM / 12.0, nearestBMKG.isWet ? wetThresholdMMPer15Min : 0.0)
                sources.append(bmkg15Min)
            }

            guard !sources.isEmpty else { return nil }
            let medianValue = median(of: sources)
            let wetCount = sources.filter { $0 >= wetThresholdMMPer15Min }.count
            let chance = Double(wetCount) / Double(sources.count)

            return MergedRainSlot(
                date: omSlot.date,
                medianMM: medianValue,
                chance: chance,
                sourceCount: sources.count
            )
        }
    }

    public static func detectRainWindows(from slots: [MergedRainSlot]) -> [RainWindow] {
        let sorted = slots.sorted { $0.date < $1.date }
        var windows: [RainWindow] = []

        var currentWetSlots: [MergedRainSlot] = []
        var consecutiveDryCount = 0

        func flushSession() {
            guard let first = currentWetSlots.first, let last = currentWetSlots.last else { return }
            let peakMMPerHour = currentWetSlots.map { $0.medianMM * 4.0 }.max() ?? 0
            let maxChance = currentWetSlots.map(\.chance).max() ?? 0
            let totalSources = currentWetSlots.map(\.sourceCount).max() ?? 0
            let agreeingSources = totalSources > 0
                ? max(1, min(totalSources, Int((maxChance * Double(totalSources)).rounded())))
                : 0
            let intensity = classifyIntensity(mmPerHour: peakMMPerHour)
            windows.append(
                RainWindow(
                    start: first.date,
                    end: last.date.addingTimeInterval(slotDurationSeconds),
                    peakRateMMPerHour: peakMMPerHour,
                    maxChance: maxChance,
                    intensity: intensity,
                    agreeingSources: agreeingSources,
                    totalSources: totalSources
                )
            )
            currentWetSlots.removeAll()
        }

        for slot in sorted {
            if slot.isWet {
                consecutiveDryCount = 0
                currentWetSlots.append(slot)
            } else if !currentWetSlots.isEmpty {
                consecutiveDryCount += 1
                // Dry gap >= 2 slots (30 min) splits rain into separate sessions.
                if consecutiveDryCount >= 2 {
                    flushSession()
                    consecutiveDryCount = 0
                }
            }
        }
        flushSession()
        return windows
    }

    public static func classifyIntensity(mmPerHour: Double) -> RainIntensity {
        if mmPerHour < 2.5 {
            return .light
        } else if mmPerHour < 7.5 {
            return .moderate
        } else {
            return .heavy
        }
    }

    public static func buildAlert(
        windows: [RainWindow],
        now: Date = Date(),
        upcomingClassName: String? = nil,
        upcomingClassStart: Date? = nil
    ) -> RainAlertSummary {
        let relevant = windows.filter { $0.end > now && $0.start <= now.addingTimeInterval(8 * 3600) }
        let primaryWindow = relevant.first(where: { $0.isConfident }) ?? relevant.first

        var umbrellaPrompt: String?
        if let className = upcomingClassName,
           let classStart = upcomingClassStart,
           classStart >= now,
           classStart <= now.addingTimeInterval(3 * 3600) {
            let classOverlap = windows.first { window in
                window.start <= classStart.addingTimeInterval(3600) && window.end >= classStart.addingTimeInterval(-1800)
            }
            if classOverlap != nil {
                umbrellaPrompt = "Bring an umbrella to \(className)"
            }
        }

        guard let window = primaryWindow else {
            return RainAlertSummary(
                headline: "No rain expected for the next 8 hours",
                detail: "Clear conditions across ensemble forecasts.",
                window: nil,
                umbrellaClassPrompt: umbrellaPrompt
            )
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let endStr = formatter.string(from: window.end)
        let agreementLabel: String = {
            if window.totalSources > 1 {
                return "\(window.agreeingSources) of \(window.totalSources) forecasts"
            }
            let pct = Int((window.maxChance * 100).rounded())
            return "\(pct)% model agreement"
        }()

        if window.start <= now {
            let minutesLeft = max(1, (window.end.timeIntervalSince(now)) / 60.0)
            let headline: String
            if window.isConfident {
                headline = "Raining now (\(window.intensity.shortWord)). It should stop \(relativeMinutesText(minutesLeft)), around \(endStr)."
            } else {
                headline = "\(window.intensity.rawValue) possible now (\(agreementLabel)), until about \(endStr)."
            }
            return RainAlertSummary(
                headline: headline,
                detail: agreementLabel,
                window: window,
                umbrellaClassPrompt: umbrellaPrompt
            )
        }

        let minutesUntil = max(1, (window.start.timeIntervalSince(now)) / 60.0)
        let whenText = relativeMinutesText(minutesUntil)
        let headline: String
        if window.isConfident {
            headline = "Rain \(whenText) (\(window.intensity.shortWord)), easing around \(endStr)."
        } else {
            headline = "\(window.intensity.rawValue) possible \(whenText) (\(agreementLabel)), until about \(endStr)."
        }

        return RainAlertSummary(
            headline: headline,
            detail: agreementLabel,
            window: window,
            umbrellaClassPrompt: umbrellaPrompt
        )
    }

    private static func relativeMinutesText(_ minutes: Double) -> String {
        if minutes <= 3 { return "in a few minutes" }
        if minutes < 50 {
            let rounded = max(5, Int((minutes / 5.0).rounded()) * 5)
            return "in \(rounded) minutes"
        }
        if minutes < 80 { return "in about an hour" }
        let halfHours = (minutes / 30.0).rounded() / 2.0
        if halfHours.truncatingRemainder(dividingBy: 1) == 0 {
            return "in about \(Int(halfHours)) hours"
        }
        return "in about \(Int(floor(halfHours)))½ hours"
    }

    private static func findNearestBMKG(for date: Date, in bmkgSlots: [BMKGForecastSlot]) -> BMKGForecastSlot? {
        var nearest: BMKGForecastSlot?
        var smallestDiff = bmkgMatchWindowSeconds + 1
        for slot in bmkgSlots {
            let diff = abs(date.timeIntervalSince(slot.date))
            if diff <= bmkgMatchWindowSeconds && diff < smallestDiff {
                smallestDiff = diff
                nearest = slot
            }
        }
        return nearest
    }

    public static func median(of values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) / 2.0
        }
        return sorted[mid]
    }
}
