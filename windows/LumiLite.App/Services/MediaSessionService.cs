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
    private readonly object _sync = new();
    private GlobalSystemMediaTransportControlsSessionManager? _manager;
    private GlobalSystemMediaTransportControlsSession? _session;
    private bool _disposed;

    public event Action<NowPlaying?>? Changed;

    public NowPlaying? Current { get; private set; }

    public async Task StartAsync()
    {
        GlobalSystemMediaTransportControlsSessionManager manager;
        try
        {
            manager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
        }
        catch (Exception)
        {
            return; // SMTC unavailable (e.g. Windows N without Media Feature Pack).
        }

        lock (_sync)
        {
            if (_disposed) return;
            _manager = manager;
            _manager.CurrentSessionChanged += OnCurrentSessionChanged;
            AttachSessionLocked(SafeGetCurrentSession(manager));
        }

        _ = RefreshAsync();
    }

    public async Task TogglePlayPauseAsync()
    {
        var session = GetSessionSnapshot();
        if (session is null) return;
        try
        {
            await session.TryTogglePlayPauseAsync();
        }
        catch (Exception)
        {
            // Session may have closed before the command ran.
        }
    }

    public async Task NextAsync()
    {
        var session = GetSessionSnapshot();
        if (session is null) return;
        try
        {
            await session.TrySkipNextAsync();
        }
        catch (Exception)
        {
            // Session may have closed before the command ran.
        }
    }

    public async Task PreviousAsync()
    {
        var session = GetSessionSnapshot();
        if (session is null) return;
        try
        {
            await session.TrySkipPreviousAsync();
        }
        catch (Exception)
        {
            // Session may have closed before the command ran.
        }
    }

    private GlobalSystemMediaTransportControlsSession? GetSessionSnapshot()
    {
        lock (_sync)
        {
            return _disposed ? null : _session;
        }
    }

    private static GlobalSystemMediaTransportControlsSession? SafeGetCurrentSession(GlobalSystemMediaTransportControlsSessionManager manager)
    {
        try
        {
            return manager.GetCurrentSession();
        }
        catch (Exception)
        {
            return null;
        }
    }

    private void OnCurrentSessionChanged(GlobalSystemMediaTransportControlsSessionManager sender, CurrentSessionChangedEventArgs args)
    {
        try
        {
            AttachSession(SafeGetCurrentSession(sender));
        }
        catch (Exception)
        {
            // Ignore transient WinRT errors during session handoff.
        }
    }

    private void AttachSession(GlobalSystemMediaTransportControlsSession? session)
    {
        lock (_sync)
        {
            if (_disposed) return;
            AttachSessionLocked(session);
        }

        _ = RefreshAsync();
    }

    private void AttachSessionLocked(GlobalSystemMediaTransportControlsSession? session)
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
    }

    private async void OnSessionChanged(GlobalSystemMediaTransportControlsSession sender, object args)
    {
        try
        {
            await RefreshAsync();
        }
        catch (Exception)
        {
            // Guard async void callback against unhandled exceptions during teardown.
        }
    }

    private async Task RefreshAsync()
    {
        var session = GetSessionSnapshot();
        if (session is null)
        {
            lock (_sync)
            {
                if (_disposed) return;
                Current = null;
            }

            Changed?.Invoke(null);
            return;
        }

        try
        {
            var props = await session.TryGetMediaPropertiesAsync();
            var playback = session.GetPlaybackInfo();
            var timeline = session.GetTimelineProperties();
            var snapshot = new NowPlaying(
                props?.Title ?? string.Empty,
                props?.Artist ?? string.Empty,
                session.SourceAppUserModelId ?? string.Empty,
                playback?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing,
                timeline?.Position.TotalSeconds ?? 0,
                timeline is null ? 0 : (timeline.EndTime - timeline.StartTime).TotalSeconds,
                timeline?.LastUpdatedTime ?? DateTimeOffset.Now);

            lock (_sync)
            {
                if (_disposed || !ReferenceEquals(_session, session)) return;
                Current = snapshot;
            }

            Changed?.Invoke(snapshot);
        }
        catch (Exception)
        {
            // Sessions can vanish between the event and the query; the next event re-syncs.
        }
    }

    public void Dispose()
    {
        lock (_sync)
        {
            if (_disposed) return;
            _disposed = true;
            if (_manager is not null)
            {
                _manager.CurrentSessionChanged -= OnCurrentSessionChanged;
                _manager = null;
            }

            AttachSessionLocked(null);
        }
    }
}
