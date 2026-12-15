using System.Collections.Concurrent;
using System.Net;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace LumiLite.Core.Media;

public sealed record LrcLibRecord
{
    [JsonPropertyName("id")] public int Id { get; init; }
    [JsonPropertyName("trackName")] public string? TrackName { get; init; }
    [JsonPropertyName("artistName")] public string? ArtistName { get; init; }
    [JsonPropertyName("duration")] public double? Duration { get; init; }
    [JsonPropertyName("syncedLyrics")] public string? SyncedLyrics { get; init; }
    [JsonPropertyName("plainLyrics")] public string? PlainLyrics { get; init; }

    public bool HasSyncedLyrics => !string.IsNullOrWhiteSpace(SyncedLyrics);
}

/// <summary>
/// LRCLIB lookup chain (lumi-spec §3.2): raw <c>/api/get</c> → normalised <c>/api/get</c> →
/// parallel <c>/api/search</c> fallbacks, choosing a synced candidate within ±8 s of the track.
/// </summary>
public sealed class LrcLibClient
{
    public static readonly Uri BaseUri = new("https://lrclib.net/api/");
    public const double DurationTolerance = 8.0;

    private readonly HttpClient _http;
    private readonly ConcurrentDictionary<string, LrcLibRecord?> _cache = new(StringComparer.OrdinalIgnoreCase);

    public LrcLibClient(HttpClient http)
    {
        _http = http;
    }

    public static Uri BuildGetUri(string track, string artist, double durationSeconds) =>
        new(BaseUri, "get?" + Query(("track_name", track), ("artist_name", artist), ("duration", Math.Round(durationSeconds).ToString(System.Globalization.CultureInfo.InvariantCulture))));

    public static Uri BuildSearchUri(string track, string artist) =>
        new(BaseUri, "search?" + Query(("track_name", track), ("artist_name", artist)));

    public static Uri BuildFreeSearchUri(string q) => new(BaseUri, "search?" + Query(("q", q)));

    public static string CacheKey(string artist, string title) => $"{artist.Trim().ToLowerInvariant()}|{title.Trim().ToLowerInvariant()}";

    public static LrcLibRecord? SelectBestSearchCandidate(IEnumerable<LrcLibRecord> candidates, double targetDuration, double tolerance = DurationTolerance)
    {
        var seen = new HashSet<int>();
        var synced = candidates.Where(c => seen.Add(c.Id)).Where(c => c.HasSyncedLyrics).ToList();
        if (synced.Count == 0)
        {
            return null;
        }

        if (targetDuration <= 0)
        {
            return synced[0];
        }

        return synced
            .Where(c => c.Duration is { } d && Math.Abs(d - targetDuration) <= tolerance)
            .OrderBy(c => Math.Abs(c.Duration!.Value - targetDuration))
            .FirstOrDefault();
    }

    public async Task<LrcLibRecord?> FindLyricsAsync(string title, string artist, double durationSeconds, CancellationToken ct = default)
    {
        if (TrackNormalizer.IsAdvertisement(title, artist) || string.IsNullOrWhiteSpace(title))
        {
            return null;
        }

        var key = CacheKey(artist, title);
        if (_cache.TryGetValue(key, out var cached))
        {
            return cached;
        }

        var cleanTitle = TrackNormalizer.NormalizeTitle(title);
        var cleanArtist = TrackNormalizer.NormalizeArtist(artist);

        var record = await GetAsync(BuildGetUri(title, artist, durationSeconds), ct).ConfigureAwait(false);
        if (record?.HasSyncedLyrics != true && (cleanTitle != title.Trim() || cleanArtist != artist.Trim()))
        {
            record = await GetAsync(BuildGetUri(cleanTitle, cleanArtist, durationSeconds), ct).ConfigureAwait(false) ?? record;
        }

        if (record?.HasSyncedLyrics != true)
        {
            var searches = await Task.WhenAll(
                SearchAsync(BuildSearchUri(cleanTitle, artist), ct),
                SearchAsync(BuildFreeSearchUri($"{artist} {cleanTitle}".Trim()), ct)).ConfigureAwait(false);
            var best = SelectBestSearchCandidate(searches.SelectMany(s => s), durationSeconds);
            record = best ?? record;
        }

        _cache[key] = record;
        return record;
    }

    private async Task<LrcLibRecord?> GetAsync(Uri uri, CancellationToken ct)
    {
        try
        {
            using var response = await _http.GetAsync(uri, ct).ConfigureAwait(false);
            if (response.StatusCode == HttpStatusCode.NotFound || !response.IsSuccessStatusCode)
            {
                return null;
            }

            await using var stream = await response.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
            return await JsonSerializer.DeserializeAsync<LrcLibRecord>(stream, cancellationToken: ct).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is HttpRequestException or JsonException or TaskCanceledException)
        {
            return null;
        }
    }

    private async Task<IReadOnlyList<LrcLibRecord>> SearchAsync(Uri uri, CancellationToken ct)
    {
        try
        {
            using var response = await _http.GetAsync(uri, ct).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
            {
                return [];
            }

            await using var stream = await response.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
            return await JsonSerializer.DeserializeAsync<List<LrcLibRecord>>(stream, cancellationToken: ct).ConfigureAwait(false) ?? [];
        }
        catch (Exception ex) when (ex is HttpRequestException or JsonException or TaskCanceledException)
        {
            return [];
        }
    }

    private static string Query(params (string Key, string Value)[] items) =>
        string.Join('&', items.Select(i => $"{Uri.EscapeDataString(i.Key)}={Uri.EscapeDataString(i.Value)}"));
}

/// <summary>
/// Client-side playback interpolation: <c>pos + (now - at)</c> with a 0.6 s drift threshold and a 1.5 s
/// control grace period (Windows SMTC timeline updates are sparse, so this keeps lyrics in sync).
/// </summary>
public sealed class PlaybackClock
{
    public const double DriftThresholdSeconds = 0.6;
    public static readonly TimeSpan ControlGrace = TimeSpan.FromSeconds(1.5);

    private double _anchorPosition;
    private DateTimeOffset _anchorTime;
    private DateTimeOffset _graceUntil = DateTimeOffset.MinValue;

    public bool IsPlaying { get; private set; }

    public double PositionAt(DateTimeOffset now) =>
        IsPlaying ? _anchorPosition + Math.Max(0, (now - _anchorTime).TotalSeconds) : _anchorPosition;

    /// <summary>Applies a timeline report. Returns true when the anchor was re-based.</summary>
    public bool Report(double positionSeconds, bool isPlaying, DateTimeOffset now)
    {
        var predicted = PositionAt(now);
        var stateChanged = isPlaying != IsPlaying;
        IsPlaying = isPlaying;

        if (now < _graceUntil && !stateChanged)
        {
            return false;
        }

        if (stateChanged || Math.Abs(predicted - positionSeconds) > DriftThresholdSeconds)
        {
            _anchorPosition = Math.Max(0, positionSeconds);
            _anchorTime = now;
            return true;
        }

        return false;
    }

    /// <summary>Local seek / skip from the UI; ignores stale reports for the grace period.</summary>
    public void Seek(double positionSeconds, DateTimeOffset now)
    {
        _anchorPosition = Math.Max(0, positionSeconds);
        _anchorTime = now;
        _graceUntil = now + ControlGrace;
    }
}
