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
    public let mascotEyeInkHex: String

    public static let charge = Color(hex: "#4ade80")
    public static let warn = Color(hex: "#fbbf24")
    public static let danger = Color(hex: "#f87171")
    public static let info = Color(hex: "#60a5fa")

    public var chargeColor: Color { isLight ? Color(hex: "#15803d") : Self.charge }
    public var warnColor: Color { isLight ? Color(hex: "#b45309") : Self.warn }
    public var dangerColor: Color { isLight ? Color(hex: "#dc2626") : Self.danger }
    public var infoColor: Color { isLight ? Color(hex: "#1d4ed8") : Self.info }
    public var legibleAccent: Color { legibleColor(accent) }

    /// Ensures accent/equalizer colors remain crisp and legible on Light & Liquid Glass Light surfaces.
    public func legibleColor(_ color: Color) -> Color {
        guard isLight else { return color }
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return color }
        let rgb = RGBColorComponents(r: Double(ns.redComponent), g: Double(ns.greenComponent), b: Double(ns.blueComponent))
        if rgb.luminance <= 0.42 { return color }
        let maxC = max(rgb.r, rgb.g, rgb.b)
        let minC = min(rgb.r, rgb.g, rgb.b)
        if (maxC - minC) < 0.14 {
            return foreground
        }
        let sub = 0.75 * minC
        let dr = max(0.0, rgb.r - sub)
        let dg = max(0.0, rgb.g - sub)
        let db = max(0.0, rgb.b - sub)
        let deepLum = RGBColorComponents(r: dr, g: dg, b: db).luminance
        let scale = min(1.0, 0.34 / max(deepLum, 0.01))
        return Color(
            red: min(max(dr * scale, 0), 1),
            green: min(max(dg * scale, 0), 1),
            blue: min(max(db * scale, 0), 1)
        )
    }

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

        let accentLum = RGBColorComponents.fromHex(accent.hexString).luminance
        let onAccentColor: Color = accentLum > 0.50 ? .black : .white

        if settings.theme == .glass {
            let spec = LiquidGlassSurfaceSpec.resolve(
                isLight: isLightInk,
                liquidGlassTransparency: settings.liquidGlassTransparency,
                glassShine: settings.glassShine,
                hasCustomTint: settings.glassColor != .none,
                isNativeGlassAvailable: LiquidGlassBackdropView.isNativeLiquidGlassAvailable,
                isExpanded: false
            )
            if isLightInk {
                return ThemePalette(
                    isLight: true,
                    foreground: Color(hex: "#0d0f14"),
                    text2: Color(hex: "#1f2937"),
                    text3: Color(hex: "#374151"),
                    raised: Color.white.opacity(0.46),
                    pressed: Color(hex: "#111318").opacity(0.14),
                    rim: Color(hex: "#111318").opacity(0.20),
                    accent: accent,
                    onAccent: onAccentColor,
                    mascotEyeInkHex: "#0d0f14"
                )
            } else {
                return ThemePalette(
                    isLight: false,
                    foreground: .white,
                    text2: Color.white.opacity(spec.text2Alpha),
                    text3: Color.white.opacity(spec.text3Alpha),
                    raised: Color.white.opacity(0.11),
                    pressed: Color.white.opacity(0.18),
                    rim: Color.white.opacity(0.20),
                    accent: accent,
                    onAccent: onAccentColor,
                    mascotEyeInkHex: "#ffffff"
                )
            }
        }

        if isLightInk {
            return ThemePalette(
                isLight: true,
                foreground: Color(hex: "#111318"),
                text2: Color(hex: "#374151"),
                text3: Color(hex: "#4b5563"),
                raised: Color.black.opacity(0.065),
                pressed: Color.black.opacity(0.13),
                rim: Color.black.opacity(0.18),
                accent: accent,
                onAccent: onAccentColor,
                mascotEyeInkHex: "#111318"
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
                onAccent: onAccentColor,
                mascotEyeInkHex: "#ffffff"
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
    var cornerRadius: CGFloat = 13
    var dockMode: NotchDockMode = .topDocked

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
        let tintColor: Color? = {
            switch settings.glassColor {
            case .none: return nil
            case .accent: return palette.accent
            case .custom: return Color(hex: settings.glassCustomHex)
            }
        }()

        let spec = LiquidGlassSurfaceSpec.resolve(
            isLight: palette.isLight,
            liquidGlassTransparency: settings.liquidGlassTransparency,
            glassShine: settings.glassShine,
            hasCustomTint: tintColor != nil,
            isNativeGlassAvailable: LiquidGlassBackdropView.isNativeLiquidGlassAvailable,
            isExpanded: isExpanded
        )

        let baseVeil = palette.isLight
            ? Color(red: 0.96, green: 0.97, blue: 0.995)
            : Color(red: 0.03, green: 0.04, blue: 0.07)

        let normalizedT = (spec.clampedTransparency - LumiSettings.minLiquidGlassTransparency)
            / (LumiSettings.maxLiquidGlassTransparency - LumiSettings.minLiquidGlassTransparency)
        let lightFrostedScrimAlpha = (isExpanded ? 0.52 : 0.46) + (1.0 - normalizedT) * 0.20
        let effectiveVeilAlpha = palette.isLight ? max(spec.veilAlpha, lightFrostedScrimAlpha) : spec.veilAlpha
        // Readability scrim (dark glass): busy/bright windows behind the notch were bleeding through
        // the expanded panel. Scales with the user's Transparency slider (density = 1 - normalizedT)
        // so Frosted/Clear/Crystal presets still differ, but never drops below a legible floor.
        let density = 1.0 - normalizedT
        let darkReadabilityScrimAlpha: Double = palette.isLight
            ? 0
            : (isExpanded ? (0.34 + density * 0.26) : (0.12 + density * 0.18))

        return ZStack {
            LiquidGlassBackdropView(
                isLight: palette.isLight,
                usesClearFallbackMaterial: spec.usesClearFallbackMaterial,
                fallbackBackdropAlpha: CGFloat(spec.fallbackBackdropAlpha)
            )

            baseVeil.opacity(effectiveVeilAlpha)

            // Vertical falloff keeps the glass feel at the rim while the content area stays crisp.
            LinearGradient(
                colors: [
                    Color(red: 0.02, green: 0.025, blue: 0.045).opacity(darkReadabilityScrimAlpha * 0.85),
                    Color(red: 0.02, green: 0.025, blue: 0.045).opacity(darkReadabilityScrimAlpha)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            (tintColor ?? .clear).opacity(tintColor != nil ? spec.customTintAlpha : 0)

            VStack(spacing: 0) {
                LinearGradient(
                    colors: [
                        Color.white,
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 16)
                Spacer(minLength: 0)
            }
            .opacity(spec.topEdgeGlintAlpha)
            .allowsHitTesting(false)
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


/// 1 pt directional specular rim light for Liquid Glass (bright at top-leading, soft at bottom-trailing).
public struct LiquidGlassRimOverlay: View {
    public let shape: NotchCapsuleShape
    public let isLight: Bool
    public let shine: Double
    public let isExpanded: Bool
    public let transparency: Double

    public init(
        shape: NotchCapsuleShape,
        isLight: Bool,
        shine: Double,
        isExpanded: Bool,
        transparency: Double = LumiSettings.defaultLiquidGlassTransparency
    ) {
        self.shape = shape
        self.isLight = isLight
        self.shine = shine
        self.isExpanded = isExpanded
        self.transparency = transparency
    }

    public var body: some View {
        let spec = LiquidGlassSurfaceSpec.resolve(
            isLight: isLight,
            liquidGlassTransparency: transparency,
            glassShine: shine,
            hasCustomTint: false,
            isNativeGlassAvailable: LiquidGlassBackdropView.isNativeLiquidGlassAvailable,
            isExpanded: isExpanded
        )

        let stops: [Gradient.Stop] = isLight
            ? [
                .init(color: Color.white.opacity(spec.rimTopAlpha), location: 0.0),
                .init(color: Color(hex: "#111318").opacity(0.14), location: 0.45),
                .init(color: Color(hex: "#111318").opacity(0.22), location: 1.0)
            ]
            : [
                .init(color: Color.white.opacity(spec.rimTopAlpha), location: 0.0),
                .init(color: Color.white.opacity(spec.rimMidAlpha), location: 0.45),
                .init(color: Color.white.opacity(spec.rimBottomAlpha), location: 1.0)
            ]

        shape
            .stroke(
                LinearGradient(
                    stops: stops,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: isExpanded ? 1.0 : 0.85
            )
            .allowsHitTesting(false)
    }
}
