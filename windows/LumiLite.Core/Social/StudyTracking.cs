using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace LumiLite.Core.Social;

public enum LeaderboardWindow
{
    Day = 1,
    Week = 7,
    Month = 30,
}

public sealed record StudyDayRecord(
    [property: JsonPropertyName("user_id")] string UserId,
    [property: JsonPropertyName("day")] string Day,
    [property: JsonPropertyName("minutes")] int Minutes);

public sealed record LeaderboardEntry(string UserId, string DisplayName, int Minutes, int StreakDays, int Rank, bool IsCurrentUser);

public static class StudyDayKey
{
    public static string For(DateOnly day) => day.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    public static string For(DateTimeOffset localTime) => For(DateOnly.FromDateTime(localTime.DateTime));

    public static DateOnly? Parse(string key) =>
        DateOnly.TryParseExact(key, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d : null;
}

/// <summary>Client-side leaderboard + streaks (<c>nl</c>, lumi-social-spec §3.3).</summary>
public static class StudyLeaderboardCalculator
{
    public static int CurrentStreak(IReadOnlyDictionary<string, int> minutesByDay, DateOnly today)
    {
        int Minutes(DateOnly d) => minutesByDay.TryGetValue(StudyDayKey.For(d), out var m) ? m : 0;

        DateOnly cursor;
        if (Minutes(today) > 0) cursor = today;
        else if (Minutes(today.AddDays(-1)) > 0) cursor = today.AddDays(-1);
        else return 0;

        var streak = 0;
        while (Minutes(cursor) > 0)
        {
            streak++;
            cursor = cursor.AddDays(-1);
        }

        return streak;
    }

    public static int LongestStreak(IReadOnlyDictionary<string, int> minutesByDay)
    {
        var days = minutesByDay.Where(p => p.Value > 0).Select(p => StudyDayKey.Parse(p.Key)).OfType<DateOnly>().OrderBy(d => d).ToList();
        if (days.Count == 0) return 0;
        int longest = 1, current = 1;
        for (var i = 1; i < days.Count; i++)
        {
            var diff = days[i].DayNumber - days[i - 1].DayNumber;
            if (diff == 1) longest = Math.Max(longest, ++current);
            else if (diff > 1) current = 1;
        }

        return longest;
    }

    public static IReadOnlyList<LeaderboardEntry> Compute(
        LeaderboardWindow window,
        IEnumerable<StudyDayRecord> records,
        IReadOnlyDictionary<string, string> displayNames,
        string currentUserId,
        DateOnly today,
        IReadOnlyCollection<string>? participantIds = null)
    {
        var cutoff = StudyDayKey.For(today.AddDays(-((int)window - 1)));
        var todayKey = StudyDayKey.For(today);

        var byUser = new Dictionary<string, Dictionary<string, int>>();
        foreach (var r in records)
        {
            if (!byUser.TryGetValue(r.UserId, out var map)) byUser[r.UserId] = map = new Dictionary<string, int>();
            map[r.Day] = map.GetValueOrDefault(r.Day) + Math.Max(0, r.Minutes);
        }

        var users = participantIds is not null
            ? new HashSet<string>(participantIds)
            : new HashSet<string>(byUser.Keys.Concat(displayNames.Keys));

        return users
            .Select(uid =>
            {
                var map = byUser.GetValueOrDefault(uid) ?? new Dictionary<string, int>();
                var minutes = map.Where(p => string.CompareOrdinal(p.Key, cutoff) >= 0 && string.CompareOrdinal(p.Key, todayKey) <= 0).Sum(p => p.Value);
                var name = displayNames.GetValueOrDefault(uid) ?? (uid == currentUserId ? "You" : uid);
                return (uid, name, minutes, streak: CurrentStreak(map, today));
            })
            .OrderByDescending(r => r.minutes)
            .ThenByDescending(r => r.streak)
            .ThenBy(r => r.name, StringComparer.OrdinalIgnoreCase)
            .Select((r, i) => new LeaderboardEntry(r.uid, r.name, r.minutes, r.streak, i + 1, r.uid == currentUserId))
            .ToList();
    }
}

public static class PresenceRules
{
    public static readonly TimeSpan OfflineAfter = TimeSpan.FromSeconds(180);
    public static readonly TimeSpan ActivityFreshFor = TimeSpan.FromSeconds(600);
    public static readonly TimeSpan LastSeenHeartbeat = TimeSpan.FromSeconds(60);
    public const string OfflineEpochIso = "1970-01-01T00:00:00.000Z";

    public static bool IsOffline(string? presence, DateTimeOffset? lastSeen, DateTimeOffset now) =>
        presence == "invisible" || lastSeen is null || now - lastSeen.Value > OfflineAfter;

    public static bool IsActivityFresh(DateTimeOffset? updatedAt, DateTimeOffset now) =>
        updatedAt is { } u && u > now - ActivityFreshFor;
}

/// <summary>Builds the exact PostgREST payloads for study tracking with the spec clamps.</summary>
public static class StudyPayloads
{
    public const int MaxDayMinutes = 960;
    public const int MaxSessionMinutes = 600;
    public const int MaxLabelLength = 60;
    public const int MaxNoteLength = 140;

    /// <summary>Returns null when the upsert must be skipped (privacy off or nothing studied).</summary>
    public static Dictionary<string, object?>? StudyDay(string userId, DateOnly day, int minutes, IReadOnlyDictionary<string, int>? subjects, bool shareStudy, bool includeSubjects = true)
    {
        if (!shareStudy || minutes <= 0) return null;
        var payload = new Dictionary<string, object?>
        {
            ["user_id"] = userId,
            ["day"] = StudyDayKey.For(day),
            ["minutes"] = Math.Min(MaxDayMinutes, minutes),
        };
        if (includeSubjects && subjects is { Count: > 0 })
        {
            payload["subjects"] = subjects;
        }

        return payload;
    }

    public static Dictionary<string, object?>? StudySession(string userId, string label, DateTimeOffset startedAt, int minutes, string? note, string? groupId = null)
    {
        if (minutes < 1) return null;
        var trimmedNote = string.IsNullOrWhiteSpace(note) ? null : Truncate(note.Trim(), MaxNoteLength);
        return new Dictionary<string, object?>
        {
            ["user_id"] = userId,
            ["label"] = Truncate(label.Trim(), MaxLabelLength),
            ["started_at"] = startedAt.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture),
            ["minutes"] = Math.Min(MaxSessionMinutes, minutes),
            ["together"] = groupId is not null,
            ["gid"] = groupId,
            ["note"] = trimmedNote,
        };
    }

    private static string Truncate(string s, int max) => s.Length > max ? s[..max] : s;
}

/// <summary>PostgREST client for study tracking (<c>/rest/v1/study_days</c>, <c>study_sessions</c>, <c>profiles</c>).</summary>
public sealed class SeeLumiSocialClient
{
    private readonly HttpClient _http;
    private readonly SeeLumiApiConfig _config;

    public SeeLumiSocialClient(HttpClient http, SeeLumiApiConfig config)
    {
        _http = http;
        _config = config;
    }

    public async Task UpsertStudyDayAsync(SocialSession session, DateOnly day, int minutes, IReadOnlyDictionary<string, int>? subjects, bool shareStudy, CancellationToken ct = default)
    {
        var payload = StudyPayloads.StudyDay(session.UserId, day, minutes, subjects, shareStudy);
        if (payload is null) return;
        try
        {
            await SendAsync(HttpMethod.Post, "study_days?on_conflict=user_id,day", payload, session, "resolution=merge-duplicates,return=minimal", ct).ConfigureAwait(false);
        }
        catch (SocialException ex) when (payload.ContainsKey("subjects") && SocialErrorClassifier.IsMissingSubjectsColumnError(ex.Code, ex.Message))
        {
            var fallback = StudyPayloads.StudyDay(session.UserId, day, minutes, null, shareStudy, includeSubjects: false)!;
            await SendAsync(HttpMethod.Post, "study_days?on_conflict=user_id,day", fallback, session, "resolution=merge-duplicates,return=minimal", ct).ConfigureAwait(false);
        }
    }

    public async Task InsertStudySessionAsync(SocialSession session, string label, DateTimeOffset startedAt, int minutes, string? note, CancellationToken ct = default)
    {
        var payload = StudyPayloads.StudySession(session.UserId, label, startedAt, minutes, note);
        if (payload is null) return;
        await SendAsync(HttpMethod.Post, "study_sessions", payload, session, "return=minimal", ct).ConfigureAwait(false);
    }

    /// <summary>
    /// Reads friends' <c>study_days</c>. With <paramref name="shareStudy"/> off this returns an empty list without
    /// any request: Local Study Tracking Only mode sends zero <c>study_days</c> traffic in either direction.
    /// </summary>
    public async Task<IReadOnlyList<StudyDayRecord>> FetchStudyDaysAsync(SocialSession session, IEnumerable<string> userIds, DateOnly since, bool shareStudy, CancellationToken ct = default)
    {
        if (!shareStudy) return [];
        var ids = string.Join(',', userIds.Select(SanitizeFilterToken).Where(id => id.Length > 0));
        if (ids.Length == 0) return [];
        var json = await SendAsync(HttpMethod.Get, $"study_days?select=user_id,day,minutes&user_id=in.({Uri.EscapeDataString(ids)})&day=gte.{StudyDayKey.For(since)}", null, session, null, ct).ConfigureAwait(false);
        return JsonSerializer.Deserialize<List<StudyDayRecord>>(json) ?? [];
    }

    public async Task<IReadOnlyList<LeaderboardEntry>> FetchLeaderboardAsync(SocialSession session, LeaderboardWindow window, IReadOnlyList<string> participantIds, IReadOnlyDictionary<string, string> displayNames, DateOnly today, bool shareStudy, CancellationToken ct = default)
    {
        var rows = await FetchStudyDaysAsync(session, participantIds, today.AddDays(-60), shareStudy, ct).ConfigureAwait(false);
        return StudyLeaderboardCalculator.Compute(window, rows, displayNames, session.UserId, today, participantIds);
    }

    public async Task<IReadOnlyList<FriendEntry>> FetchFriendsAsync(SocialSession session, IReadOnlyDictionary<string, FriendPresence>? live = null, CancellationToken ct = default)
    {
        var me = SanitizeFilterToken(session.UserId);
        var json = await SendAsync(HttpMethod.Get, $"friendships?select=id,requester,addressee,status&or=(requester.eq.{me},addressee.eq.{me})", null, session, null, ct).ConfigureAwait(false);
        var rows = JsonSerializer.Deserialize<List<FriendshipRow>>(json) ?? [];
        var profiles = await FetchProfilesAsync(session, rows.Select(r => r.PeerId(session.UserId)), ct).ConfigureAwait(false);
        return rows
            .Select(r => new FriendEntry(r, profiles.GetValueOrDefault(r.PeerId(session.UserId)), live?.GetValueOrDefault(r.PeerId(session.UserId))))
            .OrderByDescending(f => f.IsAccepted)
            .ThenByDescending(f => f.LivePresence is not null)
            .ThenBy(f => f.Peer?.Label ?? string.Empty, StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    public async Task<IReadOnlyDictionary<string, SocialProfile>> FetchProfilesAsync(SocialSession session, IEnumerable<string> ids, CancellationToken ct = default)
    {
        var unique = ids.Select(SanitizeFilterToken).Where(i => i.Length > 0).Distinct().ToList();
        if (unique.Count == 0) return new Dictionary<string, SocialProfile>();
        var json = await SendAsync(HttpMethod.Get, $"profiles?select=id,username,display_name,avatar_emoji,presence,last_seen&id=in.({string.Join(',', unique)})", null, session, null, ct).ConfigureAwait(false);
        return (JsonSerializer.Deserialize<List<SocialProfile>>(json) ?? []).GroupBy(p => p.Id).ToDictionary(g => g.Key, g => g.First());
    }

    public async Task<IReadOnlyList<StudyGroup>> FetchGroupsAsync(SocialSession session, CancellationToken ct = default)
    {
        var me = SanitizeFilterToken(session.UserId);
        var mine = JsonSerializer.Deserialize<List<GroupMemberRow>>(await SendAsync(HttpMethod.Get, $"group_members?select=group_id,user_id&user_id=eq.{me}", null, session, null, ct).ConfigureAwait(false)) ?? [];
        var ids = mine.Select(m => SanitizeFilterToken(m.GroupId)).Where(i => i.Length > 0).Distinct().ToList();
        if (ids.Count == 0) return [];
        var list = string.Join(',', ids);
        var groups = JsonSerializer.Deserialize<List<StudyGroup>>(await SendAsync(HttpMethod.Get, $"groups?select=id,name,emoji,invite_code&id=in.({list})", null, session, null, ct).ConfigureAwait(false)) ?? [];
        var members = JsonSerializer.Deserialize<List<GroupMemberRow>>(await SendAsync(HttpMethod.Get, $"group_members?select=group_id,user_id&group_id=in.({list})", null, session, null, ct).ConfigureAwait(false)) ?? [];
        var byGroup = members.GroupBy(m => m.GroupId).ToDictionary(g => g.Key, g => (IReadOnlyList<string>)g.Select(m => m.UserId).ToList());
        return groups.Select(g => g with { MemberIds = byGroup.GetValueOrDefault(g.Id) ?? [session.UserId] }).OrderBy(g => g.Name, StringComparer.OrdinalIgnoreCase).ToList();
    }

    /// <summary>PostgREST filter values are restricted to UUID-ish characters so a crafted id cannot inject operators.</summary>
    public static string SanitizeFilterToken(string? raw) =>
        new((raw ?? string.Empty).Where(c => char.IsAsciiLetterOrDigit(c) || c == '-' || c == '_').ToArray());

    public Task MarkOfflineAsync(SocialSession session, CancellationToken ct = default) =>
        SendAsync(new HttpMethod("PATCH"), $"profiles?id=eq.{Uri.EscapeDataString(session.UserId)}", new Dictionary<string, object?> { ["last_seen"] = PresenceRules.OfflineEpochIso }, session, "return=minimal", ct);

    private async Task<string> SendAsync(HttpMethod method, string relative, object? body, SocialSession session, string? prefer, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(method, new Uri(_config.RestUri, relative));
        SeeLumiAuthClient.ApplyHeaders(request, _config, session.AccessToken);
        if (prefer is not null) request.Headers.TryAddWithoutValidation("Prefer", prefer);
        if (body is not null) request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");

        HttpResponseMessage response;
        try
        {
            response = await _http.SendAsync(request, ct).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is HttpRequestException || (ex is TaskCanceledException && !ct.IsCancellationRequested))
        {
            throw new SocialException(SocialErrorKind.Offline, "Network unavailable.");
        }

        using (response)
        {
            var text = await response.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
            {
                throw SocialErrorClassifier.ClassifyPostgRest((int)response.StatusCode, text);
            }

            return text;
        }
    }
}

/// <summary>Local-first study ledger used when signed out or in Local Study Tracking Only mode.</summary>
public sealed class LocalStudyLedger
{
    [JsonPropertyName("days")]
    public Dictionary<string, Dictionary<string, int>> Days { get; init; } = new();

    public void Add(DateOnly day, string subject, int minutes)
    {
        if (minutes <= 0) return;
        var key = StudyDayKey.For(day);
        if (!Days.TryGetValue(key, out var subjects)) Days[key] = subjects = new Dictionary<string, int>();
        var label = string.IsNullOrWhiteSpace(subject) ? "Focus" : subject.Trim();
        subjects[label] = subjects.GetValueOrDefault(label) + minutes;
    }

    public int MinutesOn(DateOnly day) => Days.TryGetValue(StudyDayKey.For(day), out var s) ? s.Values.Sum() : 0;

    public IReadOnlyDictionary<string, int> MinutesByDay() => Days.ToDictionary(p => p.Key, p => p.Value.Values.Sum());

    public string Serialize() => JsonSerializer.Serialize(this);

    public static LocalStudyLedger Deserialize(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return new LocalStudyLedger();
        try { return JsonSerializer.Deserialize<LocalStudyLedger>(json) ?? new LocalStudyLedger(); }
        catch (JsonException) { return new LocalStudyLedger(); }
    }
}
