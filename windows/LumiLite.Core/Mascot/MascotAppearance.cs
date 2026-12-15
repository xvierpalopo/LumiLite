using System.Globalization;

namespace LumiLite.Core.Mascot;

public readonly record struct Rgb(byte R, byte G, byte B)
{
    public static Rgb Parse(string hex)
    {
        var s = hex.Trim().TrimStart('#');
        if (s.Length == 3)
        {
            s = string.Concat(s.Select(c => new string(c, 2)));
        }

        if (s.Length != 6 || !int.TryParse(s, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var value))
        {
            throw new FormatException($"Invalid hex color '{hex}'.");
        }

        return new Rgb((byte)(value >> 16), (byte)((value >> 8) & 0xFF), (byte)(value & 0xFF));
    }

    public static bool TryParse(string? hex, out Rgb color)
    {
        try
        {
            color = Parse(hex ?? string.Empty);
            return true;
        }
        catch (FormatException)
        {
            color = default;
            return false;
        }
    }

    public Rgb Mix(Rgb other, double amount)
    {
        var t = Math.Clamp(amount, 0, 1);
        static byte Lerp(byte a, byte b, double t) => (byte)Math.Round(a + (b - a) * t);
        return new Rgb(Lerp(R, other.R, t), Lerp(G, other.G, t), Lerp(B, other.B, t));
    }

    public string ToHex() => $"#{R:x2}{G:x2}{B:x2}";

    public static readonly Rgb White = new(255, 255, 255);
    public static readonly Rgb Black = new(0, 0, 0);
}

/// <summary>The five appearance presets from Lumi v1.0.5 (<c>MU</c>).</summary>
public sealed record MascotPreset(
    string Name,
    string EyeStyle,
    string EyeHex,
    string BodyHex,
    double Size,
    int EyeGap,
    double Tilt,
    double Glow)
{
    public static readonly IReadOnlyList<MascotPreset> All =
    [
        new("Classic", "spirit", "#ffffff", "#262843", 1.0, 0, 14, 1.0),
        new("Friendly", "soft", "#ffffff", "#262843", 1.05, 0, 0, 1.0),
        new("Sparkly", "star", "#ffe08a", "#1f3a44", 1.0, 1, 0, 1.6),
        new("Sweet", "round", "#ffb3d1", "#43263a", 1.0, 0, 0, 1.2),
        new("Sleepy", "dot", "#9ad7ff", "#2e2e33", 0.95, 2, -6, 0.6),
    ];

    public static MascotPreset Default => All[0];

    public static MascotPreset? Find(string name) =>
        All.FirstOrDefault(p => string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase));
}

/// <summary>Procedural 40×36 pixel-orb palette (<c>qB</c>, <c>JB</c>, rim + aurora rules).</summary>
public static class MascotPalette
{
    public const int GridWidth = 40;
    public const int GridHeight = 36;
    public static readonly TimeSpan FrameInterval = TimeSpan.FromMilliseconds(80);
    public const string DefaultBodyHex = "#262843";

    public static readonly IReadOnlyList<string> DefaultBodyBands =
    [
        "#6f7ca8", "#606d98", "#525e88", "#465178", "#3c4669", "#343c5c", "#2d3450", "#282e48",
    ];

    public static readonly IReadOnlyList<string> AuroraStops = ["#7b6ad8", "#5a8ee8", "#3fd8c4"];

    /// <summary>8 vertical body bands. The stock body colour keeps Lumi's hand-tuned bands.</summary>
    public static IReadOnlyList<string> BodyBands(string bodyHex)
    {
        if (string.Equals(bodyHex.Trim(), DefaultBodyHex, StringComparison.OrdinalIgnoreCase))
        {
            return DefaultBodyBands;
        }

        var baseColor = Rgb.Parse(bodyHex);
        var light = baseColor.Mix(Rgb.White, 0.22);
        var dark = baseColor.Mix(Rgb.Black, 0.50);
        return Enumerable.Range(0, 8).Select(i => light.Mix(dark, i / 7.0).ToHex()).ToArray();
    }

    /// <summary>Outer rim pixels blend toward white: 0.30 in the top half, 0.18 in the bottom half.</summary>
    public static string RimColor(string bandHex, bool isTopHalf) =>
        Rgb.Parse(bandHex).Mix(Rgb.White, isTopHalf ? 0.30 : 0.18).ToHex();

    /// <summary>Aurora shimmer toggles every 8 animation ticks.</summary>
    public static bool AuroraShimmerPhase(long tick) => ((tick >> 3) & 1) == 1;

    /// <summary>Ground-shadow half width shrinks as Lumi jumps.</summary>
    public static double GroundShadowHalfWidth(double lift) => Math.Max(0, 6.5 - lift * 1.1);
}
