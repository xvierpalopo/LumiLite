using System.Text.Json;
using LumiLite.Core.Mascot;

namespace LumiLite.Core.Campus;

public sealed class MoodleException : Exception
{
    public MoodleException(string errorCode, string message) : base(message)
    {
        ErrorCode = errorCode;
    }

    public string ErrorCode { get; }

    /// <summary>CAS-only accounts cannot mint tokens; the UI then asks for a Security Key (Path B).</summary>
    public bool NeedsSecurityKey => ErrorCode is "invalidlogin" or "cannotcreatetoken" or "websvcdenied" or "invalidjson";

    public bool IsInvalidToken => ErrorCode is "invalidtoken" or "accessexception";
}

/// <summary>Read-only Moodle Web Services client for SCELE (UI) and eLOK (UGM).</summary>
public sealed class MoodleClient
{
    private readonly HttpClient _http;

    public MoodleClient(HttpClient http, Uri site)
    {
        _http = http;
        Site = site;
    }

    public Uri Site { get; }

    public async Task<string> RequestTokenAsync(string username, string password, CancellationToken ct = default)
    {
        var json = await PostAsync(MoodleRest.TokenUri(Site), MoodleRest.TokenForm(username, password), ct).ConfigureAwait(false);
        using var doc = JsonDocument.Parse(json);
        return doc.RootElement.TryGetProperty("token", out var t) && t.GetString() is { Length: > 0 } token
            ? token
            : throw new MoodleException("cannotcreatetoken", "The server did not issue a token. Paste a Security Key instead.");
    }

    public async Task<(int UserId, string FullName)> GetSiteInfoAsync(string token, CancellationToken ct = default)
    {
        var json = await CallAsync(token, "core_webservice_get_site_info", [], ct).ConfigureAwait(false);
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        return (root.GetProperty("userid").GetInt32(), root.TryGetProperty("fullname", out var n) ? n.GetString() ?? string.Empty : string.Empty);
    }

    /// <summary><c>core_calendar_get_action_events_by_timesort</c> with <c>aftereventid</c> paging (≤ 4 pages × 50).</summary>
    public async Task<IReadOnlyList<AcademicDeadline>> GetUpcomingDeadlinesAsync(string token, DateTimeOffset now, CancellationToken ct = default)
    {
        var all = new List<AcademicDeadline>();
        int? after = null;
        for (var page = 0; page < MoodleRest.ActionEventsMaxPages; page++)
        {
            var json = await CallAsync(token, "core_calendar_get_action_events_by_timesort", MoodleRest.ActionEventsWindow(now, after), ct).ConfigureAwait(false);
            var (events, lastId) = ParseActionEvents(json, Site.Host);
            all.AddRange(events);
            if (events.Count < MoodleRest.ActionEventsLimit || lastId is null)
            {
                break;
            }

            after = lastId;
        }

        return all.GroupBy(d => d.Id).Select(g => g.First()).OrderBy(d => d.DueAt).ToList();
    }

    public static (List<AcademicDeadline> Events, int? LastId) ParseActionEvents(string json, string source)
    {
        using var doc = JsonDocument.Parse(json);
        var list = new List<AcademicDeadline>();
        int? lastId = null;
        if (!doc.RootElement.TryGetProperty("events", out var events) || events.ValueKind != JsonValueKind.Array)
        {
            return (list, null);
        }

        foreach (var e in events.EnumerateArray())
        {
            var id = e.GetProperty("id").GetInt32();
            lastId = id;
            var name = e.TryGetProperty("name", out var n) ? n.GetString() ?? "Untitled" : "Untitled";
            var course = e.TryGetProperty("course", out var c) && c.ValueKind == JsonValueKind.Object && c.TryGetProperty("fullname", out var f) ? f.GetString() ?? string.Empty : string.Empty;
            var timesort = e.TryGetProperty("timesort", out var ts) ? ts.GetInt64() : 0;

            // Moodle hides the action once a submission is done: "actionable": false or no action means nothing left to do.
            var done = e.TryGetProperty("action", out var action) && action.ValueKind == JsonValueKind.Object &&
                       action.TryGetProperty("actionable", out var actionable) && actionable.ValueKind == JsonValueKind.False;

            list.Add(new AcademicDeadline($"{source}:{id}", name, course, DateTimeOffset.FromUnixTimeSeconds(timesort), done, source));
        }

        return (list, lastId);
    }

    private Task<string> CallAsync(string token, string function, (string, string)[] args, CancellationToken ct) =>
        PostAsync(MoodleRest.RestUri(Site), MoodleRest.CallForm(token, function, args), ct);

    private async Task<string> PostAsync(Uri uri, List<KeyValuePair<string, string>> form, CancellationToken ct)
    {
        using var content = new FormUrlEncodedContent(form);
        using var response = await _http.PostAsync(uri, content, ct).ConfigureAwait(false);
        var text = await response.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        var (isError, code, message) = MoodleRest.DetectError(text);
        if (isError || !response.IsSuccessStatusCode)
        {
            throw new MoodleException(code ?? $"http{(int)response.StatusCode}", message ?? $"Moodle request failed (HTTP {(int)response.StatusCode}).");
        }

        return text;
    }
}
