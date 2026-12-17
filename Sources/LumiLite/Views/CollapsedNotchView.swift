import AppKit
import LumiLiteCore
import SwiftUI

public struct CollapsedNotchView: View {
    let viewModel: NotchViewModel
    let palette: ThemePalette
    let layout: NotchLayoutSpec

    public init(viewModel: NotchViewModel, palette: ThemePalette, layout: NotchLayoutSpec) {
        self.viewModel = viewModel
        self.palette = palette
        self.layout = layout
    }

    public var body: some View {
        let bodyW = max(1, layout.bodyWidth)
        let bodyH = max(1, layout.bodyHeight)
        let contentHeight = max(0, bodyH - layout.contentTop)

        VStack(spacing: 0) {
            Color.clear
                .frame(height: max(0, layout.contentTop))

            Group {
                if let alert = viewModel.activeAlert {
                    alertView(alert)
                        .transition(.opacity)
                } else if viewModel.isPeeking {
                    peekView
                        .transition(.opacity)
                } else if case .sideDocked = layout.dockMode {
                    sideDockedIdleView
                        .transition(.opacity)
                } else if layout.isPhysicalNotchIdle {
                    physicalNotchIdleView
                        .transition(.opacity)
                } else if layout.hasLiveStrip {
                    liveStripView
                        .transition(.opacity)
                } else {
                    standardIdleView
                        .transition(.opacity)
                }
            }
            .frame(width: bodyW, height: contentHeight, alignment: .center)
            .clipped()
        }
        .frame(width: bodyW, height: bodyH, alignment: .top)
        .contentShape(Rectangle())
        .contextMenu {
            Button(viewModel.settings.language == .id ? "Reset posisi ke Notch" : "Reset position to Notch") {
                viewModel.resetPositionToNotch()
            }
        }
        .onAppear {
            viewModel.syncIdleEyeMicroAnimator()
        }
        .onChange(of: layout.hasLiveStrip) { _, _ in
            viewModel.syncIdleEyeMicroAnimator()
        }
    }

    // MARK: - 1. Resting Pill on Physical Notch (notchWidth + 136 pt, notchHeight + 2 pt)

    private var physicalNotchIdleView: some View {
        let notchW = viewModel.hardwareMetrics.notchWidth / max(layout.scale, 0.8)
        let look = viewModel.settings.lumiLook
        return HStack(spacing: 0) {
            // Left wing (+68 pt): 1:1 pixel Lumi eyes if enabled
            HStack {
                if viewModel.settings.lumi {
                    LumiEyesView(
                        look: look,
                        height: 17,
                        mood: .idle,
                        cursorOffset: viewModel.lumiCursorOffset,
                        isCalm: viewModel.settings.lumiCalm,
                        enableIdleMicroAnimation: viewModel.shouldRunIdleMascotMicroAnimation,
                        isCursorHovering: viewModel.isHoveringNotch,
                        idleMicroAnimator: viewModel.idleEyeMicroAnimator,
                        isLightSurface: palette.isLight,
                        lightSurfaceInkHex: palette.mascotEyeInkHex
                    )
                    .offset(x: CGFloat(look.x * 0.25), y: CGFloat(look.y * 0.5))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

            // Hardware notch center spacer
            Color.clear
                .frame(width: notchW)

            // Right wing (+68 pt): Clock if !lumi || lumiClock
            HStack {
                if !viewModel.settings.lumi || viewModel.settings.lumiClock {
                    Text(viewModel.formattedClock(viewModel.currentMinuteDate))
                        .font(.system(size: min(CGFloat(viewModel.settings.clockSize) * 0.85, 14), weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - 1b. Side-Docked Vertical Tab (Left / Right Screen Wall)

    private var sideDockedIdleView: some View {
        let showEyes = viewModel.settings.lumi
        let showTimer = viewModel.isTimedSessionActive
        let showEq = !showTimer && viewModel.isMusicPlaying && viewModel.settings.idleBars
        let showClock = !showTimer && !showEq && (!viewModel.settings.lumi || viewModel.settings.lumiClock)
        let hasSecondary = showTimer || showEq || showClock

        return VStack(alignment: .center, spacing: 0) {
            Spacer(minLength: 0)

            if showEyes {
                LumiEyesView(
                    look: viewModel.settings.lumiLook,
                    height: 14,
                    mood: .idle,
                    cursorOffset: viewModel.lumiCursorOffset,
                    isCalm: viewModel.settings.lumiCalm,
                    enableIdleMicroAnimation: viewModel.shouldRunIdleMascotMicroAnimation,
                    isCursorHovering: viewModel.isHoveringNotch,
                    idleMicroAnimator: viewModel.idleEyeMicroAnimator,
                    showHalo: false,
                    isLightSurface: palette.isLight,
                    lightSurfaceInkHex: palette.mascotEyeInkHex
                )
                .frame(maxWidth: .infinity, alignment: .center)
            }

            if showEyes && hasSecondary {
                Spacer(minLength: showClock ? 16 : 22)
                    .frame(maxHeight: showClock ? 20 : 26)
            }

            if showTimer {
                MiniTimerRing(progress: 1 - viewModel.timedSessionFraction, accent: palette.legibleColor(palette.accent))
                    .frame(maxWidth: .infinity, alignment: .center)
            } else if showEq {
                EqualizerView(
                    style: viewModel.settings.eqStyle,
                    color: palette.legibleColor(viewModel.effectiveEqualizerColor),
                    isAnimating: viewModel.isMusicPlaying && !viewModel.isExpanded
                )
                .frame(maxWidth: .infinity, alignment: .center)
            } else if showClock {
                let comps = viewModel.formattedClock(viewModel.currentMinuteDate).split(separator: ":")
                if comps.count == 2 {
                    VStack(spacing: 1) {
                        Text(String(comps[0]))
                        Text(String(comps[1]))
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.foreground)
                    .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    Text(viewModel.formattedClock(viewModel.currentMinuteDate))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    // MARK: - 2. Standard Idle Pill (non-notch display or bottom)

    private var standardIdleView: some View {
        HStack(spacing: 8) {
            if viewModel.settings.lumi {
                LumiEyesView(
                    look: viewModel.settings.lumiLook,
                    height: 17,
                    mood: .idle,
                    cursorOffset: viewModel.lumiCursorOffset,
                    isCalm: viewModel.settings.lumiCalm,
                    enableIdleMicroAnimation: viewModel.shouldRunIdleMascotMicroAnimation,
                    isCursorHovering: viewModel.isHoveringNotch,
                    idleMicroAnimator: viewModel.idleEyeMicroAnimator,
                    isLightSurface: palette.isLight,
                    lightSurfaceInkHex: palette.mascotEyeInkHex
                )
            }

            if !viewModel.settings.lumi || viewModel.settings.lumiClock {
                Text(viewModel.formattedClock(viewModel.currentMinuteDate))
                    .font(.system(size: min(CGFloat(viewModel.settings.clockSize) * 0.88, 15), weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
    }

    // MARK: - 3. Compact 34 pt Live Lyrics / Active Music / Status Strip (below notch)

    private var liveStripView: some View {
        let content = viewModel.liveStripContent
        let fontSize = CGFloat(min(max(viewModel.settings.clockSize, 12), 18))
        let baseFont = Font.system(size: fontSize - 1, weight: .semibold)

        return HStack(spacing: 8) {
            // Leading zone: 22x22 album art or pixel Lumi / status icon
            liveLeadZone

            // Center zone: edge-faded smooth marquee (or clean truncation if disabled).
            // Identity = content.transitionKey (track + lyric line, or a static kind key), NOT the
            // text, so timer/clock digits tick in place and never replay the slide-up transition.
            MarqueeTextView(
                text: content.text,
                font: content.kind.isTickingNumeric ? baseFont.monospacedDigit() : baseFont,
                color: isUrgentDeadlineActive ? palette.dangerColor : palette.foreground,
                marqueeEnabled: viewModel.settings.lyricOverflowMarquee
            )
            .id(content.transitionKey)
            .transition(
                .asymmetric(
                    insertion: .offset(y: 8).combined(with: .opacity),
                    removal: .offset(y: -6).combined(with: .opacity)
                )
            )
            .frame(maxWidth: .infinity, alignment: .center)
            .clipped()
            .animation(viewModel.liveStripAnimation(for: content), value: content.transitionKey)

            // Trailing zone: mini timer ring and/or equalizer
            liveTrailZone
        }
        .padding(.horizontal, 12)
        .frame(height: NotchGeometryEngine.liveStripHeight)
    }

    @ViewBuilder
    private var liveLeadZone: some View {
        if viewModel.isMusicPlaying {
            if let img = viewModel.nowPlayingMonitor.artworkImage {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.raised)
                    Image(systemName: "music.note")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.legibleColor(palette.accent))
                }
                .frame(width: 22, height: 22)
            }
        } else if viewModel.isTimedSessionActive {
            Image(systemName: "timer")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.legibleColor(palette.accent))
        } else if isUrgentDeadlineActive {
            if viewModel.settings.lumi {
                LumiPixelMascotView(
                    look: viewModel.settings.lumiLook,
                    height: 16,
                    body: false,
                    mood: .due3h,
                    isCalm: viewModel.settings.lumiCalm,
                    isLightSurface: palette.isLight,
                    lightSurfaceInkHex: palette.mascotEyeInkHex
                )
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.dangerColor)
            }
        } else if viewModel.settings.idle == .weather {
            Image(systemName: "cloud.sun.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.infoColor)
        }
    }

    private var liveTrailZone: some View {
        HStack(spacing: 6) {
            if viewModel.isTimedSessionActive {
                MiniTimerRing(progress: 1 - viewModel.timedSessionFraction, accent: palette.legibleColor(palette.accent))
            }
            if viewModel.isMusicPlaying && viewModel.settings.idleBars {
                EqualizerView(
                    style: viewModel.settings.eqStyle,
                    color: palette.legibleColor(viewModel.effectiveEqualizerColor),
                    isAnimating: viewModel.isMusicPlaying && !viewModel.isExpanded
                )
            }
        }
    }

    private var isUrgentDeadlineActive: Bool {
        guard !viewModel.isTimedSessionActive, viewModel.settings.deadlineAlert else { return false }
        if viewModel.isLMSConnected,
           LMSDeadlineAlertEvaluator.urgentStripDeadline(from: viewModel.activeLMSDeadlines, now: viewModel.currentMinuteDate) != nil {
            return true
        }
        return viewModel.deadlineStore.urgentDeadline(now: viewModel.currentMinuteDate) != nil
    }

    // MARK: - 4. Peek Mode (Hover Preview, 40 pt, auto-closes after 700ms)

    private var peekView: some View {
        HStack(spacing: 10) {
            if viewModel.isMusicPlaying {
                liveLeadZone
                MarqueeTextView(
                    text: viewModel.currentLiveText,
                    font: .system(size: 13.5, weight: .semibold),
                    color: palette.foreground,
                    marqueeEnabled: viewModel.settings.lyricOverflowMarquee
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                if viewModel.settings.idleBars {
                    EqualizerView(
                        style: viewModel.settings.eqStyle,
                        color: palette.legibleColor(viewModel.effectiveEqualizerColor),
                        isAnimating: viewModel.isMusicPlaying
                    )
                }
            } else {
                if viewModel.settings.lumi {
                    LumiEyesView(
                        look: viewModel.settings.lumiLook,
                        height: 16,
                        mood: .idle,
                        cursorOffset: viewModel.lumiCursorOffset,
                        isCalm: viewModel.settings.lumiCalm,
                        enableIdleMicroAnimation: false,
                        isCursorHovering: viewModel.isHoveringNotch,
                        isLightSurface: palette.isLight,
                        lightSurfaceInkHex: palette.mascotEyeInkHex
                    )
                }

                HStack(spacing: 6) {
                    Text(viewModel.formattedClock(viewModel.currentMinuteDate))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.foreground)

                    Text("·").foregroundStyle(palette.text3)

                    Text(viewModel.formattedShortDate(viewModel.currentMinuteDate))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.text2)

                    if viewModel.batteryMonitor.state.hasBattery {
                        Text("·").foregroundStyle(palette.text3)
                        Text("\(viewModel.batteryMonitor.state.percentage)%")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(
                                viewModel.batteryMonitor.state.isCharging
                                    ? palette.chargeColor
                                    : (viewModel.batteryMonitor.state.percentage <= 20 ? palette.warnColor : palette.text2)
                            )
                    }

                    let lmsDueToday = viewModel.isLMSConnected
                        ? viewModel.activeLMSDeadlines.filter {
                            !$0.isSubmitted && Calendar.current.isDate($0.dueDate, inSameDayAs: viewModel.currentMinuteDate)
                        }.count
                        : 0
                    let dueCount = lmsDueToday + viewModel.deadlineStore.dueTodayCount(now: viewModel.currentMinuteDate)
                    if dueCount > 0 {
                        Text("·").foregroundStyle(palette.text3)
                        Text(viewModel.settings.language == .id ? "\(dueCount) tenggat" : "\(dueCount) due")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.warnColor)
                    }
                }
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: NotchGeometryEngine.peekStripHeight)
    }

    // MARK: - 5. System Pop-up HUDs & 1:1 Lumi Deadline Alert Cards

    @ViewBuilder
    private func alertView(_ alert: NotchAlertKind) -> some View {
        switch alert {
        case .volume(let level, let isMuted):
            segmentedHUD(
                icon: isMuted || level <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                iconColor: isMuted ? palette.dangerColor : palette.foreground,
                level: isMuted ? 0 : Double(level),
                label: isMuted ? "Muted" : "\(Int((level * 100).rounded()))%"
            )

        case .brightness(let level):
            segmentedHUD(
                icon: "sun.max.fill",
                iconColor: palette.warnColor,
                level: Double(level),
                label: "\(Int((level * 100).rounded()))%"
            )

        case .nowPlaying(let title, let artist):
            HStack(spacing: 10) {
                if let img = viewModel.nowPlayingMonitor.artworkImage {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(palette.raised)
                        Image(systemName: "music.note")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.legibleColor(palette.accent))
                    }
                    .frame(width: 36, height: 36)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    Text(artist.isEmpty ? "Now Playing" : artist)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                EqualizerView(
                    style: viewModel.settings.eqStyle,
                    color: palette.legibleColor(viewModel.effectiveEqualizerColor),
                    isAnimating: true
                )
            }
            .padding(.horizontal, 14)

        case .battery(let percentage, let isCharging, let isPluggedIn, let isLow):
            generalAlertRow(
                icon: isLow ? "battery.25" : (isCharging ? "bolt.fill" : (isPluggedIn ? "powerplug.fill" : "battery.75")),
                iconColor: isLow ? palette.dangerColor : (isCharging ? palette.chargeColor : palette.foreground),
                title: isLow ? "Low Battery" : (isCharging ? "Charging" : (isPluggedIn ? "Power Connected" : "On Battery")),
                trailing: "\(percentage)%"
            )

        case .lockKey(let name, let isOn):
            generalAlertRow(
                icon: isOn ? "capslock.fill" : "capslock",
                iconColor: isOn ? palette.legibleColor(palette.accent) : palette.text2,
                title: name,
                trailing: isOn ? "ON" : "OFF"
            )

        case .pomodoroDone(let phase):
            generalAlertRow(
                icon: "checkmark.circle.fill",
                iconColor: palette.chargeColor,
                title: "\(phase.rawValue) complete",
                trailing: "Done"
            )

        case .status(let title, let subtitle):
            generalAlertRow(
                icon: "sparkles",
                iconColor: palette.legibleColor(palette.accent),
                title: title,
                trailing: subtitle
            )

        case .lumiDeadline(let deadlineState):
            let dur: TimeInterval = deadlineState.tier.isCinematicCard(isCalm: viewModel.settings.lumiCalm) ? 6.5 : 5.2
            LumiDeadlineCardView(
                state: deadlineState,
                look: viewModel.settings.lumiLook,
                isCalm: viewModel.settings.lumiCalm,
                palette: palette,
                duration: dur
            )
            .id(deadlineState.id)

        case .weatherProactive(let weatherAlert):
            proactiveWeatherBanner(weatherAlert)
        }
    }

    private func proactiveWeatherBanner(_ alert: ProactiveWeatherAlert) -> some View {
        let isID = viewModel.settings.language == .id
        let toneColor: Color = {
            switch alert.accentTone {
            case .info: return palette.infoColor
            case .warn: return palette.warnColor
            case .danger: return palette.dangerColor
            }
        }()
        let symbolName: String = {
            switch alert.kind {
            case .rainyToday: return "cloud.rain.fill"
            case .hotToday: return "thermometer.sun.fill"
            case .highUVToday: return "sun.max.trianglebadge.exclamationmark.fill"
            }
        }()

        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(toneColor.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(toneColor.opacity(0.35), lineWidth: 0.75)
                    )
                Image(systemName: symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(toneColor)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(alert.title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)

                Text(alert.subtitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Button(isID ? "Cuaca" : "Weather") {
                    viewModel.openWeatherFromAlert()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.isLight ? .white : palette.onAccent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(toneColor))

                Button {
                    viewModel.dismissAlert()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(palette.text2)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(palette.raised))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func segmentedHUD(icon: String, iconColor: Color, level: Double, label: String) -> some View {
        let filledTicks = Int((min(max(level, 0), 1) * 16.0).rounded())
        return HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 18)

            HStack(spacing: 3) {
                ForEach(0..<16, id: \.self) { idx in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(idx < filledTicks ? palette.legibleColor(palette.accent) : palette.raised)
                        .frame(height: 8)
                }
            }
            .frame(maxWidth: .infinity)

            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(palette.text2)
                .frame(minWidth: 36, alignment: .trailing)
        }
        .padding(.horizontal, 14)
    }

    private func generalAlertRow(icon: String, iconColor: Color, title: String, trailing: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(iconColor)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.foreground)
                .lineLimit(1)
            Spacer()
            Text(trailing)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(iconColor)
        }
        .padding(.horizontal, 16)
    }
}

// MARK: - Smooth Edge-Fade Horizontal Marquee Text (Zero TimelineView / Zero repeatForever)

public struct MarqueeTextView: View {
    public let text: String
    public let font: Font
    public let color: Color
    public let marqueeEnabled: Bool

    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var offsetX: CGFloat = 0
    @State private var scrollWorkItems: [DispatchWorkItem] = []

    public init(text: String, font: Font, color: Color, marqueeEnabled: Bool = true) {
        self.text = text
        self.font = font
        self.color = color
        self.marqueeEnabled = marqueeEnabled
    }

    private var overflows: Bool {
        marqueeEnabled && textWidth > containerWidth + 4 && containerWidth > 20
    }

    public var body: some View {
        GeometryReader { geo in
            let availW = geo.size.width
            ZStack(alignment: overflows ? .leading : .center) {
                if overflows {
                    Text(text)
                        .font(font)
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .offset(x: offsetX)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: .black, location: 0.08),
                                    .init(color: .black, location: 0.92),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                } else {
                    Text(text)
                        .font(font)
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(width: availW, height: geo.size.height, alignment: overflows ? .leading : .center)
            .clipped()
            .background(
                Text(text)
                    .font(font)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .hidden()
                    .background(
                        GeometryReader { textGeo in
                            Color.clear
                                .onAppear {
                                    textWidth = textGeo.size.width
                                    containerWidth = availW
                                    restartScrollIfNeeded()
                                }
                                .onChange(of: textGeo.size.width) { _, newW in
                                    textWidth = newW
                                    restartScrollIfNeeded()
                                }
                        }
                    )
            )
            .onChange(of: availW) { _, newW in
                containerWidth = newW
                restartScrollIfNeeded()
            }
            .onChange(of: marqueeEnabled) { _, _ in
                restartScrollIfNeeded()
            }
            .onDisappear {
                cancelScroll()
            }
        }
        .frame(height: 20)
    }

    private func cancelScroll() {
        scrollWorkItems.forEach { $0.cancel() }
        scrollWorkItems.removeAll()
        offsetX = 0
    }

    private func restartScrollIfNeeded() {
        cancelScroll()
        guard overflows else { return }

        let travel = (textWidth - containerWidth) + 14
        let duration = max(1.6, min(9.0, Double(travel) / 36.0))

        func scheduleCycle(initialDelay: TimeInterval) {
            let startWork = DispatchWorkItem {
                withAnimation(.linear(duration: duration)) {
                    offsetX = -travel
                }
            }
            let resetWork = DispatchWorkItem {
                offsetX = 0
                scheduleCycle(initialDelay: 1.1)
            }
            scrollWorkItems.append(startWork)
            scrollWorkItems.append(resetWork)
            DispatchQueue.main.asyncAfter(deadline: .now() + initialDelay, execute: startWork)
            DispatchQueue.main.asyncAfter(deadline: .now() + initialDelay + duration + 0.9, execute: resetWork)
        }

        scheduleCycle(initialDelay: 0.9)
    }
}

public struct MiniTimerRing: View {
    public let progress: Double
    public let accent: Color

    public init(progress: Double, accent: Color) {
        self.progress = progress
        self.accent = accent
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(accent.opacity(0.22), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress, 0.02), 1)))
                .stroke(accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
    }
}
