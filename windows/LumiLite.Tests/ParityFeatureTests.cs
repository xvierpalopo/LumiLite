using System.Net;
using System.Text.Json.Nodes;
using LumiLite.Core.Appearance;
using LumiLite.Core.Mascot;
using LumiLite.Core.Productivity;
using LumiLite.Core.Social;
using LumiLite.Core.Weather;

namespace LumiLite.Tests;

public class ParityFeatureTests
{
    private static readonly SocialSession Session = new() { AccessToken = "at", RefreshToken = "rt", UserId = "u-1", ExpiresAt = DateTimeOffset.UtcNow.AddHours(1) };

    // MARK: - Liquid Glass & eye ink

    [Theory]
    [InlineData(0.0, 0.15)]
    [InlineData(0.15, 0.15)]
    [InlineData(0.5, 0.5)]
    [InlineData(0.85, 0.85)]
    [InlineData(1.0, 0.85)]
    [InlineData(double.NaN, 0.68)]
    [InlineData(double.PositiveInfinity, 0.68)]
    public void LiquidGlassTransparencyIsClamped(double input, double expected) =>
        Assert.Equal(expected, ThemeRules.ClampTransparency(input), 6);

    [Fact]
    public void GlassPresetsAndDefault()
    {
        Assert.Equal(0.68, ThemeRules.DefaultLiquidGlassTransparency);
        Assert.Equal(["Frosted", "Clear", "Crystal"], ThemeRules.GlassPresets.Select(p => p.Name));
        Assert.All(ThemeRules.GlassPresets, p => Assert.Equal(p.Transparency, ThemeRules.ClampTransparency(p.Transparency)));
        Assert.Equal(ThemeRules.DefaultLiquidGlassTransparency, ThemeRules.GlassPresets[1].Transparency);
    }

    [Fact]
    public void LightGlassKeepsAReadableScrimFloor()
    {
        var (darkTint, _) = ThemeRules.GlassOpacities(ThemeMode.LiquidGlass, 0.85, expanded: true);
        var (lightTint, _) = ThemeRules.GlassOpacities(ThemeMode.LiquidGlassLight, 0.85, expanded: true);
        Assert.Equal(0.15f, darkTint, 3);
        Assert.True(lightTint >= 0.52f);
        Assert.True(ThemeRules.IsLightSurface(ThemeMode.LiquidGlassLight));
        Assert.False(ThemeRules.IsLightSurface(ThemeMode.LiquidGlass));
        Assert.True(ThemeRules.Tokens(ThemeMode.Light).IsLight);
    }

    [Fact]
    public void EyeInkTurnsDarkOnLightSurfacesOnly()
    {
        Assert.Equal("#17171c", ThemeRules.AdaptiveEyeInkHex("#ffffff", isLightSurface: true));
        Assert.Equal("#0d0f14", ThemeRules.AdaptiveEyeInkHex("#f0f0f0", isLightSurface: true, ThemeRules.LightSurfaceEyeInkDeepHex));
        Assert.Equal("#ffffff", ThemeRules.AdaptiveEyeInkHex("#ffffff", isLightSurface: false));
        Assert.Equal("#15172b", ThemeRules.AdaptiveEyeInkHex("#15172b", isLightSurface: true));
        var blue = Rgb.Parse(ThemeRules.AdaptiveEyeInkHex("#8ab4ff", isLightSurface: true));
        Assert.True(blue.B > blue.R && blue.B > blue.G, "saturated ink keeps its hue");
        Assert.True(ThemeRules.Luminance(blue.R / 255.0, blue.G / 255.0, blue.B / 255.0) <= 0.31);
    }

    // MARK: - Eye sprites & micro animator

    [Fact]
    public void EyeSpritesAreTheOriginalPixelMatrices()
    {
        Assert.Equal([".....", "ww...", ".www."], EyeSprites.Sprite("sharp"));
        Assert.Equal(EyeSprites.Sprite("sharp"), EyeSprites.Sprite("unknown"));
        var cells = EyeSprites.Cells("sharp");
        Assert.Equal(10, cells.Count);
        var left = cells.Where(c => c.X < 8).ToList();
        var right = cells.Where(c => c.X >= 8).ToList();
        Assert.Equal(left.Count, right.Count);
        Assert.Contains((left.Min(c => c.X), 1), left);
        Assert.Contains((right.Max(c => c.X), 1), right);
        Assert.All(EyeSprites.Cells("sharp", gazeOffsetX: 3), c => Assert.Contains((c.X - 3, c.Y), cells));
    }

    private sealed class FakeScheduler : IOneShotScheduler
    {
        public List<(TimeSpan Delay, Action Callback, Handle Handle)> Pending { get; } = [];

        public IDisposable Schedule(TimeSpan delay, Action callback)
        {
            var h = new Handle();
            Pending.Add((delay, callback, h));
            return h;
        }

        public int Live => Pending.Count(p => !p.Handle.Disposed);

        public TimeSpan FireNext()
        {
            var next = Pending.First(p => !p.Handle.Disposed);
            next.Handle.Disposed = true;
            next.Callback();
            return next.Delay;
        }

        public sealed class Handle : IDisposable
        {
            public bool Disposed { get; set; }
            public void Dispose() => Disposed = true;
        }
    }

    [Fact]
    public void EyeAnimatorArmsOneSparseOneShotInRange()
    {
        var scheduler = new FakeScheduler();
        var values = new Queue<double>([0.0, 0.5, 0.1, 0.99, 0.6, 0.3]);
        var animator = new IdleEyeMicroAnimator(scheduler, () => values.Count > 0 ? values.Dequeue() : 0.5);
        animator.UpdateState(isVisible: true, isIdle: true, isCalm: false, isHovering: false, isExpanded: false);
        Assert.Equal(1, scheduler.Live);
        Assert.Equal(TimeSpan.FromSeconds(1.5), animator.LastScheduledDelay);

        scheduler.FireNext();
        Assert.True(animator.IsPlayingBurst);
        Assert.Equal(IdleEyeMicroKind.GlanceLeft, animator.LastKind);
        Assert.Equal(1, scheduler.Live);
        while (animator.IsPlayingBurst) scheduler.FireNext();
        Assert.Null(animator.CurrentFrame);
        Assert.Equal(1, scheduler.Live);
        Assert.InRange(animator.LastScheduledDelay!.Value, IdleEyeMicroAnimator.MinInterval, IdleEyeMicroAnimator.MaxInterval);
    }

    [Theory]
    [InlineData(0.0, 1.8)]
    [InlineData(0.5, 2.7)]
    [InlineData(1.0, 3.6)]
    public void EyeAnimatorIntervalIs1_8To3_6Seconds(double u, double seconds) =>
        Assert.Equal(seconds, IdleEyeMicroAnimator.PickDelay(u).TotalSeconds, 3);

    [Fact]
    public void EyeAnimatorKindMixAndTimings()
    {
        Assert.Equal(IdleEyeMicroKind.Blink, IdleEyeMicroAnimator.PickKind(0.269));
        Assert.Equal(IdleEyeMicroKind.GlanceLeft, IdleEyeMicroAnimator.PickKind(0.27));
        Assert.Equal(IdleEyeMicroKind.GlanceRight, IdleEyeMicroAnimator.PickKind(0.6));
        Assert.Equal(IdleEyeMicroKind.GlanceLeftThenRight, IdleEyeMicroAnimator.PickKind(0.95));
        Assert.Equal(175, IdleEyeMicroAnimator.Frames(IdleEyeMicroKind.Blink, 0.5).Sum(f => f.Duration.TotalMilliseconds), 3);
        Assert.Equal(0.55, IdleEyeMicroAnimator.Frames(IdleEyeMicroKind.GlanceLeft, 0)[1].Duration.TotalSeconds, 3);
        Assert.Equal(0.95, IdleEyeMicroAnimator.Frames(IdleEyeMicroKind.GlanceRight, 1)[1].Duration.TotalSeconds, 2);
        var randoms = Enumerable.Range(0, 1000).Select(i => i / 1000.0).ToList();
        var blinkShare = randoms.Count(u => IdleEyeMicroAnimator.PickKind(u) == IdleEyeMicroKind.Blink) / 1000.0;
        Assert.Equal(0.27, blinkShare, 2);
    }

    [Fact]
    public void EyeAnimatorStopsCompletelyWhenLockedExpandedOrHidden()
    {
        var scheduler = new FakeScheduler();
        var animator = new IdleEyeMicroAnimator(scheduler, () => 0.5);
        animator.UpdateState(true, true, false, false, false);
        Assert.Equal(1, scheduler.Live);

        animator.HandleLockOrSleep();
        Assert.Equal(0, scheduler.Live);
        animator.UpdateState(true, true, false, false, false);
        Assert.Equal(0, scheduler.Live);
        animator.HandleUnlockOrWake();
        Assert.Equal(1, scheduler.Live);

        animator.UpdateState(true, true, false, false, isExpanded: true);
        Assert.Equal(0, scheduler.Live);
        animator.UpdateState(isVisible: false, true, false, false, false);
        Assert.Equal(0, scheduler.Live);
        animator.UpdateState(true, true, isCalm: true, false, false);
        Assert.Equal(0, scheduler.Live);
        Assert.False(animator.HasPendingOneShot);
    }

    // MARK: - shareStudy privacy

    [Fact]
    public async Task ShareStudyOffSendsZeroStudyDaysRequests()
    {
        var handler = new StubHandler(_ => (HttpStatusCode.OK, "[]"));
        var client = new SeeLumiSocialClient(new HttpClient(handler), new SeeLumiApiConfig(publishableKey: "k"));
        var today = new DateOnly(2026, 12, 15);

        await client.UpsertStudyDayAsync(Session, today, 50, new Dictionary<string, int> { ["OS"] = 50 }, shareStudy: false);
        Assert.Empty(await client.FetchStudyDaysAsync(Session, ["u-1", "u-2"], today.AddDays(-7), shareStudy: false));
        var board = await client.FetchLeaderboardAsync(Session, LeaderboardWindow.Week, ["u-1", "u-2"], new Dictionary<string, string>(), today, shareStudy: false);

        Assert.DoesNotContain(handler.Requests, r => r.Request.RequestUri!.AbsolutePath.Contains("study_days", StringComparison.Ordinal));
        Assert.Empty(handler.Requests);
        Assert.Equal(2, board.Count);
        Assert.All(board, e => Assert.Equal(0, e.Minutes));
    }

    [Fact]
    public async Task ShareStudyOnReadsAndWritesStudyDays()
    {
        var handler = new StubHandler(req => (HttpStatusCode.OK, req.Method == HttpMethod.Get ? """[{"user_id":"u-2","day":"2026-12-15","minutes":30}]""" : ""));
        var client = new SeeLumiSocialClient(new HttpClient(handler), new SeeLumiApiConfig(publishableKey: "k"));
        var today = new DateOnly(2026, 12, 15);
        await client.UpsertStudyDayAsync(Session, today, 50, null, shareStudy: true);
        var board = await client.FetchLeaderboardAsync(Session, LeaderboardWindow.Day, ["u-1", "u-2;drop"], new Dictionary<string, string> { ["u-2"] = "Rina" }, today, shareStudy: true);
        Assert.Equal(2, handler.Requests.Count(r => r.Request.RequestUri!.AbsolutePath.EndsWith("/study_days", StringComparison.Ordinal)));
        Assert.DoesNotContain(";", handler.Requests[1].Request.RequestUri!.Query, StringComparison.Ordinal);
        Assert.NotEmpty(board);
    }

    [Fact]
    public async Task FriendsAndGroupsAreJoinedWithProfiles()
    {
        var handler = new StubHandler(req => req.RequestUri!.AbsolutePath switch
        {
            var p when p.EndsWith("/friendships", StringComparison.Ordinal) => (HttpStatusCode.OK, """[{"id":"f1","requester":"u-1","addressee":"u-2","status":"accepted"},{"id":"f2","requester":"u-3","addressee":"u-1","status":"pending"}]"""),
            var p when p.EndsWith("/profiles", StringComparison.Ordinal) => (HttpStatusCode.OK, """[{"id":"u-2","display_name":"Rina","last_seen":"2026-12-15T00:00:00Z"},{"id":"u-3","username":"budi"}]"""),
            var p when p.EndsWith("/group_members", StringComparison.Ordinal) => (HttpStatusCode.OK, """[{"group_id":"g1","user_id":"u-1"},{"group_id":"g1","user_id":"u-2"}]"""),
            var p when p.EndsWith("/groups", StringComparison.Ordinal) => (HttpStatusCode.OK, """[{"id":"g1","name":"Ambis","emoji":"🔥","invite_code":"ABC"}]"""),
            _ => (HttpStatusCode.NotFound, "{}"),
        });
        var client = new SeeLumiSocialClient(new HttpClient(handler), new SeeLumiApiConfig(publishableKey: "k"));
        var live = new Dictionary<string, FriendPresence> { ["u-2"] = new("u-2", "studying", "Kalkulus", null, 40, null) };
        var friends = await client.FetchFriendsAsync(Session, live);
        Assert.Equal(("Rina", "Studying · Kalkulus"), (friends[0].Peer!.Label, friends[0].StatusText(DateTimeOffset.UtcNow)));
        Assert.Equal(("@budi", "Pending request"), (friends[1].Peer!.Label, friends[1].StatusText(DateTimeOffset.UtcNow)));
        var group = Assert.Single(await client.FetchGroupsAsync(Session));
        Assert.Equal(["u-1", "u-2"], group.MemberIds);
        Assert.Equal("abc-123_x", SeeLumiSocialClient.SanitizeFilterToken("abc-123_x),or=(id.neq."[..9]));
    }

    // MARK: - Realtime

    [Fact]
    public void PhoenixFramesRoundTripV1AndV2()
    {
        var join = PhoenixFrame.Join("realtime:social-u-1", "1", "tok");
        var decoded = PhoenixFrame.Decode(join.Encode());
        Assert.Equal(("realtime:social-u-1", "phx_join", "1", "1"), (decoded.Topic, decoded.Event, decoded.Ref, decoded.JoinRef));
        Assert.Equal("tok", decoded.Payload["access_token"]!.GetValue<string>());
        var v2 = PhoenixFrame.Decode("""["3","4","realtime:study-g1","presence_state",{"u-9":{"metas":[{"state":"studying","todayMin":25}]}}]""");
        Assert.Equal(("3", "4", "presence_state"), (v2.JoinRef, v2.Ref, v2.Event));
        Assert.Equal("phoenix", PhoenixFrame.Heartbeat("9").Topic);
    }

    [Fact]
    public void PresenceStateAndDiffUpdateFriends()
    {
        using var client = new SeeLumiRealtimeClient(new SeeLumiApiConfig(publishableKey: "k"), () => new FakeSocket());
        client.HandleInboundFrame(PhoenixFrame.Decode("""{"topic":"realtime:study-g1","event":"presence_state","payload":{"u-2":{"metas":[{"state":"studying","label":"OS","todayMin":30,"since":1800000000000}]}},"ref":null}"""));
        var p = client.Presences["u-2"];
        Assert.Equal(("studying", "OS", 30, "g1"), (p.State, p.Label, p.TodayMinutes, p.GroupId));
        Assert.Equal(DateTimeOffset.FromUnixTimeSeconds(1_800_000_000), p.StartedAt);
        client.HandleInboundFrame(new PhoenixFrame("realtime:study-g1", "presence_diff", new JsonObject { ["leaves"] = new JsonObject { ["u-2"] = new JsonObject() }, ["joins"] = new JsonObject { ["u-3"] = new JsonObject { ["state"] = "break" } } }, null, null));
        Assert.False(client.Presences.ContainsKey("u-2"));
        Assert.Equal("break", client.Presences["u-3"].State);
    }

    [Fact]
    public async Task RealtimeJoinsTopicsAndPausesOnLock()
    {
        var sockets = new List<FakeSocket>();
        using var client = new SeeLumiRealtimeClient(new SeeLumiApiConfig(publishableKey: "k"), () => { var s = new FakeSocket(); sockets.Add(s); return s; });
        await client.ConnectAsync(Session, ["g1"]);
        Assert.Equal(RealtimeState.Connected, client.State);
        Assert.True(client.HasHeartbeatTimer);
        Assert.Equal(3, sockets[0].Sent.Count);
        Assert.Contains(sockets[0].Sent, s => s.Contains("realtime:study-g1", StringComparison.Ordinal));
        Assert.StartsWith("wss://api.seelumi.dev/realtime/v1/websocket?apikey=k", sockets[0].ConnectedTo!.AbsoluteUri, StringComparison.Ordinal);

        client.HandleLockOrSleep();
        Assert.Equal(RealtimeState.PausedForSystem, client.State);
        Assert.False(client.HasHeartbeatTimer);
        Assert.True(sockets[0].Disposed);
        Assert.Empty(client.JoinedTopics);

        await client.HandleUnlockOrWakeAsync();
        Assert.Equal(RealtimeState.Connected, client.State);
        Assert.Equal(2, sockets.Count);
        client.Disconnect();
        Assert.Equal(RealtimeState.Disconnected, client.State);
    }

    [Fact]
    public void RealtimeBackoffIsCapped()
    {
        Assert.Equal(TimeSpan.FromMilliseconds(10), SeeLumiRealtimeClient.BackoffDelay(0));
        Assert.Equal(TimeSpan.FromSeconds(30), SeeLumiRealtimeClient.BackoffDelay(99));
        Assert.Equal(["realtime:social-u", "realtime:groups-u", "realtime:study-g"], SeeLumiRealtimeClient.TopicsFor("u", [" g ", ""]));
    }

    private sealed class FakeSocket : IRealtimeSocket
    {
        private readonly TaskCompletionSource<string?> _never = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public List<string> Sent { get; } = [];
        public Uri? ConnectedTo { get; private set; }
        public bool Disposed { get; private set; }

        public Task ConnectAsync(Uri uri, CancellationToken ct)
        {
            ConnectedTo = uri;
            return Task.CompletedTask;
        }

        public Task SendAsync(string text, CancellationToken ct)
        {
            Sent.Add(text);
            return Task.CompletedTask;
        }

        public Task<string?> ReceiveAsync(CancellationToken ct) => _never.Task.WaitAsync(ct);

        public void Dispose() => Disposed = true;
    }

    // MARK: - Weather

    private static readonly TimeSpan Wib = TimeSpan.FromHours(7);

    private static WeatherSnapshot Snapshot(double temp = 30, double uv = 5, double rainProb = 10, double precip = 0) => new(
        Wib, temp,
        [new HourlyForecast(new DateTimeOffset(2026, 12, 15, 14, 0, 0, Wib), temp, 2, rainProb, temp + 1, uv, precip)],
        [new DailyForecast(new DateOnly(2026, 12, 15), 2, temp, 24, (int)rainProb, precip, uv)],
        []);

    [Theory]
    [InlineData(8, 0, 3)]
    [InlineData(21, 37, 0)]
    public void ProactiveAlertsIgnoreHoursThatAlreadyPassed(int hour, int minute, int expected)
    {
        // Hot, wet and high UV at 14:00 only; the daily figures still say so late in the evening.
        var hourly = Enumerable.Range(0, 24).Select(h => new HourlyForecast(
            new DateTimeOffset(2026, 12, 25, h, 0, 0, Wib), h == 14 ? 35 : 26, h == 14 ? 63 : 3, h == 14 ? 90 : 10, null, h == 14 ? 9 : 0, h == 14 ? 8 : 0)).ToList();
        var snapshot = new WeatherSnapshot(Wib, 26, hourly, [new DailyForecast(new DateOnly(2026, 12, 25), 63, 35, 24, 90, 8, 9)], []);
        var now = new DateTimeOffset(2026, 12, 25, hour, minute, 0, Wib);
        Assert.Equal(expected, ProactiveWeatherEvaluator.Evaluate(snapshot, true, new HashSet<string>(), now).Count);
    }

    [Fact]
    public void ProactiveAlertsTriggerOncePerDay()
    {
        var now = new DateTimeOffset(2026, 12, 15, 9, 0, 0, Wib);
        var none = ProactiveWeatherEvaluator.Evaluate(Snapshot(), true, new HashSet<string>(), now);
        Assert.Empty(none);

        var all = ProactiveWeatherEvaluator.Evaluate(Snapshot(temp: 35, uv: 9, rainProb: 80, precip: 3), true, new HashSet<string>(), now);
        Assert.Equal([ProactiveWeatherAlertKind.RainyToday, ProactiveWeatherAlertKind.HotToday, ProactiveWeatherAlertKind.HighUvToday], all.Select(a => a.Kind));
        Assert.Equal("Cuaca Panas Hari Ini (36°C)", all[1].Title);

        var delivered = all.Select(a => a.DedupKey).ToHashSet();
        Assert.Empty(ProactiveWeatherEvaluator.Evaluate(Snapshot(35, 9, 80, 3), true, delivered, now.AddHours(3)));
        Assert.Empty(ProactiveWeatherEvaluator.Evaluate(Snapshot(35, 9, 80, 3), alertsEnabled: false, new HashSet<string>(), now));
        Assert.Single(ProactiveWeatherEvaluator.PruneDelivered([.. delivered, "HotToday|2026-12-14"], "2026-12-15"), k => k.StartsWith("Hot", StringComparison.Ordinal));
    }

    [Fact]
    public void PreviewAlertsAreFlagged()
    {
        var now = new DateTimeOffset(2026, 12, 15, 9, 0, 0, Wib);
        foreach (var kind in Enum.GetValues<ProactiveWeatherAlertKind>())
        {
            var p = ProactiveWeatherEvaluator.Preview(kind, now, Wib, AppLanguage.En);
            Assert.True(p.IsPreview);
            Assert.StartsWith("Preview:", p.Subtitle, StringComparison.Ordinal);
        }
    }

    [Fact]
    public void OpenMeteoDailyAndCurrentParse()
    {
        const string json = """
            {"utc_offset_seconds":25200,"current":{"temperature_2m_ecmwf_ifs025":31.4},
             "hourly":{"time":["2026-12-15T13:00"],"temperature_2m_ecmwf_ifs025":[31.0],"precipitation_probability_ecmwf_ifs025":[70],"precipitation_ecmwf_ifs025":[1.2],"uv_index_ecmwf_ifs025":[8.5],"apparent_temperature_ecmwf_ifs025":[35.0]},
             "daily":{"time":["2026-12-13","2026-12-15"],"weather_code_ecmwf_ifs025":[61,3],"temperature_2m_max_ecmwf_ifs025":[30,33],"temperature_2m_min_ecmwf_ifs025":[23,24],"precipitation_probability_max_ecmwf_ifs025":[90,40],"precipitation_sum_ecmwf_ifs025":[12.5,0.4],"uv_index_max_ecmwf_ifs025":[6,9.1]}}
            """;
        Assert.Equal(31.4, OpenMeteoParser.ParseCurrentTemperature(json));
        var h = Assert.Single(OpenMeteoParser.ParseHourly(json));
        Assert.Equal((70.0, 1.2, 8.5, 35.0), (h.PrecipitationProbability!.Value, h.PrecipitationMm, h.UvIndex!.Value, h.ApparentTemperatureC!.Value));
        var daily = OpenMeteoParser.ParseDaily(json);
        Assert.Equal(2, daily.Count);
        Assert.Equal((61, 12.5, 90), (daily[0].WeatherCode, daily[0].PrecipitationSumMm!.Value, daily[0].PrecipitationProbabilityMax!.Value));
        Assert.Equal(TimeSpan.FromHours(7), OpenMeteoParser.ParseUtcOffset(json));
        var uri = WeatherEndpoints.OpenMeteoEnsemble(-6.36, 106.83).Query;
        Assert.Contains("past_days=2&forecast_days=7", uri, StringComparison.Ordinal);
        Assert.Contains("daily=weather_code,temperature_2m_max", uri, StringComparison.Ordinal);
    }

    [Fact]
    public void BmkgWilayahMatching()
    {
        Assert.Equal("depok", BmkgLocator.NormalizeAdminName("Kota Depok"));
        Assert.Equal("dki jakarta", BmkgLocator.NormalizeAdminName("Daerah Khusus Ibukota Jakarta"));
        IReadOnlyList<WilayahItem> items = [new("32.76", "KOTA DEPOK"), new("32.01", "KAB. BOGOR")];
        Assert.Equal("32.76", BmkgLocator.BestMatch("Depok", items)!.Code);
        Assert.Null(BmkgLocator.BestMatch("Surabaya", items));
        var cached = new BmkgPlace("32.76.02.1007", "Pondok Cina", -6.36, 106.83, DateTimeOffset.UtcNow.AddDays(-1));
        Assert.True(BmkgLocator.IsCacheValid(cached, -6.365, 106.83, DateTimeOffset.UtcNow));
        Assert.False(BmkgLocator.IsCacheValid(cached, -6.9, 107.6, DateTimeOffset.UtcNow));
        Assert.False(BmkgLocator.IsCacheValid(cached with { CachedAt = DateTimeOffset.UtcNow.AddDays(-8) }, -6.36, 106.83, DateTimeOffset.UtcNow));
    }

    // MARK: - Productivity

    [Fact]
    public void PomodoroCyclesAndReportsFocusMinutes()
    {
        var t = new DateTimeOffset(2026, 12, 15, 8, 0, 0, Wib);
        var p = new PomodoroTimer();
        p.Start(t);
        Assert.Equal(t.AddMinutes(25), p.PhaseEndsAt);
        p.Pause(t.AddMinutes(10));
        Assert.True(p.IsPaused);
        Assert.Equal(TimeSpan.FromMinutes(15), p.Remaining(t.AddHours(1)));
        p.Start(t.AddMinutes(20));
        Assert.Null(p.Complete(t.AddMinutes(30)));
        var done = p.Complete(t.AddMinutes(35));
        Assert.Equal((PomodoroPhase.Focus, 25, t), (done!.Phase, done.Minutes, done.StartedAt));
        Assert.Equal(PomodoroPhase.ShortBreak, p.Phase);

        for (var i = 0; i < 3; i++)
        {
            p.Start(t);
            p.Complete(t.AddHours(1));
            p.Start(t);
            p.Complete(t.AddHours(1));
        }

        Assert.Equal(4, p.CompletedFocusBlocks);
        Assert.Equal(PomodoroPhase.LongBreak, p.Phase);
    }

    [Fact]
    public void ClipboardHistorySkipsSecretsAndCaps()
    {
        var now = DateTimeOffset.UnixEpoch;
        var h = new ClipboardHistory();
        Assert.False(h.Record("sk-abc123secret", now));
        Assert.False(h.Record("eyJhbGciOiJIUzI1NiJ9.payload.sig", now));
        Assert.False(h.Record("   ", now));
        for (var i = 0; i < 12; i++) Assert.True(h.Record($"note {i}", now.AddSeconds(i)));
        Assert.Equal(ClipboardHistory.MaxItems, h.Entries.Count);
        Assert.Equal("note 11", h.Entries[0].Text);
        h.Record("note 5", now.AddSeconds(20));
        Assert.Equal(1, h.Entries.Count(e => e.Text == "note 5"));
        Assert.True(h.Record(new string('x', 900) + " y", now));
        Assert.Equal(600, h.Entries[0].Text.Length);
        Assert.Equal(now.AddMinutes(5), h.NextExpiry);
        Assert.Equal(h.Entries.Count, h.PruneExpired(now.AddHours(1)));
    }

    [Fact]
    public void FileShelfDeduplicatesAndLaunchCommandIsQuoted()
    {
        var shelf = new FileShelf();
        var path = Path.Combine(Path.GetTempPath(), "lumi", "notes.pdf");
        Assert.Equal(2, shelf.Add([path, path.ToUpperInvariant()], DateTimeOffset.UnixEpoch));
        Assert.Single(shelf.Items);
        Assert.Equal("NOTES.PDF", shelf.Items[0].Name);

        var exe = @"C:\Apps\Lumi Lite\LumiLite.exe";
        Assert.Equal("\"C:\\Apps\\Lumi Lite\\LumiLite.exe\" --autostart", LaunchAtLogin.CommandFor(exe));
        Assert.True(LaunchAtLogin.IsRegisteredFor("\"c:\\apps\\lumi lite\\LumiLite.exe\" --autostart", exe));
        Assert.False(LaunchAtLogin.IsRegisteredFor("\"D:\\old\\LumiLite.exe\" --autostart", exe));
        Assert.Throws<ArgumentException>(() => LaunchAtLogin.CommandFor(" "));
    }
}
