using System.Diagnostics;
using LumiLite.App.Interop;
using LumiLite.App.Services;
using LumiLite.Core.Campus;
using LumiLite.Core.Geometry;
using LumiLite.Core.Interaction;
using LumiLite.Core.Mascot;
using LumiLite.Core.Media;
using LumiLite.Core.Social;
using LumiLite.Core.Weather;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Graphics;

namespace LumiLite.App;

/// <summary>
/// Borderless, always-on-top, non-taskbar floating pill. Geometry, docking, hover intent and
/// deadline rules all come from <c>LumiLite.Core</c>; this class only wires Win32/WinUI events.
/// </summary>
public sealed partial class PillWindow : Window
{
    private static readonly HttpClient Http = CreateHttpClient();

    private readonly IntPtr _hwnd;
    private readonly HoverIntentController _hover = new();
    private readonly PointerInteractionTracker _pointer = new();
    private readonly DispatcherQueueTimer _hoverTimer;
    private readonly DispatcherQueueTimer _clockTimer;
    private readonly DispatcherQueueTimer _lyricsTimer;

    private readonly MediaSessionService _media = new();
    private readonly PowerService _power = new();
    private readonly LrcLibClient _lyrics = new(Http);
    private readonly PlaybackClock _playback = new();
    private readonly SeeLumiAuthClient _auth;
    private readonly AuthenticatedExecutor _executor;
    private readonly SeeLumiSocialClient _social;

    private AppSettings _settings = LocalStorage.LoadSettings();
    private LocalStudyLedger _ledger = LocalStorage.LoadLedger();
    private IReadOnlyList<AcademicDeadline> _deadlines = [];
    private IReadOnlyList<LyricLine> _lyricLines = [];
    private string _lyricsTrackKey = string.Empty;
    private int _lyricsRequest;
    private DateTimeOffset _weatherFetchedAt = DateTimeOffset.MinValue;
    private PointInt32 _dragWindowStart;
    private (int X, int Y) _dragCursorStart;
    private bool _initializing = true;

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
        NativeMethods.MakeToolWindow(_hwnd);
        NativeMethods.DisableDwmChrome(_hwnd);
        SystemBackdrop = new DesktopAcrylicBackdrop();

        var config = new SeeLumiApiConfig();
        _auth = new SeeLumiAuthClient(Http, new DpapiSessionStore(), config);
        _executor = new AuthenticatedExecutor(_auth);
        _social = new SeeLumiSocialClient(Http, config);
        _executor.SignedOut += () => DispatcherQueue.TryEnqueue(() =>
        {
            SocialStatus.Text = "Your SeeLumi session expired. Please sign in again.";
            UpdateSocialUi();
        });

        _hoverTimer = DispatcherQueue.CreateTimer();
        _hoverTimer.IsRepeating = false;
        _hoverTimer.Tick += (_, _) => ApplyHoverIntent(_hover.Evaluate(DateTimeOffset.Now));

        _clockTimer = DispatcherQueue.CreateTimer();
        _clockTimer.IsRepeating = false;
        _clockTimer.Tick += (_, _) => UpdateClock();

        _lyricsTimer = DispatcherQueue.CreateTimer();
        _lyricsTimer.Interval = TimeSpan.FromMilliseconds(250);
        _lyricsTimer.IsRepeating = true;
        _lyricsTimer.Tick += (_, _) => UpdateLyricLine();

        Activated += OnActivated;
        InitializeControls();
        ApplyAppearance();
        UpdateClock();
        UpdateDeadlineUi();
        UpdateSocialUi();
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

    // MARK: - Layout & docking

    private PresentationMode Mode => _hover.IsExpanded ? PresentationMode.Expanded : PresentationMode.Idle;

    private void ApplyLayout()
    {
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

        PillContent.Visibility = _hover.IsExpanded ? Visibility.Collapsed : Visibility.Visible;
        ExpandedContent.Visibility = _hover.IsExpanded ? Visibility.Visible : Visibility.Collapsed;
        UpdateLyricsTimer();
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
        SelectDockItem();
        ApplyLayout();
    }

    // MARK: - Hover intent (event-driven, single one-shot timer)

    private void Root_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        if (_pointer.IsDragging) return;
        _hover.PointerEntered(DateTimeOffset.Now);
        ScheduleHoverTimer();
    }

    private void Root_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        if (_pointer.IsDragging || IsEditingText()) return;
        _hover.PointerExited(DateTimeOffset.Now);
        ScheduleHoverTimer();
    }

    private void ScheduleHoverTimer()
    {
        _hoverTimer.Stop();
        if (_hover.NextDeadline is { } deadline)
        {
            var wait = deadline - DateTimeOffset.Now;
            _hoverTimer.Interval = wait > TimeSpan.Zero ? wait + TimeSpan.FromMilliseconds(10) : TimeSpan.FromMilliseconds(1);
            _hoverTimer.Start();
        }
    }

    private void ApplyHoverIntent(HoverIntent intent)
    {
        if (intent == HoverIntent.None) return;
        ApplyLayout();
        if (intent == HoverIntent.Expand)
        {
            _ = RefreshWeatherIfStaleAsync();
        }
    }

    private void OnActivated(object sender, WindowActivatedEventArgs args)
    {
        if (args.WindowActivationState == WindowActivationState.Deactivated && !IsEditingText())
        {
            ApplyHoverIntent(_hover.ForceCollapse());
        }
    }

    private bool IsEditingText() =>
        Root.XamlRoot is { } root && FocusManager.GetFocusedElement(root) is TextBox or PasswordBox;

    private void Collapse_Click(object sender, RoutedEventArgs e) => ApplyHoverIntent(_hover.ForceCollapse());

    // MARK: - Services

    private async Task StartServicesAsync()
    {
        _power.Changed += snapshot => DispatcherQueue.TryEnqueue(() => UpdateBattery(snapshot));
        _power.Start();
        UpdateBattery(_power.Current);

        _media.Changed += np => DispatcherQueue.TryEnqueue(() => OnNowPlaying(np));
        await _media.StartAsync();

        if (SecretStore.Load(MoodleSecretName) is not null)
        {
            await SyncDeadlinesAsync();
        }
    }

    private void UpdateClock()
    {
        var now = DateTime.Now;
        ClockText.Text = now.ToString("HH:mm");
        UpdateDeadlineUi();
        _clockTimer.Interval = TimeSpan.FromSeconds(60 - now.Second) + TimeSpan.FromMilliseconds(50);
        _clockTimer.Start();
    }

    private void UpdateBattery(BatterySnapshot b)
    {
        BatteryText.Text = b.HasBattery
            ? $"Battery {b.Percent}%{(b.IsCharging ? " · charging" : b.IsLow ? " · low" : string.Empty)}"
            : string.Empty;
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

    private void UpdateLyricsTimer()
    {
        var shouldRun = _hover.IsExpanded && Tabs.SelectedIndex == 1 && _playback.IsPlaying && _lyricLines.Count > 0;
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

    private void Tabs_SelectionChanged(object sender, SelectionChangedEventArgs e) => UpdateLyricsTimer();

    // MARK: - Deadlines, mascot & pill text

    private DeadlineAlertState CurrentDeadline => DeadlineAggregator.MostUrgent(_deadlines, DateTimeOffset.Now);

    private void UpdateDeadlineUi()
    {
        var state = CurrentDeadline;
        var lang = AppLanguage.En;
        DeadlineHeadline.Text = state.Deadline is { } d
            ? $"{d.Title} · {FormatRemaining(state.Remaining)} — {state.Tier.EffectiveMood(_settings.LumiCalm).Tagline(lang)}"
            : _deadlines.Count == 0 ? "No LMS connected yet — add one in Academic." : DeadlineUrgencyTier.AllClear.Tagline(lang);

        DeadlineList.ItemsSource = _deadlines
            .Where(x => !x.IsSubmitted && x.DueAt > DateTimeOffset.Now)
            .Take(6)
            .Select(x => $"{x.DueAt.LocalDateTime:ddd HH:mm}  {x.Title} · {x.CourseName}")
            .ToList();

        HeaderSubtitle.Text = state.Deadline is null ? DateTime.Now.ToString("dddd, d MMMM") : state.Tier.Tagline(lang);
        UpdatePillText(_media.Current);
    }

    private void UpdatePillText(NowPlaying? np)
    {
        var state = CurrentDeadline;
        if (state.Deadline is { } d && DeadlineUrgency.IsPillTakeoverActive(state.Remaining))
        {
            PillText.Text = $"{d.Title} · {FormatRemaining(state.Remaining)}";
            PillText.Foreground = new SolidColorBrush(ToColor(DeadlineUrgency.DangerTintHex));
            return;
        }

        PillText.Foreground = new SolidColorBrush(Colors.White);
        PillText.Text = np is { IsPlaying: true } ? $"♪ {np.Title}" : "Lumi";
    }

    private static string FormatRemaining(TimeSpan remaining)
    {
        if (remaining <= TimeSpan.Zero) return "overdue";
        if (remaining.TotalHours < 1) return $"{Math.Max(1, (int)remaining.TotalMinutes)}m left";
        if (remaining.TotalHours < 48) return $"{(int)remaining.TotalHours}h {remaining.Minutes}m left";
        return $"{(int)remaining.TotalDays}d left";
    }

    private void ApplyAppearance()
    {
        var preset = MascotPreset.Find(_settings.MascotPreset) ?? MascotPreset.Default;
        var bands = MascotPalette.BodyBands(preset.BodyHex);
        MascotOrb.Fill = OrbBrush(bands);
        MascotOrbLarge.Fill = OrbBrush(bands);
    }

    private static LinearGradientBrush OrbBrush(IReadOnlyList<string> bands)
    {
        var brush = new LinearGradientBrush { StartPoint = new Windows.Foundation.Point(0.5, 0), EndPoint = new Windows.Foundation.Point(0.5, 1) };
        for (var i = 0; i < bands.Count; i++)
        {
            brush.GradientStops.Add(new GradientStop { Color = ToColor(bands[i]), Offset = i / (double)(bands.Count - 1) });
        }

        return brush;
    }

    private static Windows.UI.Color ToColor(string hex)
    {
        var c = Rgb.Parse(hex);
        return ColorHelper.FromArgb(255, c.R, c.G, c.B);
    }

    // MARK: - Weather (Open-Meteo six-model ensemble)

    private static (double Lat, double Lon) CampusCoordinates(CampusKind campus) => campus switch
    {
        CampusKind.UGM => (-7.7713, 110.3776),
        CampusKind.ITB => (-6.8915, 107.6107),
        _ => (-6.3628, 106.8269),
    };

    private async Task RefreshWeatherIfStaleAsync(bool force = false)
    {
        if (!force && DateTimeOffset.Now - _weatherFetchedAt < WeatherEndpoints.CacheLifetime) return;
        _weatherFetchedAt = DateTimeOffset.Now;
        try
        {
            var (lat, lon) = CampusCoordinates(_settings.Campus);
            var json = await Http.GetStringAsync(WeatherEndpoints.OpenMeteoEnsemble(lat, lon));
            var now = DateTimeOffset.Now;
            var merged = RainEnsembleEngine.Merge(OpenMeteoParser.ParseMinutely(json).Where(s => s.Time >= now.AddMinutes(-15)), []);
            var alert = RainEnsembleEngine.BuildAlert(RainEnsembleEngine.DetectRainWindows(merged), now);
            var hour = OpenMeteoParser.ParseHourly(json).OrderBy(h => Math.Abs((h.Time - now).TotalMinutes)).FirstOrDefault();
            RainHeadline.Text = hour is null ? alert.Headline : $"{hour.TemperatureC:0}°C now · {alert.Headline}";
            UmbrellaText.Text = alert.UmbrellaClassPrompt ?? string.Empty;
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
        {
            RainHeadline.Text = "Weather unavailable (offline?).";
            _weatherFetchedAt = DateTimeOffset.MinValue;
        }
    }

    private async void Refresh_Click(object sender, RoutedEventArgs e)
    {
        await RefreshWeatherIfStaleAsync(force: true);
        await SyncDeadlinesAsync();
    }

    // MARK: - Academic (Moodle Security Key path)

    private string MoodleSecretName => $"moodle-{_settings.Campus.ToString().ToLowerInvariant()}";

    private Uri? MoodleSite => _settings.Campus switch
    {
        CampusKind.UI => MoodleRest.Scele,
        CampusKind.UGM => MoodleRest.Elok,
        _ => null,
    };

    private async void SaveMoodleKey_Click(object sender, RoutedEventArgs e)
    {
        var key = MoodleKeyBox.Password.Trim();
        if (key.Length == 0)
        {
            AcademicStatus.Text = "Paste your Moodle Security Key first.";
            return;
        }

        SecretStore.Save(MoodleSecretName, key);
        MoodleKeyBox.Password = string.Empty;
        await SyncDeadlinesAsync();
    }

    private void ForgetMoodleKey_Click(object sender, RoutedEventArgs e)
    {
        SecretStore.Delete(MoodleSecretName);
        _deadlines = [];
        AcademicStatus.Text = "Security key removed from this PC.";
        UpdateDeadlineUi();
    }

    private async Task SyncDeadlinesAsync()
    {
        if (MoodleSite is not { } site)
        {
            AcademicStatus.Text = "Edunex/SIX sign-in for ITB is not available on Windows yet; deadlines from UI and UGM work now.";
            return;
        }

        var token = SecretStore.Load(MoodleSecretName);
        if (token is null)
        {
            AcademicStatus.Text = $"Open {MoodleRest.ManageTokenUri(site)} and paste the Moodle mobile web service key.";
            return;
        }

        try
        {
            AcademicStatus.Text = "Syncing…";
            var client = new MoodleClient(Http, site);
            var (_, name) = await client.GetSiteInfoAsync(token);
            _deadlines = await client.GetUpcomingDeadlinesAsync(token, DateTimeOffset.Now);
            AcademicStatus.Text = $"Connected as {name} · {_deadlines.Count} upcoming items · {DateTime.Now:HH:mm}";
        }
        catch (MoodleException ex)
        {
            if (ex.IsInvalidToken) SecretStore.Delete(MoodleSecretName);
            AcademicStatus.Text = ex.IsInvalidToken ? "That security key was rejected. Generate a new one and paste it again." : ex.Message;
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException)
        {
            AcademicStatus.Text = "Campus server unreachable. Showing the last synced deadlines.";
        }

        UpdateDeadlineUi();
    }

    // MARK: - SeeLumi Social

    private void UpdateSocialUi()
    {
        var session = _auth.LoadStoredSession();
        SignedOutPanel.Visibility = session is null ? Visibility.Visible : Visibility.Collapsed;
        SignedInPanel.Visibility = session is null ? Visibility.Collapsed : Visibility.Visible;
        AccountText.Text = session is null ? string.Empty : $"Signed in as {session.Email ?? session.UserId}";
        ShareStudyToggle.IsOn = _settings.ShareStudy;

        var today = DateOnly.FromDateTime(DateTime.Now);
        StudyText.Text = $"Today: {_ledger.MinutesOn(today)} min · Streak: {StudyLeaderboardCalculator.CurrentStreak(_ledger.MinutesByDay(), today)} days";
    }

    private async void SignIn_Click(object sender, RoutedEventArgs e) =>
        await RunSocialAsync(async () => await _auth.SignInWithPasswordAsync(EmailBox.Text, SocialPasswordBox.Password), "Signed in to SeeLumi.");

    private async void SignUp_Click(object sender, RoutedEventArgs e) =>
        await RunSocialAsync(async () =>
        {
            var (outcome, _) = await _auth.SignUpAsync(EmailBox.Text, SocialPasswordBox.Password);
            if (outcome == SignUpOutcome.ConfirmationRequired)
            {
                SocialStatus.Text = "Check your inbox to confirm your email, then sign in.";
            }
        }, null);

    private async void Google_Click(object sender, RoutedEventArgs e) =>
        await RunSocialAsync(async () => await _auth.SignInWithGoogleAsync(uri =>
            Process.Start(new ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true })), "Signed in with Google.");

    private async void SignOut_Click(object sender, RoutedEventArgs e) =>
        await RunSocialAsync(async () => await _auth.SignOutAsync(s => _social.MarkOfflineAsync(s)), "Signed out. Local study tracking stays on this PC.");

    private void ShareStudy_Toggled(object sender, RoutedEventArgs e)
    {
        if (_initializing) return;
        _settings = _settings with { ShareStudy = ShareStudyToggle.IsOn };
        LocalStorage.SaveSettings(_settings);
    }

    private async void LogFocus_Click(object sender, RoutedEventArgs e)
    {
        var started = DateTimeOffset.Now.AddMinutes(-25);
        var today = DateOnly.FromDateTime(DateTime.Now);
        _ledger.Add(today, "Focus", 25);
        LocalStorage.SaveLedger(_ledger);
        UpdateSocialUi();

        if (_auth.LoadStoredSession() is null || !_settings.ShareStudy) return;
        var subjects = _ledger.Days[StudyDayKey.For(today)];
        await RunSocialAsync(async () =>
        {
            await _executor.RunAsync(s => _social.UpsertStudyDayAsync(s, today, _ledger.MinutesOn(today), subjects, shareStudy: true));
            await _executor.RunAsync(s => _social.InsertStudySessionAsync(s, "Focus", started, 25, null));
        }, "Study time synced to SeeLumi.");
    }

    private async Task RunSocialAsync(Func<Task> action, string? success)
    {
        try
        {
            SocialStatus.Text = "Working…";
            await action();
            if (success is not null) SocialStatus.Text = success;
            SocialPasswordBox.Password = string.Empty;
        }
        catch (SocialException ex)
        {
            SocialStatus.Text = ex.ShouldFallbackToLocalOnly
                ? $"Local Study Tracking Only: {ex.Message}"
                : ex.Message;
        }

        UpdateSocialUi();
    }

    // MARK: - Settings

    private void InitializeControls()
    {
        foreach (var preset in MascotPreset.All)
        {
            PresetBox.Items.Add(preset.Name);
        }

        PresetBox.SelectedItem = (MascotPreset.Find(_settings.MascotPreset) ?? MascotPreset.Default).Name;
        CalmToggle.IsOn = _settings.LumiCalm;
        CampusBox.SelectedIndex = (int)_settings.Campus;
        SelectDockItem();
    }

    private void SelectDockItem()
    {
        var wasInitializing = _initializing;
        _initializing = true;
        DockBox.SelectedIndex = (int)_settings.DockEdge;
        _initializing = wasInitializing;
    }

    private void DockBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializing || DockBox.SelectedItem is not ComboBoxItem { Tag: string tag } || !Enum.TryParse<DockEdge>(tag, out var edge)) return;
        _settings = _settings with { DockEdge = edge, DockOffset = 0 };
        LocalStorage.SaveSettings(_settings);
        ApplyLayout();
    }

    private void PresetBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializing || PresetBox.SelectedItem is not string name) return;
        _settings = _settings with { MascotPreset = name };
        LocalStorage.SaveSettings(_settings);
        ApplyAppearance();
    }

    private void Calm_Toggled(object sender, RoutedEventArgs e)
    {
        if (_initializing) return;
        _settings = _settings with { LumiCalm = CalmToggle.IsOn };
        LocalStorage.SaveSettings(_settings);
        UpdateDeadlineUi();
    }

    private async void CampusBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializing || CampusBox.SelectedItem is not ComboBoxItem { Tag: string tag } || !Enum.TryParse<CampusKind>(tag, out var campus)) return;
        _settings = _settings with { Campus = campus };
        LocalStorage.SaveSettings(_settings);
        _deadlines = [];
        _weatherFetchedAt = DateTimeOffset.MinValue;
        await SyncDeadlinesAsync();
    }

    private void Quit_Click(object sender, RoutedEventArgs e)
    {
        _media.Dispose();
        Application.Current.Exit();
    }
}
