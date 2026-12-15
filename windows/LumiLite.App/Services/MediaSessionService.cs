using Windows.Media.Control;

namespace LumiLite.App.Services;

public sealed record NowPlaying(string Title, string Artist, string AppId, bool IsPlaying, double PositionSeconds, double DurationSeconds, DateTimeOffset ReportedAt);

/// <summary>
/// Event-driven Now Playing via Windows System Media Transport Controls
/// (<c>GlobalSystemMediaTransportControlsSessionManager</c>, the same WinRT API Lumi for Windows uses).
/// Covers Spotify, Apple Music, browsers, and any SMTC-aware player with zero polling.
/// </summary>
public sealed class MediaSessionService : IDisposable
{
    private GlobalSystemMediaTransportControlsSessionManager? _manager;
    private GlobalSystemMediaTransportControlsSession? _session;

    public event Action<NowPlaying?>? Changed;

    public NowPlaying? Current { get; private set; }

    public async Task StartAsync()
    {
        try
        {
            _manager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
        }
        catch (Exception)
        {
            return; // SMTC unavailable (e.g. Windows N without Media Feature Pack).
        }

        _manager.CurrentSessionChanged += (_, _) => AttachSession(_manager.GetCurrentSession());
        AttachSession(_manager.GetCurrentSession());
    }

    public async Task TogglePlayPauseAsync()
    {
        if (_session is not null) await _session.TryTogglePlayPauseAsync();
    }

    public async Task NextAsync()
    {
        if (_session is not null) await _session.TrySkipNextAsync();
    }

    public async Task PreviousAsync()
    {
        if (_session is not null) await _session.TrySkipPreviousAsync();
    }

    private void AttachSession(GlobalSystemMediaTransportControlsSession? session)
    {
        if (_session is not null)
        {
            _session.MediaPropertiesChanged -= OnSessionChanged;
            _session.PlaybackInfoChanged -= OnSessionChanged;
            _session.TimelinePropertiesChanged -= OnSessionChanged;
        }

        _session = session;
        if (_session is not null)
        {
            _session.MediaPropertiesChanged += OnSessionChanged;
            _session.PlaybackInfoChanged += OnSessionChanged;
            _session.TimelinePropertiesChanged += OnSessionChanged;
        }

        _ = RefreshAsync();
    }

    private void OnSessionChanged(GlobalSystemMediaTransportControlsSession sender, object args) => _ = RefreshAsync();

    private async Task RefreshAsync()
    {
        var session = _session;
        if (session is null)
        {
            Current = null;
            Changed?.Invoke(null);
            return;
        }

        try
        {
            var props = await session.TryGetMediaPropertiesAsync();
            var playback = session.GetPlaybackInfo();
            var timeline = session.GetTimelineProperties();
            Current = new NowPlaying(
                props?.Title ?? string.Empty,
                props?.Artist ?? string.Empty,
                session.SourceAppUserModelId ?? string.Empty,
                playback?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing,
                timeline?.Position.TotalSeconds ?? 0,
                timeline is null ? 0 : (timeline.EndTime - timeline.StartTime).TotalSeconds,
                timeline?.LastUpdatedTime ?? DateTimeOffset.Now);
            Changed?.Invoke(Current);
        }
        catch (Exception)
        {
            // Sessions can vanish between the event and the query; the next event re-syncs.
        }
    }

    public void Dispose() => AttachSession(null);
}
