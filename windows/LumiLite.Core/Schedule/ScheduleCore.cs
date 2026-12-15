using System.Globalization;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using LumiLite.Core.Campus;

namespace LumiLite.Core.Schedule;

/// <summary>One weekly class meeting (parity with macOS <c>ClassSession</c>).</summary>
public sealed record ClassSession(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("campus")] CampusKind Campus,
    [property: JsonPropertyName("courseCode")] string CourseCode,
    [property: JsonPropertyName("courseName")] string CourseName,
    [property: JsonPropertyName("weekday")] DayOfWeek Weekday,
    [property: JsonPropertyName("start")] TimeOnly Start,
    [property: JsonPropertyName("end")] TimeOnly End,
    [property: JsonPropertyName("location")] string Location,
    [property: JsonPropertyName("lecturer")] string Lecturer)
{
    public string TimeRangeText => $"{Start:HH\\:mm}–{End:HH\\:mm}";

    internal static int Compare(ClassSession a, ClassSession b)
    {
        var day = DayIndex(a.Weekday).CompareTo(DayIndex(b.Weekday));
        if (day != 0) return day;
        var start = a.Start.CompareTo(b.Start);
        return start != 0 ? start : string.CompareOrdinal(a.CourseName, b.CourseName);
    }

    /// <summary>Monday-first index (Mon = 0 … Sun = 6), matching the Indonesian academic week.</summary>
    public static int DayIndex(DayOfWeek day) => ((int)day + 6) % 7;
}

/// <summary>HTML/text helpers shared by every campus parser (parity with macOS <c>CampusIDResolver</c>).</summary>
public static partial class CampusText
{
    public static DayOfWeek? ParseIndonesianWeekday(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        var s = raw.Trim().ToLowerInvariant().Replace("'", string.Empty, StringComparison.Ordinal).Replace("`", string.Empty, StringComparison.Ordinal);
        if (s.StartsWith("minggu", StringComparison.Ordinal) || s.StartsWith("ahad", StringComparison.Ordinal) || s.StartsWith("sun", StringComparison.Ordinal)) return DayOfWeek.Sunday;
        if (s.StartsWith("senin", StringComparison.Ordinal) || s.StartsWith("mon", StringComparison.Ordinal)) return DayOfWeek.Monday;
        if (s.StartsWith("selasa", StringComparison.Ordinal) || s.StartsWith("tue", StringComparison.Ordinal)) return DayOfWeek.Tuesday;
        if (s.StartsWith("rabu", StringComparison.Ordinal) || s.StartsWith("wed", StringComparison.Ordinal)) return DayOfWeek.Wednesday;
        if (s.StartsWith("kamis", StringComparison.Ordinal) || s.StartsWith("thu", StringComparison.Ordinal)) return DayOfWeek.Thursday;
        if (s.StartsWith("jumat", StringComparison.Ordinal) || s.StartsWith("fri", StringComparison.Ordinal)) return DayOfWeek.Friday;
        if (s.StartsWith("sabtu", StringComparison.Ordinal) || s.StartsWith("sat", StringComparison.Ordinal)) return DayOfWeek.Saturday;
        return null;
    }

    /// <summary>Parses <c>08.00</c>, <c>08:00</c>, <c>8:30</c> or <c>08:00:00</c>.</summary>
    public static TimeOnly? ParseTimeToken(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        var parts = raw.Trim().Replace('.', ':').Split(':');
        if (parts.Length < 2
            || !int.TryParse(parts[0], NumberStyles.None, CultureInfo.InvariantCulture, out var h)
            || !int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out var m)
            || h is < 0 or > 23 || m is < 0 or > 59)
        {
            return null;
        }

        return new TimeOnly(h, m);
    }

    public static string DecodeHtml(string raw)
    {
        var text = raw
            .Replace("&nbsp;", " ", StringComparison.Ordinal)
            .Replace("&amp;", "&", StringComparison.Ordinal)
            .Replace("&lt;", "<", StringComparison.Ordinal)
            .Replace("&gt;", ">", StringComparison.Ordinal)
            .Replace("&quot;", "\"", StringComparison.Ordinal)
            .Replace("&#39;", "'", StringComparison.Ordinal)
            .Replace("&apos;", "'", StringComparison.Ordinal)
            .Replace("&#x27;", "'", StringComparison.Ordinal);
        return Whitespace().Replace(text, " ").Trim();
    }

    public static string StripTags(string raw) => DecodeHtml(Tag().Replace(Break().Replace(raw, " "), string.Empty));

    [GeneratedRegex(@"\s+")]
    private static partial Regex Whitespace();

    [GeneratedRegex(@"<br\s*/?>", RegexOptions.IgnoreCase)]
    private static partial Regex Break();

    [GeneratedRegex(@"<[^>]+>")]
    private static partial Regex Tag();
}

/// <summary>Parser diagnostics shown in the Jadwal tab (counts only, never personal data).</summary>
public sealed partial record ScheduleParseDiagnostics(int TableCount, int RowCount, int ParsedSessionCount, string? SemesterLabel)
{
    /// <summary>Drops placeholder labels, NIM-like digit runs and emails; caps at 48 chars.</summary>
    public static string? SanitizeSemesterLabel(string? raw)
    {
        if (raw is null) return null;
        var collapsed = Spaces().Replace(raw, " ").Trim();
        if (collapsed.Length == 0) return null;
        var lower = collapsed.ToLowerInvariant();
        if (lower.Contains("pilih", StringComparison.Ordinal) || lower is "-" or "--") return null;
        var cleaned = Spaces().Replace(Email().Replace(LongDigits().Replace(collapsed, string.Empty), string.Empty), " ").Trim();
        if (cleaned.Length == 0) return null;
        return cleaned.Length > 48 ? cleaned[..48] : cleaned;
    }

    [GeneratedRegex(@"\s+")]
    private static partial Regex Spaces();

    [GeneratedRegex(@"\b\d{6,}\b")]
    private static partial Regex LongDigits();

    [GeneratedRegex(@"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")]
    private static partial Regex Email();
}

public enum ScheduleScope
{
    Today,
    Week,
}

/// <summary>State behind the Jadwal sub-tab: <c>Today | Week</c> switcher with a Mon–Sat day strip.</summary>
public sealed record WeeklyScheduleView(
    ScheduleScope Scope,
    DayOfWeek SelectedDay,
    DayOfWeek Today,
    IReadOnlyList<ClassSession> Sessions,
    bool IsSynced,
    DateTimeOffset? LastSyncedAt,
    string? SemesterLabel)
{
    /// <summary>The Mon–Sat strip (Sunday is shown only when the campus schedules classes on it).</summary>
    public static readonly IReadOnlyList<DayOfWeek> WeekStrip =
        [DayOfWeek.Monday, DayOfWeek.Tuesday, DayOfWeek.Wednesday, DayOfWeek.Thursday, DayOfWeek.Friday, DayOfWeek.Saturday];

    public DayOfWeek VisibleDay => Scope == ScheduleScope.Today ? Today : SelectedDay;

    public IReadOnlyList<ClassSession> VisibleSessions =>
        Sessions.Where(s => s.Weekday == VisibleDay).OrderBy(s => s.Start).ToList();

    public int CountFor(DayOfWeek day) => Sessions.Count(s => s.Weekday == day);

    /// <summary>The header still reads "synced" with zero classes, so an empty semester is not mistaken for a failure.</summary>
    public string StatusText(DateTimeOffset now)
    {
        if (!IsSynced) return "Not synced yet";
        var ago = LastSyncedAt is { } t ? now - t : TimeSpan.Zero;
        var when = ago.TotalMinutes < 1 ? "just now" : ago.TotalHours < 1 ? $"{(int)ago.TotalMinutes} min ago" : ago.TotalDays < 1 ? $"{(int)ago.TotalHours} h ago" : $"{(int)ago.TotalDays} d ago";
        return Sessions.Count == 0 ? $"Synced {when} · 0 classes" : $"Synced {when} · {Sessions.Count} classes";
    }

    public static string ShortDayName(DayOfWeek day) => day switch
    {
        DayOfWeek.Monday => "Sen",
        DayOfWeek.Tuesday => "Sel",
        DayOfWeek.Wednesday => "Rab",
        DayOfWeek.Thursday => "Kam",
        DayOfWeek.Friday => "Jum",
        DayOfWeek.Saturday => "Sab",
        _ => "Min",
    };
}
