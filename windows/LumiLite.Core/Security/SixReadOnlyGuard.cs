namespace LumiLite.Core.Security;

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
