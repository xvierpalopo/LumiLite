using System.Text.Json;
using System.Text.Json.Serialization;

namespace LumiLite.Core.Social;

public sealed record SocialSession
{
    [JsonPropertyName("accessToken")] public required string AccessToken { get; init; }
    [JsonPropertyName("refreshToken")] public required string RefreshToken { get; init; }
    [JsonPropertyName("tokenType")] public string TokenType { get; init; } = "bearer";
    [JsonPropertyName("expiresAt")] public DateTimeOffset ExpiresAt { get; init; }
    [JsonPropertyName("userId")] public required string UserId { get; init; }
    [JsonPropertyName("email")] public string? Email { get; init; }

    public bool IsExpired(DateTimeOffset now, double leewaySeconds = 60) => now.AddSeconds(leewaySeconds) >= ExpiresAt;

    /// <summary>Decodes a GoTrue token response (<c>access_token</c>, <c>expires_at|expires_in</c>, <c>user.id</c>).</summary>
    public static SocialSession FromGoTrue(string json, DateTimeOffset now)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            var access = root.GetProperty("access_token").GetString();
            var refresh = root.TryGetProperty("refresh_token", out var r) ? r.GetString() : null;
            string? userId = null;
            string? email = null;
            if (root.TryGetProperty("user", out var user) && user.ValueKind == JsonValueKind.Object)
            {
                userId = user.TryGetProperty("id", out var id) ? id.GetString() : null;
                email = user.TryGetProperty("email", out var e) && e.ValueKind == JsonValueKind.String ? e.GetString() : null;
            }

            userId ??= JwtSubject(access);

            DateTimeOffset expiresAt;
            if (root.TryGetProperty("expires_at", out var ea) && ea.ValueKind == JsonValueKind.Number)
            {
                expiresAt = DateTimeOffset.FromUnixTimeSeconds(ea.GetInt64());
            }
            else if (root.TryGetProperty("expires_in", out var ei) && ei.ValueKind == JsonValueKind.Number)
            {
                expiresAt = now.AddSeconds(ei.GetDouble());
            }
            else
            {
                expiresAt = now.AddHours(1);
            }

            if (string.IsNullOrEmpty(access) || string.IsNullOrEmpty(refresh) || string.IsNullOrEmpty(userId))
            {
                throw new SocialException(SocialErrorKind.Decoding, "Unable to decode SeeLumi auth session.");
            }

            return new SocialSession
            {
                AccessToken = access,
                RefreshToken = refresh,
                TokenType = root.TryGetProperty("token_type", out var tt) ? tt.GetString() ?? "bearer" : "bearer",
                ExpiresAt = expiresAt,
                UserId = userId,
                Email = email,
            };
        }
        catch (Exception ex) when (ex is JsonException or KeyNotFoundException or InvalidOperationException)
        {
            throw new SocialException(SocialErrorKind.Decoding, "Unable to decode SeeLumi auth session.");
        }
    }

    public string Serialize() => JsonSerializer.Serialize(this);

    public static SocialSession? Deserialize(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try
        {
            return JsonSerializer.Deserialize<SocialSession>(json);
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static string? JwtSubject(string? jwt)
    {
        var parts = jwt?.Split('.');
        if (parts is not { Length: 3 }) return null;
        try
        {
            var payload = parts[1].Replace('-', '+').Replace('_', '/');
            payload = payload.PadRight(payload.Length + (4 - payload.Length % 4) % 4, '=');
            using var doc = JsonDocument.Parse(Convert.FromBase64String(payload));
            return doc.RootElement.TryGetProperty("sub", out var sub) ? sub.GetString() : null;
        }
        catch (Exception ex) when (ex is FormatException or JsonException)
        {
            return null;
        }
    }
}

/// <summary>Persists the SeeLumi session. The Windows app backs this with the Credential Locker (PasswordVault).</summary>
public interface ISessionStore
{
    void Save(SocialSession session);
    SocialSession? Load();
    void Delete();
}

public sealed class InMemorySessionStore : ISessionStore
{
    private SocialSession? _session;
    public void Save(SocialSession session) => _session = session;
    public SocialSession? Load() => _session;
    public void Delete() => _session = null;
}
