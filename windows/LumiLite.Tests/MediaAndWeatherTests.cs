using System.Net;
using LumiLite.Core.Media;
using LumiLite.Core.Weather;

namespace LumiLite.Tests;

public class MediaAndWeatherTests
{
    [Fact]
    public void ParsesLrcWithOffsetMultiTimestampsAndSorting()
    {
        const string lrc = "[ar:Someone]\n[offset:+500]\n[00:12.50]second\n[00:05.00][00:20.1]chorus\n\n[01:02.345]last";
        var lines = LrcParser.Parse(lrc);
        Assert.Equal(4, lines.Count);
        Assert.Equal(("chorus", 4.5), (lines[0].Text, lines[0].TimeSeconds));
        Assert.Equal(12.0, lines[1].TimeSeconds, 3);
        Assert.Equal(19.6, lines[2].TimeSeconds, 3);
        Assert.Equal(61.845, lines[3].TimeSeconds, 3);
        Assert.Equal([0, 1, 2, 3], lines.Select(l => l.Index));
    }

    [Fact]
    public void ActiveLineUsesBinarySearch()
    {
        var lines = LrcParser.Parse("[00:01.00]a\n[00:05.00]b\n[00:09.00]c");
        Assert.Null(LrcParser.ActiveLineIndex(lines, 0.5));
        Assert.Equal(0, LrcParser.ActiveLineIndex(lines, 1));
        Assert.Equal(1, LrcParser.ActiveLineIndex(lines, 8.99));
        Assert.Equal(2, LrcParser.ActiveLineIndex(lines, 100));
        Assert.Empty(LrcParser.Parse(null));
    }

    [Theory]
    [InlineData("Song (2011 Remaster)", "Song")]
    [InlineData("Song - Live at Wembley", "Song")]
    [InlineData("Song [Sped Up] (feat. X)", "Song")]
    [InlineData("Song (Interlude)", "Song (Interlude)")]
    [InlineData("  Spaced   Title ", "Spaced Title")]
    public void NormalizesTitles(string raw, string expected) => Assert.Equal(expected, TrackNormalizer.NormalizeTitle(raw));

    [Theory]
    [InlineData("Artist A, Artist B", "Artist A")]
    [InlineData("Artist feat. Guest", "Artist")]
    [InlineData("Solo", "Solo")]
    public void NormalizesArtists(string raw, string expected) => Assert.Equal(expected, TrackNormalizer.NormalizeArtist(raw));

    [Fact]
    public void DetectsSpotifyAds()
    {
        Assert.True(TrackNormalizer.IsAdvertisement("Advertisement", ""));
        Assert.True(TrackNormalizer.IsAdvertisement("Spotify Free", " "));
        Assert.False(TrackNormalizer.IsAdvertisement("Advertisement", "Band"));
    }

    [Fact]
    public void SelectsClosestSyncedCandidateWithinTolerance()
    {
        var best = LrcLibClient.SelectBestSearchCandidate(
        [
            new LrcLibRecord { Id = 1, Duration = 200, SyncedLyrics = "" },
            new LrcLibRecord { Id = 2, Duration = 207, SyncedLyrics = "[00:01]x" },
            new LrcLibRecord { Id = 3, Duration = 203, SyncedLyrics = "[00:01]y" },
            new LrcLibRecord { Id = 3, Duration = 203, SyncedLyrics = "[00:01]dup" },
            new LrcLibRecord { Id = 4, Duration = 250, SyncedLyrics = "[00:01]z" },
        ], 200);
        Assert.Equal(3, best!.Id);
        Assert.Null(LrcLibClient.SelectBestSearchCandidate([new LrcLibRecord { Id = 9, Duration = 300, SyncedLyrics = "[00:01]a" }], 200));
    }

    [Fact]
    public void BuildsLrcLibUris()
    {
        var uri = LrcLibClient.BuildGetUri("Hello World", "A&B", 199.6);
        Assert.Equal("https://lrclib.net/api/get?track_name=Hello%20World&artist_name=A%26B&duration=200", uri.AbsoluteUri);
    }

    [Fact]
    public async Task LookupFallsBackToNormalizedThenSearch()
    {
        var handler = new StubHandler(req =>
        {
            var url = req.RequestUri!.ToString();
            if (url.Contains("/get?")) return (HttpStatusCode.NotFound, "{}");
            if (url.Contains("search?track_name")) return (HttpStatusCode.OK, """[{"id":7,"duration":181,"syncedLyrics":"[00:01.00]hi"}]""");
            return (HttpStatusCode.OK, "[]");
        });
        var client = new LrcLibClient(new HttpClient(handler));
        var record = await client.FindLyricsAsync("Track (Remastered 2009)", "Band, Other", 180);
        Assert.Equal(7, record!.Id);
        Assert.Equal(4, handler.Requests.Count);

        await client.FindLyricsAsync("Track (Remastered 2009)", "Band, Other", 180);
        Assert.Equal(4, handler.Requests.Count); // cached
        Assert.Null(await client.FindLyricsAsync("Advertisement", "", 30));
    }

    [Fact]
    public void PlaybackClockInterpolatesAndRebasesOnDrift()
    {
        var t0 = DateTimeOffset.UnixEpoch;
        var clock = new PlaybackClock();
        Assert.True(clock.Report(10, true, t0));
        Assert.Equal(15, clock.PositionAt(t0.AddSeconds(5)), 3);
        Assert.False(clock.Report(15.3, true, t0.AddSeconds(5)));
        Assert.True(clock.Report(30, true, t0.AddSeconds(5)));
        clock.Seek(60, t0.AddSeconds(6));
        Assert.False(clock.Report(31, true, t0.AddSeconds(6.5)));
        Assert.Equal(60.5, clock.PositionAt(t0.AddSeconds(6.5)), 3);
    }

    private static readonly DateTimeOffset T0 = new(2026, 12, 15, 13, 0, 0, TimeSpan.FromHours(7));

    private static IEnumerable<OpenMeteoMinuteSlot> Slots(params double[][] perSlotModels) =>
        perSlotModels.Select((m, i) => new OpenMeteoMinuteSlot(T0.AddMinutes(15 * i), m));

    [Fact]
    public void MergesBmkgIntoEnsembleWithMedianAndChance()
    {
        var bmkg = new[] { new BmkgForecastSlot(T0.AddMinutes(60), 2.4, 61, "Light Rain") };
        var merged = RainEnsembleEngine.Merge(Slots([0, 0, 0.5, 0.5, 0.5, 0.5]), bmkg);
        var slot = Assert.Single(merged);
        Assert.Equal(7, slot.SourceCount);
        Assert.Equal(0.5, slot.MedianMm);
        Assert.Equal(5.0 / 7.0, slot.Chance, 5);
    }

    [Fact]
    public void BmkgOutsideNinetyMinutesIsIgnored()
    {
        var bmkg = new[] { new BmkgForecastSlot(T0.AddMinutes(91), 10, 95, "Thunder") };
        Assert.Equal(2, RainEnsembleEngine.Merge(Slots([0, 0]), bmkg)[0].SourceCount);
    }

    [Fact]
    public void DryGapOfTwoSlotsSplitsRainWindows()
    {
        var merged = new[] { 0.5, 0.0, 0.5, 0.0, 0.0, 2.5 }
            .Select((mm, i) => new MergedRainSlot(T0.AddMinutes(15 * i), mm, mm > 0 ? 0.8 : 0, 7))
            .ToList();
        var windows = RainEnsembleEngine.DetectRainWindows(merged);
        Assert.Equal(2, windows.Count);
        Assert.Equal(T0.AddMinutes(45), windows[0].End);
        Assert.Equal(RainIntensity.Light, windows[0].Intensity);
        Assert.Equal(RainIntensity.Heavy, windows[1].Intensity);
        Assert.Equal(6, windows[1].AgreeingSources);
        Assert.True(windows[1].IsConfident);
    }

    [Theory]
    [InlineData(2.49, RainIntensity.Light)]
    [InlineData(2.5, RainIntensity.Moderate)]
    [InlineData(7.5, RainIntensity.Heavy)]
    public void IntensityBands(double mmPerHour, RainIntensity expected) =>
        Assert.Equal(expected, RainEnsembleEngine.ClassifyIntensity(mmPerHour));

    [Fact]
    public void AlertHeadlinesAndUmbrellaPrompt()
    {
        var window = new RainWindow(T0.AddMinutes(40), T0.AddMinutes(100), 4, 0.86, RainIntensity.Moderate, 6, 7);
        var alert = RainEnsembleEngine.BuildAlert([window], T0, "Basis Data", T0.AddHours(1));
        Assert.Equal("Rain in 40 minutes (moderate), easing around 14:40.", alert.Headline);
        Assert.Equal("Bring an umbrella to Basis Data", alert.UmbrellaClassPrompt);

        var unsure = window with { MaxChance = 0.4, AgreeingSources = 3 };
        Assert.Equal("Moderate Rain possible in 40 minutes (3 of 7 forecasts), until about 14:40.", RainEnsembleEngine.BuildAlert([unsure], T0).Headline);

        Assert.Equal("No rain expected for the next 8 hours", RainEnsembleEngine.BuildAlert([], T0).Headline);
    }

    [Theory]
    [InlineData(2, "in a few minutes")]
    [InlineData(12, "in 10 minutes")]
    [InlineData(60, "in about an hour")]
    [InlineData(120, "in about 2 hours")]
    [InlineData(150, "in about 2½ hours")]
    public void RelativeTimeText(double minutes, string expected) =>
        Assert.Equal(expected, RainEnsembleEngine.RelativeMinutesText(minutes));

    [Theory]
    [InlineData(50, false)]
    [InlineData(51, true)]
    [InlineData(67, true)]
    [InlineData(71, false)]
    [InlineData(81, true)]
    [InlineData(95, true)]
    public void RainCodePredicate(int code, bool expected) => Assert.Equal(expected, WeatherCodes.IsRainCode(code));

    [Fact]
    public void ParsesBmkgNestedForecastWithWibTimes()
    {
        const string json = """
            {"data":[{"cuaca":[[{"datetime":"2026-12-15T06:00:00Z","tp":1.2,"weather":61,"weather_desc_en":"Light Rain"}],
            [{"local_datetime":"2026-12-15 16:00:00","tp":"0","weather":3}]]}]}
            """;
        var slots = BmkgParser.Parse(json);
        Assert.Equal(2, slots.Count);
        Assert.True(slots[0].IsWet);
        Assert.Equal(new DateTimeOffset(2026, 12, 15, 9, 0, 0, TimeSpan.Zero), slots[1].Time.ToUniversalTime());
        Assert.Empty(BmkgParser.Parse("""{"data":[]}"""));
    }

    [Fact]
    public void EndpointsAndChartMath()
    {
        var uri = WeatherEndpoints.OpenMeteoEnsemble(-6.36, 106.82766);
        Assert.Contains("latitude=-6.36&longitude=106.82766", uri.Query);
        Assert.Contains("past_days=2&forecast_days=7", uri.Query);
        Assert.Contains(WeatherEndpoints.OpenMeteoModels, uri.Query);
        Assert.Equal("https://api.bmkg.go.id/publik/prakiraan-cuaca?adm4=31.71.03.1001", WeatherEndpoints.BmkgForecast("31.71.03.1001").AbsoluteUri);

        Assert.Equal(46, WeatherChartMath.TemperatureY(25, 25, 26));
        Assert.Equal(18, WeatherChartMath.TemperatureY(32, 24, 32));
        var (c1, c2) = WeatherChartMath.BezierControls(0, 10, 50, 30);
        Assert.Equal((25d, 10d, 25d, 30d), (c1.X, c1.Y, c2.X, c2.Y));
    }
}
