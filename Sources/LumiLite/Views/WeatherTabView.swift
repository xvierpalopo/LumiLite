import AppKit
import LumiLiteCore
import SwiftUI

public struct WeatherTabView: View {
    let monitor: WeatherMonitor
    let palette: ThemePalette
    let fahrenheit: Bool
    let language: AppLanguage
    let lumiEnabled: Bool
    let lumiLook: LumiLook
    let lumiCalm: Bool
    let weatherAlertsEnabled: Binding<Bool>?
    let onPreviewWeatherAlert: ((ProactiveWeatherAlert) -> Void)?

    @State private var hourlyScrollX: CGFloat = 0
    @State private var hourlyViewportWidth: CGFloat = 420
    @State private var dragStartScrollX: CGFloat? = nil
    @State private var isHoveringHourlyChart: Bool = false
    @State private var hasInitializedHourlyScroll: Bool = false
    #if DEBUG
    @State private var lastPreviewedAlert: ProactiveWeatherAlert? = nil
    #endif

    private static let slotWidth: CGFloat = 50
    private static let splineHeight: CGFloat = 68
    private static let stripHeight: CGFloat = 106

    public init(
        monitor: WeatherMonitor,
        palette: ThemePalette,
        fahrenheit: Bool = false,
        language: AppLanguage = .en,
        lumiEnabled: Bool = true,
        lumiLook: LumiLook = .classicDefault,
        lumiCalm: Bool = false,
        weatherAlertsEnabled: Binding<Bool>? = nil,
        onPreviewWeatherAlert: ((ProactiveWeatherAlert) -> Void)? = nil
    ) {
        self.monitor = monitor
        self.palette = palette
        self.fahrenheit = fahrenheit
        self.language = language
        self.lumiEnabled = lumiEnabled
        self.lumiLook = lumiLook
        self.lumiCalm = lumiCalm
        self.weatherAlertsEnabled = weatherAlertsEnabled
        self.onPreviewWeatherAlert = onPreviewWeatherAlert
    }

    private var isID: Bool { language == .id }

    public var body: some View {
        Group {
            if let snapshot = monitor.snapshot {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        weatherHeader(snapshot: snapshot)
                        ensembleRainBanner(snapshot: snapshot)

                        if snapshot.hourly.count >= 2 {
                            hourlySplineSection(
                                hours: snapshot.hourly,
                                nowIndex: snapshot.nowHourIndex,
                                boundaries: snapshot.dayBoundaries,
                                utcOffsetSeconds: snapshot.utcOffsetSeconds
                            )
                        }

                        lumiHeadsUpCard(snapshot: snapshot)

                        if !snapshot.daily.isEmpty {
                            multiDayForecastSection(
                                days: snapshot.daily,
                                utcOffsetSeconds: snapshot.utcOffsetSeconds
                            )
                        }

                        weatherDetailsGrid(snapshot: snapshot)

                        if let binding = weatherAlertsEnabled {
                            weatherAlertsRow(isOn: binding)
                        }

                        #if DEBUG
                        proactiveAlertPreviewSection()
                        #endif
                    }
                    .padding(.bottom, 16)
                }
                .onAppear {
                    if !hasInitializedHourlyScroll {
                        centerHourlyOnNow(nowIndex: snapshot.nowHourIndex, count: snapshot.hourly.count, animated: false)
                        hasInitializedHourlyScroll = true
                    }
                }
                .onChange(of: snapshot.updatedAt) { _, _ in
                    centerHourlyOnNow(nowIndex: snapshot.nowHourIndex, count: snapshot.hourly.count, animated: false)
                }
            } else if monitor.isLoading {
                VStack(spacing: 8) {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Text(isID ? "Memuat prakiraan BMKG + Open-Meteo..." : "Loading BMKG + Open-Meteo forecast...")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.text2)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 8) {
                    Spacer()
                    Text(monitor.errorMessage ?? (isID ? "Data cuaca belum tersedia." : "Weather data unavailable."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.text2)
                    Button(isID ? "Coba Lagi" : "Retry") {
                        Task { await monitor.refresh(force: true) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 1. Header (.wx-now)

    private func weatherHeader(snapshot: WeatherSnapshot) -> some View {
        let current = snapshot.current
        let areaLabel = snapshot.bmkgAreaName ?? snapshot.location.label
        let unitLabel = fahrenheit ? "°F" : "°C"

        return HStack(alignment: .top, spacing: 12) {
            if let current {
                Text("\(displayTemp(current.temperatureC))°")
                    .font(.system(size: 42, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                    .fixedSize()

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(WeatherCodeDescriptor.label(for: current.weatherCode))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        if let hi = current.dailyHighC, let lo = current.dailyLowC {
                            Text("H \(displayTemp(hi))° · L \(displayTemp(lo))°")
                        }
                        if let feels = current.apparentTemperatureC {
                            Text("· \(isID ? "Terasa" : "Feels") \(displayTemp(feels))°")
                        }
                    }
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)

                    HStack(spacing: 8) {
                        if let hum = current.humidityPercent {
                            HStack(spacing: 3) {
                                Image(systemName: "drop.fill")
                                    .font(.system(size: 9.5))
                                Text("\(hum)%")
                            }
                        }
                        if let wind = current.windSpeedKmh {
                            HStack(spacing: 3) {
                                Image(systemName: "wind")
                                    .font(.system(size: 9.5))
                                Text("\(Int(wind.rounded())) km/h")
                            }
                        }
                    }
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(palette.text3)
                }
                .padding(.top, 2)
            } else {
                Text(areaLabel)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.foreground)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Text("\(areaLabel) · \(unitLabel)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(palette.raised))

                Button {
                    Task { await monitor.refresh(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(palette.raised))
                }
                .buttonStyle(.plain)
                .disabled(monitor.isLoading)
                .help(isID ? "Muat ulang cuaca" : "Refresh weather")
            }
        }
    }

    // MARK: - 2. Ensemble Rain Banner (.wx-rain)

    private func ensembleRainBanner(snapshot: WeatherSnapshot) -> some View {
        let alert = snapshot.alert
        let hasRain = alert.window != nil
        let tint: Color = hasRain ? ThemePalette.info : ThemePalette.charge
        let bgOpacity: Double = hasRain ? 0.16 : 0.12

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                Image(systemName: hasRain ? "cloud.rain.fill" : "sun.max.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)

                VStack(alignment: .leading, spacing: 2) {
                    Text(alert.umbrellaClassPrompt ?? alert.headline)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    if alert.umbrellaClassPrompt != nil {
                        Text(alert.headline)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.text2)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 0)
            }

            if hasRain, !snapshot.slots.isEmpty {
                rainTimelineMiniBar(slots: Array(snapshot.slots.prefix(12)))
            }

            if !snapshot.sourceNames.isEmpty {
                let joined = snapshot.sourceNames.joined(separator: " · ")
                Text(joined)
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(tint.opacity(bgOpacity))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(tint.opacity(0.22), lineWidth: 0.75)
                )
        )
    }

    private func rainTimelineMiniBar(slots: [MergedRainSlot]) -> some View {
        let maxRate = max(2.5, slots.map { $0.medianMM * 4.0 }.max() ?? 2.5)
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(slots) { slot in
                let rate = slot.medianMM * 4.0
                let normalized = slot.isWet ? max(0.18, min(1.0, rate / maxRate)) : 0.08
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(slot.isWet ? ThemePalette.info.opacity(slot.chance >= 0.7 ? 0.9 : 0.45) : palette.raised)
                    .frame(maxWidth: .infinity)
                    .frame(height: 18 * normalized)
            }
        }
        .frame(height: 20, alignment: .bottom)
    }

    // MARK: - 3. Hourly Temperature Spline (Zero Nested ScrollView, Hover-Zone Horizontal Scroll)

    private func hourlySplineSection(
        hours: [HourlyWeatherPoint],
        nowIndex: Int,
        boundaries: [HourlyDayBoundary],
        utcOffsetSeconds: Int
    ) -> some View {
        let clampedNow = min(max(nowIndex, 0), max(0, hours.count - 1))
        let tz = TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .current
        let effectiveBoundaries = boundaries.isEmpty
            ? WeatherDayBoundaryBuilder.buildBoundaries(
                hourly: hours,
                nowIndex: clampedNow,
                utcOffsetSeconds: utcOffsetSeconds
            )
            : boundaries

        let maxScroll = CGFloat(
            HourlyCurveScrollMath.maxScrollOffset(
                pointCount: hours.count,
                slotWidth: Double(Self.slotWidth),
                viewportWidth: Double(hourlyViewportWidth)
            )
        )
        let clampedX = min(max(hourlyScrollX, 0), maxScroll)
        let nowFocusX = CGFloat(
            HourlyCurveScrollMath.focusOffsetForNow(
                nowIndex: clampedNow,
                pointCount: hours.count,
                slotWidth: Double(Self.slotWidth),
                viewportWidth: Double(hourlyViewportWidth)
            )
        )

        let nowCenterX = (CGFloat(clampedNow) + 0.5) * Self.slotWidth
        let nowInView = nowCenterX >= clampedX + Self.slotWidth * 0.4
            && nowCenterX <= clampedX + hourlyViewportWidth - Self.slotWidth * 0.4
        let showNowButton = !nowInView || abs(clampedX - nowFocusX) > Self.slotWidth * 0.6
        let canScrollLeft = clampedX > 2
        let canScrollRight = clampedX < maxScroll - 2

        let activeBoundary = WeatherDayBoundaryBuilder.activeBoundary(
            in: effectiveBoundaries,
            scrollX: Double(clampedX),
            viewportWidth: Double(hourlyViewportWidth),
            slotWidth: Double(Self.slotWidth)
        )
        let headerTitle = activeBoundary?.headerLabel(language: language, timeZone: tz)
            ?? (isID ? "Hari ini" : "Today")

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(headerTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if showNowButton {
                    Button {
                        centerHourlyOnNow(nowIndex: clampedNow, count: hours.count, animated: true)
                    } label: {
                        Text(isID ? "Kini" : "Now")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(palette.raised))
                    }
                    .buttonStyle(.plain)
                    .help(isID ? "Kembali ke jam sekarang" : "Jump back to current hour")
                }

                HStack(spacing: 3) {
                    Button {
                        stepHourlyScroll(by: -4 * Self.slotWidth, maxScroll: maxScroll)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(canScrollLeft ? palette.foreground : palette.text3.opacity(palette.isLight ? 0.55 : 0.45))
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(palette.raised))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canScrollLeft)
                    .help(isID ? "Geser jam sebelumnya" : "Scroll earlier hours")

                    Button {
                        stepHourlyScroll(by: 4 * Self.slotWidth, maxScroll: maxScroll)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(canScrollRight ? palette.foreground : palette.text3.opacity(palette.isLight ? 0.55 : 0.45))
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(palette.raised))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canScrollRight)
                    .help(isID ? "Geser jam berikutnya" : "Scroll later hours")
                }
                .opacity(isHoveringHourlyChart || canScrollLeft || canScrollRight ? 1.0 : 0.65)
            }

            HorizontalWheelPassthroughView(
                canScrollHorizontally: maxScroll > 0.5,
                onHorizontalScroll: { delta in
                    hourlyScrollX = CGFloat(
                        HourlyCurveScrollMath.applyScrollDelta(
                            currentOffset: Double(hourlyScrollX),
                            horizontalDelta: Double(delta),
                            maxScroll: Double(maxScroll)
                        )
                    )
                }
            ) {
                hourlyStripCanvas(
                    hours: hours,
                    clampedNow: clampedNow,
                    boundaries: effectiveBoundaries,
                    timeZone: tz,
                    clampedX: clampedX,
                    maxScroll: maxScroll
                )
            }
            .frame(height: Self.stripHeight)
            .onHover { hovering in
                isHoveringHourlyChart = hovering
            }
        }
    }

    private func hourlyStripCanvas(
        hours: [HourlyWeatherPoint],
        clampedNow: Int,
        boundaries: [HourlyDayBoundary],
        timeZone: TimeZone,
        clampedX: CGFloat,
        maxScroll: CGFloat
    ) -> some View {
        let viewportW = max(1, hourlyViewportWidth)
        let visStart = max(0, Int(floor(clampedX / Self.slotWidth)) - 1)
        let visEnd = min(hours.count - 1, Int(ceil((clampedX + viewportW) / Self.slotWidth)) + 1)
        let boundaryByIndex = Dictionary(uniqueKeysWithValues: boundaries.map { ($0.startIndex, $0) })

        return VStack(alignment: .leading, spacing: 2) {
            Canvas { context, size in
                drawHourlySpline(
                    context: &context,
                    size: size,
                    hours: hours,
                    nowIndex: clampedNow,
                    boundaries: boundaries,
                    timeZone: timeZone,
                    scrollX: clampedX
                )
            }
            .frame(width: viewportW, height: Self.splineHeight)

            ZStack(alignment: .leading) {
                if visStart <= visEnd {
                    HStack(spacing: 0) {
                        ForEach(visStart...visEnd, id: \.self) { idx in
                            let pt = hours[idx]
                            let isNow = idx == clampedNow
                            let isPast = idx < clampedNow
                            let dayBoundary = idx > 0 ? boundaryByIndex[idx] : nil
                            let isDayStart = dayBoundary != nil
                            let timeText: String = {
                                if isNow { return isID ? "Kini" : "Now" }
                                if let dayBoundary {
                                    return dayBoundary.shortLabel(language: language, timeZone: timeZone)
                                }
                                return "\(pt.hourLabel):00"
                            }()

                            VStack(spacing: 3) {
                                Image(systemName: WeatherCodeDescriptor.symbolName(for: pt.weatherCode, isNight: pt.isNight))
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(pt.isRainy ? ThemePalette.info : (isNow ? palette.foreground : palette.text2))

                                Text(timeText)
                                    .font(.system(size: 9.5, weight: (isNow || isDayStart) ? .semibold : .regular, design: .monospaced))
                                    .foregroundStyle(
                                        isNow ? palette.legibleAccent : (pt.isRainy ? palette.infoColor : (isDayStart ? palette.foreground : palette.text3))
                                    )
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .frame(width: Self.slotWidth - 4, height: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isNow ? palette.raised : (pt.isRainy ? ThemePalette.info.opacity(0.08) : .clear))
                            )
                            .frame(width: Self.slotWidth)
                            .opacity(isPast ? 0.55 : 1.0)
                        }
                    }
                    .offset(x: CGFloat(visStart) * Self.slotWidth - clampedX)
                }
            }
            .frame(width: viewportW, height: 36, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: Self.stripHeight, maxHeight: Self.stripHeight, alignment: .topLeading)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        updateViewportWidth(geo.size.width, nowIndex: clampedNow, count: hours.count)
                    }
                    .onChange(of: geo.size.width) { _, newWidth in
                        updateViewportWidth(newWidth, nowIndex: clampedNow, count: hours.count)
                    }
            }
        )
        .clipped()
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    if dragStartScrollX == nil {
                        dragStartScrollX = hourlyScrollX
                    }
                    let origin = dragStartScrollX ?? hourlyScrollX
                    let target = origin - value.translation.width
                    hourlyScrollX = min(max(target, 0), maxScroll)
                }
                .onEnded { _ in
                    dragStartScrollX = nil
                }
        )
    }

    private func updateViewportWidth(_ width: CGFloat, nowIndex: Int, count: Int) {
        guard width > 10 else { return }
        let oldWidth = hourlyViewportWidth
        hourlyViewportWidth = width
        if !hasInitializedHourlyScroll || abs(oldWidth - width) > 20 {
            let maxScroll = CGFloat(
                HourlyCurveScrollMath.maxScrollOffset(
                    pointCount: count,
                    slotWidth: Double(Self.slotWidth),
                    viewportWidth: Double(width)
                )
            )
            if !hasInitializedHourlyScroll {
                hourlyScrollX = CGFloat(
                    HourlyCurveScrollMath.focusOffsetForNow(
                        nowIndex: nowIndex,
                        pointCount: count,
                        slotWidth: Double(Self.slotWidth),
                        viewportWidth: Double(width)
                    )
                )
                hasInitializedHourlyScroll = true
            } else {
                hourlyScrollX = min(hourlyScrollX, maxScroll)
            }
        }
    }

    private func centerHourlyOnNow(nowIndex: Int, count: Int, animated: Bool) {
        let target = CGFloat(
            HourlyCurveScrollMath.focusOffsetForNow(
                nowIndex: nowIndex,
                pointCount: count,
                slotWidth: Double(Self.slotWidth),
                viewportWidth: Double(hourlyViewportWidth)
            )
        )
        if animated {
            withAnimation(.easeOut(duration: 0.24)) {
                hourlyScrollX = target
            }
        } else {
            hourlyScrollX = target
        }
    }

    private func stepHourlyScroll(by delta: CGFloat, maxScroll: CGFloat) {
        let target = min(max(hourlyScrollX + delta, 0), maxScroll)
        withAnimation(.easeOut(duration: 0.22)) {
            hourlyScrollX = target
        }
    }

    // MARK: - 4. Weather Heads-Up from Lumi

    private func lumiHeadsUpCard(snapshot: WeatherSnapshot) -> some View {
        let headsUp = WeatherHeadsUpBuilder.build(snapshot: snapshot, language: language)
        let accentTint: Color = {
            switch headsUp.kind {
            case .rain: return ThemePalette.info
            case .storm: return ThemePalette.danger
            case .heat, .strongSun: return ThemePalette.warn
            case .wind: return palette.accent
            case .clear: return ThemePalette.charge
            }
        }()

        return HStack(alignment: .center, spacing: 10) {
            if lumiEnabled {
                LumiPixelMascotView(
                    look: lumiLook,
                    height: 36,
                    body: true,
                    centerBody: true,
                    mood: headsUp.mascotMood,
                    isCalm: lumiCalm
                )
                .frame(width: 44, height: 38)
            } else {
                Image(systemName: headsUp.symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accentTint)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(accentTint.opacity(0.16)))
            }

            VStack(alignment: .leading, spacing: 2.5) {
                Text(isID ? "Pemberitahuan cuaca dari Lumi" : "Weather heads-up from Lumi")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accentTint)

                Text(headsUp.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .fixedSize(horizontal: false, vertical: true)

                Text(headsUp.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.raised)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(accentTint.opacity(0.28), lineWidth: 0.75)
                )
        )
    }

    // MARK: - 5. Multi-Day Forecast

    private func multiDayForecastSection(days: [DailyWeatherDay], utcOffsetSeconds: Int) -> some View {
        let visibleDays = Array(days.prefix(7))
        let globalMin = visibleDays.map(\.tempMinC).min() ?? 20
        let globalMax = visibleDays.map(\.tempMaxC).max() ?? 34
        let tempSpan = max(1.0, globalMax - globalMin)
        let tz = TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .current

        return VStack(alignment: .leading, spacing: 6) {
            Text(isID ? "Prakiraan \(visibleDays.count) Hari" : "\(visibleDays.count)-Day Forecast")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.text2)

            VStack(spacing: 5) {
                ForEach(Array(visibleDays.enumerated()), id: \.element.id) { idx, day in
                    let isToday = idx == 0
                    let dayLabel: String = {
                        if isToday { return isID ? "Hari ini" : "Today" }
                        let fmt = DateFormatter()
                        fmt.locale = language.locale
                        fmt.timeZone = tz
                        fmt.dateFormat = "EEE"
                        return fmt.string(from: day.date)
                    }()
                    let isRainy = WeatherCodeDescriptor.isRainCode(day.weatherCode) || (day.precipitationProbabilityMax ?? 0) >= 50
                    let lowRatio = CGFloat((day.tempMinC - globalMin) / tempSpan)
                    let highRatio = CGFloat((day.tempMaxC - globalMin) / tempSpan)

                    HStack(spacing: 8) {
                        Text(dayLabel)
                            .font(.system(size: 11.5, weight: isToday ? .semibold : .medium))
                            .foregroundStyle(isToday ? palette.foreground : palette.text2)
                            .frame(width: 52, alignment: .leading)
                            .lineLimit(1)

                        Image(systemName: WeatherCodeDescriptor.symbolName(for: day.weatherCode, isNight: false))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(isRainy ? ThemePalette.info : palette.foreground)
                            .frame(width: 20)

                        if let pop = day.precipitationProbabilityMax, pop >= 20 {
                            Text("\(pop)%")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(ThemePalette.info)
                                .frame(width: 30, alignment: .trailing)
                        } else {
                            Spacer().frame(width: 30)
                        }

                        Text("\(displayTemp(day.tempMinC))°")
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.text3)
                            .frame(width: 28, alignment: .trailing)

                        GeometryReader { geo in
                            let w = max(1, geo.size.width)
                            let startX = lowRatio * w
                            let barW = max(8, (highRatio - lowRatio) * w)
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(palette.pressed)
                                    .frame(height: 4.5)
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [ThemePalette.info, ThemePalette.charge, ThemePalette.warn],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: min(w - startX, barW), height: 4.5)
                                    .offset(x: startX)
                            }
                            .frame(maxHeight: .infinity, alignment: .center)
                        }
                        .frame(height: 12)

                        Text("\(displayTemp(day.tempMaxC))°")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.foreground)
                            .frame(width: 28, alignment: .trailing)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isToday ? palette.pressed.opacity(0.65) : palette.raised)
                    )
                }
            }
        }
    }

    // MARK: - 6. Weather Details Grid

    private func weatherDetailsGrid(snapshot: WeatherSnapshot) -> some View {
        let current = snapshot.current
        let today = snapshot.daily.first
        let uvVal = current?.uvIndex ?? today?.uvIndexMax
        let cloudVal = current?.cloudCoverPercent
        let timeFmt = DateFormatter()
        timeFmt.locale = language.locale
        timeFmt.timeZone = TimeZone(secondsFromGMT: snapshot.utcOffsetSeconds) ?? .current
        timeFmt.dateFormat = "HH:mm"

        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
            if let uvVal {
                detailTile(
                    icon: "sun.max.fill",
                    tint: ThemePalette.warn,
                    label: isID ? "Indeks UV" : "UV Index",
                    value: "\(Int(uvVal.rounded())) · \(uvCategoryLabel(uvVal))"
                )
            }
            if let cloudVal {
                detailTile(
                    icon: "cloud.fill",
                    tint: palette.text2,
                    label: isID ? "Tutupan Awan" : "Cloud Cover",
                    value: "\(cloudVal)%"
                )
            }
            if let sunrise = today?.sunrise {
                detailTile(
                    icon: "sunrise.fill",
                    tint: ThemePalette.warn,
                    label: isID ? "Matahari Terbit" : "Sunrise",
                    value: timeFmt.string(from: sunrise)
                )
            }
            if let sunset = today?.sunset {
                detailTile(
                    icon: "sunset.fill",
                    tint: ThemePalette.info,
                    label: isID ? "Matahari Terbenam" : "Sunset",
                    value: timeFmt.string(from: sunset)
                )
            }
        }
    }

    private func detailTile(icon: String, tint: Color, label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(Circle().fill(tint.opacity(0.14)))

            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
                Text(value)
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.raised)
        )
    }

    private func uvCategoryLabel(_ uv: Double) -> String {
        if uv >= 8 { return isID ? "Sangat Tinggi" : "Very High" }
        if uv >= 6 { return isID ? "Tinggi" : "High" }
        if uv >= 3 { return isID ? "Sedang" : "Moderate" }
        return isID ? "Rendah" : "Low"
    }

    // MARK: - 7. Weather Alerts Toggle Row (.wx-notify)

    private func weatherAlertsRow(isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lumiEnabled
                     ? (isID ? "Pemberitahuan cuaca dari Lumi" : "Weather heads-ups from Lumi")
                     : (isID ? "Peringatan cuaca" : "Weather alerts"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.foreground)

                Text(isID
                     ? "Hujan yang akan datang dan kapan berhenti, badai, matahari terik, cuaca panas"
                     : "Rain on its way and when it stops, storms, strong sun, heat")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.raised)
        )
    }

    #if DEBUG
    private func proactiveAlertPreviewSection() -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(isID ? "Uji Alert Proaktif" : "Test Proactive Alerts")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.text3)

                Spacer(minLength: 4)

                Button("Preview Rainy") {
                    triggerAlertPreview(.rainyToday)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ThemePalette.info)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(ThemePalette.info.opacity(0.14)))

                Button("Preview Hot") {
                    triggerAlertPreview(.hotToday)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ThemePalette.warn)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(ThemePalette.warn.opacity(0.14)))

                Button("Preview High UV") {
                    triggerAlertPreview(.highUVToday)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ThemePalette.danger)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(ThemePalette.danger.opacity(0.14)))
            }

            if let preview = lastPreviewedAlert {
                let toneColor: Color = {
                    switch preview.accentTone {
                    case .info: return ThemePalette.info
                    case .warn: return ThemePalette.warn
                    case .danger: return ThemePalette.danger
                    }
                }()
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(preview.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                        Text(preview.subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button {
                        lastPreviewedAlert = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(palette.text3)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(toneColor.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(toneColor.opacity(0.28), lineWidth: 0.7)
                        )
                )
            }
        }
    }

    private func triggerAlertPreview(_ kind: ProactiveWeatherAlertKind) {
        if let onPreviewWeatherAlert {
            let sample = ProactiveWeatherAlert.previewSample(
                kind: kind,
                language: language,
                utcOffsetSeconds: monitor.snapshot?.utcOffsetSeconds ?? TimeZone.current.secondsFromGMT()
            )
            lastPreviewedAlert = sample
            onPreviewWeatherAlert(sample)
        } else {
            let sample = monitor.triggerPreviewAlert(kind, language: language)
            lastPreviewedAlert = sample
        }
    }
    #endif

    // MARK: - Spline Drawing

    private func drawHourlySpline(
        context: inout GraphicsContext,
        size: CGSize,
        hours: [HourlyWeatherPoint],
        nowIndex: Int,
        boundaries: [HourlyDayBoundary],
        timeZone: TimeZone,
        scrollX: CGFloat
    ) {
        guard hours.count >= 2 else { return }

        let temps = hours.map { Double(displayTemp($0.temperatureC)) }
        let minT = temps.min() ?? 0
        let maxT = temps.max() ?? (minT + 3)
        let span = max(3.0, maxT - minT)

        let visStart = max(0, Int(floor(scrollX / Self.slotWidth)) - 2)
        let visEnd = min(hours.count - 1, Int(ceil((scrollX + size.width) / Self.slotWidth)) + 2)
        guard visStart < visEnd else { return }

        func xPos(_ index: Int) -> CGFloat {
            (CGFloat(index) + 0.5) * Self.slotWidth - scrollX
        }

        func yPos(_ temp: Double) -> CGFloat {
            let norm = (temp - minT) / span
            return 58.0 - CGFloat(norm) * 24.0
        }

        for idx in visStart...visEnd where hours[idx].isRainy {
            let rect = CGRect(
                x: xPos(idx) - (Self.slotWidth / 2.0) + 3,
                y: 16,
                width: Self.slotWidth - 6,
                height: max(0, size.height - 16)
            )
            let path = Path(roundedRect: rect, cornerRadius: 9)
            context.fill(path, with: .color(ThemePalette.info.opacity(0.14)))
        }

        for boundary in boundaries {
            let bx = CGFloat(boundary.startIndex) * Self.slotWidth - scrollX
            guard bx >= -Self.slotWidth * 2 && bx <= size.width + Self.slotWidth else { continue }

            if boundary.startIndex > 0 {
                var dayLine = Path()
                dayLine.move(to: CGPoint(x: bx, y: 0))
                dayLine.addLine(to: CGPoint(x: bx, y: size.height))
                context.stroke(dayLine, with: .color(palette.rim.opacity(0.65)), lineWidth: 1)
            }

            let isTodayBoundary = boundary.dayOffsetFromToday == 0
            let dayLabel = Text(boundary.shortLabel(language: language, timeZone: timeZone))
                .font(.system(size: 9.5, weight: isTodayBoundary ? .semibold : .medium))
                .foregroundStyle(isTodayBoundary ? palette.accent : palette.text2)
            context.draw(dayLabel, at: CGPoint(x: bx + 5, y: 8), anchor: .leading)
        }

        let nowX = xPos(nowIndex)
        if nowX >= -Self.slotWidth && nowX <= size.width + Self.slotWidth {
            var nowLine = Path()
            nowLine.move(to: CGPoint(x: nowX, y: 16))
            nowLine.addLine(to: CGPoint(x: nowX, y: size.height))
            context.stroke(
                nowLine,
                with: .color(palette.foreground.opacity(0.55)),
                style: StrokeStyle(lineWidth: 1, dash: [2, 3])
            )
        }

        let visiblePoints: [(index: Int, point: CGPoint)] = (visStart...visEnd).map { idx in
            (idx, CGPoint(x: xPos(idx), y: yPos(temps[idx])))
        }

        var curve = Path()
        curve.move(to: visiblePoints[0].point)
        for i in 1..<visiblePoints.count {
            let prev = visiblePoints[i - 1].point
            let curr = visiblePoints[i].point
            let midX = (prev.x + curr.x) / 2.0
            curve.addCurve(
                to: curr,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: curr.y)
            )
        }

        var area = curve
        area.addLine(to: CGPoint(x: visiblePoints.last!.point.x, y: size.height))
        area.addLine(to: CGPoint(x: visiblePoints[0].point.x, y: size.height))
        area.closeSubpath()

        let greenGlow = Gradient(colors: [
            ThemePalette.charge.opacity(0.28),
            ThemePalette.charge.opacity(0.0)
        ])
        context.fill(
            area,
            with: .linearGradient(greenGlow, startPoint: CGPoint(x: 0, y: 18), endPoint: CGPoint(x: 0, y: size.height))
        )

        context.stroke(
            curve,
            with: .color(ThemePalette.charge),
            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        )

        for entry in visiblePoints {
            let idx = entry.index
            let point = entry.point
            let isNow = idx == nowIndex
            let isPast = idx < nowIndex
            let r: CGFloat = isNow ? 3.5 : 2.2
            let dotRect = CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)
            let dotColor = isNow ? palette.foreground : ThemePalette.charge
            context.fill(Path(ellipseIn: dotRect), with: .color(dotColor.opacity(isPast ? 0.55 : 1.0)))

            let labelText = Text("\(Int(temps[idx]))°")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.foreground.opacity(isPast ? 0.55 : 1.0))
            context.draw(labelText, at: CGPoint(x: point.x, y: max(22, point.y - 11)), anchor: .center)
        }
    }

    private func displayTemp(_ celsius: Double) -> Int {
        if fahrenheit {
            return Int(((celsius * 9.0 / 5.0) + 32.0).rounded())
        }
        return Int(celsius.rounded())
    }
}

// MARK: - AppKit Local Hover-Zone Horizontal Wheel Container

/// Hosts the hourly curve without an inner `NSScrollView`. When the pointer is over the curve,
/// both two-finger horizontal trackpad swipes (`scrollingDeltaX`) and standard vertical mouse
/// scroll wheels (`scrollingDeltaY`) pan the curve horizontally and are consumed locally so the
/// outer vertical `ScrollView` never scrolls simultaneously. When the pointer is outside the
/// curve bounds, AppKit routes scroll events directly to the outer vertical `ScrollView`.
private struct HorizontalWheelPassthroughView<Content: View>: NSViewRepresentable {
    let canScrollHorizontally: Bool
    let onHorizontalScroll: (CGFloat) -> Void
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> PassthroughContainerNSView<Content> {
        let view = PassthroughContainerNSView(rootView: content())
        view.canScrollHorizontally = canScrollHorizontally
        view.onHorizontalScroll = onHorizontalScroll
        return view
    }

    func updateNSView(_ nsView: PassthroughContainerNSView<Content>, context: Context) {
        nsView.canScrollHorizontally = canScrollHorizontally
        nsView.onHorizontalScroll = onHorizontalScroll
        nsView.update(rootView: content())
    }
}

private final class PassthroughContainerNSView<Content: View>: NSView {
    var canScrollHorizontally: Bool = true
    var onHorizontalScroll: ((CGFloat) -> Void)?
    private let hostingView: NSHostingView<Content>

    init(rootView: Content) {
        self.hostingView = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        hostingView.sizingOptions = []
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(rootView: Content) {
        hostingView.rootView = rootView
    }

    override func scrollWheel(with event: NSEvent) {
        guard canScrollHorizontally else {
            super.scrollWheel(with: event)
            return
        }

        let delta = HourlyCurveScrollMath.horizontalDelta(
            scrollingDeltaX: Double(event.scrollingDeltaX),
            scrollingDeltaY: Double(event.scrollingDeltaY),
            hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas,
            isShiftPressed: event.modifierFlags.contains(.shift)
        )

        if abs(delta) > HourlyCurveScrollMath.deadZone {
            onHorizontalScroll?(CGFloat(delta))
        }
    }
}
