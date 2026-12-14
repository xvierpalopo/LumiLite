import AppKit
import LumiLiteCore
import SwiftUI

public struct CollapsedNotchView: View {
    let viewModel: NotchViewModel
    let palette: ThemePalette
    let layout: NotchLayoutSpec

    @State private var isDragActive = false
    @State private var suppressNextTap = false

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
            if layout.contentTop > 0 {
                Color.clear
                    .frame(height: layout.contentTop)
            }

            Group {
                if let alert = viewModel.activeAlert {
                    alertView(alert)
                } else if viewModel.isPeeking {
                    peekView
                } else if layout.isPhysicalNotchIdle {
                    physicalNotchIdleView
                } else if layout.hasLiveStrip {
                    liveStripView
                } else {
                    standardIdleView
                }
            }
            .frame(width: bodyW, height: contentHeight, alignment: .center)
            .clipped()
        }
        .frame(width: bodyW, height: bodyH, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !suppressNextTap, !viewModel.isDraggingPanel else { return }
            handleTap()
        }
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { _ in
                    let screenPt = NSEvent.mouseLocation
                    if !isDragActive {
                        isDragActive = true
                        suppressNextTap = true
                        viewModel.beginPanelDrag(screenPoint: screenPt)
                    }
                    viewModel.updatePanelDrag(screenPoint: screenPt)
                }
                .onEnded { _ in
                    let screenPt = NSEvent.mouseLocation
                    if isDragActive {
                        isDragActive = false
                        viewModel.endPanelDrag(screenPoint: screenPt)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        suppressNextTap = false
                    }
                }
        )
        .contextMenu {
            Button(viewModel.settings.language == .id ? "Reset posisi ke Notch" : "Reset position to Notch") {
                viewModel.resetPositionToNotch()
            }
        }
    }

    private func handleTap() {
        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
        if case .nowPlaying = viewModel.activeAlert {
            viewModel.onRequestExpand?(.media)
        } else if case .pomodoroDone = viewModel.activeAlert {
            viewModel.onRequestExpand?(.timer)
        } else if case .lumiDeadline = viewModel.activeAlert {
            viewModel.onRequestExpand?(.deadlines)
        } else {
            viewModel.onRequestExpand?(nil)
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
                        height: 22,
                        mood: .idle,
                        cursorOffset: viewModel.lumiCursorOffset,
                        isCalm: viewModel.settings.lumiCalm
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
        .padding(.horizontal, 8)
    }

    // MARK: - 2. Standard Idle Pill (non-notch display or floating)

    private var standardIdleView: some View {
        HStack(spacing: 8) {
            if viewModel.settings.lumi {
                LumiEyesView(
                    look: viewModel.settings.lumiLook,
                    height: 22,
                    mood: .idle,
                    cursorOffset: viewModel.lumiCursorOffset,
                    isCalm: viewModel.settings.lumiCalm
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
        .padding(.horizontal, 12)
    }

    // MARK: - 3. Compact 34 pt Live Lyrics / Active Music / Status Strip (below notch)

    private var liveStripView: some View {
        let lyricText = viewModel.currentLiveText
        let fontSize = CGFloat(min(max(viewModel.settings.clockSize, 12), 18))

        return HStack(spacing: 8) {
            // Leading zone: 22x22 album art or pixel Lumi / status icon
            liveLeadZone

            // Center zone: edge-faded smooth marquee (or clean truncation if disabled)
            MarqueeTextView(
                text: lyricText,
                font: .system(size: fontSize - 1, weight: .semibold),
                color: isUrgentDeadlineActive ? ThemePalette.danger : palette.foreground,
                marqueeEnabled: viewModel.settings.lyricOverflowMarquee
            )
            .id(lyricText)
            .transition(
                .asymmetric(
                    insertion: .offset(y: 8).combined(with: .opacity),
                    removal: .offset(y: -8).combined(with: .opacity)
                )
            )
            .frame(maxWidth: .infinity, alignment: .center)
            .clipped()
            .animation(.easeOut(duration: 0.28), value: lyricText)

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
                        .foregroundStyle(palette.accent)
                }
                .frame(width: 22, height: 22)
            }
        } else if viewModel.pomodoroTimer.isRunning {
            Image(systemName: "timer")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.accent)
        } else if isUrgentDeadlineActive {
            if viewModel.settings.lumi {
                LumiPixelMascotView(
                    look: viewModel.settings.lumiLook,
                    height: 20,
                    body: false,
                    mood: .due3h,
                    isCalm: viewModel.settings.lumiCalm
                )
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ThemePalette.danger)
            }
        } else if viewModel.settings.idle == .weather {
            Image(systemName: "cloud.sun.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ThemePalette.info)
        }
    }

    private var liveTrailZone: some View {
        HStack(spacing: 6) {
            if viewModel.pomodoroTimer.isRunning {
                MiniTimerRing(progress: viewModel.pomodoroTimer.progress, accent: palette.accent)
            }
            if viewModel.isMusicPlaying && viewModel.settings.idleBars {
                EqualizerView(
                    style: viewModel.settings.eqStyle,
                    color: viewModel.effectiveEqualizerColor,
                    isAnimating: viewModel.isMusicPlaying && !viewModel.isExpanded
                )
            }
        }
    }

    private var isUrgentDeadlineActive: Bool {
        !viewModel.pomodoroTimer.isRunning
            && viewModel.settings.deadlineAlert
            && viewModel.deadlineStore.urgentDeadline(now: viewModel.currentMinuteDate) != nil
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
                        color: viewModel.effectiveEqualizerColor,
                        isAnimating: viewModel.isMusicPlaying
                    )
                }
            } else {
                if viewModel.settings.lumi {
                    LumiEyesView(
                        look: viewModel.settings.lumiLook,
                        height: 22,
                        mood: .idle,
                        cursorOffset: viewModel.lumiCursorOffset,
                        isCalm: viewModel.settings.lumiCalm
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
                                    ? ThemePalette.charge
                                    : (viewModel.batteryMonitor.state.percentage <= 20 ? ThemePalette.warn : palette.text2)
                            )
                    }

                    let dueCount = viewModel.deadlineStore.dueTodayCount(now: viewModel.currentMinuteDate)
                    if dueCount > 0 {
                        Text("·").foregroundStyle(palette.text3)
                        Text("\(dueCount) due")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(ThemePalette.warn)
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
                iconColor: isMuted ? ThemePalette.danger : palette.foreground,
                level: isMuted ? 0 : Double(level),
                label: isMuted ? "Muted" : "\(Int((level * 100).rounded()))%"
            )

        case .brightness(let level):
            segmentedHUD(
                icon: "sun.max.fill",
                iconColor: ThemePalette.warn,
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
                            .foregroundStyle(palette.accent)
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
                    color: viewModel.effectiveEqualizerColor,
                    isAnimating: true
                )
            }
            .padding(.horizontal, 14)

        case .battery(let percentage, let isCharging, let isPluggedIn, let isLow):
            generalAlertRow(
                icon: isLow ? "battery.25" : (isCharging ? "bolt.fill" : (isPluggedIn ? "powerplug.fill" : "battery.75")),
                iconColor: isLow ? ThemePalette.danger : (isCharging ? ThemePalette.charge : palette.foreground),
                title: isLow ? "Low Battery" : (isCharging ? "Charging" : (isPluggedIn ? "Power Connected" : "On Battery")),
                trailing: "\(percentage)%"
            )

        case .lockKey(let name, let isOn):
            generalAlertRow(
                icon: isOn ? "capslock.fill" : "capslock",
                iconColor: isOn ? palette.accent : palette.text2,
                title: name,
                trailing: isOn ? "ON" : "OFF"
            )

        case .pomodoroDone(let phase):
            generalAlertRow(
                icon: "checkmark.circle.fill",
                iconColor: ThemePalette.charge,
                title: "\(phase.rawValue) complete",
                trailing: "Done"
            )

        case .status(let title, let subtitle):
            generalAlertRow(
                icon: "sparkles",
                iconColor: palette.accent,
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
        }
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
                        .fill(idx < filledTicks ? palette.accent : palette.raised)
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
