using System.Text.Json.Serialization;

namespace LumiLite.Core.Social;

public sealed record SocialProfile(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("username")] string? Username,
    [property: JsonPropertyName("display_name")] string? DisplayName,
    [property: JsonPropertyName("avatar_emoji")] string? AvatarEmoji,
    [property: JsonPropertyName("presence")] string? Presence,
    [property: JsonPropertyName("last_seen")] DateTimeOffset? LastSeen)
{
    public string Label => !string.IsNullOrWhiteSpace(DisplayName) ? DisplayName! : !string.IsNullOrWhiteSpace(Username) ? "@" + Username : "Lumi friend";
}

public sealed record FriendshipRow(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("requester")] string Requester,
    [property: JsonPropertyName("addressee")] string Addressee,
    [property: JsonPropertyName("status")] string Status)
{
    public string PeerId(string me) => Requester == me ? Addressee : Requester;
}

public sealed record FriendEntry(FriendshipRow Row, SocialProfile? Peer, FriendPresence? LivePresence)
{
    public bool IsAccepted => Row.Status == "accepted";

    public string StatusText(DateTimeOffset now)
    {
        if (!IsAccepted) return "Pending request";
        if (LivePresence is { } live) return live.Label is { Length: > 0 } l ? $"Studying · {l}" : "Studying now";
        return PresenceRules.IsOffline(Peer?.Presence, Peer?.LastSeen, now) ? "Offline" : "Online";
    }
}

public sealed record StudyGroup(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("name")] string Name,
    [property: JsonPropertyName("emoji")] string? Emoji,
    [property: JsonPropertyName("invite_code")] string? InviteCode)
{
    [JsonIgnore]
    public IReadOnlyList<string> MemberIds { get; init; } = [];
}

public sealed record GroupMemberRow(
    [property: JsonPropertyName("group_id")] string GroupId,
    [property: JsonPropertyName("user_id")] string UserId);

/// <summary>Numbers behind the Stats sub-tab, computed from the local ledger only.</summary>
public sealed record StudyStats(int TodayMinutes, int WeekMinutes, int MonthMinutes, int CurrentStreak, int LongestStreak, IReadOnlyList<(DateOnly Day, int Minutes)> Last7Days)
{
    public static StudyStats From(LocalStudyLedger ledger, DateOnly today)
    {
        var byDay = ledger.MinutesByDay();
        int Sum(int days) => Enumerable.Range(0, days).Sum(i => byDay.GetValueOrDefault(StudyDayKey.For(today.AddDays(-i))));
        var last7 = Enumerable.Range(0, 7).Select(i => today.AddDays(i - 6)).Select(d => (d, byDay.GetValueOrDefault(StudyDayKey.For(d)))).ToList();
        return new StudyStats(Sum(1), Sum(7), Sum(30), StudyLeaderboardCalculator.CurrentStreak(byDay, today), StudyLeaderboardCalculator.LongestStreak(byDay), last7);
    }
}
