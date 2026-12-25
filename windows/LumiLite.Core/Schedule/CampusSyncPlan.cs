using System.Text.Json;
using LumiLite.Core.Campus;
using LumiLite.Core.Mascot;

namespace LumiLite.Core.Schedule;

public enum NavigationDecisionKind
{
    Allow,
    Cancel,
    UpgradeToHttps,
}

public sealed record NavigationDecision(NavigationDecisionKind Kind, Uri? UpgradedUri = null);

/// <summary>
/// Strict host allowlist for the ephemeral WebView2 sync window. A host matches only when it equals
/// an allowed domain or ends with <c>"." + domain</c> (dot-boundary), so <c>slcm.ui.ac.id.evil.com</c>
/// and <c>evilslcm.ui.ac.id</c> never pass. Parity with macOS <c>EphemeralWebSyncEngine.isHostAllowed</c>.
/// </summary>
public static class HostAllowlist
{
    public static string Normalize(string? host) => (host ?? string.Empty).Trim().ToLowerInvariant().Trim('.');

    public static bool IsHostAllowed(string? host, IEnumerable<string> allowedDomains)
    {
        var h = Normalize(host);
        if (h.Length == 0) return false;
        foreach (var raw in allowedDomains)
        {
            var d = Normalize(raw);
            if (d.Length == 0) continue;
            if (h == d || h.EndsWith("." + d, StringComparison.Ordinal)) return true;
        }

        return false;
    }

    /// <summary>HTTPS to an allowed host is allowed; plain HTTP top-level navigations to an allowed host are upgraded; everything else is cancelled.</summary>
    public static NavigationDecision Resolve(Uri? uri, IEnumerable<string> allowedDomains, bool isMainFrame)
    {
        if (uri is null || !uri.IsAbsoluteUri) return new NavigationDecision(NavigationDecisionKind.Cancel);
        var scheme = uri.Scheme.ToLowerInvariant();
        if (scheme == "about")
        {
            var abs = uri.AbsoluteUri.ToLowerInvariant();
            return new NavigationDecision(abs is "about:blank" or "about:srcdoc" ? NavigationDecisionKind.Allow : NavigationDecisionKind.Cancel);
        }

        if (!string.IsNullOrEmpty(uri.UserInfo)) return new NavigationDecision(NavigationDecisionKind.Cancel);
        var allowed = IsHostAllowed(uri.IdnHost, allowedDomains);
        if (scheme == "https") return new NavigationDecision(allowed ? NavigationDecisionKind.Allow : NavigationDecisionKind.Cancel);
        if (scheme == "http" && isMainFrame && allowed)
        {
            var b = new UriBuilder(uri) { Scheme = Uri.UriSchemeHttps, Port = uri.IsDefaultPort || uri.Port == 80 ? -1 : uri.Port };
            return new NavigationDecision(NavigationDecisionKind.UpgradeToHttps, b.Uri);
        }

        return new NavigationDecision(NavigationDecisionKind.Cancel);
    }

    /// <summary>JS prelude that aborts an injected script unless <c>location.hostname</c> is on the allowlist (same dot-boundary rule).</summary>
    public static string HostGuardJs(IEnumerable<string> allowedHosts)
    {
        var list = allowedHosts.Select(Normalize).Where(h => h.Length > 0).Distinct().ToArray();
        if (list.Length == 0) return "return;";
        return "var __h=(location.hostname||'').toLowerCase().replace(/\\.$/,'');var __a=" + JsonSerializer.Serialize(list) +
               ";var __ok=false;for(var __i=0;__i<__a.length;__i++){var __d=__a[__i];if(__h===__d||__h.endsWith('.'+__d)){__ok=true;break;}}if(!__ok)return;";
    }
}

public enum UIFacultyMode
{
    Fasilkom,
    NonFasilkom,
}

public enum SyncStepId
{
    SlcmSchedule,
    SceleLms,
    Emas3Lms,
    ElokLms,
    SimasterSchedule,
    SixSchedule,
    EdunexLms,
    TeamsLms,
}

public enum SyncStepKind
{
    /// <summary>Waits for fetch/XHR payloads whose key matches <see cref="SyncStep.RequiredPayloadKeys"/>.</summary>
    InterceptPayloads,
    /// <summary>Moodle <c>/my/</c>: AJAX via <c>sesskey</c>, with the page HTML for DOM fallback.</summary>
    MoodleDashboard,
    /// <summary>SIMASTER: positive-proof gate, then the schedule content partial.</summary>
    SimasterSchedule,
    /// <summary>SIX: signed-in landing, then read-only same-origin GETs guarded by <c>SixReadOnlyGuard</c>.</summary>
    SixReadOnly,
    /// <summary>Edunex: reads the JWT from <c>localStorage.auth</c>.</summary>
    LocalStorageToken,
}

public sealed record SyncStep(
    SyncStepId Id,
    string Title,
    Uri StartUri,
    SyncStepKind Kind,
    IReadOnlyList<string> StepHosts,
    IReadOnlyList<string> CompletionHosts,
    IReadOnlyList<string> RequiredPayloadKeys,
    IReadOnlyList<string> DocumentScripts,
    TimeSpan Timeout)
{
    public string DisplayName => Id switch
    {
        SyncStepId.SlcmSchedule => "SLCM",
        SyncStepId.SceleLms => "SCELE",
        SyncStepId.Emas3Lms => "EMAS 3",
        SyncStepId.ElokLms => "eLOK",
        SyncStepId.SimasterSchedule => "SIMASTER",
        SyncStepId.SixSchedule => "SIX",
        SyncStepId.EdunexLms => "Edunex",
        _ => "MS Teams",
    };

    public bool IsCompletionHost(string? host) => HostAllowlist.IsHostAllowed(host, CompletionHosts);
}

public sealed record CampusSyncOptions(CampusKind Campus, UIFacultyMode Faculty = UIFacultyMode.Fasilkom, bool IncludeUIEmas3 = false, bool IncludeItbTeams = false);

public sealed record CampusSyncPlan(CampusSyncOptions Options, string WindowTitle, IReadOnlyList<string> AllowedHosts, IReadOnlyList<SyncStep> Steps, TimeSpan TotalTimeout)
{
    public string ServiceSummary => string.Join(" + ", Steps.Select(s => s.DisplayName));

    public bool IsNavigationAllowed(Uri? uri) => HostAllowlist.Resolve(uri, AllowedHosts, isMainFrame: true).Kind != NavigationDecisionKind.Cancel;
}

public sealed record MoodleSource(SyncStepId Id, string Name, Uri Site, IReadOnlyList<string> SsoHosts)
{
    /// <summary>SSO UI hosts, listed one by one (never <c>ui.ac.id</c>) so non-Fasilkom plans cannot reach SCELE. Must stay first: the sources below read it.</summary>
    internal static readonly string[] UiSso = ["sso.ui.ac.id", "login.ui.ac.id", "accounts.ui.ac.id", "cas.ui.ac.id", "academic.ui.ac.id"];

    public static readonly MoodleSource Scele = new(SyncStepId.SceleLms, "SCELE UI", new Uri("https://scele.cs.ui.ac.id/"), ["scele.cs.ui.ac.id", .. UiSso]);
    public static readonly MoodleSource Emas3 = new(SyncStepId.Emas3Lms, "EMAS 3 UI", new Uri("https://emas3.ui.ac.id/"), ["emas3.ui.ac.id", .. UiSso]);
    public static readonly MoodleSource Elok = new(SyncStepId.ElokLms, "eLOK UGM", new Uri("https://elok.ugm.ac.id/"), ["elok.ugm.ac.id", "sso.ugm.ac.id"]);

    public string Host => Site.Host;
    public Uri Dashboard => new(Site, "my/");

    /// <summary>Short label stored on each deadline, e.g. "SCELE", "EMAS" or "eLOK".</summary>
    public string DeadlineSource => Name.Split(' ')[0];
}

/// <summary>Builds the one-door, one-window sync plan per campus (parity with macOS <c>UnifiedCampusSSOSyncService</c>).</summary>
public static class CampusSyncPlanner
{
    public static readonly Uri UgmElokLogin = new("https://elok.ugm.ac.id/login/index.php?authCAS=CAS");
    public static readonly Uri SlcmSchedulePage = new("https://slcm.ui.ac.id/akademik/course-plan/view-schedule");
    public static readonly Uri EdunexSso = new("https://sso-edunex.itb.ac.id/");
    public static readonly Uri TeamsStart = new("https://teams.microsoft.com/");

    private static readonly string[] MicrosoftSignIn = ["login.microsoftonline.com", "login.microsoft.com", "login.live.com", "account.live.com", "aadcdn.msftauth.net", "aadcdn.msauth.net", "sso.itb.ac.id", "sts.itb.ac.id"];
    private static readonly string[] SlcmHosts = ["slcm.ui.ac.id", .. MoodleSource.UiSso];
    private static readonly string[] SimasterHosts = ["simaster.ugm.ac.id", "sso.ugm.ac.id"];
    private static readonly string[] SixHosts = ["six.itb.ac.id", .. MicrosoftSignIn];
    private static readonly string[] EdunexHosts = ["sso-edunex.itb.ac.id", "edunex.itb.ac.id", .. MicrosoftSignIn];
    private static readonly string[] TeamsHosts = ["teams.microsoft.com", "teams.cloud.microsoft", "assignments.onenote.com", "substrate.office.com", "statics.teams.cdn.office.net", .. MicrosoftSignIn];

    public static CampusSyncPlan Build(CampusSyncOptions options) => options.Campus switch
    {
        CampusKind.UI => BuildUI(options),
        CampusKind.UGM => BuildUGM(options),
        _ => BuildITB(options),
    };

    private static CampusSyncPlan BuildUI(CampusSyncOptions options)
    {
        var slcm = new SyncStep(
            SyncStepId.SlcmSchedule, "Login via SSO UI · SLCM", SlcmSchedulePage, SyncStepKind.InterceptPayloads, SlcmHosts, ["slcm.ui.ac.id"], ["schedule"],
            [
                SyncScripts.FetchXhrInterceptor([@"\/course-plan\/me\/schedule(?:[?#]|$)", @"\/course-plan\/me\/classes(?:[?#]|$)"], ["slcm.ui.ac.id"]),
                SyncScripts.SsoAutoContinue(["slcm.ui.ac.id"]),
            ],
            TimeSpan.FromSeconds(240));
        var steps = new List<SyncStep> { slcm };
        if (options.Faculty == UIFacultyMode.Fasilkom)
        {
            steps.Add(MoodleStep(MoodleSource.Scele, "Sync SCELE UI", null));
            if (options.IncludeUIEmas3) steps.Add(MoodleStep(MoodleSource.Emas3, "Sync EMAS 3 UI", null));
        }
        else
        {
            // Non-Fasilkom: SLCM + EMAS 3 only. SCELE is never opened or allowed.
            steps.Add(MoodleStep(MoodleSource.Emas3, "Sync EMAS 3 UI", null));
        }

        return Plan(options, "Login via SSO UI", steps, TimeSpan.FromSeconds(900));
    }

    private static CampusSyncPlan BuildUGM(CampusSyncOptions options)
    {
        var elok = MoodleStep(MoodleSource.Elok, "Login via SSO UGM · eLOK", UgmElokLogin, TimeSpan.FromSeconds(240));
        var simaster = new SyncStep(
            SyncStepId.SimasterSchedule, "Sync SIMASTER UGM", SimasterPage.Portal, SyncStepKind.SimasterSchedule, SimasterHosts, ["simaster.ugm.ac.id"], ["mhs_jadwal_kuliah/content"],
            [
                SyncScripts.FetchXhrInterceptor([@"\/akademik\/mhs_jadwal_kuliah\/content\/?"], ["simaster.ugm.ac.id"]),
                SyncScripts.SsoAutoContinue(["simaster.ugm.ac.id"]),
            ],
            TimeSpan.FromSeconds(300));
        return Plan(options, "Login via SSO UGM", [elok, simaster], TimeSpan.FromSeconds(900), "ugm.ac.id");
    }

    private static CampusSyncPlan BuildITB(CampusSyncOptions options)
    {
        var six = new SyncStep(SyncStepId.SixSchedule, "Login via INA / MS365 ITB · SIX", SixParser.LoginMs365, SyncStepKind.SixReadOnly, SixHosts, ["six.itb.ac.id"], [], [], TimeSpan.FromSeconds(240));
        var edunex = new SyncStep(
            SyncStepId.EdunexLms, "Sync Edunex ITB", EdunexSso, SyncStepKind.LocalStorageToken, EdunexHosts, ["edunex.itb.ac.id"], ["auth"],
            [SyncScripts.LocalStorageReader("auth", ["edunex.itb.ac.id"])],
            TimeSpan.FromSeconds(180));
        var steps = new List<SyncStep> { six, edunex };
        if (options.IncludeItbTeams)
        {
            steps.Add(new SyncStep(
                SyncStepId.TeamsLms, "Sync Microsoft Teams Assignments", TeamsStart, SyncStepKind.InterceptPayloads, TeamsHosts,
                ["teams.microsoft.com", "teams.cloud.microsoft", "assignments.onenote.com"], ["assignments"],
                [SyncScripts.FetchXhrInterceptor([@"\/education\/me\/assignments", @"\/education\/classes\/[^/]+\/assignments", @"assignments\.onenote\.com.*\/assignments", @"\/assignments(?:\?|$)"], ["teams.microsoft.com", "teams.cloud.microsoft", "assignments.onenote.com", "substrate.office.com"])],
                TimeSpan.FromSeconds(180)));
        }

        return Plan(options, "Login via INA / MS365 ITB", steps, TimeSpan.FromSeconds(360));
    }

    private static SyncStep MoodleStep(MoodleSource source, string title, Uri? start, TimeSpan? timeout = null) =>
        new(source.Id, title, start ?? source.Dashboard, SyncStepKind.MoodleDashboard, source.SsoHosts, [source.Host], [SyncScripts.MoodleAjaxPayloadKey],
            [SyncScripts.MoodleDashboardAjax([source.Host]), SyncScripts.SsoAutoContinue([source.Host])], timeout ?? TimeSpan.FromSeconds(180));

    private static CampusSyncPlan Plan(CampusSyncOptions options, string title, IReadOnlyList<SyncStep> steps, TimeSpan total, params string[] extraHosts) =>
        new(options, title, steps.SelectMany(s => s.StepHosts).Concat(extraHosts).Select(HostAllowlist.Normalize).Distinct().ToList(), steps, total);
}

/// <summary>
/// Read-only JavaScript injected into the sync WebView2. Every script starts with the host guard and
/// reports back only through <c>window.chrome.webview.postMessage</c>; nothing is written to the page.
/// </summary>
public static class SyncScripts
{
    public const string MoodleAjaxPayloadKey = "moodle_dashboard_ajax";

    private const string PostFn =
        "function __lumiPost(kind,key,url,body){try{if(window.chrome&&window.chrome.webview){window.chrome.webview.postMessage({kind:kind,key:key,url:String(url||''),body:String(body||'')});}}catch(_){}}";

    public static string FetchXhrInterceptor(IEnumerable<string> urlPatterns, IEnumerable<string> allowedHosts) =>
        "(function(){" + HostAllowlist.HostGuardJs(allowedHosts) + "if(window.__lumiIntercept)return;window.__lumiIntercept=true;" + PostFn +
        "var __p=" + JsonSerializer.Serialize(urlPatterns.ToArray()) + ".map(function(s){return new RegExp(s,'i');});" +
        "function __m(u){for(var i=0;i<__p.length;i++){var r=__p[i].exec(String(u||''));if(r)return r[0];}return null;}" +
        "var __f=window.fetch;if(__f){window.fetch=function(i,o){var u=(i&&i.url)?i.url:i;return __f.apply(this,arguments).then(function(res){try{var k=__m(u);if(k&&res&&res.ok){res.clone().text().then(function(t){__lumiPost('intercept',k,u,t);});}}catch(_){}return res;});};}" +
        "var __o=XMLHttpRequest.prototype.open,__s=XMLHttpRequest.prototype.send;" +
        "XMLHttpRequest.prototype.open=function(m,u){this.__lumiUrl=u;return __o.apply(this,arguments);};" +
        "XMLHttpRequest.prototype.send=function(){var x=this;x.addEventListener('load',function(){try{var k=__m(x.__lumiUrl);if(k&&x.status>=200&&x.status<300&&(x.responseType===''||x.responseType==='text')){__lumiPost('intercept',k,x.__lumiUrl,x.responseText);}}catch(_){}});return __s.apply(this,arguments);};" +
        "})();";

    /// <summary>
    /// On a portal's own login page (host-guarded, so never on the SSO form itself), follows the "Sign in with SSO"
    /// link at most twice per tab, so one SSO session carries through every step without extra clicks.
    /// Parity with macOS <c>ssoAutoContinueScript</c>. Pages without such a link (SCELE, EMAS 3) are left untouched.
    /// </summary>
    public static string SsoAutoContinue(IEnumerable<string> portalHosts) =>
        "(function(){" + HostAllowlist.HostGuardJs(portalHosts) + """
        function __go(){try{
        if(/[?&]ticket=/.test(location.search))return;
        var path=(location.pathname||'').toLowerCase(),body=document.body;
        var simaster=!!document.querySelector('a[href*="/ugmfw/signin_simaster/signin_proses"]');
        var login=/login|signin|sign-in|auth|accounts/.test(path)||(body&&body.classList&&body.classList.contains('notloggedin'))||((path==='/'||path==='')&&simaster);
        if(!login)return;
        var n=Number(sessionStorage.getItem('lumi-sso-continue')||0);if(n>=2)return;
        var links=document.querySelectorAll('a[href]');
        for(var i=0;i<links.length;i++){
        var href=String(links[i].href||''),text=String(links[i].textContent||'').toLowerCase();
        if(/logout|signout|help|bantuan|faq|forgot|lupa|reset|register|daftar|panduan|guide/i.test(href))continue;
        if(/\b(lupa|forgot|reset|bantuan|help|faq|panduan|daftar|register)\b/i.test(text))continue;
        if(/[?&]authCAS=CAS\b/i.test(href)||/\/ugmfw\/signin_simaster\/signin_proses(?:[\/?#]|$)/i.test(href)||/^https:\/\/sso\.(ui|ugm)\.ac\.id\/(?:cas\d*\/)?login(?:[\/?#]|$)/i.test(href)){
        sessionStorage.setItem('lumi-sso-continue',String(n+1));location.assign(href);return;}}
        }catch(_){}}
        if(document.readyState==='loading'){document.addEventListener('DOMContentLoaded',__go);}else{__go();}
        })();
        """;

    public static string LocalStorageReader(string key, IEnumerable<string> allowedHosts) =>
        "(function(){" + HostAllowlist.HostGuardJs(allowedHosts) + PostFn +
        "var __k=" + JsonSerializer.Serialize(key) + ";var __n=0;" +
        "function __r(){try{var v=window.localStorage.getItem(__k);if(v&&v.indexOf('accessToken')!==-1){__lumiPost('localStorage',__k,location.href,v);return;}}catch(_){}if(++__n<20){setTimeout(__r,1500);}}" +
        "if(document.readyState==='loading'){document.addEventListener('DOMContentLoaded',__r);}else{__r();}" +
        "})();";

    /// <summary>Runs on an authenticated Moodle <c>/my/</c> page: reads <c>M.cfg.sesskey</c>, calls <c>/lib/ajax/service.php</c>, and always posts the page HTML for DOM fallback.</summary>
    public static string MoodleDashboardAjax(IEnumerable<string> allowedHosts) =>
        "(function(){" + HostAllowlist.HostGuardJs(allowedHosts) + PostFn +
        "function __run(){if(window.__lumiMoodle)return;var p=(location.pathname||'').toLowerCase();if(p.indexOf('/login')!==-1)return;" +
        "if(document.body&&document.body.classList&&document.body.classList.contains('notloggedin'))return;" +
        "var sk=null;try{if(window.M&&M.cfg&&M.cfg.sesskey)sk=String(M.cfg.sesskey);}catch(_){}" +
        "if(!sk){try{var h=document.documentElement.innerHTML;var m1=h.match(/\"sesskey\"\\s*:\\s*\"([^\"]+)\"/);if(m1)sk=m1[1];}catch(_){}}" +
        "if(!sk)return;window.__lumiMoodle=true;" +
        "if(p.indexOf('/my')!==0){location.replace('/my/');return;}" +
        "var now=Math.floor(Date.now()/1000);var url='/lib/ajax/service.php?sesskey='+encodeURIComponent(sk)+'&info=core_calendar_get_action_events_by_timesort';" +
        "var body=[{index:0,methodname:'core_calendar_get_action_events_by_timesort',args:{limitnum:50,timesortfrom:now-7*86400,timesortto:now+21*86400,limittononsuspendedevents:true}}];" +
        "function html(){__lumiPost('html','/my',location.href,document.documentElement?document.documentElement.outerHTML:'');}" +
        "fetch(url,{method:'POST',credentials:'same-origin',headers:{'Content-Type':'application/json','Accept':'application/json'},body:JSON.stringify(body)})" +
        ".then(function(r){return r.text();}).then(function(t){html();__lumiPost('intercept'," + JsonSerializer.Serialize(MoodleAjaxPayloadKey) + ",url,t||'[{\"error\":true}]');})" +
        ".catch(function(){html();__lumiPost('intercept'," + JsonSerializer.Serialize(MoodleAjaxPayloadKey) + ",url,'[{\"error\":true}]');});}" +
        "if(document.readyState==='loading'){document.addEventListener('DOMContentLoaded',__run);}else{__run();}" +
        "})();";

    /// <summary>Same-origin read-only GET used for SIX and the SIMASTER content partial. The caller validates <paramref name="path"/> first.</summary>
    public static string ReadOnlyGet(string path, string key, IEnumerable<string> allowedHosts) =>
        "(function(){" + HostAllowlist.HostGuardJs(allowedHosts) + PostFn +
        "fetch(" + JsonSerializer.Serialize(path) + ",{method:'GET',credentials:'same-origin',redirect:'follow'})" +
        ".then(function(r){return r.text().then(function(t){__lumiPost('html'," + JsonSerializer.Serialize(key) + ",r.url,r.ok?t:'');});})" +
        ".catch(function(){__lumiPost('html'," + JsonSerializer.Serialize(key) + ",'','');});" +
        "})();";

    /// <summary>Returns <c>[title, html]</c> as a JSON array for page classification.</summary>
    public const string PageSnapshot =
        "JSON.stringify([document.title||'',document.documentElement?document.documentElement.outerHTML.slice(0,400000):''])";
}

/// <summary>Combines a new sync with the offline cache so one failed service never erases another service's tasks.</summary>
public static class CampusDeadlineMerge
{
    private static readonly (SyncStepId Step, string Source)[] StepSources =
    [
        (SyncStepId.SceleLms, MoodleSource.Scele.DeadlineSource),
        (SyncStepId.Emas3Lms, MoodleSource.Emas3.DeadlineSource),
        (SyncStepId.ElokLms, MoodleSource.Elok.DeadlineSource),
        (SyncStepId.TeamsLms, "Teams"),
    ];

    /// <summary>Services that finished are replaced by <paramref name="captured"/>; the rest keep what was cached.</summary>
    public static List<AcademicDeadline> AfterSync(IEnumerable<AcademicDeadline> previous, IEnumerable<AcademicDeadline> captured, IReadOnlyCollection<SyncStepId> completed)
    {
        var refreshed = StepSources.Where(s => completed.Contains(s.Step)).Select(s => s.Source).ToHashSet(StringComparer.Ordinal);
        return [.. previous.Where(d => !refreshed.Contains(d.Source)), .. captured];
    }

    /// <summary>One list for the UI. The course is part of the key: two courses can both have "Tugas 1" due at the same time.</summary>
    public static List<AcademicDeadline> Combine(params IEnumerable<AcademicDeadline>[] sources) =>
        sources.SelectMany(s => s)
            .GroupBy(d => (d.Title, d.CourseName, d.DueAt))
            .Select(g => g.First())
            .OrderBy(d => d.DueAt)
            .ToList();
}

public enum CampusSwitchStage
{
    Idle,
    ConfirmSwitch,
    ChooseCredentialCleanup,
    Completed,
    Cancelled,
}

public sealed record CampusSelection(CampusKind Campus, UIFacultyMode Faculty);

public sealed record CampusSwitchResult(CampusSelection Target, IReadOnlyList<string> SecretsToDelete, bool ClearCachedSchedule);

/// <summary>
/// Two-step confirmation for changing campus or UI faculty in Settings: (1) confirm the switch,
/// (2) choose whether to delete the previous campus credentials stored with DPAPI.
/// </summary>
public sealed class CampusSwitchFlow
{
    private CampusSelection? _current;

    public CampusSwitchStage Stage { get; private set; } = CampusSwitchStage.Idle;
    public CampusSelection? Target { get; private set; }

    public bool Begin(CampusSelection current, CampusSelection target)
    {
        if (current == target)
        {
            Stage = CampusSwitchStage.Idle;
            return false;
        }

        _current = current;
        Target = target;
        Stage = CampusSwitchStage.ConfirmSwitch;
        return true;
    }

    public void Confirm()
    {
        if (Stage != CampusSwitchStage.ConfirmSwitch) throw new InvalidOperationException("Switch must be confirmed from the first step.");
        Stage = CampusSwitchStage.ChooseCredentialCleanup;
    }

    public CampusSwitchResult Finish(bool deletePreviousCredentials)
    {
        if (Stage != CampusSwitchStage.ChooseCredentialCleanup || _current is null || Target is null)
        {
            throw new InvalidOperationException("Credential cleanup is the second step of the switch.");
        }

        Stage = CampusSwitchStage.Completed;
        var secrets = deletePreviousCredentials ? CampusCredentials.SecretNames(_current.Campus) : [];
        return new CampusSwitchResult(Target, secrets, ClearCachedSchedule: true);
    }

    public void Cancel()
    {
        Stage = CampusSwitchStage.Cancelled;
        Target = null;
    }
}

/// <summary>Names of the DPAPI-protected secrets each campus may store (no secret values live in settings JSON).</summary>
public static class CampusCredentials
{
    public static string EdunexToken => "campus-itb-edunex";

    /// <summary>EMAS 3 key for non-Fasilkom, kept apart from the SCELE key so neither is ever sent to the other site.</summary>
    public static string Emas3Key => "moodle-ui-emas3";

    public static string MoodleKey(CampusKind campus) => $"moodle-{campus.ToString().ToLowerInvariant()}";

    public static IReadOnlyList<string> SecretNames(CampusKind campus) => campus switch
    {
        CampusKind.ITB => [EdunexToken],
        CampusKind.UI => [MoodleKey(campus), Emas3Key],
        _ => [MoodleKey(campus)],
    };
}
