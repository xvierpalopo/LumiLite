using LumiLite.Core.Campus;

namespace LumiLite.Core.Security;

public enum SyncPurpose
{
    SlcmSchedule,
    SimasterSchedule,
    EdunexToken,
    TeamsAssignments,
    SixSchedule,
}

/// <summary>
/// Domain allowlists for the ephemeral WebView2 sync windows (parity with the macOS WKWebView
/// allowlists). Only HTTPS top-level navigations to listed hosts (or their subdomains) are allowed.
/// </summary>
public static class NavigationPolicy
{
    private static readonly string[] MicrosoftSignIn =
        ["login.microsoftonline.com", "login.live.com", "aadcdn.msftauth.net", "aadcdn.msauth.net", "login.windows.net", "device.login.microsoftonline.com"];

    public static IReadOnlyList<string> AllowedHosts(SyncPurpose purpose) => purpose switch
    {
        SyncPurpose.SlcmSchedule => ["slcm.ui.ac.id", "sso.ui.ac.id", "login.ui.ac.id"],
        SyncPurpose.SimasterSchedule => ["simaster.ugm.ac.id", "sso.ugm.ac.id"],
        SyncPurpose.EdunexToken => ["edunex.itb.ac.id", "sso-edunex.itb.ac.id", .. MicrosoftSignIn],
        SyncPurpose.TeamsAssignments => ["teams.microsoft.com", "teams.cloud.microsoft", "assignments.onenote.com", .. MicrosoftSignIn],
        SyncPurpose.SixSchedule => ["six.itb.ac.id", .. MicrosoftSignIn],
        _ => [],
    };

    public static bool IsNavigationAllowed(SyncPurpose purpose, Uri? uri)
    {
        if (uri is null || !uri.IsAbsoluteUri || uri.Scheme != Uri.UriSchemeHttps || !string.IsNullOrEmpty(uri.UserInfo))
        {
            return false;
        }

        var host = uri.IdnHost.TrimEnd('.').ToLowerInvariant();
        return AllowedHosts(purpose).Any(allowed => host == allowed || host.EndsWith("." + allowed, StringComparison.Ordinal));
    }

    public static SyncPurpose ScheduleSyncFor(CampusKind campus) => campus switch
    {
        CampusKind.UI => SyncPurpose.SlcmSchedule,
        CampusKind.UGM => SyncPurpose.SimasterSchedule,
        _ => SyncPurpose.SixSchedule,
    };
}

/// <summary>SIX ITB read-only guard: stop on any private or state-changing path.</summary>
public static class SixReadOnlyGuard
{
    private static readonly string[] PrivateSegments = ["datainduk", "controlpanel", "ktm", "pddikti", "krs", "drs", "urs", "hadir", "presensi"];
    public static readonly TimeSpan MinimumRequestGap = TimeSpan.FromSeconds(2);
    public static readonly TimeSpan RateLimitBackoff = TimeSpan.FromMinutes(15);

    public static bool IsPrivatePath(Uri uri)
    {
        var path = uri.AbsolutePath.ToLowerInvariant();
        return PrivateSegments.Any(seg => path.Split('/', StringSplitOptions.RemoveEmptyEntries).Any(p => p == seg || p.StartsWith(seg + "?", StringComparison.Ordinal)));
    }

    public static bool IsSignedInLanding(Uri uri, string html) =>
        uri.Host.Equals("six.itb.ac.id", StringComparison.OrdinalIgnoreCase)
        && !uri.AbsolutePath.StartsWith("/login", StringComparison.OrdinalIgnoreCase)
        && !uri.AbsolutePath.StartsWith("/logout", StringComparison.OrdinalIgnoreCase)
        && !uri.AbsolutePath.StartsWith("/pub", StringComparison.OrdinalIgnoreCase)
        && html.Contains("/logout", StringComparison.OrdinalIgnoreCase);

    /// <summary>The <c>khongguan</c> session cookie value must match <c>^[\w%+/=.-]+$</c>.</summary>
    public static bool IsValidSessionCookie(string? value) =>
        !string.IsNullOrEmpty(value) && value.All(c => char.IsAsciiLetterOrDigit(c) || "_%+/=.-".Contains(c));
}
