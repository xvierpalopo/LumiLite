import AppKit
import CoreGraphics
import Foundation

// MARK: - Hardware Notch Metrics

public struct NotchHardwareMetrics: Equatable, Sendable {
    public let hasHardwareNotch: Bool
    public let notchWidth: CGFloat
    public let notchHeight: CGFloat

    public init(
        hasHardwareNotch: Bool = false,
        notchWidth: CGFloat = 192,
        notchHeight: CGFloat = 32
    ) {
        self.hasHardwareNotch = hasHardwareNotch
        self.notchWidth = notchWidth
        self.notchHeight = notchHeight
    }

    public static func preferredScreen(monitorIndex: Int = 0) -> NSScreen? {
        let screens = NSScreen.screens
        if monitorIndex > 0, monitorIndex <= screens.count {
            return screens[monitorIndex - 1]
        }
        if let notched = screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return NSScreen.main ?? screens.first
    }

    public static func from(screen: NSScreen?) -> NotchHardwareMetrics {
        guard let screen else { return NotchHardwareMetrics() }
        let topInset = screen.safeAreaInsets.top
        let hasNotch = topInset > 0

        let computedWidth: CGFloat
        if hasNotch,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let gap = screen.frame.width - left.width - right.width
            computedWidth = gap > 80 ? gap : 196
        } else {
            computedWidth = 192
        }

        let computedHeight = hasNotch ? topInset : 32
        return NotchHardwareMetrics(
            hasHardwareNotch: hasNotch,
            notchWidth: computedWidth,
            notchHeight: computedHeight
        )
    }
}

// MARK: - Alerts & Presentation State

public enum NotchAlertKind: Equatable, Sendable {
    case volume(level: Float, isMuted: Bool)
    case brightness(level: Float)
    case lockKey(name: String, isOn: Bool)
    case nowPlaying(title: String, artist: String)
    case battery(percentage: Int, isCharging: Bool, isPluggedIn: Bool, isLow: Bool)
    case pomodoroDone(phase: PomodoroPhase)
    case status(title: String, subtitle: String)
    case lumiDeadline(DeadlineAlertState)
    case weatherProactive(ProactiveWeatherAlert)
}

public enum NotchCanvasVerticalAnchor: Equatable, Sendable {
    case top
    case bottom
    case center
}

public struct NotchPositionResult: Equatable, Sendable {
    public let posX: Double
    public let posY: Double
    public let snappedToNotch: Bool

    public init(posX: Double, posY: Double, snappedToNotch: Bool) {
        self.posX = posX
        self.posY = posY
        self.snappedToNotch = snappedToNotch
    }
}

public enum NotchPresentationMode: Equatable, Sendable {
    case idle
    case peek
    case alert(NotchAlertKind)
    case briefing(BriefingCardState)
    case expanded
}

public enum NotchDockMode: Equatable, Sendable {
    case topDocked
    case floating
    case bottomDocked
    case sideDocked(Int) // -1 left, +1 right

    public var dockEdge: NotchDockEdge? {
        switch self {
        case .topDocked: return .top
        case .bottomDocked: return .bottom
        case .sideDocked(let side): return side < 0 ? .left : .right
        case .floating: return nil
        }
    }
}

// MARK: - Computed Layout Spec

public struct NotchLayoutSpec: Equatable, Sendable {
    public let bodyWidth: CGFloat
    public let bodyHeight: CGFloat
    public let cornerRadius: CGFloat
    public let concaveRadius: CGFloat
    public let contentTop: CGFloat
    public let dockMode: NotchDockMode
    public let isPhysicalNotchIdle: Bool
    public let hasLiveStrip: Bool
    public let scale: CGFloat
    public let shadowMargin: CGFloat

    public init(
        bodyWidth: CGFloat,
        bodyHeight: CGFloat,
        cornerRadius: CGFloat,
        concaveRadius: CGFloat = 14,
        contentTop: CGFloat = 0,
        dockMode: NotchDockMode = .topDocked,
        isPhysicalNotchIdle: Bool = false,
        hasLiveStrip: Bool = false,
        scale: CGFloat = 1.0,
        shadowMargin: CGFloat = 0
    ) {
        self.bodyWidth = bodyWidth
        self.bodyHeight = bodyHeight
        self.cornerRadius = cornerRadius
        self.concaveRadius = concaveRadius
        self.contentTop = contentTop
        self.dockMode = dockMode
        self.isPhysicalNotchIdle = isPhysicalNotchIdle
        self.hasLiveStrip = hasLiveStrip
        self.scale = scale
        self.shadowMargin = shadowMargin
    }

    public var earHorizontalOverhang: CGFloat {
        switch dockMode {
        case .topDocked, .bottomDocked:
            return concaveRadius
        case .floating, .sideDocked:
            return 0
        }
    }

    /// Total capsule shape width including both concave ear fillets.
    public var capsuleWidth: CGFloat {
        bodyWidth + (earHorizontalOverhang * 2)
    }

    /// Window frame size in screen points (scaled + shadow breathing room when expanded).
    public var totalWindowSize: CGSize {
        let w = (capsuleWidth * scale) + (shadowMargin * 2)
        let h = (bodyHeight * scale) + shadowMargin
        return CGSize(width: ceil(w), height: ceil(h))
    }
}

// MARK: - Geometry Engine (Exact 1:1 Formulas from lumi-ui-spec.md §1.2 & §1.3)

public enum NotchGeometryEngine {
    public static let concaveEarRadius: CGFloat = 14
    public static let liveStripHeight: CGFloat = 34
    public static let peekStripHeight: CGFloat = 40
    public static let minLiveStripBodyWidth: CGFloat = 236
    public static let maxLiveStripBodyWidth: CGFloat = 420
    public static let notchSnapThreshold: CGFloat = 24
    public static let cinematicDeadlineCardSize = CGSize(width: 420, height: 176)
    public static let standardDeadlineCardSize = CGSize(width: 392, height: 96)
    public static let briefingCardWidth: CGFloat = BriefingCardVerticalLayout.cardWidth

    public static func briefingVerticalLayout(
        itemCount: Int,
        hasContentTop: Bool = false,
        headerHeight: CGFloat = BriefingCardVerticalLayout.defaultHeaderHeight,
        footerHeight: CGFloat = BriefingCardVerticalLayout.defaultFooterHeight,
        estimatedRowHeight: CGFloat = BriefingCardVerticalLayout.defaultRowHeight
    ) -> BriefingCardVerticalLayout {
        let count = max(0, itemCount)
        let topPad = hasContentTop
            ? BriefingCardVerticalLayout.topPaddingWithNotch
            : BriefingCardVerticalLayout.topPaddingWithoutNotch
        let bottomPad = BriefingCardVerticalLayout.bottomSafePadding
        let spacing = BriefingCardVerticalLayout.sectionSpacing
        let safeHeader = max(0, headerHeight)
        let safeFooter = max(0, footerHeight)
        let safeRow = max(1, estimatedRowHeight)

        if count == 0 {
            let emptyHeight = topPad + safeHeader + spacing + safeFooter + bottomPad
            let totalHeight = min(
                BriefingCardVerticalLayout.maxCardHeight,
                max(BriefingCardVerticalLayout.minCardHeight, emptyHeight)
            )
            return BriefingCardVerticalLayout(
                totalCardHeight: totalHeight,
                topPadding: topPad,
                headerHeight: safeHeader,
                listViewportHeight: 0,
                footerHeight: safeFooter,
                bottomPadding: bottomPad,
                isListScrollable: false
            )
        }

        let chromeHeight = topPad + safeHeader + (spacing * 2) + safeFooter + bottomPad
        let naturalListHeight = CGFloat(count) * safeRow
            + CGFloat(max(0, count - 1)) * BriefingCardVerticalLayout.rowSpacing
        let totalHeight = min(
            BriefingCardVerticalLayout.maxCardHeight,
            max(BriefingCardVerticalLayout.minCardHeight, chromeHeight + naturalListHeight)
        )
        let maxListBudget = max(0, totalHeight - chromeHeight)
        let clampedListHeight = min(naturalListHeight, maxListBudget)
        let isScrollable = naturalListHeight > maxListBudget + 0.5

        return BriefingCardVerticalLayout(
            totalCardHeight: totalHeight,
            topPadding: topPad,
            headerHeight: safeHeader,
            listViewportHeight: clampedListHeight,
            footerHeight: safeFooter,
            bottomPadding: bottomPad,
            isListScrollable: isScrollable
        )
    }

    public static func briefingCardSize(itemCount: Int) -> CGSize {
        let layout = briefingVerticalLayout(itemCount: itemCount, hasContentTop: false)
        return CGSize(width: BriefingCardVerticalLayout.cardWidth, height: layout.totalCardHeight)
    }

    public static func deadlineCardSize(for tier: DeadlineUrgencyTier, isCalm: Bool) -> CGSize {
        tier.isCinematicCard(isCalm: isCalm) ? cinematicDeadlineCardSize : standardDeadlineCardSize
    }

    public static func liveTextWidth(_ text: String) -> CGFloat {
        min(maxLiveStripBodyWidth, max(minLiveStripBodyWidth, CGFloat(text.count) * 7.2 + 104))
    }

    /// Safe maximum unscaled body width for the active lyric strip so it never collides
    /// with left/right macOS menu bar icons or stretches unboundedly.
    public static func safeMaxLiveStripWidth(
        screenWidth: CGFloat?,
        notchWidth: CGFloat,
        scale: CGFloat
    ) -> CGFloat {
        let effectiveScale = min(max(scale, 0.8), 1.4)
        let minRequired = max(minLiveStripBodyWidth, (notchWidth + 32) / effectiveScale)
        guard let screenWidth, screenWidth > 0 else {
            return max(minRequired, maxLiveStripBodyWidth)
        }
        let marginBound = (screenWidth - 520) / effectiveScale
        let ratioBound = (screenWidth * 0.44) / effectiveScale
        return max(minRequired, min(maxLiveStripBodyWidth, marginBound, ratioBound))
    }

    public static func dockMode(for settings: LumiSettings) -> NotchDockMode {
        if settings.posSide != 0 {
            return .sideDocked(settings.posSide < 0 ? -1 : 1)
        }
        if settings.posBottom {
            return .bottomDocked
        }
        switch settings.dockEdge {
        case .left:
            return .sideDocked(-1)
        case .right:
            return .sideDocked(1)
        case .bottom:
            return .bottomDocked
        case .top:
            if settings.posY > 2 {
                return .floating
            }
            return .topDocked
        }
    }

    public static func overlapsPhysicalNotch(
        metrics: NotchHardwareMetrics,
        settings: LumiSettings,
        bodyWidth: CGFloat
    ) -> Bool {
        guard metrics.hasHardwareNotch && metrics.notchHeight > 0 else { return false }
        let scale = CGFloat(min(max(settings.scale, 0.8), 1.4))
        return settings.resolvedDockEdge == .top
            && !settings.posBottom
            && settings.posSide == 0
            && CGFloat(settings.posY) < metrics.notchHeight
            && abs(CGFloat(settings.resolvedDockOffset)) < (metrics.notchWidth + bodyWidth * scale) / 2.0
    }

    public static func computeLayout(
        metrics: NotchHardwareMetrics,
        settings: LumiSettings,
        mode: NotchPresentationMode,
        hasActiveLiveStrip: Bool,
        liveText: String = "",
        isTimerRunning: Bool = false,
        hasLumi: Bool = true,
        fittedContentHeight: CGFloat? = nil,
        screenWidth: CGFloat? = nil
    ) -> NotchLayoutSpec {
        let scale = CGFloat(min(max(settings.scale, 0.8), 1.4))
        let dock = dockMode(for: settings)
        let timerPad: CGFloat = isTimerRunning ? 64 : 0
        let lumiPad: CGFloat = (hasLumi && settings.lumi) ? 30 : 0
        let notchH = metrics.notchHeight / scale
        let notchW = metrics.notchWidth / scale
        let maxStripW = safeMaxLiveStripWidth(screenWidth: screenWidth, notchWidth: metrics.notchWidth, scale: scale)

        switch mode {
        case .idle:
            if case .sideDocked = dock {
                let hasCompactStatus = (hasLumi && settings.lumi && settings.lumiClock) || hasActiveLiveStrip || isTimerRunning
                let h: CGFloat = hasCompactStatus ? 108 : 80
                return NotchLayoutSpec(
                    bodyWidth: 50,
                    bodyHeight: h,
                    cornerRadius: 16,
                    concaveRadius: concaveEarRadius,
                    contentTop: 0,
                    dockMode: dock,
                    isPhysicalNotchIdle: false,
                    hasLiveStrip: false,
                    scale: scale
                )
            }

            let canUsePhysicalNotchIdle = metrics.hasHardwareNotch
                && !hasActiveLiveStrip
                && settings.resolvedDockEdge == .top
                && abs(settings.resolvedDockOffset) < 1
                && settings.posY < 1
                && !settings.posBottom
                && settings.posSide == 0
                && (notchW + 136) <= 500
                && notchH <= 50

            if canUsePhysicalNotchIdle {
                return NotchLayoutSpec(
                    bodyWidth: notchW + 136,
                    bodyHeight: max(34, notchH + 2),
                    cornerRadius: 13,
                    concaveRadius: concaveEarRadius,
                    contentTop: 0,
                    dockMode: .topDocked,
                    isPhysicalNotchIdle: true,
                    hasLiveStrip: false,
                    scale: scale
                )
            }

            if hasActiveLiveStrip {
                let stripW = min(maxStripW, liveTextWidth(liveText) + lumiPad + timerPad)
                let overlaps = overlapsPhysicalNotch(metrics: metrics, settings: settings, bodyWidth: stripW)
                let contentTop = overlaps ? max(0, (metrics.notchHeight - CGFloat(settings.posY)) / scale) : 0
                let finalW = overlaps ? max(stripW, (metrics.notchWidth + 32) / scale) : stripW
                return NotchLayoutSpec(
                    bodyWidth: finalW,
                    bodyHeight: liveStripHeight + contentTop,
                    cornerRadius: 13,
                    concaveRadius: concaveEarRadius,
                    contentTop: contentTop,
                    dockMode: dock,
                    isPhysicalNotchIdle: false,
                    hasLiveStrip: true,
                    scale: scale
                )
            }

            // Standard idle pill (non-notch display or moved off notch)
            let baseW: CGFloat = 140
            let w = min(504, baseW + ((hasLumi && settings.lumi && settings.lumiClock) ? 30 : 0) + timerPad)
            let overlaps = overlapsPhysicalNotch(metrics: metrics, settings: settings, bodyWidth: w)
            let contentTop = overlaps ? max(0, (metrics.notchHeight - CGFloat(settings.posY)) / scale) : 0
            let finalW = overlaps ? max(w, (metrics.notchWidth + 32) / scale) : w
            return NotchLayoutSpec(
                bodyWidth: finalW,
                bodyHeight: 34 + contentTop,
                cornerRadius: 13,
                concaveRadius: concaveEarRadius,
                contentTop: contentTop,
                dockMode: dock,
                isPhysicalNotchIdle: false,
                hasLiveStrip: false,
                scale: scale
            )

        case .peek:
            let baseW: CGFloat = hasActiveLiveStrip
                ? min(maxStripW, max(340, liveTextWidth(liveText)) + timerPad)
                : (300 + timerPad)
            let overlaps = overlapsPhysicalNotch(metrics: metrics, settings: settings, bodyWidth: baseW)
            let contentTop = overlaps ? max(0, (metrics.notchHeight - CGFloat(settings.posY)) / scale) : 0
            let finalW = overlaps ? max(baseW, (metrics.notchWidth + 32) / scale) : baseW
            return NotchLayoutSpec(
                bodyWidth: finalW,
                bodyHeight: peekStripHeight + contentTop,
                cornerRadius: 16,
                concaveRadius: concaveEarRadius,
                contentTop: contentTop,
                dockMode: dock,
                isPhysicalNotchIdle: false,
                hasLiveStrip: hasActiveLiveStrip,
                scale: scale
            )

        case .alert(let kind):
            let baseSize: CGSize
            let r: CGFloat
            switch kind {
            case .volume, .brightness:
                baseSize = CGSize(width: 290, height: 40)
                r = 16
            case .nowPlaying:
                baseSize = CGSize(width: 360, height: 56)
                r = 24
            case .battery, .lockKey, .pomodoroDone, .status:
                baseSize = CGSize(width: 340, height: 48)
                r = 22
            case .lumiDeadline(let deadlineState):
                let isCinematic = deadlineState.tier.isCinematicCard(isCalm: settings.lumiCalm)
                baseSize = deadlineCardSize(for: deadlineState.tier, isCalm: settings.lumiCalm)
                r = isCinematic ? 30 : 28
            case .weatherProactive:
                baseSize = CGSize(width: 392, height: 84)
                r = 26
            }
            let overlaps = overlapsPhysicalNotch(metrics: metrics, settings: settings, bodyWidth: baseSize.width)
            let contentTop = overlaps ? max(0, (metrics.notchHeight - CGFloat(settings.posY)) / scale) : 0
            let finalW = overlaps ? max(baseSize.width, (metrics.notchWidth + 32) / scale) : baseSize.width
            return NotchLayoutSpec(
                bodyWidth: finalW,
                bodyHeight: baseSize.height + contentTop,
                cornerRadius: r,
                concaveRadius: concaveEarRadius,
                contentTop: contentTop,
                dockMode: dock,
                isPhysicalNotchIdle: false,
                hasLiveStrip: false,
                scale: scale
            )

        case .briefing(let briefingState):
            let baseSize = briefingCardSize(itemCount: briefingState.items.count)
            let overlaps = overlapsPhysicalNotch(metrics: metrics, settings: settings, bodyWidth: baseSize.width)
            let contentTop = overlaps ? max(0, (metrics.notchHeight - CGFloat(settings.posY)) / scale) : 0
            let finalW = overlaps ? max(baseSize.width, (metrics.notchWidth + 32) / scale) : baseSize.width
            return NotchLayoutSpec(
                bodyWidth: finalW,
                bodyHeight: baseSize.height + contentTop,
                cornerRadius: 30,
                concaveRadius: concaveEarRadius,
                contentTop: contentTop,
                dockMode: dock,
                isPhysicalNotchIdle: false,
                hasLiveStrip: false,
                scale: scale,
                shadowMargin: 16
            )

        case .expanded:
            let cardW = CGFloat(min(max(settings.cardW, 400), 490))
            let cardH: CGFloat
            if settings.cardFit {
                cardH = min(max(fittedContentHeight ?? CGFloat(settings.cardH), 200), 430)
            } else {
                cardH = CGFloat(min(max(settings.cardH, 220), 430))
            }
            let overlaps = overlapsPhysicalNotch(metrics: metrics, settings: settings, bodyWidth: cardW)
            let contentTop = overlaps ? max(0, (metrics.notchHeight - CGFloat(settings.posY)) / scale) : 0
            return NotchLayoutSpec(
                bodyWidth: cardW,
                bodyHeight: cardH + contentTop,
                cornerRadius: 32,
                concaveRadius: concaveEarRadius,
                contentTop: contentTop,
                dockMode: dock,
                isPhysicalNotchIdle: false,
                hasLiveStrip: false,
                scale: scale,
                shadowMargin: 18
            )
        }
    }

    public static func panelFrame(
        for layout: NotchLayoutSpec,
        on screen: NSScreen,
        settings: LumiSettings
    ) -> NSRect {
        let size = layout.totalWindowSize
        let screenFrame = screen.frame

        let originX: CGFloat
        let originY: CGFloat

        switch layout.dockMode {
        case .sideDocked(let side):
            originX = side < 0 ? screenFrame.minX : (screenFrame.maxX - size.width)
            originY = (screenFrame.midY - size.height / 2.0 + CGFloat(settings.resolvedDockOffset)).rounded()
        case .bottomDocked:
            originX = (screenFrame.midX - size.width / 2.0 + CGFloat(settings.resolvedDockOffset)).rounded()
            originY = screenFrame.minY
        case .topDocked, .floating:
            originX = (screenFrame.midX - size.width / 2.0 + CGFloat(settings.resolvedDockOffset)).rounded()
            let topOffset = max(0, CGFloat(settings.posY))
            originY = (screenFrame.maxY - size.height - topOffset).rounded()
        }

        return NSRect(x: originX, y: originY, width: size.width, height: size.height)
    }

    // MARK: - Fixed-Canvas Centering, Hit-Test Rect & Free Drag Clamping

    /// Fixed transparent NSPanel canvas size large enough to accommodate max expanded card,
    /// cinematic deadline alerts, and active lyric strip without ever calling `setFrame` on lyric updates.
    public static func fixedCanvasSize(
        metrics: NotchHardwareMetrics,
        settings: LumiSettings,
        screenWidth: CGFloat? = nil
    ) -> CGSize {
        let scale = CGFloat(min(max(settings.scale, 0.8), 1.4))
        let maxStripW = safeMaxLiveStripWidth(screenWidth: screenWidth, notchWidth: metrics.notchWidth, scale: scale)
        let maxBodyW = max(490, maxStripW, 420)
        let maxCapsuleW = maxBodyW + (concaveEarRadius * 2)
        let notchH = metrics.hasHardwareNotch ? (metrics.notchHeight / scale) : 0
        let maxBodyH = 430 + notchH
        let shadowPad: CGFloat = 20
        return CGSize(
            width: ceil(maxCapsuleW * scale + shadowPad * 2),
            height: ceil(maxBodyH * scale + shadowPad)
        )
    }

    public static func canvasVerticalAnchor(
        for settings: LumiSettings,
        screenHeight: CGFloat
    ) -> NotchCanvasVerticalAnchor {
        switch dockMode(for: settings) {
        case .sideDocked:
            return .center
        case .bottomDocked:
            return .bottom
        case .floating:
            return CGFloat(settings.posY) > screenHeight * 0.55 ? .bottom : .top
        case .topDocked:
            return .top
        }
    }

    public static func panelCollectionBehavior(hideInFullscreen: Bool) -> NSWindow.CollectionBehavior {
        if hideInFullscreen {
            return [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
        return [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    public static func fixedCanvasFrame(
        metrics: NotchHardwareMetrics,
        settings: LumiSettings,
        screenFrame: CGRect,
        visibleFrame: CGRect
    ) -> NSRect {
        let canvasSize = fixedCanvasSize(metrics: metrics, settings: settings, screenWidth: screenFrame.width)
        let anchor = canvasVerticalAnchor(for: settings, screenHeight: screenFrame.height)
        let dock = dockMode(for: settings)
        let scale = CGFloat(min(max(settings.scale, 0.8), 1.4))

        let minOriginX = visibleFrame.minX
        let maxOriginX = max(minOriginX, visibleFrame.maxX - canvasSize.width)
        let rawOriginX: CGFloat
        switch dock {
        case .sideDocked(let side):
            rawOriginX = side < 0 ? visibleFrame.minX : (visibleFrame.maxX - canvasSize.width)
        case .topDocked, .floating, .bottomDocked:
            rawOriginX = (screenFrame.midX + CGFloat(settings.resolvedDockOffset) - canvasSize.width / 2.0).rounded()
        }
        let originX = min(max(rawOriginX, minOriginX), maxOriginX).rounded()

        let minOriginY = visibleFrame.minY
        let maxOriginY = max(minOriginY, visibleFrame.maxY - canvasSize.height)
        let originY: CGFloat
        switch anchor {
        case .top:
            if dock == .topDocked {
                // Top-docked notch sits flush at screenFrame.maxY (inside menu bar / hardware notch)
                // while never extending below visibleFrame.minY on short displays.
                let rawTopY = (screenFrame.maxY - canvasSize.height).rounded()
                originY = max(minOriginY, rawTopY)
            } else {
                let topOffset = max(0, CGFloat(settings.posY))
                let rawY = (screenFrame.maxY - topOffset - canvasSize.height).rounded()
                originY = min(max(rawY, minOriginY), maxOriginY).rounded()
            }
        case .bottom:
            if dock == .bottomDocked {
                originY = minOriginY.rounded()
            } else {
                let collapsedH = liveStripHeight * scale
                let rawY = (screenFrame.maxY - CGFloat(settings.posY) - collapsedH).rounded()
                originY = min(max(rawY, minOriginY), maxOriginY).rounded()
            }
        case .center:
            let rawY = (screenFrame.midY - canvasSize.height / 2.0 + CGFloat(settings.resolvedDockOffset)).rounded()
            originY = min(max(rawY, minOriginY), maxOriginY).rounded()
        }

        return NSRect(x: originX, y: originY, width: canvasSize.width, height: canvasSize.height)
    }

    /// Active capsule bounds in AppKit content-view coordinates (origin at bottom-left of fixed canvas)
    /// used by `NotchTrackingView.hitTest(_:)` for click-through outside the active capsule.
    public static func activeCapsuleRectInCanvas(
        layout: NotchLayoutSpec,
        canvasSize: CGSize,
        anchor: NotchCanvasVerticalAnchor
    ) -> CGRect {
        let w = max(1, layout.capsuleWidth * layout.scale)
        let h = max(1, layout.bodyHeight * layout.scale)

        let x: CGFloat
        switch layout.dockMode {
        case .sideDocked(let side):
            x = side < 0 ? 0 : (canvasSize.width - w)
        case .topDocked, .floating, .bottomDocked:
            x = (canvasSize.width - w) / 2.0
        }

        let y: CGFloat
        switch anchor {
        case .top:
            y = canvasSize.height - h
        case .bottom:
            y = 0
        case .center:
            y = (canvasSize.height - h) / 2.0
        }

        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Computes free drag destination with 24pt magnetic snap to physical notch (0, 0)
    /// and strict clamping inside `visibleFrame` so the capsule can never get lost off-screen.
    public static func reposition(
        rawPosX: CGFloat,
        rawPosY: CGFloat,
        capsuleSize: CGSize,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        snapThreshold: CGFloat = notchSnapThreshold
    ) -> NotchPositionResult {
        let distToNotch = hypot(rawPosX, max(0, rawPosY))
        if rawPosY <= snapThreshold && distToNotch <= snapThreshold {
            return NotchPositionResult(posX: 0, posY: 0, snappedToNotch: true)
        }

        let clamped = clampCoordinates(
            rawPosX: rawPosX,
            rawPosY: rawPosY,
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        return NotchPositionResult(
            posX: Double(clamped.x.rounded()),
            posY: Double(clamped.y.rounded()),
            snappedToNotch: false
        )
    }

    /// Clamps a persisted `(posX, posY)` into `visibleFrame` when screen resolution or monitor changes.
    public static func clampStoredPosition(
        posX: Double,
        posY: Double,
        capsuleSize: CGSize,
        screenFrame: CGRect,
        visibleFrame: CGRect
    ) -> (posX: Double, posY: Double) {
        if abs(posX) < 1 && posY <= 1 {
            return (0, 0)
        }
        let clamped = clampCoordinates(
            rawPosX: CGFloat(posX),
            rawPosY: CGFloat(posY),
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        return (Double(clamped.x.rounded()), Double(clamped.y.rounded()))
    }

    private static func clampCoordinates(
        rawPosX: CGFloat,
        rawPosY: CGFloat,
        capsuleSize: CGSize,
        screenFrame: CGRect,
        visibleFrame: CGRect
    ) -> (x: CGFloat, y: CGFloat) {
        let halfW = capsuleSize.width / 2.0
        let minCX = visibleFrame.minX + halfW
        let maxCX = visibleFrame.maxX - halfW
        let rawCX = screenFrame.midX + rawPosX
        let clampedCX: CGFloat
        if minCX <= maxCX {
            clampedCX = min(max(rawCX, minCX), maxCX)
        } else {
            clampedCX = visibleFrame.midX
        }
        let clampedX = clampedCX - screenFrame.midX

        let clampedY: CGFloat
        if rawPosY <= 2 {
            clampedY = 0
        } else {
            let minFloatingY = max(3, screenFrame.maxY - visibleFrame.maxY)
            let maxFloatingY = max(minFloatingY, screenFrame.maxY - visibleFrame.minY - capsuleSize.height)
            clampedY = min(max(rawPosY, minFloatingY), maxFloatingY)
        }
        return (clampedX, clampedY)
    }
}

// MARK: - Briefing Card Vertical Zone Layout

public struct BriefingCardVerticalLayout: Equatable, Sendable {
    public static let cardWidth: CGFloat = 440
    public static let minCardHeight: CGFloat = 168
    public static let maxCardHeight: CGFloat = 368
    public static let topPaddingWithNotch: CGFloat = 10
    public static let topPaddingWithoutNotch: CGFloat = 16
    public static let bottomSafePadding: CGFloat = 16
    public static let defaultHeaderHeight: CGFloat = 64
    public static let defaultFooterHeight: CGFloat = 34
    public static let sectionSpacing: CGFloat = 10
    public static let defaultRowHeight: CGFloat = 46
    public static let rowSpacing: CGFloat = 4
    public static let maxUnscrolledRows: Int = 4

    public let totalCardHeight: CGFloat
    public let topPadding: CGFloat
    public let headerHeight: CGFloat
    public let listViewportHeight: CGFloat
    public let footerHeight: CGFloat
    public let bottomPadding: CGFloat
    public let isListScrollable: Bool

    public init(
        totalCardHeight: CGFloat,
        topPadding: CGFloat,
        headerHeight: CGFloat,
        listViewportHeight: CGFloat,
        footerHeight: CGFloat,
        bottomPadding: CGFloat,
        isListScrollable: Bool
    ) {
        self.totalCardHeight = totalCardHeight
        self.topPadding = topPadding
        self.headerHeight = headerHeight
        self.listViewportHeight = listViewportHeight
        self.footerHeight = footerHeight
        self.bottomPadding = bottomPadding
        self.isListScrollable = isListScrollable
    }

    public var contentBottomY: CGFloat {
        let listContribution = listViewportHeight > 0
            ? (Self.sectionSpacing + listViewportHeight)
            : 0
        return topPadding + headerHeight + listContribution + Self.sectionSpacing + footerHeight + bottomPadding
    }

    public var fitsWithoutClipping: Bool {
        contentBottomY <= totalCardHeight + 0.5
    }
}

// MARK: - Event-Driven Hover Dwell & Auto-Collapse State Machine

public struct NotchHoverPolicy: Equatable, Sendable {
    public static let defaultDwellDelay: TimeInterval = 0.45
    public static let defaultAutoCollapseDelay: TimeInterval = 0.40
    public static let minDwellDelay: TimeInterval = 0.15
    public static let maxDwellDelay: TimeInterval = 3.0

    public let dwellDelay: TimeInterval
    public let autoCollapseDelay: TimeInterval

    public init(
        dwellDelay: TimeInterval = NotchHoverPolicy.defaultDwellDelay,
        autoCollapseDelay: TimeInterval = NotchHoverPolicy.defaultAutoCollapseDelay
    ) {
        self.dwellDelay = min(max(dwellDelay, Self.minDwellDelay), Self.maxDwellDelay)
        self.autoCollapseDelay = min(max(autoCollapseDelay, 0.1), 2.0)
    }
}

public struct NotchHoverContext: Equatable, Sendable {
    public var hoverPeekEnabled: Bool
    public var isExpanded: Bool
    public var isPeeking: Bool
    public var isPinnedOpen: Bool
    public var isDraggingPanel: Bool
    public var isDraggingFiles: Bool
    public var isEditingTextInput: Bool
    public var hasActiveAlert: Bool
    public var hasActiveBriefing: Bool

    public init(
        hoverPeekEnabled: Bool = true,
        isExpanded: Bool = false,
        isPeeking: Bool = false,
        isPinnedOpen: Bool = false,
        isDraggingPanel: Bool = false,
        isDraggingFiles: Bool = false,
        isEditingTextInput: Bool = false,
        hasActiveAlert: Bool = false,
        hasActiveBriefing: Bool = false
    ) {
        self.hoverPeekEnabled = hoverPeekEnabled
        self.isExpanded = isExpanded
        self.isPeeking = isPeeking
        self.isPinnedOpen = isPinnedOpen
        self.isDraggingPanel = isDraggingPanel
        self.isDraggingFiles = isDraggingFiles
        self.isEditingTextInput = isEditingTextInput
        self.hasActiveAlert = hasActiveAlert
        self.hasActiveBriefing = hasActiveBriefing
    }

    public var hasExpandedCollapseBlocker: Bool {
        isPinnedOpen || isDraggingPanel || isDraggingFiles || isEditingTextInput
    }
}

public enum NotchHoverAction: Equatable, Sendable {
    case none
    case scheduleDwell(delay: TimeInterval, token: UInt64)
    case cancelPendingTimers
    case enterPeek
    case scheduleAutoCollapse(delay: TimeInterval, token: UInt64)
    case collapseToIdle(resetHover: Bool)
}

public struct NotchHoverStateMachine: Equatable, Sendable {
    public private(set) var isHovering: Bool = false
    public private(set) var pendingDwellToken: UInt64? = nil
    public private(set) var pendingCollapseToken: UInt64? = nil
    private var nextToken: UInt64 = 1

    public init() {}

    public mutating func handleMouseEntered(
        context: NotchHoverContext,
        policy: NotchHoverPolicy
    ) -> NotchHoverAction {
        isHovering = true
        pendingCollapseToken = nil

        if context.isExpanded || context.isDraggingPanel || context.hasActiveBriefing || context.hasActiveAlert {
            pendingDwellToken = nil
            return .cancelPendingTimers
        }

        if !context.hoverPeekEnabled {
            pendingDwellToken = nil
            return context.isPeeking ? .collapseToIdle(resetHover: false) : .cancelPendingTimers
        }

        if context.isPeeking {
            pendingDwellToken = nil
            return .cancelPendingTimers
        }

        let token = allocateToken()
        pendingDwellToken = token
        return .scheduleDwell(delay: policy.dwellDelay, token: token)
    }

    /// Self-healing hover: if the pointer moves inside the active capsule while idle
    /// and no dwell timer is pending, schedule dwell immediately so long hovers never stall.
    public mutating func handleMouseMovedInside(
        context: NotchHoverContext,
        policy: NotchHoverPolicy
    ) -> NotchHoverAction {
        isHovering = true
        pendingCollapseToken = nil

        guard context.hoverPeekEnabled,
              !context.isExpanded,
              !context.isPeeking,
              !context.isDraggingPanel,
              !context.hasActiveAlert,
              !context.hasActiveBriefing else {
            return .none
        }

        if pendingDwellToken != nil {
            return .none
        }

        let token = allocateToken()
        pendingDwellToken = token
        return .scheduleDwell(delay: policy.dwellDelay, token: token)
    }

    public mutating func handleDwellTimerFired(
        token: UInt64,
        isPointerStillInsideHitbox: Bool,
        context: NotchHoverContext
    ) -> NotchHoverAction {
        guard pendingDwellToken == token else { return .none }
        pendingDwellToken = nil

        if !isPointerStillInsideHitbox {
            isHovering = false
            return context.isPeeking ? .collapseToIdle(resetHover: true) : .cancelPendingTimers
        }

        guard isHovering,
              context.hoverPeekEnabled,
              !context.isExpanded,
              !context.isPeeking,
              !context.isDraggingPanel,
              !context.hasActiveAlert,
              !context.hasActiveBriefing else {
            return .none
        }

        return .enterPeek
    }

    public mutating func handleMouseExited(
        context: NotchHoverContext,
        policy: NotchHoverPolicy
    ) -> NotchHoverAction {
        isHovering = false
        pendingDwellToken = nil

        if context.isPeeking && !context.isExpanded {
            let token = allocateToken()
            pendingCollapseToken = token
            return .scheduleAutoCollapse(delay: policy.autoCollapseDelay, token: token)
        }

        if context.isExpanded {
            if context.hasExpandedCollapseBlocker {
                pendingCollapseToken = nil
                return .cancelPendingTimers
            }
            let token = allocateToken()
            pendingCollapseToken = token
            return .scheduleAutoCollapse(delay: policy.autoCollapseDelay, token: token)
        }

        pendingCollapseToken = nil
        return .cancelPendingTimers
    }

    public mutating func handleAutoCollapseTimerFired(
        token: UInt64,
        isPointerStillInsideHitbox: Bool,
        context: NotchHoverContext
    ) -> NotchHoverAction {
        guard pendingCollapseToken == token else { return .none }
        pendingCollapseToken = nil

        if isPointerStillInsideHitbox {
            isHovering = true
            return .none
        }

        if context.isExpanded {
            if context.hasExpandedCollapseBlocker {
                return .none
            }
            return .collapseToIdle(resetHover: true)
        }

        if context.isPeeking {
            return .collapseToIdle(resetHover: true)
        }

        return .none
    }

    public mutating func handleExternalDeactivation(
        context: NotchHoverContext
    ) -> NotchHoverAction {
        pendingDwellToken = nil
        pendingCollapseToken = nil

        if context.isExpanded {
            if context.hasExpandedCollapseBlocker {
                return .cancelPendingTimers
            }
            isHovering = false
            return .collapseToIdle(resetHover: true)
        }

        if context.isPeeking {
            isHovering = false
            return .collapseToIdle(resetHover: true)
        }

        isHovering = false
        return .cancelPendingTimers
    }

    public mutating func cancelPendingTimers() {
        pendingDwellToken = nil
        pendingCollapseToken = nil
    }

    public mutating func reset() {
        isHovering = false
        pendingDwellToken = nil
        pendingCollapseToken = nil
    }

    private mutating func allocateToken() -> UInt64 {
        let token = nextToken
        nextToken &+= 1
        if nextToken == 0 { nextToken = 1 }
        return token
    }
}
