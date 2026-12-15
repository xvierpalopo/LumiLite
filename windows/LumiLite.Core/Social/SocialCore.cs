using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace LumiLite.Core.Social;

public sealed record SeeLumiApiConfig
{
    public static readonly Uri DefaultBaseUri = new("https://api.seelumi.dev/");

    /// <summary>Public Supabase publishable (anon) key shipped in the SeeLumi client; not a secret.</summary>
    public const string DefaultPublishableKey = "sb_publishable_ZCTax-CfakEhYc6lRBjs1w_T0p6EkFM";

    public const string EnvironmentKeyName = "SEELUMI_PUBLISHABLE_KEY";
    public const string UserAgent = "LumiLite/1.0 (Windows)";

    public SeeLumiApiConfig(Uri? baseUri = null, string? publishableKey = null)
    {
        var b = baseUri ?? DefaultBaseUri;
        BaseUri = b.AbsoluteUri.EndsWith('/') ? b : new Uri(b.AbsoluteUri + "/");
        if (publishableKey is not null)
        {
            PublishableKey = publishableKey;
        }
        else
        {
            var env = Environment.GetEnvironmentVariable(EnvironmentKeyName)?.Trim();
            PublishableKey = string.IsNullOrEmpty(env) ? DefaultPublishableKey : env;
        }
    }

    public Uri BaseUri { get; }
    public string PublishableKey { get; }
    public Uri RestUri => new(BaseUri, "rest/v1/");
    public Uri AuthUri => new(BaseUri, "auth/v1/");

    public Uri RealtimeWebSocketUri(string vsn = "1.0.0")
    {
        var builder = new UriBuilder(BaseUri)
        {
            Scheme = BaseUri.Scheme == "http" ? "ws" : "wss",
            Port = BaseUri.IsDefaultPort ? -1 : BaseUri.Port,
            Path = BaseUri.AbsolutePath.TrimEnd('/') + "/realtime/v1/websocket",
        };
        var query = new List<string>();
        if (!string.IsNullOrEmpty(PublishableKey))
        {
            query.Add("apikey=" + Uri.EscapeDataString(PublishableKey));
        }

        query.Add("vsn=" + Uri.EscapeDataString(vsn));
        builder.Query = string.Join('&', query);
        return builder.Uri;
    }
}

public enum SocialErrorKind
{
    Unauthorized,
    InvalidCredentials,
    EmailConfirmationRequired,
    OAuthFailed,
    ServerRejectedAccount,
    Offline,
    ServerError,
    Decoding,
}

public sealed class SocialException : Exception
{
    public SocialException(SocialErrorKind kind, string message, int? statusCode = null, string? code = null)
        : base(message)
    {
        Kind = kind;
        StatusCode = statusCode;
        Code = code;
    }

    public SocialErrorKind Kind { get; }
    public int? StatusCode { get; }
    public string? Code { get; }

    /// <summary>Server-side account rejection or network loss keeps Lumi in Local Study Tracking Only mode.</summary>
    public bool ShouldFallbackToLocalOnly => Kind is SocialErrorKind.ServerRejectedAccount or SocialErrorKind.Offline;

    public bool RequiresSignIn => Kind is SocialErrorKind.Unauthorized or SocialErrorKind.InvalidCredentials;
}

/// <summary>White-box hardened text helpers shared by auth, OAuth loopback, and UI.</summary>
public static partial class SecurityText
{
    [GeneratedRegex(@"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+")]
    private static partial Regex JwtRegex();

    [GeneratedRegex(@"(?:access_token|refresh_token)=[^&\s]+", RegexOptions.IgnoreCase)]
    private static partial Regex TokenParamRegex();

    [GeneratedRegex(@"sb_(?:publishable|secret)_[A-Za-z0-9_-]+")]
    private static partial Regex SupabaseKeyRegex();

    [GeneratedRegex(@"\s+")]
    private static partial Regex WhitespaceRegex();

    public static string SanitizeErrorMessage(string? raw)
    {
        var cleaned = raw ?? string.Empty;
        cleaned = JwtRegex().Replace(cleaned, "[redacted]");
        cleaned = TokenParamRegex().Replace(cleaned, "[redacted]");
        cleaned = SupabaseKeyRegex().Replace(cleaned, "[redacted]");
        cleaned = WhitespaceRegex().Replace(cleaned, " ").Trim();
        if (cleaned.Length == 0)
        {
            cleaned = "Authentication failed.";
        }

        return cleaned.Length > 240 ? cleaned[..240] : cleaned;
    }

    public static string HtmlEscape(string raw) => raw
        .Replace("&", "&amp;", StringComparison.Ordinal)
        .Replace("<", "&lt;", StringComparison.Ordinal)
        .Replace(">", "&gt;", StringComparison.Ordinal)
        .Replace("\"", "&quot;", StringComparison.Ordinal)
        .Replace("'", "&#39;", StringComparison.Ordinal);

    public static bool ConstantTimeEquals(string? a, string? b)
    {
        var x = Encoding.UTF8.GetBytes(a ?? string.Empty);
        var y = Encoding.UTF8.GetBytes(b ?? string.Empty);
        return x.Length == y.Length && CryptographicOperations.FixedTimeEquals(x, y);
    }
}

public static class SocialErrorClassifier
{
    private static readonly string[] OAuthMarkers =
        ["flow_state_not_found", "flow_state_expired", "bad_code_verifier", "bad_oauth_state", "bad_oauth_callback", "redirect"];

    private static readonly string[] RejectionMarkers =
        ["domain", "allowlist", "whitelist", "not allowed", "signup_disabled", "signups not allowed", "row-level security", "rls", "policy", "forbidden"];

    public static SocialException ClassifyAuth(int statusCode, string? body)
    {
        var obj = TryParseObject(body);
        var code = Str(obj, "error_code") ?? Str(obj, "code") ?? Str(obj, "error") ?? string.Empty;
        var rawMessage = Str(obj, "msg") ?? Str(obj, "error_description") ?? Str(obj, "message") ?? $"Authentication failed (HTTP {statusCode}).";
        var message = SecurityText.SanitizeErrorMessage(rawMessage);
        var combined = $"{code} {message}".ToLowerInvariant();

        if (combined.Contains("email not confirmed") || combined.Contains("confirm"))
        {
            return new(SocialErrorKind.EmailConfirmationRequired, "Check your inbox to confirm your email before signing in.", statusCode, code);
        }

        if (combined.Contains("user_already_exists") || combined.Contains("already registered"))
        {
            return new(SocialErrorKind.InvalidCredentials, "An account with this email already exists. Try signing in instead.", statusCode, code);
        }

        if (OAuthMarkers.Any(combined.Contains))
        {
            return new(SocialErrorKind.OAuthFailed, $"Google sign-in could not be verified ({message}). Please try again.", statusCode, code);
        }

        if (statusCode == 429)
        {
            return new(SocialErrorKind.ServerError, "Too many sign-in attempts. Please wait a moment and try again.", 429, NullIfEmpty(code));
        }

        if (statusCode == 403 || RejectionMarkers.Any(combined.Contains))
        {
            return new(SocialErrorKind.ServerRejectedAccount, $"SeeLumi server restricted this account ({message}). Continuing in Local Study Tracking Only mode.", statusCode, code);
        }

        if (statusCode is 400 or 401)
        {
            if (combined.Contains("invalid_grant") || combined.Contains("invalid login") || combined.Contains("invalid_credentials") || combined.Contains("invalid credentials"))
            {
                return new(SocialErrorKind.InvalidCredentials, "Incorrect email or password.", statusCode, code);
            }

            return new(SocialErrorKind.Unauthorized, message, statusCode, code);
        }

        if (statusCode >= 500)
        {
            return new(SocialErrorKind.Offline, $"SeeLumi server is temporarily unavailable (HTTP {statusCode}). Local Study Tracking remains active.", statusCode, code);
        }

        return new(SocialErrorKind.ServerError, message, statusCode, NullIfEmpty(code));
    }

    public static SocialException ClassifyPostgRest(int statusCode, string? body)
    {
        var obj = TryParseObject(body);
        var code = Str(obj, "code");
        var rawMessage = Str(obj, "message") ?? Str(obj, "details") ?? Str(obj, "hint") ?? $"PostgREST error (HTTP {statusCode}).";
        var message = SecurityText.SanitizeErrorMessage(rawMessage);
        var lower = $"{code} {message}".ToLowerInvariant();

        if (statusCode == 401)
        {
            return new(SocialErrorKind.Unauthorized, "Session expired. Please sign in again.", 401, code);
        }

        if (statusCode == 403 || code == "42501" || lower.Contains("row-level security") || lower.Contains("rls"))
        {
            return new(SocialErrorKind.ServerRejectedAccount, $"Server policy rejected this social request ({message}). Local Study Tracking remains active.", statusCode, code);
        }

        if (statusCode >= 500)
        {
            return new(SocialErrorKind.Offline, $"SeeLumi server unavailable (HTTP {statusCode}).", statusCode, code);
        }

        return new(SocialErrorKind.ServerError, message, statusCode, code);
    }

    public static bool IsMissingSubjectsColumnError(string? code, string message)
    {
        if (code is "PGRST204" or "42703") return true;
        var lower = message.ToLowerInvariant();
        return lower.Contains("pgrst204") || lower.Contains("42703") || lower.Contains("subjects");
    }

    private static JsonElement? TryParseObject(string? body)
    {
        if (string.IsNullOrWhiteSpace(body)) return null;
        try
        {
            using var doc = JsonDocument.Parse(body);
            return doc.RootElement.ValueKind == JsonValueKind.Object ? doc.RootElement.Clone() : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static string? Str(JsonElement? obj, string name) =>
        obj is { } o && o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static string? NullIfEmpty(string s) => s.Length == 0 ? null : s;
}

public sealed record PkceParameters(string CodeVerifier, string CodeChallenge, string State)
{
    public const string ChallengeMethod = "S256";

    public static PkceParameters Generate(int byteCount = 32)
    {
        var verifier = RandomUrlSafeToken(byteCount);
        return new PkceParameters(verifier, Challenge(verifier), RandomUrlSafeToken(byteCount));
    }

    public static string RandomUrlSafeToken(int byteCount = 32) => Base64Url(RandomNumberGenerator.GetBytes(Math.Max(16, byteCount)));

    public static string Challenge(string verifier) => Base64Url(SHA256.HashData(Encoding.ASCII.GetBytes(verifier)));

    public static string Base64Url(ReadOnlySpan<byte> data) =>
        Convert.ToBase64String(data).TrimEnd('=').Replace('+', '-').Replace('/', '_');
}
