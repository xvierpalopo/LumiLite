using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using LumiLite.Core.Campus;
using LumiLite.Core.Mascot;

namespace LumiLite.Core.Schedule;

public enum SimasterAuthState
{
    NotFound,
    WaitingForAuthOrVerification,
    AuthenticatedDashboard,
    AuthenticatedSchedulePage,
}

/// <summary>
/// SIMASTER UGM page classifier and schedule parser (parity with macOS <c>SimasterUGMProvider</c>).
/// The sync window stays open while the user is on SSO, captcha or the numeric verification page,
/// and only continues once a positive authenticated-dashboard marker is present.
/// </summary>
public static partial class SimasterPage
{
    public static readonly Uri Portal = new("https://simaster.ugm.ac.id/");
    public static readonly Uri SchedulePage = new("https://simaster.ugm.ac.id/akademik/mhs_jadwal_kuliah/");
    public const string ScheduleContentPath = "/akademik/mhs_jadwal_kuliah/content/";

    private static readonly string[] ChallengePaths = ["/login", "/signin", "/auth", "/logout", "/signout", "/verif", "/otp", "/2fa", "/captcha", "/ftpass", "/registrasi"];

    private static readonly string[] ChallengeMarkers =
    [
        "type=\"password\"", "type='password'", "id=\"captcha\"", "id='captcha'", "name=\"captcha\"", "name='captcha'",
        "captchaview", "signin_proses", "masuk dengan ugm id", "autocomplete=\"one-time-code\"", "autocomplete='one-time-code'",
        "inputmode=\"numeric\"", "inputmode='numeric'", "kode verifikasi", "masukkan angka", "masukkan kode",
    ];

    private static readonly string[] PositiveMarkers =
    [
        "signout_proses", "/ugmfw/signin/signout", "id=\"px-demo-nav\"", "class=\"px-nav-content\"", "id=\"user_tipe_nomor\"",
        "id=\"subcontent-element\"", "/akademik/mhs_jadwal_kuliah", "/portal/beranda", "name=\"sesiid\"", "name='sesiid'",
        "id=\"sesiid\"", "id='sesiid'", "id=\"content-detail\"",
    ];

    public static bool IsNotFoundPage(string title, string htmlOrText)
    {
        var lower = (title + " " + htmlOrText).ToLowerInvariant();
        return (lower.Contains("ugmfw", StringComparison.Ordinal) && lower.Contains("not found", StringComparison.Ordinal))
               || (lower.Contains("404", StringComparison.Ordinal) && lower.Contains("not found", StringComparison.Ordinal))
               || lower.Contains("halaman tidak ditemukan", StringComparison.Ordinal)
               || lower.Contains("error 404", StringComparison.Ordinal);
    }

    public static bool HasLoginOrVerificationChallenge(string path, string html)
    {
        var lowerPath = path.ToLowerInvariant();
        if (ChallengePaths.Any(p => lowerPath.Contains(p, StringComparison.Ordinal))) return true;
        var lowerHtml = html.ToLowerInvariant();
        return ChallengeMarkers.Any(m => lowerHtml.Contains(m, StringComparison.Ordinal)) || ChallengeInput().IsMatch(html);
    }

    public static bool HasPositiveAuthenticatedProof(string html)
    {
        var lower = html.ToLowerInvariant();
        return PositiveMarkers.Any(m => lower.Contains(m, StringComparison.Ordinal));
    }

    public static SimasterAuthState Classify(Uri? url, string title, string html)
    {
        var host = url?.IdnHost.TrimEnd('.').ToLowerInvariant();
        if (host is null || !HostAllowlist.IsHostAllowed(host, ["simaster.ugm.ac.id"])) return SimasterAuthState.WaitingForAuthOrVerification;
        if (IsNotFoundPage(title, CampusText.StripTags(html))) return SimasterAuthState.NotFound;
        var path = url!.AbsolutePath;
        if (HasLoginOrVerificationChallenge(path, html)) return SimasterAuthState.WaitingForAuthOrVerification;
        if (!HasPositiveAuthenticatedProof(html)) return SimasterAuthState.WaitingForAuthOrVerification;
        return path.Contains("/akademik/mhs_jadwal_kuliah", StringComparison.OrdinalIgnoreCase)
            ? SimasterAuthState.AuthenticatedSchedulePage
            : SimasterAuthState.AuthenticatedDashboard;
    }

    public static (IReadOnlyList<ClassSession> Sessions, ScheduleParseDiagnostics Diagnostics) ParseSchedule(string html)
    {
        var sessions = new List<ClassSession>();
        DayOfWeek? activeDay = null;
        var rows = RowOrHeading().Matches(html);
        var rowIdx = -1;
        foreach (Match row in rows)
        {
            rowIdx++;
            var tag = row.Groups[1].Value.ToLowerInvariant();
            var inner = row.Groups[2].Value;
            if (tag.StartsWith('h'))
            {
                activeDay = CampusText.ParseIndonesianWeekday(CampusText.StripTags(inner)) ?? activeDay;
                continue;
            }

            var raw = Cell().Matches(inner).Select(m => m.Groups[2].Value).ToList();
            var cells = raw.Select(CampusText.StripTags).ToList();
            if (cells.Count == 0) continue;
            if (cells.Count == 1 && CampusText.ParseIndonesianWeekday(cells[0]) is { } headerDay)
            {
                activeDay = headerDay;
                continue;
            }

            // Real SIMASTER 8-column table:
            // [0] No | [1] Kode MK | [2] Nama Mata Kuliah | [3] SKS | [4] Kelas | [5] Pengambilan Ke | [6] Dosen | [7] Jadwal Kuliah
            if (raw.Count >= 8 && int.TryParse(cells[0].Trim(' ', '.', '\t'), out _) && cells[2].Length > 0)
            {
                var code = cells[1].Trim();
                var title = cells[2].Trim();
                var className = cells[4].Trim();
                var display = className.Length > 0 && !title.Contains(className, StringComparison.OrdinalIgnoreCase) ? $"{title} ({className})" : title;
                var meetings = ParsePackedCell(raw[7]);
                for (var m = 0; m < meetings.Count; m++)
                {
                    var (day, start, end, location) = meetings[m];
                    sessions.Add(new ClassSession(Id(day, start, code, rowIdx, m), CampusKind.UGM, code, display, day, start, end, location, cells[6].Trim()));
                }

                if (meetings.Count > 0) continue;
            }

            // Generalized packed-schedule scan for 5..9 column variants.
            if (raw.Count >= 4 && TryParsePackedRow(raw, cells, rowIdx, sessions)) continue;

            ParseClassicRow(cells, rowIdx, ref activeDay, sessions);
        }

        sessions.Sort(ClassSession.Compare);
        var diagnostics = new ScheduleParseDiagnostics(TableOpen().Count(html), TrOpen().Count(html), sessions.Count, ExtractSemesterLabel(html));
        return (sessions, diagnostics);
    }

    private static bool TryParsePackedRow(List<string> raw, List<string> cells, int rowIdx, List<ClassSession> sessions)
    {
        for (var idx = raw.Count - 1; idx >= 0; idx--)
        {
            var meetings = ParsePackedCell(raw[idx]);
            if (meetings.Count == 0) continue;
            var remaining = cells.Select((text, i) => (text: text.Trim(), i))
                .Where(t => t.i != idx && t.text.Length > 0 && !(t.i == 0 && int.TryParse(t.text.Trim('.'), out _)))
                .Select(t => t.text)
                .ToList();
            if (remaining.Count == 0) return false;
            var code = string.Empty;
            var name = remaining[0];
            if (remaining.Count >= 2 && CourseCode().Match(remaining[0]) is { Success: true } cm)
            {
                code = cm.Groups[1].Value;
                name = remaining[1];
            }

            var lecturer = remaining[^1] != name ? remaining[^1] : string.Empty;
            for (var m = 0; m < meetings.Count; m++)
            {
                var (day, start, end, location) = meetings[m];
                sessions.Add(new ClassSession(Id(day, start, code, rowIdx, m), CampusKind.UGM, code, name, day, start, end, location, lecturer));
            }

            return true;
        }

        return false;
    }

    private static void ParseClassicRow(List<string> cells, int rowIdx, ref DayOfWeek? activeDay, List<ClassSession> sessions)
    {
        var rowDay = activeDay;
        int? dayCol = null;
        for (var i = 0; i < cells.Count; i++)
        {
            if (cells[i].Length <= 16 && CampusText.ParseIndonesianWeekday(cells[i]) is { } d)
            {
                rowDay = activeDay = d;
                dayCol = i;
                break;
            }
        }

        int? timeCol = null;
        TimeOnly start = default, end = default;
        for (var i = 0; i < cells.Count; i++)
        {
            var tm = TimeRange().Match(cells[i]);
            if (tm.Success && CampusText.ParseTimeToken(tm.Groups[1].Value) is { } s && CampusText.ParseTimeToken(tm.Groups[2].Value) is { } e)
            {
                timeCol = i;
                start = s;
                end = e;
                break;
            }
        }

        if (rowDay is not { } day || timeCol is null) return;
        var remaining = cells.Select((text, i) => (text: text.Trim(), i))
            .Where(t => t.i != dayCol && t.i != timeCol && t.text.Length > 0 && !(t.i == 0 && int.TryParse(t.text, out _)))
            .Select(t => t.text)
            .ToList();
        if (remaining.Count == 0) return;

        string code = string.Empty, name, location = string.Empty, lecturer = string.Empty;
        var first = remaining[0];
        var codeMatch = CourseCode().Match(first);
        if (codeMatch.Success)
        {
            code = codeMatch.Groups[1].Value;
            var rest = first.Replace(code, string.Empty, StringComparison.Ordinal).Trim(' ', '-', '–', '|', ':');
            if (rest.Length > 0)
            {
                name = rest;
                if (remaining.Count >= 2) location = remaining[1];
                if (remaining.Count >= 3) lecturer = remaining[2];
            }
            else if (remaining.Count >= 2)
            {
                name = remaining[1];
                if (remaining.Count >= 3) location = remaining[2];
                if (remaining.Count >= 4) lecturer = remaining[3];
            }
            else
            {
                name = first;
            }
        }
        else
        {
            name = first;
            if (remaining.Count >= 2) location = remaining[1];
            if (remaining.Count >= 3) lecturer = remaining[2];
        }

        if (name.Length == 0) return;
        sessions.Add(new ClassSession(Id(day, start, code, rowIdx, null), CampusKind.UGM, code, name, day, start, end, location, lecturer));
    }

    /// <summary>Parses the packed "Jadwal Kuliah" cell: one meeting per line, e.g. <c>Senin, 07:30-09:10 Ruang K.1.2</c>.</summary>
    public static IReadOnlyList<(DayOfWeek Day, TimeOnly Start, TimeOnly End, string Location)> ParsePackedCell(string rawCellHtml)
    {
        var withNewlines = LineBreakTags().Replace(rawCellHtml, "\n");
        var result = new List<(DayOfWeek, TimeOnly, TimeOnly, string)>();
        foreach (var rawLine in withNewlines.Split('\n'))
        {
            var line = LinePrefix().Replace(CampusText.StripTags(rawLine), string.Empty).Trim();
            if (line.Length == 0) continue;
            var dayWord = LeadingWord().Match(line);
            if (!dayWord.Success || CampusText.ParseIndonesianWeekday(dayWord.Value) is not { } day) continue;
            var tm = TimeRange().Match(line);
            if (!tm.Success || CampusText.ParseTimeToken(tm.Groups[1].Value) is not { } start || CampusText.ParseTimeToken(tm.Groups[2].Value) is not { } end) continue;
            var after = line[(tm.Index + tm.Length)..].Trim();
            var ruang = after.IndexOf("Ruang", StringComparison.OrdinalIgnoreCase);
            var location = ruang >= 0 ? after[(ruang + 5)..].Trim() : after;
            result.Add((day, start, end, location));
        }

        return result;
    }

    private static string? ExtractSemesterLabel(string html)
    {
        if (SemesterMeta().Match(html) is { Success: true } meta && ScheduleParseDiagnostics.SanitizeSemesterLabel(CampusText.DecodeHtml(meta.Groups[1].Value)) is { } a) return a;
        if (SemesterOption().Match(html) is { Success: true } opt && ScheduleParseDiagnostics.SanitizeSemesterLabel(CampusText.StripTags(opt.Groups[1].Value)) is { } b) return b;
        return null;
    }

    private static string Id(DayOfWeek day, TimeOnly start, string code, int rowIdx, int? meeting) =>
        $"ugm-simaster-{(int)day}-{start.Hour}{start.Minute}-{(code.Length == 0 ? rowIdx.ToString(CultureInfo.InvariantCulture) : code)}{(meeting is { } m ? "-" + m.ToString(CultureInfo.InvariantCulture) : string.Empty)}";

    [GeneratedRegex(@"<input\b[^>]*(?:id|name|placeholder)=[""'][^""']*(?:captcha|otp|verif|pin|kode|2fa|mfa|challenge)[^""']*[""'][^>]*>", RegexOptions.IgnoreCase)]
    private static partial Regex ChallengeInput();

    [GeneratedRegex(@"<(h[1-6]|tr)\b[^>]*>([\s\S]*?)<\/\1>", RegexOptions.IgnoreCase)]
    private static partial Regex RowOrHeading();

    [GeneratedRegex(@"<(th|td)\b[^>]*>([\s\S]*?)<\/\1>", RegexOptions.IgnoreCase)]
    private static partial Regex Cell();

    [GeneratedRegex(@"(\d{1,2}[:.]\d{2})(?::\d{2})?\s*(?:-|–|—|s\/d|sd|sampai|to)\s*(\d{1,2}[:.]\d{2})(?::\d{2})?", RegexOptions.IgnoreCase)]
    internal static partial Regex TimeRange();

    [GeneratedRegex(@"\b([A-Z]{2,5}[- ]?\d{3,5}[A-Z]?)\b")]
    private static partial Regex CourseCode();

    [GeneratedRegex(@"<table\b", RegexOptions.IgnoreCase)]
    private static partial Regex TableOpen();

    [GeneratedRegex(@"<tr\b", RegexOptions.IgnoreCase)]
    private static partial Regex TrOpen();

    [GeneratedRegex(@"<(?:br\s*/?|/li|/p|/div)>", RegexOptions.IgnoreCase)]
    private static partial Regex LineBreakTags();

    [GeneratedRegex(@"^(?:[-*•]+|\d+[.)]\s*|hari\s*:\s*)", RegexOptions.IgnoreCase)]
    private static partial Regex LinePrefix();

    [GeneratedRegex(@"^[A-Za-z']+")]
    private static partial Regex LeadingWord();

    [GeneratedRegex(@"<meta\b[^>]*name=[""']lumi-semester[""'][^>]*content=[""']([^""']+)[""'][^>]*>", RegexOptions.IgnoreCase)]
    private static partial Regex SemesterMeta();

    [GeneratedRegex(@"<select\b[^>]*(?:sesiId|sesi_id|semester)[^>]*>[\s\S]*?<option\b[^>]*selected[^>]*>([\s\S]*?)<\/option>", RegexOptions.IgnoreCase)]
    private static partial Regex SemesterOption();
}

/// <summary>SLCM UI <c>/course-plan/me/schedule</c> JSON parser (parity with macOS <c>SlcmUIProvider.parseSchedule</c>).</summary>
public static class SlcmParser
{
    public static IReadOnlyList<ClassSession> Parse(string scheduleJson, string? classesJson = null)
    {
        using var doc = JsonDocument.Parse(scheduleJson);
        var rows = DataArray(doc.RootElement) ?? throw new JsonException("Expected a 'data' array in the SLCM schedule response.");

        var classByCourse = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (!string.IsNullOrWhiteSpace(classesJson))
        {
            try
            {
                using var cdoc = JsonDocument.Parse(classesJson);
                foreach (var item in DataArray(cdoc.RootElement) ?? [])
                {
                    var c = Str(item, "course_name");
                    var k = Str(item, "class_name");
                    if (c.Length > 0 && k.Length > 0) classByCourse[c] = k;
                }
            }
            catch (JsonException)
            {
                // Class names only enrich labels; a malformed classes payload must not drop the schedule.
            }
        }

        var sessions = new List<ClassSession>();
        var idx = -1;
        foreach (var row in rows)
        {
            idx++;
            var course = Str(row, "course_name");
            if (course.Length == 0) continue;

            DayOfWeek day;
            if (row.TryGetProperty("day_code", out var dc) && dc.ValueKind == JsonValueKind.Number && dc.GetInt32() is >= 1 and <= 7)
            {
                // SLCM day_code: 1 = Mon … 6 = Sat, 7 = Sun.
                day = (DayOfWeek)(dc.GetInt32() % 7);
            }
            else if (CampusText.ParseIndonesianWeekday(Str(row, "day_name") is { Length: > 0 } dn ? dn : Str(row, "day")) is { } parsed)
            {
                day = parsed;
            }
            else
            {
                continue;
            }

            if (CampusText.ParseTimeToken(Str(row, "start_time")) is not { } start || CampusText.ParseTimeToken(Str(row, "end_time")) is not { } end) continue;

            var code = Str(row, "course_code");
            var room = new[] { "room", "room_name", "ruang" }.Select(k => Str(row, k)).FirstOrDefault(v => v.Length > 0) ?? string.Empty;
            var direct = Str(row, "class_name");
            var cls = direct.Length > 0 ? direct : classByCourse.GetValueOrDefault(course, string.Empty);
            var display = cls.Length > 0 && !course.Contains(cls, StringComparison.OrdinalIgnoreCase) ? $"{course} ({cls})" : course;
            var lecturer = row.TryGetProperty("lecturer", out var lec) && lec.ValueKind == JsonValueKind.String
                ? lec.GetString()!.Trim()
                : row.TryGetProperty("lecturers", out var lecs) && lecs.ValueKind == JsonValueKind.Array
                    ? string.Join(", ", lecs.EnumerateArray().Where(v => v.ValueKind == JsonValueKind.String).Select(v => v.GetString()))
                    : string.Empty;

            var id = $"ui-slcm-{(int)day}-{start.Hour}{start.Minute}-{(code.Length == 0 ? idx.ToString(CultureInfo.InvariantCulture) : code)}";
            sessions.Add(new ClassSession(id, CampusKind.UI, code, display, day, start, end, room, lecturer));
        }

        sessions.Sort(ClassSession.Compare);
        return sessions;
    }

    private static List<JsonElement>? DataArray(JsonElement root) =>
        root.ValueKind == JsonValueKind.Array ? root.EnumerateArray().ToList()
        : root.ValueKind == JsonValueKind.Object && root.TryGetProperty("data", out var d) && d.ValueKind == JsonValueKind.Array ? d.EnumerateArray().ToList()
        : null;

    private static string Str(JsonElement e, string key) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()!.Trim() : string.Empty;
}

public sealed record SixStatusMetadata(string Nim, string StudentId, string Term, string StudentName);

/// <summary>SIX ITB read-only page parsers (parity with macOS <c>SixITBScheduleProvider</c>).</summary>
public static partial class SixParser
{
    public static readonly Uri Base = new("https://six.itb.ac.id/");
    public static readonly Uri LoginMs365 = new("https://six.itb.ac.id/login/MS365");

    /// <summary>Extracts the student NIM from <c>/home</c>; lecturer accounts are rejected.</summary>
    public static string ParseNim(string homeHtml)
    {
        if (NimLink().Match(homeHtml) is { Success: true } m) return m.Groups[1].Value;
        if (LecturerLink().IsMatch(homeHtml)) throw new FormatException("This SIX account is a lecturer account, not a student account.");
        throw new FormatException("Student NIM link was not found on SIX /home.");
    }

    public static SixStatusMetadata ParseStatus(string statusHtml, string nim)
    {
        var sid = new[] { SidSchedule(), SidTranscript(), SidQuery() }.Select(r => r.Match(statusHtml)).FirstOrDefault(m => m.Success)?.Groups[1].Value
                  ?? throw new FormatException("SIX internal student ID was not found on /statusmhs.");
        var term = Term().Match(statusHtml);
        if (!term.Success) throw new FormatException("Active semester term was not found on /statusmhs.");
        var name = StudentName().Match(statusHtml) is { Success: true } n ? CampusText.StripTags(n.Groups[1].Value) : string.Empty;
        return new SixStatusMetadata(nim, sid, $"{term.Groups[2].Value}-{term.Groups[1].Value}", name);
    }

    public static string WibMonth(DateTimeOffset now) => now.ToOffset(TimeSpan.FromHours(7)).ToString("yyyyMM", CultureInfo.InvariantCulture);

    public static string TimetablePath(SixStatusMetadata meta, DateTimeOffset now) =>
        $"/app/mahasiswa:{meta.Nim}+{meta.Term}/kelas/jadwal/mahasiswa/{meta.StudentId}?bulan={WibMonth(now)}";

    /// <summary>Parses the Monday-first monthly timetable grid into deduplicated weekly sessions.</summary>
    public static IReadOnlyList<ClassSession> ParseTimetable(string html)
    {
        var dedup = new Dictionary<string, ClassSession>();
        foreach (Match tr in Tr().Matches(html))
        {
            var tds = Td().Matches(tr.Groups[1].Value);
            if (tds.Count < 5) continue;
            for (var col = 0; col < tds.Count; col++)
            {
                var day = (DayOfWeek)((col + 1) % 7);
                var td = tds[col].Groups[1].Value;

                foreach (Match m in Linked().Matches(td))
                {
                    var divTitle = CampusText.DecodeHtml(m.Groups[1].Value);
                    var kuliah = CampusText.DecodeHtml(m.Groups[3].Value);
                    var linkText = CampusText.StripTags(m.Groups[4].Value);
                    var code = SixCode().Match(kuliah);
                    if (!code.Success || ExtractTime(linkText) is not { } t) continue;
                    var courseCode = code.Groups[1].Value;
                    var courseName = kuliah.Replace(courseCode, string.Empty, StringComparison.Ordinal).Trim();
                    var activity = TrailingParen(divTitle) ?? "Kuliah";
                    Add(dedup, $"itb-six-{(int)day}-{t.Start.Hour}{t.Start.Minute}-{courseCode}", day, t, courseCode, courseName.Length == 0 ? courseCode : courseName, Room(linkText, activity));
                }

                foreach (Match m in Muted().Matches(td))
                {
                    var divTitle = CampusText.DecodeHtml(m.Groups[1].Value);
                    var span = CampusText.StripTags(m.Groups[2].Value);
                    var code = SixCode().Match(span);
                    if (!code.Success || ExtractTime(span) is not { } t) continue;
                    var courseCode = code.Groups[1].Value;
                    var activity = TrailingParen(divTitle) ?? "Kuliah";
                    var courseName = divTitle.Replace($"({activity})", string.Empty, StringComparison.Ordinal).Trim();
                    Add(dedup, $"itb-six-nolink-{(int)day}-{t.Start.Hour}{t.Start.Minute}-{courseCode}", day, t, courseCode, courseName.Length == 0 ? courseCode : courseName, Room(span, activity));
                }
            }
        }

        var list = dedup.Values.ToList();
        list.Sort(ClassSession.Compare);
        return list;
    }

    private static void Add(Dictionary<string, ClassSession> dedup, string id, DayOfWeek day, (TimeOnly Start, TimeOnly End) t, string code, string name, string? room)
    {
        var key = $"{(int)day}|{t.Start}-{t.End}|{code}";
        dedup.TryAdd(key, new ClassSession(id, CampusKind.ITB, code, name, day, t.Start, t.End, room ?? string.Empty, string.Empty));
    }

    private static (TimeOnly Start, TimeOnly End)? ExtractTime(string text)
    {
        var m = SixTime().Match(text);
        if (!m.Success) return null;
        int G(int i) => int.Parse(m.Groups[i].Value, CultureInfo.InvariantCulture);
        if (G(1) > 23 || G(2) > 59 || G(3) > 23 || G(4) > 59) return null;
        return (new TimeOnly(G(1), G(2)), new TimeOnly(G(3), G(4)));
    }

    private static string? TrailingParen(string text)
    {
        var open = text.LastIndexOf('(');
        var close = text.LastIndexOf(')');
        if (open < 0 || close <= open) return null;
        var content = text[(open + 1)..close].Trim();
        return content.Length == 0 ? null : content;
    }

    private static string? Room(string text, string activity)
    {
        var marker = "(" + activity;
        var at = text.LastIndexOf(marker, StringComparison.OrdinalIgnoreCase);
        if (at < 0) return null;
        var tail = text[(at + marker.Length)..];
        var close = tail.IndexOf(')');
        if (close < 0) return null;
        var room = tail[..close].Trim();
        return room.Length == 0 ? null : room;
    }

    [GeneratedRegex(@"(?:\/app\/|[?&]context=)mahasiswa:(\d+)", RegexOptions.IgnoreCase)]
    private static partial Regex NimLink();

    [GeneratedRegex(@"(?:\/app\/|[?&]context=)dosen:", RegexOptions.IgnoreCase)]
    private static partial Regex LecturerLink();

    [GeneratedRegex(@"\/kelas\/jadwal\/mahasiswa\/(\d+)", RegexOptions.IgnoreCase)]
    private static partial Regex SidSchedule();

    [GeneratedRegex(@"\/transkrip\/(?:historis|kurikulum)\/(\d+)", RegexOptions.IgnoreCase)]
    private static partial Regex SidTranscript();

    [GeneratedRegex(@"[?&]mahasiswa_id=(\d+)", RegexOptions.IgnoreCase)]
    private static partial Regex SidQuery();

    [GeneratedRegex(@"\b([123])\s*-\s*(\d{4})\s*\/\s*(\d{4})\b")]
    private static partial Regex Term();

    [GeneratedRegex(@"<a\b[^>]*class=""[^""]*dropdown-toggle[^""]*""[^>]*>[\s\S]*?fa-user-circle-o[\s\S]*?<\/i>([\s\S]*?)<\/a>", RegexOptions.IgnoreCase)]
    private static partial Regex StudentName();

    [GeneratedRegex(@"<tr\b[^>]*>([\s\S]*?)<\/tr>", RegexOptions.IgnoreCase)]
    private static partial Regex Tr();

    [GeneratedRegex(@"<td\b[^>]*>([\s\S]*?)<\/td>", RegexOptions.IgnoreCase)]
    private static partial Regex Td();

    [GeneratedRegex(@"<div\b[^>]*title=""([^""]*)""[^>]*>[\s\S]*?<a\b[^>]*data-url=""[^""]*\/pertemuan\/(\d+)[^""]*""[^>]*data-kuliah=""([^""]*)""[^>]*>([\s\S]*?)<\/a>[\s\S]*?<\/div>", RegexOptions.IgnoreCase)]
    private static partial Regex Linked();

    [GeneratedRegex(@"<div\b[^>]*title=""([^""]*)""[^>]*>\s*<span\b[^>]*class=""[^""]*text-muted[^""]*""[^>]*>([\s\S]*?)<\/span>\s*<\/div>", RegexOptions.IgnoreCase)]
    private static partial Regex Muted();

    [GeneratedRegex(@"(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})")]
    private static partial Regex SixTime();

    [GeneratedRegex(@"\b([A-Z]{2}\d{4})\b")]
    private static partial Regex SixCode();
}

/// <summary>Moodle dashboard capture: <c>/lib/ajax/service.php</c> batch JSON first, <c>/my/</c> DOM as fallback.</summary>
public static partial class MoodleDashboard
{
    public static (IReadOnlyList<AcademicDeadline> Deadlines, bool UsedDomFallback) ParseCapture(IEnumerable<string> ajaxPayloads, string? fallbackHtml, string source, Uri site, DateTimeOffset now)
    {
        foreach (var payload in ajaxPayloads)
        {
            var parsed = ParseAjax(payload, source);
            if (parsed is not null) return (parsed, false);
        }

        return (ParseDomFallback(fallbackHtml ?? string.Empty, source, site, now), true);
    }

    /// <summary>Returns null when the payload is an error envelope or its schema changed (so the DOM fallback runs).</summary>
    public static IReadOnlyList<AcademicDeadline>? ParseAjax(string json, string source)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            var candidates = new List<JsonElement>();
            if (root.ValueKind == JsonValueKind.Array)
            {
                foreach (var entry in root.EnumerateArray())
                {
                    var isError = entry.ValueKind == JsonValueKind.Object && entry.TryGetProperty("error", out var err) && err.ValueKind != JsonValueKind.False;
                    if (!isError && entry.ValueKind == JsonValueKind.Object && entry.TryGetProperty("data", out var data)) candidates.Add(data);
                }
            }
            else if (root.ValueKind == JsonValueKind.Object)
            {
                if (root.TryGetProperty("error", out var err) && err.ValueKind == JsonValueKind.True) return null;
                candidates.Add(root.TryGetProperty("data", out var data) ? data : root);
            }

            foreach (var c in candidates)
            {
                if (c.ValueKind == JsonValueKind.Object && c.TryGetProperty("events", out var events) && events.ValueKind == JsonValueKind.Array)
                {
                    return MoodleClient.ParseActionEvents(c.GetRawText(), source).Events.OrderBy(d => d.DueAt).ToList();
                }
            }

            return null;
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or KeyNotFoundException or FormatException)
        {
            return null;
        }
    }

    public static IReadOnlyList<AcademicDeadline> ParseDomFallback(string html, string source, Uri site, DateTimeOffset now)
    {
        var byId = new Dictionary<string, AcademicDeadline>();
        var idx = -1;
        foreach (Match block in EventBlock().Matches(html))
        {
            idx++;
            var text = block.Value;
            var link = EventLink().Match(text);
            if (!link.Success) continue;
            var title = CampusText.StripTags(link.Groups[2].Value);
            if (title.Length == 0) continue;

            DateTimeOffset? due = null;
            if (Timestamp().Match(text) is { Success: true } ts && long.TryParse(ts.Groups[1].Value, out var epoch))
            {
                due = DateTimeOffset.FromUnixTimeSeconds(epoch);
            }
            else if (IsoTime().Match(text) is { Success: true } iso && DateTimeOffset.TryParse(iso.Groups[1].Value, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var parsedIso))
            {
                due = parsedIso;
            }
            else if (DateText().Match(text) is { Success: true } dt && DateTimeOffset.TryParse($"{dt.Groups[1].Value}T{dt.Groups[2].Value}:{(dt.Groups[3].Success ? dt.Groups[3].Value : "00")}+07:00", CultureInfo.InvariantCulture, DateTimeStyles.None, out var parsedText))
            {
                due = parsedText;
            }

            if (due is not { } d || d < now.AddDays(-7)) continue;
            var course = Small().Match(text) is { Success: true } s ? CampusText.StripTags(s.Groups[1].Value) : string.Empty;
            var id = EventId().Match(text) is { Success: true } e ? $"{source}:dom-event-{e.Groups[1].Value}" : $"{source}:dom-item-{idx}-{d.ToUnixTimeSeconds()}";
            byId[id] = new AcademicDeadline(id, title, course, d, false, source);
        }

        return byId.Values.OrderBy(x => x.DueAt).ThenBy(x => x.Title, StringComparer.Ordinal).ToList();
    }

    [GeneratedRegex(@"<(?:div|li)\b[^>]*(?:data-region=""event-list-item""|data-event-id=""[^""]+""|class=""[^""]*(?:event-name-container|timeline-event-list-item|list-group-item)[^""]*"")[^>]*>[\s\S]*?</(?:div|li)>", RegexOptions.IgnoreCase)]
    private static partial Regex EventBlock();

    [GeneratedRegex(@"<a\b[^>]*href=""([^""]*(?:mod/(?:assign|quiz)/view\.php\?id=\d+|calendar/view\.php[^""]*)?)""[^>]*>([\s\S]*?)</a>", RegexOptions.IgnoreCase)]
    private static partial Regex EventLink();

    [GeneratedRegex(@"data-timestamp=""(\d{9,12})""", RegexOptions.IgnoreCase)]
    private static partial Regex Timestamp();

    [GeneratedRegex(@"<time\b[^>]*datetime=""([^""]+)""[^>]*>", RegexOptions.IgnoreCase)]
    private static partial Regex IsoTime();

    [GeneratedRegex(@"(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2})(?::(\d{2}))?")]
    private static partial Regex DateText();

    [GeneratedRegex(@"<small\b[^>]*>([\s\S]*?)</small>", RegexOptions.IgnoreCase)]
    private static partial Regex Small();

    [GeneratedRegex(@"data-event-id=""(\d+)""", RegexOptions.IgnoreCase)]
    private static partial Regex EventId();
}

/// <summary>Microsoft Teams (Education) assignments payload parser for ITB.</summary>
public static class TeamsAssignmentsParser
{
    public static IReadOnlyList<AcademicDeadline> Parse(string json, DateTimeOffset now)
    {
        var result = new List<AcademicDeadline>();
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            var items = root.ValueKind == JsonValueKind.Array ? root : root.ValueKind == JsonValueKind.Object && root.TryGetProperty("value", out var v) ? v : default;
            if (items.ValueKind != JsonValueKind.Array) return result;
            foreach (var a in items.EnumerateArray())
            {
                if (a.ValueKind != JsonValueKind.Object) continue;
                var id = a.TryGetProperty("id", out var i) && i.ValueKind == JsonValueKind.String ? i.GetString()! : null;
                var title = a.TryGetProperty("displayName", out var n) && n.ValueKind == JsonValueKind.String ? n.GetString()! : null;
                if (id is null || string.IsNullOrWhiteSpace(title)) continue;
                if (!a.TryGetProperty("dueDateTime", out var dueEl) || dueEl.ValueKind != JsonValueKind.String
                    || !DateTimeOffset.TryParse(dueEl.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var due)
                    || due < now.AddDays(-7))
                {
                    continue;
                }

                var status = a.TryGetProperty("status", out var s) && s.ValueKind == JsonValueKind.String ? s.GetString() : null;
                var submitted = status is "submitted" or "returned" or "completed";
                var course = a.TryGetProperty("className", out var c) && c.ValueKind == JsonValueKind.String ? c.GetString()! : "Microsoft Teams";
                result.Add(new AcademicDeadline($"teams:{id}", title.Trim(), course, due, submitted, "Teams"));
            }
        }
        catch (JsonException)
        {
            return result;
        }

        return result.OrderBy(d => d.DueAt).ToList();
    }
}
