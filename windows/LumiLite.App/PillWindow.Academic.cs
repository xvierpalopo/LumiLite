using LumiLite.App.Services;
using LumiLite.App.Sync;
using LumiLite.Core.Campus;
using LumiLite.Core.Mascot;
using LumiLite.Core.Schedule;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;

namespace LumiLite.App;

/// <summary>Academic tab: one-door campus SSO sync, Jadwal (Today | Week, Sen–Sab) and Tugas.</summary>
public sealed partial class PillWindow
{
    private CampusCache? _campusCache;
    private IReadOnlyList<AcademicDeadline> _moodleKeyDeadlines = [];
    private IReadOnlyList<AcademicDeadline> _edunexDeadlines = [];
    private ScheduleScope _scope = ScheduleScope.Today;
    private DayOfWeek _selectedDay = DateTime.Now.DayOfWeek == DayOfWeek.Sunday ? DayOfWeek.Monday : DateTime.Now.DayOfWeek;
    private bool _syncRunning;
    private CancellationTokenSource? _syncCts;
    private int _campusGeneration;
    private string? _syncError;

    private CampusSyncOptions SyncOptions => new(_settings.Campus, _settings.Faculty, _settings.IncludeUIEmas3, _settings.IncludeItbTeams);

    private IReadOnlyList<AcademicDeadline> AllDeadlines =>
        CampusDeadlineMerge.Combine(_campusCache?.Deadlines ?? [], _moodleKeyDeadlines, _edunexDeadlines);

    private void LoadCampusCache()
    {
        _campusCache = LocalStorage.LoadCampusCache(_settings.Campus);
        _edunexDeadlines = _campusCache?.EdunexDeadlines ?? [];
        _moodleKeyDeadlines = _campusCache?.MoodleKeyDeadlines ?? [];
    }

    private void SaveTokenDeadlines()
    {
        _campusCache = (_campusCache ?? new CampusCache { Campus = _settings.Campus }) with
        {
            EdunexDeadlines = [.. _edunexDeadlines],
            MoodleKeyDeadlines = [.. _moodleKeyDeadlines],
        };
        LocalStorage.SaveCampusCache(_campusCache);
    }

    private WeeklyScheduleView ScheduleView => new(
        _scope,
        _selectedDay,
        DateTime.Now.DayOfWeek,
        _campusCache?.Sessions ?? [],
        _campusCache?.SyncedAt is not null,
        _campusCache?.SyncedAt,
        _campusCache?.SemesterLabel);

    // MARK: - Sub-tabs

    private void AcademicSubTab_Click(object sender, RoutedEventArgs e)
    {
        var showJadwal = ReferenceEquals(sender, JadwalTab);
        JadwalTab.IsChecked = showJadwal;
        TugasTab.IsChecked = !showJadwal;
        JadwalPanel.Visibility = showJadwal ? Visibility.Visible : Visibility.Collapsed;
        TugasPanel.Visibility = showJadwal ? Visibility.Collapsed : Visibility.Visible;
    }

    private void Scope_Click(object sender, RoutedEventArgs e)
    {
        _scope = ReferenceEquals(sender, ScopeWeek) ? ScheduleScope.Week : ScheduleScope.Today;
        UpdateAcademicUi();
    }

    private void WeekDay_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: DayOfWeek day })
        {
            _selectedDay = day;
            UpdateAcademicUi();
        }
    }

    // MARK: - Rendering

    private void UpdateAcademicUi()
    {
        var view = ScheduleView;
        var now = DateTimeOffset.Now;
        CampusSummary.Text = CampusSyncPlanner.Build(SyncOptions).ServiceSummary;
        SyncStatusText.Text = _syncRunning ? "Syncing… finish sign-in in the Lumi sync window." : _syncError ?? view.StatusText(now);
        var errors = _campusCache?.StepErrors.Values.ToList() ?? [];
        SemesterText.Text = string.Join(" · ", new[] { view.SemesterLabel is { Length: > 0 } semester ? $"Active semester: {semester}" : null }
            .Concat(errors.Take(2))
            .Where(x => !string.IsNullOrEmpty(x)));
        SyncNowButton.IsEnabled = !_syncRunning;

        ScopeToday.IsChecked = _scope == ScheduleScope.Today;
        ScopeWeek.IsChecked = _scope == ScheduleScope.Week;
        WeekStripPanel.Visibility = _scope == ScheduleScope.Week ? Visibility.Visible : Visibility.Collapsed;
        WeekStripPanel.Children.Clear();
        foreach (var day in WeeklyScheduleView.WeekStrip)
        {
            var count = view.CountFor(day);
            var button = new ToggleButton
            {
                Content = count > 0 ? $"{WeeklyScheduleView.ShortDayName(day)} {count}" : WeeklyScheduleView.ShortDayName(day),
                Tag = day,
                IsChecked = day == _selectedDay,
                Padding = new Thickness(8, 2, 8, 2),
            };
            button.Click += WeekDay_Click;
            WeekStripPanel.Children.Add(button);
        }

        ScheduleList.Children.Clear();
        var sessions = view.VisibleSessions;
        if (sessions.Count == 0)
        {
            var empty = !view.IsSynced
                ? "Tap Sync Now and sign in once. Lumi reads your timetable, then erases the sign-in window's data."
                : _scope == ScheduleScope.Today ? "No classes today." : $"No classes on {WeeklyScheduleView.ShortDayName(view.VisibleDay)}.";
            ScheduleList.Children.Add(Line(empty, primary: false));
        }

        foreach (var s in sessions)
        {
            var isNow = view.VisibleDay == DateTime.Now.DayOfWeek && TimeOnly.FromDateTime(DateTime.Now) is var t && t >= s.Start && t < s.End;
            var title = string.IsNullOrEmpty(s.CourseCode) ? s.CourseName : $"{s.CourseCode} · {s.CourseName}";
            var meta = string.Join(" · ", new[] { $"{s.Start:HH\\:mm}–{s.End:HH\\:mm}", s.Location, s.Lecturer }.Where(x => !string.IsNullOrWhiteSpace(x)));
            var card = Card(Stack(Line(title, bold: true), Line(meta, primary: false, size: 11)));
            if (isNow) card.BorderBrush = (Brush)Application.Current.Resources["LumiAccent"];
            card.BorderThickness = new Thickness(isNow ? 1 : 0);
            ScheduleList.Children.Add(card);
        }

        RenderDeadlineList();
        UpdateNextClass();
    }

    private void RenderDeadlineList()
    {
        DeadlineList.Children.Clear();
        var upcoming = AllDeadlines.Where(d => !d.IsSubmitted && d.DueAt > DateTimeOffset.Now.AddDays(-1)).Take(20).ToList();
        if (upcoming.Count == 0)
        {
            DeadlineList.Children.Add(Line(_campusCache?.SyncedAt is null ? "No assignments synced yet. Tap Sync Now." : "No upcoming assignments. 🎉", primary: false));
            return;
        }

        foreach (var d in upcoming)
        {
            var remaining = d.DueAt - DateTimeOffset.Now;
            var tier = DeadlineUrgency.From(remaining, d.IsSubmitted);
            var due = Line($"{d.DueAt.LocalDateTime:ddd d MMM HH:mm} · {FormatRemaining(remaining)}", primary: false, size: 11);
            var source = string.IsNullOrEmpty(d.Source) ? d.CourseName : $"{d.Source} · {d.CourseName}";
            var card = Card(Stack(Line(d.Title, bold: true), Line(source, primary: false, size: 11), due));
            card.BorderBrush = new SolidColorBrush(Hex.ToColor(tier.TintHex()));
            card.BorderThickness = new Thickness(3, 0, 0, 0);
            DeadlineList.Children.Add(card);
        }
    }

    private void UpdateNextClass()
    {
        var now = TimeOnly.FromDateTime(DateTime.Now);
        var next = (_campusCache?.Sessions ?? [])
            .Where(s => s.Weekday == DateTime.Now.DayOfWeek && s.End > now)
            .OrderBy(s => s.Start)
            .FirstOrDefault();
        NextClassText.Text = next is null
            ? string.Empty
            : next.Start <= now ? $"In class now: {next.CourseName} until {next.End:HH\\:mm}" : $"Next class: {next.CourseName} at {next.Start:HH\\:mm}{(string.IsNullOrEmpty(next.Location) ? string.Empty : " · " + next.Location)}";
    }

    private DeadlineAlertState CurrentDeadline => DeadlineAggregator.MostUrgent(AllDeadlines, DateTimeOffset.Now);

    private void UpdateDeadlineUi()
    {
        var state = CurrentDeadline;
        var lang = _settings.Language;
        DeadlineHeadline.Text = state.Deadline is { } d
            ? $"{d.Title} · {FormatRemaining(state.Remaining)} — {state.Tier.EffectiveMood(_settings.LumiCalm).Tagline(lang)}"
            : AllDeadlines.Count == 0 ? "No assignments yet. Open Academic → Sync Now." : DeadlineUrgencyTier.AllClear.Tagline(lang);
        HeaderSubtitle.Text = state.Deadline is null ? DateTime.Now.ToString("dddd, d MMMM") : state.Tier.Tagline(lang);
        UpdateNextClass();
        UpdatePillText(_media.Current);
    }

    private void UpdatePillText(Services.NowPlaying? np)
    {
        var state = CurrentDeadline;
        if (state.Deadline is { } d && DeadlineUrgency.IsPillTakeoverActive(state.Remaining))
        {
            PillText.Text = $"{d.Title} · {FormatRemaining(state.Remaining)}";
            PillText.Foreground = new SolidColorBrush(Hex.ToColor(DeadlineUrgency.DangerTintHex));
            return;
        }

        PillText.Foreground = (Brush)Application.Current.Resources["LumiPrimaryText"];
        PillText.Text = np is { IsPlaying: true } ? $"♪ {np.Title}" : "Lumi";
    }

    private static string FormatRemaining(TimeSpan remaining)
    {
        if (remaining <= TimeSpan.Zero) return "overdue";
        if (remaining.TotalHours < 1) return $"{Math.Max(1, (int)remaining.TotalMinutes)}m left";
        if (remaining.TotalHours < 48) return $"{(int)remaining.TotalHours}h {remaining.Minutes}m left";
        return $"{(int)remaining.TotalDays}d left";
    }

    // MARK: - Sync Now (ephemeral WebView2, one sign-in for every service of the campus)

    private async void SyncNow_Click(object sender, RoutedEventArgs e) => await SyncCampusAsync();

    private async Task SyncCampusAsync()
    {
        if (_syncRunning) return;
        _syncRunning = true;
        _syncError = null;
        var syncCampus = _settings.Campus;
        var generation = _campusGeneration;
        var syncCts = new CancellationTokenSource();
        _syncCts = syncCts;
        UpdateAcademicUi();
        var plan = CampusSyncPlanner.Build(SyncOptions);
        try
        {
            var capture = await EphemeralWebSyncWindow.RunAsync(plan, text => DispatcherQueue.TryEnqueue(() => SyncStatusText.Text = text), syncCts.Token);
            if (generation != _campusGeneration || _settings.Campus != syncCampus) return;

            if (capture.EdunexToken is { Length: > 0 } token)
            {
                SecretStore.Save(CampusCredentials.EdunexToken, token); // DPAPI CurrentUser; never written to JSON or logs.
            }

            var previous = _campusCache?.Campus == syncCampus ? _campusCache : null;
            _campusCache = new CampusCache
            {
                Campus = syncCampus,
                Sessions = capture.ScheduleSynced ? capture.Sessions : previous?.Sessions ?? [],
                Deadlines = CampusDeadlineMerge.AfterSync(previous?.Deadlines ?? [], capture.Deadlines, capture.CompletedSteps),
                EdunexDeadlines = [.. _edunexDeadlines],
                MoodleKeyDeadlines = [.. _moodleKeyDeadlines],
                SyncedAt = capture.ScheduleSynced ? DateTimeOffset.Now : previous?.SyncedAt,
                SemesterLabel = capture.SemesterLabel ?? previous?.SemesterLabel,
                StepErrors = capture.StepErrors.ToDictionary(p => p.Key.ToString(), p => p.Value),
            };
            LocalStorage.SaveCampusCache(_campusCache);
        }
        catch (Exception ex) when (ex is OperationCanceledException or InvalidOperationException or System.Runtime.InteropServices.COMException or IOException)
        {
            // Shown right under the Sync Now button that was pressed.
            _syncError = ex is OperationCanceledException
                ? "Sync cancelled. The sign-in window's data was erased."
                : ex is InvalidOperationException && !string.IsNullOrWhiteSpace(ex.Message)
                    ? ex.Message
                    : "Sync failed. The sign-in window's data was erased; try again.";
        }
        finally
        {
            if (ReferenceEquals(_syncCts, syncCts)) _syncCts = null;
            syncCts.Dispose();
            _syncRunning = false;
        }

        if (generation != _campusGeneration || _settings.Campus != syncCampus) return;

        await RefreshDeadlinesWithoutWindowAsync();
        UpdateAcademicUi();
        UpdateDeadlineUi();
    }

    /// <summary>Token-based refreshes that need no browser window: Edunex API (ITB) and the optional Moodle key.</summary>
    private async Task RefreshDeadlinesWithoutWindowAsync()
    {
        var generation = _campusGeneration;
        var campus = _settings.Campus;
        if (campus == CampusKind.ITB && SecretStore.Load(CampusCredentials.EdunexToken) is { } token)
        {
            try
            {
                var fetched = await new EdunexClient(Http).FetchAllDeadlinesAsync(token);
                if (generation != _campusGeneration || _settings.Campus != campus) return;
                _edunexDeadlines = fetched;
                SaveTokenDeadlines();
            }
            catch (EdunexException ex)
            {
                if (ex.IsUnauthorized && generation == _campusGeneration) SecretStore.Delete(CampusCredentials.EdunexToken);
            }
            catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
            {
                // Offline: keep the cached list.
            }
        }

        await SyncMoodleKeyAsync();
        if (generation != _campusGeneration || _settings.Campus != campus) return;
        UpdateAcademicUi();
        UpdateDeadlineUi();
    }

    // MARK: - Advanced Moodle Security Key fallback

    private bool UsesEmas3Key => _settings is { Campus: CampusKind.UI, Faculty: UIFacultyMode.NonFasilkom };

    private string MoodleSecretName => UsesEmas3Key ? CampusCredentials.Emas3Key : CampusCredentials.MoodleKey(_settings.Campus);

    private Uri? MoodleSite => _settings.Campus switch
    {
        CampusKind.UI => UsesEmas3Key ? MoodleRest.Emas3 : MoodleRest.Scele,
        CampusKind.UGM => MoodleRest.Elok,
        _ => null,
    };

    private async void SaveMoodleKey_Click(object sender, RoutedEventArgs e)
    {
        var key = MoodleKeyBox.Password.Trim();
        if (key.Length == 0 || MoodleSite is null)
        {
            SettingsStatus.Text = MoodleSite is null ? "ITB uses Edunex sign-in instead of a Moodle key." : "Paste your Moodle Security Key first.";
            return;
        }

        SecretStore.Save(MoodleSecretName, key);
        MoodleKeyBox.Password = string.Empty;
        await SyncMoodleKeyAsync();
        UpdateAcademicUi();
        UpdateDeadlineUi();
    }

    private void ForgetMoodleKey_Click(object sender, RoutedEventArgs e)
    {
        SecretStore.Delete(MoodleSecretName);
        _moodleKeyDeadlines = [];
        SaveTokenDeadlines();
        SettingsStatus.Text = "Security key removed from this PC.";
        UpdateAcademicUi();
        UpdateDeadlineUi();
    }

    private async Task SyncMoodleKeyAsync()
    {
        var secretName = MoodleSecretName;
        if (MoodleSite is not { } site || SecretStore.Load(secretName) is not { } token) return;
        var generation = _campusGeneration;
        try
        {
            var client = new MoodleClient(Http, site);
            var fetched = await client.GetUpcomingDeadlinesAsync(token, DateTimeOffset.Now);
            if (generation != _campusGeneration) return; // The campus changed while this request was running.
            _moodleKeyDeadlines = fetched;
            SaveTokenDeadlines();
        }
        catch (MoodleException ex)
        {
            if (ex.IsInvalidToken) SecretStore.Delete(secretName);
            SettingsStatus.Text = ex.IsInvalidToken ? "That security key was rejected. Generate a new one and paste it again." : ex.Message;
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException)
        {
            SettingsStatus.Text = "Campus server unreachable. Showing the last synced deadlines.";
        }
    }

    // MARK: - Campus / faculty switch (two-step confirmation)

    private readonly CampusSwitchFlow _campusSwitch = new();

    private async Task<bool> ConfirmCampusSwitchAsync(CampusSelection target)
    {
        var current = new CampusSelection(_settings.Campus, _settings.Faculty);
        if (!_campusSwitch.Begin(current, target)) return false;
        _modalOpen = true;
        try
        {
            var plan = CampusSyncPlanner.Build(new CampusSyncOptions(target.Campus, target.Faculty, _settings.IncludeUIEmas3, _settings.IncludeItbTeams));
            var step1 = new ContentDialog
            {
                XamlRoot = Root.XamlRoot,
                Title = "Switch campus?",
                Content = $"Lumi will sync {plan.ServiceSummary} instead of {CampusSyncPlanner.Build(SyncOptions).ServiceSummary}. Your cached schedule for the current campus will be cleared.",
                PrimaryButtonText = "Continue",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Close,
            };
            if (await step1.ShowAsync() != ContentDialogResult.Primary)
            {
                _campusSwitch.Cancel();
                return false;
            }

            _campusSwitch.Confirm();
            var deleteBox = new CheckBox { Content = "Also delete saved sign-in data (tokens, keys) for the previous campus", IsChecked = true };
            var step2 = new ContentDialog
            {
                XamlRoot = Root.XamlRoot,
                Title = "Confirm switch",
                Content = deleteBox,
                PrimaryButtonText = "Switch",
                CloseButtonText = "Cancel",
                DefaultButton = ContentDialogButton.Primary,
            };
            if (await step2.ShowAsync() != ContentDialogResult.Primary)
            {
                _campusSwitch.Cancel();
                return false;
            }

            var result = _campusSwitch.Finish(deleteBox.IsChecked == true);
            _campusGeneration++;
            _syncCts?.Cancel();
            foreach (var name in result.SecretsToDelete) SecretStore.Delete(name);
            if (result.ClearCachedSchedule) LocalStorage.DeleteCampusCache(current.Campus);
            _settings = _settings with { Campus = result.Target.Campus, Faculty = result.Target.Faculty };
            LocalStorage.SaveSettings(_settings);
            _syncError = null;
            LoadCampusCache();
            _weatherFetchedAt = DateTimeOffset.MinValue;
            UpdateAcademicUi();
            UpdateDeadlineUi();
            UpdateCampusControls();
            return true;
        }
        finally
        {
            _modalOpen = false;
        }
    }
}
