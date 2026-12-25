using System.Net;
using LumiLite.Core.Campus;
using LumiLite.Core.Mascot;
using LumiLite.Core.Schedule;

namespace LumiLite.Tests;

public class CampusSyncTests
{
    private static readonly string[] Slcm = ["slcm.ui.ac.id", "sso.ui.ac.id"];

    [Theory]
    [InlineData("slcm.ui.ac.id", true)]
    [InlineData("SLCM.UI.AC.ID.", true)]
    [InlineData("api.slcm.ui.ac.id", true)]
    [InlineData("slcm.ui.ac.id.evil.com", false)]
    [InlineData("evilslcm.ui.ac.id", false)]
    [InlineData("ui.ac.id", false)]
    [InlineData("xsso.ui.ac.id", false)]
    [InlineData("sso.ui.ac.id@evil.com", false)]
    [InlineData("", false)]
    public void HostAllowlistUsesDotBoundary(string host, bool expected) =>
        Assert.Equal(expected, HostAllowlist.IsHostAllowed(host, Slcm));

    [Theory]
    [InlineData("https://slcm.ui.ac.id/akademik/course-plan/view-schedule", NavigationDecisionKind.Allow)]
    [InlineData("https://slcm.ui.ac.id.evil.com/", NavigationDecisionKind.Cancel)]
    [InlineData("https://user:pw@slcm.ui.ac.id/", NavigationDecisionKind.Cancel)]
    [InlineData("https://dynamic-island.invalid/slcm?d=x", NavigationDecisionKind.Cancel)]
    [InlineData("http://slcm.ui.ac.id/", NavigationDecisionKind.UpgradeToHttps)]
    [InlineData("http://evil.com/", NavigationDecisionKind.Cancel)]
    [InlineData("javascript:alert(1)", NavigationDecisionKind.Cancel)]
    [InlineData("file:///C:/Windows/win.ini", NavigationDecisionKind.Cancel)]
    [InlineData("about:blank", NavigationDecisionKind.Allow)]
    [InlineData("about:config", NavigationDecisionKind.Cancel)]
    public void NavigationPolicyAllowsCancelsOrUpgrades(string url, NavigationDecisionKind expected) =>
        Assert.Equal(expected, HostAllowlist.Resolve(new Uri(url), Slcm, isMainFrame: true).Kind);

    [Fact]
    public void HttpUpgradeKeepsPathAndDropsPort80()
    {
        var d = HostAllowlist.Resolve(new Uri("http://slcm.ui.ac.id:80/a?b=1"), Slcm, isMainFrame: true);
        Assert.Equal("https://slcm.ui.ac.id/a?b=1", d.UpgradedUri!.AbsoluteUri);
        Assert.Equal(NavigationDecisionKind.Cancel, HostAllowlist.Resolve(new Uri("http://slcm.ui.ac.id/"), Slcm, isMainFrame: false).Kind);
    }

    [Fact]
    public void InjectedScriptsCarryTheSameHostGuard()
    {
        var js = HostAllowlist.HostGuardJs(["Elok.UGM.ac.id."]);
        Assert.Contains("[\"elok.ugm.ac.id\"]", js);
        Assert.Contains("__h.endsWith('.'+__d)", js);
        Assert.Equal("return;", HostAllowlist.HostGuardJs([]));
        Assert.StartsWith("(function(){var __h=", SyncScripts.MoodleDashboardAjax(["elok.ugm.ac.id"]));
        Assert.Contains("window.chrome.webview.postMessage", SyncScripts.FetchXhrInterceptor(["x"], ["slcm.ui.ac.id"]));
    }

    [Fact]
    public void FasilkomPlanIsSlcmPlusScele()
    {
        var plan = CampusSyncPlanner.Build(new CampusSyncOptions(CampusKind.UI));
        Assert.Equal("SLCM + SCELE", plan.ServiceSummary);
        Assert.Contains("scele.cs.ui.ac.id", plan.AllowedHosts);
        Assert.DoesNotContain("emas3.ui.ac.id", plan.AllowedHosts);
        Assert.Equal("SLCM + SCELE + EMAS 3", CampusSyncPlanner.Build(new CampusSyncOptions(CampusKind.UI, IncludeUIEmas3: true)).ServiceSummary);
    }

    [Fact]
    public void NonFasilkomPlanNeverTouchesScele()
    {
        var plan = CampusSyncPlanner.Build(new CampusSyncOptions(CampusKind.UI, UIFacultyMode.NonFasilkom, IncludeUIEmas3: false));
        Assert.Equal("SLCM + EMAS 3", plan.ServiceSummary);
        Assert.DoesNotContain(plan.AllowedHosts, h => h.Contains("scele", StringComparison.Ordinal));
        Assert.False(plan.IsNavigationAllowed(new Uri("https://scele.cs.ui.ac.id/my/")));
        Assert.All(plan.Steps.SelectMany(s => s.DocumentScripts), js => Assert.DoesNotContain("scele", js, StringComparison.Ordinal));
    }

    [Fact]
    public void UgmPlanStartsAtElokThenSimasterInOneWindow()
    {
        var plan = CampusSyncPlanner.Build(new CampusSyncOptions(CampusKind.UGM));
        Assert.Equal([SyncStepId.ElokLms, SyncStepId.SimasterSchedule], plan.Steps.Select(s => s.Id));
        Assert.Equal("https://elok.ugm.ac.id/login/index.php?authCAS=CAS", plan.Steps[0].StartUri.AbsoluteUri);
        Assert.Equal("https://simaster.ugm.ac.id/", plan.Steps[1].StartUri.AbsoluteUri);
        Assert.True(plan.IsNavigationAllowed(new Uri("https://sso.ugm.ac.id/cas/login")));
        Assert.False(plan.IsNavigationAllowed(new Uri("https://simaster.ugm.ac.id.attacker.net/")));
        Assert.Equal(TimeSpan.FromSeconds(900), plan.TotalTimeout);
        Assert.All(plan.Steps, s => Assert.Contains(s.DocumentScripts, js => js.Contains("lumi-sso-continue", StringComparison.Ordinal)));
    }

    [Fact]
    public void ItbPlanTeamsIsOptional()
    {
        var plan = CampusSyncPlanner.Build(new CampusSyncOptions(CampusKind.ITB));
        Assert.Equal("SIX + Edunex", plan.ServiceSummary);
        Assert.False(plan.IsNavigationAllowed(new Uri("https://teams.microsoft.com/")));
        var withTeams = CampusSyncPlanner.Build(new CampusSyncOptions(CampusKind.ITB, IncludeItbTeams: true));
        Assert.Equal("SIX + Edunex + MS Teams", withTeams.ServiceSummary);
        Assert.True(withTeams.IsNavigationAllowed(new Uri("https://eu.assignments.onenote.com/x")));
    }

    [Theory]
    [InlineData(CampusKind.ITB, "login.microsoft.com")]
    [InlineData(CampusKind.ITB, "account.live.com")]
    [InlineData(CampusKind.ITB, "sts.itb.ac.id")]
    [InlineData(CampusKind.UI, "cas.ui.ac.id")]
    [InlineData(CampusKind.UI, "academic.ui.ac.id")]
    [InlineData(CampusKind.UGM, "oauth.simaster.ugm.ac.id")]
    public void SignInHostsMatchMacOS(CampusKind campus, string host) =>
        Assert.True(CampusSyncPlanner.Build(new CampusSyncOptions(campus)).IsNavigationAllowed(new Uri($"https://{host}/")));

    [Fact]
    public void FailedServiceKeepsItsCachedTasks()
    {
        var due = new DateTimeOffset(2027, 1, 10, 23, 59, 0, TimeSpan.FromHours(7));
        AcademicDeadline D(string id, string source) => new(id, "Tugas " + id, "PBP", due, false, source);
        AcademicDeadline[] cached = [D("old-scele", "SCELE"), D("old-emas", "EMAS")];

        // SLCM and SCELE finished, EMAS 3 timed out.
        var merged = CampusDeadlineMerge.AfterSync(cached, [D("new-scele", "SCELE")], [SyncStepId.SlcmSchedule, SyncStepId.SceleLms]);
        Assert.Equal(["old-emas", "new-scele"], merged.Select(d => d.Id));

        // A service that finished with nothing due clears its own list only.
        Assert.Equal(["old-emas"], CampusDeadlineMerge.AfterSync(cached, [], [SyncStepId.SceleLms]).Select(d => d.Id));
        Assert.Equal(2, CampusDeadlineMerge.AfterSync(cached, [], [SyncStepId.SlcmSchedule]).Count);
    }

    [Fact]
    public void SameTitleAndDueInTwoCoursesStaysTwoTasks()
    {
        var due = new DateTimeOffset(2027, 1, 10, 23, 59, 0, TimeSpan.FromHours(7));
        var web = new AcademicDeadline("SCELE:1", "Tugas 1", "PBP", due, false, "SCELE");
        var key = web with { Id = "scele.cs.ui.ac.id:1", Source = "scele.cs.ui.ac.id" };
        var other = web with { Id = "SCELE:2", CourseName = "Basis Data" };
        Assert.Equal(["SCELE:1", "SCELE:2"], CampusDeadlineMerge.Combine([web, other], [key]).Select(d => d.Id));
    }

    [Theory]
    [InlineData(HttpStatusCode.Unauthorized, true)]
    [InlineData(HttpStatusCode.Forbidden, false)]
    public async Task EdunexOnlyDropsTheTokenOn401(HttpStatusCode status, bool expired)
    {
        var client = new EdunexClient(new HttpClient(new StubHandler(_ => (status, "{}"))));
        var ex = await Assert.ThrowsAsync<EdunexException>(() => client.FetchAllDeadlinesAsync("a.b.c"));
        Assert.Equal(expired, ex.IsUnauthorized);
    }

    [Fact]
    public void CampusSwitchNeedsTwoConfirmations()
    {
        var flow = new CampusSwitchFlow();
        Assert.False(flow.Begin(new(CampusKind.UI, UIFacultyMode.Fasilkom), new(CampusKind.UI, UIFacultyMode.Fasilkom)));
        Assert.True(flow.Begin(new(CampusKind.ITB, UIFacultyMode.Fasilkom), new(CampusKind.UGM, UIFacultyMode.Fasilkom)));
        Assert.Throws<InvalidOperationException>(() => flow.Finish(true));
        flow.Confirm();
        Assert.Equal(CampusSwitchStage.ChooseCredentialCleanup, flow.Stage);
        var result = flow.Finish(deletePreviousCredentials: true);
        Assert.Equal(CampusKind.UGM, result.Target.Campus);
        Assert.Equal([CampusCredentials.EdunexToken], result.SecretsToDelete);

        var keep = new CampusSwitchFlow();
        keep.Begin(new(CampusKind.UI, UIFacultyMode.Fasilkom), new(CampusKind.UI, UIFacultyMode.NonFasilkom));
        keep.Confirm();
        Assert.Empty(keep.Finish(deletePreviousCredentials: false).SecretsToDelete);

        var cancelled = new CampusSwitchFlow();
        cancelled.Begin(new(CampusKind.UI, UIFacultyMode.Fasilkom), new(CampusKind.ITB, UIFacultyMode.Fasilkom));
        cancelled.Cancel();
        Assert.Throws<InvalidOperationException>(() => cancelled.Confirm());
    }

    // MARK: - SIMASTER positive proof

    [Fact]
    public void SimasterWaitsOnSsoHost() =>
        Assert.Equal(SimasterAuthState.WaitingForAuthOrVerification, SimasterPage.Classify(new Uri("https://sso.ugm.ac.id/cas/login"), "Login", "<form>"));

    [Theory]
    [InlineData("https://simaster.ugm.ac.id/ugmfw/signin_simaster", "<input type=\"password\"><a href=\"/portal/beranda\">")]
    [InlineData("https://simaster.ugm.ac.id/", "<img id=\"captcha\"><div id=\"subcontent-element\">")]
    [InlineData("https://simaster.ugm.ac.id/", "<label>Masukkan angka berikut</label><input name=\"jawaban\">")]
    [InlineData("https://simaster.ugm.ac.id/", "<input autocomplete=\"one-time-code\">")]
    [InlineData("https://simaster.ugm.ac.id/", "<input name=\"kode_verifikasi\">")]
    public void SimasterHoldsWindowDuringChallenge(string url, string html) =>
        Assert.Equal(SimasterAuthState.WaitingForAuthOrVerification, SimasterPage.Classify(new Uri(url), "SIMASTER", html));

    [Fact]
    public void SimasterNeedsPositiveProofNotJustAbsenceOfLogin() =>
        Assert.Equal(SimasterAuthState.WaitingForAuthOrVerification, SimasterPage.Classify(new Uri("https://simaster.ugm.ac.id/"), "SIMASTER", "<html><body>Loading…</body></html>"));

    [Fact]
    public void SimasterDashboardAndSchedulePageAreRecognised()
    {
        Assert.Equal(SimasterAuthState.AuthenticatedDashboard,
            SimasterPage.Classify(new Uri("https://simaster.ugm.ac.id/beranda"), "SIMASTER", "<nav id=\"px-demo-nav\"></nav><a href=\"/ugmfw/signin/signout\">Keluar</a>"));
        Assert.Equal(SimasterAuthState.AuthenticatedSchedulePage,
            SimasterPage.Classify(new Uri("https://simaster.ugm.ac.id/akademik/mhs_jadwal_kuliah/"), "Jadwal", "<select name=\"sesiId\"></select><a href=\"signout_proses\">"));
        Assert.Equal(SimasterAuthState.NotFound,
            SimasterPage.Classify(new Uri("https://simaster.ugm.ac.id/x"), "UGMFW", "<h1>Not Found</h1> ugmfw"));
    }

    private const string Simaster8Col = """
        <meta name="lumi-semester" content="Semester Gasal 2026/2027 22/123456/PA/12345">
        <table class="table"><thead><tr><th>No</th><th>Kode MK</th><th>Nama Mata Kuliah</th><th>SKS</th><th>Kelas</th><th>Pengambilan Ke</th><th>Dosen</th><th>Jadwal Kuliah</th></tr></thead>
        <tbody>
        <tr><td>1.</td><td>MII211101</td><td>Basis Data</td><td>3</td><td>KOM-A</td><td>1</td><td>Dr. Sari</td><td>Senin, 07:30-09:10 Ruang K.1.2<br>Rabu, 13:00 - 14:40 Ruang Lab 3</td></tr>
        <tr><td>2</td><td>MII212202</td><td>Sistem Operasi (KOM-B)</td><td>3</td><td>KOM-B</td><td>1</td><td>Budi, M.Kom.</td><td><ul><li>Jumat, 09.20-11.00 Ruang S.2</li></ul></td></tr>
        </tbody></table>
        """;

    [Fact]
    public void SimasterEightColumnTableParsesPackedMeetings()
    {
        var (sessions, diag) = SimasterPage.ParseSchedule(Simaster8Col);
        Assert.Equal(3, sessions.Count);
        var bd = sessions[0];
        Assert.Equal(("MII211101", "Basis Data (KOM-A)", DayOfWeek.Monday), (bd.CourseCode, bd.CourseName, bd.Weekday));
        Assert.Equal((new TimeOnly(7, 30), new TimeOnly(9, 10), "K.1.2", "Dr. Sari"), (bd.Start, bd.End, bd.Location, bd.Lecturer));
        Assert.Equal(DayOfWeek.Wednesday, sessions[1].Weekday);
        Assert.Equal("Lab 3", sessions[1].Location);
        Assert.Equal("Sistem Operasi (KOM-B)", sessions[2].CourseName);
        Assert.Equal(new TimeOnly(9, 20), sessions[2].Start);
        Assert.Equal(3, diag.ParsedSessionCount);
        Assert.Equal("Semester Gasal 2026/2027 22//PA/12345", diag.SemesterLabel);
    }

    [Fact]
    public void SimasterZeroClassesStillCountsAsSynced()
    {
        var (sessions, diag) = SimasterPage.ParseSchedule("<table><tr><th>No</th><th>Kode MK</th></tr></table>");
        Assert.Empty(sessions);
        Assert.Equal(1, diag.TableCount);
        var view = new WeeklyScheduleView(ScheduleScope.Today, DayOfWeek.Monday, DayOfWeek.Monday, sessions, IsSynced: true, DateTimeOffset.UnixEpoch, null);
        Assert.Equal("Synced just now · 0 classes", view.StatusText(DateTimeOffset.UnixEpoch.AddSeconds(5)));
    }

    [Fact]
    public void WeeklyViewSwitchesTodayAndWeek()
    {
        var (sessions, _) = SimasterPage.ParseSchedule(Simaster8Col);
        var today = new WeeklyScheduleView(ScheduleScope.Today, DayOfWeek.Friday, DayOfWeek.Monday, sessions, true, null, null);
        Assert.Single(today.VisibleSessions);
        var week = today with { Scope = ScheduleScope.Week };
        Assert.Equal("Sistem Operasi (KOM-B)", week.VisibleSessions.Single().CourseName);
        Assert.Equal(6, WeeklyScheduleView.WeekStrip.Count);
        Assert.Equal("Sen", WeeklyScheduleView.ShortDayName(WeeklyScheduleView.WeekStrip[0]));
        Assert.Equal(1, week.CountFor(DayOfWeek.Wednesday));
    }

    [Fact]
    public void SimasterClassicDayHeaderTableStillParses()
    {
        var html = "<h4>Selasa</h4><table><tr><td>1</td><td>MII3001 Kecerdasan Buatan</td><td>08:00 - 09:40</td><td>R. 201</td><td>Ani</td></tr></table>";
        var s = Assert.Single(SimasterPage.ParseSchedule(html).Sessions);
        Assert.Equal((DayOfWeek.Tuesday, "MII3001", "Kecerdasan Buatan", "R. 201", "Ani"), (s.Weekday, s.CourseCode, s.CourseName, s.Location, s.Lecturer));
    }

    // MARK: - Other campus parsers

    [Fact]
    public void SlcmJsonParsesDayCodesAndClassNames()
    {
        const string schedule = """{"data":[{"course_name":"Basis Data","course_code":"CSGE602070","day_code":1,"start_time":"08:00:00","end_time":"09:40:00","room":"2.2301","lecturers":["A","B"]},{"course_name":"Agama","day_name":"Minggu","start_time":"10.00","end_time":"11.40"},{"course_name":"","day_code":2,"start_time":"1","end_time":"2"}]}""";
        const string classes = """{"data":[{"course_name":"Basis Data","class_name":"Kelas A"}]}""";
        var sessions = SlcmParser.Parse(schedule, classes);
        Assert.Equal(2, sessions.Count);
        Assert.Equal((DayOfWeek.Monday, "Basis Data (Kelas A)", "A, B"), (sessions[0].Weekday, sessions[0].CourseName, sessions[0].Lecturer));
        Assert.Equal(DayOfWeek.Sunday, sessions[1].Weekday);
        Assert.Throws<System.Text.Json.JsonException>(() => SlcmParser.Parse("""{"oops":1}"""));
    }

    [Fact]
    public void SixPagesParse()
    {
        Assert.Equal("13522001", SixParser.ParseNim("<a href=\"/app/mahasiswa:13522001/statusmhs\">"));
        Assert.Throws<FormatException>(() => SixParser.ParseNim("<a href=\"/app/dosen:1987\">"));
        var meta = SixParser.ParseStatus("<a href=\"/kelas/jadwal/mahasiswa/5521\">Jadwal</a> Semester 1-2026/2027", "13522001");
        Assert.Equal(("5521", "2026-1"), (meta.StudentId, meta.Term));
        Assert.Equal("/app/mahasiswa:13522001+2026-1/kelas/jadwal/mahasiswa/5521?bulan=202612", SixParser.TimetablePath(meta, new DateTimeOffset(2026, 11, 30, 18, 0, 0, TimeSpan.Zero)));

        const string grid = """
            <tr><td><div title="Algoritma (Kuliah)"><a data-url="/x/pertemuan/77" data-kuliah="IF2211 Strategi Algoritma">07:00-09:00 (Kuliah 7602)</a></div></td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
            <tr><td><div title="Algoritma (Kuliah)"><a data-url="/x/pertemuan/78" data-kuliah="IF2211 Strategi Algoritma">07:00-09:00 (Kuliah 7602)</a></div></td><td></td><td><div title="Fisika Dasar (Praktikum)"><span class="text-muted">FI1201 13:00-15:00 (Praktikum Lab)</span></div></td><td></td><td></td><td></td><td></td></tr>
            """;
        var sessions = SixParser.ParseTimetable(grid);
        Assert.Equal(2, sessions.Count);
        Assert.Equal((DayOfWeek.Monday, "IF2211", "Strategi Algoritma", "7602"), (sessions[0].Weekday, sessions[0].CourseCode, sessions[0].CourseName, sessions[0].Location));
        Assert.Equal((DayOfWeek.Wednesday, "Fisika Dasar", "Lab"), (sessions[1].Weekday, sessions[1].CourseName, sessions[1].Location));
    }

    [Fact]
    public void MoodleAjaxFirstThenDomFallback()
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
        const string ajax = """[{"error":false,"data":{"events":[{"id":9,"name":"Tugas 1","timesort":1800086400,"course":{"fullname":"PBP"},"action":{"actionable":true}}]}}]""";
        var (fromAjax, usedDom) = MoodleDashboard.ParseCapture([ajax], null, "SCELE", MoodleSource.Scele.Site, now);
        Assert.False(usedDom);
        Assert.Equal(("SCELE:9", "Tugas 1", "PBP"), (fromAjax[0].Id, fromAjax[0].Title, fromAjax[0].CourseName));

        const string html = """<div data-region="event-list-item" data-event-id="31"><a href="https://scele.cs.ui.ac.id/mod/assign/view.php?id=5">Kuis 2</a><small>Statistika</small><span data-timestamp="1800172800"></span></div>""";
        var (fromDom, usedFallback) = MoodleDashboard.ParseCapture(["""[{"error":true,"exception":{}}]"""], html, "SCELE", MoodleSource.Scele.Site, now);
        Assert.True(usedFallback);
        Assert.Equal(("SCELE:dom-event-31", "Kuis 2", "Statistika"), (fromDom[0].Id, fromDom[0].Title, fromDom[0].CourseName));
        Assert.Null(MoodleDashboard.ParseAjax("not json", "SCELE"));
    }

    [Fact]
    public void TeamsAndEdunexPayloadsParse()
    {
        var now = new DateTimeOffset(2026, 12, 15, 0, 0, 0, TimeSpan.Zero);
        var teams = TeamsAssignmentsParser.Parse("""{"value":[{"id":"a1","displayName":"Essay","dueDateTime":"2026-12-20T16:59:00Z","status":"assigned","className":"KU1001"},{"id":"a2","displayName":"Old","dueDateTime":"2026-01-01T00:00:00Z"}]}""", now);
        var t = Assert.Single(teams);
        Assert.Equal(("teams:a1", "Essay", "KU1001", false), (t.Id, t.Title, t.CourseName, t.IsSubmitted));

        var courses = EdunexClient.ParseCourses("""{"data":[{"course_id":10,"course_code":"IF3110","courses_name":"Web [Parent Class]","class_id":1},{"course_id":11,"course_code":"IF3110","courses_name":"Web","class_id":1}]}""");
        var course = Assert.Single(courses);
        Assert.Equal(("Web", 11), (course.CourseName, course.CourseId));
        Assert.Equal([11, 10], course.AllCourseIds);
        var tasks = EdunexClient.ParseTasks("""{"data":[{"id":5,"attributes":{"name":"Tubes","end_at":"2026-12-18 23:59:00","answers":[{"is_sent":1,"updated_at":"2026-12-17 10:00:00"}]}}]}""", "Web");
        Assert.True(Assert.Single(tasks).IsSubmitted);
    }

    [Fact]
    public void SemesterLabelDropsPlaceholdersAndIds()
    {
        Assert.Null(ScheduleParseDiagnostics.SanitizeSemesterLabel("-- Pilih Semester --"));
        Assert.Equal("Genap 2026", ScheduleParseDiagnostics.SanitizeSemesterLabel("Genap  2026 mahasiswa@mail.ugm.ac.id"));
        Assert.Equal(48, ScheduleParseDiagnostics.SanitizeSemesterLabel(new string('a', 80))!.Length);
    }
}
