import CoreGraphics
import Foundation
import Testing
@testable import LumiLiteCore

@Suite("WeatherHourlySpline & BriefingCard")
@MainActor
struct WeatherAndBriefingTests {
    @Test("OpenMeteoClient parses multi-model hourly curve, daily high/low, feels-like, and rain-hour highlights")
    func openMeteoHourlyParsing() throws {
        var times: [String] = []
        var tempsM1: [Double] = []
        var tempsM2: [Double] = []
        var feelsM1: [Double] = []
        var codesM1: [Int] = []
        var popsM1: [Int] = []
        var precipsM1: [Double] = []
        var humidityM1: [Int] = []
        var windM1: [Double] = []

        for h in 0..<24 {
            times.append(String(format: "2026-12-14T%02d:00", h))
            let t = 25.0 + Double(h % 8) // min 25, max 32
            tempsM1.append(t)
            tempsM2.append(t + 1.0)
            feelsM1.append(t + 4.0)
            let rainy = (h == 13 || h == 14)
            codesM1.append(rainy ? 61 : 2)
            popsM1.append(rainy ? 75 : 10)
            precipsM1.append(rainy ? 1.4 : 0.0)
            humidityM1.append(78)
            windM1.append(9.5)
        }

        let json: [String: Any] = [
            "utc_offset_seconds": 25200,
            "current": ["time": "2026-12-14T06:15", "temperature_2m": 26.0],
            "hourly": [
                "time": times,
                "temperature_2m_ecmwf_ifs025": tempsM1,
                "temperature_2m_gfs_seamless": tempsM2,
                "apparent_temperature_ecmwf_ifs025": feelsM1,
                "weather_code_ecmwf_ifs025": codesM1,
                "precipitation_probability_ecmwf_ifs025": popsM1,
                "precipitation_ecmwf_ifs025": precipsM1,
                "relative_humidity_2m_ecmwf_ifs025": humidityM1,
                "wind_speed_10m_ecmwf_ifs025": windM1
            ]
        ]

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 25200)
        df.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let refDate = try #require(df.date(from: "2026-12-14T11:00"))

        let result = try #require(OpenMeteoClient.parseForecast(json: json, now: refDate))
        #expect(result.hourly.count == 24)
        #expect(result.nowHourIndex == 6)

        let current = try #require(result.current)
        #expect(current.dailyHighC == 32.5)
        #expect(current.dailyLowC == 25.5)
        #expect(current.humidityPercent == 78)
        #expect(current.windSpeedKmh == 9.5)
        #expect(current.apparentTemperatureC != nil)

        #expect(result.hourly[6].isRainy == false)
        #expect(result.hourly[13].isRainy == true)
        #expect(result.hourly[14].isRainy == true)
        #expect(result.hourly[13].hourLabel == "13")
    }

    @Test("RainEnsembleEngine formats natural ensemble forecast count copy")
    func ensembleRainBannerCopy() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let start = now.addingTimeInterval(7 * 3600)
        let end = start.addingTimeInterval(2 * 3600)
        let window = RainWindow(
            start: start,
            end: end,
            peakRateMMPerHour: 1.6,
            maxChance: 4.0 / 6.0,
            intensity: .light,
            agreeingSources: 4,
            totalSources: 6
        )

        let summary = RainEnsembleEngine.buildAlert(windows: [window], now: now)
        #expect(summary.headline.contains("4 of 6 forecasts"))
        #expect(summary.headline.lowercased().contains("possible"))
        #expect(summary.headline.contains("until about"))
    }

    @Test("BriefingBuilder resolves greeting, name, last-here summary, and merges LMS deadlines with classes")
    func briefingBuilderAndFormatting() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 14
        comps.hour = 8
        comps.minute = 30
        let morningNow = Calendar.current.date(from: comps)!
        let lastHere = morningNow.addingTimeInterval(-45 * 60)

        let lmsItem = AcademicDeadline(
            id: "a1",
            campus: .ugm,
            courseCode: "MII-2201",
            courseName: "Basis Data",
            title: "Tugas Query",
            dueDate: morningNow.addingTimeInterval(2 * 3600),
            submissionStatus: .draft
        )
        let weekday = Calendar.current.component(.weekday, from: morningNow)
        let classItem = ClassSession(
            id: "c1",
            campus: .ugm,
            courseCode: "MII-2202",
            courseName: "Sistem Operasi",
            weekday: weekday,
            startHour: 10,
            startMinute: 0,
            endHour: 11,
            endMinute: 40,
            location: "S2.104"
        )

        let state = BriefingBuilder.build(
            kind: .hello,
            lastActiveAt: lastHere,
            now: morningNow,
            callMe: "",
            lmsFullName: "Evans Kano",
            systemUserName: "System User",
            lmsDeadlines: [lmsItem],
            classSessions: [classItem],
            clock24: true,
            language: .en
        )

        #expect(state.greetingHeadline(language: .en) == "Good morning, Evans.")
        #expect(state.items.count == 2)
        #expect(state.items[0].targetPage == .classes) // 10:00 comes before 10:30
        #expect(state.items[1].targetPage == .deadlines)
        #expect(state.items[1].isUrgent == true)
        #expect(state.items[1].subtitle.contains("draft"))
        #expect(state.summarySubtitle(clock24: true, language: .en).contains("Last here at"))
        #expect(state.summarySubtitle(clock24: true, language: .en).contains("2 needs you"))
    }

    @Test("NotchGeometryEngine sizes BriefingCardView without clipping and restores idle pill on dismiss")
    func briefingCardGeometryAndDismissRestore() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 37)
        let settings = LumiSettings()

        for count in [0, 1, 2, 4, 6] {
            let items = (0..<count).map { idx in
                BriefingAgendaItem(id: "\(idx)", timeLabel: "09:00", title: "Item \(idx)", subtitle: "Course")
            }
            let briefing = BriefingCardState(
                kind: .hello,
                lastActiveAt: Date().addingTimeInterval(-3600),
                generatedAt: Date(),
                userName: "Evans",
                items: items
            )

            for scale in [0.8, 1.0, 1.2] {
                var scaledSettings = settings
                scaledSettings.scale = scale
                let layout = NotchGeometryEngine.computeLayout(
                    metrics: metrics,
                    settings: scaledSettings,
                    mode: .briefing(briefing),
                    hasActiveLiveStrip: false
                )
                let canvas = NotchGeometryEngine.fixedCanvasSize(metrics: metrics, settings: scaledSettings, screenWidth: 1512)
                let expectedBase = NotchGeometryEngine.briefingCardSize(itemCount: count)

                #expect(layout.bodyWidth >= expectedBase.width)
                #expect(layout.bodyHeight >= expectedBase.height + layout.contentTop - 0.5)
                #expect(layout.capsuleWidth * layout.scale <= canvas.width)
                #expect(layout.bodyHeight * layout.scale <= canvas.height)
            }
        }

        // Transition back to idle must restore valid non-zero physical notch resting pill
        let restoredIdle = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .idle,
            hasActiveLiveStrip: false
        )
        #expect(restoredIdle.isPhysicalNotchIdle == true)
        #expect(abs(restoredIdle.bodyWidth - 332.0) < 0.5)
        #expect(abs(restoredIdle.bodyHeight - 39.0) < 0.5)
    }

    @Test("OpenMeteoClient parses multi-day daily forecast, UV index, cloud cover, and sunrise/sunset")
    func openMeteoMultiDayParsing() throws {
        let json: [String: Any] = [
            "utc_offset_seconds": 25200,
            "current": ["time": "2026-12-14T11:00", "temperature_2m": 31.0],
            "hourly": [
                "time": ["2026-12-14T10:00", "2026-12-14T11:00"],
                "temperature_2m_ecmwf_ifs025": [30.0, 31.0],
                "weather_code_ecmwf_ifs025": [2, 2],
                "uv_index_ecmwf_ifs025": [6.5, 8.2],
                "cloud_cover_ecmwf_ifs025": [35, 42]
            ],
            "daily": [
                "time": ["2026-12-14", "2026-12-15", "2026-12-16", "2026-12-17", "2026-12-18"],
                "weather_code_ecmwf_ifs025": [2, 61, 63, 95, 1],
                "temperature_2m_max_ecmwf_ifs025": [32.0, 30.0, 29.0, 28.0, 33.0],
                "temperature_2m_max_gfs_seamless": [33.0, 31.0, 29.0, 29.0, 33.0],
                "temperature_2m_min_ecmwf_ifs025": [24.0, 23.5, 23.0, 22.5, 24.5],
                "precipitation_probability_max_ecmwf_ifs025": [20, 75, 85, 90, 15],
                "precipitation_sum_ecmwf_ifs025": [0.2, 6.4, 14.0, 22.5, 0.0],
                "uv_index_max_ecmwf_ifs025": [9.0, 7.5, 6.0, 5.5, 10.0],
                "wind_speed_10m_max_ecmwf_ifs025": [14.0, 18.0, 22.0, 30.0, 12.0],
                "sunrise_ecmwf_ifs025": ["2026-12-14T05:32", "2026-12-15T05:32", "2026-12-16T05:33", "2026-12-17T05:33", "2026-12-18T05:34"],
                "sunset_ecmwf_ifs025": ["2026-12-14T18:05", "2026-12-15T18:06", "2026-12-16T18:06", "2026-12-17T18:07", "2026-12-18T18:07"]
            ]
        ]

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 25200)
        df.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let refDate = try #require(df.date(from: "2026-12-14T11:00"))

        let result = try #require(OpenMeteoClient.parseForecast(json: json, now: refDate))
        #expect(result.daily.count == 5)
        #expect(result.daily[0].id == "2026-12-14")
        #expect(result.daily[0].tempMaxC == 32.5)
        #expect(result.daily[0].tempMinC == 24.0)
        #expect(result.daily[0].sunrise != nil)
        #expect(result.daily[0].sunset != nil)
        #expect(result.daily[1].precipitationProbabilityMax == 75)
        #expect(result.daily[3].weatherCode == 95)

        let current = try #require(result.current)
        #expect(current.uvIndex == 8.2)
        #expect(current.cloudCoverPercent == 42)
    }

    @Test("WeatherHeadsUpBuilder generates contextual Lumi recommendations for rain, heat, UV, wind, and clear skies")
    func weatherHeadsUpBuilderScenarios() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 14
        comps.hour = 12
        comps.minute = 0
        let noon = Calendar.current.date(from: comps)!

        // 1. Umbrella prompt takes top priority
        let rainWindow = RainWindow(
            start: noon.addingTimeInterval(30 * 60),
            end: noon.addingTimeInterval(90 * 60),
            peakRateMMPerHour: 4.5,
            maxChance: 0.85,
            intensity: .moderate,
            agreeingSources: 6,
            totalSources: 7
        )
        let umbrellaSnap = WeatherSnapshot(
            location: .defaultUIDepok,
            bmkgAreaName: "Pondok Cina",
            current: OpenMeteoCurrentSummary(temperatureC: 29, weatherCode: 2),
            slots: [],
            rainWindows: [rainWindow],
            alert: RainAlertSummary(
                headline: "Rain in 30 minutes",
                detail: "6 of 7 forecasts",
                window: rainWindow,
                umbrellaClassPrompt: "Bring an umbrella to Sistem Operasi"
            )
        )
        let umbrellaHU = WeatherHeadsUpBuilder.build(snapshot: umbrellaSnap, now: noon, language: .en)
        #expect(umbrellaHU.kind == .rain)
        #expect(umbrellaHU.title.contains("Sistem Operasi"))

        // 2. Heat warning
        let hotSnap = WeatherSnapshot(
            location: .defaultUIDepok,
            bmkgAreaName: "Depok",
            current: OpenMeteoCurrentSummary(temperatureC: 33.5, apparentTemperatureC: 37.0, weatherCode: 1),
            slots: [],
            rainWindows: [],
            alert: RainAlertSummary(headline: "No rain expected", detail: "Clear")
        )
        let hotHU = WeatherHeadsUpBuilder.build(snapshot: hotSnap, now: noon, language: .id)
        #expect(hotHU.kind == .heat)
        #expect(hotHU.title.contains("37"))

        // 3. Strong UV during midday
        let uvSnap = WeatherSnapshot(
            location: .defaultUIDepok,
            bmkgAreaName: "Bandung",
            current: OpenMeteoCurrentSummary(temperatureC: 27.0, apparentTemperatureC: 28.0, weatherCode: 1, uvIndex: 9.0),
            slots: [],
            rainWindows: [],
            alert: RainAlertSummary(headline: "No rain expected", detail: "Clear")
        )
        let uvHU = WeatherHeadsUpBuilder.build(snapshot: uvSnap, now: noon, language: .en)
        #expect(uvHU.kind == .strongSun)

        // 4. Clear calm day
        let clearSnap = WeatherSnapshot(
            location: .defaultUIDepok,
            bmkgAreaName: "Yogyakarta",
            current: OpenMeteoCurrentSummary(temperatureC: 26.0, apparentTemperatureC: 27.0, windSpeedKmh: 8.0, weatherCode: 1, dailyHighC: 30, dailyLowC: 23, uvIndex: 3.0),
            slots: [],
            rainWindows: [],
            alert: RainAlertSummary(headline: "No rain expected", detail: "Clear")
        )
        let clearHU = WeatherHeadsUpBuilder.build(snapshot: clearSnap, now: noon, language: .id)
        #expect(clearHU.kind == .clear)

        // 5. ITB sample briefing preview mentions SIX
        let itbPreview = BriefingBuilder.samplePreview(campus: .itb, now: noon, language: .id)
        #expect(itbPreview.items.contains(where: { $0.subtitle.contains("SIX") }))
    }

    @Test("OpenMeteoClient builds past_days=2 + forecast_days=7 URL and parses 9-day hourly window with synced daily forecast")
    func openMeteoPastAndForecastDaysParsing() throws {
        let url = try #require(OpenMeteoClient.buildForecastURL(latitude: -6.3606, longitude: 106.8272))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let queryMap = Dictionary(uniqueKeysWithValues: items.compactMap { item -> (String, String)? in
            guard let val = item.value else { return nil }
            return (item.name, val)
        })
        #expect(queryMap["past_days"] == "2")
        #expect(queryMap["forecast_days"] == "7")
        #expect(queryMap["past_minutely_15"] == "0")
        #expect(queryMap["forecast_minutely_15"] == "48")

        // Build 9 days: 2026-12-12 .. 2026-12-20 (today = 2026-12-14, dayIndex 2)
        var hourlyTimes: [String] = []
        var hourlyTemps: [Double] = []
        var hourlyCodes: [Int] = []
        var dailyTimes: [String] = []
        var dailyMax: [Double] = []
        var dailyMin: [Double] = []
        var dailyCodes: [Int] = []

        for dayOffset in 0..<9 {
            let dayNum = 12 + dayOffset
            let dateStr = String(format: "2026-12-%02d", dayNum)
            dailyTimes.append(dateStr)
            let baseTemp = 20.0 + Double(dayOffset) * 2.0 // Day 2 (today) base = 24.0
            dailyMin.append(baseTemp)
            dailyMax.append(baseTemp + 7.0)
            dailyCodes.append(dayOffset == 3 ? 61 : 2)

            for h in 0..<24 {
                hourlyTimes.append(String(format: "%@T%02d:00", dateStr, h))
                hourlyTemps.append(baseTemp + Double(h % 8)) // today: min 24.0, max 31.0
                hourlyCodes.append(2)
            }
        }

        let json: [String: Any] = [
            "utc_offset_seconds": 25200,
            "current": ["time": "2026-12-14T09:15", "temperature_2m": 25.0],
            "hourly": [
                "time": hourlyTimes,
                "temperature_2m_ecmwf_ifs025": hourlyTemps,
                "weather_code_ecmwf_ifs025": hourlyCodes
            ],
            "daily": [
                "time": dailyTimes,
                "weather_code_ecmwf_ifs025": dailyCodes,
                "temperature_2m_max_ecmwf_ifs025": dailyMax,
                "temperature_2m_min_ecmwf_ifs025": dailyMin
            ]
        ]

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 25200)
        df.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let refDate = try #require(df.date(from: "2026-12-14T09:15"))

        let result = try #require(OpenMeteoClient.parseForecast(json: json, now: refDate))
        #expect(result.hourly.count == 216)
        #expect(result.nowHourIndex == 57) // 2 * 24 + 9
        #expect(result.hourly[57].hourLabel == "09")

        // Today's daily high/low must reflect day 2 (2026-12-14: 24..31), not day 0 (20..27)
        let current = try #require(result.current)
        #expect(current.dailyLowC == 24.0)
        #expect(current.dailyHighC == 31.0)

        // Daily forecast must stay synced starting from today (7 forward days)
        #expect(result.daily.count == 7)
        #expect(result.daily.first?.id == "2026-12-14")
        #expect(result.daily.last?.id == "2026-12-20")
    }

    @Test("WeatherDayBoundaryBuilder computes multi-day boundaries, localized labels, and active visible day")
    func hourlyDayBoundariesAndActiveDayTracking() throws {
        let tz = TimeZone(secondsFromGMT: 25200)!
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = tz
        df.dateFormat = "yyyy-MM-dd'T'HH:mm"

        var points: [HourlyWeatherPoint] = []
        for dayOffset in 0..<9 {
            let dayNum = 12 + dayOffset
            for h in 0..<24 {
                let ts = String(format: "2026-12-%02dT%02d:00", dayNum, h)
                let date = try #require(df.date(from: ts))
                points.append(
                    HourlyWeatherPoint(
                        date: date,
                        hourLabel: String(format: "%02d", h),
                        temperatureC: 27.0,
                        weatherCode: 2
                    )
                )
            }
        }

        let boundaries = WeatherDayBoundaryBuilder.buildBoundaries(
            hourly: points,
            nowIndex: 57,
            utcOffsetSeconds: 25200
        )
        #expect(boundaries.count == 9)
        #expect(boundaries.map(\.startIndex) == [0, 24, 48, 72, 96, 120, 144, 168, 192])
        #expect(boundaries.map(\.dayOffsetFromToday) == [-2, -1, 0, 1, 2, 3, 4, 5, 6])

        #expect(boundaries[1].shortLabel(language: .id, timeZone: tz) == "Kemarin")
        #expect(boundaries[2].shortLabel(language: .id, timeZone: tz) == "Hari ini")
        #expect(boundaries[3].shortLabel(language: .id, timeZone: tz) == "Besok")

        #expect(boundaries[1].shortLabel(language: .en, timeZone: tz) == "Yest")
        #expect(boundaries[2].shortLabel(language: .en, timeZone: tz) == "Today")
        #expect(boundaries[3].shortLabel(language: .en, timeZone: tz) == "Tmrw")

        #expect(boundaries[1].headerLabel(language: .id, timeZone: tz).hasPrefix("Kemarin"))
        #expect(boundaries[2].headerLabel(language: .id, timeZone: tz).hasPrefix("Hari ini"))
        #expect(boundaries[3].headerLabel(language: .en, timeZone: tz).hasPrefix("Tomorrow"))

        // Active day tracks horizontal scroll position across yesterday, today, tomorrow, and +3d
        let slotW = 50.0
        let viewportW = 420.0
        let yesterdayActive = WeatherDayBoundaryBuilder.activeBoundary(in: boundaries, scrollX: 24.0 * slotW, viewportWidth: viewportW, slotWidth: slotW)
        #expect(yesterdayActive?.dayOffsetFromToday == -1)

        let nowScroll = HourlyCurveScrollMath.focusOffsetForNow(nowIndex: 57, pointCount: points.count, slotWidth: slotW, viewportWidth: viewportW)
        let todayActive = WeatherDayBoundaryBuilder.activeBoundary(in: boundaries, scrollX: nowScroll, viewportWidth: viewportW, slotWidth: slotW)
        #expect(todayActive?.dayOffsetFromToday == 0)

        let tomorrowActive = WeatherDayBoundaryBuilder.activeBoundary(in: boundaries, scrollX: 74.0 * slotW, viewportWidth: viewportW, slotWidth: slotW)
        #expect(tomorrowActive?.dayOffsetFromToday == 1)

        let plus3Active = WeatherDayBoundaryBuilder.activeBoundary(in: boundaries, scrollX: 122.0 * slotW, viewportWidth: viewportW, slotWidth: slotW)
        #expect(plus3Active?.dayOffsetFromToday == 3)
    }

    @Test("HourlyCurveScrollMath translates mouse vertical wheel and trackpad horizontal swipe with boundary clamping")
    func hourlyCurveScrollMappingAndClamping() {
        // 1. Trackpad 2-finger horizontal swipe
        let trackpadDelta = HourlyCurveScrollMath.horizontalDelta(
            scrollingDeltaX: -18.0,
            scrollingDeltaY: 2.0,
            hasPreciseScrollingDeltas: true
        )
        #expect(trackpadDelta == -18.0)

        let maxScroll = HourlyCurveScrollMath.maxScrollOffset(pointCount: 216, slotWidth: 50.0, viewportWidth: 420.0)
        #expect(maxScroll == 10380.0)

        let afterTrackpad = HourlyCurveScrollMath.applyScrollDelta(currentOffset: 200.0, horizontalDelta: trackpadDelta, maxScroll: maxScroll)
        #expect(afterTrackpad == 218.0)

        // 2. Standard mouse scroll wheel down/up translates to horizontal scroll without Shift
        let mouseDownDelta = HourlyCurveScrollMath.horizontalDelta(
            scrollingDeltaX: 0.0,
            scrollingDeltaY: -2.0,
            hasPreciseScrollingDeltas: false
        )
        #expect(mouseDownDelta == -28.0)
        let afterMouseDown = HourlyCurveScrollMath.applyScrollDelta(currentOffset: 500.0, horizontalDelta: mouseDownDelta, maxScroll: maxScroll)
        #expect(afterMouseDown == 528.0)

        let mouseUpDelta = HourlyCurveScrollMath.horizontalDelta(
            scrollingDeltaX: 0.0,
            scrollingDeltaY: 2.0,
            hasPreciseScrollingDeltas: false
        )
        #expect(mouseUpDelta == 28.0)
        let afterMouseUp = HourlyCurveScrollMath.applyScrollDelta(currentOffset: 500.0, horizontalDelta: mouseUpDelta, maxScroll: maxScroll)
        #expect(afterMouseUp == 472.0)

        // 3. Clamping at start (0) and end (maxScroll)
        let clampedLeft = HourlyCurveScrollMath.applyScrollDelta(currentOffset: 10.0, horizontalDelta: 50.0, maxScroll: maxScroll)
        #expect(clampedLeft == 0.0)

        let clampedRight = HourlyCurveScrollMath.applyScrollDelta(currentOffset: maxScroll - 10.0, horizontalDelta: -50.0, maxScroll: maxScroll)
        #expect(clampedRight == maxScroll)

        // 4. Now-focus offset frames middle index cleanly and clamps at edges
        let midFocus = HourlyCurveScrollMath.focusOffsetForNow(nowIndex: 57, pointCount: 216, slotWidth: 50.0, viewportWidth: 420.0)
        let nowCenterX = (57.0 + 0.5) * 50.0
        #expect(nowCenterX > midFocus && nowCenterX < midFocus + 420.0)

        let startFocus = HourlyCurveScrollMath.focusOffsetForNow(nowIndex: 0, pointCount: 216, slotWidth: 50.0, viewportWidth: 420.0)
        #expect(startFocus == 0.0)

        let endFocus = HourlyCurveScrollMath.focusOffsetForNow(nowIndex: 215, pointCount: 216, slotWidth: 50.0, viewportWidth: 420.0)
        #expect(endFocus == maxScroll)
    }

    @Test("BriefingCardVerticalLayout fits empty and short agenda lists without clipping or scrolling")
    func briefingVerticalLayoutEmptyAndShortLists() {
        for hasContentTop in [false, true] {
            let empty = NotchGeometryEngine.briefingVerticalLayout(
                itemCount: 0,
                hasContentTop: hasContentTop
            )
            #expect(empty.listViewportHeight == 0)
            #expect(empty.isListScrollable == false)
            #expect(empty.fitsWithoutClipping)
            #expect(empty.contentBottomY <= empty.totalCardHeight)
            #expect(empty.totalCardHeight >= BriefingCardVerticalLayout.minCardHeight)

            for count in [1, 2] {
                let shortLayout = NotchGeometryEngine.briefingVerticalLayout(
                    itemCount: count,
                    hasContentTop: hasContentTop
                )
                #expect(shortLayout.listViewportHeight > 0)
                #expect(shortLayout.isListScrollable == false)
                #expect(shortLayout.fitsWithoutClipping)
                #expect(shortLayout.contentBottomY <= shortLayout.totalCardHeight)
                #expect(shortLayout.totalCardHeight <= BriefingCardVerticalLayout.maxCardHeight)
            }
        }
    }

    @Test("BriefingCardVerticalLayout clamps dense 12+ item lists with long titles so footer never clips")
    func briefingVerticalLayoutDenseLongListClamping() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 37)

        for count in [12, 20] {
            for hasContentTop in [false, true] {
                // Simulate tall 2-line greeting header and 2-line wrapped long agenda titles
                let dense = NotchGeometryEngine.briefingVerticalLayout(
                    itemCount: count,
                    hasContentTop: hasContentTop,
                    headerHeight: 82,
                    footerHeight: 34,
                    estimatedRowHeight: 62
                )
                let naturalListHeight = CGFloat(count) * 62 + CGFloat(count - 1) * BriefingCardVerticalLayout.rowSpacing

                #expect(dense.totalCardHeight == BriefingCardVerticalLayout.maxCardHeight)
                #expect(dense.isListScrollable == true)
                #expect(dense.listViewportHeight > 0)
                #expect(dense.listViewportHeight < naturalListHeight)
                #expect(dense.fitsWithoutClipping)
                #expect(dense.contentBottomY <= dense.totalCardHeight + 0.5)
            }

            // Verify full NSPanel capsule geometry still fits inside fixedCanvasSize across scales
            let items = (0..<count).map { idx in
                BriefingAgendaItem(
                    id: "long-\(idx)",
                    timeLabel: "09:30",
                    title: "Very Long Academic Assignment Title Number \(idx) With Extra Details That Wraps Across Two Lines",
                    subtitle: "CSGE602040 · Sistem Operasi · Due today"
                )
            }
            let state = BriefingCardState(
                kind: .back,
                lastActiveAt: Date().addingTimeInterval(-7200),
                generatedAt: Date(),
                userName: "Evans Kano",
                items: items
            )

            for scale in [0.8, 1.0, 1.2] {
                var settings = LumiSettings()
                settings.scale = scale
                let spec = NotchGeometryEngine.computeLayout(
                    metrics: metrics,
                    settings: settings,
                    mode: .briefing(state),
                    hasActiveLiveStrip: false,
                    screenWidth: 1512
                )
                let canvas = NotchGeometryEngine.fixedCanvasSize(
                    metrics: metrics,
                    settings: settings,
                    screenWidth: 1512
                )
                #expect(spec.bodyHeight == BriefingCardVerticalLayout.maxCardHeight + spec.contentTop)
                #expect(spec.capsuleWidth * spec.scale <= canvas.width)
                #expect(spec.bodyHeight * spec.scale <= canvas.height)
            }
        }
    }
}
