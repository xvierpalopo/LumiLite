using System.Net;
using System.Net.Sockets;
using System.Text;
using LumiLite.Core.Social;

namespace LumiLite.Tests;

public class SocialAuthTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 15, 4, 0, 0, TimeSpan.Zero);

    private static string TokenJson(string access = "eyJa.eyJb.sig", string refresh = "r1", long? expiresAt = null)
    {
        var expires = expiresAt is { } e ? $"\"expires_at\":{e}," : string.Empty;
        return "{\"access_token\":\"" + access + "\",\"token_type\":\"bearer\",\"expires_in\":3600," + expires +
            "\"refresh_token\":\"" + refresh + "\",\"user\":{\"id\":\"u-1\",\"email\":\"mhs@ui.ac.id\"}}";
    }

    private static (SeeLumiAuthClient Client, StubHandler Handler, InMemorySessionStore Store) Create(Func<HttpRequestMessage, (HttpStatusCode, string)> respond)
    {
        var handler = new StubHandler(respond);
        var store = new InMemorySessionStore();
        var client = new SeeLumiAuthClient(new HttpClient(handler), store, new SeeLumiApiConfig(publishableKey: "sb_publishable_test"), () => Now);
        return (client, handler, store);
    }

    [Fact]
    public void ConfigBuildsSupabaseEndpoints()
    {
        var cfg = new SeeLumiApiConfig(publishableKey: "k");
        Assert.Equal("https://api.seelumi.dev/rest/v1/", cfg.RestUri.AbsoluteUri);
        Assert.Equal("https://api.seelumi.dev/auth/v1/", cfg.AuthUri.AbsoluteUri);
        Assert.Equal("wss://api.seelumi.dev/realtime/v1/websocket?apikey=k&vsn=1.0.0", cfg.RealtimeWebSocketUri().AbsoluteUri);
        Assert.Equal("ws://localhost:54321/realtime/v1/websocket?apikey=k&vsn=1.0.0", new SeeLumiApiConfig(new Uri("http://localhost:54321"), "k").RealtimeWebSocketUri().AbsoluteUri);
    }

    [Fact]
    public async Task PasswordSignInSendsApiKeyAndStoresSession()
    {
        var (client, handler, store) = Create(_ => (HttpStatusCode.OK, TokenJson()));
        var session = await client.SignInWithPasswordAsync("  mhs@ui.ac.id ", "secret");

        Assert.Equal("u-1", session.UserId);
        Assert.Equal(Now.AddSeconds(3600), session.ExpiresAt);
        Assert.Same(session, store.Load());
        var (req, body) = handler.Requests.Single();
        Assert.Equal("https://api.seelumi.dev/auth/v1/token?grant_type=password", req.RequestUri!.AbsoluteUri);
        Assert.Equal("sb_publishable_test", req.Headers.GetValues("apikey").Single());
        Assert.Equal("Bearer sb_publishable_test", req.Headers.Authorization!.ToString());
        Assert.Contains("\"email\":\"mhs@ui.ac.id\"", body);
    }

    [Fact]
    public async Task EmptyCredentialsAreRejectedLocally()
    {
        var (client, handler, _) = Create(_ => (HttpStatusCode.OK, "{}"));
        var ex = await Assert.ThrowsAsync<SocialException>(() => client.SignInWithPasswordAsync("", "x"));
        Assert.Equal(SocialErrorKind.InvalidCredentials, ex.Kind);
        Assert.Empty(handler.Requests);
    }

    [Fact]
    public async Task SignUpWithoutSessionRequiresConfirmation()
    {
        var (client, _, store) = Create(_ => (HttpStatusCode.OK, """{"id":"u-2","email":"a@b.c"}"""));
        var (outcome, session) = await client.SignUpAsync("a@b.c", "123456");
        Assert.Equal(SignUpOutcome.ConfirmationRequired, outcome);
        Assert.Null(session);
        Assert.Null(store.Load());
    }

    [Fact]
    public async Task ExpiredSessionIsRefreshedOnceForConcurrentCallers()
    {
        var gate = new TaskCompletionSource();
        var (client, handler, store) = Create(_ =>
        {
            gate.Task.Wait(TimeSpan.FromSeconds(5));
            return (HttpStatusCode.OK, TokenJson("eyJn.eyJn.new", "r2"));
        });
        store.Save(new SocialSession { AccessToken = "old", RefreshToken = "r1", UserId = "u-1", ExpiresAt = Now.AddSeconds(30) });

        var a = client.ValidSessionAsync();
        var b = client.ValidSessionAsync();
        gate.SetResult();
        var results = await Task.WhenAll(a, b);

        Assert.All(results, s => Assert.Equal("r2", s.RefreshToken));
        Assert.Single(handler.Requests);
        Assert.Contains("\"refresh_token\":\"r1\"", handler.Requests[0].Body);
    }

    [Fact]
    public async Task RejectedRefreshDeletesStoredSession()
    {
        var (client, _, store) = Create(_ => (HttpStatusCode.BadRequest, """{"error":"invalid_grant","error_description":"Invalid Refresh Token: Already Used"}"""));
        store.Save(new SocialSession { AccessToken = "old", RefreshToken = "r1", UserId = "u-1", ExpiresAt = Now.AddHours(-1) });
        var ex = await Assert.ThrowsAsync<SocialException>(() => client.RefreshSessionAsync());
        Assert.True(ex.RequiresSignIn);
        Assert.Null(store.Load());
    }

    [Fact]
    public async Task ExecutorRefreshesAndRetriesOnceAfter401()
    {
        var (client, _, store) = Create(_ => (HttpStatusCode.OK, TokenJson("eyJn.eyJn.fresh", "r2")));
        store.Save(new SocialSession { AccessToken = "stale", RefreshToken = "r1", UserId = "u-1", ExpiresAt = Now.AddHours(1) });
        var executor = new AuthenticatedExecutor(client);
        var tokensSeen = new List<string>();

        var result = await executor.RunAsync(async s =>
        {
            tokensSeen.Add(s.AccessToken);
            await Task.Yield();
            if (s.AccessToken == "stale") throw SocialErrorClassifier.ClassifyPostgRest(401, """{"message":"JWT expired"}""");
            return 42;
        });

        Assert.Equal(42, result);
        Assert.Equal(["stale", "eyJn.eyJn.fresh"], tokensSeen);
    }

    [Fact]
    public async Task ExecutorSignsOutWhenRefreshAlsoFails()
    {
        var (client, _, store) = Create(_ => (HttpStatusCode.Unauthorized, """{"msg":"refresh token revoked"}"""));
        store.Save(new SocialSession { AccessToken = "stale", RefreshToken = "r1", UserId = "u-1", ExpiresAt = Now.AddHours(1) });
        var executor = new AuthenticatedExecutor(client);
        var signedOut = false;
        executor.SignedOut += () => signedOut = true;
        var calls = 0;

        await Assert.ThrowsAsync<SocialException>(() => executor.RunAsync<int>(_ =>
        {
            calls++;
            throw new SocialException(SocialErrorKind.Unauthorized, "expired", 401);
        }));

        Assert.True(signedOut);
        Assert.Equal(1, calls);
        Assert.Null(store.Load());
    }

    [Fact]
    public async Task ExecutorDoesNotRetryNonAuthErrors()
    {
        var (client, handler, store) = Create(_ => (HttpStatusCode.OK, TokenJson()));
        store.Save(new SocialSession { AccessToken = "ok", RefreshToken = "r1", UserId = "u-1", ExpiresAt = Now.AddHours(1) });
        var calls = 0;
        var ex = await Assert.ThrowsAsync<SocialException>(() => new AuthenticatedExecutor(client).RunAsync<int>(_ =>
        {
            calls++;
            throw SocialErrorClassifier.ClassifyPostgRest(403, """{"code":"42501","message":"new row violates row-level security policy"}""");
        }));
        Assert.Equal(SocialErrorKind.ServerRejectedAccount, ex.Kind);
        Assert.True(ex.ShouldFallbackToLocalOnly);
        Assert.Equal(1, calls);
        Assert.Empty(handler.Requests);
    }

    [Theory]
    [InlineData(400, """{"error_code":"invalid_credentials","msg":"Invalid login credentials"}""", SocialErrorKind.InvalidCredentials)]
    [InlineData(400, """{"msg":"Email not confirmed"}""", SocialErrorKind.EmailConfirmationRequired)]
    [InlineData(422, """{"msg":"User already registered"}""", SocialErrorKind.InvalidCredentials)]
    [InlineData(400, """{"error_code":"flow_state_expired","msg":"x"}""", SocialErrorKind.OAuthFailed)]
    [InlineData(403, """{"msg":"Email domain not allowed"}""", SocialErrorKind.ServerRejectedAccount)]
    [InlineData(422, """{"msg":"Signups not allowed for this instance"}""", SocialErrorKind.ServerRejectedAccount)]
    [InlineData(401, """{"msg":"JWT expired"}""", SocialErrorKind.Unauthorized)]
    [InlineData(503, "<html>", SocialErrorKind.Offline)]
    [InlineData(429, "{}", SocialErrorKind.ServerError)]
    public void ClassifiesAuthErrors(int status, string body, SocialErrorKind expected) =>
        Assert.Equal(expected, SocialErrorClassifier.ClassifyAuth(status, body).Kind);

    [Fact]
    public void SanitizerRedactsTokensAndKeys()
    {
        var raw = "bad eyJhbGciOi.eyJzdWIi.c2ln access_token=abc&refresh_token=def sb_publishable_ZZZ   tail";
        var clean = SecurityText.SanitizeErrorMessage(raw);
        Assert.DoesNotContain("eyJ", clean);
        Assert.DoesNotContain("abc", clean);
        Assert.DoesNotContain("sb_publishable_ZZZ", clean);
        Assert.Equal("Authentication failed.", SecurityText.SanitizeErrorMessage("   "));
        Assert.Equal(240, SecurityText.SanitizeErrorMessage(new string('x', 500)).Length);
    }

    [Fact]
    public void HtmlEscapeAndConstantTimeEquals()
    {
        Assert.Equal("&lt;script&gt;&quot;&#39;&amp;", SecurityText.HtmlEscape("<script>\"'&"));
        Assert.True(SecurityText.ConstantTimeEquals("abc", "abc"));
        Assert.False(SecurityText.ConstantTimeEquals("abc", "abd"));
        Assert.False(SecurityText.ConstantTimeEquals("abc", null));
    }

    [Fact]
    public void PkceChallengeMatchesRfc7636Vector()
    {
        Assert.Equal("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", PkceParameters.Challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"));
        var p = PkceParameters.Generate();
        Assert.Equal(43, p.CodeVerifier.Length);
        Assert.DoesNotContain('=', p.CodeVerifier);
        Assert.NotEqual(p.CodeVerifier, p.State);
    }

    [Fact]
    public void GoogleAuthorizeUriCarriesPkceAndState()
    {
        var (client, _, _) = Create(_ => (HttpStatusCode.OK, "{}"));
        var pkce = new PkceParameters("verifier", "challenge", "st8");
        var uri = client.BuildGoogleOAuthUri(new Uri("http://127.0.0.1:53682"), pkce);
        Assert.StartsWith("https://api.seelumi.dev/auth/v1/authorize?provider=google", uri.AbsoluteUri);
        Assert.Contains("redirect_to=http%3A%2F%2F127.0.0.1%3A53682%2F%3Fstate%3Dst8", uri.AbsoluteUri);
        Assert.Contains("code_challenge=challenge&code_challenge_method=S256", uri.AbsoluteUri);
    }

    [Fact]
    public void SessionDecodingAndExpiry()
    {
        var s = SocialSession.FromGoTrue(TokenJson(expiresAt: Now.AddMinutes(10).ToUnixTimeSeconds()), Now);
        Assert.False(s.IsExpired(Now));
        Assert.True(s.IsExpired(Now.AddMinutes(9.5)));
        Assert.Equal(s, SocialSession.Deserialize(s.Serialize()));
        Assert.Null(SocialSession.Deserialize("not json"));
        Assert.Throws<SocialException>(() => SocialSession.FromGoTrue("""{"access_token":"x"}""", Now));
    }

    [Fact]
    public void LoopbackHostHeaderIsStrict()
    {
        Assert.True(LoopbackCallbackParser.IsAllowedHostHeader("GET / HTTP/1.1\r\nHost: 127.0.0.1:53682\r\n\r\n", 53682));
        Assert.False(LoopbackCallbackParser.IsAllowedHostHeader("GET / HTTP/1.1\r\nHost: evil.example:53682\r\n\r\n", 53682));
        Assert.False(LoopbackCallbackParser.IsAllowedHostHeader("GET / HTTP/1.1\r\nHost: localhost:53682\r\n\r\n", 53682));
    }

    [Fact]
    public void CallbackParserValidatesState()
    {
        var ok = LoopbackCallbackParser.Parse("GET /?code=abc&state=s1 HTTP/1.1\r\n\r\n", "s1");
        Assert.Equal((CallbackActionKind.PkceCode, "abc"), (ok.Kind, ok.Code));

        var bad = LoopbackCallbackParser.Parse("GET /?code=abc&state=evil HTTP/1.1\r\n\r\n", "s1");
        Assert.Equal(CallbackActionKind.Failure, bad.Kind);

        var err = LoopbackCallbackParser.Parse("GET /?error=access_denied&error_description=User%20cancelled HTTP/1.1\r\n\r\n", "s1");
        Assert.Equal("User cancelled", err.Error);

        Assert.Equal(CallbackActionKind.Ignore, LoopbackCallbackParser.Parse("GET /favicon.ico HTTP/1.1\r\n\r\n").Kind);
        Assert.Equal(CallbackActionKind.ServeFragmentBridge, LoopbackCallbackParser.Parse("GET / HTTP/1.1\r\n\r\n", "s1").Kind);
        Assert.Equal(CallbackActionKind.Failure, LoopbackCallbackParser.Parse("").Kind);
    }

    [Fact]
    public void BridgePostRequiresNonce()
    {
        const string body = "access_token=at&refresh_token=rt&expires_in=3600&state=s1";
        var good = LoopbackCallbackParser.Parse($"POST /callback HTTP/1.1\r\nX-Lumi-Bridge-Nonce: n1\r\n\r\n{body}", "s1", "n1");
        Assert.Equal((CallbackActionKind.ImplicitTokens, "at", "rt", (double?)3600), (good.Kind, good.AccessToken, good.RefreshToken, good.ExpiresIn));

        var missing = LoopbackCallbackParser.Parse($"POST /callback HTTP/1.1\r\n\r\n{body}", "s1", "n1");
        Assert.Equal("Invalid OAuth bridge nonce.", missing.Error);
    }

    [Fact]
    public void BridgeHtmlEscapesStateAndUsesCspNonce()
    {
        var html = LoopbackCallbackParser.FragmentBridgeHtml("<x>'", "n1");
        Assert.DoesNotContain("<x>'", html);
        Assert.Contains("nonce=\"n1\"", html);
        var response = LoopbackCallbackParser.HttpResponse(200, html, "n1");
        Assert.Contains("script-src 'nonce-n1'", response);
        Assert.Contains("Cache-Control: no-store", response);
        Assert.Contains($"Content-Length: {Encoding.UTF8.GetByteCount(html)}", response);
    }

    [Fact]
    public async Task LoopbackListenerBindsLoopbackAndReturnsCode()
    {
        using var listener = LoopbackOAuthListener.Start(preferredPort: 0);
        Assert.StartsWith("http://127.0.0.1:", listener.RedirectUri.AbsoluteUri);
        var wait = listener.AwaitCallbackAsync("st", TimeSpan.FromSeconds(10));

        using (var favicon = new TcpClient())
        {
            await favicon.ConnectAsync(IPAddress.Loopback, listener.Port);
            await favicon.GetStream().WriteAsync(Encoding.ASCII.GetBytes($"GET /favicon.ico HTTP/1.1\r\nHost: 127.0.0.1:{listener.Port}\r\n\r\n"));
            var buffer = new byte[512];
            var n = await favicon.GetStream().ReadAsync(buffer);
            Assert.StartsWith("HTTP/1.1 204", Encoding.ASCII.GetString(buffer, 0, n));
        }

        using var client = new TcpClient();
        await client.ConnectAsync(IPAddress.Loopback, listener.Port);
        await client.GetStream().WriteAsync(Encoding.ASCII.GetBytes($"GET /?code=c0de&state=st HTTP/1.1\r\nHost: 127.0.0.1:{listener.Port}\r\n\r\n"));
        var result = await wait;
        Assert.Equal((CallbackActionKind.PkceCode, "c0de"), (result.Kind, result.Code));
    }

    [Fact]
    public async Task LoopbackListenerTimesOut()
    {
        using var listener = LoopbackOAuthListener.Start(preferredPort: 0);
        var result = await listener.AwaitCallbackAsync("st", TimeSpan.FromMilliseconds(150));
        Assert.Equal(CallbackActionKind.Failure, result.Kind);
        Assert.Contains("timed out", result.Error);
    }
}
