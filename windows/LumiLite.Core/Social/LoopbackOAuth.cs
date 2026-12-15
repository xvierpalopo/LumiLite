using System.Net;
using System.Net.Sockets;
using System.Text;

namespace LumiLite.Core.Social;

public enum CallbackActionKind
{
    Ignore,
    ServeFragmentBridge,
    PkceCode,
    ImplicitTokens,
    Failure,
}

public sealed record LoopbackCallbackAction(
    CallbackActionKind Kind,
    int StatusCode = 200,
    string? Code = null,
    string? AccessToken = null,
    string? RefreshToken = null,
    double? ExpiresIn = null,
    string? Error = null)
{
    public bool IsTerminal => Kind is CallbackActionKind.PkceCode or CallbackActionKind.ImplicitTokens or CallbackActionKind.Failure;
    public static LoopbackCallbackAction Fail(string message) => new(CallbackActionKind.Failure, 400, Error: message);
}

/// <summary>
/// Pure, testable parser for the Google OAuth PKCE loopback callback (parity with the hardened macOS
/// implementation): strict Host header, constant-time <c>state</c> and bridge-nonce checks, and a
/// CSP-locked fragment bridge page for implicit-flow fallbacks.
/// </summary>
public static class LoopbackCallbackParser
{
    public const int PreferredPort = 53682;
    public const string BridgeNonceHeader = "x-lumi-bridge-nonce";

    public static bool IsAllowedHostHeader(string rawHttp, int? expectedPort)
    {
        var hostLine = rawHttp.Split("\r\n").FirstOrDefault(l => l.StartsWith("host:", StringComparison.OrdinalIgnoreCase));
        if (hostLine is null)
        {
            return true;
        }

        var value = hostLine[5..].Trim().ToLowerInvariant();
        return value == "127.0.0.1" || (expectedPort is { } p && value == $"127.0.0.1:{p}");
    }

    public static LoopbackCallbackAction Parse(string rawHttp, string? expectedState = null, string? expectedBridgeNonce = null)
    {
        var normalized = rawHttp.Replace("\r\n", "\n", StringComparison.Ordinal);
        var split = normalized.IndexOf("\n\n", StringComparison.Ordinal);
        var headerBlock = split >= 0 ? normalized[..split] : normalized;
        var body = split >= 0 ? normalized[(split + 2)..] : string.Empty;
        var headerLines = headerBlock.Split('\n');

        var first = headerLines.FirstOrDefault();
        if (string.IsNullOrEmpty(first))
        {
            return LoopbackCallbackAction.Fail("Empty OAuth callback request.");
        }

        var parts = first.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length < 2)
        {
            return LoopbackCallbackAction.Fail("Malformed OAuth callback request.");
        }

        var method = parts[0].ToUpperInvariant();
        if (!Uri.TryCreate("http://127.0.0.1" + parts[1], UriKind.Absolute, out var uri))
        {
            return LoopbackCallbackAction.Fail("Invalid OAuth callback URL.");
        }

        var path = string.IsNullOrEmpty(uri.AbsolutePath) ? "/" : uri.AbsolutePath;
        if (method == "GET" && path == "/favicon.ico")
        {
            return new LoopbackCallbackAction(CallbackActionKind.Ignore, 204);
        }

        if (method == "POST" && path == "/callback")
        {
            if (expectedBridgeNonce is not null)
            {
                var nonceLine = headerLines.FirstOrDefault(l => l.StartsWith(BridgeNonceHeader + ":", StringComparison.OrdinalIgnoreCase));
                var provided = nonceLine?[(BridgeNonceHeader.Length + 1)..].Trim() ?? string.Empty;
                if (!SecurityText.ConstantTimeEquals(provided, expectedBridgeNonce))
                {
                    return LoopbackCallbackAction.Fail("Invalid OAuth bridge nonce.");
                }
            }

            return Evaluate(ParseQuery(body.Trim()), expectedState, allowBridgeFallback: false);
        }

        return Evaluate(ParseQuery(uri.Query.TrimStart('?')), expectedState, allowBridgeFallback: method == "GET");
    }

    public static Dictionary<string, string> ParseQuery(string query)
    {
        var result = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var pair in query.Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var eq = pair.IndexOf('=');
            var key = Uri.UnescapeDataString((eq >= 0 ? pair[..eq] : pair).Replace('+', ' '));
            var value = eq >= 0 ? Uri.UnescapeDataString(pair[(eq + 1)..].Replace('+', ' ')) : string.Empty;
            result.TryAdd(key, value);
        }

        return result;
    }

    private static LoopbackCallbackAction Evaluate(Dictionary<string, string> items, string? expectedState, bool allowBridgeFallback)
    {
        items.TryGetValue("state", out var returnedState);
        returnedState ??= string.Empty;

        var err = items.GetValueOrDefault("error_description") is { Length: > 0 } d ? d : items.GetValueOrDefault("error");
        if (!string.IsNullOrEmpty(err))
        {
            return LoopbackCallbackAction.Fail(SecurityText.SanitizeErrorMessage(err));
        }

        if (items.GetValueOrDefault("code") is { Length: > 0 } code)
        {
            if (expectedState is not null && !SecurityText.ConstantTimeEquals(returnedState, expectedState))
            {
                return LoopbackCallbackAction.Fail("OAuth state validation failed.");
            }

            return new LoopbackCallbackAction(CallbackActionKind.PkceCode, Code: code);
        }

        if (items.GetValueOrDefault("access_token") is { Length: > 0 } access &&
            items.GetValueOrDefault("refresh_token") is { Length: > 0 } refresh)
        {
            if (expectedState is not null && !SecurityText.ConstantTimeEquals(returnedState, expectedState))
            {
                return LoopbackCallbackAction.Fail("OAuth state validation failed.");
            }

            double? expiresIn = double.TryParse(items.GetValueOrDefault("expires_in"), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var e) ? e : null;
            return new LoopbackCallbackAction(CallbackActionKind.ImplicitTokens, AccessToken: access, RefreshToken: refresh, ExpiresIn: expiresIn);
        }

        if (allowBridgeFallback)
        {
            if (expectedState is not null && returnedState.Length > 0 && !SecurityText.ConstantTimeEquals(returnedState, expectedState))
            {
                return LoopbackCallbackAction.Fail("OAuth state validation failed.");
            }

            return new LoopbackCallbackAction(CallbackActionKind.ServeFragmentBridge);
        }

        return LoopbackCallbackAction.Fail("Authorization code missing from OAuth callback.");
    }

    public static string FragmentBridgeHtml(string expectedState, string bridgeNonce)
    {
        var safeState = SecurityText.HtmlEscape(expectedState);
        var safeNonce = SecurityText.HtmlEscape(bridgeNonce);
        return $$"""
            <!doctype html>
            <html>
            <head><meta charset="utf-8"><title>Lumi Lite Sign-In</title></head>
            <body style="font-family:'Segoe UI',sans-serif;background:#111;color:#fff;padding:32px">
            <h2 id="title">Completing sign-in...</h2>
            <p id="msg">Please wait.</p>
            <script nonce="{{safeNonce}}">
            (function(){
              var hash = window.location.hash ? window.location.hash.substring(1) : '';
              var search = window.location.search ? window.location.search.substring(1) : '';
              var params = new URLSearchParams(hash || search);
              if (!params.get('state') && '{{safeState}}') { params.set('state', '{{safeState}}'); }
              if (!params.get('access_token') && !params.get('code') && !params.get('error')) { params.set('error', 'missing_code'); }
              fetch('/callback', { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-Lumi-Bridge-Nonce': '{{safeNonce}}' }, body: params.toString() })
                .then(function(r){
                  document.getElementById('title').textContent = r.ok ? 'Signed in to Lumi Lite' : 'Sign-in could not complete';
                  document.getElementById('msg').textContent = r.ok ? 'You can close this browser tab now.' : 'Return to Lumi Lite for details.';
                }).catch(function(){
                  document.getElementById('title').textContent = 'Sign-in could not complete';
                  document.getElementById('msg').textContent = 'Unable to reach local callback.';
                });
            })();
            </script>
            </body>
            </html>
            """;
    }

    public static string HttpResponse(int statusCode, string body, string? nonce = null)
    {
        var reason = statusCode switch { 204 => "No Content", 200 => "OK", _ => "Bad Request" };
        var csp = nonce is null
            ? "default-src 'none'; style-src 'unsafe-inline'"
            : $"default-src 'none'; script-src 'nonce-{nonce}'; connect-src 'self'; style-src 'unsafe-inline'";
        var headers = new List<string>
        {
            $"HTTP/1.1 {statusCode} {reason}",
            $"Content-Security-Policy: {csp}",
            "X-Content-Type-Options: nosniff",
            "Cache-Control: no-store",
            "Connection: close",
        };
        if (statusCode != 204)
        {
            headers.Add("Content-Type: text/html; charset=utf-8");
            headers.Add($"Content-Length: {Encoding.UTF8.GetByteCount(body)}");
        }

        return string.Join("\r\n", headers) + "\r\n\r\n" + (statusCode == 204 ? string.Empty : body);
    }
}

/// <summary>
/// One-shot loopback listener bound to 127.0.0.1 only (never all interfaces). Uses the preferred port
/// 53682 and falls back to an ephemeral port. Cross-platform (plain sockets), so it is unit-tested.
/// </summary>
public sealed class LoopbackOAuthListener : IDisposable
{
    private readonly TcpListener _listener;

    private LoopbackOAuthListener(TcpListener listener)
    {
        _listener = listener;
        Port = ((IPEndPoint)listener.LocalEndpoint).Port;
    }

    public int Port { get; }
    public Uri RedirectUri => new($"http://127.0.0.1:{Port}");

    public static LoopbackOAuthListener Start(int preferredPort = LoopbackCallbackParser.PreferredPort)
    {
        foreach (var port in new[] { preferredPort, 0 })
        {
            var listener = new TcpListener(IPAddress.Loopback, port);
            try
            {
                listener.Start(4);
                return new LoopbackOAuthListener(listener);
            }
            catch (SocketException) when (port != 0)
            {
                listener.Stop();
            }
        }

        throw new SocialException(SocialErrorKind.OAuthFailed, "Unable to open a local sign-in callback port.");
    }

    public async Task<LoopbackCallbackAction> AwaitCallbackAsync(string expectedState, TimeSpan timeout, CancellationToken ct = default)
    {
        var bridgeNonce = PkceParameters.RandomUrlSafeToken(18);
        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeoutCts.CancelAfter(timeout);

        try
        {
            while (true)
            {
                using var client = await _listener.AcceptTcpClientAsync(timeoutCts.Token).ConfigureAwait(false);
                client.ReceiveTimeout = 5000;
                await using var stream = client.GetStream();
                var raw = await ReadRequestAsync(stream, timeoutCts.Token).ConfigureAwait(false);

                if (!LoopbackCallbackParser.IsAllowedHostHeader(raw, Port))
                {
                    await WriteAsync(stream, LoopbackCallbackParser.HttpResponse(400, "Bad host."), timeoutCts.Token).ConfigureAwait(false);
                    continue;
                }

                var action = LoopbackCallbackParser.Parse(raw, expectedState, bridgeNonce);
                switch (action.Kind)
                {
                    case CallbackActionKind.Ignore:
                        await WriteAsync(stream, LoopbackCallbackParser.HttpResponse(action.StatusCode, string.Empty), timeoutCts.Token).ConfigureAwait(false);
                        continue;
                    case CallbackActionKind.ServeFragmentBridge:
                        await WriteAsync(stream, LoopbackCallbackParser.HttpResponse(200, LoopbackCallbackParser.FragmentBridgeHtml(expectedState, bridgeNonce), bridgeNonce), timeoutCts.Token).ConfigureAwait(false);
                        continue;
                    case CallbackActionKind.Failure:
                        await WriteAsync(stream, LoopbackCallbackParser.HttpResponse(400, "<h2>Sign-in could not complete</h2><p>Return to Lumi Lite for details.</p>"), timeoutCts.Token).ConfigureAwait(false);
                        return action;
                    default:
                        await WriteAsync(stream, LoopbackCallbackParser.HttpResponse(200, "<h2>Signed in to Lumi Lite</h2><p>You can close this browser tab now.</p>"), timeoutCts.Token).ConfigureAwait(false);
                        return action;
                }
            }
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            return LoopbackCallbackAction.Fail("Sign-in timed out. Please try again.");
        }
    }

    private static async Task<string> ReadRequestAsync(NetworkStream stream, CancellationToken ct)
    {
        var buffer = new byte[16 * 1024];
        var total = 0;
        while (total < buffer.Length)
        {
            var read = await stream.ReadAsync(buffer.AsMemory(total), ct).ConfigureAwait(false);
            if (read == 0) break;
            total += read;
            var text = Encoding.UTF8.GetString(buffer, 0, total);
            var headerEnd = text.IndexOf("\r\n\r\n", StringComparison.Ordinal);
            if (headerEnd < 0) continue;
            var lengthLine = text[..headerEnd].Split("\r\n").FirstOrDefault(l => l.StartsWith("content-length:", StringComparison.OrdinalIgnoreCase));
            var contentLength = lengthLine is null ? 0 : int.TryParse(lengthLine[15..].Trim(), out var n) ? n : 0;
            if (Encoding.UTF8.GetByteCount(text) - (headerEnd + 4) >= contentLength) return text;
        }

        return Encoding.UTF8.GetString(buffer, 0, total);
    }

    private static Task WriteAsync(NetworkStream stream, string response, CancellationToken ct) =>
        stream.WriteAsync(Encoding.UTF8.GetBytes(response), ct).AsTask();

    public void Dispose() => _listener.Stop();
}
