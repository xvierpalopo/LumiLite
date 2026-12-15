import LumiLiteCore
import SwiftUI

public enum LumiMood: String, CaseIterable, Equatable, Sendable {
    case idle
    case hello
    case delight
    case laughing
    case sleepy

    public var nextCycleMood: LumiMood {
        switch self {
        case .idle, .sleepy: return .hello
        case .hello: return .delight
        case .delight: return .laughing
        case .laughing: return .sleepy
        }
    }

    public var mascotMood: LumiMascotMood {
        switch self {
        case .idle: return .idle
        case .hello: return .hello
        case .delight: return .delight
        case .laughing: return .laughing
        case .sleepy: return .sleepy
        }
    }
}

// MARK: - 1:1 Procedural Pixel-Art Lumi Renderer View (Nearest-Neighbor Retina, Zero Idle Loop)

/// Renders the exact 40x36 procedural pixel-art Lumi from Lumi.app v1.0.5 with `.interpolation(.none)`.
/// Animation timer ticks at native 12.5 FPS (80ms) ONLY while visible AND in a non-idle mood/act;
/// stops immediately when static idle or off-screen.
public struct LumiPixelMascotView: View {
    public let look: LumiLook
    public let height: CGFloat
    public let bodyMode: Bool
    public let centerBody: Bool
    public let mood: LumiMascotMood
    public let act: LumiMascotAct?
    public let cursorOffset: CGPoint
    public let isCalm: Bool
    public let autoResetAfter: TimeInterval?
    public let enableIdleMicroAnimation: Bool
    public let isCursorHovering: Bool
    public let showPillHalo: Bool
    public let isLightSurface: Bool?
    public let lightSurfaceInkHex: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var localController: LumiMascotPlaybackController
    private let externalController: LumiMascotPlaybackController?
    private let externalIdleMicroAnimator: LumiIdleEyeMicroAnimator?

    public init(
        look: LumiLook,
        height: CGFloat = 26,
        body: Bool = false,
        centerBody: Bool = false,
        mood: LumiMascotMood = .idle,
        act: LumiMascotAct? = nil,
        cursorOffset: CGPoint = .zero,
        isCalm: Bool = false,
        autoResetAfter: TimeInterval? = nil,
        controller: LumiMascotPlaybackController? = nil,
        enableIdleMicroAnimation: Bool = false,
        isCursorHovering: Bool = false,
        idleMicroAnimator: LumiIdleEyeMicroAnimator? = nil,
        showPillHalo: Bool = true,
        isLightSurface: Bool? = nil,
        lightSurfaceInkHex: String = LumiPixelRenderer.lightSurfaceEyeInkHex
    ) {
        self.look = look
        self.height = height
        self.bodyMode = body
        self.centerBody = centerBody
        self.mood = mood
        self.act = act
        self.cursorOffset = cursorOffset
        self.isCalm = isCalm
        self.autoResetAfter = autoResetAfter
        self.externalController = controller
        self.enableIdleMicroAnimation = enableIdleMicroAnimation
        self.isCursorHovering = isCursorHovering
        self.externalIdleMicroAnimator = idleMicroAnimator
        self.showPillHalo = showPillHalo
        self.isLightSurface = isLightSurface
        self.lightSurfaceInkHex = lightSurfaceInkHex
        self._localController = State(initialValue: LumiMascotPlaybackController(isCalm: isCalm))
    }

    private var activeController: LumiMascotPlaybackController {
        externalController ?? localController
    }

    public var body: some View {
        let controller = activeController
        let _ = controller.frameVersion
        let _ = externalIdleMicroAnimator?.frameVersion
        let rawMicroOverride = externalIdleMicroAnimator?.currentOverride ?? .none
        let viewCells: CGFloat = bodyMode ? LumiPixelRenderer.bodyViewCells : LumiPixelRenderer.pillViewCells
        let aspect: CGFloat = bodyMode ? LumiPixelRenderer.bodyAspect : LumiPixelRenderer.pillAspect
        let anchorX: CGFloat = bodyMode ? (centerBody ? 0.5 : 0.419) : 0.5
        let anchorY: CGFloat = bodyMode ? (centerBody ? 0.44 : 0.456) : 0.5
        let horizontalMargin: CGFloat = bodyMode ? 0 : LumiPixelRenderer.pillHorizontalGlanceMargin
        let containerW = (height * aspect) + (horizontalMargin * 2)
        let cellSize = height / viewCells
        let canvasW = CGFloat(LumiPixelRenderer.gridWidth) * cellSize
        let canvasH = CGFloat(LumiPixelRenderer.gridHeight) * cellSize
        let offsetX = (anchorX * containerW) - (20.0 * cellSize)
        let offsetY = (anchorY * height) - (((bodyMode ? 8.0 : 7.5) - CGFloat(LumiPixelRenderer.gridOriginY)) * cellSize)

        let microOverride: IdleEyeOverride = (enableIdleMicroAnimation && !bodyMode && mood == .idle && act == nil && !isCursorHovering)
            ? rawMicroOverride
            : .none
        let microOffsetX: CGFloat = bodyMode
            ? 0
            : LumiPixelRenderer.pillMicroOffsetX(for: microOverride, containerHeight: height)
        let resolvedLightSurface = isLightSurface ?? (colorScheme == .light)
        let cgImage: CGImage? = {
            var input = controller.renderInput(
                look: look,
                body: bodyMode,
                cursorOffset: cursorOffset,
                idleEyeOverride: microOverride,
                isLightSurface: resolvedLightSurface,
                lightSurfaceInkHex: lightSurfaceInkHex
            )
            if !bodyMode && !showPillHalo {
                input.halo = 0
            }
            return LumiPixelRenderer.renderCGImage(state: input)
        }()

        Color.clear
            .frame(width: containerW, height: height)
            .overlay(alignment: .topLeading) {
                Canvas { ctx, size in
                    guard let cgImage else { return }
                    ctx.draw(
                        Image(decorative: cgImage, scale: 1.0).interpolation(.none),
                        in: CGRect(origin: .zero, size: size)
                    )
                }
                .frame(width: canvasW, height: canvasH)
                .offset(x: offsetX + microOffsetX, y: offsetY)
                .allowsHitTesting(false)
            }
            .onAppear {
                if externalController == nil {
                    localController.isCalm = isCalm
                    localController.setVisible(true)
                    syncLocalPlayback()
                }
            }
            .onDisappear {
                if externalController == nil {
                    localController.setVisible(false)
                }
            }
            .onChange(of: mood) { _, _ in
                if externalController == nil {
                    syncLocalPlayback()
                }
            }
            .onChange(of: act) { _, _ in
                if externalController == nil {
                    syncLocalPlayback()
                }
            }
            .onChange(of: isCalm) { _, newVal in
                if externalController == nil {
                    localController.isCalm = newVal
                }
            }
    }

    private func syncLocalPlayback() {
        if let act {
            localController.play(act: act)
        } else if mood != .idle {
            localController.play(mood: mood, autoResetAfter: autoResetAfter)
        } else {
            localController.stopToIdle()
        }
    }
}

/// Pill-mode pixel Lumi eyes wrapper (1:1 replacement for generic eyes).
public struct LumiEyesView: View {
    public let look: LumiLook
    public let height: CGFloat
    public let mood: LumiMood
    public let cursorOffset: CGPoint
    public let isCalm: Bool
    public let enableIdleMicroAnimation: Bool
    public let isCursorHovering: Bool
    public let showHalo: Bool
    public let isLightSurface: Bool?
    public let lightSurfaceInkHex: String
    private let idleMicroAnimator: LumiIdleEyeMicroAnimator?

    public init(
        look: LumiLook,
        height: CGFloat = 17,
        mood: LumiMood = .idle,
        cursorOffset: CGPoint = .zero,
        isCalm: Bool = false,
        enableIdleMicroAnimation: Bool = false,
        isCursorHovering: Bool = false,
        idleMicroAnimator: LumiIdleEyeMicroAnimator? = nil,
        showHalo: Bool = true,
        isLightSurface: Bool? = nil,
        lightSurfaceInkHex: String = LumiPixelRenderer.lightSurfaceEyeInkHex
    ) {
        self.look = look
        self.height = height
        self.mood = mood
        self.cursorOffset = cursorOffset
        self.isCalm = isCalm
        self.enableIdleMicroAnimation = enableIdleMicroAnimation
        self.isCursorHovering = isCursorHovering
        self.idleMicroAnimator = idleMicroAnimator
        self.showHalo = showHalo
        self.isLightSurface = isLightSurface
        self.lightSurfaceInkHex = lightSurfaceInkHex
    }

    public var body: some View {
        LumiPixelMascotView(
            look: look,
            height: height,
            body: false,
            mood: mood.mascotMood,
            cursorOffset: cursorOffset,
            isCalm: isCalm,
            autoResetAfter: mood == .idle ? nil : mood.mascotMood.defaultDurationSeconds,
            enableIdleMicroAnimation: enableIdleMicroAnimation,
            isCursorHovering: isCursorHovering,
            idleMicroAnimator: idleMicroAnimator,
            showPillHalo: showHalo,
            isLightSurface: isLightSurface,
            lightSurfaceInkHex: lightSurfaceInkHex
        )
    }
}

/// Full-body pixel Lumi character wrapper (1:1 replacement for generic ghost body).
public struct LumiBodyView: View {
    public let look: LumiLook
    public let height: CGFloat
    public let mood: LumiMood
    public let cursorOffset: CGPoint
    public let isCalm: Bool

    public init(
        look: LumiLook,
        height: CGFloat = 46,
        mood: LumiMood = .idle,
        cursorOffset: CGPoint = .zero,
        isCalm: Bool = false
    ) {
        self.look = look
        self.height = height
        self.mood = mood
        self.cursorOffset = cursorOffset
        self.isCalm = isCalm
    }

    public var body: some View {
        LumiPixelMascotView(
            look: look,
            height: height,
            body: true,
            mood: mood.mascotMood,
            cursorOffset: cursorOffset,
            isCalm: isCalm,
            autoResetAfter: mood == .idle ? nil : mood.mascotMood.defaultDurationSeconds
        )
    }
}

// MARK: - 1:1 Deadline Alert Card Views (`lk-card`, `th-card`, `lumi-card`)

public struct LumiDeadlineCardView: View {
    public let state: DeadlineAlertState
    public let look: LumiLook
    public let isCalm: Bool
    public let palette: ThemePalette
    public let duration: TimeInterval

    public init(
        state: DeadlineAlertState,
        look: LumiLook,
        isCalm: Bool,
        palette: ThemePalette,
        duration: TimeInterval = 5.2
    ) {
        self.state = state
        self.look = look
        self.isCalm = isCalm
        self.palette = palette
        self.duration = duration
    }

    public var body: some View {
        if state.tier.usesLockInCard(isCalm: isCalm) {
            LumiLockInCardView(state: state, look: look, duration: duration)
        } else if state.tier.usesThinkingCard(isCalm: isCalm) {
            LumiThinkingCardView(state: state, look: look, duration: duration)
        } else {
            LumiStandardDeadlineCardView(
                state: state,
                look: look,
                isCalm: isCalm,
                palette: palette,
                duration: duration
            )
        }
    }
}

/// 1:1 Native SwiftUI port of `D4` / `E4` (`lk-card`, 420x176, `due3h` / `due1h` Lock-In Fireball card).
private struct LumiLockInCardView: View {
    let state: DeadlineAlertState
    let look: LumiLook
    let duration: TimeInterval

    @State private var controller = LumiMascotPlaybackController(isCalm: false)
    @State private var appeared = false
    @State private var lifeProgress: CGFloat = 1.0

    private static let fireballLobes: [(x: CGFloat, y: CGFloat, r: CGFloat, hex: String, delay: Double)] = [
        (92, 62, 30, "#ff7a45", 0.0),
        (140, 40, 38, "#ff8f45", 0.5),
        (198, 30, 44, "#ffa94d", 1.0),
        (256, 40, 38, "#ff8f45", 0.3),
        (304, 62, 30, "#ff7a45", 0.8),
        (150, 72, 30, "#ffc15e", 0.6),
        (246, 72, 30, "#ffc15e", 0.2),
        (198, 58, 40, "#ffe08a", 1.2)
    ]

    var body: some View {
        let t = controller.elapsedSeconds
        let _ = controller.frameVersion

        ZStack(alignment: .bottomLeading) {
            // Sky + Horizon + Rising Mushroom Fireball + Ground (420x176 viewBox)
            Canvas { ctx, size in
                let sx = size.width / 420.0
                let sy = size.height / 176.0

                // Sky gradient (#15172b -> #3a2250)
                let skyRect = CGRect(origin: .zero, size: size)
                ctx.fill(
                    Path(skyRect),
                    with: .linearGradient(
                        Gradient(colors: [Color(hex: "#15172b"), Color(hex: "#3a2250")]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: 0, y: size.height)
                    )
                )

                // Orange horizon band
                ctx.fill(
                    Path(CGRect(x: 0, y: 96 * sy, width: size.width, height: 20 * sy)),
                    with: .color(Color(hex: "#ff7a45").opacity(0.28))
                )

                // Rising mushroom fireball (scales up over first 0.7s)
                let rise = min(1.0, max(0.0, t / 0.7))
                let easeRise = 1.0 - pow(1.0 - rise, 3.0)
                let cloudScale = 0.20 + 0.80 * easeRise
                let cloudOffsetY = (1.0 - easeRise) * 58.0 * sy

                var cloudCtx = ctx
                cloudCtx.translateBy(x: 198 * sx, y: 114 * sy + cloudOffsetY)
                cloudCtx.scaleBy(x: cloudScale, y: cloudScale)
                cloudCtx.translateBy(x: -198 * sx, y: -114 * sy)

                // Stem
                var stem = Path()
                stem.move(to: CGPoint(x: 172 * sx, y: 116 * sy))
                stem.addQuadCurve(to: CGPoint(x: 178 * sx, y: 74 * sy), control: CGPoint(x: 182 * sx, y: 94 * sy))
                stem.addLine(to: CGPoint(x: 220 * sx, y: 74 * sy))
                stem.addQuadCurve(to: CGPoint(x: 226 * sx, y: 116 * sy), control: CGPoint(x: 216 * sx, y: 94 * sy))
                stem.closeSubpath()
                cloudCtx.fill(stem, with: .color(Color(hex: "#ff8f45")))

                // 8 pulsing fireball lobes (w4)
                for lobe in Self.fireballLobes {
                    let pulse = 1.0 + 0.06 * sin((t + lobe.delay) * 4.2)
                    let rad = lobe.r * pulse
                    let rect = CGRect(
                        x: (lobe.x - rad) * sx,
                        y: (lobe.y - rad) * sy,
                        width: rad * 2 * sx,
                        height: rad * 2 * sy
                    )
                    cloudCtx.fill(Path(ellipseIn: rect), with: .color(Color(hex: lobe.hex)))
                }

                // Foreground ground (#1d1f3b) + subtle horizontal lines
                ctx.fill(
                    Path(CGRect(x: 0, y: 114 * sy, width: size.width, height: 62 * sy)),
                    with: .color(Color(hex: "#1d1f3b"))
                )
                for lineY in [128.0, 142.0, 156.0] {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: lineY * sy))
                    line.addLine(to: CGPoint(x: size.width, y: lineY * sy))
                    ctx.stroke(line, with: .color(.white.opacity(0.06)), lineWidth: 1.2)
                }

                // Shockwave rings
                for ringDelay in [0.3, 1.6] {
                    let phase = ((t - ringDelay).truncatingRemainder(dividingBy: 2.2) + 2.2).truncatingRemainder(dividingBy: 2.2) / 2.2
                    if t >= ringDelay {
                        let rx = (40.0 + phase * 110.0) * sx
                        let ry = (5.0 + phase * 12.0) * sy
                        let ringRect = CGRect(x: 198 * sx - rx, y: 116 * sy - ry, width: rx * 2, height: ry * 2)
                        ctx.stroke(Path(ellipseIn: ringRect), with: .color(Color(hex: "#ffd9a0").opacity(max(0, 0.85 - phase * 0.85))), lineWidth: 1.8)
                    }
                }

                // 9 rising embers (T4)
                for i in 0..<9 {
                    let ex = CGFloat(70 + (i * 71) % 290)
                    let delay = Double(i % 5) * 0.7
                    let phase = ((t + delay).truncatingRemainder(dividingBy: 2.4)) / 2.4
                    let ey = 118.0 - phase * 96.0
                    let drift = sin(phase * 6.0 + Double(i)) * 8.0
                    let emberRect = CGRect(x: (ex + CGFloat(drift)) * sx, y: CGFloat(ey) * sy, width: 3.2, height: 3.2)
                    ctx.fill(Path(ellipseIn: emberRect), with: .color(Color(hex: "#ffe08a").opacity(max(0, 1.0 - phase))))
                }
            }

            // Bold outlined "time to lock in." headline
            ZStack {
                ForEach([-2, 2], id: \.self) { dx in
                    ForEach([-2, 2], id: \.self) { dy in
                        Text("time to lock in.")
                            .font(.system(size: 30, weight: .black))
                            .tracking(-1.1)
                            .foregroundStyle(Color(hex: "#15172b"))
                            .offset(x: CGFloat(dx), y: CGFloat(dy))
                    }
                }
                Text("time to lock in.")
                    .font(.system(size: 30, weight: .black))
                    .tracking(-1.1)
                    .foregroundStyle(.white)
            }
            .scaleEffect(appeared ? 1.0 : 1.35, anchor: .topLeading)
            .opacity(appeared ? 1.0 : 0.0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 8)
            .padding(.leading, 18)

            // Large pixel Lumi bottom-right
            LumiPixelMascotView(
                look: look,
                height: 92,
                body: true,
                mood: state.tier.mascotMood,
                isCalm: false,
                controller: controller
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 18)
            .padding(.bottom, 10)

            // Caption bottom-left
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(state.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.90))
                    .lineLimit(1)
            }
            .shadow(color: Color(hex: "#0a0a19").opacity(0.9), radius: 2, y: 1)
            .frame(maxWidth: 236, alignment: .leading)
            .padding(.leading, 22)
            .padding(.bottom, 16)

            // Bottom lifetime bar
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.white.opacity(0.65))
                    .frame(width: max(0, (geo.size.width - 56) * lifeProgress), height: 2)
                    .cornerRadius(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 6)
            }
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onAppear {
            controller.setVisible(true)
            controller.play(mood: state.tier.mascotMood, autoResetAfter: duration)
            withAnimation(.spring(response: 0.42, dampingFraction: 0.65).delay(0.18)) {
                appeared = true
            }
            withAnimation(.linear(duration: duration)) {
                lifeProgress = 0.0
            }
        }
        .onDisappear {
            controller.setVisible(false)
            controller.stopToIdle()
        }
    }
}

/// 1:1 Native SwiftUI port of `k4` (`th-card`, 420x176, `due6h` Thinking Cat card).
private struct LumiThinkingCardView: View {
    let state: DeadlineAlertState
    let look: LumiLook
    let duration: TimeInterval

    @State private var controller = LumiMascotPlaybackController(isCalm: false)
    @State private var lifeProgress: CGFloat = 1.0

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Large pixel Lumi bottom-left with paw at chin (`handChin`)
            LumiPixelMascotView(
                look: look,
                height: 108,
                body: true,
                mood: .due6h,
                isCalm: false,
                controller: controller
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, 24)
            .padding(.bottom, 14)

            // Right-side title & subtitle
            VStack(alignment: .leading, spacing: 4) {
                Text(state.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(state.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color(hex: "#a9abc4"))
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, 196)
            .padding(.trailing, 20)
            .padding(.bottom, 12)

            // Bottom lifetime bar
            GeometryReader { geo in
                Rectangle()
                    .fill(Color(hex: "#c9c4ff").opacity(0.70))
                    .frame(width: max(0, (geo.size.width - 56) * lifeProgress), height: 2)
                    .cornerRadius(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 6)
            }
            .allowsHitTesting(false)
        }
        .background {
            ZStack {
                RadialGradient(
                    colors: [Color(hex: "#3d4172"), Color(hex: "#1b1d38"), Color(hex: "#0e0f1d")],
                    center: UnitPoint(x: 0.24, y: 0.58),
                    startRadius: 6,
                    endRadius: 240
                )
                RadialGradient(
                    colors: [Color(hex: "#ebeeff").opacity(0.42), .clear],
                    center: UnitPoint(x: 0.24, y: 0.54),
                    startRadius: 4,
                    endRadius: 110
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onAppear {
            controller.setVisible(true)
            controller.play(mood: .due6h, autoResetAfter: duration)
            withAnimation(.linear(duration: duration)) {
                lifeProgress = 0.0
            }
        }
        .onDisappear {
            controller.setVisible(false)
            controller.stopToIdle()
        }
    }
}

/// 1:1 Native SwiftUI port of `P4` (`lumi-card`, 392x96, for `due3d`, `due2d`, `due24h`, `due12h`, `overdue`, `submitted`, `allClear`).
private struct LumiStandardDeadlineCardView: View {
    let state: DeadlineAlertState
    let look: LumiLook
    let isCalm: Bool
    let palette: ThemePalette
    let duration: TimeInterval

    @State private var controller: LumiMascotPlaybackController
    @State private var lifeProgress: CGFloat = 1.0

    init(state: DeadlineAlertState, look: LumiLook, isCalm: Bool, palette: ThemePalette, duration: TimeInterval) {
        self.state = state
        self.look = look
        self.isCalm = isCalm
        self.palette = palette
        self.duration = duration
        self._controller = State(initialValue: LumiMascotPlaybackController(isCalm: isCalm))
    }

    var body: some View {
        let tint = Color(hex: state.tier.tintHex, fallback: palette.accent)
        let effectiveMood = state.tier.effectiveMood(isCalm: isCalm)

        ZStack(alignment: .bottomLeading) {
            // Ambient radial tint glow on left
            RadialGradient(
                colors: [tint.opacity(0.30), .clear],
                center: UnitPoint(x: 0.12, y: 0.5),
                startRadius: 4,
                endRadius: 110
            )

            HStack(spacing: 8) {
                LumiPixelMascotView(
                    look: look,
                    height: 60,
                    body: true,
                    mood: effectiveMood,
                    isCalm: isCalm,
                    controller: controller
                )
                .frame(width: 86, height: 64, alignment: .center)

                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    Text(state.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.text2)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 14)
            .padding(.trailing, 20)
            .padding(.top, 6)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            GeometryReader { geo in
                Rectangle()
                    .fill(tint.opacity(0.55))
                    .frame(width: max(0, (geo.size.width - 52) * lifeProgress), height: 2)
                    .cornerRadius(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.horizontal, 26)
                    .padding(.bottom, 6)
            }
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onAppear {
            controller.isCalm = isCalm
            controller.setVisible(true)
            controller.play(mood: effectiveMood, autoResetAfter: duration)
            withAnimation(.linear(duration: duration)) {
                lifeProgress = 0.0
            }
        }
        .onDisappear {
            controller.setVisible(false)
            controller.stopToIdle()
        }
    }
}
