import Foundation

public enum RainIntensity: String, Equatable, Sendable {
    case light = "Light Rain"
    case moderate = "Moderate Rain"
    case heavy = "Heavy Rain"

    public var shortWord: String {
        switch self {
        case .light: return "light"
        case .moderate: return "moderate"
        case .heavy: return "heavy"
        }
    }
}

public enum WeatherCodeDescriptor {
    public static func isRainCode(_ code: Int) -> Bool {
        (51...67).contains(code) || (80...82).contains(code) || code >= 95
    }

    public static func label(for code: Int?) -> String {
        guard let code else { return "Clear sky" }
        switch code {
        case 0: return "Clear sky"
        case 1: return "Mainly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Foggy"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing drizzle"
        case 61: return "Light rain"
        case 63: return "Moderate rain"
        case 65: return "Heavy rain"
        case 66, 67: return "Freezing rain"
        case 71, 73, 75, 77, 85, 86: return "Snow"
        case 80, 81, 82: return "Rain showers"
        case 95, 96, 99: return "Thunderstorm"
        default: return "Partly cloudy"
        }
    }

    public static func symbolName(for code: Int, isNight: Bool) -> String {
        switch code {
        case 0, 1:
            return isNight ? "moon.stars.fill" : "sun.max.fill"
        case 2:
            return isNight ? "cloud.moon.fill" : "cloud.sun.fill"
        case 3:
            return "cloud.fill"
        case 45, 48:
            return "cloud.fog.fill"
        case 51...57:
            return "cloud.drizzle.fill"
        case 61...67, 80...82:
            return "cloud.rain.fill"
        case 71...77, 85, 86:
            return "cloud.snow.fill"
        case 95...99:
            return "cloud.bolt.rain.fill"
        default:
            return isNight ? "cloud.moon.fill" : "cloud.sun.fill"
        }
    }
}

public struct HourlyWeatherPoint: Equatable, Sendable, Identifiable {
    public let id: Date
    public let date: Date
    public let hourLabel: String
    public let temperatureC: Double
    public let apparentTemperatureC: Double?
    public let weatherCode: Int
    public let precipitationProbability: Int?
    public let precipitationMM: Double
    public let rainChance: Double?
    public let isRainy: Bool

    public init(
        date: Date,
        hourLabel: String,
        temperatureC: Double,
        apparentTemperatureC: Double? = nil,
        weatherCode: Int,
        precipitationProbability: Int? = nil,
        precipitationMM: Double = 0,
        rainChance: Double? = nil,
        isRainy: Bool? = nil
    ) {
        self.id = date
        self.date = date
        self.hourLabel = hourLabel
        self.temperatureC = temperatureC
        self.apparentTemperatureC = apparentTemperatureC
        self.weatherCode = weatherCode
        self.precipitationProbability = precipitationProbability
        self.precipitationMM = max(0, precipitationMM)
        self.rainChance = rainChance
        self.isRainy = isRainy ?? (
            WeatherCodeDescriptor.isRainCode(weatherCode)
                || precipitationMM >= 0.3
                || (precipitationProbability ?? 0) >= 55
        )
    }

    public var hourInt: Int {
        Int(hourLabel) ?? 0
    }

    public var isNight: Bool {
        let h = hourInt
        return h < 6 || h >= 19
    }
}

public struct WeatherLocation: Equatable, Sendable, Codable {
    public let latitude: Double
    public let longitude: Double
    public let label: String
    public let isDefaultFallback: Bool

    public init(latitude: Double, longitude: Double, label: String, isDefaultFallback: Bool) {
        self.latitude = latitude
        self.longitude = longitude
        self.label = label
        self.isDefaultFallback = isDefaultFallback
    }

    public static let defaultUIDepok = WeatherLocation(
        latitude: -6.3606,
        longitude: 106.8272,
        label: "Depok (Default UI)",
        isDefaultFallback: true
    )
}

public struct BMKGPlaceCache: Equatable, Sendable, Codable {
    public let adm4Code: String
    public let desa: String
    public let latitude: Double
    public let longitude: Double
    public let cachedAt: Date

    public init(adm4Code: String, desa: String, latitude: Double, longitude: Double, cachedAt: Date) {
        self.adm4Code = adm4Code
        self.desa = desa
        self.latitude = latitude
        self.longitude = longitude
        self.cachedAt = cachedAt
    }
}

public struct BMKGForecastSlot: Equatable, Sendable {
    public let date: Date
    public let precipitation3hMM: Double
    public let weatherCode: Int
    public let descriptionEN: String

    public init(date: Date, precipitation3hMM: Double, weatherCode: Int, descriptionEN: String) {
        self.date = date
        self.precipitation3hMM = max(0, precipitation3hMM)
        self.weatherCode = weatherCode
        self.descriptionEN = descriptionEN
    }

    public var isWet: Bool {
        weatherCode >= 60
    }
}

public struct OpenMeteoMinuteSlot: Equatable, Sendable {
    public let date: Date
    public let modelPrecipitationsMM: [Double]

    public init(date: Date, modelPrecipitationsMM: [Double]) {
        self.date = date
        self.modelPrecipitationsMM = modelPrecipitationsMM
    }
}

public struct DailyWeatherDay: Equatable, Sendable, Identifiable {
    public let id: String
    public let date: Date
    public let weatherCode: Int
    public let tempMaxC: Double
    public let tempMinC: Double
    public let precipitationProbabilityMax: Int?
    public let precipitationSumMM: Double
    public let uvIndexMax: Double?
    public let windSpeedMaxKmh: Double?
    public let sunrise: Date?
    public let sunset: Date?

    public init(
        id: String,
        date: Date,
        weatherCode: Int,
        tempMaxC: Double,
        tempMinC: Double,
        precipitationProbabilityMax: Int? = nil,
        precipitationSumMM: Double = 0,
        uvIndexMax: Double? = nil,
        windSpeedMaxKmh: Double? = nil,
        sunrise: Date? = nil,
        sunset: Date? = nil
    ) {
        self.id = id
        self.date = date
        self.weatherCode = weatherCode
        self.tempMaxC = tempMaxC
        self.tempMinC = tempMinC
        self.precipitationProbabilityMax = precipitationProbabilityMax
        self.precipitationSumMM = max(0, precipitationSumMM)
        self.uvIndexMax = uvIndexMax
        self.windSpeedMaxKmh = windSpeedMaxKmh
        self.sunrise = sunrise
        self.sunset = sunset
    }
}

public enum WeatherHeadsUpKind: String, Equatable, Sendable {
    case rain
    case storm
    case heat
    case strongSun
    case wind
    case clear
}

public struct WeatherHeadsUp: Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: WeatherHeadsUpKind
    public let title: String
    public let detail: String
    public let symbolName: String
    public let mascotMood: LumiMascotMood

    public init(
        id: String,
        kind: WeatherHeadsUpKind,
        title: String,
        detail: String,
        symbolName: String,
        mascotMood: LumiMascotMood
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.symbolName = symbolName
        self.mascotMood = mascotMood
    }
}

public enum WeatherHeadsUpBuilder {
    public static func build(
        snapshot: WeatherSnapshot,
        now: Date = Date(),
        language: AppLanguage = .en
    ) -> WeatherHeadsUp {
        let isID = language == .id
        let timeFmt = DateFormatter()
        timeFmt.locale = language.locale
        timeFmt.dateFormat = "HH:mm"

        // 1. Umbrella prompt before an upcoming class
        if let umbrellaPrompt = snapshot.alert.umbrellaClassPrompt, !umbrellaPrompt.isEmpty {
            return WeatherHeadsUp(
                id: "umbrella-class",
                kind: .rain,
                title: umbrellaPrompt,
                detail: snapshot.alert.headline,
                symbolName: "umbrella.fill",
                mascotMood: .due12h
            )
        }

        // 2. Storm / thunderstorm check in current or next 6 hourly slots
        let currentCode = snapshot.current?.weatherCode ?? 0
        let startIdx = min(max(snapshot.nowHourIndex, 0), snapshot.hourly.count)
        let upcomingHours = Array(snapshot.hourly.dropFirst(startIdx).prefix(6))
        let hasStorm = currentCode >= 95 || upcomingHours.contains(where: { $0.weatherCode >= 95 })
        if hasStorm {
            return WeatherHeadsUp(
                id: "storm-watch",
                kind: .storm,
                title: isID ? "Waspada badai petir di sekitar" : "Thunderstorm watch nearby",
                detail: isID
                    ? "Sebaiknya tunda perjalanan luar ruangan dan siapkan jas hujan atau payung."
                    : "Consider staying indoors until the storm cell passes and pack rain gear if heading out.",
                symbolName: "cloud.bolt.rain.fill",
                mascotMood: .due6h
            )
        }

        // 3. Ensemble rain window timing guidance
        if let window = snapshot.alert.window {
            let startStr = timeFmt.string(from: window.start)
            let endStr = timeFmt.string(from: window.end)
            if window.start <= now {
                let minsLeft = window.end.timeIntervalSince(now) / 60.0
                if minsLeft > 0 && minsLeft <= 45 {
                    return WeatherHeadsUp(
                        id: "rain-worth-waiting",
                        kind: .rain,
                        title: isID ? "Tunggu sebentar: reda sekitar \(endStr)" : "Worth waiting: dry around \(endStr)",
                        detail: snapshot.alert.headline,
                        symbolName: "cloud.rain.fill",
                        mascotMood: .delight
                    )
                }
                return WeatherHeadsUp(
                    id: "rain-now",
                    kind: .rain,
                    title: isID ? "Bawa payung kalau keluar sekarang" : "Take an umbrella if you head out",
                    detail: snapshot.alert.headline,
                    symbolName: "umbrella.fill",
                    mascotMood: .due12h
                )
            } else {
                let minsUntil = window.start.timeIntervalSince(now) / 60.0
                if minsUntil >= 15 {
                    return WeatherHeadsUp(
                        id: "rain-window-ahead",
                        kind: .rain,
                        title: isID ? "Waktu aman berangkat sebelum \(startStr)" : "Good window to head out before \(startStr)",
                        detail: snapshot.alert.headline,
                        symbolName: "cloud.drizzle.fill",
                        mascotMood: .due24h
                    )
                }
                return WeatherHeadsUp(
                    id: "rain-imminent",
                    kind: .rain,
                    title: isID ? "Hujan segera turun, siapkan payung" : "Rain arriving soon, bring an umbrella",
                    detail: snapshot.alert.headline,
                    symbolName: "cloud.rain.fill",
                    mascotMood: .due12h
                )
            }
        }

        // 4. Heat warning
        if let current = snapshot.current {
            let feels = current.apparentTemperatureC ?? current.temperatureC
            if feels >= 33.0 || current.temperatureC >= 32.0 {
                return WeatherHeadsUp(
                    id: "heat-watch",
                    kind: .heat,
                    title: isID ? "Cuaca cukup panas dan terasa \(Int(feels.rounded()))°C" : "Warm outside, feels like \(Int(feels.rounded()))°C",
                    detail: isID
                        ? "Minum air yang cukup dan cari jalur teduh saat berpindah gedung."
                        : "Stay hydrated and stick to shaded paths between classes.",
                    symbolName: "thermometer.sun.fill",
                    mascotMood: .due24h
                )
            }

            // 5. Strong UV during daytime
            let hour = Calendar.current.component(.hour, from: now)
            let uv = current.uvIndex ?? snapshot.daily.first?.uvIndexMax ?? 0
            if (8...16).contains(hour) && uv >= 7.0 {
                return WeatherHeadsUp(
                    id: "strong-sun",
                    kind: .strongSun,
                    title: isID ? "Indeks UV tinggi (\(Int(uv.rounded())))" : "Strong UV index (\(Int(uv.rounded())))",
                    detail: isID
                        ? "Gunakan sunscreen atau topi jika beraktivitas lama di luar ruangan."
                        : "Wear sunscreen or stick to shade if you are outdoors for long.",
                    symbolName: "sun.max.trianglebadge.exclamationmark.fill",
                    mascotMood: .sparkle
                )
            }

            // 6. Breezy / strong wind
            if let wind = current.windSpeedKmh, wind >= 28.0 {
                return WeatherHeadsUp(
                    id: "wind-watch",
                    kind: .wind,
                    title: isID ? "Angin cukup kencang (\(Int(wind.rounded())) km/j)" : "Breezy outside (\(Int(wind.rounded())) km/h)",
                    detail: isID
                        ? "Siapkan jaket tipis dan hati-hati saat membawa payung."
                        : "A light jacket helps and umbrellas may flip in open areas.",
                    symbolName: "wind",
                    mascotMood: .delight
                )
            }

            // 7. Clear / calm summary
            if let hi = current.dailyHighC, let lo = current.dailyLowC {
                return WeatherHeadsUp(
                    id: "clear-day",
                    kind: .clear,
                    title: isID ? "Cuaca bersahabat untuk beraktivitas" : "Clear window ahead",
                    detail: isID
                        ? "Tidak ada hujan terpantau dalam 8 jam ke depan. Suhu hari ini \(Int(lo.rounded()))°–\(Int(hi.rounded()))°C."
                        : "No rain expected in the next 8 hours. Today ranges from \(Int(lo.rounded()))° to \(Int(hi.rounded()))°C.",
                    symbolName: "sun.max.fill",
                    mascotMood: .allClear
                )
            }
        }

        return WeatherHeadsUp(
            id: "clear-default",
            kind: .clear,
            title: isID ? "Cuaca relatif tenang" : "Calm conditions ahead",
            detail: snapshot.alert.headline,
            symbolName: "sun.max.fill",
            mascotMood: .allClear
        )
    }
}

public struct OpenMeteoCurrentSummary: Equatable, Sendable {
    public let temperatureC: Double
    public let apparentTemperatureC: Double?
    public let humidityPercent: Int?
    public let windSpeedKmh: Double?
    public let weatherCode: Int?
    public let precipitationProbability: Int?
    public let dailyHighC: Double?
    public let dailyLowC: Double?
    public let uvIndex: Double?
    public let cloudCoverPercent: Int?

    public init(
        temperatureC: Double,
        apparentTemperatureC: Double? = nil,
        humidityPercent: Int? = nil,
        windSpeedKmh: Double? = nil,
        weatherCode: Int? = nil,
        precipitationProbability: Int? = nil,
        dailyHighC: Double? = nil,
        dailyLowC: Double? = nil,
        uvIndex: Double? = nil,
        cloudCoverPercent: Int? = nil
    ) {
        self.temperatureC = temperatureC
        self.apparentTemperatureC = apparentTemperatureC
        self.humidityPercent = humidityPercent
        self.windSpeedKmh = windSpeedKmh
        self.weatherCode = weatherCode
        self.precipitationProbability = precipitationProbability
        self.dailyHighC = dailyHighC
        self.dailyLowC = dailyLowC
        self.uvIndex = uvIndex
        self.cloudCoverPercent = cloudCoverPercent
    }
}

public struct MergedRainSlot: Equatable, Sendable, Identifiable {
    public let id: Date
    public let date: Date
    public let medianMM: Double
    public let chance: Double
    public let sourceCount: Int

    public init(date: Date, medianMM: Double, chance: Double, sourceCount: Int) {
        self.id = date
        self.date = date
        self.medianMM = max(0, medianMM)
        self.chance = min(max(chance, 0), 1)
        self.sourceCount = sourceCount
    }

    public var isWet: Bool {
        medianMM >= 0.12
    }
}

public struct RainWindow: Equatable, Sendable, Identifiable {
    public let id: Date
    public let start: Date
    public let end: Date
    public let peakRateMMPerHour: Double
    public let maxChance: Double
    public let intensity: RainIntensity
    public let agreeingSources: Int
    public let totalSources: Int

    public init(
        start: Date,
        end: Date,
        peakRateMMPerHour: Double,
        maxChance: Double,
        intensity: RainIntensity,
        agreeingSources: Int = 0,
        totalSources: Int = 0
    ) {
        self.id = start
        self.start = start
        self.end = end
        self.peakRateMMPerHour = peakRateMMPerHour
        self.maxChance = maxChance
        self.intensity = intensity
        self.agreeingSources = agreeingSources
        self.totalSources = totalSources
    }

    public var isConfident: Bool {
        maxChance >= 0.7
    }
}

public struct RainAlertSummary: Equatable, Sendable {
    public let headline: String
    public let detail: String
    public let window: RainWindow?
    public let umbrellaClassPrompt: String?

    public init(
        headline: String,
        detail: String,
        window: RainWindow? = nil,
        umbrellaClassPrompt: String? = nil
    ) {
        self.headline = headline
        self.detail = detail
        self.window = window
        self.umbrellaClassPrompt = umbrellaClassPrompt
    }
}

public struct HourlyDayBoundary: Equatable, Sendable, Identifiable {
    public let id: Int
    public let startIndex: Int
    public let date: Date
    public let dayOffsetFromToday: Int

    public init(startIndex: Int, date: Date, dayOffsetFromToday: Int) {
        self.id = startIndex
        self.startIndex = startIndex
        self.date = date
        self.dayOffsetFromToday = dayOffsetFromToday
    }

    public func shortLabel(language: AppLanguage, timeZone: TimeZone = .current) -> String {
        let isID = language == .id
        switch dayOffsetFromToday {
        case -1: return isID ? "Kemarin" : "Yest"
        case 0: return isID ? "Hari ini" : "Today"
        case 1: return isID ? "Besok" : "Tmrw"
        default:
            let fmt = DateFormatter()
            fmt.locale = language.locale
            fmt.timeZone = timeZone
            fmt.dateFormat = "EEE"
            return fmt.string(from: date)
        }
    }

    public func headerLabel(language: AppLanguage, timeZone: TimeZone = .current) -> String {
        let isID = language == .id
        let fmt = DateFormatter()
        fmt.locale = language.locale
        fmt.timeZone = timeZone
        fmt.dateFormat = "EEE, d MMM"
        let datePart = fmt.string(from: date)
        switch dayOffsetFromToday {
        case -1:
            return (isID ? "Kemarin" : "Yesterday") + " · " + datePart
        case 0:
            return (isID ? "Hari ini" : "Today") + " · " + datePart
        case 1:
            return (isID ? "Besok" : "Tomorrow") + " · " + datePart
        default:
            return datePart
        }
    }
}

public enum WeatherDayBoundaryBuilder {
    public static func buildBoundaries(
        hourly: [HourlyWeatherPoint],
        nowIndex: Int,
        utcOffsetSeconds: Int = TimeZone.current.secondsFromGMT()
    ) -> [HourlyDayBoundary] {
        guard !hourly.isEmpty else { return [] }
        let clampedNow = min(max(nowIndex, 0), hourly.count - 1)
        let tz = TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .current
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        let todayStart = cal.startOfDay(for: hourly[clampedNow].date)
        var boundaries: [HourlyDayBoundary] = []
        var lastDayStart: Date?

        for (idx, pt) in hourly.enumerated() {
            let dayStart = cal.startOfDay(for: pt.date)
            if lastDayStart != dayStart {
                let offsetDays = cal.dateComponents([.day], from: todayStart, to: dayStart).day ?? 0
                boundaries.append(
                    HourlyDayBoundary(
                        startIndex: idx,
                        date: pt.date,
                        dayOffsetFromToday: offsetDays
                    )
                )
                lastDayStart = dayStart
            }
        }
        return boundaries
    }

    public static func activeBoundary(
        in boundaries: [HourlyDayBoundary],
        scrollX: Double,
        viewportWidth: Double,
        slotWidth: Double
    ) -> HourlyDayBoundary? {
        guard !boundaries.isEmpty, slotWidth > 0 else { return boundaries.first }
        let focusOffset = max(slotWidth * 0.5, viewportWidth * 0.3)
        let focusIndex = Int(floor((max(0, scrollX) + focusOffset) / slotWidth))
        var active = boundaries[0]
        for boundary in boundaries {
            if boundary.startIndex <= focusIndex {
                active = boundary
            } else {
                break
            }
        }
        return active
    }
}

public enum HourlyCurveScrollMath {
    public static let nonPreciseWheelScale: Double = 14.0
    public static let deadZone: Double = 0.05

    public static func horizontalDelta(
        scrollingDeltaX: Double,
        scrollingDeltaY: Double,
        hasPreciseScrollingDeltas: Bool,
        isShiftPressed: Bool = false
    ) -> Double {
        let scale = hasPreciseScrollingDeltas ? 1.0 : nonPreciseWheelScale
        let dx = scrollingDeltaX * scale
        let dy = scrollingDeltaY * scale

        if isShiftPressed {
            if abs(dx) > deadZone { return dx }
            if abs(dy) > deadZone { return dy }
            return 0
        }

        if abs(dx) >= abs(dy) {
            return abs(dx) > deadZone ? dx : 0
        }
        return abs(dy) > deadZone ? dy : 0
    }

    public static func maxScrollOffset(
        pointCount: Int,
        slotWidth: Double,
        viewportWidth: Double
    ) -> Double {
        let totalWidth = Double(max(0, pointCount)) * max(0, slotWidth)
        return max(0, totalWidth - max(1, viewportWidth))
    }

    public static func applyScrollDelta(
        currentOffset: Double,
        horizontalDelta: Double,
        maxScroll: Double
    ) -> Double {
        let clampedMax = max(0, maxScroll)
        return min(max(currentOffset - horizontalDelta, 0), clampedMax)
    }

    public static func focusOffsetForNow(
        nowIndex: Int,
        pointCount: Int,
        slotWidth: Double,
        viewportWidth: Double
    ) -> Double {
        guard pointCount > 0, slotWidth > 0 else { return 0 }
        let clampedNow = min(max(nowIndex, 0), pointCount - 1)
        let maxScroll = maxScrollOffset(pointCount: pointCount, slotWidth: slotWidth, viewportWidth: viewportWidth)
        let nowCenterX = (Double(clampedNow) + 0.5) * slotWidth
        let desiredLeftOffset = max(slotWidth * 1.5, viewportWidth * 0.28)
        let target = nowCenterX - desiredLeftOffset
        return min(max(target, 0), maxScroll)
    }
}

public struct WeatherSnapshot: Equatable, Sendable {
    public let location: WeatherLocation
    public let bmkgAreaName: String?
    public let current: OpenMeteoCurrentSummary?
    public let hourly: [HourlyWeatherPoint]
    public let daily: [DailyWeatherDay]
    public let nowHourIndex: Int
    public let dayBoundaries: [HourlyDayBoundary]
    public let utcOffsetSeconds: Int
    public let slots: [MergedRainSlot]
    public let rainWindows: [RainWindow]
    public let alert: RainAlertSummary
    public let sourceNames: [String]
    public let updatedAt: Date

    public init(
        location: WeatherLocation,
        bmkgAreaName: String?,
        current: OpenMeteoCurrentSummary?,
        hourly: [HourlyWeatherPoint] = [],
        daily: [DailyWeatherDay] = [],
        nowHourIndex: Int = 0,
        dayBoundaries: [HourlyDayBoundary]? = nil,
        utcOffsetSeconds: Int = TimeZone.current.secondsFromGMT(),
        slots: [MergedRainSlot],
        rainWindows: [RainWindow],
        alert: RainAlertSummary,
        sourceNames: [String] = [],
        updatedAt: Date = Date()
    ) {
        self.location = location
        self.bmkgAreaName = bmkgAreaName
        self.current = current
        self.hourly = hourly
        self.daily = daily
        self.nowHourIndex = nowHourIndex
        self.utcOffsetSeconds = utcOffsetSeconds
        self.dayBoundaries = dayBoundaries ?? WeatherDayBoundaryBuilder.buildBoundaries(
            hourly: hourly,
            nowIndex: nowHourIndex,
            utcOffsetSeconds: utcOffsetSeconds
        )
        self.slots = slots
        self.rainWindows = rainWindows
        self.alert = alert
        self.sourceNames = sourceNames
        self.updatedAt = updatedAt
    }
}

// MARK: - Proactive Weather Alerts (Rainy Today, Hot Today, High UV Today)

public enum ProactiveWeatherAlertKind: String, CaseIterable, Codable, Equatable, Hashable, Sendable, Identifiable {
    case rainyToday
    case hotToday
    case highUVToday

    public var id: String { rawValue }
}

public enum ProactiveWeatherAlertTone: String, Codable, Equatable, Sendable {
    case info
    case warn
    case danger
}

public struct ProactiveWeatherAlert: Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: ProactiveWeatherAlertKind
    public let title: String
    public let subtitle: String
    public let accentTone: ProactiveWeatherAlertTone
    public let dateKey: String
    public let triggeredAt: Date
    public let isPreview: Bool

    public init(
        id: String,
        kind: ProactiveWeatherAlertKind,
        title: String,
        subtitle: String,
        accentTone: ProactiveWeatherAlertTone,
        dateKey: String,
        triggeredAt: Date,
        isPreview: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.accentTone = accentTone
        self.dateKey = dateKey
        self.triggeredAt = triggeredAt
        self.isPreview = isPreview
    }

    public var dedupKey: String {
        ProactiveWeatherAlertEvaluator.dedupKey(kind: kind, dateKey: dateKey)
    }

    public static func previewSample(
        kind: ProactiveWeatherAlertKind,
        language: AppLanguage = .id,
        now: Date = Date(),
        utcOffsetSeconds: Int = TimeZone.current.secondsFromGMT()
    ) -> ProactiveWeatherAlert {
        ProactiveWeatherAlertEvaluator.previewSample(
            kind: kind,
            language: language,
            now: now,
            utcOffsetSeconds: utcOffsetSeconds
        )
    }
}

public struct ProactiveWeatherAlertThresholds: Equatable, Sendable {
    public let rainChance: Double
    public let rainPrecipitationMM: Double
    public let hotTemperatureC: Double
    public let highUVIndex: Double

    public static let `default` = ProactiveWeatherAlertThresholds()

    public init(
        rainChance: Double = 0.60,
        rainPrecipitationMM: Double = 1.0,
        hotTemperatureC: Double = 34.0,
        highUVIndex: Double = 8.0
    ) {
        self.rainChance = rainChance
        self.rainPrecipitationMM = rainPrecipitationMM
        self.hotTemperatureC = hotTemperatureC
        self.highUVIndex = highUVIndex
    }
}

public enum ProactiveWeatherAlertEvaluator {
    public static func dedupKey(kind: ProactiveWeatherAlertKind, dateKey: String) -> String {
        "\(kind.rawValue)|\(dateKey)"
    }

    public static func dateKey(for date: Date, utcOffsetSeconds: Int = TimeZone.current.secondsFromGMT()) -> String {
        let tz = TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .current
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = tz
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: date)
    }

    public static func evaluate(
        snapshot: WeatherSnapshot,
        alertsEnabled: Bool,
        deliveredKeys: Set<String> = [],
        now: Date = Date(),
        language: AppLanguage = .id,
        thresholds: ProactiveWeatherAlertThresholds = .default
    ) -> [ProactiveWeatherAlert] {
        guard alertsEnabled else { return [] }

        let tz = TimeZone(secondsFromGMT: snapshot.utcOffsetSeconds) ?? .current
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let todayStart = cal.startOfDay(for: now)
        let tomorrowStart = cal.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart.addingTimeInterval(86_400)
        let key = dateKey(for: now, utcOffsetSeconds: snapshot.utcOffsetSeconds)
        let isID = language == .id

        let remainingTodayHours = snapshot.hourly.filter { pt in
            pt.date >= now.addingTimeInterval(-3600) && pt.date < tomorrowStart
        }
        let todayDaily = snapshot.daily.first
        // Whole-day figures include hours that already passed, so they only stand in when no hourly data is left.
        let dailyOnly = remainingTodayHours.isEmpty
        let isUVPeakAhead = cal.component(.hour, from: now) < 16

        var alerts: [ProactiveWeatherAlert] = []

        // 1. Rainy Today
        let hasRainWindowToday = snapshot.rainWindows.contains { window in
            window.end >= now && window.start < tomorrowStart &&
            (window.maxChance >= thresholds.rainChance || window.peakRateMMPerHour >= thresholds.rainPrecipitationMM)
        }
        let hasRainHourToday = remainingTodayHours.contains { pt in
            let chance = pt.rainChance ?? (Double(pt.precipitationProbability ?? 0) / 100.0)
            return chance >= thresholds.rainChance || pt.precipitationMM >= thresholds.rainPrecipitationMM
        }
        let hasRainDailyToday = dailyOnly
            && (todayDaily?.precipitationSumMM ?? 0) >= 2.5
            && (todayDaily?.precipitationProbabilityMax ?? 0) >= Int((thresholds.rainChance * 100).rounded())

        if (hasRainWindowToday || hasRainHourToday || hasRainDailyToday),
           !deliveredKeys.contains(dedupKey(kind: .rainyToday, dateKey: key)) {
            alerts.append(
                ProactiveWeatherAlert(
                    id: "proactive-rain-\(key)",
                    kind: .rainyToday,
                    title: isID ? "Hujan Terpantau Hari Ini" : "Rainy Today",
                    subtitle: isID
                        ? "Peluang hujan tinggi pada jam-jam tersisa hari ini. Siapkan payung."
                        : "High chance of rain later today. Pack an umbrella before heading out.",
                    accentTone: .info,
                    dateKey: key,
                    triggeredAt: now
                )
            )
        }

        // 2. Hot Today
        let tempCandidates: [Double] = [
            snapshot.current?.temperatureC,
            snapshot.current?.apparentTemperatureC,
            dailyOnly ? snapshot.current?.dailyHighC : nil,
            dailyOnly ? todayDaily?.tempMaxC : nil
        ].compactMap { $0 } + remainingTodayHours.flatMap { [$0.temperatureC, $0.apparentTemperatureC].compactMap { $0 } }

        if let maxTemp = tempCandidates.max(),
           maxTemp >= thresholds.hotTemperatureC,
           !deliveredKeys.contains(dedupKey(kind: .hotToday, dateKey: key)) {
            let roundedTemp = Int(maxTemp.rounded())
            alerts.append(
                ProactiveWeatherAlert(
                    id: "proactive-hot-\(key)",
                    kind: .hotToday,
                    title: isID ? "Cuaca Panas Hari Ini (\(roundedTemp)°C)" : "Hot Today (\(roundedTemp)°C)",
                    subtitle: isID
                        ? "Suhu puncak mencapai \(roundedTemp)°C. Jaga hidrasi dan pilih jalur teduh."
                        : "Peak temperature reaches \(roundedTemp)°C. Stay hydrated and stick to shade.",
                    accentTone: .warn,
                    dateKey: key,
                    triggeredAt: now
                )
            )
        }

        // 3. High UV Today
        let uvCandidates: [Double] = [
            isUVPeakAhead ? todayDaily?.uvIndexMax : nil,
            snapshot.current?.uvIndex
        ].compactMap { $0 }

        if let maxUV = uvCandidates.max(),
           maxUV >= thresholds.highUVIndex,
           !deliveredKeys.contains(dedupKey(kind: .highUVToday, dateKey: key)) {
            let roundedUV = Int(maxUV.rounded())
            alerts.append(
                ProactiveWeatherAlert(
                    id: "proactive-uv-\(key)",
                    kind: .highUVToday,
                    title: isID ? "Indeks UV Sangat Tinggi (\(roundedUV))" : "High UV Today (UV \(roundedUV))",
                    subtitle: isID
                        ? "Gunakan sunscreen atau topi saat beraktivitas di luar ruangan."
                        : "Wear sunscreen or a hat if spending time outdoors today.",
                    accentTone: .danger,
                    dateKey: key,
                    triggeredAt: now
                )
            )
        }

        return alerts
    }

    public static func previewSample(
        kind: ProactiveWeatherAlertKind,
        language: AppLanguage = .id,
        now: Date = Date(),
        utcOffsetSeconds: Int = TimeZone.current.secondsFromGMT()
    ) -> ProactiveWeatherAlert {
        let key = dateKey(for: now, utcOffsetSeconds: utcOffsetSeconds)
        let isID = language == .id
        switch kind {
        case .rainyToday:
            return ProactiveWeatherAlert(
                id: "preview-rain-\(key)",
                kind: .rainyToday,
                title: isID ? "Hujan Terpantau Hari Ini" : "Rainy Today",
                subtitle: isID
                    ? "Preview: Peluang hujan 80% sore ini. Siapkan payung sebelum berangkat."
                    : "Preview: 80% chance of rain this afternoon. Pack an umbrella.",
                accentTone: .info,
                dateKey: key,
                triggeredAt: now,
                isPreview: true
            )
        case .hotToday:
            return ProactiveWeatherAlert(
                id: "preview-hot-\(key)",
                kind: .hotToday,
                title: isID ? "Cuaca Panas Hari Ini (35°C)" : "Hot Today (35°C)",
                subtitle: isID
                    ? "Preview: Terasa 35°C siang ini. Jaga hidrasi saat berpindah gedung."
                    : "Preview: Feels like 35°C midday. Stay hydrated between classes.",
                accentTone: .warn,
                dateKey: key,
                triggeredAt: now,
                isPreview: true
            )
        case .highUVToday:
            return ProactiveWeatherAlert(
                id: "preview-uv-\(key)",
                kind: .highUVToday,
                title: isID ? "Indeks UV Sangat Tinggi (9)" : "High UV Today (UV 9)",
                subtitle: isID
                    ? "Preview: Indeks UV mencapai 9. Gunakan sunscreen saat keluar ruangan."
                    : "Preview: UV index reaches 9. Wear sunscreen if heading outdoors.",
                accentTone: .danger,
                dateKey: key,
                triggeredAt: now,
                isPreview: true
            )
        }
    }
}
