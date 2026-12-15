using System.Net;
using System.Text.Json;
using LumiLite.Core.Campus;
using LumiLite.Core.Security;
using LumiLite.Core.Social;

namespace LumiLite.Tests;

public class StudyAndCampusTests
{
    private static readonly DateOnly Today = new(2026, 12, 15);

    private static Dictionary<string, int> Days(params (int Offset, int Minutes)[] items) =>
        items.ToDictionary(i => StudyDayKey.For(Today.AddDays(i.Offset)), i => i.Minutes);

    [Fact]
    public void StreakCountsFromTodayOrYesterday()
    {
        Assert.Equal(3, StudyLeaderboardCalculator.CurrentStreak(Days((0, 10), (-1, 5), (-2, 1), (-4, 30)), Today));
        Assert.Equal(2, StudyLeaderboardCalculator.CurrentStreak(Days((-1, 5), (-2, 1)), Today));
        Assert.Equal(0, StudyLeaderboardCalculator.CurrentStreak(Days((-2, 50)), Today));
        Assert.Equal(3, StudyLeaderboardCalculator.LongestStreak(Days((0, 10), (-1, 5), (-2, 1), (-4, 30))));
    }

    [Fact]
    public void LeaderboardSortsByMinutesThenStreakWithinWindow()
    {
        var records = new[]
        {
            new StudyDayRecord("me", StudyDayKey.For(Today), 60),
            new StudyDayRecord("me", StudyDayKey.For(Today.AddDays(-1)), 60),
            new StudyDayRecord("bob", StudyDayKey.For(Today), 120),
            new StudyDayRecord("amy", StudyDayKey.For(Today.AddDays(-3)), 120),
            new StudyDayRecord("amy", StudyDayKey.For(Today.AddDays(-10)), 500),
        };
        var names = new Dictionary<string, string> { ["bob"] = "Bob", ["amy"] = "Amy" };

        var week = StudyLeaderboardCalculator.Compute(LeaderboardWindow.Week, records, names, "me", Today);
        Assert.Equal(["me", "Bob", "Amy"], week.Select(e => e.UserId == "me" ? "me" : e.DisplayName));
        Assert.Equal(2, week[0].StreakDays);
        Assert.True(week[0].IsCurrentUser);
        Assert.Equal([1, 2, 3], week.Select(e => e.Rank));

        var day = StudyLeaderboardCalculator.Compute(LeaderboardWindow.Day, records, names, "me", Today);
        Assert.Equal("bob", day[0].UserId);
        Assert.Equal(0, day.Single(e => e.UserId == "amy").Minutes);
    }

    [Fact]
    public void PresenceAndActivityFreshness()
    {
        var now = DateTimeOffset.UtcNow;
        Assert.False(PresenceRules.IsOffline("online", now.AddSeconds(-170), now));
        Assert.True(PresenceRules.IsOffline("online", now.AddSeconds(-181), now));
        Assert.True(PresenceRules.IsOffline("invisible", now, now));
        Assert.True(PresenceRules.IsActivityFresh(now.AddMinutes(-9), now));
        Assert.False(PresenceRules.IsActivityFresh(now.AddMinutes(-11), now));
    }

    [Fact]
    public void StudyPayloadsRespectPrivacyAndClamps()
    {
        Assert.Null(StudyPayloads.StudyDay("u", Today, 30, null, shareStudy: false));
        Assert.Null(StudyPayloads.StudyDay("u", Today, 0, null, shareStudy: true));
        var day = StudyPayloads.StudyDay("u", Today, 2000, new Dictionary<string, int> { ["OS"] = 60 }, true)!;
        Assert.Equal(960, day["minutes"]);
        Assert.Equal("2026-12-15", day["day"]);
        Assert.True(day.ContainsKey("subjects"));

        var session = StudyPayloads.StudySession("u", new string('L', 80), new DateTimeOffset(2026, 12, 15, 8, 0, 0, TimeSpan.FromHours(7)), 900, new string('n', 200))!;
        Assert.Equal(600, session["minutes"]);
        Assert.Equal(60, ((string)session["label"]!).Length);
        Assert.Equal(140, ((string)session["note"]!).Length);
        Assert.Equal("2026-12-15T01:00:00.000Z", session["started_at"]);
        Assert.Null(StudyPayloads.StudySession("u", "x", DateTimeOffset.UtcNow, 0, null));
    }

    [Fact]
    public async Task StudyDayUpsertFallsBackWithoutSubjectsColumn()
    {
        var handler = new StubHandler(req =>
        {
            var body = req.Content!.ReadAsStringAsync().Result;
            return body.Contains("subjects")
                ? (HttpStatusCode.BadRequest, """{"code":"PGRST204","message":"Could not find the 'subjects' column"}""")
                : (HttpStatusCode.Created, "");
        });
        var client = new SeeLumiSocialClient(new HttpClient(handler), new SeeLumiApiConfig(publishableKey: "k"));
        var session = new SocialSession { AccessToken = "at", RefreshToken = "rt", UserId = "u-1", ExpiresAt = DateTimeOffset.UtcNow.AddHours(1) };

        await client.UpsertStudyDayAsync(session, Today, 45, new Dictionary<string, int> { ["DB"] = 45 }, shareStudy: true);

        Assert.Equal(2, handler.Requests.Count);
        var last = handler.Requests[1];
        Assert.Equal("https://api.seelumi.dev/rest/v1/study_days?on_conflict=user_id,day", last.Request.RequestUri!.AbsoluteUri);
        Assert.Equal("Bearer at", last.Request.Headers.Authorization!.ToString());
        Assert.Contains("resolution=merge-duplicates", last.Request.Headers.GetValues("Prefer").Single());
        Assert.DoesNotContain("subjects", last.Body);
    }

    [Fact]
    public async Task PrivacyOffSendsNothing()
    {
        var handler = new StubHandler(_ => (HttpStatusCode.Created, ""));
        var client = new SeeLumiSocialClient(new HttpClient(handler), new SeeLumiApiConfig(publishableKey: "k"));
        var session = new SocialSession { AccessToken = "at", RefreshToken = "rt", UserId = "u-1", ExpiresAt = DateTimeOffset.UtcNow.AddHours(1) };
        await client.UpsertStudyDayAsync(session, Today, 45, null, shareStudy: false);
        Assert.Empty(handler.Requests);
    }

    [Fact]
    public void LocalLedgerRoundTrips()
    {
        var ledger = new LocalStudyLedger();
        ledger.Add(Today, "OS", 30);
        ledger.Add(Today, "OS", 15);
        ledger.Add(Today, " ", 10);
        ledger.Add(Today.AddDays(-1), "DB", 0);
        Assert.Equal(55, ledger.MinutesOn(Today));
        var restored = LocalStudyLedger.Deserialize(ledger.Serialize());
        Assert.Equal(45, restored.Days[StudyDayKey.For(Today)]["OS"]);
        Assert.Equal(10, restored.Days[StudyDayKey.For(Today)]["Focus"]);
        Assert.Empty(LocalStudyLedger.Deserialize("{broken").Days);
    }

    [Fact]
    public void CasSuccessXmlIsParsed()
    {
        const string xml = """
            <cas:serviceResponse xmlns:cas="http://www.yale.edu/tp/cas">
              <cas:authenticationSuccess>
                <cas:user>budi.santoso</cas:user>
                <cas:attributes>
                  <cas:nama>Budi Santoso</cas:nama>
                  <cas:npm>2206000000</cas:npm>
                  <cas:kd_org>01.00.12.01</cas:kd_org>
                  <cas:peran_user>mahasiswa</cas:peran_user>
                </cas:attributes>
              </cas:authenticationSuccess>
            </cas:serviceResponse>
            """;
        var result = SsoUiCas.Parse(xml);
        Assert.True(result.Success);
        Assert.Equal("budi.santoso", result.User);
        Assert.Equal("mahasiswa", result.Attribute("peran_user"));
        Assert.True(SsoUiCas.IsFasilkom(result.Attribute("kd_org")));
    }

    [Fact]
    public void CasFailureAndHostileXml()
    {
        var failure = SsoUiCas.Parse("""<cas:serviceResponse xmlns:cas="http://www.yale.edu/tp/cas"><cas:authenticationFailure code="INVALID_TICKET">Ticket ST-1 not recognized</cas:authenticationFailure></cas:serviceResponse>""");
        Assert.Equal(("INVALID_TICKET", "Ticket ST-1 not recognized"), (failure.FailureCode, failure.FailureMessage));

        const string xxe = """<?xml version="1.0"?><!DOCTYPE r [<!ENTITY x SYSTEM "file:///c:/windows/win.ini">]><r>&x;</r>""";
        Assert.Equal("INVALID_XML", SsoUiCas.Parse(xxe).FailureCode);
    }

    [Theory]
    [InlineData("01.00.12.01", true)]
    [InlineData("08.00.12.01", true)]
    [InlineData("09.00.12.01", false)]
    [InlineData("01.00.13.01", false)]
    [InlineData(null, false)]
    public void FasilkomOrgCodes(string? code, bool expected) => Assert.Equal(expected, SsoUiCas.IsFasilkom(code));

    [Fact]
    public void CasUrlsUseLoopbackService()
    {
        var login = SsoUiCas.LoginUri(51234, "n0nce");
        Assert.Equal("https://sso.ui.ac.id/cas2/login?service=http%3A%2F%2F127.0.0.1%3A51234%2Fsso%3Fs%3Dn0nce", login.AbsoluteUri);
        Assert.Contains("serviceValidate?ticket=ST-9&service=http%3A%2F%2F127.0.0.1", SsoUiCas.ServiceValidateUri("ST-9", 51234, "n0nce").AbsoluteUri);
    }

    [Fact]
    public void MoodleFormsAndErrors()
    {
        var form = MoodleRest.CallForm("tok", "mod_assign_get_assignments", MoodleRest.CourseIds([11, 22]));
        Assert.Equal(["wstoken", "wsfunction", "moodlewsrestformat", "courseids[0]", "courseids[1]"], form.Select(f => f.Key));
        Assert.Equal("https://elok.ugm.ac.id/webservice/rest/server.php", MoodleRest.RestUri(MoodleRest.Elok).AbsoluteUri);
        Assert.Equal("moodle_mobile_app", MoodleRest.TokenForm("u", "p").Single(f => f.Key == "service").Value);

        var window = MoodleRest.ActionEventsWindow(DateTimeOffset.FromUnixTimeSeconds(1_000_000_000), 77);
        Assert.Contains(("timesortfrom", (1_000_000_000 - 7 * 86400).ToString()), window);
        Assert.Contains(("aftereventid", "77"), window);

        Assert.Equal((true, "invalidtoken"), Pick(MoodleRest.DetectError("""{"exception":"core\\exception\\moodle_exception","errorcode":"invalidtoken","message":"Invalid token"}""")));
        Assert.Equal((true, "invalidjson"), Pick(MoodleRest.DetectError("<html>captive portal</html>")));
        Assert.False(MoodleRest.DetectError("""[{"id":1}]""").IsError);

        static (bool, string?) Pick((bool IsError, string? ErrorCode, string? Message) r) => (r.IsError, r.ErrorCode);
    }

    [Theory]
    [InlineData("""{"lastattempt":{"teamsubmission":{"status":"submitted"},"submission":{"status":"new"}}}""", SubmissionStatus.Submitted)]
    [InlineData("""{"lastattempt":{"submission":{"status":"draft"}}}""", SubmissionStatus.Draft)]
    [InlineData("""{"lastattempt":{"submission":{"status":"reopened"}}}""", SubmissionStatus.Draft)]
    [InlineData("""{"lastattempt":{"submission":{"status":"submitted"},"gradingstatus":"graded"}}""", SubmissionStatus.Graded)]
    [InlineData("""{"feedback":{"grade":{"grade":"90"}}}""", SubmissionStatus.Graded)]
    [InlineData("""{}""", SubmissionStatus.New)]
    public void MoodleSubmissionMapping(string json, SubmissionStatus expected) =>
        Assert.Equal(expected, MoodleRest.MapSubmissionStatus(json));

    [Fact]
    public void EdunexAnswerRules()
    {
        var t = DateTimeOffset.UtcNow;
        Assert.Equal(SubmissionStatus.New, Edunex.MapAnswers([]));
        Assert.Equal(SubmissionStatus.Submitted, Edunex.MapAnswers([new(false, t, null, false, null), new(true, t.AddDays(-1), null, false, null)]));
        Assert.Equal(SubmissionStatus.Draft, Edunex.MapAnswers([new(false, t, t, false, null)]));
        Assert.Equal(SubmissionStatus.Graded, Edunex.MapAnswers([new(true, t, t, false, null)]));
        Assert.Equal(SubmissionStatus.Graded, Edunex.MapAnswers([new(true, t, null, true, 85)]));
        Assert.Equal(SubmissionStatus.Submitted, Edunex.MapAnswers([new(true, t, null, true, 0)]));
    }

    [Theory]
    [InlineData("1", true)]
    [InlineData("\"1\"", true)]
    [InlineData("\"0\"", false)]
    [InlineData("true", true)]
    [InlineData("0", false)]
    [InlineData("null", false)]
    public void EdunexFlags(string raw, bool expected)
    {
        using var doc = JsonDocument.Parse(raw);
        Assert.Equal(expected, Edunex.ParseFlag(doc.RootElement));
    }

    [Fact]
    public void EdunexTimestampsAndTokens()
    {
        Assert.Equal(new DateTimeOffset(2026, 9, 16, 9, 15, 33, TimeSpan.Zero), Edunex.ParseTimestamp("2026-09-16 16:15:33")!.Value.ToUniversalTime());
        Assert.Equal(TimeSpan.FromHours(7), Edunex.ParseTimestamp("2026-09-17T12:00:00+07:00")!.Value.Offset);
        Assert.Equal("aaa.bbb.ccc", Edunex.ExtractAccessToken("""{"accessToken":"aaa.bbb.ccc","refreshToken":"never-stored"}"""));
        Assert.Null(Edunex.ExtractAccessToken("""{"accessToken":"opaque"}"""));
        Assert.True(Edunex.IsTakeHomeExam("UAS"));
        Assert.False(Edunex.IsTakeHomeExam("tugas"));
    }

    [Theory]
    [InlineData(SyncPurpose.SlcmSchedule, "https://slcm.ui.ac.id/akademik/course-plan/view-schedule", true)]
    [InlineData(SyncPurpose.SlcmSchedule, "https://sso.ui.ac.id/cas2/login", true)]
    [InlineData(SyncPurpose.SlcmSchedule, "http://slcm.ui.ac.id/", false)]
    [InlineData(SyncPurpose.SlcmSchedule, "https://slcm.ui.ac.id.evil.com/", false)]
    [InlineData(SyncPurpose.SlcmSchedule, "https://user:pw@slcm.ui.ac.id/", false)]
    [InlineData(SyncPurpose.SlcmSchedule, "https://dynamic-island.invalid/slcm?d=x", false)]
    [InlineData(SyncPurpose.SixSchedule, "https://login.microsoftonline.com/common/oauth2", true)]
    [InlineData(SyncPurpose.TeamsAssignments, "https://eu.assignments.onenote.com/x", true)]
    [InlineData(SyncPurpose.SimasterSchedule, "https://elok.ugm.ac.id/", false)]
    public void WebViewNavigationAllowlist(SyncPurpose purpose, string url, bool expected) =>
        Assert.Equal(expected, NavigationPolicy.IsNavigationAllowed(purpose, new Uri(url)));

    [Fact]
    public void SixGuardRules()
    {
        Assert.True(SixReadOnlyGuard.IsPrivatePath(new Uri("https://six.itb.ac.id/app/mahasiswa:13520001/datainduk")));
        Assert.False(SixReadOnlyGuard.IsPrivatePath(new Uri("https://six.itb.ac.id/app/mahasiswa:13520001+2026-1/kelas/jadwal/mahasiswa/99")));
        Assert.True(SixReadOnlyGuard.IsSignedInLanding(new Uri("https://six.itb.ac.id/home"), "<a href=\"/logout\">Keluar</a>"));
        Assert.False(SixReadOnlyGuard.IsSignedInLanding(new Uri("https://six.itb.ac.id/login"), "/logout"));
        Assert.True(SixReadOnlyGuard.IsValidSessionCookie("abc%2B/def=.-_"));
        Assert.False(SixReadOnlyGuard.IsValidSessionCookie("abc; Path=/"));
        Assert.Equal(SyncPurpose.SimasterSchedule, NavigationPolicy.ScheduleSyncFor(CampusKind.UGM));
    }
}
