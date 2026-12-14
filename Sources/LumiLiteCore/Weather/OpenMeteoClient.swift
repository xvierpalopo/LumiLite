import Foundation

public struct OpenMeteoForecastResult: Equatable, Sendable {
    public let slots: [OpenMeteoMinuteSlot]
    public let current: OpenMeteoCurrentSummary?
    public let hourly: [HourlyWeatherPoint]
    public let daily: [DailyWeatherDay]
    public let nowHourIndex: Int
    public let dayBoundaries: [HourlyDayBoundary]
    public let modelCount: Int
    public let utcOffsetSeconds: Int

    public init(
        slots: [OpenMeteoMinuteSlot],
        current: OpenMeteoCurrentSummary?,
        hourly: [HourlyWeatherPoint] = [],
        daily: [DailyWeatherDay] = [],
        nowHourIndex: Int = 0,
        dayBoundaries: [HourlyDayBoundary]? = nil,
        modelCount: Int = 6,
        utcOffsetSeconds: Int = 0
    ) {
        self.slots = slots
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
        self.modelCount = modelCount
    }
}

public actor OpenMeteoClient {
    public static let defaultPastDays: Int = 2
    public static let defaultForecastDays: Int = 7

    public static let ensembleModels: [String] = [
        "ecmwf_ifs025",
        "gfs_seamless",
        "icon_seamless",
        "ukmo_seamless",
        "jma_seamless",
        "meteofrance_seamless"
    ]

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public static func buildForecastURL(latitude: Double, longitude: Double) -> URL? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.5f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.5f", longitude)),
            URLQueryItem(name: "models", value: Self.ensembleModels.joined(separator: ",")),
            URLQueryItem(name: "current", value: "temperature_2m"),
            URLQueryItem(name: "minutely_15", value: "precipitation"),
            URLQueryItem(name: "past_minutely_15", value: "0"),
            URLQueryItem(name: "forecast_minutely_15", value: "48"),
            URLQueryItem(name: "past_days", value: "\(defaultPastDays)"),
            URLQueryItem(name: "forecast_days", value: "\(defaultForecastDays)"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,precipitation,uv_index,apparent_temperature,cloud_cover,relative_humidity_2m,wind_speed_10m"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,uv_index_max,wind_speed_10m_max,sunrise,sunset"),
            URLQueryItem(name: "timezone", value: "auto")
        ]
        return components?.url
    }

    public func fetchForecast(latitude: Double, longitude: Double) async -> OpenMeteoForecastResult? {
        guard let url = Self.buildForecastURL(latitude: latitude, longitude: longitude) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("LumiLite/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        return Self.parseForecast(json: json, now: Date())
    }

    // MARK: - Pure Static Parser (Unit-Testable)

    public static func parseForecast(json: [String: Any], now: Date = Date()) -> OpenMeteoForecastResult? {
        let utcOffsetSeconds = (json["utc_offset_seconds"] as? NSNumber)?.intValue ?? TimeZone.current.secondsFromGMT()
        let tz = TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .current
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = tz
        df.dateFormat = "yyyy-MM-dd'T'HH:mm"

        let currentBlock = json["current"] as? [String: Any]
        let currentTimeStr = currentBlock?["time"] as? String
        let currentDate = currentTimeStr.flatMap { df.date(from: $0) }
        let todayPrefix = currentTimeStr.map { String($0.prefix(10)) }

        let slots = parseMinutely15(json: json, formatter: df, currentDate: currentDate)
        let (hourly, nowHourIndex, current, modelCount) = parseHourlyAndCurrent(
            json: json,
            formatter: df,
            timeZone: tz,
            now: now
        )
        let daily = parseDaily(
            json: json,
            utcOffsetSeconds: utcOffsetSeconds,
            todayPrefix: todayPrefix,
            now: now
        )
        let dayBoundaries = WeatherDayBoundaryBuilder.buildBoundaries(
            hourly: hourly,
            nowIndex: nowHourIndex,
            utcOffsetSeconds: utcOffsetSeconds
        )

        guard current != nil || !slots.isEmpty || !hourly.isEmpty || !daily.isEmpty else {
            return nil
        }
        return OpenMeteoForecastResult(
            slots: slots,
            current: current,
            hourly: hourly,
            daily: daily,
            nowHourIndex: nowHourIndex,
            dayBoundaries: dayBoundaries,
            modelCount: modelCount,
            utcOffsetSeconds: utcOffsetSeconds
        )
    }

    private static func parseMinutely15(
        json: [String: Any],
        formatter: DateFormatter,
        currentDate: Date?
    ) -> [OpenMeteoMinuteSlot] {
        guard let block = json["minutely_15"] as? [String: Any],
              let times = block["time"] as? [String] else {
            return []
        }

        var precipSeries: [[Any]] = block.compactMap { key, value -> [Any]? in
            guard key.hasPrefix("precipitation_"), let arr = value as? [Any] else { return nil }
            return arr
        }
        if precipSeries.isEmpty, let single = block["precipitation"] as? [Any] {
            precipSeries = [single]
        }

        var results: [OpenMeteoMinuteSlot] = []
        results.reserveCapacity(times.count)

        for (idx, timeStr) in times.enumerated() {
            guard let date = formatter.date(from: timeStr) else { continue }
            var values: [Double] = []
            for series in precipSeries where idx < series.count {
                if let num = series[idx] as? NSNumber {
                    values.append(max(0, num.doubleValue))
                }
            }
            if !values.isEmpty {
                results.append(OpenMeteoMinuteSlot(date: date, modelPrecipitationsMM: values))
            }
        }

        if let currentDate {
            let cutoff = currentDate.addingTimeInterval(-900)
            let upcoming = results.filter { $0.date >= cutoff }
            if !upcoming.isEmpty {
                return upcoming
            }
        }
        return results
    }

    private static func parseHourlyAndCurrent(
        json: [String: Any],
        formatter: DateFormatter,
        timeZone: TimeZone,
        now: Date
    ) -> (hourly: [HourlyWeatherPoint], nowHourIndex: Int, current: OpenMeteoCurrentSummary?, modelCount: Int) {
        guard let hourly = json["hourly"] as? [String: Any],
              let times = hourly["time"] as? [String],
              !times.isEmpty else {
            return ([], 0, nil, 0)
        }

        func series(for field: String) -> [[Any]] {
            let modelSeries: [[Any]] = ensembleModels.compactMap { model in
                hourly["\(field)_\(model)"] as? [Any]
            }
            if !modelSeries.isEmpty { return modelSeries }
            let prefixed: [[Any]] = hourly.compactMap { key, value in
                guard key.hasPrefix("\(field)_"), let arr = value as? [Any] else { return nil }
                return arr
            }
            if !prefixed.isEmpty { return prefixed }
            if let single = hourly[field] as? [Any] { return [single] }
            return []
        }

        let tempSeries = series(for: "temperature_2m")
        let apparentSeries = series(for: "apparent_temperature")
        let codeSeries = series(for: "weather_code")
        let popSeries = series(for: "precipitation_probability")
        let precipSeries = series(for: "precipitation")
        let humiditySeries = series(for: "relative_humidity_2m")
        let windSeries = series(for: "wind_speed_10m")
        let uvSeries = series(for: "uv_index")
        let cloudSeries = series(for: "cloud_cover")

        let modelCount = max(1, tempSeries.count)

        func values(in allSeries: [[Any]], at index: Int) -> [Double] {
            var out: [Double] = []
            out.reserveCapacity(allSeries.count)
            for arr in allSeries where index < arr.count {
                if let num = arr[index] as? NSNumber {
                    out.append(num.doubleValue)
                }
            }
            return out
        }

        let currentBlock = json["current"] as? [String: Any]
        let currentTimeStr = currentBlock?["time"] as? String

        var points: [HourlyWeatherPoint] = []
        var rawIndexByPoint: [Int] = []
        points.reserveCapacity(times.count)
        rawIndexByPoint.reserveCapacity(times.count)

        for rawIdx in 0..<times.count {
            let timeStr = times[rawIdx]
            guard let date = formatter.date(from: timeStr) else { continue }
            let hourLabel = timeStr.count >= 13 ? String(timeStr.dropFirst(11).prefix(2)) : "00"

            let temps = values(in: tempSeries, at: rawIdx)
            guard !temps.isEmpty else { continue }
            let temp = RainEnsembleEngine.median(of: temps)

            let apparentVals = values(in: apparentSeries, at: rawIdx)
            let apparent = apparentVals.isEmpty ? nil : RainEnsembleEngine.median(of: apparentVals)

            let precipVals = values(in: precipSeries, at: rawIdx).map { max(0, $0) }
            let precipMM = precipVals.isEmpty ? 0 : RainEnsembleEngine.median(of: precipVals)
            let wetModelCount = precipVals.filter { $0 >= 0.3 }.count
            let rainChance = precipVals.isEmpty ? nil : Double(wetModelCount) / Double(precipVals.count)

            let popVals = values(in: popSeries, at: rawIdx)
            let pop = popVals.isEmpty ? nil : Int(RainEnsembleEngine.median(of: popVals).rounded())

            let codeVals = values(in: codeSeries, at: rawIdx).map { Int($0.rounded()) }
            let weatherCode = deriveHourlyWeatherCode(codes: codeVals, precipMM: precipMM)

            let isRainy = WeatherCodeDescriptor.isRainCode(weatherCode)
                || precipMM >= 0.3
                || (pop ?? 0) >= 55

            points.append(
                HourlyWeatherPoint(
                    date: date,
                    hourLabel: hourLabel,
                    temperatureC: temp,
                    apparentTemperatureC: apparent,
                    weatherCode: weatherCode,
                    precipitationProbability: pop,
                    precipitationMM: precipMM,
                    rainChance: rainChance,
                    isRainy: isRainy
                )
            )
            rawIndexByPoint.append(rawIdx)
        }

        guard !points.isEmpty else {
            return ([], 0, nil, modelCount)
        }

        let nowIdx: Int
        if let currentTimeStr, currentTimeStr.count >= 13,
           let matchedIdx = points.indices.first(where: { times[rawIndexByPoint[$0]].hasPrefix(String(currentTimeStr.prefix(13))) }) {
            nowIdx = matchedIdx
        } else {
            let targetDate = currentTimeStr.flatMap { formatter.date(from: $0) } ?? now
            var bestIdx = 0
            var bestDiff = TimeInterval.greatestFiniteMagnitude
            for (idx, pt) in points.enumerated() {
                let diff = abs(pt.date.timeIntervalSince(targetDate))
                if diff < bestDiff {
                    bestDiff = diff
                    bestIdx = idx
                }
            }
            nowIdx = bestIdx
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let currentPoint = points[nowIdx]
        let todaySlice = points.filter { cal.isDate($0.date, inSameDayAs: currentPoint.date) }
        let dailyHigh = todaySlice.map(\.temperatureC).max()
        let dailyLow = todaySlice.map(\.temperatureC).min()

        let rawNowIdx = rawIndexByPoint[nowIdx]
        let humVals = values(in: humiditySeries, at: rawNowIdx)
        let windVals = values(in: windSeries, at: rawNowIdx)
        let uvVals = values(in: uvSeries, at: rawNowIdx)
        let cloudVals = values(in: cloudSeries, at: rawNowIdx)

        let currentSummary = OpenMeteoCurrentSummary(
            temperatureC: currentPoint.temperatureC,
            apparentTemperatureC: currentPoint.apparentTemperatureC,
            humidityPercent: humVals.isEmpty ? nil : Int(RainEnsembleEngine.median(of: humVals).rounded()),
            windSpeedKmh: windVals.isEmpty ? nil : RainEnsembleEngine.median(of: windVals),
            weatherCode: currentPoint.weatherCode,
            precipitationProbability: currentPoint.precipitationProbability,
            dailyHighC: dailyHigh,
            dailyLowC: dailyLow,
            uvIndex: uvVals.isEmpty ? nil : RainEnsembleEngine.median(of: uvVals),
            cloudCoverPercent: cloudVals.isEmpty ? nil : Int(RainEnsembleEngine.median(of: cloudVals).rounded())
        )

        return (points, nowIdx, currentSummary, modelCount)
    }

    private static func parseDaily(
        json: [String: Any],
        utcOffsetSeconds: Int,
        todayPrefix: String?,
        now: Date
    ) -> [DailyWeatherDay] {
        guard let daily = json["daily"] as? [String: Any],
              let times = daily["time"] as? [String],
              !times.isEmpty else {
            return []
        }

        let tz = TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .current
        let dayFmt = DateFormatter()
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        dayFmt.timeZone = tz
        dayFmt.dateFormat = "yyyy-MM-dd"

        let dateTimeFmt = DateFormatter()
        dateTimeFmt.locale = Locale(identifier: "en_US_POSIX")
        dateTimeFmt.timeZone = tz
        dateTimeFmt.dateFormat = "yyyy-MM-dd'T'HH:mm"

        func series(for field: String) -> [[Any]] {
            let modelSeries: [[Any]] = ensembleModels.compactMap { model in
                daily["\(field)_\(model)"] as? [Any]
            }
            if !modelSeries.isEmpty { return modelSeries }
            let prefixed: [[Any]] = daily.compactMap { key, value in
                guard key.hasPrefix("\(field)_"), let arr = value as? [Any] else { return nil }
                return arr
            }
            if !prefixed.isEmpty { return prefixed }
            if let single = daily[field] as? [Any] { return [single] }
            return []
        }

        func numericValues(in allSeries: [[Any]], at index: Int) -> [Double] {
            var out: [Double] = []
            out.reserveCapacity(allSeries.count)
            for arr in allSeries where index < arr.count {
                if let num = arr[index] as? NSNumber {
                    out.append(num.doubleValue)
                }
            }
            return out
        }

        func firstString(in allSeries: [[Any]], at index: Int) -> String? {
            for arr in allSeries where index < arr.count {
                if let str = arr[index] as? String, !str.isEmpty {
                    return str
                }
            }
            return nil
        }

        let maxSeries = series(for: "temperature_2m_max")
        let minSeries = series(for: "temperature_2m_min")
        let codeSeries = series(for: "weather_code")
        let popSeries = series(for: "precipitation_probability_max")
        let sumSeries = series(for: "precipitation_sum")
        let uvSeries = series(for: "uv_index_max")
        let windSeries = series(for: "wind_speed_10m_max")
        let sunriseSeries = series(for: "sunrise")
        let sunsetSeries = series(for: "sunset")

        var days: [DailyWeatherDay] = []
        days.reserveCapacity(times.count)

        for (idx, dayStr) in times.enumerated() {
            guard let date = dayFmt.date(from: dayStr) else { continue }
            let maxVals = numericValues(in: maxSeries, at: idx)
            let minVals = numericValues(in: minSeries, at: idx)
            guard !maxVals.isEmpty, !minVals.isEmpty else { continue }

            let tempMax = RainEnsembleEngine.median(of: maxVals)
            let tempMin = RainEnsembleEngine.median(of: minVals)

            let sumVals = numericValues(in: sumSeries, at: idx).map { max(0, $0) }
            let precipSum = sumVals.isEmpty ? 0 : RainEnsembleEngine.median(of: sumVals)

            let popVals = numericValues(in: popSeries, at: idx)
            let popMax = popVals.isEmpty ? nil : Int(RainEnsembleEngine.median(of: popVals).rounded())

            let uvVals = numericValues(in: uvSeries, at: idx)
            let uvMax = uvVals.isEmpty ? nil : RainEnsembleEngine.median(of: uvVals)

            let windVals = numericValues(in: windSeries, at: idx)
            let windMax = windVals.isEmpty ? nil : RainEnsembleEngine.median(of: windVals)

            let codeVals = numericValues(in: codeSeries, at: idx).map { Int($0.rounded()) }
            let weatherCode = deriveHourlyWeatherCode(codes: codeVals, precipMM: precipSum >= 1.0 ? precipSum / 4.0 : 0)

            let sunrise = firstString(in: sunriseSeries, at: idx).flatMap { dateTimeFmt.date(from: $0) }
            let sunset = firstString(in: sunsetSeries, at: idx).flatMap { dateTimeFmt.date(from: $0) }

            days.append(
                DailyWeatherDay(
                    id: dayStr,
                    date: date,
                    weatherCode: weatherCode,
                    tempMaxC: tempMax,
                    tempMinC: tempMin,
                    precipitationProbabilityMax: popMax,
                    precipitationSumMM: precipSum,
                    uvIndexMax: uvMax,
                    windSpeedMaxKmh: windMax,
                    sunrise: sunrise,
                    sunset: sunset
                )
            )
        }

        let effectiveToday = todayPrefix ?? dayFmt.string(from: now)
        if days.contains(where: { $0.id >= effectiveToday }) {
            days = days.filter { $0.id >= effectiveToday }
        }

        return days
    }

    private static func deriveHourlyWeatherCode(codes: [Int], precipMM: Double) -> Int {
        if !codes.isEmpty {
            let stormCount = codes.filter { $0 >= 95 }.count
            if stormCount * 2 >= codes.count { return 95 }
            let fogCount = codes.filter { $0 == 45 || $0 == 48 }.count
            if fogCount * 2 > codes.count { return 45 }
        }
        if precipMM >= 7.5 { return 65 }
        if precipMM >= 2.5 { return 63 }
        if precipMM >= 0.3 { return 61 }
        if !codes.isEmpty {
            let sorted = codes.sorted()
            return sorted[sorted.count / 2]
        }
        return 0
    }
}
