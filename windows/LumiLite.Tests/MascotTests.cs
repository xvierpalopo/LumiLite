using LumiLite.Core.Mascot;

namespace LumiLite.Tests;

public class MascotTests
{
    [Theory]
    [InlineData(-1, DeadlineUrgencyTier.Overdue)]
    [InlineData(0, DeadlineUrgencyTier.Overdue)]
    [InlineData(2, DeadlineUrgencyTier.Due1h)]
    [InlineData(4.5, DeadlineUrgencyTier.Due3h)]
    [InlineData(9, DeadlineUrgencyTier.Due6h)]
    [InlineData(18, DeadlineUrgencyTier.Due12h)]
    [InlineData(36, DeadlineUrgencyTier.Due24h)]
    [InlineData(60, DeadlineUrgencyTier.Due2d)]
    [InlineData(96, DeadlineUrgencyTier.Due3d)]
    [InlineData(96.1, DeadlineUrgencyTier.None)]
    public void ThresholdMappingMatchesLumi(double hours, DeadlineUrgencyTier expected) =>
        Assert.Equal(expected, DeadlineUrgency.From(TimeSpan.FromHours(hours)));

    [Fact]
    public void SubmittedWinsOverTime() =>
        Assert.Equal(DeadlineUrgencyTier.Submitted, DeadlineUrgency.From(TimeSpan.FromHours(-5), isSubmitted: true));

    [Theory]
    [InlineData(DeadlineUrgencyTier.Due1h, false, DeadlineCardStyle.LockInFireball)]
    [InlineData(DeadlineUrgencyTier.Due3h, false, DeadlineCardStyle.LockInFireball)]
    [InlineData(DeadlineUrgencyTier.Due6h, false, DeadlineCardStyle.Thinking)]
    [InlineData(DeadlineUrgencyTier.Due6h, true, DeadlineCardStyle.Standard)]
    [InlineData(DeadlineUrgencyTier.Due12h, false, DeadlineCardStyle.Standard)]
    public void CardStyleRules(DeadlineUrgencyTier tier, bool calm, DeadlineCardStyle expected) =>
        Assert.Equal(expected, tier.CardStyle(calm));

    [Fact]
    public void CalmModeSoftensUrgentMoods()
    {
        Assert.Equal(DeadlineUrgencyTier.Due12h, DeadlineUrgencyTier.Due1h.EffectiveMood(isCalm: true));
        Assert.Equal(DeadlineUrgencyTier.Due1h, DeadlineUrgencyTier.Due1h.EffectiveMood(isCalm: false));
        Assert.Equal(DeadlineUrgencyTier.Due24h, DeadlineUrgencyTier.Due24h.EffectiveMood(isCalm: true));
    }

    [Theory]
    [InlineData(181, false)]
    [InlineData(180, true)]
    [InlineData(-30, true)]
    [InlineData(-31, false)]
    public void PillTakeoverWindow(double minutes, bool expected) =>
        Assert.Equal(expected, DeadlineUrgency.IsPillTakeoverActive(TimeSpan.FromMinutes(minutes)));

    [Fact]
    public void TintsAndTaglines()
    {
        Assert.Equal("#ff7a45", DeadlineUrgencyTier.Due1h.TintHex());
        Assert.Equal("#6ee7a7", DeadlineUrgencyTier.Submitted.TintHex());
        Assert.Equal("time to lock in.", DeadlineUrgencyTier.Due1h.Tagline(AppLanguage.En));
        Assert.Equal("saatnya fokus penuh.", DeadlineUrgencyTier.Due1h.Tagline(AppLanguage.Id));
    }

    [Fact]
    public void AggregatorPicksNearestPendingDeadline()
    {
        var now = new DateTimeOffset(2026, 12, 15, 8, 0, 0, TimeSpan.FromHours(7));
        var items = new[]
        {
            new AcademicDeadline("a", "Essay", "MPK", now.AddHours(30)),
            new AcademicDeadline("b", "Lab", "OS", now.AddHours(2), IsSubmitted: true),
            new AcademicDeadline("c", "Quiz", "DB", now.AddHours(5)),
            new AcademicDeadline("d", "Old", "DB", now.AddHours(-2)),
        };

        var state = DeadlineAggregator.MostUrgent(items, now);
        Assert.Equal("c", state.Deadline!.Id);
        Assert.Equal(DeadlineUrgencyTier.Due6h, state.Tier);
    }

    [Fact]
    public void AggregatorReportsAllClear() =>
        Assert.Equal(DeadlineUrgencyTier.AllClear, DeadlineAggregator.MostUrgent([], DateTimeOffset.UtcNow).Tier);

    [Fact]
    public void PresetsMatchLumi()
    {
        Assert.Equal(5, MascotPreset.All.Count);
        var sleepy = MascotPreset.Find("sleepy")!;
        Assert.Equal(("#9ad7ff", "#2e2e33", 0.95, 2, -6.0, 0.6), (sleepy.EyeHex, sleepy.BodyHex, sleepy.Size, sleepy.EyeGap, sleepy.Tilt, sleepy.Glow));
        Assert.Equal("Classic", MascotPreset.Default.Name);
    }

    [Fact]
    public void DefaultBodyKeepsHandTunedBands()
    {
        Assert.Equal("#6f7ca8", MascotPalette.BodyBands("#262843")[0]);
        Assert.Equal(8, MascotPalette.BodyBands("#262843").Count);
    }

    [Fact]
    public void CustomBodyBandsGoFromLightToDark()
    {
        var bands = MascotPalette.BodyBands("#808080");
        Assert.Equal(8, bands.Count);
        Assert.Equal(Rgb.Parse("#808080").Mix(Rgb.White, 0.22).ToHex(), bands[0]);
        Assert.Equal(Rgb.Parse("#808080").Mix(Rgb.Black, 0.5).ToHex(), bands[7]);
        Assert.True(Rgb.Parse(bands[0]).R > Rgb.Parse(bands[7]).R);
    }

    [Fact]
    public void ColorHelpers()
    {
        Assert.Equal(new Rgb(0xff, 0xff, 0xff), Rgb.Parse("#fff"));
        Assert.False(Rgb.TryParse("not-a-color", out _));
        Assert.Equal("#ffffff", MascotPalette.RimColor("#ffffff", isTopHalf: true));
        Assert.True(MascotPalette.AuroraShimmerPhase(8));
        Assert.False(MascotPalette.AuroraShimmerPhase(7));
        Assert.Equal(0, MascotPalette.GroundShadowHalfWidth(10));
        Assert.Equal(80, MascotPalette.FrameInterval.TotalMilliseconds);
    }
}
