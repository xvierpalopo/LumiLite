using System.Globalization;
using LumiLite.Core.Mascot;

namespace LumiLite.Core.Appearance;

public enum ThemeMode
{
    Dark,
    Light,
    LiquidGlass,
    LiquidGlassLight,
}

public sealed record GlassPreset(string Name, string NameId, double Transparency);

/// <summary>Theme rules shared by every surface (parity with macOS <c>LumiSettings</c> / <c>ThemePalette</c>).</summary>
public static class ThemeRules
{
    public const double MinLiquidGlassTransparency = 0.15;
    public const double MaxLiquidGlassTransparency = 0.85;
    public const double DefaultLiquidGlassTransparency = 0.68;

    public static readonly IReadOnlyList<GlassPreset> GlassPresets =
    [
        new("Frosted", "Buram", 0.25),
        new("Clear", "Bening", DefaultLiquidGlassTransparency),
        new("Crystal", "Kristal", 0.82),
    ];

    public static double ClampTransparency(double value) =>
        double.IsFinite(value) ? Math.Clamp(value, MinLiquidGlassTransparency, MaxLiquidGlassTransparency) : DefaultLiquidGlassTransparency;

    public static bool IsGlass(ThemeMode mode) => mode is ThemeMode.LiquidGlass or ThemeMode.LiquidGlassLight;

    public static bool IsLightSurface(ThemeMode mode) => mode is ThemeMode.Light or ThemeMode.LiquidGlassLight;

    /// <summary>
    /// Maps the transparency slider to acrylic tint/luminosity opacity. More transparency means a thinner tint,
    /// but light surfaces keep a frosted scrim floor so dark text stays readable (no blurry drop-shadows needed).
    /// </summary>
    public static (float TintOpacity, float LuminosityOpacity) GlassOpacities(ThemeMode mode, double transparency, bool expanded)
    {
        var t = ClampTransparency(transparency);
        var tint = 1.0 - t;
        if (IsLightSurface(mode))
        {
            var scrimFloor = (expanded ? 0.52 : 0.46) + (1.0 - Normalized(t)) * 0.20;
            tint = Math.Max(tint, scrimFloor);
        }

        var luminosity = Math.Clamp(0.35 + tint * 0.55, 0.0, 1.0);
        return ((float)Math.Round(tint, 3), (float)Math.Round(luminosity, 3));
    }

    private static double Normalized(double t) => (t - MinLiquidGlassTransparency) / (MaxLiquidGlassTransparency - MinLiquidGlassTransparency);

    public static ThemeTokens Tokens(ThemeMode mode) => IsLightSurface(mode)
        ? new ThemeTokens("#FFF7F8FB", "#FF101218", "#CC2A2F3A", "#FF2C5BD6", "#14000000", IsLight: true)
        : new ThemeTokens("#F0101118", "#FFFFFFFF", "#B3FFFFFF", "#FF8AB4FF", "#1FFFFFFF", IsLight: false);

    public const string LightSurfaceEyeInkHex = "#17171c";
    public const string LightSurfaceEyeInkDeepHex = "#0d0f14";
    public const string DarkSurfaceEyeInkHex = "#ffffff";

    /// <summary>
    /// Eye ink for the pill/side-tab sprite. Bright or neutral inks switch to a dark ink on light surfaces;
    /// saturated inks are deepened to ~0.30 luminance so they keep their hue. Dark surfaces keep the raw ink.
    /// </summary>
    public static string AdaptiveEyeInkHex(string rawHex, bool isLightSurface, string lightFallbackHex = LightSurfaceEyeInkHex)
    {
        if (!isLightSurface) return rawHex;
        var rgb = Rgb.Parse(rawHex);
        double r = rgb.R / 255.0, g = rgb.G / 255.0, b = rgb.B / 255.0;
        if (Luminance(r, g, b) <= 0.40) return rawHex;
        var max = Math.Max(r, Math.Max(g, b));
        var min = Math.Min(r, Math.Min(g, b));
        if (max - min < 0.14) return lightFallbackHex;
        var sub = 0.75 * min;
        double dr = Math.Max(0, r - sub), dg = Math.Max(0, g - sub), db = Math.Max(0, b - sub);
        var scale = Math.Min(1.0, 0.30 / Math.Max(Luminance(dr, dg, db), 0.01));
        static int C(double v) => (int)Math.Round(Math.Clamp(v, 0, 1) * 255, MidpointRounding.AwayFromZero);
        return string.Create(CultureInfo.InvariantCulture, $"#{C(dr * scale):x2}{C(dg * scale):x2}{C(db * scale):x2}");
    }

    public static double Luminance(double r, double g, double b) => 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// <summary>ARGB hex tokens for one theme.</summary>
public sealed record ThemeTokens(string SurfaceHex, string PrimaryTextHex, string SecondaryTextHex, string AccentHex, string CardHex, bool IsLight);
