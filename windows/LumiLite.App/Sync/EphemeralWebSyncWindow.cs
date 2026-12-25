using System.Text.Json;
using LumiLite.App.Interop;
using LumiLite.Core.Campus;
using LumiLite.Core.Mascot;
using LumiLite.Core.Schedule;
using LumiLite.Core.Security;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace LumiLite.App.Sync;

/// <summary>What one 1-door campus sync produced. Tokens stay in memory until the caller stores them with DPAPI.</summary>
public sealed class CampusSyncCapture
{
    public List<ClassSession> Sessions { get; } = [];
    public List<AcademicDeadline> Deadlines { get; } = [];
    public Dictionary<SyncStepId, string> StepErrors { get; } = [];
    public List<SyncStepId> CompletedSteps { get; } = [];
    public string? SemesterLabel { get; set; }
    public string? EdunexToken { get; set; }
    public bool ScheduleSynced { get; set; }
    public bool UsedMoodleDomFallback { get; set; }
}

/// <summary>
/// One WebView2 window per sync, with a brand-new user-data folder under %TEMP% plus an InPrivate profile.
/// The user signs in once (SSO, captcha, OTP all happen on the official pages); every step of the plan runs
/// in the same session, and the folder is deleted on every exit path: success, failure, timeout, or the user
/// closing the window. Only HTTPS navigations to the plan's allowlisted hosts are permitted.
/// </summary>
public sealed class EphemeralWebSyncWindow
{
    public const string FolderPrefix = "LumiLite-sync-";

    private readonly CampusSyncPlan _plan;
    private readonly Window _window;
    private readonly WebView2 _webView = new();
    private readonly TextBlock _status = new() { TextWrapping = TextWrapping.Wrap, FontSize = 13 };
    private readonly List<(Func<SyncMessage, bool> Match, TaskCompletionSource<SyncMessage> Tcs)> _waiters = [];
    private readonly List<string> _scriptIds = [];
    private readonly CancellationTokenSource _closed = new();
    private readonly CampusSyncCapture _capture = new();
    private readonly string _userDataFolder = Path.Combine(Path.GetTempPath(), FolderPrefix + Guid.NewGuid().ToString("N"));
    private CoreWebView2Environment? _environment;
    private SyncStep? _step;
    private Func<Uri, Task>? _onPageLoaded;
    private bool _windowClosed;
    private bool _awaitingFirstPage;

    private EphemeralWebSyncWindow(CampusSyncPlan plan)
    {
        _plan = plan;
        var cancel = new Button { Content = "Cancel", HorizontalAlignment = HorizontalAlignment.Right };
        cancel.Click += (_, _) => _closed.Cancel();
        var header = new Grid { Padding = new Thickness(14, 10, 14, 10), ColumnSpacing = 12 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.Children.Add(_status);
        Grid.SetColumn(cancel, 1);
        header.Children.Add(cancel);
        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.Children.Add(header);
        Grid.SetRow(_webView, 1);
        root.Children.Add(_webView);
        _window = new Window { Title = $"{plan.WindowTitle} · Lumi Lite", Content = root };
        var iconPath = Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico");
        if (File.Exists(iconPath)) _window.AppWindow.SetIcon(iconPath);
        FitToScreen(_window);
        _window.Closed += (_, _) =>
        {
            _windowClosed = true;
            _closed.Cancel();
        };
    }

    /// <summary>1000 x 780 at the display's scale, centred and never larger than the work area, so Cancel and the login form stay on screen.</summary>
    private static void FitToScreen(Window window)
    {
        var scale = NativeMethods.DpiScale(WinRT.Interop.WindowNative.GetWindowHandle(window));
        var area = DisplayArea.GetFromWindowId(window.AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
        var width = Math.Min((int)(1000 * scale), area.Width);
        var height = Math.Min((int)(780 * scale), area.Height);
        window.AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(area.X + (area.Width - width) / 2, area.Y + (area.Height - height) / 2, width, height));
    }

    /// <summary>Deletes sync folders left behind if the app was killed mid-sync (called once at startup).</summary>
    public static void PurgeStaleFolders()
    {
        try
        {
            foreach (var dir in Directory.EnumerateDirectories(Path.GetTempPath(), FolderPrefix + "*"))
            {
                TryDelete(dir);
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // Temp folder not readable; nothing to purge.
        }
    }

    public static async Task<CampusSyncCapture> RunAsync(CampusSyncPlan plan, Action<string> progress, CancellationToken ct = default)
    {
        var sync = new EphemeralWebSyncWindow(plan);
        using var externalCancel = ct.Register(() => sync._closed.Cancel());
        try
        {
            await sync.RunCoreAsync(progress);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested && sync._capture.CompletedSteps.Count > 0)
        {
            // Closing the window after some services finished keeps what was already read.
            foreach (var step in plan.Steps.Where(s => !sync._capture.CompletedSteps.Contains(s.Id)))
            {
                sync._capture.StepErrors.TryAdd(step.Id, $"{step.DisplayName}: window closed before this finished.");
            }
        }
        finally
        {
            await sync.TeardownAsync();
        }

        return sync._capture;
    }

    private async Task RunCoreAsync(Action<string> progress)
    {
        _closed.Token.ThrowIfCancellationRequested();
        _window.Activate();
        SetStatus($"Sign in once. Lumi will sync {_plan.ServiceSummary} in this window, then close it and erase its data.");
        Directory.CreateDirectory(_userDataFolder);
        try
        {
            _environment = await CoreWebView2Environment.CreateWithOptionsAsync(null, _userDataFolder, new CoreWebView2EnvironmentOptions());
            _closed.Token.ThrowIfCancellationRequested();
            if (_windowClosed) throw new OperationCanceledException(_closed.Token);

            var controllerOptions = _environment.CreateCoreWebView2ControllerOptions();
            controllerOptions.IsInPrivateModeEnabled = true;
            controllerOptions.ProfileName = "lumi-sync";
            await _webView.EnsureCoreWebView2Async(_environment, controllerOptions);
        }
        catch (Exception ex) when ((_windowClosed || _closed.IsCancellationRequested) && ex is InvalidOperationException or ObjectDisposedException or System.Runtime.InteropServices.COMException)
        {
            throw new OperationCanceledException(_closed.Token);
        }
        catch (Exception ex) when (IsWebView2RuntimeMissing(ex))
        {
            throw new InvalidOperationException(
                "Microsoft Edge WebView2 Runtime is required for campus sign-in. Install it from https://developer.microsoft.com/microsoft-edge/webview2/ and try again.",
                ex);
        }

        _closed.Token.ThrowIfCancellationRequested();
        if (_windowClosed || _webView.CoreWebView2 is null) throw new OperationCanceledException(_closed.Token);
        var core = _webView.CoreWebView2;
        core.Settings.AreDevToolsEnabled = false;
        core.Settings.AreDefaultContextMenusEnabled = false;
        core.Settings.AreHostObjectsAllowed = false;
        core.Settings.IsPasswordAutosaveEnabled = false;
        core.Settings.IsGeneralAutofillEnabled = false;
        core.Settings.IsStatusBarEnabled = false;
        core.Settings.IsWebMessageEnabled = true;
        core.NavigationStarting += OnNavigationStarting;
        core.FrameNavigationStarting += OnFrameNavigationStarting;
        core.NewWindowRequested += OnNewWindowRequested;
        core.DownloadStarting += (_, e) => e.Cancel = true;
        core.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
        core.WebMessageReceived += OnWebMessageReceived;
        core.NavigationCompleted += OnNavigationCompleted;

        var deadline = DateTimeOffset.Now + _plan.TotalTimeout;
        foreach (var step in _plan.Steps)
        {
            _closed.Token.ThrowIfCancellationRequested();
            var budget = deadline - DateTimeOffset.Now;
            if (budget <= TimeSpan.Zero)
            {
                _capture.StepErrors[step.Id] = "Timed out before this step could start.";
                break;
            }

            progress($"Syncing {step.DisplayName}…");
            using var stepCts = CancellationTokenSource.CreateLinkedTokenSource(_closed.Token);
            stepCts.CancelAfter(budget < step.Timeout ? budget : step.Timeout);
            try
            {
                await RunStepAsync(step, stepCts.Token);
                _capture.CompletedSteps.Add(step.Id);
            }
            catch (OperationCanceledException) when (!_closed.IsCancellationRequested)
            {
                _capture.StepErrors[step.Id] = $"{step.DisplayName} timed out. Finish sign-in faster or try Sync Now again.";
            }
            catch (Exception ex) when (ex is JsonException or FormatException or EdunexException or InvalidOperationException or System.Runtime.InteropServices.COMException)
            {
                _capture.StepErrors[step.Id] = $"{step.DisplayName}: {ex.Message}";
            }
            finally
            {
                ClearStepScripts();
                _onPageLoaded = null;
                _step = null;
            }
        }
    }

    private async Task RunStepAsync(SyncStep step, CancellationToken ct)
    {
        var core = _webView.CoreWebView2;
        _step = step;
        _awaitingFirstPage = true;
        SetStatus($"Opening {step.DisplayName}… Campus pages can take up to a minute on a slow connection.");
        foreach (var js in step.DocumentScripts)
        {
            _scriptIds.Add(await core.AddScriptToExecuteOnDocumentCreatedAsync(js));
        }

        switch (step.Kind)
        {
            case SyncStepKind.InterceptPayloads:
                await RunInterceptStepAsync(step, ct);
                break;
            case SyncStepKind.MoodleDashboard:
                await RunMoodleStepAsync(step, ct);
                break;
            case SyncStepKind.SimasterSchedule:
                await RunSimasterStepAsync(ct);
                break;
            case SyncStepKind.SixReadOnly:
                await RunSixStepAsync(ct);
                break;
            case SyncStepKind.LocalStorageToken:
                await RunEdunexTokenStepAsync(step, ct);
                break;
        }
    }

    private async Task RunInterceptStepAsync(SyncStep step, CancellationToken ct)
    {
        var payloads = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var required = step.RequiredPayloadKeys;
        var waitAll = WaitForAsync(m =>
        {
            if (m.Kind != "intercept") return false;
            payloads[m.Key] = m.Body;
            return required.All(r => payloads.Keys.Any(k => k.Contains(r, StringComparison.OrdinalIgnoreCase)));
        }, ct);
        _webView.CoreWebView2.Navigate(step.StartUri.AbsoluteUri);
        await waitAll;

        if (step.Id == SyncStepId.SlcmSchedule)
        {
            // Give the optional classes payload a moment to arrive; it only enriches class labels.
            if (!payloads.Keys.Any(k => k.Contains("classes", StringComparison.OrdinalIgnoreCase)))
            {
                try
                {
                    await WaitForAsync(m => m.Kind == "intercept" && m.Key.Contains("classes", StringComparison.OrdinalIgnoreCase), ct).WaitAsync(TimeSpan.FromSeconds(2), ct);
                }
                catch (TimeoutException)
                {
                    // Schedule alone is enough.
                }
            }

            var schedule = payloads.First(p => p.Key.Contains("schedule", StringComparison.OrdinalIgnoreCase)).Value;
            var classes = payloads.FirstOrDefault(p => p.Key.Contains("classes", StringComparison.OrdinalIgnoreCase)).Value;
            _capture.Sessions.AddRange(SlcmParser.Parse(schedule, classes));
            _capture.ScheduleSynced = true;
        }
        else if (step.Id == SyncStepId.TeamsLms)
        {
            foreach (var body in payloads.Where(p => p.Key.Contains("assignments", StringComparison.OrdinalIgnoreCase)).Select(p => p.Value))
            {
                _capture.Deadlines.AddRange(TeamsAssignmentsParser.Parse(body, DateTimeOffset.Now));
            }
        }
    }

    private async Task RunMoodleStepAsync(SyncStep step, CancellationToken ct)
    {
        string? html = null;
        var ajax = WaitForAsync(m =>
        {
            if (m.Kind == "html" && m.Key == "/my") html = m.Body;
            return m.Kind == "intercept" && m.Key == SyncScripts.MoodleAjaxPayloadKey;
        }, ct);
        _webView.CoreWebView2.Navigate(step.StartUri.AbsoluteUri);
        var message = await ajax;
        var source = step.Id switch
        {
            SyncStepId.ElokLms => MoodleSource.Elok,
            SyncStepId.Emas3Lms => MoodleSource.Emas3,
            _ => MoodleSource.Scele,
        };
        var (deadlines, usedDom) = MoodleDashboard.ParseCapture([message.Body], html, source.DeadlineSource, source.Site, DateTimeOffset.Now);
        _capture.Deadlines.AddRange(deadlines);
        _capture.UsedMoodleDomFallback |= usedDom;
    }

    private async Task RunSimasterStepAsync(CancellationToken ct)
    {
        var done = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var notFoundRedirects = 0;
        var contentRequested = false;
        using var reg = ct.Register(() => done.TrySetCanceled(ct));

        var contentWaiter = WaitForAsync(m =>
            ((m.Kind == "intercept" && m.Key.Contains("mhs_jadwal_kuliah/content", StringComparison.OrdinalIgnoreCase)) ||
             (m.Kind == "html" && m.Key == SimasterPage.ScheduleContentPath)) &&
            !SimasterPage.HasLoginOrVerificationChallenge(SimasterPage.ScheduleContentPath, m.Body) &&
            !SimasterPage.IsNotFoundPage(string.Empty, m.Body), ct);
        _ = contentWaiter.ContinueWith(t =>
        {
            if (t.IsCompletedSuccessfully)
            {
                try
                {
                    ApplySimaster(t.Result.Body);
                    done.TrySetResult(true);
                }
                catch (Exception ex)
                {
                    done.TrySetException(ex);
                }
            }
        }, TaskScheduler.FromCurrentSynchronizationContext());

        _onPageLoaded = async uri =>
        {
            var (title, html) = await SnapshotAsync();
            switch (SimasterPage.Classify(uri, title, html))
            {
                case SimasterAuthState.NotFound when notFoundRedirects < 2:
                    notFoundRedirects++;
                    _webView.CoreWebView2.Navigate(SimasterPage.Portal.AbsoluteUri);
                    break;
                case SimasterAuthState.AuthenticatedDashboard:
                    SetStatus("Signed in to SIMASTER. Opening your class schedule…");
                    _webView.CoreWebView2.Navigate(SimasterPage.SchedulePage.AbsoluteUri);
                    break;
                case SimasterAuthState.AuthenticatedSchedulePage:
                    if (!contentRequested)
                    {
                        contentRequested = true;
                        await _webView.CoreWebView2.ExecuteScriptAsync(SyncScripts.ReadOnlyGet(SimasterPage.ScheduleContentPath, SimasterPage.ScheduleContentPath, ["simaster.ugm.ac.id"]));
                    }
                    else
                    {
                        // Content partial was empty: parse the rendered page (0 classes still counts as synced).
                        ApplySimaster(html);
                        done.TrySetResult(true);
                    }

                    break;
                default:
                    SetStatus("SIMASTER: finish UGM SSO, captcha or the number verification. Lumi waits for your dashboard.");
                    break;
            }
        };

        _webView.CoreWebView2.Navigate(SimasterPage.Portal.AbsoluteUri);
        await done.Task;
    }

    private void ApplySimaster(string html)
    {
        if (_capture.ScheduleSynced) return;
        var (sessions, diagnostics) = SimasterPage.ParseSchedule(html);
        _capture.Sessions.AddRange(sessions);
        _capture.SemesterLabel = diagnostics.SemesterLabel;
        _capture.ScheduleSynced = true;
    }

    private async Task RunSixStepAsync(CancellationToken ct)
    {
        var signedIn = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        using var reg = ct.Register(() => signedIn.TrySetCanceled(ct));
        _onPageLoaded = async uri =>
        {
            if (!HostAllowlist.IsHostAllowed(uri.Host, ["six.itb.ac.id"])) return;
            var (_, html) = await SnapshotAsync();
            if (SixReadOnlyGuard.IsSignedInLanding(uri, html)) signedIn.TrySetResult(true);
        };
        _webView.CoreWebView2.Navigate(SixParser.LoginMs365.AbsoluteUri);
        await signedIn.Task;
        _onPageLoaded = null;

        SetStatus("Signed in to SIX. Reading your timetable (read-only)…");
        var home = await SixGetAsync("/home", ct);
        var nim = SixParser.ParseNim(home);
        var status = await SixGetAsync($"/app/mahasiswa:{nim}/statusmhs", ct);
        var meta = SixParser.ParseStatus(status, nim);
        var timetable = await SixGetAsync(SixParser.TimetablePath(meta, DateTimeOffset.Now), ct);
        _capture.Sessions.AddRange(SixParser.ParseTimetable(timetable));
        _capture.ScheduleSynced = true;
    }

    private async Task<string> SixGetAsync(string path, CancellationToken ct)
    {
        var uri = new Uri(SixParser.Base, path);
        if (SixReadOnlyGuard.IsPrivatePath(uri)) throw new InvalidOperationException("Blocked a private SIX page.");
        var reply = WaitForAsync(m => m.Kind == "html" && m.Key == path, ct);
        await _webView.CoreWebView2.ExecuteScriptAsync(SyncScripts.ReadOnlyGet(path, path, ["six.itb.ac.id"]));
        var message = await reply;
        if (string.IsNullOrEmpty(message.Body) || message.Url.Contains("/login", StringComparison.OrdinalIgnoreCase))
        {
            throw new InvalidOperationException("SIX session ended. Sign in again.");
        }

        await Task.Delay(SixReadOnlyGuard.MinimumRequestGap, ct);
        return message.Body;
    }

    private async Task RunEdunexTokenStepAsync(SyncStep step, CancellationToken ct)
    {
        var message = WaitForAsync(m => m.Kind == "localStorage" && m.Key == "auth" && Edunex.ExtractAccessToken(m.Body) is not null, ct);
        _webView.CoreWebView2.Navigate(step.StartUri.AbsoluteUri);
        _capture.EdunexToken = Edunex.ExtractAccessToken((await message).Body);
    }

    private async Task<(string Title, string Html)> SnapshotAsync()
    {
        try
        {
            var raw = await _webView.CoreWebView2.ExecuteScriptAsync(SyncScripts.PageSnapshot);
            var json = JsonSerializer.Deserialize<string>(raw);
            var parts = json is null ? null : JsonSerializer.Deserialize<string[]>(json);
            return parts is { Length: 2 } ? (parts[0], parts[1]) : (string.Empty, string.Empty);
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or ArgumentException)
        {
            return (string.Empty, string.Empty);
        }
    }

    // MARK: - Navigation & message guards

    private void OnNavigationStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs e)
    {
        var decision = HostAllowlist.Resolve(Uri.TryCreate(e.Uri, UriKind.Absolute, out var u) ? u : null, _plan.AllowedHosts, isMainFrame: true);
        if (decision.Kind == NavigationDecisionKind.Allow) return;
        e.Cancel = true;
        if (decision.Kind == NavigationDecisionKind.UpgradeToHttps && decision.UpgradedUri is { } upgraded)
        {
            sender.Navigate(upgraded.AbsoluteUri);
        }
        else
        {
            SetStatus($"Blocked a page outside the campus allowlist ({u?.Host ?? "unknown"}).");
        }
    }

    private void OnFrameNavigationStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs e)
    {
        var decision = HostAllowlist.Resolve(Uri.TryCreate(e.Uri, UriKind.Absolute, out var u) ? u : null, _plan.AllowedHosts, isMainFrame: false);
        if (decision.Kind != NavigationDecisionKind.Allow) e.Cancel = true;
    }

    private void OnNewWindowRequested(CoreWebView2 sender, CoreWebView2NewWindowRequestedEventArgs e)
    {
        e.Handled = true; // Never open popups; SSO pages that use window.open continue in this same view.
        if (Uri.TryCreate(e.Uri, UriKind.Absolute, out var u) && HostAllowlist.Resolve(u, _plan.AllowedHosts, true).Kind == NavigationDecisionKind.Allow)
        {
            sender.Navigate(u.AbsoluteUri);
        }
    }

    private void OnWebMessageReceived(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        // Messages are accepted only from a document on the current step's own hosts.
        if (_step is not { } step || !Uri.TryCreate(e.Source, UriKind.Absolute, out var source) || source.Scheme != Uri.UriSchemeHttps
            || !HostAllowlist.IsHostAllowed(source.Host, step.StepHosts))
        {
            return;
        }

        SyncMessage? message;
        try
        {
            message = JsonSerializer.Deserialize<SyncMessage>(e.WebMessageAsJson);
        }
        catch (JsonException)
        {
            return;
        }

        if (message is null) return;
        foreach (var waiter in _waiters.ToList())
        {
            if (waiter.Tcs.Task.IsCompleted)
            {
                _waiters.Remove(waiter);
                continue;
            }

            if (waiter.Match(message))
            {
                _waiters.Remove(waiter);
                waiter.Tcs.TrySetResult(message);
            }
        }
    }

    private async void OnNavigationCompleted(CoreWebView2 sender, CoreWebView2NavigationCompletedEventArgs e)
    {
        // OperationCanceled is a redirect replacing the page before it finished, which SSO does all the time.
        if (_step is { } step && e.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled)
        {
            // There is no address bar here, so name the site that is asking for the password.
            if (e.IsSuccess) SetStatus($"{step.Title} ({new Uri(sender.Source).Host}): complete any SSO, captcha or verification here. This window stays open until you are signed in.");
            else if (_awaitingFirstPage) SetStatus($"{step.DisplayName} did not load ({e.WebErrorStatus}). Check your connection, then press Cancel and Sync Now again.");
            _awaitingFirstPage = false;
        }

        if (_onPageLoaded is not { } handler || !e.IsSuccess || !Uri.TryCreate(sender.Source, UriKind.Absolute, out var uri)) return;
        try
        {
            await handler(uri);
        }
        catch (Exception ex) when (ex is InvalidOperationException or JsonException or OperationCanceledException or System.Runtime.InteropServices.COMException)
        {
            // WebView closed mid-navigation or the page vanished; the step timeout or user cancel handles it.
        }
    }

    private Task<SyncMessage> WaitForAsync(Func<SyncMessage, bool> match, CancellationToken ct)
    {
        var tcs = new TaskCompletionSource<SyncMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
        ct.Register(() => tcs.TrySetCanceled(ct));
        _waiters.Add((match, tcs));
        return tcs.Task;
    }

    private void ClearStepScripts()
    {
        foreach (var id in _scriptIds)
        {
            try
            {
                _webView.CoreWebView2?.RemoveScriptToExecuteOnDocumentCreated(id);
            }
            catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException)
            {
                // WebView already closed.
            }
        }

        _scriptIds.Clear();
        foreach (var w in _waiters) w.Tcs.TrySetCanceled();
        _waiters.Clear();
    }

    private void SetStatus(string text)
    {
        if (!_windowClosed) _status.Text = text;
    }

    // MARK: - Teardown

    private async Task TeardownAsync()
    {
        ClearStepScripts();
        var exited = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (_environment is not null)
        {
            _environment.BrowserProcessExited += (_, _) => exited.TrySetResult(true);
        }

        try
        {
            _webView.Close();
        }
        catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException)
        {
            // Already closed with the window.
        }

        if (!_windowClosed)
        {
            try
            {
                _window.Close();
            }
            catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException)
            {
                // Window already closed.
            }
        }
        if (_environment is not null)
        {
            await Task.WhenAny(exited.Task, Task.Delay(TimeSpan.FromSeconds(6)));
        }

        // The browser process may hold file locks for a moment after exit; retry a few times, then the
        // startup purge removes anything left.
        for (var attempt = 0; attempt < 6 && Directory.Exists(_userDataFolder); attempt++)
        {
            if (TryDelete(_userDataFolder)) break;
            await Task.Delay(TimeSpan.FromMilliseconds(400));
        }
    }

    private static bool IsWebView2RuntimeMissing(Exception ex)
    {
        const int hrFileNotFound = unchecked((int)0x80070002);
        const int hrPathNotFound = unchecked((int)0x80070003);
        for (var current = ex; current is not null; current = current.InnerException)
        {
            if (current is FileNotFoundException)
            {
                return true;
            }

            if (current is System.Runtime.InteropServices.COMException comEx)
            {
                if (comEx.HResult == hrFileNotFound || comEx.HResult == hrPathNotFound)
                {
                    return true;
                }

                var msg = comEx.Message;
                if (!string.IsNullOrEmpty(msg) &&
                    (msg.Contains("WebView2", StringComparison.OrdinalIgnoreCase) ||
                     msg.Contains("runtime", StringComparison.OrdinalIgnoreCase)))
                {
                    return true;
                }
            }
        }

        return false;
    }

    private static bool TryDelete(string dir)
    {
        try
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, recursive: true);
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    private sealed record SyncMessage(
        [property: System.Text.Json.Serialization.JsonPropertyName("kind")] string Kind,
        [property: System.Text.Json.Serialization.JsonPropertyName("key")] string Key,
        [property: System.Text.Json.Serialization.JsonPropertyName("url")] string Url,
        [property: System.Text.Json.Serialization.JsonPropertyName("body")] string Body);
}
