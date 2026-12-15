namespace LumiLite.Core.Mascot;

public enum DeadlineUrgencyTier
{
    None,
    Due3d,
    Due2d,
    Due24h,
    Due12h,
    Due6h,
    Due3h,
    Due1h,
    Overdue,
    Submitted,
    AllClear,
}

public enum AppLanguage
{
    En,
    Id,
}

public enum DeadlineCardStyle
{
    Standard,
    Thinking,
    LockInFireball,
}

/// <summary>Threshold mapping and card rules copied 1:1 from Lumi v1.0.5 (<c>U4</c>, <c>XV</c>).</summary>
public static class DeadlineUrgency
{
    public static readonly TimeSpan PillTakeoverBefore = TimeSpan.FromHours(3);
    public static readonly TimeSpan PillTakeoverAfter = TimeSpan.FromMinutes(30);
    public const string DangerTintHex = "#f87171";

    public static DeadlineUrgencyTier From(TimeSpan remaining, bool isSubmitted = false)
    {
        if (isSubmitted) return DeadlineUrgencyTier.Submitted;
        var h = remaining.TotalHours;
        if (remaining <= TimeSpan.Zero) return DeadlineUrgencyTier.Overdue;
        if (h <= 2) return DeadlineUrgencyTier.Due1h;
        if (h <= 4.5) return DeadlineUrgencyTier.Due3h;
        if (h <= 9) return DeadlineUrgencyTier.Due6h;
        if (h <= 18) return DeadlineUrgencyTier.Due12h;
        if (h <= 36) return DeadlineUrgencyTier.Due24h;
        if (h <= 60) return DeadlineUrgencyTier.Due2d;
        if (h <= 96) return DeadlineUrgencyTier.Due3d;
        return DeadlineUrgencyTier.None;
    }

    /// <summary>Calm mode softens due6h/due3h/due1h to the due12h mood.</summary>
    public static DeadlineUrgencyTier EffectiveMood(this DeadlineUrgencyTier tier, bool isCalm) =>
        isCalm && tier is (DeadlineUrgencyTier.Due6h or DeadlineUrgencyTier.Due3h or DeadlineUrgencyTier.Due1h)
            ? DeadlineUrgencyTier.Due12h
            : tier;

    public static bool UsesLockInCard(this DeadlineUrgencyTier tier, bool isCalm) =>
        !isCalm && tier is (DeadlineUrgencyTier.Due3h or DeadlineUrgencyTier.Due1h);

    public static bool UsesThinkingCard(this DeadlineUrgencyTier tier, bool isCalm) =>
        !isCalm && tier == DeadlineUrgencyTier.Due6h;

    public static bool IsCinematicCard(this DeadlineUrgencyTier tier, bool isCalm) =>
        tier.UsesLockInCard(isCalm) || tier.UsesThinkingCard(isCalm);

    public static DeadlineCardStyle CardStyle(this DeadlineUrgencyTier tier, bool isCalm) =>
        tier.UsesLockInCard(isCalm) ? DeadlineCardStyle.LockInFireball
        : tier.UsesThinkingCard(isCalm) ? DeadlineCardStyle.Thinking
        : DeadlineCardStyle.Standard;

    /// <summary>Resting pill takeover is active from 3 h before until 30 min after the due time.</summary>
    public static bool IsPillTakeoverActive(TimeSpan remaining) =>
        remaining <= PillTakeoverBefore && remaining >= -PillTakeoverAfter;

    public static string TintHex(this DeadlineUrgencyTier tier) => tier switch
    {
        DeadlineUrgencyTier.Due3d or DeadlineUrgencyTier.Due2d => "#8ab4ff",
        DeadlineUrgencyTier.Due24h => "#ffd166",
        DeadlineUrgencyTier.Due12h => "#ffb454",
        DeadlineUrgencyTier.Due6h => "#c9c4ff",
        DeadlineUrgencyTier.Due3h or DeadlineUrgencyTier.Due1h => "#ff7a45",
        DeadlineUrgencyTier.Overdue => "#9db4d6",
        DeadlineUrgencyTier.Submitted => "#6ee7a7",
        DeadlineUrgencyTier.AllClear => "#a5f3c4",
        _ => "#ffffff",
    };

    public static string Tagline(this DeadlineUrgencyTier tier, AppLanguage language)
    {
        var id = language == AppLanguage.Id;
        return tier switch
        {
            DeadlineUrgencyTier.Due3d => id ? "masih banyak waktu" : "plenty of time",
            DeadlineUrgencyTier.Due2d => id ? "coba intip hari ini?" : "maybe a peek today?",
            DeadlineUrgencyTier.Due24h => id ? "saatnya bikin rencana" : "time for a plan",
            DeadlineUrgencyTier.Due12h => id ? "pakai kacamata" : "glasses on",
            DeadlineUrgencyTier.Due6h => id ? "duduk tegak, mulai sekarang" : "sit up, start now",
            DeadlineUrgencyTier.Due3h => id ? "singkirkan ponsel" : "phone away",
            DeadlineUrgencyTier.Due1h => id ? "saatnya fokus penuh." : "time to lock in.",
            DeadlineUrgencyTier.Overdue => id ? "sudah lewat tenggat" : "overdue",
            DeadlineUrgencyTier.Submitted => id ? "kerja bagus!" : "well done!",
            DeadlineUrgencyTier.AllClear => id ? "tidak ada tenggat" : "all caught up",
            _ => string.Empty,
        };
    }
}

public sealed record AcademicDeadline(
    string Id,
    string Title,
    string CourseName,
    DateTimeOffset DueAt,
    bool IsSubmitted = false,
    string Source = "");

public sealed record DeadlineAlertState(AcademicDeadline? Deadline, DeadlineUrgencyTier Tier, TimeSpan Remaining);

public static class DeadlineAggregator
{
    /// <summary>
    /// Picks the deadline Lumi should react to: the nearest pending item (overdue items within the
    /// 30-minute takeover grace stay in focus), <c>AllClear</c> when nothing is pending.
    /// </summary>
    public static DeadlineAlertState MostUrgent(IEnumerable<AcademicDeadline> deadlines, DateTimeOffset now)
    {
        var pending = deadlines
            .Where(d => !d.IsSubmitted)
            .Where(d => d.DueAt - now >= -DeadlineUrgency.PillTakeoverAfter)
            .OrderBy(d => d.DueAt)
            .ToList();

        if (pending.Count == 0)
        {
            return new DeadlineAlertState(null, DeadlineUrgencyTier.AllClear, TimeSpan.Zero);
        }

        var next = pending[0];
        var remaining = next.DueAt - now;
        return new DeadlineAlertState(next, DeadlineUrgency.From(remaining), remaining);
    }
}
