import Foundation
import Observation

// MARK: - Appearance Enums

public enum ThemeMode: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case dark
    case light
    case glass
    case gradient
    case auto

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        case .glass: return "Glass"
        case .gradient: return "Gradient"
        case .auto: return "Auto"
        }
    }
}

public enum GlassTint: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case auto
    case dark
    case light

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public enum GlassColorMode: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case none
    case accent
    case custom

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public struct CustomGradientColors: Codable, Equatable, Sendable {
    public var base: String
    public var a: String
    public var b: String
    public var c: String

    public init(
        base: String = "#0a0d18",
        a: String = "#2563eb",
        b: String = "#7c3aed",
        c: String = "#b45309"
    ) {
        self.base = base
        self.a = a
        self.b = b
        self.c = c
    }

    public static let `default` = CustomGradientColors()
}

public enum GradientPreset: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case accent
    case cobalt
    case graphite
    case dusk
    case aurora
    case ember
    case custom

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }

    public var presetColors: CustomGradientColors? {
        switch self {
        case .cobalt:
            return CustomGradientColors(base: "#8d9fd2", a: "#0b45cf", b: "#d3d9ea", c: "#b4c0df")
        case .graphite:
            return CustomGradientColors(base: "#09090b", a: "#45454b", b: "#2a2a2f", c: "#77777f")
        case .dusk:
            return CustomGradientColors(base: "#15131f", a: "#34488f", b: "#7b3a6e", c: "#6e6122")
        case .aurora:
            return CustomGradientColors(base: "#06131a", a: "#0e9a78", b: "#2a5bd0", c: "#7c3aed")
        case .ember:
            return CustomGradientColors(base: "#170a0a", a: "#c2410c", b: "#9d174d", c: "#f59e0b")
        case .accent, .custom:
            return nil
        }
    }
}

// MARK: - Pill, Motion, Sound & Language Enums

public enum IdleContentMode: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case clock
    case lyrics
    case weather
    case deadline

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public enum EqualizerStyle: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case bars
    case wave
    case pulse

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public enum IslandAnimationStyle: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case bouncy
    case smooth
    case snappy

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }

    public var stiffness: Double {
        switch self {
        case .bouncy: return 380
        case .smooth: return 220
        case .snappy: return 620
        }
    }

    public var damping: Double {
        switch self {
        case .bouncy: return 28
        case .smooth: return 30
        case .snappy: return 42
        }
    }

    public var mass: Double {
        switch self {
        case .bouncy: return 0.9
        case .smooth: return 1.0
        case .snappy: return 0.8
        }
    }
}

public enum TabAnimationStyle: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case fade
    case slide
    case liquid
    case zoom
    case stack
    case flip
    case blur
    case rise
    case morph
    case elastic

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public enum SoundPack: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case mech
    case basic
    case bubble
    case press

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public enum AppLanguage: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case en
    case id

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .en: return "English"
        case .id: return "Bahasa Indonesia"
        }
    }

    public var locale: Locale {
        Locale(identifier: self == .id ? "id_ID" : "en_US")
    }
}

// MARK: - Lumi Character Customization

public enum LumiEyeShape: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case spirit
    case soft
    case round
    case dot
    case star

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public enum LumiEnergy: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case chill
    case normal
    case playful

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .chill: return "Chill"
        case .normal: return "Usual"
        case .playful: return "Playful"
        }
    }
}

public enum LumiCursorBehavior: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case glance
    case stare
    case off

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .glance: return "Glance"
        case .stare: return "Watch"
        case .off: return "Ignore"
        }
    }
}

public enum LumiPreset: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case classic
    case friendly
    case sparkly
    case sweet
    case sleepy

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public struct LumiLook: Codable, Equatable, Sendable {
    public var shape: LumiEyeShape
    public var colorHex: String
    public var bodyHex: String
    public var size: Double
    public var gap: Double
    public var tilt: Double
    public var glow: Double
    public var lively: LumiEnergy
    public var follow: LumiCursorBehavior
    public var wander: Bool
    public var sounds: Bool
    public var x: Double
    public var y: Double

    public init(
        shape: LumiEyeShape = .spirit,
        colorHex: String = "#ffffff",
        bodyHex: String = "#262843",
        size: Double = 1.0,
        gap: Double = 0.0,
        tilt: Double = 14.0,
        glow: Double = 1.0,
        lively: LumiEnergy = .normal,
        follow: LumiCursorBehavior = .glance,
        wander: Bool = true,
        sounds: Bool = true,
        x: Double = 0.0,
        y: Double = 0.0
    ) {
        self.shape = shape
        self.colorHex = colorHex
        self.bodyHex = bodyHex
        self.size = size
        self.gap = gap
        self.tilt = tilt
        self.glow = glow
        self.lively = lively
        self.follow = follow
        self.wander = wander
        self.sounds = sounds
        self.x = x
        self.y = y
    }

    public static let classicDefault = LumiLook()

    public mutating func apply(preset: LumiPreset) {
        switch preset {
        case .classic:
            shape = .spirit; colorHex = "#ffffff"; bodyHex = "#262843"
            size = 1.0; gap = 0; tilt = 14; glow = 1.0
        case .friendly:
            shape = .soft; colorHex = "#ffffff"; bodyHex = "#262843"
            size = 1.05; gap = 0; tilt = 0; glow = 1.0
        case .sparkly:
            shape = .star; colorHex = "#ffe08a"; bodyHex = "#1f3a44"
            size = 1.0; gap = 1; tilt = 0; glow = 1.6
        case .sweet:
            shape = .round; colorHex = "#ffb3d1"; bodyHex = "#43263a"
            size = 1.0; gap = 0; tilt = 0; glow = 1.2
        case .sleepy:
            shape = .dot; colorHex = "#9ad7ff"; bodyHex = "#2e2e33"
            size = 0.95; gap = 2; tilt = -6; glow = 0.6
        }
    }

    public static func from(preset: LumiPreset) -> LumiLook {
        var look = LumiLook.classicDefault
        look.apply(preset: preset)
        return look
    }
}

// MARK: - Pomodoro Settings

public struct PomodoroSettings: Codable, Equatable, Sendable {
    public var focus: Int
    public var short: Int
    public var long: Int
    public var every: Int

    public init(focus: Int = 25, short: Int = 5, long: Int = 15, every: Int = 4) {
        self.focus = min(max(focus, 1), 999)
        self.short = min(max(short, 1), 999)
        self.long = min(max(long, 1), 999)
        self.every = min(max(every, 1), 999)
    }

    public func toPomodoroConfig(soundEnabled: Bool) -> PomodoroConfig {
        PomodoroConfig(
            focusDuration: TimeInterval(max(1, focus) * 60),
            shortBreakDuration: TimeInterval(max(1, short) * 60),
            longBreakDuration: TimeInterval(max(1, long) * 60),
            cyclesBeforeLongBreak: max(1, every),
            soundEnabled: soundEnabled
        )
    }
}

// MARK: - Navigation Groups & Pages (Non-Social)

public enum AcademicHubSubTab: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case schedule
    case tasks

    public var id: String { rawValue }

    public func title(isID: Bool) -> String {
        switch self {
        case .schedule: return isID ? "Jadwal" : "Schedule"
        case .tasks: return isID ? "Tugas" : "Tasks"
        }
    }
}

public enum NavGroup: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case home
    case campus
    case focus
    case social
    case files
    case settings

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .home: return "house.fill"
        case .campus: return "graduationcap.fill"
        case .focus: return "target"
        case .social: return "person.2.fill"
        case .files: return "folder.fill"
        case .settings: return "gearshape.fill"
        }
    }

    public func title(language: AppLanguage) -> String {
        switch self {
        // Lumi `_N` group titles (+ its id translations).
        case .home: return language == .id ? "Hari ini" : "Today"
        case .campus: return language == .id ? "Kampus" : "Campus"
        case .focus: return "Focus"
        case .social: return language == .id ? "Orang" : "People"
        case .files: return language == .id ? "File" : "Files"
        case .settings: return language == .id ? "Pengaturan" : "Settings"
        }
    }

    public var pages: [LumiPage] {
        LumiPage.allCases.filter { $0.group == self }
    }

    public var dockPages: [LumiPage] {
        switch self {
        case .campus:
            return [.deadlines]
        default:
            return pages
        }
    }
}

public enum LumiPage: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case today
    case calendar
    case media
    case weather
    case classes
    case deadlines
    case todo
    case timer
    case study
    case notes
    case clipboard
    case deadlist
    case prompter
    // People (Lumi `social` group): four real pages.
    case friends
    case groups
    case ranks
    case profile
    case shelf
    case apps
    case lumi
    case settings

    public var id: String { rawValue }

    /// Pre-5D single "Social" page; kept as an alias so older call sites and saved state land on Friends.
    public static let social: LumiPage = .friends

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if raw == "social" { self = .friends; return }
        guard let page = LumiPage(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown page \(raw)"))
        }
        self = page
    }

    public var isPeoplePage: Bool { group == .social }

    public var group: NavGroup {
        switch self {
        case .today, .calendar, .media, .weather:
            return .home
        case .classes, .deadlines:
            return .campus
        case .todo, .timer, .study, .notes, .clipboard, .deadlist, .prompter:
            return .focus
        case .friends, .groups, .ranks, .profile:
            return .social
        case .shelf, .apps:
            return .files
        case .lumi, .settings:
            return .settings
        }
    }

    public var isAlwaysVisible: Bool {
        self == .settings
    }

    public var symbolName: String {
        switch self {
        case .today: return "sun.horizon.fill"
        case .calendar: return "calendar"
        case .media: return "music.note"
        case .weather: return "cloud.rain.fill"
        case .classes: return "book.closed.fill"
        case .deadlines: return "checklist"
        case .todo: return "checkmark.circle"
        case .timer: return "timer"
        case .study: return "brain.head.profile"
        case .notes: return "note.text"
        case .clipboard: return "doc.on.clipboard"
        case .deadlist: return "calendar.badge.exclamationmark"
        case .prompter: return "text.alignleft"
        case .friends: return "person.2.fill"
        case .groups: return "person.3.fill"
        case .ranks: return "trophy.fill"
        case .profile: return "person.crop.circle.fill"
        case .shelf: return "tray.full.fill"
        case .apps: return "square.grid.2x2.fill"
        case .lumi: return "sparkles"
        case .settings: return "gearshape.fill"
        }
    }

    public func title(language: AppLanguage) -> String {
        switch self {
        case .today: return language == .id ? "Hari Ini" : "Today"
        case .calendar: return language == .id ? "Kalender" : "Calendar"
        case .media: return "Media"
        case .weather: return language == .id ? "Cuaca" : "Weather"
        case .classes: return language == .id ? "Kelas" : "Classes"
        case .deadlines: return "Deadlines"
        case .todo: return "To-Do"
        case .timer: return "Timer"
        case .study: return language == .id ? "Belajar" : "Study"
        case .notes: return language == .id ? "Catatan" : "Notes"
        case .clipboard: return "Clipboard"
        case .deadlist: return language == .id ? "Tenggat" : "Deadlist"
        case .prompter: return "Prompter"
        // Lumi `vN` titles: Friends, Groups, "Study ranks", Profile.
        case .friends: return language == .id ? "Teman" : "Friends"
        case .groups: return language == .id ? "Grup" : "Groups"
        case .ranks: return language == .id ? "Peringkat belajar" : "Study ranks"
        case .profile: return language == .id ? "Profil" : "Profile"
        case .shelf: return "Shelf"
        case .apps: return "Apps"
        case .lumi: return "Lumi"
        case .settings: return language == .id ? "Pengaturan" : "Settings"
        }
    }

    public func title(language: AppLanguage, campus: CampusProfile) -> String {
        switch self {
        case .classes: return campus.scheduleName
        case .deadlines: return campus.lmsName
        default: return title(language: language)
        }
    }

    public func title(language: AppLanguage, campus: CampusProfile, uiFacultyMode: UIFacultyMode) -> String {
        switch self {
        case .classes: return campus.scheduleName(uiFacultyMode: uiFacultyMode)
        case .deadlines: return campus.lmsName(uiFacultyMode: uiFacultyMode)
        default: return title(language: language)
        }
    }

    public var canonicalDockPage: LumiPage {
        self == .classes ? .deadlines : self
    }

    public var resolvedAcademicSubTab: AcademicHubSubTab? {
        switch self {
        case .classes: return .schedule
        case .deadlines: return .tasks
        default: return nil
        }
    }

    public func dockTitle(language: AppLanguage, campus: CampusProfile, uiFacultyMode: UIFacultyMode) -> String {
        switch self {
        // Lumi `bN` dock labels.
        case .media:
            return language == .id ? "Diputar" : "Playing"
        case .todo:
            return "To-do"
        case .ranks:
            return language == .id ? "Peringkat" : "Ranks"
        case .classes, .deadlines:
            return language == .id ? "Akademik" : "Academic"
        default:
            return title(language: language, campus: campus, uiFacultyMode: uiFacultyMode)
        }
    }
}

/// Lumi Motion › Chat animation: how a new chat bubble enters.
public enum ChatAnimationStyle: String, CaseIterable, Codable, Equatable, Sendable, Identifiable {
    case slide
    case pop
    case rise
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

// MARK: - Complete Non-Social LumiSettings (1:1 with lumi-ui-spec.md)

public struct LumiSettings: Codable, Equatable, Sendable {
    public static let accentSwatches: [String] = [
        "#4ade80", "#60a5fa", "#c084fc", "#f472b6",
        "#fb923c", "#facc15", "#f87171", "#2dd4bf"
    ]
    public static let lumiEyeSwatches: [String] = [
        "#ffffff", "#ffe08a", "#9ad7ff", "#ffb3d1", "#b8f5c8"
    ]
    public static let lumiBodySwatches: [String] = [
        "#262843", "#1f3a44", "#2b3a2e", "#43263a", "#3a3226", "#2e2e33"
    ]
    public static let defaultHiddenPages: [String] = ["prompter", "apps", "shelf"]
    public static let macDefaultCardW: Double = 480
    public static let macDefaultCardH: Double = 304
    public static let minLiquidGlassTransparency: Double = 0.15
    public static let maxLiquidGlassTransparency: Double = 0.85
    public static let defaultLiquidGlassTransparency: Double = 0.68

    public static func clampedLiquidGlassTransparency(_ value: Double) -> Double {
        guard value.isFinite else { return defaultLiquidGlassTransparency }
        return min(max(value, minLiquidGlassTransparency), maxLiquidGlassTransparency)
    }

    // 2.1 Appearance
    public var theme: ThemeMode = .dark
    public var glassTint: GlassTint = .auto
    /// Lumi's Glass "Transparency" (0.70–0.95). Derived from `liquidGlassTransparency` (the one Glass control since 5E);
    /// kept only so Lumi-shaped settings still decode/encode.
    public var glassOpacity: Double = GlassTransparency.lumiOpacity(forTransparency: LumiSettings.defaultLiquidGlassTransparency)
    public var liquidGlassTransparency: Double = LumiSettings.defaultLiquidGlassTransparency {
        didSet { glassOpacity = GlassTransparency.lumiOpacity(forTransparency: liquidGlassTransparency) }
    }
    public var glassColor: GlassColorMode = .none
    public var glassCustomHex: String = "#60a5fa"
    public var glassShine: Double = 1.0
    public var gradientPreset: GradientPreset = .accent
    public var gradientCustom: CustomGradientColors = .default
    public var gradientGrain: Double = 0.32
    public var accentHex: String = "#4ade80"
    public var accentFromMusic: Bool = true

    // 2.2 System pop-ups
    public var popVolume: Bool = true
    public var popBrightness: Bool = true
    public var popLockKeys: Bool = true
    public var popCharging: Bool = true

    // 2.3 Resting pill
    public var idle: IdleContentMode = .lyrics
    public var idleBars: Bool = true
    public var eqStyle: EqualizerStyle = .bars
    public var eqColor: String = "art"
    public var clockSize: Double = 15
    public var lyricOffset: Double = 0.35
    public var hoverPeek: Bool = true
    public var hoverDwellDelay: Double = NotchHoverPolicy.defaultDwellDelay
    public var lyricOverflowMarquee: Bool = true
    public var posX: Double = 0
    public var posY: Double = 0
    public var posBottom: Bool = false
    public var posSide: Int = 0
    public var dockEdge: NotchDockEdge = .top
    public var dockOffset: Double = 0

    // 2.4 Size
    public var scale: Double = 1.0
    public var cardW: Double = LumiSettings.macDefaultCardW
    public var cardFit: Bool = false
    public var cardH: Double = LumiSettings.macDefaultCardH

    // 2.5 Motion
    public var anim: IslandAnimationStyle = .bouncy
    public var tabAnim: TabAnimationStyle = .slide

    // 2.6 Sound
    public var uiSounds: Bool = true
    public var soundPack: SoundPack = .mech
    public var soundVolume: Double = 1.0
    public var typingSounds: Bool = true

    // 2.7 Pages
    public var hiddenPages: [String] = LumiSettings.defaultHiddenPages

    // 2.8 Study and focus
    public var focusMute: Bool = true
    public var classPill: Bool = true
    public var classMode: Bool = true
    public var deadlineAlert: Bool = true
    public var wellbeing: Bool = true
    public var pomodoro: PomodoroSettings = PomodoroSettings()

    // 2.9 Clipboard privacy
    public var clipPaused: Bool = false
    public var clipMask: Bool = false
    public var clipSkipSecrets: Bool = true
    public var clipAutoClear: Int = 5

    // 2.10 General
    public var language: AppLanguage = .en
    public var campusProfile: CampusProfile = .ui
    public var uiFacultyMode: UIFacultyMode = .fasilkom
    public var uiSceleEnabled: Bool = true
    public var uiEmas3Enabled: Bool = false
    public var hasCompletedCampusOnboarding: Bool = false
    public var catchUp: Bool = true
    public var sceleAutoTodo: Bool = false
    public var studyPlan: Bool = false
    public var lumi: Bool = true
    public var lumiNudges: Bool = true
    public var lumiClock: Bool = true
    public var lumiCalm: Bool = false
    public var callMe: String = ""
    public var hideInFullscreen: Bool = true
    public var smartMode: Bool = false
    public var clock24: Bool = true
    public var fahrenheit: Bool = false
    public var weatherAlerts: Bool = false
    public var weatherAuto: Bool = false
    public var monitor: Int = 0

    // 2.12 Chat & Calls (read by People; Settings toggles arrive in Batch 5E)
    /// Motion › Chat animation (Lumi `chatAnim`, default slide).
    public var chatAnim: ChatAnimationStyle = .slide
    /// Sound › Message sound (Lumi `messageSound`, default on).
    public var messageSound: Bool = true
    /// Chat privacy › Read receipts (Lumi `readReceipts`, default on).
    public var readReceipts: Bool = true
    /// Profile › Share what I'm doing (Lumi `shareActivity`, default off).
    public var shareActivity: Bool = false
    /// Calls › Microphone device id ("" = System default).
    public var callMicId: String = ""
    /// Calls › Speaker device id ("" = System default).
    public var callSpeakerId: String = ""

    // 2.11 Internal
    public var keepOpen: Bool = false
    public var lumiLook: LumiLook = .classicDefault
    public var city: String = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LumiSettings()
        self.theme = try c.decodeIfPresent(ThemeMode.self, forKey: .theme) ?? d.theme
        self.glassTint = try c.decodeIfPresent(GlassTint.self, forKey: .glassTint) ?? d.glassTint
        // Glass + Liquid Glass are one control: a saved Liquid Glass value wins, a Lumi-only `glassOpacity` is converted.
        let unifiedTransparency = GlassTransparency.migrated(
            storedTransparency: try? c.decodeIfPresent(Double.self, forKey: .liquidGlassTransparency),
            storedLumiOpacity: try? c.decodeIfPresent(Double.self, forKey: .glassOpacity)
        )
        self.liquidGlassTransparency = unifiedTransparency
        self.glassOpacity = GlassTransparency.lumiOpacity(forTransparency: unifiedTransparency)
        self.glassColor = try c.decodeIfPresent(GlassColorMode.self, forKey: .glassColor) ?? d.glassColor
        self.glassCustomHex = try c.decodeIfPresent(String.self, forKey: .glassCustomHex) ?? d.glassCustomHex
        self.glassShine = try c.decodeIfPresent(Double.self, forKey: .glassShine) ?? d.glassShine
        self.gradientPreset = try c.decodeIfPresent(GradientPreset.self, forKey: .gradientPreset) ?? d.gradientPreset
        self.gradientCustom = try c.decodeIfPresent(CustomGradientColors.self, forKey: .gradientCustom) ?? d.gradientCustom
        self.gradientGrain = try c.decodeIfPresent(Double.self, forKey: .gradientGrain) ?? d.gradientGrain
        self.accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? d.accentHex
        self.accentFromMusic = try c.decodeIfPresent(Bool.self, forKey: .accentFromMusic) ?? d.accentFromMusic
        self.popVolume = try c.decodeIfPresent(Bool.self, forKey: .popVolume) ?? d.popVolume
        self.popBrightness = try c.decodeIfPresent(Bool.self, forKey: .popBrightness) ?? d.popBrightness
        self.popLockKeys = try c.decodeIfPresent(Bool.self, forKey: .popLockKeys) ?? d.popLockKeys
        self.popCharging = try c.decodeIfPresent(Bool.self, forKey: .popCharging) ?? d.popCharging
        self.idle = try c.decodeIfPresent(IdleContentMode.self, forKey: .idle) ?? d.idle
        self.idleBars = try c.decodeIfPresent(Bool.self, forKey: .idleBars) ?? d.idleBars
        self.eqStyle = try c.decodeIfPresent(EqualizerStyle.self, forKey: .eqStyle) ?? d.eqStyle
        self.eqColor = try c.decodeIfPresent(String.self, forKey: .eqColor) ?? d.eqColor
        self.clockSize = try c.decodeIfPresent(Double.self, forKey: .clockSize) ?? d.clockSize
        self.lyricOffset = try c.decodeIfPresent(Double.self, forKey: .lyricOffset) ?? d.lyricOffset
        self.hoverPeek = try c.decodeIfPresent(Bool.self, forKey: .hoverPeek) ?? d.hoverPeek
        if let decodedDwell = try c.decodeIfPresent(Double.self, forKey: .hoverDwellDelay) {
            self.hoverDwellDelay = abs(decodedDwell - 1.0) < 0.0001 ? d.hoverDwellDelay : decodedDwell
        } else {
            self.hoverDwellDelay = d.hoverDwellDelay
        }
        self.lyricOverflowMarquee = try c.decodeIfPresent(Bool.self, forKey: .lyricOverflowMarquee) ?? d.lyricOverflowMarquee
        let decodedPosX = try c.decodeIfPresent(Double.self, forKey: .posX) ?? d.posX
        let decodedPosY = try c.decodeIfPresent(Double.self, forKey: .posY) ?? d.posY
        let decodedPosBottom = try c.decodeIfPresent(Bool.self, forKey: .posBottom) ?? d.posBottom
        let decodedPosSide = try c.decodeIfPresent(Int.self, forKey: .posSide) ?? d.posSide
        self.posX = decodedPosX
        self.posY = decodedPosY
        self.posBottom = decodedPosBottom
        self.posSide = decodedPosSide

        let inferredEdge: NotchDockEdge
        if decodedPosSide < 0 {
            inferredEdge = .left
        } else if decodedPosSide > 0 {
            inferredEdge = .right
        } else if decodedPosBottom {
            inferredEdge = .bottom
        } else {
            inferredEdge = .top
        }
        let resolvedEdge = try c.decodeIfPresent(NotchDockEdge.self, forKey: .dockEdge) ?? inferredEdge
        self.dockEdge = resolvedEdge
        let inferredOffset = (resolvedEdge == .left || resolvedEdge == .right) ? decodedPosY : decodedPosX
        self.dockOffset = try c.decodeIfPresent(Double.self, forKey: .dockOffset) ?? inferredOffset
        self.scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? d.scale
        self.cardW = try c.decodeIfPresent(Double.self, forKey: .cardW) ?? d.cardW
        self.cardFit = try c.decodeIfPresent(Bool.self, forKey: .cardFit) ?? d.cardFit
        self.cardH = try c.decodeIfPresent(Double.self, forKey: .cardH) ?? d.cardH
        self.anim = try c.decodeIfPresent(IslandAnimationStyle.self, forKey: .anim) ?? d.anim
        self.tabAnim = try c.decodeIfPresent(TabAnimationStyle.self, forKey: .tabAnim) ?? d.tabAnim
        self.uiSounds = try c.decodeIfPresent(Bool.self, forKey: .uiSounds) ?? d.uiSounds
        self.soundPack = try c.decodeIfPresent(SoundPack.self, forKey: .soundPack) ?? d.soundPack
        self.soundVolume = try c.decodeIfPresent(Double.self, forKey: .soundVolume) ?? d.soundVolume
        self.chatAnim = (try? c.decodeIfPresent(ChatAnimationStyle.self, forKey: .chatAnim)) ?? d.chatAnim
        self.messageSound = try c.decodeIfPresent(Bool.self, forKey: .messageSound) ?? d.messageSound
        self.readReceipts = try c.decodeIfPresent(Bool.self, forKey: .readReceipts) ?? d.readReceipts
        self.shareActivity = try c.decodeIfPresent(Bool.self, forKey: .shareActivity) ?? d.shareActivity
        self.callMicId = try c.decodeIfPresent(String.self, forKey: .callMicId) ?? d.callMicId
        self.callSpeakerId = try c.decodeIfPresent(String.self, forKey: .callSpeakerId) ?? d.callSpeakerId
        self.typingSounds = try c.decodeIfPresent(Bool.self, forKey: .typingSounds) ?? d.typingSounds
        self.hiddenPages = try c.decodeIfPresent([String].self, forKey: .hiddenPages) ?? d.hiddenPages
        self.focusMute = try c.decodeIfPresent(Bool.self, forKey: .focusMute) ?? d.focusMute
        self.classPill = try c.decodeIfPresent(Bool.self, forKey: .classPill) ?? d.classPill
        self.classMode = try c.decodeIfPresent(Bool.self, forKey: .classMode) ?? d.classMode
        self.deadlineAlert = try c.decodeIfPresent(Bool.self, forKey: .deadlineAlert) ?? d.deadlineAlert
        self.wellbeing = try c.decodeIfPresent(Bool.self, forKey: .wellbeing) ?? d.wellbeing
        self.pomodoro = try c.decodeIfPresent(PomodoroSettings.self, forKey: .pomodoro) ?? d.pomodoro
        self.clipPaused = try c.decodeIfPresent(Bool.self, forKey: .clipPaused) ?? d.clipPaused
        self.clipMask = try c.decodeIfPresent(Bool.self, forKey: .clipMask) ?? d.clipMask
        self.clipSkipSecrets = try c.decodeIfPresent(Bool.self, forKey: .clipSkipSecrets) ?? d.clipSkipSecrets
        self.clipAutoClear = try c.decodeIfPresent(Int.self, forKey: .clipAutoClear) ?? d.clipAutoClear
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? d.language
        self.campusProfile = try c.decodeIfPresent(CampusProfile.self, forKey: .campusProfile) ?? d.campusProfile
        let decodedFacultyMode = try c.decodeIfPresent(UIFacultyMode.self, forKey: .uiFacultyMode) ?? d.uiFacultyMode
        self.uiFacultyMode = decodedFacultyMode
        self.uiSceleEnabled = try c.decodeIfPresent(Bool.self, forKey: .uiSceleEnabled) ?? (decodedFacultyMode == .fasilkom)
        self.uiEmas3Enabled = try c.decodeIfPresent(Bool.self, forKey: .uiEmas3Enabled) ?? (decodedFacultyMode == .nonFasilkom)
        self.hasCompletedCampusOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedCampusOnboarding) ?? d.hasCompletedCampusOnboarding
        self.catchUp = try c.decodeIfPresent(Bool.self, forKey: .catchUp) ?? d.catchUp
        self.sceleAutoTodo = try c.decodeIfPresent(Bool.self, forKey: .sceleAutoTodo) ?? d.sceleAutoTodo
        self.studyPlan = try c.decodeIfPresent(Bool.self, forKey: .studyPlan) ?? d.studyPlan
        self.lumi = try c.decodeIfPresent(Bool.self, forKey: .lumi) ?? d.lumi
        self.lumiNudges = try c.decodeIfPresent(Bool.self, forKey: .lumiNudges) ?? d.lumiNudges
        self.lumiClock = try c.decodeIfPresent(Bool.self, forKey: .lumiClock) ?? d.lumiClock
        self.lumiCalm = try c.decodeIfPresent(Bool.self, forKey: .lumiCalm) ?? d.lumiCalm
        self.callMe = try c.decodeIfPresent(String.self, forKey: .callMe) ?? d.callMe
        self.hideInFullscreen = try c.decodeIfPresent(Bool.self, forKey: .hideInFullscreen) ?? d.hideInFullscreen
        self.smartMode = try c.decodeIfPresent(Bool.self, forKey: .smartMode) ?? d.smartMode
        self.clock24 = try c.decodeIfPresent(Bool.self, forKey: .clock24) ?? d.clock24
        self.fahrenheit = try c.decodeIfPresent(Bool.self, forKey: .fahrenheit) ?? d.fahrenheit
        self.weatherAlerts = try c.decodeIfPresent(Bool.self, forKey: .weatherAlerts) ?? d.weatherAlerts
        self.weatherAuto = try c.decodeIfPresent(Bool.self, forKey: .weatherAuto) ?? d.weatherAuto
        self.monitor = try c.decodeIfPresent(Int.self, forKey: .monitor) ?? d.monitor
        self.keepOpen = try c.decodeIfPresent(Bool.self, forKey: .keepOpen) ?? d.keepOpen
        self.lumiLook = try c.decodeIfPresent(LumiLook.self, forKey: .lumiLook) ?? d.lumiLook
        self.city = try c.decodeIfPresent(String.self, forKey: .city) ?? d.city
    }

    public func isPageVisible(_ page: LumiPage) -> Bool {
        if page.isAlwaysVisible { return true }
        if page == .classes || page == .deadlines {
            return !(hiddenPages.contains(LumiPage.deadlines.rawValue) && hiddenPages.contains(LumiPage.classes.rawValue))
        }
        return !hiddenPages.contains(page.rawValue)
    }

    public func visiblePages(in group: NavGroup) -> [LumiPage] {
        group.dockPages.filter { isPageVisible($0) }
    }

    public var visibleGroups: [NavGroup] {
        NavGroup.allCases.filter { !visiblePages(in: $0).isEmpty }
    }

    public var allVisiblePages: [LumiPage] {
        NavGroup.allCases.flatMap { visiblePages(in: $0) }
    }

    public var isUISceleActive: Bool {
        uiFacultyMode == .fasilkom || uiSceleEnabled
    }

    public var isUIEmas3Active: Bool {
        uiFacultyMode == .nonFasilkom || uiEmas3Enabled
    }

    public var activeAcademicProfile: AcademicProfileSelection {
        AcademicProfileSelection(
            campus: campusProfile,
            uiFacultyMode: campusProfile == .ui ? uiFacultyMode : nil
        )
    }

    public var resolvedDockEdge: NotchDockEdge {
        if posSide < 0 { return .left }
        if posSide > 0 { return .right }
        if posBottom { return .bottom }
        return dockEdge
    }

    public var resolvedDockOffset: Double {
        if dockOffset != 0 { return dockOffset }
        return (resolvedDockEdge == .left || resolvedDockEdge == .right) ? posY : posX
    }

    public mutating func applyDockPosition(edge: NotchDockEdge, offset: Double) {
        dockEdge = edge
        dockOffset = offset
        switch edge {
        case .top:
            posX = offset
            posY = 0
            posBottom = false
            posSide = 0
        case .bottom:
            posX = offset
            posY = 0
            posBottom = true
            posSide = 0
        case .left:
            posX = 0
            posY = offset
            posBottom = false
            posSide = -1
        case .right:
            posX = 0
            posY = offset
            posBottom = false
            posSide = 1
        }
    }
}

// MARK: - Persistent SettingsStore

@MainActor
@Observable
public final class SettingsStore {
    public nonisolated static let settingsKey = "di.settings"
    public nonisolated static let openSectionsKey = "di.settings.open"

    public var settings: LumiSettings {
        didSet {
            if settings != oldValue {
                persistSettings()
                onSettingsChanged?(settings)
            }
        }
    }

    public var openSections: Set<String> {
        didSet {
            if openSections != oldValue {
                persistOpenSections()
            }
        }
    }

    public var onSettingsChanged: ((LumiSettings) -> Void)?

    private let userDefaults: UserDefaults
    private let key: String
    private let sectionsKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        key: String = SettingsStore.settingsKey,
        sectionsKey: String = SettingsStore.openSectionsKey
    ) {
        self.userDefaults = userDefaults
        self.key = key
        self.sectionsKey = sectionsKey

        if let data = userDefaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(LumiSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = LumiSettings()
        }

        if let saved = userDefaults.stringArray(forKey: sectionsKey) {
            self.openSections = Set(saved)
        } else {
            self.openSections = ["Appearance"]
        }
    }

    public func setAccentHex(_ hex: String) {
        settings.accentHex = hex
        settings.accentFromMusic = false
    }

    public func setStudyPlan(_ enabled: Bool) {
        settings.studyPlan = enabled
        if enabled {
            settings.hiddenPages.removeAll { $0 == LumiPage.calendar.rawValue }
        }
    }

    public func setPageVisible(_ page: LumiPage, visible: Bool) {
        guard !page.isAlwaysVisible else { return }
        if page == .classes || page == .deadlines {
            if visible {
                settings.hiddenPages.removeAll { $0 == LumiPage.classes.rawValue || $0 == LumiPage.deadlines.rawValue }
            } else {
                for key in [LumiPage.deadlines.rawValue, LumiPage.classes.rawValue] where !settings.hiddenPages.contains(key) {
                    settings.hiddenPages.append(key)
                }
            }
            return
        }
        if visible {
            settings.hiddenPages.removeAll { $0 == page.rawValue }
        } else if !settings.hiddenPages.contains(page.rawValue) {
            settings.hiddenPages.append(page.rawValue)
        }
    }

    public func setCallMe(_ raw: String) {
        settings.callMe = String(raw.prefix(24))
    }

    public func selectCampus(
        _ campus: CampusProfile,
        uiFacultyMode: UIFacultyMode? = nil,
        completeOnboarding: Bool = true
    ) {
        var updated = settings
        updated.campusProfile = campus
        if campus == .ui, let mode = uiFacultyMode {
            updated.uiFacultyMode = mode
            updated.uiSceleEnabled = (mode == .fasilkom)
            updated.uiEmas3Enabled = (mode == .nonFasilkom)
        }
        if completeOnboarding {
            updated.hasCompletedCampusOnboarding = true
        }
        settings = updated
    }

    public func setUIFacultyMode(_ mode: UIFacultyMode) {
        var updated = settings
        updated.uiFacultyMode = mode
        updated.uiSceleEnabled = (mode == .fasilkom)
        updated.uiEmas3Enabled = (mode == .nonFasilkom)
        settings = updated
    }

    public func setUILMSSource(_ source: UILMSSource, enabled: Bool) {
        var updated = settings
        let primary = updated.uiFacultyMode.primarySource
        switch source {
        case .scele:
            updated.uiSceleEnabled = (primary == .scele) ? true : enabled
        case .emas3:
            updated.uiEmas3Enabled = (primary == .emas3) ? true : enabled
        }
        settings = updated
    }

    public func applyProfileSwitch(_ decision: CampusSwitchDecision) {
        var updated = settings
        updated.campusProfile = decision.to.campus
        updated.hasCompletedCampusOnboarding = true
        if decision.to.campus == .ui {
            let mode = decision.to.uiFacultyMode ?? .fasilkom
            updated.uiFacultyMode = mode
            updated.uiSceleEnabled = (mode == .fasilkom)
            updated.uiEmas3Enabled = (mode == .nonFasilkom)
        }
        settings = updated
    }

    public func skipCampusOnboarding() {
        guard !settings.hasCompletedCampusOnboarding else { return }
        settings.hasCompletedCampusOnboarding = true
    }

    public func resetSize() {
        settings.scale = 1.0
        settings.cardW = LumiSettings.macDefaultCardW
        settings.cardFit = false
        settings.cardH = LumiSettings.macDefaultCardH
    }

    public func resetPosition() {
        settings.applyDockPosition(edge: .top, offset: 0)
    }

    public func resetLumiLook() {
        settings.lumiLook = .classicDefault
    }

    public func setLiquidGlassTransparency(_ value: Double) {
        settings.liquidGlassTransparency = LumiSettings.clampedLiquidGlassTransparency(value)
    }

    public func resetLiquidGlassTransparency() {
        settings.liquidGlassTransparency = LumiSettings.defaultLiquidGlassTransparency
    }

    public func toggleSection(_ name: String) {
        if openSections.contains(name) {
            openSections.remove(name)
        } else {
            openSections.insert(name)
        }
    }

    private func persistSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            userDefaults.set(data, forKey: key)
        }
    }

    private func persistOpenSections() {
        userDefaults.set(Array(openSections).sorted(), forKey: sectionsKey)
    }
}

// MARK: - Expanded Tab Mount & Liquid Glass Surface Specs

public struct ExpandedTabMountState: Equatable, Sendable {
    public private(set) var isExpanded: Bool
    public private(set) var isExpandSettled: Bool
    public private(set) var isTabContentMounted: Bool

    public init(
        isExpanded: Bool = false,
        isExpandSettled: Bool = false,
        isTabContentMounted: Bool = false
    ) {
        self.isExpanded = isExpanded
        self.isExpandSettled = isExpandSettled
        self.isTabContentMounted = isTabContentMounted
    }

    public mutating func beginExpand(settled: Bool) {
        isExpanded = true
        isExpandSettled = settled
        if settled {
            isTabContentMounted = true
        }
    }

    public mutating func completeMountDelay() {
        guard isExpanded else { return }
        isTabContentMounted = true
    }

    public mutating func markExpandSettled() {
        guard isExpanded else { return }
        isExpandSettled = true
        isTabContentMounted = true
    }

    public mutating func handleBodySubtreeDisappear() {
        // Never unmount active tab content while the panel remains expanded.
        if !isExpanded {
            isTabContentMounted = false
        }
    }

    public mutating func collapse() {
        isExpanded = false
        isExpandSettled = false
        isTabContentMounted = false
    }
}

public struct LiquidGlassSurfaceSpec: Equatable, Sendable {
    public let usesDarkAppearance: Bool
    public let nativeGlassStyleRawValue: Int
    public let clampedTransparency: Double
    public let nativeTintAlpha: Double
    public let veilAlpha: Double
    public let customTintAlpha: Double
    public let interiorWhiteWashAlpha: Double
    public let topEdgeGlintAlpha: Double
    public let rimTopAlpha: Double
    public let rimMidAlpha: Double
    public let rimBottomAlpha: Double
    public let collapsedShadowOpacity: Double
    public let expandedShadowOpacity: Double
    public let text2Alpha: Double
    public let text3Alpha: Double
    public let fallbackBackdropAlpha: Double
    public let usesClearFallbackMaterial: Bool

    public static func resolve(
        isLight: Bool,
        liquidGlassTransparency: Double = LumiSettings.defaultLiquidGlassTransparency,
        glassShine: Double,
        hasCustomTint: Bool,
        isNativeGlassAvailable: Bool,
        isExpanded: Bool
    ) -> LiquidGlassSurfaceSpec {
        let clampedT = LumiSettings.clampedLiquidGlassTransparency(liquidGlassTransparency)
        let normalizedT = (clampedT - LumiSettings.minLiquidGlassTransparency)
            / (LumiSettings.maxLiquidGlassTransparency - LumiSettings.minLiquidGlassTransparency)
        let density = 1.0 - normalizedT
        let clampedShine = max(0, min(1.5, glassShine))

        let nativeGlassStyleRawValue = clampedT >= 0.35 ? 1 : 0
        let nativeTintAlpha = isLight
            ? (0.06 + density * 0.38)
            : (0.05 + density * 0.37)

        let veilAlpha: Double = {
            if isNativeGlassAvailable {
                return isLight
                    ? ((isExpanded ? 0.05 : 0.02) + density * 0.22)
                    : ((isExpanded ? 0.04 : 0.015) + density * 0.22)
            } else {
                return isLight
                    ? ((isExpanded ? 0.06 : 0.03) + density * 0.30)
                    : ((isExpanded ? 0.06 : 0.03) + density * 0.32)
            }
        }()

        let usesClearFallbackMaterial = clampedT >= 0.40
        let fallbackBackdropAlpha = 0.72 + density * 0.28

        let customTintAlpha = hasCustomTint
            ? (isNativeGlassAvailable ? (0.05 + density * 0.09) : (0.07 + density * 0.11))
            : 0.0
        let topEdgeGlintAlpha = clampedShine > 0.01
            ? (isLight ? 0.12 : 0.05) * clampedShine
            : 0.0

        let rimShine = max(0.20, clampedShine)
        let rimBoost = 1.0 + normalizedT * 0.15
        let rimTopAlpha = min(0.92, (isLight ? 0.74 : 0.44) * rimShine * rimBoost)
        let rimMidAlpha = min(0.40, (isLight ? 0.24 : 0.16) * rimShine * rimBoost)
        let rimBottomAlpha = min(0.24, (isLight ? 0.14 : 0.09) * rimShine * rimBoost)

        return LiquidGlassSurfaceSpec(
            usesDarkAppearance: !isLight,
            nativeGlassStyleRawValue: nativeGlassStyleRawValue,
            clampedTransparency: clampedT,
            nativeTintAlpha: nativeTintAlpha,
            veilAlpha: veilAlpha,
            customTintAlpha: customTintAlpha,
            interiorWhiteWashAlpha: 0.0,
            topEdgeGlintAlpha: topEdgeGlintAlpha,
            rimTopAlpha: rimTopAlpha,
            rimMidAlpha: rimMidAlpha,
            rimBottomAlpha: rimBottomAlpha,
            collapsedShadowOpacity: isLight ? 0.14 : 0.20,
            expandedShadowOpacity: isLight ? 0.20 : 0.36,
            text2Alpha: isLight ? (0.80 + normalizedT * 0.08) : (0.84 + normalizedT * 0.08),
            text3Alpha: isLight ? (0.62 + normalizedT * 0.08) : (0.66 + normalizedT * 0.08),
            fallbackBackdropAlpha: fallbackBackdropAlpha,
            usesClearFallbackMaterial: usesClearFallbackMaterial
        )
    }
}
