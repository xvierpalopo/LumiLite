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
        upcomingClassStart: Date? = nil,
        language: AppLanguage = .en,
        utcOffsetSeconds: Int? = nil
    ) -> RainAlertSummary {
        let isID = language == .id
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
                umbrellaPrompt = isID ? "Bawa payung untuk \(className)" : "Bring an umbrella to \(className)"
            }
        }

        guard let window = primaryWindow else {
            return RainAlertSummary(
                headline: isID ? "Tidak ada hujan diperkirakan dalam 8 jam ke depan" : "No rain expected for the next 8 hours",
                detail: isID ? "Kondisi cerah menurut prakiraan ansambel." : "Clear conditions across ensemble forecasts.",
                window: nil,
                umbrellaClassPrompt: umbrellaPrompt
            )
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = utcOffsetSeconds.flatMap { TimeZone(secondsFromGMT: $0) } ?? .current
        formatter.dateFormat = "HH:mm"
        let endStr = formatter.string(from: window.end)
        let agreementLabel: String = {
            if window.totalSources > 1 {
                return isID
                    ? "\(window.agreeingSources) dari \(window.totalSources) prakiraan"
                    : "\(window.agreeingSources) of \(window.totalSources) forecasts"
            }
            let pct = Int((window.maxChance * 100).rounded())
            return isID ? "kesepakatan model \(pct)%" : "\(pct)% model agreement"
        }()

        let intensityWord: String = {
            if !isID { return window.intensity.shortWord }
            switch window.intensity {
            case .light: return "ringan"
            case .moderate: return "sedang"
            case .heavy: return "lebat"
            }
        }()
        let intensityTitle: String = {
            if !isID { return window.intensity.rawValue }
            switch window.intensity {
            case .light: return "Hujan ringan"
            case .moderate: return "Hujan sedang"
            case .heavy: return "Hujan lebat"
            }
        }()

        if window.start <= now {
            let minutesLeft = max(1, (window.end.timeIntervalSince(now)) / 60.0)
            let whenLeft = relativeMinutesText(minutesLeft, isID: isID)
            let headline: String
            if window.isConfident {
                headline = isID
                    ? "Sedang hujan (\(intensityWord)). Diperkirakan reda \(whenLeft), sekitar \(endStr)."
                    : "Raining now (\(intensityWord)). It should stop \(whenLeft), around \(endStr)."
            } else {
                headline = isID
                    ? "\(intensityTitle) berpotensi sekarang (\(agreementLabel)), hingga sekitar \(endStr)."
                    : "\(intensityTitle) possible now (\(agreementLabel)), until about \(endStr)."
            }
            return RainAlertSummary(
                headline: headline,
                detail: agreementLabel,
                window: window,
                umbrellaClassPrompt: umbrellaPrompt
            )
        }

        let minutesUntil = max(1, (window.start.timeIntervalSince(now)) / 60.0)
        let whenText = relativeMinutesText(minutesUntil, isID: isID)
        let headline: String
        if window.isConfident {
            headline = isID
                ? "Hujan \(whenText) (\(intensityWord)), mereda sekitar \(endStr)."
                : "Rain \(whenText) (\(intensityWord)), easing around \(endStr)."
        } else {
            headline = isID
                ? "\(intensityTitle) berpotensi \(whenText) (\(agreementLabel)), hingga sekitar \(endStr)."
                : "\(intensityTitle) possible \(whenText) (\(agreementLabel)), until about \(endStr)."
        }

        return RainAlertSummary(
            headline: headline,
            detail: agreementLabel,
            window: window,
            umbrellaClassPrompt: umbrellaPrompt
        )
    }

    private static func relativeMinutesText(_ minutes: Double, isID: Bool) -> String {
        if minutes <= 3 { return isID ? "dalam beberapa menit" : "in a few minutes" }
        if minutes < 50 {
            let rounded = max(5, Int((minutes / 5.0).rounded()) * 5)
            return isID ? "dalam \(rounded) menit" : "in \(rounded) minutes"
        }
        if minutes < 80 { return isID ? "sekitar 1 jam lagi" : "in about an hour" }
        let halfHours = (minutes / 30.0).rounded() / 2.0
        if halfHours.truncatingRemainder(dividingBy: 1) == 0 {
            return isID ? "sekitar \(Int(halfHours)) jam lagi" : "in about \(Int(halfHours)) hours"
        }
        return isID ? "sekitar \(Int(floor(halfHours)))½ jam lagi" : "in about \(Int(floor(halfHours)))½ hours"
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
