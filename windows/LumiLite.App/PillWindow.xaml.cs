using LumiLite.App.Interop;
using LumiLite.App.Services;
using LumiLite.Core.Appearance;
using LumiLite.Core.Geometry;
using LumiLite.Core.Interaction;
using LumiLite.Core.Mascot;
using LumiLite.Core.Media;
using LumiLite.Core.Social;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Graphics;

namespace LumiLite.App;

/// <summary>
/// Borderless, always-on-top, non-taskbar floating pill. Geometry, docking, hover intent, theme, mascot and
/// every product rule come from <c>LumiLite.Core</c>; these partial classes only wire Win32/WinUI events.
/// Nothing polls while idle: every timer is a one-shot armed for the next known deadline, and OS state
/// (clipboard, volume, lock, sleep, battery, media) arrives as events.
/// </summary>
public sealed partial class PillWindow : Window
{
    private static readonly HttpClient Http = CreateHttpClient();

    private readonly IntPtr _hwnd;
    private readonly PointerInteractionTracker _pointer = new();
    private readonly DispatcherQueueTimer _hoverTimer;
    private readonly DispatcherQueueTimer _clockTimer;
    private readonly DispatcherQueueTimer _lyricsTimer;
    private readonly DispatcherQueueTimer _bannerTimer;
    private readonly DispatcherQueueTimer _glassSaveTimer;
    private readonly WindowMessageHub _messages;
    private readonly GlassBackdropService _backdrop;
    private readonly IdleEyeMicroAnimator _eyes;

    private readonly MediaSessionService _media = new();
    private readonly PowerService _power = new();
    private readonly AudioVolumeService _audio = new();
    private readonly LrcLibClient _lyrics = new(Http);
    private readonly PlaybackClock _playback = new();
    private readonly SeeLumiAuthClient _auth;
    private readonly AuthenticatedExecutor _executor;
    private readonly SeeLumiSocialClient _social;
    private readonly SeeLumiRealtimeClient _realtime;

    private HoverIntentController _hover;
    private AppSettings _settings = LocalStorage.LoadSettings();
    private LocalStudyLedger _ledger = LocalStorage.LoadLedger();
    private IReadOnlyList<LyricLine> _lyricLines = [];
    private string _lyricsTrackKey = string.Empty;
    private int _lyricsRequest;
    private PointInt32 _dragWindowStart;
    private (int X, int Y) _dragCursorStart;
    private bool _initializing = true;
    private bool _modalOpen;
    private bool _shuttingDown;

    public PillWindow()
    {
        InitializeComponent();
        _hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);

        var presenter = OverlappedPresenter.Create();
        presenter.IsAlwaysOnTop = true;
        presenter.IsResizable = false;
        presenter.IsMaximizable = false;
        presenter.IsMinimizable = false;
        presenter.SetBorderAndTitleBar(false, false);
        AppWindow.SetPresenter(presenter);
        AppWindow.IsShownInSwitchers = false;
        AppWindow.Title = "Lumi Lite";
        var iconPath = System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico");
        if (System.IO.File.Exists(iconPath))
        {
            AppWindow.SetIcon(iconPath);
        }
        NativeMethods.MakeToolWindow(_hwnd);
        NativeMethods.DisableDwmChrome(_hwnd);
        _backdrop = new GlassBackdropService(this);

        var config = new SeeLumiApiConfig();
        _auth = new SeeLumiAuthClient(Http, new DpapiSessionStore(), config);
        _executor = new AuthenticatedExecutor(_auth);
        _social = new SeeLumiSocialClient(Http, config);
        _realtime = new SeeLumiRealtimeClient(config, () => new ClientWebSocketTransport(SeeLumiApiConfig.UserAgent));
        _executor.SignedOut += () => DispatcherQueue.TryEnqueue(() =>
        {
            _realtime.Disconnect();
            SocialStatus.Text = "Your SeeLumi session expired. Please sign in again.";
            UpdateSocialUi();
        });
        _auth.SessionRefreshed += s => DispatcherQueue.TryEnqueue(() => _ = _realtime.UpdateAccessTokenAsync(s));
        _realtime.PresenceChanged += _ => DispatcherQueue.TryEnqueue(RenderSocialContent);

        _hover = new HoverIntentController(TimeSpan.FromSeconds(_settings.HoverDwellSeconds));
        _hoverTimer = OneShot(() => ApplyHoverIntent(_hover.Evaluate(DateTimeOffset.Now)));
        _clockTimer = OneShot(UpdateClock);
        _bannerTimer = OneShot(AutoCollapseAfterBanner);
        _lyricsTimer = DispatcherQueue.CreateTimer();
        _lyricsTimer.Interval = TimeSpan.FromMilliseconds(250);
        _lyricsTimer.IsRepeating = true; // Runs only while the Media tab is open and a synced track is playing.
        _lyricsTimer.Tick += (_, _) => UpdateLyricLine();
        _pomodoroTimer = OneShot(OnPomodoroTick);
        _clipboardExpiryTimer = OneShot(PruneClipboard);
        _glassSaveTimer = OneShot(() => LocalStorage.SaveSettings(_settings));

        _eyes = new IdleEyeMicroAnimator(new DispatcherOneShotScheduler(DispatcherQueue));
        _eyes.FrameChanged += _ => RenderEyes();

        _messages = new WindowMessageHub(_hwnd);
        NativeMethods.RecalculateFrame(_hwnd);
        _messages.ClipboardUpdated += OnClipboardUpdated;
        _messages.SessionLocked += OnSystemPause;
        _messages.Suspending += OnSystemPause;
        _messages.SessionUnlocked += OnSystemResume;
        _messages.Resumed += OnSystemResume;

        Activated += OnActivated;
        Closed += (_, _) => Shutdown();
        InitializeControls();
        ApplyTheme();
        UpdateClock();
        LoadCampusCache();
        UpdateAcademicUi();
        UpdateSocialUi();
        UpdatePomodoroUi();
        RenderShelf();
        ApplyLayout();
        _ = StartServicesAsync();
        _initializing = false;
    }

    private static HttpClient CreateHttpClient()
    {
        var client = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
        client.DefaultRequestHeaders.UserAgent.ParseAdd(SeeLumiApiConfig.UserAgent);
        return client;
    }

    private DispatcherQueueTimer OneShot(Action tick)
    {
        var timer = DispatcherQueue.CreateTimer();
        timer.IsRepeating = false;
        timer.Tick += (t, _) =>
        {
            t.Stop();
            tick();
        };
        return timer;
    }

    private static void Arm(DispatcherQueueTimer timer, TimeSpan wait)
    {
        timer.Stop();
        timer.Interval = wait > TimeSpan.FromMilliseconds(1) ? wait : TimeSpan.FromMilliseconds(1);
        timer.Start();
    }

    // MARK: - Layout & docking

    private PresentationMode Mode => _hover.IsExpanded ? PresentationMode.Expanded : PresentationMode.Idle;

    private bool IsSideDocked => _settings.DockEdge is DockEdge.Left or DockEdge.Right;

    private void ApplyLayout()
    {
        if (_shuttingDown) return; // Closing deactivates the window one last time, after its AppWindow is gone.
        var spec = PillLayoutEngine.Layout(Mode, new PillLayoutSettings
        {
            DockEdge = _settings.DockEdge,
            LumiCalm = _settings.LumiCalm,
        });

        var dpi = NativeMethods.DpiScale(_hwnd);
        var display = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest);
        var frame = EdgeDocking.FrameFor(
            _settings.DockEdge,
            _settings.DockOffset * dpi,
            spec.BodySize.Scaled(dpi),
            ToRect(display.OuterBounds),
            ToRect(display.WorkArea));

        var w = (int)frame.Width;
        var h = (int)frame.Height;
        AppWindow.MoveAndResize(new RectInt32((int)frame.X, (int)frame.Y, w, h));
        NativeMethods.ApplyRoundedRegion(_hwnd, w, h, (int)Math.Round(spec.CornerRadius * dpi));

        // Side tab: identical padding on both sides and the eyes centred, whether docked left or right.
        var side = IsSideDocked;
        PillContent.Padding = side ? new Thickness(0) : new Thickness(12, 0, 12, 0);
        PillText.Visibility = side ? Visibility.Collapsed : Visibility.Visible;
        ClockText.Visibility = side ? Visibility.Collapsed : Visibility.Visible;
        Grid.SetColumnSpan(PillMascot, side ? 3 : 1);

        PillContent.Visibility = _hover.IsExpanded ? Visibility.Collapsed : Visibility.Visible;
        ExpandedContent.Visibility = _hover.IsExpanded ? Visibility.Visible : Visibility.Collapsed;
        _backdrop.Apply(_settings.Theme, ThemeRules.ClampTransparency(_settings.GlassTransparency), _hover.IsExpanded);
        UpdateLyricsTimer();
        UpdatePomodoroUi();
        UpdateEyeAnimatorState();
    }

    private static RectD ToRect(RectInt32 r) => new(r.X, r.Y, r.Width, r.Height);

    private void Pill_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        var (x, y) = NativeMethods.CursorPosition();
        _pointer.PointerDown(new PointD(x, y));
        _dragCursorStart = (x, y);
        _dragWindowStart = AppWindow.Position;
        PillContent.CapturePointer(e.Pointer);
    }

    private void Pill_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_pointer.IsTracking) return;
        var (x, y) = NativeMethods.CursorPosition();
        var action = _pointer.PointerMoved(new PointD(x, y));
        if (action.Kind is PointerActionKind.BeginDrag or PointerActionKind.UpdateDrag)
        {
            AppWindow.Move(new PointInt32(_dragWindowStart.X + (x - _dragCursorStart.X), _dragWindowStart.Y + (y - _dragCursorStart.Y)));
        }
    }

    private void Pill_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        var (x, y) = NativeMethods.CursorPosition();
        var action = _pointer.PointerUp(new PointD(x, y));
        PillContent.ReleasePointerCapture(e.Pointer);

        if (action.Kind == PointerActionKind.EndDrag)
        {
            SnapToNearestEdge(x, y);
        }
        else if (action.Kind == PointerActionKind.DirectExpandClick)
        {
            // A single click opens immediately from idle/peek, without waiting for the hover dwell.
            _hoverTimer.Stop();
            ApplyHoverIntent(_hover.Click());
        }
    }

    private void Pill_PointerCaptureLost(object sender, PointerRoutedEventArgs e)
    {
        if (_pointer.IsDragging)
        {
            var (x, y) = NativeMethods.CursorPosition();
            _pointer.Cancel();
            SnapToNearestEdge(x, y);
        }
        else
        {
            _pointer.Cancel();
        }
    }

    private void SnapToNearestEdge(int cursorX, int cursorY)
    {
        var display = DisplayArea.GetFromPoint(new PointInt32(cursorX, cursorY), DisplayAreaFallback.Nearest);
        var pos = AppWindow.Position;
        var size = AppWindow.Size;
        var dpi = NativeMethods.DpiScale(_hwnd);
        var snap = EdgeDocking.SnapToNearestEdge(
            new PointD(pos.X + size.Width / 2.0, pos.Y + size.Height / 2.0),
            new SizeD(size.Width, size.Height),
            ToRect(display.OuterBounds),
            ToRect(display.WorkArea));

        _settings = _settings with { DockEdge = snap.Edge, DockOffset = snap.Offset / dpi };
        LocalStorage.SaveSettings(_settings);
        SelectWithoutEvents(() => DockBox.SelectedIndex = (int)_settings.DockEdge);
        ApplyLayout();
    }

    // MARK: - Hover intent (event-driven, single one-shot timer)

    private void Root_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        if (_pointer.IsDragging) return;
        _hover.PointerEntered(DateTimeOffset.Now);
        ScheduleHoverTimer();
        UpdateEyeAnimatorState();
    }

    private void Root_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        if (_pointer.IsDragging || IsEditingText() || _modalOpen || IsPointerOnPopup()) return;
        _hover.PointerExited(DateTimeOffset.Now);
        ScheduleHoverTimer();
        UpdateEyeAnimatorState();
    }

    private void ScheduleHoverTimer()
    {
        _hoverTimer.Stop();
        if (_hover.NextDeadline is { } deadline)
        {
            Arm(_hoverTimer, deadline - DateTimeOffset.Now + TimeSpan.FromMilliseconds(10));
        }
    }

    private void ApplyHoverIntent(HoverIntent intent)
    {
        if (intent == HoverIntent.None) return;
        ApplyLayout();
        if (intent == HoverIntent.Expand)
        {
            // "Today", "now" and "2h left" go stale while the pill is collapsed (e.g. overnight).
            UpdateAcademicUi();
            UpdateDeadlineUi();
            _ = RefreshWeatherIfStaleAsync();
        }
    }

    private void OnActivated(object sender, WindowActivatedEventArgs args)
    {
        if (args.WindowActivationState == WindowActivationState.Deactivated && !IsEditingText() && !_modalOpen)
        {
            ApplyHoverIntent(_hover.ForceCollapse());
        }
    }

    private bool IsEditingText() =>
        Root.XamlRoot is { } root && FocusManager.GetFocusedElement(root) is TextBox or PasswordBox;

    /// <summary>An open dropdown is its own XAML root: moving onto it raises PointerExited here although the cursor never left the card.</summary>
    private bool IsPointerOnPopup()
    {
        if (Root.XamlRoot is not { } root || VisualTreeHelper.GetOpenPopupsForXamlRoot(root).Count == 0) return false;
        var (x, y) = NativeMethods.CursorPosition();
        var pos = AppWindow.Position;
        var size = AppWindow.Size;
        return x >= pos.X && x < pos.X + size.Width && y >= pos.Y && y < pos.Y + size.Height;
    }

    private void Collapse_Click(object sender, RoutedEventArgs e) => ApplyHoverIntent(_hover.ForceCollapse());

    private void Tabs_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializing) return;
        UpdateLyricsTimer();
        UpdatePomodoroUi();
    }

    // MARK: - Theme, glass & mascot eyes

    private void ApplyTheme()
    {
        var mode = _settings.Theme;
        var tokens = ThemeRules.Tokens(mode);
        SetBrush("LumiPrimaryText", tokens.PrimaryTextHex);
        SetBrush("LumiSecondaryText", tokens.SecondaryTextHex);
        SetBrush("LumiAccent", tokens.AccentHex);
        SetBrush("LumiCard", tokens.CardHex);
        Root.RequestedTheme = tokens.IsLight ? ElementTheme.Light : ElementTheme.Dark;

        var hasBackdrop = _backdrop.Apply(mode, ThemeRules.ClampTransparency(_settings.GlassTransparency), _hover.IsExpanded);
        // With a system material the XAML surface stays clear so the glass shows; without one, paint a solid surface.
        var surface = Hex.ToColor(tokens.SurfaceHex);
        if (hasBackdrop) surface = ColorHelper.FromArgb(0, surface.R, surface.G, surface.B);
        SetBrush("LumiSurface", surface);
        GlassPanel.Visibility = ThemeRules.IsGlass(mode) ? Visibility.Visible : Visibility.Collapsed;
        RenderEyes();
    }

    private static void SetBrush(string key, string hex) => SetBrush(key, Hex.ToColor(hex));

    private static void SetBrush(string key, Windows.UI.Color color)
    {
        if (Application.Current.Resources[key] is SolidColorBrush brush) brush.Color = color;
    }

    private void RenderEyes()
    {
        var preset = MascotPreset.Find(_settings.MascotPreset) ?? MascotPreset.Default;
        var isLight = ThemeRules.IsLightSurface(_settings.Theme);
        // Light surfaces get dark ink (#17171c / deepened tint); dark surfaces keep the preset's light eyes.
        var ink = new SolidColorBrush(Hex.ToColor(ThemeRules.AdaptiveEyeInkHex(preset.EyeHex, isLight)));
        var frame = _eyes.CurrentFrame;
        var key = frame?.EyeKey ?? EyeSprites.DefaultEye;
        var gaze = frame?.GazeOffsetX ?? 0;
        var cells = EyeSprites.Cells(key, gaze, preset.EyeGap);
        PaintCells(PillEyes, cells, 1.0, ink);
        PaintCells(HeaderEyes, cells, 2.0, ink);
    }

    private static void PaintCells(Canvas canvas, IReadOnlyList<(int X, int Y)> cells, double size, Brush ink)
    {
        canvas.Children.Clear();
        canvas.Width = 16 * size;
        canvas.Height = 3 * size;
        foreach (var (x, y) in cells)
        {
            var px = new Rectangle { Width = size, Height = size, Fill = ink };
            Canvas.SetLeft(px, x * size);
            Canvas.SetTop(px, y * size);
            canvas.Children.Add(px);
        }
    }

    private void UpdateEyeAnimatorState()
    {
        _eyes.UpdateState(
            isVisible: AppWindow.IsVisible && !_messages.IsLocked,
            isIdle: !_hover.IsExpanded,
            isCalm: _settings.LumiCalm,
            isHovering: _hover.IsPointerInside,
            isExpanded: _hover.IsExpanded);
    }

    // MARK: - OS lifecycle (lock / sleep pause everything that ticks or connects)

    private void OnSystemPause()
    {
        _eyes.HandleLockOrSleep();
        _realtime.HandleLockOrSleep();
        _lyricsTimer.Stop();
    }

    private void OnSystemResume()
    {
        if (_messages.IsLocked) return;
        _eyes.HandleUnlockOrWake();
        UpdateEyeAnimatorState();
        _ = _realtime.HandleUnlockOrWakeAsync();
        UpdateLyricsTimer();
        UpdateClock();
        _ = RefreshWeatherIfStaleAsync(); // So today's weather alert can still open the card after a night asleep.
    }

    // MARK: - Services

    private async Task StartServicesAsync()
    {
        // Each service starts on its own: one that is missing on this PC must not stop the ones after it.
        await StartServiceAsync("Battery", () =>
        {
            _power.Changed += snapshot => DispatcherQueue.TryEnqueue(() => UpdateBattery(snapshot));
            _power.Start();
            UpdateBattery(_power.Current);
            return Task.CompletedTask;
        });
        await StartServiceAsync("Volume", () =>
        {
            _audio.Changed += v => DispatcherQueue.TryEnqueue(() => UpdateVolume(v));
            _audio.Start();
            return Task.CompletedTask;
        });
        await StartServiceAsync("Clipboard", () =>
        {
            _messages.SetClipboardListening(_settings.ClipboardHistory);
            return Task.CompletedTask;
        });
        await StartServiceAsync("Media", () =>
        {
            _media.Changed += np => DispatcherQueue.TryEnqueue(() => OnNowPlaying(np));
            return _media.StartAsync();
        });
        await StartServiceAsync("Weather", () => RefreshWeatherIfStaleAsync(force: true));
        await StartServiceAsync("Campus", RefreshDeadlinesWithoutWindowAsync);
        await StartServiceAsync("Social", LoadSocialAsync);
    }

    private static async Task StartServiceAsync(string name, Func<Task> start)
    {
        try
        {
            await start();
        }
        catch (Exception ex)
        {
            Diagnostics.CrashGuard.Log($"Starting {name}", ex);
        }
    }

    private void UpdateClock()
    {
        var now = DateTime.Now;
        ClockText.Text = now.ToString("HH:mm");
        UpdateDeadlineUi();
        Arm(_clockTimer, TimeSpan.FromSeconds(60 - now.Second) + TimeSpan.FromMilliseconds(50));
    }

    private void UpdateBattery(BatterySnapshot b)
    {
        BatteryText.Text = b.HasBattery
            ? $"Battery {b.Percent}%{(b.IsCharging ? " · charging" : b.IsLow ? " · low" : string.Empty)}"
            : string.Empty;
    }

    private void SelectWithoutEvents(Action select)
    {
        var was = _initializing;
        _initializing = true;
        select();
        _initializing = was;
    }

    private void Shutdown()
    {
        if (_shuttingDown) return;
        _shuttingDown = true;

        _hoverTimer.Stop();
        _clockTimer.Stop();
        _lyricsTimer.Stop();
        _bannerTimer.Stop();
        _pomodoroTimer.Stop();
        _clipboardExpiryTimer.Stop();
        if (_glassSaveTimer.IsRunning)
        {
            _glassSaveTimer.Stop();
            LocalStorage.SaveSettings(_settings);
        }

        _syncCts?.Cancel();
        _realtime.Dispose();
        _eyes.StopAll();
        _messages.Dispose();
        _audio.Dispose();
        _media.Dispose();
        _backdrop.Dispose();
    }

    private void Quit_Click(object sender, RoutedEventArgs e)
    {
        Shutdown();
        Application.Current.Exit();
    }

    // MARK: - Media & lyrics

    private void OnNowPlaying(NowPlaying? np)
    {
        if (np is null || string.IsNullOrWhiteSpace(np.Title))
        {
            MediaTitle.Text = "Nothing playing";
            MediaArtist.Text = string.Empty;
            LyricText.Text = string.Empty;
            _lyricLines = [];
            UpdatePillText(null);
            UpdateLyricsTimer();
            return;
        }

        MediaTitle.Text = np.Title;
        MediaArtist.Text = np.Artist;
        _playback.Report(np.PositionSeconds + (np.IsPlaying ? Math.Max(0, (DateTimeOffset.Now - np.ReportedAt).TotalSeconds) : 0), np.IsPlaying, DateTimeOffset.Now);
        UpdatePillText(np);

        var key = LrcLibClient.CacheKey(np.Artist, np.Title);
        if (key != _lyricsTrackKey)
        {
            _lyricsTrackKey = key;
            _lyricLines = [];
            LyricText.Text = string.Empty;
            _ = LoadLyricsAsync(np, ++_lyricsRequest);
        }

        UpdateLyricsTimer();
    }

    private async Task LoadLyricsAsync(NowPlaying np, int request)
    {
        await Task.Delay(400); // debounce rapid track skips
        if (request != _lyricsRequest) return;
        var record = await _lyrics.FindLyricsAsync(np.Title, np.Artist, np.DurationSeconds);
        if (request != _lyricsRequest) return;
        DispatcherQueue.TryEnqueue(() =>
        {
            _lyricLines = LrcParser.Parse(record?.SyncedLyrics);
            if (_lyricLines.Count == 0 && !string.IsNullOrWhiteSpace(record?.PlainLyrics))
            {
                LyricText.Text = "Synced lyrics unavailable for this track.";
            }

            UpdateLyricsTimer();
        });
    }

    private const int MediaTabIndex = 2;
    private const int FocusTabIndex = 4;

    private void UpdateLyricsTimer()
    {
        var shouldRun = _hover.IsExpanded && Tabs.SelectedIndex == MediaTabIndex && _playback.IsPlaying && _lyricLines.Count > 0 && !_messages.IsLocked;
        if (shouldRun && !_lyricsTimer.IsRunning) _lyricsTimer.Start();
        else if (!shouldRun && _lyricsTimer.IsRunning) _lyricsTimer.Stop();
        if (shouldRun) UpdateLyricLine();
    }

    private void UpdateLyricLine()
    {
        if (LrcParser.ActiveLineIndex(_lyricLines, _playback.PositionAt(DateTimeOffset.Now)) is { } idx)
        {
            LyricText.Text = _lyricLines[idx].Text;
        }
    }

    private async void PlayPause_Click(object sender, RoutedEventArgs e) => await _media.TogglePlayPauseAsync();
    private async void Next_Click(object sender, RoutedEventArgs e) => await _media.NextAsync();
    private async void Previous_Click(object sender, RoutedEventArgs e) => await _media.PreviousAsync();

    private bool _updatingVolume;

    private void UpdateVolume(VolumeSnapshot v)
    {
        VolumeRow.Visibility = Visibility.Visible;
        _updatingVolume = true;
        VolumeSlider.Value = v.Percent;
        _updatingVolume = false;
        MuteButton.Content = v.IsMuted || v.Percent == 0 ? "🔇" : "🔊";
    }

    private void Volume_ValueChanged(object sender, Microsoft.UI.Xaml.Controls.Primitives.RangeBaseValueChangedEventArgs e)
    {
        if (!_updatingVolume) _audio.SetPercent((int)e.NewValue);
    }

    private void Mute_Click(object sender, RoutedEventArgs e) => _audio.ToggleMute();

    // MARK: - Small UI helpers

    private static Border Card(UIElement child) => new()
    {
        CornerRadius = new CornerRadius(10),
        Padding = new Thickness(10, 6, 10, 6),
        Background = (Brush)Application.Current.Resources["LumiCard"],
        Child = child,
    };

    private static TextBlock Line(string text, bool primary = true, double size = 12, bool bold = false) => new()
    {
        Text = text,
        FontSize = size,
        TextWrapping = TextWrapping.Wrap,
        FontWeight = bold ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal,
        Foreground = (Brush)Application.Current.Resources[primary ? "LumiPrimaryText" : "LumiSecondaryText"],
    };

    private static StackPanel Stack(params UIElement[] children)
    {
        var panel = new StackPanel { Spacing = 2 };
        foreach (var c in children) panel.Children.Add(c);
        return panel;
    }
}

/// <summary>Sparse one-shot scheduler for the idle eye animator: one DispatcherQueueTimer per burst, never repeating.</summary>
internal sealed class DispatcherOneShotScheduler(DispatcherQueue queue) : IOneShotScheduler
{
    public IDisposable Schedule(TimeSpan delay, Action callback)
    {
        var timer = queue.CreateTimer();
        timer.IsRepeating = false;
        timer.Interval = delay;
        timer.Tick += (t, _) =>
        {
            t.Stop();
            callback();
        };
        timer.Start();
        return new Stopper(timer);
    }

    private sealed class Stopper(DispatcherQueueTimer timer) : IDisposable
    {
        public void Dispose() => timer.Stop();
    }
}
