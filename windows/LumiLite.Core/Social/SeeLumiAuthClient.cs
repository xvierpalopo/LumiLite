using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace LumiLite.Core.Social;

public enum SignUpOutcome
{
    Authenticated,
    ConfirmationRequired,
}

/// <summary>GoTrue client for <c>https://api.seelumi.dev/auth/v1</c> (lumi-social-spec §2).</summary>
public sealed class SeeLumiAuthClient
{
    private readonly HttpClient _http;
    private readonly ISessionStore _store;
    private readonly Func<DateTimeOffset> _clock;
    private readonly SemaphoreSlim _refreshGate = new(1, 1);
    private Task<SocialSession>? _inflightRefresh;

    public SeeLumiAuthClient(HttpClient http, ISessionStore store, SeeLumiApiConfig? config = null, Func<DateTimeOffset>? clock = null)
    {
        _http = http;
        _store = store;
        Config = config ?? new SeeLumiApiConfig();
        _clock = clock ?? (() => DateTimeOffset.UtcNow);
    }

    public SeeLumiApiConfig Config { get; }

    /// <summary>Raised after a successful refresh so Realtime can call <c>setAuth</c> with the new token.</summary>
    public event Action<SocialSession>? SessionRefreshed;

    public SocialSession? LoadStoredSession() => _store.Load();

    public async Task<SocialSession> SignInWithPasswordAsync(string email, string password, CancellationToken ct = default)
    {
        var trimmed = email.Trim();
        if (trimmed.Length == 0 || password.Length == 0)
        {
            throw new SocialException(SocialErrorKind.InvalidCredentials, "Enter both email and password.");
        }

        var json = await SendAsync(HttpMethod.Post, "token?grant_type=password", new { email = trimmed, password }, null, ct).ConfigureAwait(false);
        var session = SocialSession.FromGoTrue(json, _clock());
        _store.Save(session);
        return session;
    }

    public async Task<(SignUpOutcome Outcome, SocialSession? Session)> SignUpAsync(string email, string password, CancellationToken ct = default)
    {
        var trimmed = email.Trim();
        if (trimmed.Length == 0 || password.Length < 6)
        {
            throw new SocialException(SocialErrorKind.InvalidCredentials, "Enter a valid email and a password of at least 6 characters.");
        }

        var json = await SendAsync(HttpMethod.Post, "signup", new { email = trimmed, password }, null, ct).ConfigureAwait(false);
        try
        {
            var session = SocialSession.FromGoTrue(json, _clock());
            _store.Save(session);
            return (SignUpOutcome.Authenticated, session);
        }
        catch (SocialException)
        {
            return (SignUpOutcome.ConfirmationRequired, null);
        }
    }

    public Uri BuildGoogleOAuthUri(Uri redirectUri, PkceParameters pkce)
    {
        var redirect = $"{redirectUri.AbsoluteUri.TrimEnd('/')}/?state={Uri.EscapeDataString(pkce.State)}";
        var query = string.Join('&',
            "provider=google",
            "redirect_to=" + Uri.EscapeDataString(redirect),
            "code_challenge=" + Uri.EscapeDataString(pkce.CodeChallenge),
            "code_challenge_method=" + PkceParameters.ChallengeMethod);
        return new Uri(Config.AuthUri, "authorize?" + query);
    }

    public async Task<SocialSession> ExchangePkceCodeAsync(string authCode, string codeVerifier, CancellationToken ct = default)
    {
        var json = await SendAsync(HttpMethod.Post, "token?grant_type=pkce", new { auth_code = authCode, code_verifier = codeVerifier }, null, ct).ConfigureAwait(false);
        var session = SocialSession.FromGoTrue(json, _clock());
        _store.Save(session);
        return session;
    }

    /// <summary>
    /// Full Google PKCE sign-in: opens a 127.0.0.1 loopback listener, launches the system browser via
    /// <paramref name="openBrowser"/>, validates <c>state</c>, and exchanges the code.
    /// </summary>
    public async Task<SocialSession> SignInWithGoogleAsync(Action<Uri> openBrowser, TimeSpan? timeout = null, CancellationToken ct = default)
    {
        var pkce = PkceParameters.Generate();
        using var listener = LoopbackOAuthListener.Start();
        openBrowser(BuildGoogleOAuthUri(listener.RedirectUri, pkce));
        var action = await listener.AwaitCallbackAsync(pkce.State, timeout ?? TimeSpan.FromSeconds(120), ct).ConfigureAwait(false);

        switch (action.Kind)
        {
            case CallbackActionKind.PkceCode:
                return await ExchangePkceCodeAsync(action.Code!, pkce.CodeVerifier, ct).ConfigureAwait(false);
            case CallbackActionKind.ImplicitTokens:
                var userJson = await SendAsync(HttpMethod.Get, "user", null, action.AccessToken, ct).ConfigureAwait(false);
                using (var doc = JsonDocument.Parse(userJson))
                {
                    var id = doc.RootElement.TryGetProperty("id", out var i) ? i.GetString() : null;
                    if (string.IsNullOrEmpty(id))
                    {
                        throw new SocialException(SocialErrorKind.Decoding, "Unable to resolve user ID from Google OAuth session.");
                    }

                    var session = new SocialSession
                    {
                        AccessToken = action.AccessToken!,
                        RefreshToken = action.RefreshToken!,
                        ExpiresAt = _clock().AddSeconds(action.ExpiresIn ?? 3600),
                        UserId = id,
                        Email = doc.RootElement.TryGetProperty("email", out var e) && e.ValueKind == JsonValueKind.String ? e.GetString() : null,
                    };
                    _store.Save(session);
                    return session;
                }

            default:
                throw new SocialException(SocialErrorKind.OAuthFailed, action.Error ?? "Google sign-in failed.");
        }
    }

    public async Task<SocialSession> ValidSessionAsync(CancellationToken ct = default)
    {
        var existing = _store.Load() ?? throw new SocialException(SocialErrorKind.Unauthorized, "You are not signed in to SeeLumi Social.");
        return existing.IsExpired(_clock()) ? await RefreshSessionAsync(ct).ConfigureAwait(false) : existing;
    }

    /// <summary>Concurrent callers share one in-flight refresh (GoTrue rotates refresh tokens).</summary>
    public async Task<SocialSession> RefreshSessionAsync(CancellationToken ct = default)
    {
        Task<SocialSession> task;
        await _refreshGate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            _inflightRefresh ??= RefreshCoreAsync(ct);
            task = _inflightRefresh;
        }
        finally
        {
            _refreshGate.Release();
        }

        try
        {
            return await task.ConfigureAwait(false);
        }
        finally
        {
            await _refreshGate.WaitAsync(CancellationToken.None).ConfigureAwait(false);
            if (ReferenceEquals(_inflightRefresh, task))
            {
                _inflightRefresh = null;
            }

            _refreshGate.Release();
        }
    }

    private async Task<SocialSession> RefreshCoreAsync(CancellationToken ct)
    {
        var existing = _store.Load();
        if (existing is null || string.IsNullOrEmpty(existing.RefreshToken))
        {
            throw new SocialException(SocialErrorKind.Unauthorized, "Session expired. Please sign in again.");
        }

        try
        {
            var json = await SendAsync(HttpMethod.Post, "token?grant_type=refresh_token", new { refresh_token = existing.RefreshToken }, null, ct).ConfigureAwait(false);
            var refreshed = SocialSession.FromGoTrue(json, _clock());
            _store.Save(refreshed);
            SessionRefreshed?.Invoke(refreshed);
            return refreshed;
        }
        catch (SocialException ex) when (ex.RequiresSignIn)
        {
            _store.Delete();
            throw;
        }
    }

    /// <summary>Marks the user offline (<c>last_seen = 1970-01-01</c>) through the callback, then logs out.</summary>
    public async Task SignOutAsync(Func<SocialSession, Task>? markOffline = null, CancellationToken ct = default)
    {
        var existing = _store.Load();
        if (existing is not null)
        {
            if (markOffline is not null)
            {
                try { await markOffline(existing).ConfigureAwait(false); } catch (SocialException) { }
            }

            try { await SendAsync(HttpMethod.Post, "logout", null, existing.AccessToken, ct).ConfigureAwait(false); } catch (SocialException) { }
        }

        _store.Delete();
    }

    private async Task<string> SendAsync(HttpMethod method, string relative, object? body, string? bearer, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(method, new Uri(Config.AuthUri, relative));
        ApplyHeaders(request, Config, bearer);
        if (body is not null)
        {
            request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
        }

        HttpResponseMessage response;
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(TimeSpan.FromSeconds(15));
            response = await _http.SendAsync(request, timeout.Token).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException && !ct.IsCancellationRequested)
        {
            throw new SocialException(SocialErrorKind.Offline, "Unable to reach SeeLumi server. Local Study Tracking remains active.");
        }

        using (response)
        {
            var text = await response.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
            {
                throw SocialErrorClassifier.ClassifyAuth((int)response.StatusCode, text);
            }

            return text;
        }
    }

    internal static void ApplyHeaders(HttpRequestMessage request, SeeLumiApiConfig config, string? bearer)
    {
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        request.Headers.UserAgent.ParseAdd(SeeLumiApiConfig.UserAgent);
        if (!string.IsNullOrEmpty(config.PublishableKey))
        {
            request.Headers.TryAddWithoutValidation("apikey", config.PublishableKey);
        }

        var token = !string.IsNullOrEmpty(bearer) ? bearer : config.PublishableKey;
        if (!string.IsNullOrEmpty(token))
        {
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        }
    }
}

/// <summary>
/// The HTTP 401 fix from Part 1, ported: run a PostgREST call with a valid session; on
/// <c>Unauthorized</c> refresh once and retry once; if the refresh itself is rejected the stored
/// session is dropped and <see cref="SignedOut"/> fires (UI returns to the sign-in sheet instead
/// of looping on 401s).
/// </summary>
public sealed class AuthenticatedExecutor
{
    private readonly SeeLumiAuthClient _auth;

    public AuthenticatedExecutor(SeeLumiAuthClient auth)
    {
        _auth = auth;
    }

    public event Action? SignedOut;

    public async Task<T> RunAsync<T>(Func<SocialSession, Task<T>> operation, CancellationToken ct = default)
    {
        SocialSession session;
        try
        {
            session = await _auth.ValidSessionAsync(ct).ConfigureAwait(false);
        }
        catch (SocialException ex) when (ex.RequiresSignIn)
        {
            SignedOut?.Invoke();
            throw;
        }

        try
        {
            return await operation(session).ConfigureAwait(false);
        }
        catch (SocialException ex) when (ex.Kind == SocialErrorKind.Unauthorized)
        {
            SocialSession refreshed;
            try
            {
                refreshed = await _auth.RefreshSessionAsync(ct).ConfigureAwait(false);
            }
            catch (SocialException refreshError) when (refreshError.RequiresSignIn)
            {
                SignedOut?.Invoke();
                throw;
            }

            return await operation(refreshed).ConfigureAwait(false);
        }
    }

    public Task RunAsync(Func<SocialSession, Task> operation, CancellationToken ct = default) =>
        RunAsync<bool>(async s => { await operation(s).ConfigureAwait(false); return true; }, ct);
}
