using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using LumiLite.Core.Mascot;

namespace LumiLite.Core.Campus;

public enum CampusKind
{
    UI,
    UGM,
    ITB,
}

public enum SubmissionStatus
{
    New,
    Draft,
    Submitted,
    Graded,
}

public sealed record CasValidationResult(bool Success, string? User, IReadOnlyDictionary<string, string> Attributes, string? FailureCode, string? FailureMessage)
{
    public string? Attribute(string name) => Attributes.TryGetValue(name, out var v) ? v : null;
}

/// <summary>SSO UI CAS v2 (<c>sso.ui.ac.id/cas2</c>) loopback login + <c>serviceValidate</c> XML parsing.</summary>
public static partial class SsoUiCas
{
    public static readonly Uri CasBase = new("https://sso.ui.ac.id/cas2/");

    [GeneratedRegex(@"^0[1-8]\.00\.12\.01$")]
    private static partial Regex FasilkomOrgRegex();

    public static string ServiceUrl(int port, string nonce) => $"http://127.0.0.1:{port}/sso?s={Uri.EscapeDataString(nonce)}";

    public static Uri LoginUri(int port, string nonce) =>
        new(CasBase, "login?service=" + Uri.EscapeDataString(ServiceUrl(port, nonce)));

    public static Uri ServiceValidateUri(string ticket, int port, string nonce) =>
        new(CasBase, $"serviceValidate?ticket={Uri.EscapeDataString(ticket)}&service={Uri.EscapeDataString(ServiceUrl(port, nonce))}");

    /// <summary>Fasilkom org codes <c>01.00.12.01</c> … <c>08.00.12.01</c> unlock SCELE + SLCM by default.</summary>
    public static bool IsFasilkom(string? orgCode) => orgCode is not null && FasilkomOrgRegex().IsMatch(orgCode.Trim());

    /// <summary>Parses CAS XML with DTD processing disabled (XXE-safe).</summary>
    public static CasValidationResult Parse(string xml)
    {
        var empty = new Dictionary<string, string>();
        XDocument doc;
        try
        {
            using var reader = XmlReader.Create(new StringReader(xml), new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null });
            doc = XDocument.Load(reader);
        }
        catch (XmlException)
        {
            return new CasValidationResult(false, null, empty, "INVALID_XML", "SSO UI returned an unreadable response.");
        }

        var failure = doc.Descendants().FirstOrDefault(e => e.Name.LocalName == "authenticationFailure");
        if (failure is not null)
        {
            return new CasValidationResult(false, null, empty, (string?)failure.Attribute("code") ?? "UNKNOWN", failure.Value.Trim());
        }

        var success = doc.Descendants().FirstOrDefault(e => e.Name.LocalName == "authenticationSuccess");
        if (success is null)
        {
            return new CasValidationResult(false, null, empty, "NO_RESPONSE", "SSO UI response had no authentication result.");
        }

        var attrs = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var el in success.Descendants().Where(e => !e.HasElements))
        {
            attrs.TryAdd(el.Name.LocalName, el.Value.Trim());
        }

        var user = attrs.GetValueOrDefault("user");
        return new CasValidationResult(!string.IsNullOrEmpty(user), user, attrs, null, null);
    }
}

/// <summary>Moodle Web Services REST shared by SCELE (UI) and eLOK (UGM).</summary>
public static class MoodleRest
{
    public static readonly Uri Scele = new("https://scele.cs.ui.ac.id/");
    public static readonly Uri Emas3 = new("https://emas3.ui.ac.id/");
    public static readonly Uri Elok = new("https://elok.ugm.ac.id/");
    public static readonly TimeSpan BackgroundRefresh = TimeSpan.FromMinutes(10);
    public static readonly TimeSpan MinActiveRefresh = TimeSpan.FromMinutes(2);
    public static readonly int[] ReminderHours = [72, 48, 24, 12, 6, 3, 1];
    public const int ActionEventsLimit = 50;
    public const int ActionEventsMaxPages = 4;

    public static Uri TokenUri(Uri site) => new(site, "login/token.php");
    public static Uri RestUri(Uri site) => new(site, "webservice/rest/server.php");
    public static Uri ManageTokenUri(Uri site) => new(site, "user/managetoken.php");

    public static List<KeyValuePair<string, string>> TokenForm(string username, string password) =>
    [
        new("username", username),
        new("password", password),
        new("service", "moodle_mobile_app"),
    ];

    public static List<KeyValuePair<string, string>> CallForm(string token, string function, params (string Key, string Value)[] args)
    {
        var form = new List<KeyValuePair<string, string>>
        {
            new("wstoken", token),
            new("wsfunction", function),
            new("moodlewsrestformat", "json"),
        };
        form.AddRange(args.Select(a => new KeyValuePair<string, string>(a.Key, a.Value)));
        return form;
    }

    public static (string, string)[] CourseIds(IEnumerable<int> ids) =>
        ids.Select((id, i) => ($"courseids[{i}]", id.ToString(CultureInfo.InvariantCulture))).ToArray();

    public static (string, string)[] ActionEventsWindow(DateTimeOffset now, int? afterEventId = null)
    {
        var args = new List<(string, string)>
        {
            ("timesortfrom", now.AddDays(-7).ToUnixTimeSeconds().ToString(CultureInfo.InvariantCulture)),
            ("timesortto", now.AddDays(14).ToUnixTimeSeconds().ToString(CultureInfo.InvariantCulture)),
            ("limitnum", ActionEventsLimit.ToString(CultureInfo.InvariantCulture)),
        };
        if (afterEventId is { } id) args.Add(("aftereventid", id.ToString(CultureInfo.InvariantCulture)));
        return args.ToArray();
    }

    /// <summary>Detects Moodle error envelopes (<c>{"exception":…,"errorcode":"invalidtoken"}</c> or token.php <c>{"error":…}</c>).</summary>
    public static (bool IsError, string? ErrorCode, string? Message) DetectError(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return (false, null, null);
            if (root.TryGetProperty("exception", out _) || root.TryGetProperty("error", out _))
            {
                var code = root.TryGetProperty("errorcode", out var c) ? c.GetString() : null;
                var msg = root.TryGetProperty("message", out var m) ? m.GetString() : root.TryGetProperty("error", out var e) ? e.GetString() : null;
                return (true, code, msg);
            }
        }
        catch (JsonException)
        {
            return (true, "invalidjson", "Unexpected non-JSON response (captive portal or HTML redirect).");
        }

        return (false, null, null);
    }

    /// <summary><c>mod_assign_get_submission_status</c>: team submission wins, then personal submission; graded overrides.</summary>
    public static SubmissionStatus MapSubmissionStatus(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;

        if (root.TryGetProperty("feedback", out var feedback) && feedback.ValueKind == JsonValueKind.Object &&
            feedback.TryGetProperty("grade", out var grade) && grade.ValueKind == JsonValueKind.Object)
        {
            return SubmissionStatus.Graded;
        }

        if (root.TryGetProperty("lastattempt", out var last) && last.ValueKind == JsonValueKind.Object)
        {
            if (last.TryGetProperty("gradingstatus", out var gs) && gs.GetString() == "graded")
            {
                return SubmissionStatus.Graded;
            }

            string? status = null;
            foreach (var key in new[] { "teamsubmission", "submission" })
            {
                if (last.TryGetProperty(key, out var sub) && sub.ValueKind == JsonValueKind.Object &&
                    sub.TryGetProperty("status", out var st) && st.ValueKind == JsonValueKind.String)
                {
                    status = st.GetString();
                    break;
                }
            }

            return status switch
            {
                "submitted" => SubmissionStatus.Submitted,
                "draft" or "reopened" => SubmissionStatus.Draft,
                _ => SubmissionStatus.New,
            };
        }

        return SubmissionStatus.New;
    }
}

public sealed record EdunexAnswer(bool IsSent, DateTimeOffset? UpdatedAt, DateTimeOffset? VerifiedAt, bool ShowScore, double? Score);

/// <summary>Edunex ITB task/answer rules (itb-campus-spec §1.1).</summary>
public static class Edunex
{
    public static readonly Uri ApiBase = new("https://api-edunex.cognisia.id/");
    private static readonly TimeSpan Wib = TimeSpan.FromHours(7);

    /// <summary><c>is_sent</c> may be bool, 0/1, or "0"/"1".</summary>
    public static bool ParseFlag(JsonElement? value) => value switch
    {
        { ValueKind: JsonValueKind.True } => true,
        { ValueKind: JsonValueKind.Number } v => v.GetDouble() != 0,
        { ValueKind: JsonValueKind.String } v => v.GetString() is "1" or "true" or "True",
        _ => false,
    };

    /// <summary>Answer timestamps are naive WIB (<c>2026-09-16 16:15:33</c>); task timestamps carry an offset.</summary>
    public static DateTimeOffset? ParseTimestamp(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        if (DateTime.TryParseExact(raw, "yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var naive))
        {
            return new DateTimeOffset(naive, Wib);
        }

        return DateTimeOffset.TryParse(raw, CultureInfo.InvariantCulture, DateTimeStyles.None, out var iso) ? iso : null;
    }

    public static SubmissionStatus MapAnswers(IReadOnlyList<EdunexAnswer> answers)
    {
        if (answers.Count == 0) return SubmissionStatus.New;
        var chosen = answers.FirstOrDefault(a => a.IsSent) ?? answers.OrderByDescending(a => a.UpdatedAt ?? DateTimeOffset.MinValue).First();

        if (!chosen.IsSent)
        {
            // Unsent + verified_at = handed back for revision ("Dikembalikan") → still needs work.
            return SubmissionStatus.Draft;
        }

        return chosen.VerifiedAt is not null || (chosen.ShowScore && chosen.Score is { } s && s != 0)
            ? SubmissionStatus.Graded
            : SubmissionStatus.Submitted;
    }

    public static bool IsTakeHomeExam(string? domain) =>
        string.Equals(domain, "uts", StringComparison.OrdinalIgnoreCase) || string.Equals(domain, "uas", StringComparison.OrdinalIgnoreCase);

    /// <summary>Only a 3-segment JWT access token is accepted from <c>localStorage.auth</c>; refresh tokens are discarded.</summary>
    public static string? ExtractAccessToken(string localStorageAuthJson)
    {
        try
        {
            using var doc = JsonDocument.Parse(localStorageAuthJson);
            var token = doc.RootElement.TryGetProperty("accessToken", out var t) ? t.GetString() : null;
            return token is not null && token.Split('.').Length == 3 && token.Split('.').All(p => p.Length > 0) ? token : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    public static AcademicDeadline ToDeadline(string id, string title, string course, DateTimeOffset due, SubmissionStatus status) =>
        new(id, title, course, due, status is SubmissionStatus.Submitted or SubmissionStatus.Graded, "Edunex");
}
