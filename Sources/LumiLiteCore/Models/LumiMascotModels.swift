import AppKit
import CoreGraphics
import Foundation
import Observation

// MARK: - Deadline Urgency & Alert State (Ready for Phase 2 SCELE Live Integration)

public enum DeadlineUrgencyTier: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case none
    case due3d
    case due2d
    case due24h
    case due12h
    case due6h
    case due3h
    case due1h
    case overdue
    case submitted
    case allClear

    public var id: String { rawValue }

    /// Exact threshold mapping from Lumi.app v1.0.5 (`U4`).
    public static func from(timeRemaining: TimeInterval, isSubmitted: Bool = false) -> DeadlineUrgencyTier {
        if isSubmitted { return .submitted }
        let hour: TimeInterval = 3600
        if timeRemaining <= 0 { return .overdue }
        if timeRemaining <= 2 * hour { return .due1h }
        if timeRemaining <= 4.5 * hour { return .due3h }
        if timeRemaining <= 9 * hour { return .due6h }
        if timeRemaining <= 18 * hour { return .due12h }
        if timeRemaining <= 36 * hour { return .due24h }
        if timeRemaining <= 60 * hour { return .due2d }
        if timeRemaining <= 96 * hour { return .due3d }
        return .none
    }

    public var mascotMood: LumiMascotMood {
        switch self {
        case .none: return .idle
        case .due3d: return .due3d
        case .due2d: return .due2d
        case .due24h: return .due24h
        case .due12h: return .due12h
        case .due6h: return .due6h
        case .due3h: return .due3h
        case .due1h: return .due1h
        case .overdue: return .overdue
        case .submitted: return .submitted
        case .allClear: return .allClear
        }
    }

    /// Calm-mode fallback (`XV` in Lumi.app: due6h/due3h/due1h -> due12h).
    public func effectiveMood(isCalm: Bool) -> LumiMascotMood {
        if isCalm && (self == .due6h || self == .due3h || self == .due1h) {
            return .due12h
        }
        return mascotMood
    }

    public func usesLockInCard(isCalm: Bool) -> Bool {
        !isCalm && (self == .due3h || self == .due1h)
    }

    public func usesThinkingCard(isCalm: Bool) -> Bool {
        !isCalm && self == .due6h
    }

    public func isCinematicCard(isCalm: Bool) -> Bool {
        usesLockInCard(isCalm: isCalm) || usesThinkingCard(isCalm: isCalm)
    }

    public var tintHex: String {
        switch self {
        case .none: return "#ffffff"
        case .due3d, .due2d: return "#8ab4ff"
        case .due24h: return "#ffd166"
        case .due12h: return "#ffb454"
        case .due6h: return "#c9c4ff"
        case .due3h, .due1h: return "#ff7a45"
        case .overdue: return "#9db4d6"
        case .submitted: return "#6ee7a7"
        case .allClear: return "#a5f3c4"
        }
    }

    public func displayName(language: AppLanguage) -> String {
        let isID = language == .id
        switch self {
        case .none: return isID ? "Normal" : "None"
        case .due3d: return isID ? "3 Hari" : "3 Days"
        case .due2d: return isID ? "2 Hari" : "2 Days"
        case .due24h: return isID ? "24 Jam" : "24h"
        case .due12h: return isID ? "12 Jam" : "12h"
        case .due6h: return isID ? "6 Jam" : "6h"
        case .due3h: return isID ? "3 Jam" : "3h"
        case .due1h: return isID ? "1 Jam" : "1h"
        case .overdue: return isID ? "Terlambat" : "Overdue"
        case .submitted: return isID ? "Terkumpul" : "Submitted"
        case .allClear: return isID ? "Kosong" : "All Clear"
        }
    }

    public func tagline(language: AppLanguage) -> String {
        let isID = language == .id
        switch self {
        case .none: return ""
        case .due3d: return isID ? "masih banyak waktu" : "plenty of time"
        case .due2d: return isID ? "coba intip hari ini?" : "maybe a peek today?"
        case .due24h: return isID ? "saatnya bikin rencana" : "time for a plan"
        case .due12h: return isID ? "pakai kacamata" : "glasses on"
        case .due6h: return isID ? "duduk tegak, mulai sekarang" : "sit up, start now"
        case .due3h: return isID ? "singkirkan ponsel" : "phone away"
        case .due1h: return isID ? "saatnya fokus penuh." : "time to lock in."
        case .overdue: return isID ? "sudah lewat tenggat" : "overdue"
        case .submitted: return isID ? "kerja bagus!" : "well done!"
        case .allClear: return isID ? "tidak ada tenggat" : "all caught up"
        }
    }
}

public struct DeadlineAlertState: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let tier: DeadlineUrgencyTier
    public let title: String
    public let subtitle: String
    public let course: String
    public let dueDate: Date?
    public let isSimulated: Bool

    public init(
        id: UUID = UUID(),
        tier: DeadlineUrgencyTier,
        title: String,
        subtitle: String,
        course: String = "",
        dueDate: Date? = nil,
        isSimulated: Bool = false
    ) {
        self.id = id
        self.tier = tier
        self.title = title
        self.subtitle = subtitle
        self.course = course
        self.dueDate = dueDate
        self.isSimulated = isSimulated
    }

    public static func sample(
        for tier: DeadlineUrgencyTier,
        language: AppLanguage = .en,
        campus: CampusProfile = .ui
    ) -> DeadlineAlertState {
        let isID = language == .id
        let lms = campus.lmsName
        switch tier {
        case .due3d:
            return DeadlineAlertState(
                tier: .due3d,
                title: isID ? "Tugas 2 deadline 3 hari lagi" : "Tugas 2 is due in 3 days",
                subtitle: isID ? "Masih banyak waktu. Santai dulu." : "Plenty of time. No rush yet.",
                course: "PBD",
                dueDate: Date().addingTimeInterval(72 * 3600),
                isSimulated: true
            )
        case .due2d:
            return DeadlineAlertState(
                tier: .due2d,
                title: isID ? "Tugas 2 deadline 2 hari lagi" : "Tugas 2 is due in 2 days",
                subtitle: isID ? "Dua hari lagi. Coba intip hari ini?" : "Two days. Maybe a peek at it today?",
                course: "PBD",
                dueDate: Date().addingTimeInterval(48 * 3600),
                isSimulated: true
            )
        case .due24h:
            return DeadlineAlertState(
                tier: .due24h,
                title: isID ? "Tugas 2 deadline besok" : "Tugas 2 is due tomorrow",
                subtitle: isID ? "Saatnya bikin rencana. Kasar pun tidak apa-apa." : "Time for a plan. Even a rough one counts.",
                course: "OS",
                dueDate: Date().addingTimeInterval(24 * 3600),
                isSimulated: true
            )
        case .due12h:
            return DeadlineAlertState(
                tier: .due12h,
                title: isID ? "Tugas 2 deadline 12 jam lagi" : "Tugas 2 is due in 12 hours",
                subtitle: isID ? "Pakai kacamata. Ayo kita mulai." : "Glasses on. Let us get it started.",
                course: "OS",
                dueDate: Date().addingTimeInterval(12 * 3600),
                isSimulated: true
            )
        case .due6h:
            return DeadlineAlertState(
                tier: .due6h,
                title: isID ? "Tugas 2 deadline 6 jam lagi" : "Tugas 2 is due in 6 hours",
                subtitle: isID ? "Masih draf · belum dikumpulkan" : "Still a draft · not submitted",
                course: "SP",
                dueDate: Date().addingTimeInterval(6 * 3600),
                isSimulated: true
            )
        case .due3h:
            return DeadlineAlertState(
                tier: .due3h,
                title: isID ? "Tugas 2 deadline 3 jam lagi" : "Tugas 2 is due in 3 hours",
                subtitle: isID ? "Masih draf · belum dikumpulkan" : "Still a draft · not submitted",
                course: "SP",
                dueDate: Date().addingTimeInterval(3 * 3600),
                isSimulated: true
            )
        case .due1h:
            return DeadlineAlertState(
                tier: .due1h,
                title: isID ? "Tugas 2 deadline 1 jam lagi" : "Tugas 2 is due in 1 hour",
                subtitle: isID ? "Masih draf · belum dikumpulkan" : "Still a draft · not submitted",
                course: "SP",
                dueDate: Date().addingTimeInterval(3600),
                isSimulated: true
            )
        case .overdue:
            return DeadlineAlertState(
                tier: .overdue,
                title: isID ? "Tugas 2 sudah lewat tenggat" : "Tugas 2 is overdue",
                subtitle: isID ? "\(lms) mungkin masih menerimanya. Coba kumpulkan." : "\(lms) may still take it. Try submitting.",
                course: "SP",
                dueDate: Date().addingTimeInterval(-900),
                isSimulated: true
            )
        case .submitted:
            return DeadlineAlertState(
                tier: .submitted,
                title: isID ? "Terkumpul! Kerja bagus" : "Submitted! Well done",
                subtitle: isID ? "Tugas 2 · 3 jam lebih awal. Pengingat dimatikan." : "Tugas 2 · 3 hours early. Reminders are off.",
                course: "SP",
                dueDate: nil,
                isSimulated: true
            )
        case .allClear, .none:
            return DeadlineAlertState(
                tier: .allClear,
                title: isID ? "Semua tugas beres minggu ini" : "Nothing due this week",
                subtitle: isID ? "Tenang yang langka. Nikmati waktumu." : "A rare calm. Enjoy it.",
                course: "",
                dueDate: nil,
                isSimulated: true
            )
        }
    }
}

// MARK: - Lumi Mascot Moods & Full-Body Acts (1:1 with Lumi.app v1.0.5)

public enum LumiMascotMood: String, CaseIterable, Equatable, Sendable, Identifiable {
    case idle
    case hello
    case delight
    case sparkle
    case laughing
    case sleepy
    case wake
    case focusStart
    case focusDone
    case due3d
    case due2d
    case due24h
    case due12h
    case due6h
    case due3h
    case due1h
    case overdue
    case submitted
    case graded
    case allClear

    public var id: String { rawValue }

    public var tintHex: String {
        switch self {
        case .idle, .wake: return "#ffffff"
        case .hello, .delight, .sparkle, .laughing, .due3d, .due2d: return "#8ab4ff"
        case .sleepy: return "#9aa7ff"
        case .focusStart: return "#c4b5fd"
        case .focusDone, .submitted: return "#6ee7a7"
        case .due24h, .graded: return "#ffd166"
        case .due12h: return "#ffb454"
        case .due6h: return "#c9c4ff"
        case .due3h, .due1h: return "#ff7a45"
        case .overdue: return "#9db4d6"
        case .allClear: return "#a5f3c4"
        }
    }

    public var defaultDurationSeconds: TimeInterval {
        switch self {
        case .idle: return 0
        case .hello: return 5.2
        case .delight: return 3.2
        case .sparkle: return 1.9
        case .laughing: return 2.8
        case .sleepy: return 3.6
        case .wake: return 2.2
        case .focusStart: return 2.4
        case .focusDone: return 2.8
        case .due3d, .due2d, .due24h, .due12h, .due6h, .due3h, .due1h, .overdue, .submitted, .graded, .allClear:
            return 5.2
        }
    }

    public var label: String {
        switch self {
        case .idle: return "Idle"
        case .hello: return "Hatch"
        case .delight: return "Joy"
        case .sparkle: return "Sparkle"
        case .laughing: return "Laugh"
        case .sleepy: return "Sleepy"
        case .wake: return "Wake"
        case .focusStart: return "Lock In"
        case .focusDone: return "Celebrate"
        case .due3d: return "Due 3d"
        case .due2d: return "Due 2d"
        case .due24h: return "Due 24h"
        case .due12h: return "Due 12h"
        case .due6h: return "Due 6h"
        case .due3h: return "Due 3h"
        case .due1h: return "Due 1h"
        case .overdue: return "Overdue"
        case .submitted: return "Submitted"
        case .graded: return "Graded"
        case .allClear: return "All Clear"
        }
    }
}

public enum LumiMascotAct: String, CaseIterable, Equatable, Sendable, Identifiable {
    case dance
    case twirl
    case trip
    case chase
    case nap
    case cheer
    case hop
    case wave
    case ponder
    case stretch

    public var id: String { rawValue }

    public var durationSeconds: TimeInterval {
        switch self {
        case .dance: return 3.8
        case .twirl: return 2.0
        case .trip: return 4.6
        case .chase: return 5.6
        case .nap: return 6.4
        case .cheer: return 2.8
        case .hop: return 1.7
        case .wave: return 2.8
        case .ponder: return 4.6
        case .stretch: return 3.6
        }
    }

    public var label: String {
        switch self {
        case .dance: return "Dance"
        case .twirl: return "Twirl"
        case .trip: return "Trip Over"
        case .chase: return "Firefly"
        case .nap: return "Nap"
        case .cheer: return "Cheer"
        case .hop: return "Hop"
        case .wave: return "Wave"
        case .ponder: return "Ponder"
        case .stretch: return "Stretch"
        }
    }
}

// MARK: - Render Input & Pose Structures

public struct LumiRenderInput: Equatable, Hashable, Sendable {
    public var body: Bool
    public var tilt: Double
    public var lift: Double
    public var sink: Double
    public var dx: Double
    public var fx: Double
    public var fy: Double
    public var gap: Double
    public var eyeL: String?
    public var eyeR: String?
    public var mouth: String
    public var blush: Bool
    public var blushHard: Bool
    public var arms: String
    public var feet: String
    public var bodyHex: String
    public var inkHex: String
    public var glow: Double
    public var halo: Double
    public var tintHex: String
    public var fxList: [String]
    public var lookX: Double
    public var lookY: Double
    public var tick: Int
    public var elapsedSeconds: Double

    public init(
        body: Bool = false,
        tilt: Double = 0,
        lift: Double = 0,
        sink: Double = 0,
        dx: Double = 0,
        fx: Double = 0,
        fy: Double = 0,
        gap: Double = 0,
        eyeL: String? = "sharp",
        eyeR: String? = "sharp",
        mouth: String = "tiny",
        blush: Bool = true,
        blushHard: Bool = false,
        arms: String = "down",
        feet: String = "stand",
        bodyHex: String = "#262843",
        inkHex: String = "#ffffff",
        glow: Double = 1.0,
        halo: Double = 0.25,
        tintHex: String = "#ffffff",
        fxList: [String] = [],
        lookX: Double = 0,
        lookY: Double = 0,
        tick: Int = 0,
        elapsedSeconds: Double = 0
    ) {
        self.body = body
        self.tilt = tilt
        self.lift = lift
        self.sink = sink
        self.dx = dx
        self.fx = fx
        self.fy = fy
        self.gap = gap
        self.eyeL = eyeL
        self.eyeR = eyeR
        self.mouth = mouth
        self.blush = blush
        self.blushHard = blushHard
        self.arms = arms
        self.feet = feet
        self.bodyHex = bodyHex
        self.inkHex = inkHex
        self.glow = glow
        self.halo = halo
        self.tintHex = tintHex
        self.fxList = fxList
        self.lookX = lookX
        self.lookY = lookY
        self.tick = tick
        self.elapsedSeconds = elapsedSeconds
    }
}

// MARK: - Storyboard & Act Keyframe Evaluation

private struct LumiPoseFrame {
    var tilt: Double = 0
    var lift: Double = 0
    var sink: Double = 0
    var dx: Double = 0
    var gx: Double = 0
    var gy: Double = 0
    var gap: Double = 0
    var eyeOverrideL: String? = nil
    var eyeOverrideR: String? = nil
    var mouth: String = "tiny"
    var blush: Bool = true
    var arms: String = "down"
    var feet: String = "stand"
    var fx: [String] = []
    var tintHex: String = "#ffffff"
    var paintEyes: Bool = false
    var lid: Double = 0
    var brow: Double = 0
    var glowBoost: Double = 0.2
    var loopY: [Double] = []
    var loopX: [Double] = []
    var loopRot: [Double] = []
    var loopDur: Double = 0
}

// MARK: - 1:1 Procedural Pixel-Art Renderer (40 x 36 Virtual Grid, Nearest-Neighbor CGImage)

public enum LumiPixelRenderer {
    public static let gridOriginX: Int = -12
    public static let gridOriginY: Int = -9
    public static let gridWidth: Int = 40
    public static let gridHeight: Int = 36
    public static let nativeFrameInterval: TimeInterval = 0.08 // 12.5 FPS (BV = 80ms)

    // Viewport ratios (YH for pill eyes, XH for full-body)
    public static let pillAspect: CGFloat = 120.0 / 64.0
    public static let pillViewCells: CGFloat = 8.5
    public static let pillDefaultEyeCellHeight: Int = 3
    public static let pillHorizontalGlanceMargin: CGFloat = 4.0
    public static let bodyAspect: CGFloat = 124.0 / 90.0
    public static let bodyViewCells: CGFloat = 22.5

    public static func renderedPillEyeMetrics(
        containerHeight: CGFloat
    ) -> (cellSize: CGFloat, eyeHeightPoints: CGFloat, eyePairWidthPoints: CGFloat, containerWidthPoints: CGFloat) {
        let cellSize = containerHeight / pillViewCells
        return (
            cellSize: cellSize,
            eyeHeightPoints: CGFloat(pillDefaultEyeCellHeight) * cellSize,
            eyePairWidthPoints: 12.0 * cellSize,
            containerWidthPoints: (containerHeight * pillAspect) + (pillHorizontalGlanceMargin * 2.0)
        )
    }

    public static func pillMicroOffsetX(for override: IdleEyeOverride, containerHeight: CGFloat) -> CGFloat {
        let scale = min(1.0, max(0.65, containerHeight / 17.0))
        return CGFloat(override.gazeOffsetX) * scale
    }

    private static let deviceRGBColorSpace = CGColorSpaceCreateDeviceRGB()
    private static let cacheLock = NSLock()
    private static var imageCache: [LumiRenderInput: CGImage] = [:]
    private static let maxCacheEntries = 128

    public static func clearRenderCache() {
        cacheLock.lock()
        imageCache.removeAll(keepingCapacity: false)
        cacheLock.unlock()
    }

    public static var renderCacheCount: Int {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return imageCache.count
    }

    /// Canonicalizes `tick` and `elapsedSeconds` to only the bits actually read during rendering,
    /// preventing idle frames from thrashing the 128-entry cache with 0% hit rate.
    public static func cacheKey(for state: LumiRenderInput) -> LumiRenderInput {
        var key = state
        if key.fxList.isEmpty {
            key.elapsedSeconds = 0
        }
        if !key.body {
            key.tick = 0
        } else {
            let usesAnimatedArms = ["wave", "flail", "cheer", "swing"].contains(key.arms)
            let armBit = usesAnimatedArms ? ((key.tick >> 1) & 1) : 0
            let shimmerBit = (key.tick >> 3) & 1
            key.tick = (shimmerBit << 3) | (armBit << 1)
        }
        return key
    }

    public static let lightSurfaceEyeInkHex: String = "#17171c"
    public static let darkSurfaceEyeInkHex: String = "#ffffff"

    /// Resolves crisp, high-contrast eye ink hex for Light/Liquid Glass Light surfaces
    /// while preserving Dark mode, Liquid Glass Dark, and full-body orb rendering.
    public static func adaptiveEyeInkHex(
        rawHex: String,
        body: Bool,
        isLightSurface: Bool,
        lightSurfaceFallbackHex: String = lightSurfaceEyeInkHex
    ) -> String {
        guard !body, isLightSurface else { return rawHex }
        let rgb = RGBColorComponents.fromHex(rawHex, fallback: RGBColorComponents(r: 1, g: 1, b: 1))
        let lum = rgb.luminance
        if lum <= 0.40 {
            return rawHex
        }
        let maxC = max(rgb.r, rgb.g, rgb.b)
        let minC = min(rgb.r, rgb.g, rgb.b)
        let chroma = maxC - minC
        if chroma < 0.14 {
            return lightSurfaceFallbackHex
        }
        let sub = 0.75 * minC
        let dr = max(0.0, rgb.r - sub)
        let dg = max(0.0, rgb.g - sub)
        let db = max(0.0, rgb.b - sub)
        let deepLum = RGBColorComponents(r: dr, g: dg, b: db).luminance
        let scale = min(1.0, 0.30 / max(deepLum, 0.01))
        let rInt = Int((min(max(dr * scale, 0), 1) * 255).rounded())
        let gInt = Int((min(max(dg * scale, 0), 1) * 255).rounded())
        let bInt = Int((min(max(db * scale, 0), 1) * 255).rounded())
        return String(format: "#%02x%02x%02x", rInt, gInt, bInt)
    }

    @MainActor
    public static func prewarm(look: LumiLook, isCalm: Bool = false) {
        let controller = LumiMascotPlaybackController(isCalm: isCalm)
        _ = renderCGImage(state: controller.renderInput(look: look, body: false, isLightSurface: false))
        _ = renderCGImage(state: controller.renderInput(look: look, body: false, isLightSurface: true))
        _ = renderCGImage(state: controller.renderInput(look: look, body: true))
    }

    private struct RGBA {
        var r: UInt8
        var g: UInt8
        var b: UInt8
        var a: UInt8

        static func fromHex(_ hex: String, alpha: Double = 1.0) -> RGBA {
            let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
            guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else {
                return RGBA(r: 255, g: 255, b: 255, a: UInt8(max(0, min(255, Int((alpha * 255).rounded())))))
            }
            return RGBA(
                r: UInt8((val >> 16) & 0xFF),
                g: UInt8((val >> 8) & 0xFF),
                b: UInt8(val & 0xFF),
                a: UInt8(max(0, min(255, Int((alpha * 255).rounded()))))
            )
        }

        static func mix(_ c1: RGBA, _ c2: RGBA, _ t: Double) -> RGBA {
            let clamped = max(0, min(1, t))
            return RGBA(
                r: UInt8((Double(c1.r) + (Double(c2.r) - Double(c1.r)) * clamped).rounded()),
                g: UInt8((Double(c1.g) + (Double(c2.g) - Double(c1.g)) * clamped).rounded()),
                b: UInt8((Double(c1.b) + (Double(c2.b) - Double(c1.b)) * clamped).rounded()),
                a: UInt8((Double(c1.a) + (Double(c2.a) - Double(c1.a)) * clamped).rounded())
            )
        }

        func withAlpha(_ alpha: Double) -> RGBA {
            RGBA(r: r, g: g, b: b, a: UInt8(max(0, min(255, Int((alpha * 255).rounded())))))
        }
    }

    private static let defaultBands: [RGBA] = [
        "#6f7ca8", "#606d98", "#525e88", "#465178",
        "#3c4669", "#343c5c", "#2d3450", "#282e48"
    ].map { RGBA.fromHex($0) }

    private static let auroraStops: [RGBA] = [
        RGBA.fromHex("#7b6ad8"),
        RGBA.fromHex("#5a8ee8"),
        RGBA.fromHex("#3fd8c4")
    ]

    private static let confettiPalette: [RGBA] = [
        "#ffd166", "#ff6fd8", "#6f7bff", "#3be0c3", "#ffffff", "#ff8a5c"
    ].map { RGBA.fromHex($0) }

    private static let paletteHB: [Character: RGBA] = [
        "W": RGBA.fromHex("#ffffff"),
        "n": RGBA.fromHex("#14152a"),
        "h": RGBA.fromHex("#ff6f9f"),
        "y": RGBA.fromHex("#ffd166"),
        "p": RGBA.fromHex("#ff8fb8"),
        "g": RGBA.fromHex("#8fe07a"),
        "c": RGBA.fromHex("#86d4ff"),
        "r": RGBA.fromHex("#ff5d6c"),
        "o": RGBA.fromHex("#ff9d5c"),
        "b": RGBA.fromHex("#7fa0ff"),
        "t": RGBA.fromHex("#3be0c3"),
        "e": RGBA.fromHex("#d99a2b"),
        "s": RGBA.fromHex("#9aa3c7"),
        "d": RGBA.fromHex("#4a5280"),
        "x": RGBA.fromHex("#15172b"),
        "u": RGBA.fromHex("#a0703c"),
        "l": RGBA.fromHex("#c9d3ff")
    ]

    // Exact 5x3 eye matrices (XB)
    private static let eyesXB: [String: [String]] = [
        "sharp": [".....", "ww...", ".www."],
        "soft": [".www.", "wwwww", ".www."],
        "ring": [".www.", "w...w", ".www."],
        "tiny": [".....", "..ww.", "..ww."],
        "sparkle": ["..w..", ".www.", "..w.."],
        "flat": [".....", "ww...", ".wwww"],
        "steep": ["w....", "www..", "..www"],
        "half": [".....", ".....", "wwwww"],
        "dash": [".....", "wwwww", "....."],
        "check": ["....w", "w..w.", ".ww.."],
        "round": [".www.", "wwwww", ".www."],
        "sad": ["....w", "..ww.", "ww..."],
        "worried": ["..www", ".wwww", "ww..."],
        "angry": ["w....", ".ww..", "...ww"],
        "squeeze": ["ww...", "..ww.", "ww..."],
        "happy": ["..w..", ".w.w.", "w...w"],
        "closed": [".....", "w...w", ".www."],
        "x": [".w.w.", "..w..", ".w.w."],
        "heart": [".h.h.", "hhhhh", ".hhh."],
        "star4": ["..y..", "yyyyy", "..y.."],
        "star5": ["..y..", "yyyyy", ".y.y."],
        "wide": [".WWW.", "WnnWW", ".WWW."],
        "stare": [".WWW.", "WWnWW", ".WWW."],
        "roll": [".WnW.", "WWWWW", ".WWW."],
        "puppy": [".WWW.", "WnWnW", ".WWW."],
        "spiral": [".www.", "w.w.w", ".www."],
        "sly": ["ww...", ".www.", "....."],
        "hollow": [".www.", "wwwww", ".www."]
    ]

    private static let pupilShiftEyes: Set<String> = ["wide", "stare", "roll", "puppy"]

    // Exact 6x3 mouth matrices (ZB)
    private static let mouthsZB: [String: [String]] = [
        "smile": ["w....w", ".wwww.", "......"],
        "tiny": [".w..w.", "..ww..", "......"],
        "dot": ["..ww..", "......", "......"],
        "grin": [".wwww.", "..ww..", "......"],
        "teeth": ["wwwwww", ".wwww.", "......"],
        "laugh": ["wwwwww", "wwppww", ".wwww."],
        "talk": [".wwww.", "..ww..", "......"],
        "o": ["..ww..", ".w..w.", "..ww.."],
        "yawn": [".wwww.", "wnnnnw", ".wwww."],
        "flat": [".wwww.", "......", "......"],
        "frown": ["..ww..", ".w..w.", "w....w"],
        "wavy": [".w.w.w", "w.w.w.", "......"],
        "smirk": ["....ww", "wwww..", "......"],
        "tongue": ["wwwwww", ".wppw.", "..pp.."],
        "awkward": ["ww..ww", "......", "......"],
        "w": ["w.ww.w", ".w..w.", "......"],
        "wobble": ["w.w.w.", ".w.w.w", "......"],
        "pout": [".wwww.", "w....w", "......"],
        "none": ["......", "......", "......"]
    ]

    // Exact 2x4 arm matrices (QB)
    private static let armsQB: [String: [String]] = [
        "down": ["..", "..", "aa", "aa"],
        "out": ["..", "aa", "aa", ".."],
        "up": ["a.", "aa", "..", ".."]
    ]

    // Exact 6x3 foot matrix ($B)
    private static let footSprite: [String] = [".FFFF.", "FFFFFF", ".ffff."]

    // Exact 13 foot stances (eV)
    private static let feetStances: [String: (lx: Int, ly: Int, rx: Int, ry: Int, front: Bool)] = [
        "stand": (-7, 15, 1, 15, false),
        "spread": (-8, 15, 2, 15, false),
        "up": (-6, 14, 0, 14, false),
        "run1": (-10, 13, 2, 15, false),
        "run2": (-6, 15, -1, 14, false),
        "sit": (-7, 14, 1, 14, true),
        "flat": (-10, 14, 4, 14, false),
        "kick": (-7, 15, 3, 12, false),
        "walk1": (-9, 14, 1, 15, false),
        "walk2": (-7, 15, 3, 14, false),
        "tiptoe": (-5, 14, -1, 14, false),
        "together": (-6, 15, 0, 15, false),
        "wide": (-11, 15, 5, 15, false)
    ]

    // Exact FX pixel sprites (NV)
    private static let fxSpritesNV: [String: [String]] = [
        "heart": [".h.h.", "hhhhh", "hhhhh", ".hhh.", "..h.."],
        "plus": [".y.", "yyy", ".y."],
        "note": ["..y.", "..yy", "..y.", "yyy.", "yy.."],
        "z": ["bbb", "..b", ".b.", "b..", "bbb"],
        "Z": ["bbbbb", "...b.", "..b..", ".b...", "bbbbb"],
        "drop": [".c.", "ccc", "ccc", ".c."],
        "qmark": [".bb.", "b..b", "..b.", ".b..", "....", ".b.."],
        "exclaim": ["rr", "rr", "rr", "..", "rr"],
        "check": ["....gg", "...gg.", "gg.gg.", ".ggg..", "..g..."],
        "clock": ["..WWW..", ".W...W.", "W.....W", "W.....W", "W.....W", ".W...W.", "..WWW.."],
        "bell": ["..y..", ".yyy.", ".yyy.", "yyyyy", "yyyyy", "..e.."],
        "calendar": ["rrrrrr", "WWWWWW", "WsWsWs", "WWWWWW", "WsWsWs", "WWWWWW"],
        "lock": [".sss.", "s...s", "s...s", "yyyyy", "yyxyy", "yyyyy"],
        "clover": [".gg.gg.", "ggggggg", ".ggggg.", "ggggggg", ".gg.gg.", "...g..."],
        "trophy": ["yyyyyyy", "eyyyyye", ".eyyye.", "..eye..", "...e...", "..eee.."],
        "bubble": ["WWWWWWW", "WsWsWsW", "WWWWWWW", ".WW....", "..W...."],
        "bulb": [".yyy.", "yyyyy", "yyyyy", ".yyy.", "..s..", "..s.."],
        "hand": [".lll.", "lWlll", "lllll", ".lll."],
        "stamp": ["rrrrrr", "rWWWWr", "rWrrWr", "rWWWWr", "rrrrrr"],
        "sun": ["o.o.o", ".ooo.", "ooooo", ".ooo.", "o.o.o"],
        "moon": [".yyy", "yy..", "y...", "yy..", ".yyy"],
        "mug": ["rrrrr..", "rrrrrr.", "rrrrr.r", "rrrrr.r", "rrrrrr.", ".rrr..."],
        "doc": ["sssss", "sWWWs", "sWsWs", "sWWWs", "sWsWs", "sWWWs", "sssss"]
    ]

    private static let backgroundFX: Set<String> = [
        "blast", "alarm", "lock", "focusLines", "burst", "impact", "ripple", "orbit"
    ]

    private static func computeBands(bodyHex: String) -> [RGBA] {
        let lower = bodyHex.lowercased()
        if lower == "#262843" { return defaultBands }
        let base = RGBA.fromHex(bodyHex)
        let top = RGBA.mix(base, RGBA(r: 255, g: 255, b: 255, a: 255), 0.22)
        let bottom = RGBA.mix(base, RGBA(r: 0, g: 0, b: 0, a: 255), 0.50)
        return (0..<8).map { i in RGBA.mix(top, bottom, Double(i) / 7.0) }
    }

    private static func sampleAurora(_ t: Double) -> RGBA {
        let c = max(0, min(1, t))
        if c < 0.5 {
            return RGBA.mix(auroraStops[0], auroraStops[1], c * 2.0)
        }
        return RGBA.mix(auroraStops[1], auroraStops[2], (c - 0.5) * 2.0)
    }

    private static func pseudoRand(_ seed: Double) -> Double {
        let v = sin(seed * 127.1 + 311.7) * 43758.5453
        return v - floor(v)
    }

    private static func easeOutQuad(_ t: Double) -> Double {
        let c = max(0, min(1, t))
        return 1.0 - (1.0 - c) * (1.0 - c)
    }

    private static func resolveArmPair(_ mode: String, tick: Int) -> (String, String) {
        let alt = ((tick >> 1) & 1) == 1
        switch mode {
        case "out": return ("out", "out")
        case "up": return ("up", "up")
        case "wave": return ("down", alt ? "up" : "out")
        case "flail": return alt ? ("up", "out") : ("out", "up")
        case "hold": return ("down", "out")
        case "point": return ("down", "up")
        case "cheer": return alt ? ("up", "up") : ("out", "out")
        case "swing": return alt ? ("out", "down") : ("down", "out")
        default: return ("down", "down")
        }
    }

    /// Maps user `LumiLook` eye shape + tilt + lid + brow to exact 5x3 eye key (`eU`).
    public static func defaultEyeKey(
        shape: LumiEyeShape,
        tilt: Double,
        lid: Double,
        brow: Double,
        size: Double
    ) -> String {
        if lid > 0.55 { return "half" }
        switch shape {
        case .soft: return "soft"
        case .round: return "ring"
        case .dot: return "tiny"
        case .star: return "sparkle"
        case .spirit:
            if brow >= 6 { return "worried" }
            if brow <= -6 { return "angry" }
            if size >= 1.35 { return "soft" }
            if size <= 0.75 { return "tiny" }
            let effective = tilt - brow * 2.1
            if effective < 4 { return "flat" }
            if effective >= 26 { return "steep" }
            return "sharp"
        }
    }

    private static func shiftPupils(_ sprite: [String], lookX: Double, lookY: Double) -> [String] {
        let rx = max(-1, min(1, Int(lookX.rounded())))
        let ry = max(-1, min(1, Int(lookY.rounded())))
        guard rx != 0 || ry != 0 else { return sprite }
        var grid = sprite.map { Array($0).map { $0 == "n" ? Character("W") : $0 } }
        for (rowIdx, row) in sprite.enumerated() {
            let chars = Array(row)
            for (colIdx, ch) in chars.enumerated() where ch == "n" {
                let nc = max(0, min(chars.count - 1, colIdx + rx))
                let nr = max(0, min(sprite.count - 1, rowIdx + ry))
                if grid[nr][nc] == "." {
                    grid[rowIdx][colIdx] = "n"
                } else {
                    grid[nr][nc] = "n"
                }
            }
        }
        return grid.map { String($0) }
    }

    /// Renders a razor-sharp 40 x 36 RGBA `CGImage` for nearest-neighbor Retina display.
    public static func renderCGImage(state: LumiRenderInput) -> CGImage? {
        let key = cacheKey(for: state)
        cacheLock.lock()
        if let cached = imageCache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        var buffer = [UInt8](repeating: 0, count: gridWidth * gridHeight * 4)

        func putPixel(_ gx: Int, _ gy: Int, _ color: RGBA) {
            let px = gx - gridOriginX
            let py = gy - gridOriginY
            guard px >= 0, py >= 0, px < gridWidth, py < gridHeight, color.a > 0 else { return }
            let idx = (py * gridWidth + px) * 4
            if color.a == 255 {
                buffer[idx] = color.r
                buffer[idx + 1] = color.g
                buffer[idx + 2] = color.b
                buffer[idx + 3] = 255
            } else {
                // Standard src-over alpha blending (premultiplied-compatible)
                let srcA = Double(color.a) / 255.0
                let dstA = Double(buffer[idx + 3]) / 255.0
                let outA = srcA + dstA * (1.0 - srcA)
                guard outA > 0.001 else { return }
                let r = (Double(color.r) * srcA + Double(buffer[idx]) * dstA * (1.0 - srcA)) / outA
                let g = (Double(color.g) * srcA + Double(buffer[idx + 1]) * dstA * (1.0 - srcA)) / outA
                let b = (Double(color.b) * srcA + Double(buffer[idx + 2]) * dstA * (1.0 - srcA)) / outA
                buffer[idx] = UInt8(max(0, min(255, Int(r.rounded()))))
                buffer[idx + 1] = UInt8(max(0, min(255, Int(g.rounded()))))
                buffer[idx + 2] = UInt8(max(0, min(255, Int(b.rounded()))))
                buffer[idx + 3] = UInt8(max(0, min(255, Int((outA * 255.0).rounded()))))
            }
        }

        func drawSprite(
            _ sprite: [String],
            x: Int,
            y: Int,
            overridePalette: [Character: RGBA] = [:],
            mirror: Bool = false,
            plot: (Int, Int, RGBA) -> Void
        ) {
            for (rowIdx, row) in sprite.enumerated() {
                let chars = mirror ? Array(row.reversed()) : Array(row)
                for (colIdx, ch) in chars.enumerated() where ch != "." && ch != " " {
                    if let color = overridePalette[ch] ?? paletteHB[ch] {
                        plot(x + colIdx, y + rowIdx, color)
                    }
                }
            }
        }

        func drawLine(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ color: RGBA) {
            let steps = max(abs(x1 - x0), abs(y1 - y0))
            let n = max(1, Int(ceil(steps)))
            for s in 0...n {
                let t = Double(s) / Double(n)
                putPixel(Int((x0 + (x1 - x0) * t).rounded()), Int((y0 + (y1 - y0) * t).rounded()), color)
            }
        }

        func drawRing(_ cx: Double, _ cy: Double, _ radius: Double, _ color: RGBA, step: Double = 0.12) {
            var a = 0.0
            while a < Double.pi * 2.0 {
                putPixel(Int((cx + cos(a) * radius).rounded()), Int((cy + sin(a) * radius * 0.92).rounded()), color)
                a += step
            }
        }

        let tintColor = RGBA.fromHex(state.tintHex)

        func drawFX(_ fxName: String) {
            let t = state.elapsedSeconds
            func spriteFX(_ key: String, _ x: Double, _ y: Double, mirror: Bool = false) {
                guard let sp = fxSpritesNV[key] else { return }
                drawSprite(sp, x: Int(x.rounded()), y: Int(y.rounded()), mirror: mirror, plot: putPixel)
            }
            func sideProp(_ key: String, yOffset: Double = 0) {
                spriteFX(key, 19, -1 + yOffset + sin(t * 3.0) * 0.8)
            }
            func confetti(count: Int, spread: Double, dur: Double) {
                for a in 0..<count {
                    let e = (t - pseudoRand(Double(a) + 90) * 0.18) / dur
                    if e < 0 || e >= 1 { continue }
                    let ang = pseudoRand(Double(a) + 1) * Double.pi * 2.0
                    let spd = (22.0 + pseudoRand(Double(a) + 40) * 30.0) * spread / 4.0
                    let ease = easeOutQuad(e / 0.45)
                    let lx = cos(ang) * spd * 1.55 * ease * (1.0 + max(0, e - 0.45) * 0.2)
                    let ly = (sin(ang) * spd * 0.62 - 2.0) * ease + max(0, e - 0.45) * 7.0 * spread
                    let col = confettiPalette[a % confettiPalette.count]
                    putPixel(Int((8.0 + lx).rounded()), Int((7.0 + ly).rounded()), col)
                    if a % 3 != 0 {
                        putPixel(Int((9.0 + lx).rounded()), Int((7.0 + ly).rounded()), col)
                    }
                }
            }

            switch fxName {
            case "confetti":
                confetti(count: 26, spread: 1.0, dur: 1.5)
            case "confettiSmall":
                confetti(count: 12, spread: 0.55, dur: 1.2)
            case "sparks":
                let pts = [(-2, 1), (18, 2), (8, -4), (16, 14), (-1, 13)]
                for (idx, pt) in pts.enumerated() where sin(t * 3.0 + Double(idx) * 1.7) > 0.15 {
                    spriteFX("plus", Double(pt.0), Double(pt.1))
                }
            case "stars":
                let pts = [(-2, 2), (18, 0), (16, 13)]
                for (idx, pt) in pts.enumerated() where sin(t * 2.4 + Double(idx) * 2.2) > -0.3 {
                    spriteFX("plus", Double(pt.0), Double(pt.1) + sin(t * Double(2 + idx)))
                }
            case "hearts":
                let pts: [(Double, Double)] = [(2, 0), (12, 0.35), (7, 0.7), (-3, 1.05), (18, 1.3)]
                for (idx, pt) in pts.enumerated() {
                    let phase = ((t - pt.1).truncatingRemainder(dividingBy: 2.4) + 2.4).truncatingRemainder(dividingBy: 2.4)
                    if t > pt.1 && phase < 2.0 {
                        spriteFX("heart", pt.0, 7.0 - phase * 6.0 + Double((idx % 2) * 2))
                    }
                }
            case "alarm":
                for e in 0..<2 {
                    let phase = (t * 1.6 + Double(e) * 0.5).truncatingRemainder(dividingBy: 1.0)
                    drawRing(8, 8, 10 + phase * 4, tintColor.withAlpha(0.9 - phase * 0.8), step: 0.1)
                }
            case "zzz":
                let phase = t.truncatingRemainder(dividingBy: 2.6) / 2.6
                spriteFX("z", 17, 3 - phase * 4)
                if phase > 0.3 {
                    spriteFX("Z", 20, -2 - phase * 3)
                }
            case "sweat":
                spriteFX("drop", 15, 1 + (t * 2).truncatingRemainder(dividingBy: 3))
            case "tear":
                spriteFX("drop", 3, 10 + (t * 4).truncatingRemainder(dividingBy: 5))
            case "qmark":
                spriteFX("qmark", 15, -7 + sin(t * 3.0) * 0.8)
            case "exclaim":
                spriteFX("exclaim", 16, -6 + abs(sin(t * 5.0)))
            case "check":
                sideProp("check")
            case "notes":
                for e in 0..<3 {
                    let phase = (t * 0.45 + Double(e) / 3.0).truncatingRemainder(dividingBy: 1.0)
                    if phase < 0.9 {
                        spriteFX("note", 18 + Double(e) * 2 + sin(phase * 9 + Double(e)) * 1.5, 8 - phase * 14)
                    }
                }
            case "rain":
                let col = RGBA.fromHex("#7fa0ff")
                for e in 0..<9 {
                    let ry = (t * 12 + Double(e) * 7).truncatingRemainder(dividingBy: 22) - 5
                    let rx = -3 + Double(e) * 2.6 + ry * 0.12
                    putPixel(Int(rx.rounded()), Int(ry.rounded()), col)
                    putPixel(Int(rx.rounded()), Int((ry + 1).rounded()), col)
                }
            case "calendar":
                sideProp("calendar")
            case "bulb":
                spriteFX("bulb", 17, -8 + sin(t * 3.0) * 0.6)
                if sin(t * 6.0) > 0 {
                    let glowCol = RGBA.fromHex("#ffd166")
                    for pt in [(16, -9), (23, -9), (15, -5), (24, -5)] {
                        putPixel(pt.0, pt.1, glowCol)
                    }
                }
            case "glasses":
                let frameCol = RGBA.fromHex("#15172b")
                let glint = RGBA.fromHex("#ffffff")
                for ox in [1, 8] {
                    for x in 0..<7 {
                        for y in 0..<5 where x == 0 || x == 6 || y == 0 || y == 4 {
                            putPixel(ox + x, 5 + y, frameCol)
                        }
                    }
                }
                putPixel(2, 6, glint)
                putPixel(9, 6, glint)
            case "lock":
                spriteFX("lock", -6, 2)
            case "stamp":
                sideProp("stamp")
            case "trophy":
                sideProp("trophy")
            case "shine":
                let shineSprite = [".W.", "WWW", ".W."]
                for (idx, pt) in [(3, 3), (12, 5)].enumerated() where sin(t * 3.0 + Double(idx) * 2.0) > 0 {
                    drawSprite(shineSprite, x: pt.0, y: pt.1, plot: putPixel)
                }
            case "burst", "impact":
                let baseCol = RGBA.fromHex(fxName == "burst" ? "#ffd166" : "#ffffff")
                let altCol = RGBA.mix(baseCol, RGBA.fromHex("#ff8a5c"), 0.5)
                let mult = fxName == "burst" ? (1.0 + 0.25 * sin(t * 8.0)) : 1.0
                for n in 0..<12 {
                    let ang = Double(n) * Double.pi / 6.0
                    let r0 = 10.5
                    let r1 = (fxName == "burst" ? 13.5 : 14.5) * mult
                    drawLine(8 + cos(ang) * r0, 8 + sin(ang) * r0, 8 + cos(ang) * r1, 8 + sin(ang) * r1, n % 2 != 0 ? baseCol : altCol)
                }
            case "firework":
                let centers = [(-2.0, -4.0), (18.0, -3.0), (8.0, -9.0)]
                for e in 0..<3 {
                    let phase = ((t - Double(e) * 0.45).truncatingRemainder(dividingBy: 2.2) + 2.2).truncatingRemainder(dividingBy: 2.2)
                    if phase > 1.2 { continue }
                    let c = centers[e]
                    let dist = easeOutQuad(phase / 1.2) * 4.5
                    for n in 0..<10 {
                        let ang = Double(n) * Double.pi / 5.0 + Double(e)
                        putPixel(
                            Int((c.0 + cos(ang) * dist).rounded()),
                            Int((c.1 + sin(ang) * dist + phase * 1.5).rounded()),
                            confettiPalette[(n + e) % confettiPalette.count]
                        )
                    }
                }
            case "handChin":
                if t >= 0.35 {
                    let ease = easeOutQuad((t - 0.35) / 0.5)
                    let bob = sin(t * 2.4) > 0.8 ? 1.0 : 0.0
                    spriteFX("hand", 7, 17 - ease * 5 - bob)
                }
            case "handWave":
                spriteFX("hand", 18 + sin(t * 7.0), 6)
            case "handsUp":
                let bob = sin(t * 5.0)
                spriteFX("hand", -5, 1 + bob)
                spriteFX("hand", 17, 1 - bob)
            case "firefly":
                let col = RGBA.fromHex("#ffe58a")
                for e in 0..<6 where sin(t * 2.0 + Double(e) * 1.9) > -0.2 {
                    let fx = 8 + cos(t * 0.7 + Double(e) * 1.2) * Double(11 + e)
                    let fy = 6 + sin(t * 0.9 + Double(e) * 2.1) * 8.0
                    putPixel(Int(fx.rounded()), Int(fy.rounded()), col)
                }
            case "blast":
                let rad = 10.0 + 2.5 * abs(sin(t * 5.0))
                for y in -6..<23 {
                    for x in -6..<23 {
                        let d = hypot(Double(x) + 0.5 - 8.0, Double(y) + 0.5 - 8.0) / rad
                        if d > 1.05 { continue }
                        let n = d + (pseudoRand(Double(x * 31 + y * 17) + floor(t * 8.0)) - 0.5) * 0.25
                        let colHex = n < 0.55 ? "#ffd166" : (n < 0.85 ? "#ff8a3c" : "#e8505b")
                        putPixel(x, y, RGBA.fromHex(colHex))
                    }
                }
            default:
                break
            }
        }

        // 1. Pill-mode ambient pixel halo (fV)
        if !state.body && state.halo > 0.05 {
            for py in 1...14 {
                for px in -6...22 {
                    let s = hypot((Double(px) + 0.5 - 8.0) / 13.0, (Double(py) + 0.5 - 7.5) / 5.0)
                    if s < 0.6 {
                        putPixel(px, py, tintColor.withAlpha(0.1 * state.halo + 0.04))
                    } else if s < 1.0 && state.halo > 0.3 {
                        putPixel(px, py, tintColor.withAlpha(0.05 * state.halo))
                    }
                }
            }
        }

        // 2. Background FX (kV)
        for fxName in state.fxList where backgroundFX.contains(fxName) {
            drawFX(fxName)
        }

        // 3. Orb & Coordinate Transform (rV)
        let liftOffset = -Int(state.lift.rounded())
        let cx = 8.0 + state.dx
        let cy = 8.0 + state.sink
        let r = 8.0
        let radTilt = state.tilt * Double.pi / 180.0
        let cosT = cos(radTilt)
        let sinT = sin(radTilt)

        func orbAt(_ ox: Double, _ oy: Double) -> (Double, Double) {
            (cx + ox * cosT - oy * sinT, cy + ox * sinT + oy * cosT)
        }

        func inOrbMask(_ x: Int, _ y: Int) -> Bool {
            let nx = (Double(x) + 0.5 - cx) / r
            let ny = (Double(y) + 0.5 - cy) / r
            return (nx * nx + ny * ny) <= 1.0
        }

        func plotLifted(_ x: Int, _ y: Int, _ color: RGBA) {
            putPixel(x, y + liftOffset, color)
        }

        let inkColor = RGBA.fromHex(state.inkHex)

        func drawFace(clipToOrb: Bool) {
            let eyePal: [Character: RGBA] = ["w": inkColor]

            func drawFaceSprite(_ sprite: [String], ox: Double, oy: Double, mirror: Bool, shiftPupil: Bool) {
                let (ax, ay) = orbAt(ox, oy)
                let sx = ax + 0.5 + state.fx
                let sy = ay + 0.5 + state.fy
                let sp = shiftPupil ? shiftPupils(sprite, lookX: state.lookX, lookY: state.lookY) : sprite
                let dx = Int((sx - Double(sp[0].count) / 2.0).rounded())
                let dy = Int((sy - Double(sp.count) / 2.0).rounded())
                drawSprite(sp, x: dx, y: dy, overridePalette: eyePal, mirror: mirror) { x, y, col in
                    if !clipToOrb || inOrbMask(x, y) {
                        plotLifted(x, y, col)
                    }
                }
            }

            if let eyeL = state.eyeL, let sp = eyesXB[eyeL] {
                drawFaceSprite(sp, ox: -4.0 - state.gap / 2.0, oy: -1.0, mirror: false, shiftPupil: pupilShiftEyes.contains(eyeL))
            }
            if let eyeR = state.eyeR, let sp = eyesXB[eyeR] {
                drawFaceSprite(sp, ox: 3.0 + state.gap / 2.0, oy: -1.0, mirror: true, shiftPupil: pupilShiftEyes.contains(eyeR))
            }
            if state.body && state.mouth != "none", let msp = mouthsZB[state.mouth] {
                drawFaceSprite(msp, ox: -0.5, oy: 2.5, mirror: false, shiftPupil: false)
            }
            if state.body && state.blush {
                let blushKey = state.blushHard ? "pp" : "kk"
                let blushPal: [Character: RGBA] = [
                    "k": RGBA.fromHex("#ff8fb0"),
                    "p": RGBA.fromHex("#ff6f9f")
                ]
                for side in [-1.0, 1.0] {
                    let (ax, ay) = orbAt(side * 6.0 - 0.5, 1.0)
                    let bx = Int((ax + 0.5 + state.fx - 1.0).rounded())
                    let by = Int((ay + 0.5 + state.fy - 0.5).rounded())
                    drawSprite([blushKey], x: bx, y: by, overridePalette: blushPal) { x, y, col in
                        if !clipToOrb || inOrbMask(x, y) {
                            plotLifted(x, y, col)
                        }
                    }
                }
            }
        }

        if !state.body {
            // Pill mode: crisp pixel eyes only (no body orb, no mouth, no limbs)
            drawFace(clipToOrb: false)
        } else {
            let bands = computeBands(bodyHex: state.bodyHex)
            let limbPal: [Character: RGBA] = [
                "a": bands[3],
                "F": RGBA.mix(bands[4], RGBA.fromHex("#7a8ee0"), 0.24),
                "f": bands[5]
            ]

            // Ground shadow (uV)
            let shadowHalfW = max(0.0, 6.5 - state.lift * 1.1)
            if shadowHalfW >= 1.5 {
                let shadowAlphaScale = max(0.0, 1.0 - state.lift / 6.0)
                let startX = Int(ceil(cx - shadowHalfW))
                let endX = Int(floor(cx + shadowHalfW))
                if startX <= endX {
                    for sx in startX...endX {
                        let o = abs(Double(sx) + 0.5 - cx) / shadowHalfW
                        let sCol = sampleAurora((Double(sx) + 0.5 - cx) / (shadowHalfW * 2.0) + 0.5)
                        let alpha = (o < 0.55 ? 0.20 : 0.09) * shadowAlphaScale
                        putPixel(sx, 18, sCol.withAlpha(alpha))
                    }
                }
            }

            let stance = feetStances[state.feet] ?? feetStances["stand"]!
            let centerInt = Int(cx.rounded())
            let drawFeet = {
                drawSprite(footSprite, x: centerInt + stance.lx, y: stance.ly, overridePalette: limbPal, mirror: false, plot: plotLifted)
                drawSprite(footSprite, x: centerInt + stance.rx, y: stance.ry, overridePalette: limbPal, mirror: true, plot: plotLifted)
            }

            if !stance.front {
                drawFeet()
            }

            // Arms (QB)
            let (armLKey, armRKey) = resolveArmPair(state.arms, tick: state.tick)
            let (alx, aly) = orbAt(-9.0, 2.0)
            let (arx, ary) = orbAt(9.0, 2.0)
            if let armL = armsQB[armLKey] {
                drawSprite(armL, x: Int((alx - 1.0).rounded()), y: Int((aly - 2.0).rounded()), overridePalette: limbPal, mirror: false, plot: plotLifted)
            }
            if let armR = armsQB[armRKey] {
                drawSprite(armR, x: Int((arx - 1.0).rounded()), y: Int((ary - 2.0).rounded()), overridePalette: limbPal, mirror: true, plot: plotLifted)
            }

            // Body orb with 8-band shading, rim highlight, aurora glow, and specular arc (iV)
            let glowClamped = max(0.3, min(1.8, state.glow))
            let auroraThreshold = 0.22 / glowClamped
            let shimmer = ((state.tick >> 3) & 1) == 1
            let white = RGBA(r: 255, g: 255, b: 255, a: 255)
            let specArc = RGBA.fromHex("#eef2ff")

            let minY = Int(floor(cy - r)) - 1
            let maxY = Int(ceil(cy + r))
            let minX = Int(floor(cx - r)) - 1
            let maxX = Int(ceil(cx + r))

            for py in minY...maxY {
                for px in minX...maxX {
                    guard inOrbMask(px, py) else { continue }
                    let f = (Double(px) + 0.5 - cx) / r
                    let p = (Double(py) + 0.5 - cy) / r
                    let m = hypot(f, p)
                    let h = f * cosT + p * sinT
                    let g = -f * sinT + p * cosT
                    let bandIdx = max(0, min(7, Int(floor((g + 1.0) / 2.0 * 8.0))))
                    let baseBand = bands[bandIdx]
                    var col = baseBand

                    // Outer rim highlight
                    if !(inOrbMask(px - 1, py) && inOrbMask(px + 1, py) && inOrbMask(px, py - 1) && inOrbMask(px, py + 1)) {
                        col = RGBA.mix(col, white, g < 0.1 ? 0.30 : 0.18)
                    }

                    // Lower aurora glow
                    let ay = max(0.0, min(1.0, (m - 0.38) / 0.6)) * max(0.0, min(1.0, (g - 0.02) / 0.55))
                    if ay > auroraThreshold {
                        let aur = sampleAurora(max(0.0, min(1.0, (h + 1.0) / 2.0)))
                        let mixAmt = ay > 0.72 ? (shimmer ? 0.02 : 0.12) : (ay > 0.48 ? 0.42 : 0.70)
                        col = RGBA.mix(aur, baseBand, mixAmt)
                    }

                    // Specular top-left arc
                    let angle = atan2(p, f)
                    if m > 0.74 && m < 0.92 && angle > -2.35 && angle < -1.45 {
                        col = specArc
                    }

                    plotLifted(px, py, col)
                }
            }

            if stance.front {
                drawFeet()
            }

            // Face clipped to orb
            drawFace(clipToOrb: true)
        }

        // 4. Foreground FX
        for fxName in state.fxList where !backgroundFX.contains(fxName) {
            drawFX(fxName)
        }

        // Build 40 x 36 RGBA CGImage
        let data = Data(buffer)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        guard let image = CGImage(
            width: gridWidth,
            height: gridHeight,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: gridWidth * 4,
            space: deviceRGBColorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ) else {
            return nil
        }

        cacheLock.lock()
        if imageCache.count >= maxCacheEntries {
            imageCache.removeAll(keepingCapacity: true)
        }
        imageCache[key] = image
        cacheLock.unlock()
        return image
    }
}

// MARK: - Battery-Safe 12.5 FPS Mascot Playback Controller

/// Drives storyboard moods and full-body acts at exact native 12.5 FPS (80 ms) ONLY
/// while `isVisible == true` AND in an active animated state (`mood != .idle || act != nil`).
/// Stops its timer immediately on `.idle` or when hidden — zero idle render loop.
@MainActor
@Observable
public final class LumiMascotPlaybackController {
    public private(set) var isVisible: Bool = false
    public private(set) var mood: LumiMascotMood = .idle
    public private(set) var act: LumiMascotAct? = nil
    public var isCalm: Bool = false
    public private(set) var elapsedSeconds: Double = 0
    public private(set) var tickCount: Int = 0
    public private(set) var frameVersion: Int = 0

    private var animationTimer: Timer?
    private var autoResetWorkItem: DispatchWorkItem?
    private var startTime: Date = Date()

    public init(isCalm: Bool = false) {
        self.isCalm = isCalm
    }

    public var shouldAnimate: Bool {
        isVisible && (mood != .idle || act != nil)
    }

    /// Exposed for unit tests to verify the timer is nil whenever idle or hidden.
    public var hasActiveAnimationTimer: Bool {
        animationTimer != nil
    }

    public func setVisible(_ visible: Bool) {
        guard isVisible != visible else { return }
        isVisible = visible
        reconcileTimer()
    }

    public func play(mood newMood: LumiMascotMood, autoResetAfter: TimeInterval? = nil) {
        autoResetWorkItem?.cancel()
        autoResetWorkItem = nil

        mood = newMood
        act = nil
        elapsedSeconds = 0
        tickCount = 0
        startTime = Date()
        frameVersion &+= 1
        reconcileTimer()

        if newMood != .idle, let duration = autoResetAfter, duration > 0 {
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    self?.stopToIdle()
                }
            }
            autoResetWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }

    public func play(act newAct: LumiMascotAct) {
        autoResetWorkItem?.cancel()
        autoResetWorkItem = nil

        mood = .idle
        act = newAct
        elapsedSeconds = 0
        tickCount = 0
        startTime = Date()
        frameVersion &+= 1
        reconcileTimer()

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.stopToIdle()
            }
        }
        autoResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + newAct.durationSeconds, execute: work)
    }

    public func stopToIdle() {
        autoResetWorkItem?.cancel()
        autoResetWorkItem = nil
        mood = .idle
        act = nil
        elapsedSeconds = 0
        tickCount = 0
        frameVersion &+= 1
        reconcileTimer()
    }

    private func reconcileTimer() {
        if shouldAnimate {
            guard animationTimer == nil else { return }
            let timer = Timer(timeInterval: LumiPixelRenderer.nativeFrameInterval, repeats: true) { [weak self] timer in
                Task { @MainActor [weak self] in
                    guard let self else {
                        timer.invalidate()
                        return
                    }
                    self.advanceFrame()
                }
            }
            timer.tolerance = 0.015
            RunLoop.main.add(timer, forMode: .common)
            animationTimer = timer
        } else {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    private func advanceFrame() {
        guard shouldAnimate else {
            reconcileTimer()
            return
        }
        tickCount += 1
        elapsedSeconds = Date().timeIntervalSince(startTime)
        frameVersion &+= 1
    }

    /// Computes exact 1:1 `LumiRenderInput` for current mood/act/look/cursor state.
    public func renderInput(
        look: LumiLook,
        body: Bool,
        cursorOffset: CGPoint = .zero,
        idleEyeOverride: IdleEyeOverride = .none,
        isLightSurface: Bool = false,
        lightSurfaceInkHex: String = LumiPixelRenderer.lightSurfaceEyeInkHex
    ) -> LumiRenderInput {
        let ms = Int((elapsedSeconds * 1000.0).rounded())
        let pose: LumiPoseFrame
        if let activeAct = act {
            pose = evaluateAct(activeAct, ms: ms)
        } else {
            pose = evaluateMood(mood, ms: ms, isCalm: isCalm)
        }

        // Loop interpolation (HV in Lumi.app)
        let loopY = Self.sampleLoop(pose.loopY, dur: pose.loopDur, t: elapsedSeconds)
        let loopX = Self.sampleLoop(pose.loopX, dur: pose.loopDur, t: elapsedSeconds)
        let loopRot = Self.sampleLoop(pose.loopRot, dur: pose.loopDur, t: elapsedSeconds)

        let cursorScale: Double = look.follow == .off ? 0.0 : (look.follow == .stare ? 1.8 : 1.0) * (isCalm ? 0.5 : 1.0)
        let allowIdleOverride = (mood == .idle && act == nil)
        let hasCursorOffset = abs(cursorOffset.x) >= 0.01 || abs(cursorOffset.y) >= 0.01
        let idleGazeX = (allowIdleOverride && !hasCursorOffset) ? idleEyeOverride.gazeOffsetX : 0
        let idleGazeY = (allowIdleOverride && !hasCursorOffset) ? idleEyeOverride.gazeOffsetY : 0
        let gazeX = pose.gx + Double(cursorOffset.x) * cursorScale + loopX / 3.0 + (body ? idleGazeX : 0)
        let gazeY = pose.gy + Double(cursorOffset.y) * cursorScale * 0.7 + (body ? idleGazeY : 0)

        let baseEye = LumiPixelRenderer.defaultEyeKey(
            shape: look.shape,
            tilt: look.tilt,
            lid: pose.lid,
            brow: pose.brow,
            size: look.size
        )
        let idleEyeKey = allowIdleOverride ? idleEyeOverride.eyeKey : nil
        let eyeL = pose.eyeOverrideL ?? idleEyeKey ?? baseEye
        let eyeR = pose.eyeOverrideR ?? idleEyeKey ?? baseEye
        let effectiveLift = max(0, pose.lift - loopY * 0.3)
        let effectiveFeet = effectiveLift > 1.4 ? "up" : pose.feet

        let calmBlockedFX: Set<String> = ["confetti", "confettiSmall", "burst", "impact", "blast", "alarm", "firework", "focusLines", "lock"]
        let filteredFX = isCalm ? pose.fx.filter { !calmBlockedFX.contains($0) } : pose.fx

        let rawInkHex = pose.paintEyes ? pose.tintHex : look.colorHex
        let resolvedInkHex = LumiPixelRenderer.adaptiveEyeInkHex(
            rawHex: rawInkHex,
            body: body,
            isLightSurface: isLightSurface,
            lightSurfaceFallbackHex: lightSurfaceInkHex
        )
        let baseHalo = min(1.0, pose.glowBoost * 2.5 * look.glow)
        let resolvedHalo: Double = {
            guard !body, isLightSurface else { return baseHalo }
            let tintRGB = RGBColorComponents.fromHex(pose.tintHex, fallback: RGBColorComponents(r: 1, g: 1, b: 1))
            let tintChroma = max(tintRGB.r, tintRGB.g, tintRGB.b) - min(tintRGB.r, tintRGB.g, tintRGB.b)
            return tintChroma < 0.14 ? 0.0 : min(baseHalo, 0.35)
        }()
        let resolvedTintHex = (!body && isLightSurface)
            ? LumiPixelRenderer.adaptiveEyeInkHex(
                rawHex: pose.tintHex,
                body: false,
                isLightSurface: true,
                lightSurfaceFallbackHex: lightSurfaceInkHex
            )
            : pose.tintHex

        return LumiRenderInput(
            body: body,
            tilt: max(-35, min(35, pose.tilt + loopRot * 1.3)),
            lift: effectiveLift,
            sink: pose.sink,
            dx: pose.dx,
            fx: gazeX,
            fy: gazeY,
            gap: (pose.gap + look.gap) / 2.0,
            eyeL: eyeL,
            eyeR: eyeR,
            mouth: pose.mouth,
            blush: pose.blush,
            blushHard: false,
            arms: pose.arms,
            feet: effectiveFeet,
            bodyHex: look.bodyHex,
            inkHex: resolvedInkHex,
            glow: look.glow,
            halo: resolvedHalo,
            tintHex: resolvedTintHex,
            fxList: filteredFX,
            lookX: Double(cursorOffset.x) * cursorScale + idleGazeX,
            lookY: Double(cursorOffset.y) * cursorScale + idleGazeY,
            tick: tickCount,
            elapsedSeconds: elapsedSeconds
        )
    }

    private static func sampleLoop(_ values: [Double], dur: Double, t: Double) -> Double {
        guard !values.isEmpty, dur > 0 else { return 0 }
        if values.count == 1 { return values[0] }
        let phase = (t / dur).truncatingRemainder(dividingBy: 1.0) * Double(values.count - 1)
        let idx = min(values.count - 2, max(0, Int(floor(phase))))
        let frac = phase - Double(idx)
        let smooth = frac * frac * (3.0 - 2.0 * frac)
        return values[idx] + (values[idx + 1] - values[idx]) * smooth
    }

    // MARK: - Storyboard Evaluation (1:1 from IH)

    private func evaluateMood(_ mood: LumiMascotMood, ms: Int, isCalm: Bool) -> LumiPoseFrame {
        let effective = (isCalm && (mood == .due6h || mood == .due3h || mood == .due1h)) ? .due12h : mood
        var p = LumiPoseFrame()
        p.tintHex = effective.tintHex

        switch effective {
        case .idle:
            p.glowBoost = 0.18
            p.mouth = "tiny"

        case .hello:
            p.mouth = "tiny"
            p.glowBoost = 0.25
            if ms >= 250 { p.fx = ["sparks"]; p.glowBoost = 0.35 }
            if ms >= 700 { p.lift = 1.0; p.arms = "out"; p.feet = "spread"; p.glowBoost = 0.5 }
            if ms >= 1250 { p.gx = -2.0; p.fx = []; p.lift = 0; p.arms = "down"; p.feet = "stand" }
            if ms >= 1800 { p.gx = 2.0; p.gy = -0.5 }
            if ms >= 2350 { p.gx = 0; p.gy = 0; p.eyeOverrideL = "star4"; p.eyeOverrideR = "star4"; p.fx = ["sparks"]; p.glowBoost = 0.7 }
            if ms >= 2900 { p.eyeOverrideL = nil; p.eyeOverrideR = nil; p.gx = -1.5; p.gy = 1.0; p.mouth = "tiny"; p.fx = [] }
            if ms >= 3500 { p.gx = 0.8; p.gy = -0.3; p.eyeOverrideR = "happy" }
            if ms >= 3950 {
                p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"
                p.mouth = "grin"; p.arms = "wave"; p.feet = "spread"; p.tilt = 5
                p.fx = ["sparks", "handWave"]; p.glowBoost = 0.8
                p.loopY = [0, -3, 0]; p.loopRot = [-4, 4, -4]; p.loopDur = 0.5
            }
            if ms >= 4900 {
                p.eyeOverrideL = nil; p.eyeOverrideR = nil
                p.mouth = "smile"; p.arms = "down"; p.feet = "stand"; p.tilt = 0
                p.fx = []; p.loopDur = 0
            }

        case .delight:
            p.mouth = "smile"
            p.glowBoost = 0.4
            if ms >= 300 { p.lift = 0.8 }
            if ms >= 600 { p.lift = 0 }
            if ms >= 900 { p.lift = 0.8 }
            if ms >= 1200 { p.lift = 0 }
            if ms >= 1500 {
                p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"
                p.mouth = "grin"; p.arms = "cheer"; p.feet = "spread"
                p.fx = ["sparks"]; p.glowBoost = 0.8
                p.loopY = [0, -3, 0]; p.loopRot = [-5, 5, -5]; p.loopDur = 0.5
            }
            if ms >= 2600 {
                p.arms = "down"; p.feet = "stand"
                p.loopY = [0, -1.5, 0]; p.loopRot = []; p.loopDur = 1.8
            }

        case .sparkle:
            p.mouth = "grin"; p.glowBoost = 0.65
            if ms < 550 { p.lift = 1.0; p.arms = "out" }
            else if ms < 1100 { p.eyeOverrideL = "star4"; p.eyeOverrideR = "star4"; p.fx = ["burst", "sparks"]; p.arms = "cheer"; p.feet = "spread" }
            else { p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"; p.fx = ["sparks"]; p.arms = "down"; p.feet = "stand" }

        case .laughing:
            p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"
            p.mouth = "laugh"; p.arms = "flail"; p.feet = "spread"
            p.fx = ["sparks"]; p.loopY = [0, -2.5, 0]; p.loopRot = [-5, 5, -5]; p.loopDur = 0.45

        case .sleepy:
            p.eyeOverrideL = "closed"; p.eyeOverrideR = "closed"
            p.mouth = "tiny"; p.blush = false; p.glowBoost = 0.1
            p.sink = 2.6; p.feet = "flat"; p.tilt = -6; p.fx = ["zzz"]
            p.loopY = [0, 1.2, 0]; p.loopDur = 3.6

        case .wake:
            p.lift = 3; p.arms = "up"; p.feet = "up"; p.fx = ["exclaim", "sparks"]; p.glowBoost = 0.5
            if ms >= 220 { p.lift = 0; p.sink = 1.2; p.arms = "out"; p.feet = "spread" }
            if ms >= 450 { p.sink = 0; p.arms = "down"; p.feet = "stand"; p.gap = 2 }
            if ms >= 900 { p.tilt = -8; p.fx = ["sparks"] }
            if ms >= 1100 { p.tilt = 8 }
            if ms >= 1300 { p.tilt = 0 }
            if ms >= 1700 && ms < 1850 { p.eyeOverrideL = "dash"; p.eyeOverrideR = "dash" }

        case .focusStart:
            p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"; p.mouth = "flat"
            p.arms = "up"; p.feet = "tiptoe"; p.lift = 0.5; p.glowBoost = 0.4
            if ms >= 500 { p.eyeOverrideL = nil; p.eyeOverrideR = nil; p.arms = "out"; p.feet = "stand"; p.lift = 0; p.tilt = -9 }
            if ms >= 750 { p.tilt = 9 }
            if ms >= 1000 { p.tilt = 0; p.lid = 0.25; p.brow = -9; p.fx = ["lock"]; p.glowBoost = 0.6; p.arms = "down"; p.feet = "wide"; p.sink = 0.5 }

        case .focusDone:
            p.lid = 0.3; p.gy = 0.4; p.glowBoost = 0.4
            if ms >= 600 { p.lid = 0; p.lift = 4; p.arms = "up"; p.feet = "up"; p.fx = ["burst"] }
            if ms >= 850 { p.lift = 0; p.sink = 1.3; p.arms = "out"; p.feet = "spread"; p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"; p.mouth = "grin"; p.fx = ["burst", "confettiSmall", "sparks"]; p.glowBoost = 0.8 }
            if ms >= 1100 { p.sink = 0; p.arms = "cheer"; p.feet = "stand"; p.loopY = [0, -2.5, 0]; p.loopDur = 0.6 }

        case .due3d:
            p.mouth = "smile"; p.glowBoost = 0.3
            if ms >= 300 { p.fx = ["calendar"]; p.gx = 1.7; p.gy = -0.3 }
            if ms >= 800 { p.fx = ["calendar", "notes"]; p.lid = 0.35; p.sink = 0.8; p.loopY = [0, 1, 0]; p.loopDur = 2.6 }
            if ms >= 1500 && ms < 1750 { p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy" }

        case .due2d:
            p.lid = 0.35; p.sink = 0.8; p.mouth = "flat"; p.glowBoost = 0.35
            if ms >= 300 { p.fx = ["calendar"]; p.gx = 1.7 }
            if ms >= 800 { p.lid = 0; p.mouth = "o"; p.sink = 0.5; p.gap = 1.5; p.fx = ["calendar", "exclaim"] }
            if ms >= 1400 { p.mouth = "wavy"; p.brow = 12; p.sink = 0.1; p.fx = ["calendar"] }

        case .due24h:
            p.mouth = "smile"; p.sink = 0.3; p.glowBoost = 0.45
            if ms >= 300 { p.gx = 1.0; p.gy = -1.0 }
            if ms >= 650 { p.fx = ["bulb"]; p.mouth = "o"; p.gap = 1.5; p.glowBoost = 0.7; p.arms = "point"; p.tilt = 5 }
            if ms >= 1400 { p.fx = ["bulb", "sparks"]; p.mouth = "grin"; p.sink = 0; p.lift = 0.5; p.arms = "cheer"; p.feet = "spread"; p.tilt = 0 }
            if ms >= 1700 { p.arms = "down"; p.feet = "stand" }

        case .due12h:
            p.mouth = "smile"; p.glowBoost = 0.4
            if ms >= 650 { p.fx = ["glasses"]; p.lid = 0.12; p.brow = -10; p.mouth = "flat"; p.arms = "point"; p.feet = "spread" }
            if ms >= 1150 { p.arms = "down"; p.gy = 0.5 }
            if ms >= 1400 { p.gy = 0 }
            if ms >= 1500 { p.lid = 0.18; p.mouth = "smirk"; p.tilt = 2 }

        case .due6h:
            p.mouth = "flat"; p.glowBoost = 0.15
            if ms >= 450 { p.gx = 1.7; p.gy = -0.3 }
            if ms >= 900 { p.lid = 0.38; p.fx = ["handChin"]; p.arms = "hold"; p.tilt = -5 }
            if ms >= 1500 { p.gx = 1.8; p.gy = -0.5; p.tilt = -6; p.loopRot = [-1.2, 1.2, -1.2]; p.loopDur = 3.6 }

        case .due3h, .due1h:
            p.eyeOverrideL = "round"; p.eyeOverrideR = "round"
            p.mouth = (ms >= 500 && ms < 1100) ? "flat" : "wavy"
            p.gap = -0.5; p.glowBoost = 0.5; p.fx = ["sweat"]
            p.feet = "wide"; p.arms = "out"; p.sink = 0.5
            p.loopY = [0, 0, 0, 2, 0, 0]; p.loopDur = 2.4

        case .overdue:
            p.glowBoost = 0.3; p.gap = 2; p.fx = ["exclaim"]; p.lift = 1.5; p.arms = "up"; p.feet = "up"
            if ms >= 600 {
                p.brow = 15; p.eyeOverrideL = "sad"; p.eyeOverrideR = "sad"
                p.mouth = "frown"; p.blush = false; p.glowBoost = 0.2
                p.fx = ["rain"]; p.lift = 0; p.sink = 1.4; p.arms = "down"; p.feet = "together"; p.tilt = -4
            }

        case .submitted:
            p.mouth = "flat"; p.glowBoost = 0.25; p.gx = -0.3; p.gy = 0.7
            p.loopX = [-1.8, -0.4, -1.8]; p.loopDur = 0.1
            if ms >= 600 { p.loopDur = 0; p.gap = 4; p.glowBoost = 0.5 }
            if ms >= 850 { p.gap = -4; p.fx = ["impact", "confetti"]; p.glowBoost = 1.0; p.sink = 1.5; p.arms = "out"; p.feet = "spread" }
            if ms >= 1050 { p.gap = 2; p.sink = 0; p.lift = 6; p.arms = "up"; p.feet = "up" }
            if ms >= 1300 {
                p.mouth = "grin"; p.paintEyes = true; p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"
                p.fx = ["confetti", "stamp"]; p.lift = 0; p.arms = "cheer"; p.feet = "spread"
                p.loopY = [0, -3.5, 0]; p.loopRot = [-5, 5, -5]; p.loopDur = 0.55
            }
            if ms >= 2500 {
                p.loopY = [0, -1.5, 0]; p.loopRot = []; p.loopDur = 1.8
                p.fx = ["stamp", "sparks"]; p.glowBoost = 0.7; p.arms = "down"; p.feet = "stand"
            }

        case .graded:
            p.gy = -0.6; p.gx = 1.0; p.glowBoost = 0.3
            if ms >= 500 {
                p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"
                p.loopX = [-1.4, 1.4, -1.4]; p.loopDur = 0.07; p.fx = ["sparks"]
                p.feet = "together"; p.sink = 0.8; p.arms = "down"
            }
            if ms >= 1500 { p.loopDur = 0; p.sink = 0; p.lift = 0.8; p.feet = "tiptoe" }
            if ms >= 1750 {
                p.mouth = "grin"; p.paintEyes = true; p.eyeOverrideL = "star5"; p.eyeOverrideR = "star5"
                p.glowBoost = 1.0; p.fx = ["impact", "stars"]; p.lift = 4; p.arms = "cheer"; p.feet = "up"
            }
            if ms >= 2100 {
                p.fx = ["stars", "shine"]; p.lift = 0; p.feet = "spread"; p.arms = "cheer"
            }

        case .allClear:
            p.glowBoost = 0.35; p.gx = 1.0
            if ms >= 600 { p.gx = -1.0 }
            if ms >= 1200 { p.gx = 0; p.fx = ["sparks"] }
            if ms >= 1900 {
                p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"; p.mouth = "smile"
                p.fx = ["notes", "sparks"]; p.loopY = [0, -1.5, 0]; p.loopDur = 2.2
            }
        }
        return p
    }

    // MARK: - Full-Body Act Evaluation (1:1 from GH)

    private func evaluateAct(_ act: LumiMascotAct, ms: Int) -> LumiPoseFrame {
        var p = LumiPoseFrame()
        p.tintHex = "#8ab4ff"
        p.glowBoost = 0.35

        switch act {
        case .dance:
            p.fx = ["notes"]; p.mouth = "grin"; p.arms = "flail"
            if ms >= 120 && ms < 3200 {
                let step = (ms - 120) / 300
                let odd = step % 2 != 0
                p.tilt = odd ? 12 : -12
                p.lift = odd ? 0 : 1.2
                p.feet = odd ? "run2" : "run1"
                p.dx = odd ? 1 : -1
            } else if ms >= 3200 {
                p.tilt = 0; p.lift = 0; p.dx = 0; p.feet = "stand"; p.arms = "down"; p.mouth = "smile"; p.fx = []; p.blush = true
            }

        case .twirl:
            p.sink = 1.5; p.arms = "down"; p.feet = "spread"
            if ms >= 350 { p.sink = 0; p.lift = 5; p.tilt = 35; p.arms = "out"; p.feet = "up"; p.eyeOverrideL = "closed"; p.eyeOverrideR = "closed"; p.mouth = "grin" }
            if ms >= 500 { p.tilt = -35 }
            if ms >= 650 { p.tilt = 35 }
            if ms >= 800 { p.tilt = -20; p.lift = 4 }
            if ms >= 1000 { p.tilt = 0; p.lift = 0; p.sink = 1.2; p.feet = "spread"; p.arms = "out"; p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"; p.fx = ["sparks"] }
            if ms >= 1300 { p.sink = 0; p.feet = "stand"; p.arms = "down"; p.fx = [] }
            if ms >= 1700 { p.eyeOverrideL = nil; p.eyeOverrideR = nil; p.mouth = "tiny" }

        case .trip:
            if ms < 340 {
                let step = ms / 170 + 1
                p.dx = Double(min(2, step)); p.tilt = 7; p.arms = "swing"; p.feet = step % 2 != 0 ? "walk1" : "walk2"; p.gx = 1.5
            } else if ms < 560 {
                p.dx = 3; p.tilt = 30; p.sink = 0.5; p.arms = "up"; p.feet = "kick"; p.eyeOverrideL = "x"; p.eyeOverrideR = "x"; p.mouth = "o"
            } else if ms < 1940 {
                p.dx = 4; p.tilt = 35; p.sink = 2.6; p.arms = "out"; p.feet = "flat"; p.eyeOverrideL = "x"; p.eyeOverrideR = "x"; p.mouth = "wavy"; p.fx = ["sweat", "stars"]
            } else if ms < 2440 {
                p.dx = 4; p.tilt = 20; p.sink = 1.5; p.arms = "down"; p.feet = "spread"; p.eyeOverrideL = "sad"; p.eyeOverrideR = "sad"; p.mouth = "wavy"; p.fx = ["sweat"]
            } else if ms < 2940 {
                p.dx = 4; p.tilt = 0; p.sink = 0; p.feet = "stand"; p.arms = "down"; p.mouth = "awkward"; p.blush = true; p.gx = -2
            } else {
                let backStep = min(4, (ms - 2940) / 150 + 1)
                p.dx = Double(max(0, 4 - backStep)); p.tilt = backStep < 4 ? -7 : 0; p.arms = backStep < 4 ? "swing" : "down"; p.feet = backStep < 4 ? (backStep % 2 != 0 ? "walk1" : "walk2") : "stand"; p.mouth = backStep < 4 ? "awkward" : "tiny"
            }

        case .chase:
            p.fx = ["firefly"]; p.gx = 2; p.gy = -2; p.eyeOverrideL = "wide"; p.eyeOverrideR = "wide"
            if ms >= 500 && ms < 1300 {
                let step = min(4, (ms - 500) / 130 + 1)
                p.dx = Double(step); p.tilt = 7; p.arms = "swing"; p.feet = step % 2 != 0 ? "walk1" : "walk2"; p.gx = 1.5
            } else if ms >= 1300 && ms < 2410 {
                let step = min(7, (ms - 1300) / 130 + 1)
                p.dx = Double(4 - step); p.tilt = -7; p.arms = "swing"; p.feet = step % 2 != 0 ? "walk1" : "walk2"; p.gx = -1.5
            } else if ms >= 2410 && ms < 2710 {
                p.dx = -3; p.sink = 1.2; p.arms = "out"; p.feet = "spread"; p.gy = -2
            } else if ms >= 2710 && ms < 3110 {
                p.dx = -3; p.sink = 0; p.lift = 5; p.arms = "up"; p.feet = "up"; p.mouth = "o"; p.gy = -2
            } else if ms >= 3110 && ms < 3510 {
                p.dx = -3; p.lift = 0; p.sink = 1; p.arms = "down"; p.feet = "spread"; p.mouth = "pout"; p.eyeOverrideL = "sad"; p.eyeOverrideR = "sad"; p.gx = 0; p.gy = -3
            } else if ms >= 3510 {
                p.fx = []; p.eyeOverrideL = nil; p.eyeOverrideR = nil; p.mouth = "tiny"; p.gy = 0
                let step = min(3, max(0, (ms - 3810) / 170))
                p.dx = Double(-3 + step); p.feet = step < 3 ? (step % 2 != 0 ? "walk1" : "walk2") : "stand"; p.arms = step < 3 ? "swing" : "down"
            }

        case .nap:
            p.eyeOverrideL = "half"; p.eyeOverrideR = "half"; p.gy = 1; p.sink = 0.5
            if ms >= 700 && ms < 4600 {
                p.sink = 2.6; p.feet = "flat"; p.arms = "down"; p.eyeOverrideL = "closed"; p.eyeOverrideR = "closed"; p.mouth = "tiny"; p.tilt = -6; p.fx = ["zzz"]; p.gy = 0; p.blush = false
            } else if ms >= 4600 && ms < 4900 {
                p.sink = 0; p.lift = 2; p.tilt = 0; p.feet = "up"; p.arms = "up"; p.eyeOverrideL = "wide"; p.eyeOverrideR = "wide"; p.mouth = "o"; p.fx = ["exclaim"]
            } else if ms >= 4900 && ms < 5300 {
                p.lift = 0; p.feet = "spread"; p.arms = "out"; p.eyeOverrideL = "wide"; p.eyeOverrideR = "wide"; p.mouth = "o"
            } else if ms >= 5300 {
                p.feet = "stand"; p.arms = "down"; p.eyeOverrideL = nil; p.eyeOverrideR = nil; p.mouth = ms < 6000 ? "awkward" : "tiny"; p.gx = ms < 6000 ? -2 : 0; p.blush = true
            }

        case .cheer:
            p.arms = "cheer"; p.mouth = "laugh"; p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"; p.fx = ["confettiSmall"]
            if ms >= 100 && ms < 2200 {
                let step = (ms - 100) / 320
                p.lift = step % 2 != 0 ? 0 : 2
                p.feet = step % 2 != 0 ? "spread" : "up"
            } else if ms >= 2200 {
                p.lift = 0; p.feet = "stand"; p.arms = "down"; p.mouth = "smile"; p.eyeOverrideL = nil; p.eyeOverrideR = nil; p.fx = []
            }

        case .hop:
            p.sink = 1.5; p.arms = "out"; p.feet = "spread"; p.gy = 1
            if ms >= 380 { p.sink = 0; p.lift = 6; p.arms = "up"; p.feet = "up"; p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"; p.mouth = "grin"; p.gy = -1 }
            if ms >= 800 { p.lift = 0; p.sink = 1.5; p.arms = "out"; p.feet = "spread"; p.eyeOverrideL = nil; p.eyeOverrideR = nil; p.mouth = "tiny"; p.gy = 0; p.fx = ["sparks"] }
            if ms >= 1050 { p.sink = 0; p.lift = 0.8; p.arms = "down"; p.feet = "stand"; p.fx = [] }
            if ms >= 1300 { p.lift = 0 }

        case .wave:
            p.gx = 1; p.gy = -1; p.tilt = 6; p.eyeOverrideL = "wide"; p.eyeOverrideR = "wide"
            if ms >= 500 && ms < 2100 {
                p.arms = "wave"; p.mouth = "grin"; p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"; p.blush = true; p.lift = 0.5; p.gx = 0; p.gy = 0
            } else if ms >= 2100 {
                p.arms = "down"; p.mouth = "tiny"; p.eyeOverrideL = nil; p.eyeOverrideR = nil; p.lift = 0; p.tilt = 0
            }

        case .ponder:
            p.arms = "hold"; p.fx = ["handChin"]; p.gx = -2; p.gy = -2; p.eyeOverrideL = "flat"; p.eyeOverrideR = "flat"; p.mouth = "flat"; p.tilt = -5
            if ms >= 1500 { p.gx = 2; p.gy = -2.5 }
            if ms >= 2600 { p.tilt = 0; p.lift = 1.5; p.arms = "up"; p.feet = "up"; p.fx = ["bulb", "sparks"]; p.eyeOverrideL = "sparkle"; p.eyeOverrideR = "sparkle"; p.mouth = "o"; p.gx = 0; p.gy = -1 }
            if ms >= 3000 { p.lift = 0; p.feet = "stand"; p.arms = "point"; p.eyeOverrideL = "happy"; p.eyeOverrideR = "happy"; p.mouth = "grin"; p.gy = 0 }
            if ms >= 4000 { p.arms = "down"; p.fx = []; p.eyeOverrideL = nil; p.eyeOverrideR = nil; p.mouth = "tiny" }

        case .stretch:
            p.arms = "up"; p.feet = "tiptoe"; p.lift = 0.6; p.eyeOverrideL = "closed"; p.eyeOverrideR = "closed"; p.mouth = "o"; p.gy = -1
            if ms >= 1500 { p.arms = "down"; p.feet = "spread"; p.lift = 0; p.sink = 1.2; p.eyeOverrideL = "half"; p.eyeOverrideR = "half"; p.mouth = "tiny"; p.gy = 1 }
            if ms >= 2300 { p.sink = 0; p.tilt = -8; p.feet = "stand"; p.eyeOverrideL = nil; p.eyeOverrideR = nil; p.gy = 0 }
            if ms >= 2500 { p.tilt = 8 }
            if ms >= 2700 { p.tilt = -5 }
            if ms >= 2900 { p.tilt = 0; p.blush = true; p.fx = ["sparks"] }
            if ms >= 3300 { p.fx = [] }
        }
        return p
    }
}


// MARK: - Cursor Direction Bias & Sparse One-Shot Idle Eye Micro-Animation

public enum LumiCursorDirectionBias: String, Equatable, Sendable {
    case left
    case center
    case right

    public static func from(normalizedX: CGFloat, deadzone: CGFloat = 0.22) -> LumiCursorDirectionBias {
        if normalizedX < -deadzone { return .left }
        if normalizedX > deadzone { return .right }
        return .center
    }

    public var idleGazeOffset: CGPoint {
        switch self {
        case .left: return CGPoint(x: -1.6, y: 0)
        case .center: return .zero
        case .right: return CGPoint(x: 1.6, y: 0)
        }
    }
}

public enum IdleEyeMicroKind: String, CaseIterable, Equatable, Sendable {
    case blink
    case glanceLeft
    case glanceRight
    case glanceLeftThenRight
}

public struct IdleEyeOverride: Equatable, Sendable {
    public var eyeKey: String?
    public var gazeOffsetX: Double
    public var gazeOffsetY: Double

    public static let none = IdleEyeOverride(eyeKey: nil, gazeOffsetX: 0, gazeOffsetY: 0)

    public init(eyeKey: String? = nil, gazeOffsetX: Double = 0, gazeOffsetY: Double = 0) {
        self.eyeKey = eyeKey
        self.gazeOffsetX = gazeOffsetX
        self.gazeOffsetY = gazeOffsetY
    }
}

/// Strictly sparse one-shot idle eye micro-animator (1.8–3.6s random interval, one-shot DispatchWorkItem).
/// Zero repeating timers and zero idle render loops: every scheduled `DispatchWorkItem` is cancelled
/// immediately when a burst finishes, or when the Mac sleeps, locks, hides, or leaves idle.
@MainActor
@Observable
public final class LumiIdleEyeMicroAnimator {
    public static let initialMinInterval: TimeInterval = 1.5
    public static let initialMaxInterval: TimeInterval = 2.5
    public static let minInterval: TimeInterval = 1.8
    public static let maxInterval: TimeInterval = 3.6
    public static let minGlanceHoldDuration: TimeInterval = 0.55
    public static let maxGlanceHoldDuration: TimeInterval = 0.95
    public static let glanceAmplitudeX: Double = 3.0
    public static let blinkProbability: Double = 0.27

    public private(set) var currentOverride: IdleEyeOverride = .none
    public private(set) var frameVersion: Int = 0
    public private(set) var isPlayingBurst: Bool = false
    public private(set) var isSuspendedForSystemState: Bool = false
    public private(set) var lastTriggeredKind: IdleEyeMicroKind? = nil

    public var isBlinking: Bool {
        currentOverride.eyeKey == "half" || currentOverride.eyeKey == "closed"
    }

    public var microOffsetX: CGFloat {
        CGFloat(currentOverride.gazeOffsetX)
    }

    public var hasScheduledNextOneShot: Bool { nextOneShotWorkItem != nil }
    public var hasActiveFrameStep: Bool { frameStepWorkItem != nil }

    @ObservationIgnored private var isVisible: Bool = false
    @ObservationIgnored private var isIdle: Bool = true
    @ObservationIgnored private var isCalm: Bool = false
    @ObservationIgnored private var isCursorHovering: Bool = false
    @ObservationIgnored private var hasTriggeredInitialBurst: Bool = false
    @ObservationIgnored private var scheduleGeneration: UInt64 = 0

    @ObservationIgnored nonisolated(unsafe) private var nextOneShotWorkItem: DispatchWorkItem?
    @ObservationIgnored nonisolated(unsafe) private var frameStepWorkItem: DispatchWorkItem?

    @ObservationIgnored nonisolated(unsafe) private var sleepObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var lockObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var unlockObserver: NSObjectProtocol?

    @ObservationIgnored private let randomUnit: () -> Double

    public init(
        installSystemObservers: Bool = true,
        randomUnit: @escaping () -> Double = { Double.random(in: 0..<1) }
    ) {
        self.randomUnit = randomUnit
        if installSystemObservers {
            installObservers()
        }
    }

    deinit {
        nextOneShotWorkItem?.cancel()
        frameStepWorkItem?.cancel()
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let lockObserver {
            DistributedNotificationCenter.default().removeObserver(lockObserver)
        }
        if let unlockObserver {
            DistributedNotificationCenter.default().removeObserver(unlockObserver)
        }
    }

    public func updateState(
        isVisible: Bool,
        isIdle: Bool,
        isCalm: Bool,
        isCursorHovering: Bool
    ) {
        self.isVisible = isVisible
        self.isIdle = isIdle
        self.isCalm = isCalm
        self.isCursorHovering = isCursorHovering
        reconcileScheduling()
    }

    public func handleSystemSleepOrLock() {
        isSuspendedForSystemState = true
        stopAndCancelAll()
    }

    public func handleSystemWakeOrUnlock() {
        isSuspendedForSystemState = false
        reconcileScheduling()
    }

    public func stopAndCancelAll() {
        scheduleGeneration &+= 1
        nextOneShotWorkItem?.cancel()
        nextOneShotWorkItem = nil
        frameStepWorkItem?.cancel()
        frameStepWorkItem = nil
        hasTriggeredInitialBurst = false
        isPlayingBurst = false
        if currentOverride != .none {
            currentOverride = .none
            frameVersion &+= 1
        }
    }

    public static func pickKind(unit u: Double) -> IdleEyeMicroKind {
        let clamped = min(max(u, 0), 0.9999)
        if clamped < blinkProbability { return .blink }
        if clamped < 0.53 { return .glanceLeft }
        if clamped < 0.79 { return .glanceRight }
        return .glanceLeftThenRight
    }

    public static func pickInitialDelay(unit u: Double) -> TimeInterval {
        let clamped = min(max(u, 0), 0.9999)
        return initialMinInterval + clamped * (initialMaxInterval - initialMinInterval)
    }

    public static func pickDelay(unit u: Double) -> TimeInterval {
        let clamped = min(max(u, 0), 0.9999)
        return minInterval + clamped * (maxInterval - minInterval)
    }

    public static func frames(for kind: IdleEyeMicroKind, holdUnit u: Double) -> [(override: IdleEyeOverride, duration: TimeInterval)] {
        let clamped = min(max(u, 0), 0.9999)
        let hold = minGlanceHoldDuration + clamped * (maxGlanceHoldDuration - minGlanceHoldDuration)
        switch kind {
        case .blink:
            return [
                (IdleEyeOverride(eyeKey: "half", gazeOffsetX: 0, gazeOffsetY: 0), 0.045),
                (IdleEyeOverride(eyeKey: "closed", gazeOffsetX: 0, gazeOffsetY: 0), 0.085),
                (IdleEyeOverride(eyeKey: "half", gazeOffsetX: 0, gazeOffsetY: 0), 0.045)
            ]
        case .glanceLeft:
            return [
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: -1.6, gazeOffsetY: 0), 0.060),
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: -glanceAmplitudeX, gazeOffsetY: 0), hold),
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: -1.4, gazeOffsetY: 0), 0.060)
            ]
        case .glanceRight:
            return [
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: 1.6, gazeOffsetY: 0), 0.060),
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: glanceAmplitudeX, gazeOffsetY: 0), hold),
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: 1.4, gazeOffsetY: 0), 0.060)
            ]
        case .glanceLeftThenRight:
            let halfHoldLeft = max(0.28, hold * 0.46)
            let halfHoldRight = max(0.28, hold * 0.54)
            return [
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: -1.6, gazeOffsetY: 0), 0.055),
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: -glanceAmplitudeX, gazeOffsetY: 0), halfHoldLeft),
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: 0, gazeOffsetY: 0), 0.065),
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: glanceAmplitudeX, gazeOffsetY: 0), halfHoldRight),
                (IdleEyeOverride(eyeKey: nil, gazeOffsetX: 1.4, gazeOffsetY: 0), 0.055)
            ]
        }
    }

    public func triggerBurstNow(kind: IdleEyeMicroKind? = nil) {
        scheduleGeneration &+= 1
        let gen = scheduleGeneration
        nextOneShotWorkItem?.cancel()
        nextOneShotWorkItem = nil
        frameStepWorkItem?.cancel()
        frameStepWorkItem = nil

        let chosenKind = kind ?? pickKind()
        lastTriggeredKind = chosenKind
        hasTriggeredInitialBurst = true
        isPlayingBurst = true

        let burstFrames = Self.frames(for: chosenKind, holdUnit: randomUnit())
        playFrame(index: 0, frames: burstFrames, generation: gen)
    }

    private func playFrame(index: Int, frames: [(IdleEyeOverride, TimeInterval)], generation: UInt64) {
        guard scheduleGeneration == generation, canRunMicroAnimation, index < frames.count else {
            frameStepWorkItem = nil
            isPlayingBurst = false
            if currentOverride != .none {
                currentOverride = .none
                frameVersion &+= 1
            }
            reconcileScheduling()
            return
        }

        let (override, duration) = frames[index]
        currentOverride = override
        frameVersion &+= 1

        let nextWork = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.scheduleGeneration == generation else { return }
                self.playFrame(index: index + 1, frames: frames, generation: generation)
            }
        }
        frameStepWorkItem = nextWork
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: nextWork)
    }

    private var canRunMicroAnimation: Bool {
        isVisible && isIdle && !isCalm && !isCursorHovering && !isSuspendedForSystemState
    }

    private func reconcileScheduling() {
        guard canRunMicroAnimation else {
            stopAndCancelAll()
            return
        }
        guard !isPlayingBurst, nextOneShotWorkItem == nil else { return }

        let delay = hasTriggeredInitialBurst
            ? Self.pickDelay(unit: randomUnit())
            : Self.pickInitialDelay(unit: randomUnit())
        let gen = scheduleGeneration
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.scheduleGeneration == gen, self.canRunMicroAnimation else { return }
                self.nextOneShotWorkItem = nil
                self.triggerBurstNow()
            }
        }
        nextOneShotWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func pickKind() -> IdleEyeMicroKind {
        Self.pickKind(unit: randomUnit())
    }

    private func installObservers() {
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSleepOrLock()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWakeOrUnlock()
            }
        }

        lockObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSleepOrLock()
            }
        }

        unlockObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWakeOrUnlock()
            }
        }
    }
}
