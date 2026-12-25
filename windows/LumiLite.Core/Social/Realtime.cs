using System.Collections.Concurrent;
using System.Globalization;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace LumiLite.Core.Social;

/// <summary>Phoenix Channels frame (v1 JSON object out; v1 object or v2 5-element array in).</summary>
public sealed record PhoenixFrame(string Topic, string Event, JsonObject Payload, string? Ref, string? JoinRef)
{
    public static PhoenixFrame Heartbeat(string @ref) => new("phoenix", "heartbeat", [], @ref, null);

    public static PhoenixFrame Join(string topic, string @ref, string accessToken) =>
        new(topic, "phx_join", new JsonObject { ["access_token"] = accessToken }, @ref, @ref);

    public static PhoenixFrame Leave(string topic, string @ref) => new(topic, "phx_leave", [], @ref, null);

    public static PhoenixFrame AccessToken(string topic, string @ref, string accessToken) =>
        new(topic, "access_token", new JsonObject { ["access_token"] = accessToken }, @ref, null);

    public string Encode() => new JsonObject
    {
        ["topic"] = Topic,
        ["event"] = Event,
        ["payload"] = Payload.DeepClone(),
        ["ref"] = Ref,
        ["join_ref"] = JoinRef,
    }.ToJsonString();

    public static PhoenixFrame Decode(string text)
    {
        var node = JsonNode.Parse(text) ?? throw new JsonException("Empty Phoenix frame.");
        if (node is JsonObject o)
        {
            var topic = o["topic"]?.GetValue<string>() ?? throw new JsonException("Phoenix frame missing topic.");
            var evt = o["event"]?.GetValue<string>() ?? throw new JsonException("Phoenix frame missing event.");
            return new PhoenixFrame(topic, evt, o["payload"] as JsonObject is { } p ? (JsonObject)p.DeepClone() : [], RefText(o["ref"]), RefText(o["join_ref"]));
        }

        if (node is JsonArray a && a.Count == 5)
        {
            var topic = a[2]?.GetValue<string>() ?? throw new JsonException("Phoenix v2 frame missing topic.");
            var evt = a[3]?.GetValue<string>() ?? throw new JsonException("Phoenix v2 frame missing event.");
            return new PhoenixFrame(topic, evt, a[4] as JsonObject is { } p ? (JsonObject)p.DeepClone() : [], RefText(a[1]), RefText(a[0]));
        }

        throw new JsonException("Unrecognised Phoenix frame shape.");
    }

    private static string? RefText(JsonNode? n) => n switch
    {
        null => null,
        JsonValue v when v.TryGetValue<string>(out var s) => s,
        JsonValue v when v.TryGetValue<long>(out var l) => l.ToString(CultureInfo.InvariantCulture),
        _ => n.ToJsonString(),
    };
}

public sealed record FriendPresence(string UserId, string State, string? Label, DateTimeOffset? StartedAt, int TodayMinutes, string? GroupId);

public enum RealtimeState
{
    Disconnected,
    Connecting,
    Connected,
    PausedForSystem,
}

/// <summary>Minimal socket seam so the client is unit-testable without a network.</summary>
public interface IRealtimeSocket : IDisposable
{
    Task ConnectAsync(Uri uri, CancellationToken ct);
    Task SendAsync(string text, CancellationToken ct);

    /// <summary>Returns the next text frame, or null when the server closed the socket.</summary>
    Task<string?> ReceiveAsync(CancellationToken ct);
}

public sealed class ClientWebSocketTransport : IRealtimeSocket
{
    private readonly ClientWebSocket _socket = new();

    public ClientWebSocketTransport(string userAgent)
    {
        _socket.Options.SetRequestHeader("User-Agent", userAgent);
        _socket.Options.KeepAliveInterval = TimeSpan.Zero;
    }

    public Task ConnectAsync(Uri uri, CancellationToken ct) => _socket.ConnectAsync(uri, ct);

    public Task SendAsync(string text, CancellationToken ct) =>
        _socket.SendAsync(Encoding.UTF8.GetBytes(text), WebSocketMessageType.Text, endOfMessage: true, ct);

    public async Task<string?> ReceiveAsync(CancellationToken ct)
    {
        var buffer = new byte[16 * 1024];
        using var ms = new MemoryStream();
        while (true)
        {
            var result = await _socket.ReceiveAsync(buffer, ct).ConfigureAwait(false);
            if (result.MessageType == WebSocketMessageType.Close) return null;
            ms.Write(buffer, 0, result.Count);
            if (result.EndOfMessage) return Encoding.UTF8.GetString(ms.ToArray());
        }
    }

    public void Dispose() => _socket.Dispose();
}

/// <summary>
/// SeeLumi Realtime (Supabase Phoenix Channels) client: joins <c>social-{uid}</c>, <c>groups-{uid}</c> and
/// <c>study-{gid}</c>, tracks presence, sends the 30 s protocol heartbeat only while connected, and pauses
/// completely (socket closed, timer disposed) while the screen is locked or the PC sleeps. Parity with
/// macOS <c>SeeLumiRealtimeClient</c>. Failures never block the app: social falls back to local-only.
/// </summary>
public sealed class SeeLumiRealtimeClient : IDisposable
{
    public static readonly TimeSpan HeartbeatInterval = TimeSpan.FromSeconds(30);
    public static readonly IReadOnlyList<TimeSpan> BackoffSchedule =
        new[] { 0.01, 0.05, 0.1, 0.15, 0.2, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 30.0 }.Select(TimeSpan.FromSeconds).ToArray();

    private readonly SeeLumiApiConfig _config;
    private readonly Func<IRealtimeSocket> _socketFactory;
    private readonly TimeProvider _time;
    private readonly ConcurrentDictionary<string, FriendPresence> _presences = new(StringComparer.Ordinal);
    private readonly HashSet<string> _topics = new(StringComparer.Ordinal);
    private IRealtimeSocket? _socket;
    private CancellationTokenSource? _cts;
    private ITimer? _heartbeat;
    private SocialSession? _session;
    private IReadOnlyList<string> _groupIds = [];
    private long _ref;
    private int _attempt;

    public SeeLumiRealtimeClient(SeeLumiApiConfig config, Func<IRealtimeSocket> socketFactory, TimeProvider? time = null)
    {
        _config = config;
        _socketFactory = socketFactory;
        _time = time ?? TimeProvider.System;
    }

    public event Action<IReadOnlyDictionary<string, FriendPresence>>? PresenceChanged;
    public event Action<RealtimeState>? StateChanged;

    public RealtimeState State { get; private set; } = RealtimeState.Disconnected;
    public bool IsSystemPaused { get; private set; }
    public bool HasHeartbeatTimer => _heartbeat is not null;
    public IReadOnlyCollection<string> JoinedTopics => _topics;
    public IReadOnlyDictionary<string, FriendPresence> Presences => _presences;

    public static TimeSpan BackoffDelay(int attempt) => BackoffSchedule[Math.Clamp(attempt, 0, BackoffSchedule.Count - 1)];

    public static IReadOnlyList<string> TopicsFor(string userId, IEnumerable<string> groupIds) =>
        [$"realtime:social-{userId}", $"realtime:groups-{userId}", .. groupIds.Where(g => !string.IsNullOrWhiteSpace(g)).Select(g => $"realtime:study-{g.Trim()}")];

    public Task ConnectAsync(SocialSession session, IReadOnlyList<string> groupIds)
    {
        _session = session;
        _groupIds = groupIds;
        _attempt = 0;
        return IsSystemPaused ? Task.CompletedTask : OpenAsync();
    }

    public async Task UpdateAccessTokenAsync(SocialSession session)
    {
        _session = session;
        foreach (var topic in _topics.ToList())
        {
            await SendAsync(PhoenixFrame.AccessToken(topic, NextRef(), session.AccessToken)).ConfigureAwait(false);
        }
    }

    public void Disconnect()
    {
        _session = null;
        Teardown();
        SetState(RealtimeState.Disconnected);
    }

    public void HandleLockOrSleep()
    {
        IsSystemPaused = true;
        Teardown();
        if (_session is not null) SetState(RealtimeState.PausedForSystem);
    }

    public Task HandleUnlockOrWakeAsync()
    {
        IsSystemPaused = false;
        return _session is null ? Task.CompletedTask : OpenAsync();
    }

    public void HandleInboundFrame(PhoenixFrame frame)
    {
        var groupId = frame.Topic.Contains("study-", StringComparison.Ordinal) ? frame.Topic[(frame.Topic.IndexOf("study-", StringComparison.Ordinal) + 6)..] : null;
        if (frame.Event == "presence_state")
        {
            foreach (var (key, value) in frame.Payload)
            {
                if (Extract(key, value, groupId) is { } p) _presences[p.UserId] = p;
            }
        }
        else if (frame.Event == "presence_diff")
        {
            if (frame.Payload["leaves"] is JsonObject leaves)
            {
                foreach (var (key, _) in leaves) _presences.TryRemove(key, out _);
            }

            if (frame.Payload["joins"] is JsonObject joins)
            {
                foreach (var (key, value) in joins)
                {
                    if (Extract(key, value, groupId) is { } p) _presences[p.UserId] = p;
                }
            }
        }
        else
        {
            return;
        }

        PresenceChanged?.Invoke(_presences);
    }

    private async Task OpenAsync()
    {
        Teardown();
        if (_session is not { } session) return;
        SetState(RealtimeState.Connecting);
        var cts = new CancellationTokenSource();
        _cts = cts;
        var socket = _socketFactory();
        _socket = socket;
        try
        {
            await socket.ConnectAsync(_config.RealtimeWebSocketUri(), cts.Token).ConfigureAwait(false);
            foreach (var topic in TopicsFor(session.UserId, _groupIds))
            {
                _topics.Add(topic);
                await socket.SendAsync(PhoenixFrame.Join(topic, NextRef(), session.AccessToken).Encode(), cts.Token).ConfigureAwait(false);
            }

            _attempt = 0;
            SetState(RealtimeState.Connected);
            _heartbeat = _time.CreateTimer(_ => _ = SendHeartbeatAsync(), null, HeartbeatInterval, HeartbeatInterval);
            _ = ReceiveLoopAsync(socket, cts.Token);
        }
        catch (Exception ex) when (ex is WebSocketException or HttpRequestException or OperationCanceledException or IOException)
        {
            if (!cts.IsCancellationRequested) await ScheduleReconnectAsync(cts.Token).ConfigureAwait(false);
        }
    }

    private async Task ReceiveLoopAsync(IRealtimeSocket socket, CancellationToken ct)
    {
        try
        {
            while (!ct.IsCancellationRequested)
            {
                var text = await socket.ReceiveAsync(ct).ConfigureAwait(false);
                if (text is null) break;
                try
                {
                    HandleInboundFrame(PhoenixFrame.Decode(text));
                }
                catch (Exception ex) when (ex is JsonException or InvalidOperationException or FormatException)
                {
                    // Ignore malformed frames; presence is best-effort.
                }
            }
        }
        catch (Exception ex) when (ex is WebSocketException or OperationCanceledException or IOException)
        {
            // Dropped connection; reconnect below unless we are tearing down.
        }

        if (!ct.IsCancellationRequested && !IsSystemPaused && _session is not null) await ScheduleReconnectAsync(ct).ConfigureAwait(false);
    }

    private async Task ScheduleReconnectAsync(CancellationToken ct)
    {
        _heartbeat?.Dispose();
        _heartbeat = null;
        SetState(RealtimeState.Disconnected);
        try
        {
            await Task.Delay(BackoffDelay(_attempt++), _time, ct).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            return;
        }

        if (!ct.IsCancellationRequested && !IsSystemPaused) await OpenAsync().ConfigureAwait(false);
    }

    private async Task SendHeartbeatAsync()
    {
        if (IsSystemPaused || State != RealtimeState.Connected) return;
        await SendAsync(PhoenixFrame.Heartbeat(NextRef())).ConfigureAwait(false);
    }

    private async Task SendAsync(PhoenixFrame frame)
    {
        if (_socket is not { } socket || _cts is not { } cts) return;
        try
        {
            await socket.SendAsync(frame.Encode(), cts.Token).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is WebSocketException or OperationCanceledException or IOException or ObjectDisposedException)
        {
            // The receive loop notices the drop and reconnects.
        }
    }

    private void Teardown()
    {
        _heartbeat?.Dispose();
        _heartbeat = null;
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = null;
        _socket?.Dispose();
        _socket = null;
        _topics.Clear();
    }

    private void SetState(RealtimeState state)
    {
        if (State == state) return;
        State = state;
        StateChanged?.Invoke(state);
    }

    private string NextRef() => Interlocked.Increment(ref _ref).ToString(CultureInfo.InvariantCulture);

    private static FriendPresence? Extract(string key, JsonNode? entry, string? groupId)
    {
        var meta = entry is JsonObject o && o["metas"] is JsonArray metas && metas.Count > 0 && metas[0] is JsonObject first ? first : entry as JsonObject;
        if (meta is null) return null;
        var id = meta["id"]?.GetValue<string>() ?? key;
        var state = meta["state"]?.GetValue<string>() ?? "studying";
        var label = meta["label"]?.GetValue<string>();
        var today = Number(meta["todayMin"]) ?? Number(meta["today_min"]) ?? 0;
        DateTimeOffset? since = null;
        if (Number(meta["since"]) is { } epoch)
        {
            since = epoch > 10_000_000_000 ? DateTimeOffset.FromUnixTimeMilliseconds((long)epoch) : DateTimeOffset.FromUnixTimeSeconds((long)epoch);
        }
        else if ((meta["since"] ?? meta["started_at"]) is JsonValue sv && sv.TryGetValue<string>(out var iso)
                 && DateTimeOffset.TryParse(iso, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var parsed))
        {
            since = parsed;
        }

        return new FriendPresence(id, state, label, since, (int)today, groupId);
    }

    private static double? Number(JsonNode? n) => n is JsonValue v && v.TryGetValue<double>(out var d) ? d : null;

    public void Dispose() => Teardown();
}
