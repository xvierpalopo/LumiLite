import AppKit
import LumiLiteCore
import SwiftUI

public extension Color {
    init(hex: String, fallback: Color = .green) {
        let rgb = RGBColorComponents.fromHex(hex)
        if hex.trimmingCharacters(in: CharacterSet(charactersIn: "# \t\n\r")).count == 6 {
            self.init(red: rgb.r, green: rgb.g, blue: rgb.b)
        } else {
            self = fallback
        }
    }

    static func fromHSL(hue: Double, saturation: Double, lightness: Double) -> Color {
        let rgb = RGBColorComponents.fromHSL(hue: hue, saturation: saturation, lightness: lightness)
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    var hexString: String {
        guard let ns = NSColor(self).usingColorSpace(.sRGB) else { return "#4ade80" }
        let r = Int((min(max(ns.redComponent, 0), 1) * 255).rounded())
        let g = Int((min(max(ns.greenComponent, 0), 1) * 255).rounded())
        let b = Int((min(max(ns.blueComponent, 0), 1) * 255).rounded())
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}

public struct ThemePalette: Equatable {
    public let isLight: Bool
    public let foreground: Color
    public let text2: Color
    public let text3: Color
    public let raised: Color
    public let pressed: Color
    public let rim: Color
    public let accent: Color
    public let onAccent: Color

    public static let charge = Color(hex: "#4ade80")
    public static let warn = Color(hex: "#fbbf24")
    public static let danger = Color(hex: "#f87171")
    public static let info = Color(hex: "#60a5fa")

    public static func resolve(
        settings: LumiSettings,
        accent: Color,
        systemColorScheme: ColorScheme
    ) -> ThemePalette {
        let isLightInk: Bool
        switch settings.theme {
        case .dark:
            isLightInk = false
        case .light:
            isLightInk = true
        case .auto:
            isLightInk = (systemColorScheme == .light)
        case .glass:
            switch settings.glassTint {
            case .dark: isLightInk = false
            case .light: isLightInk = true
            case .auto: isLightInk = (systemColorScheme == .light)
            }
        case .gradient:
            let colors = resolvedGradientColors(settings: settings, accent: accent)
            let baseLum = RGBColorComponents.fromHex(colors.base).luminance
            isLightInk = baseLum > 0.42
        }

        if isLightInk {
            return ThemePalette(
                isLight: true,
                foreground: Color(hex: "#17171c"),
                text2: Color(hex: "#17171c").opacity(0.64),
                text3: Color(hex: "#17171c").opacity(0.42),
                raised: Color.black.opacity(0.06),
                pressed: Color.black.opacity(0.11),
                rim: Color.black.opacity(0.10),
                accent: accent,
                onAccent: .black
            )
        } else {
            return ThemePalette(
                isLight: false,
                foreground: .white,
                text2: Color.white.opacity(0.60),
                text3: Color.white.opacity(0.36),
                raised: Color.white.opacity(0.07),
                pressed: Color.white.opacity(0.12),
                rim: Color.white.opacity(0.13),
                accent: accent,
                onAccent: .black
            )
        }
    }

    public static func resolvedGradientColors(settings: LumiSettings, accent: Color) -> CustomGradientColors {
        switch settings.gradientPreset {
        case .custom:
            return settings.gradientCustom
        case .accent:
            let accentHex = accent.hexString
            return CustomGradientColors(base: "#090b12", a: accentHex, b: "#1e293b", c: accentHex)
        default:
            return settings.gradientPreset.presetColors ?? .default
        }
    }
}

/// Hardware-accelerated background surface matching all 5 themes in lumi-ui-spec.md §2.1 & §4.3.
public struct NotchSurfaceBackground: View {
    let settings: LumiSettings
    let palette: ThemePalette
    let isExpanded: Bool

    public var body: some View {
        ZStack {
            switch settings.theme {
            case .dark:
                Color.black
            case .light:
                Color(hex: "#f6f6f8")
            case .auto:
                palette.isLight ? Color(hex: "#f6f6f8") : Color.black
            case .glass:
                glassSurface
            case .gradient:
                gradientSurface
            }

            // Soft top-left radial accent glow matching .expanded::before (kept in hierarchy for stable layer compositing)
            Color.clear
                .overlay(alignment: .top) {
                    RadialGradient(
                        colors: [
                            palette.accent.opacity(palette.isLight ? 0.12 : 0.20),
                            .clear
                        ],
                        center: .topLeading,
                        startRadius: 8,
                        endRadius: 240
                    )
                    .frame(height: 220)
                }
                .clipped()
                .opacity(isExpanded ? 1 : 0)
                .allowsHitTesting(false)
        }
    }

    private var glassSurface: some View {
        let baseTint: Color = palette.isLight ? Color(hex: "#f8f8fc") : Color(hex: "#1c1e26")
        let tintOverlay: Color = {
            switch settings.glassColor {
            case .none: return .clear
            case .accent: return palette.accent.opacity(0.28)
            case .custom: return Color(hex: settings.glassCustomHex).opacity(0.28)
            }
        }()

        return ZStack {
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
            baseTint.opacity(min(max(settings.glassOpacity, 0.70), 0.95))
            tintOverlay
            if settings.glassShine > 0.01 {
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.22 * settings.glassShine),
                        Color.white.opacity(0.03 * settings.glassShine),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            }
        }
    }

    private var gradientSurface: some View {
        let colors = ThemePalette.resolvedGradientColors(settings: settings, accent: palette.accent)
        return ZStack {
            Color(hex: colors.base)
            RadialGradient(
                colors: [Color(hex: colors.a).opacity(0.65), .clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: 260
            )
            RadialGradient(
                colors: [Color(hex: colors.b).opacity(0.55), .clear],
                center: .topTrailing,
                startRadius: 10,
                endRadius: 240
            )
            RadialGradient(
                colors: [Color(hex: colors.c).opacity(0.45), .clear],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 240
            )
            // Subtle contrast veil for WCAG legibility
            (palette.isLight ? Color.white.opacity(0.18) : Color.black.opacity(0.24))
            // Lightweight static micro-grain overlay proportional to gradientGrain (0..0.6)
            if settings.gradientGrain > 0.01 {
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.05 * settings.gradientGrain),
                        Color.black.opacity(0.06 * settings.gradientGrain)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .blendMode(.overlay)
            }
        }
    }
}
