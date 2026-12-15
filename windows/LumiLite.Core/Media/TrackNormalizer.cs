using System.Text.RegularExpressions;

namespace LumiLite.Core.Media;

/// <summary>Title/artist normalisation for LRCLIB lookups (<c>Jk</c>, <c>Yk</c>).</summary>
public static partial class TrackNormalizer
{
    private static readonly string[] ModifierKeywords =
    [
        "remaster", "live", "edit", "mix", "remix", "feat", "ft.", "featuring",
        "deluxe", "sped up", "slowed", "acoustic", "mono", "stereo", "version",
        "bonus", "explicit", "clean", "radio", "extended", "instrumental",
        "original", "reissue", "anniversary", "demo", "session",
    ];

    private static readonly string[] ArtistSeparators =
        [",", ";", " feat.", " feat ", " ft.", " ft ", " featuring "];

    [GeneratedRegex(@"\b(19|20)\d{2}\b")]
    private static partial Regex YearRegex();

    [GeneratedRegex(@"\s+")]
    private static partial Regex WhitespaceRegex();

    public static bool IsAdvertisement(string title, string artist)
    {
        if (!string.IsNullOrWhiteSpace(artist))
        {
            return false;
        }

        var t = title.Trim().ToLowerInvariant();
        return t is "advertisement" or "spotify" or "spotify free" or "spotify premium";
    }

    public static string NormalizeTitle(string raw)
    {
        var text = raw.Trim();
        if (text.Length == 0)
        {
            return string.Empty;
        }

        text = StripModifierGroups(text, '(', ')');
        text = StripModifierGroups(text, '[', ']');

        var dash = text.LastIndexOf(" - ", StringComparison.Ordinal);
        if (dash >= 0 && ContainsModifier(text[(dash + 3)..]))
        {
            text = text[..dash];
        }

        var collapsed = WhitespaceRegex().Replace(text, " ").Trim();
        return collapsed.Length == 0 ? raw.Trim() : collapsed;
    }

    public static string NormalizeArtist(string raw)
    {
        var trimmed = raw.Trim();
        if (trimmed.Length == 0)
        {
            return string.Empty;
        }

        var lowered = trimmed.ToLowerInvariant();
        var earliest = trimmed.Length;
        foreach (var sep in ArtistSeparators)
        {
            var idx = lowered.IndexOf(sep, StringComparison.Ordinal);
            if (idx >= 0 && idx < earliest)
            {
                earliest = idx;
            }
        }

        var primary = trimmed[..earliest].Trim();
        return primary.Length == 0 ? trimmed : primary;
    }

    private static string StripModifierGroups(string input, char open, char close)
    {
        var result = input;
        while (true)
        {
            var start = result.IndexOf(open);
            if (start < 0)
            {
                break;
            }

            var end = result.IndexOf(close, start + 1);
            if (end <= start)
            {
                break;
            }

            var inner = result[(start + 1)..end];
            if (!ContainsModifier(inner))
            {
                break;
            }

            result = result.Remove(start, end - start + 1);
        }

        return result;
    }

    private static bool ContainsModifier(string segment)
    {
        var lower = segment.ToLowerInvariant();
        return ModifierKeywords.Any(lower.Contains) || YearRegex().IsMatch(lower);
    }
}
