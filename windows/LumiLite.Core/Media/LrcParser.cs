using System.Globalization;
using System.Text.RegularExpressions;

namespace LumiLite.Core.Media;

public sealed record LyricLine(int Index, double TimeSeconds, string Text);

/// <summary>LRC parser with <c>[offset:±ms]</c> and multi-timestamp support (parity with macOS <c>LRCParser</c>).</summary>
public static partial class LrcParser
{
    [GeneratedRegex(@"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]")]
    private static partial Regex TimestampRegex();

    [GeneratedRegex(@"^\[offset:\s*([+-]?\d+)\s*\]$", RegexOptions.IgnoreCase)]
    private static partial Regex OffsetRegex();

    public static IReadOnlyList<LyricLine> Parse(string? lrc)
    {
        if (string.IsNullOrWhiteSpace(lrc))
        {
            return [];
        }

        var offsetMs = 0;
        var entries = new List<(double Time, string Text)>();

        foreach (var raw in lrc.Split(["\r\n", "\n", "\r"], StringSplitOptions.None))
        {
            var line = raw.Trim();
            if (line.Length == 0)
            {
                continue;
            }

            var offset = OffsetRegex().Match(line);
            if (offset.Success && int.TryParse(offset.Groups[1].Value, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var parsedOffset))
            {
                offsetMs = parsedOffset;
                continue;
            }

            var matches = TimestampRegex().Matches(line);
            if (matches.Count == 0)
            {
                continue;
            }

            var text = TimestampRegex().Replace(line, string.Empty).Trim();
            foreach (Match match in matches)
            {
                var minutes = double.Parse(match.Groups[1].Value, CultureInfo.InvariantCulture);
                var seconds = double.Parse(match.Groups[2].Value, CultureInfo.InvariantCulture);
                var fraction = 0.0;
                if (match.Groups[3].Success)
                {
                    var frac = match.Groups[3].Value;
                    var value = double.Parse(frac, CultureInfo.InvariantCulture);
                    fraction = frac.Length switch
                    {
                        1 => value / 10.0,
                        2 => value / 100.0,
                        _ => value / 1000.0,
                    };
                }

                entries.Add((minutes * 60 + seconds + fraction, text));
            }
        }

        var offsetSeconds = offsetMs / 1000.0;
        return entries
            .Select(e => (Time: Math.Max(0, e.Time - offsetSeconds), e.Text))
            .OrderBy(e => e.Time)
            .Select((e, i) => new LyricLine(i, e.Time, e.Text))
            .ToList();
    }

    /// <summary>Binary search for the active line (<c>Zk</c>); null before the first timestamp.</summary>
    public static int? ActiveLineIndex(IReadOnlyList<LyricLine> lines, double positionSeconds)
    {
        if (lines.Count == 0 || positionSeconds < lines[0].TimeSeconds)
        {
            return null;
        }

        int low = 0, high = lines.Count - 1, best = 0;
        while (low <= high)
        {
            var mid = low + (high - low) / 2;
            if (lines[mid].TimeSeconds <= positionSeconds)
            {
                best = mid;
                low = mid + 1;
            }
            else
            {
                high = mid - 1;
            }
        }

        return best;
    }
}
