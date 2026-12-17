import Foundation

// MARK: - Glass: one transparency for Lumi "Glass" + Lumi Lite "Liquid Glass"

/// Lumi's Glass theme has `glassOpacity` (Transparency slider 0.70–0.95, default 0.80). Lumi Lite renders Liquid Glass
/// from `liquidGlassTransparency` (0.15–0.85). The two are one control now: `liquidGlassTransparency` is the source of
/// truth and `glassOpacity` is derived from it (kept so Lumi-shaped settings, e.g. synced `user_settings`, still map).
public enum GlassTransparency {
    public static let lumiOpacityRange: ClosedRange<Double> = 0.70...0.95
    public static let range: ClosedRange<Double> = LumiSettings.minLiquidGlassTransparency...LumiSettings.maxLiquidGlassTransparency

    /// Liquid Glass clarity presets (Lumi Lite ➕), shown under Transparency when the Glass theme is on.
    public enum Clarity: String, CaseIterable, Identifiable, Sendable {
        case frosted, clear, crystal
        public var id: String { rawValue }

        public var transparency: Double {
            switch self {
            case .frosted: return 0.25
            case .clear: return LumiSettings.defaultLiquidGlassTransparency
            case .crystal: return 0.82
            }
        }

        public func title(isID: Bool) -> String {
            switch self {
            case .frosted: return isID ? "Buram" : "Frosted"
            case .clear: return isID ? "Bening" : "Clear"
            case .crystal: return isID ? "Kristal" : "Crystal"
            }
        }
    }

    /// Preset matching the current value (±0.02), if any.
    public static func clarity(for transparency: Double) -> Clarity? {
        Clarity.allCases.first { abs($0.transparency - transparency) < 0.02 }
    }

    /// More transparent glass = lower Lumi opacity. Linear map of 0.15…0.85 onto 0.95…0.70.
    public static func lumiOpacity(forTransparency transparency: Double) -> Double {
        let t = LumiSettings.clampedLiquidGlassTransparency(transparency)
        let fraction = (t - range.lowerBound) / (range.upperBound - range.lowerBound)
        let value = lumiOpacityRange.upperBound - fraction * (lumiOpacityRange.upperBound - lumiOpacityRange.lowerBound)
        return (value * 1000).rounded() / 1000
    }

    public static func transparency(forLumiOpacity opacity: Double) -> Double {
        guard opacity.isFinite else { return LumiSettings.defaultLiquidGlassTransparency }
        let o = min(max(opacity, lumiOpacityRange.lowerBound), lumiOpacityRange.upperBound)
        let fraction = (lumiOpacityRange.upperBound - o) / (lumiOpacityRange.upperBound - lumiOpacityRange.lowerBound)
        let value = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
        return (value * 1000).rounded() / 1000
    }

    /// Migration for stored settings: a saved Liquid Glass value always wins; settings that only carry Lumi's
    /// `glassOpacity` (older files or Lumi-shaped imports) get it converted; neither → default.
    public static func migrated(storedTransparency: Double?, storedLumiOpacity: Double?) -> Double {
        if let storedTransparency, storedTransparency.isFinite {
            return LumiSettings.clampedLiquidGlassTransparency(storedTransparency)
        }
        if let storedLumiOpacity, storedLumiOpacity.isFinite {
            return transparency(forLumiOpacity: storedLumiOpacity)
        }
        return LumiSettings.defaultLiquidGlassTransparency
    }

    /// Readable percentage for the unified slider.
    public static func percentLabel(_ transparency: Double) -> String {
        "\(Int((LumiSettings.clampedLiquidGlassTransparency(transparency) * 100).rounded()))%"
    }
}

// MARK: - Equalizer colour (Album / Accent / Custom)

/// Lumi `eqColor`: `"art"` (album colour, default), `"accent"`, or a custom `#rrggbb`.
public enum EqualizerColorChoice: Equatable, Sendable {
    case album
    case accent
    case custom(String)

    public init(raw: String) {
        switch raw {
        case "art": self = .album
        case "accent": self = .accent
        default: self = EqualizerColorChoice.normalizedHex(raw).map(EqualizerColorChoice.custom) ?? .album
        }
    }

    public var raw: String {
        switch self {
        case .album: return "art"
        case .accent: return "accent"
        case .custom(let hex): return hex
        }
    }

    public var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    /// `#rgb`/`#rrggbb` (with or without `#`) → lowercase `#rrggbb`; anything else → nil.
    public static func normalizedHex(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.allSatisfy(\.isHexDigit), s.count == 3 || s.count == 6 else { return nil }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        return "#" + s
    }
}

/// Resolution order, same as Lumi:
/// 1. Custom equalizer colour always wins (it ignores "Match accent to music").
/// 2. Album: the artwork's dominant hue while known; otherwise falls through to the accent.
/// 3. Accent: the effective accent, which follows the music when "Match accent to music" is on and something plays.
public enum EqualizerColorResolver {
    public static func accent(accentHex: String, accentFromMusic: Bool, isMusicPlaying: Bool, dominantHue: Double?) -> RGBColorComponents {
        if accentFromMusic, isMusicPlaying, let hue = dominantHue {
            return RGBColorComponents.fromHSL(hue: hue, saturation: 0.78, lightness: 0.62)
        }
        return RGBColorComponents.fromHex(accentHex)
    }

    public static func resolve(eqColor: String, accentHex: String, accentFromMusic: Bool, isMusicPlaying: Bool, dominantHue: Double?) -> RGBColorComponents {
        switch EqualizerColorChoice(raw: eqColor) {
        case .custom(let hex):
            return RGBColorComponents.fromHex(hex)
        case .album:
            if let hue = dominantHue {
                return RGBColorComponents.fromHSL(hue: hue, saturation: 0.90, lightness: 0.70)
            }
            return accent(accentHex: accentHex, accentFromMusic: accentFromMusic, isMusicPlaying: isMusicPlaying, dominantHue: dominantHue)
        case .accent:
            return accent(accentHex: accentHex, accentFromMusic: accentFromMusic, isMusicPlaying: isMusicPlaying, dominantHue: dominantHue)
        }
    }
}
