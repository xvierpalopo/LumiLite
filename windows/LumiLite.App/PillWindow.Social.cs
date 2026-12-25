using LumiLite.App.Services;
using LumiLite.Core.Social;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace LumiLite.App;

/// <summary>
/// SocialHubView: Friends (live presence over Phoenix Channels), Ranks, Groups and Stats. Falls back to
/// "Local Study Tracking Only" when signed out or when SeeLumi is unreachable. With sharing off, Ranks makes
/// zero <c>study_days</c> requests (enforced in Core and covered by unit tests).
/// </summary>
public sealed partial class PillWindow
{
    private int _socialTab;
    private IReadOnlyList<FriendEntry> _friends = [];
    private IReadOnlyList<LeaderboardEntry> _ranks = [];
    private IReadOnlyList<StudyGroup> _groups = [];
    private bool _localOnly = true;

    private void SocialSubTab_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string tag } && int.TryParse(tag, out var index)) _socialTab = index;
        foreach (var (button, i) in new[] { (SocialFriendsTab, 0), (SocialRanksTab, 1), (SocialGroupsTab, 2), (SocialStatsTab, 3) })
        {
            button.IsChecked = i == _socialTab;
        }

        RenderSocialContent();
    }

    private void UpdateSocialUi()
    {
        var session = _auth.LoadStoredSession();
        SignedOutPanel.Visibility = session is null ? Visibility.Visible : Visibility.Collapsed;
        SignedInPanel.Visibility = session is null ? Visibility.Collapsed : Visibility.Visible;
        AccountText.Text = session is null ? string.Empty : $"Signed in as {session.Email ?? "SeeLumi user"}";
        SelectWithoutEvents(() => ShareStudyToggle.IsOn = _settings.ShareStudy);
        if (session is null) _localOnly = true;
        RenderSocialContent();
    }

    private async Task LoadSocialAsync()
    {
        if (_auth.LoadStoredSession() is null)
        {
            _localOnly = true;
            UpdateSocialUi();
            return;
        }

        try
        {
            _friends = await _executor.RunAsync(s => _social.FetchFriendsAsync(s, _realtime.Presences));
            _groups = await _executor.RunAsync(s => _social.FetchGroupsAsync(s));
            await LoadRanksAsync();
            _localOnly = false;
            var groupIds = _groups.Select(g => g.Id).ToList();
            await _executor.RunAsync(s => _realtime.ConnectAsync(s, groupIds));
        }
        catch (SocialException ex)
        {
            _localOnly = ex.ShouldFallbackToLocalOnly || _localOnly;
            SocialStatus.Text = ex.ShouldFallbackToLocalOnly ? $"Local Study Tracking Only: {ex.Message}" : ex.Message;
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or System.Net.WebSockets.WebSocketException)
        {
            _localOnly = true;
            SocialStatus.Text = "SeeLumi is unreachable. Local Study Tracking Only until you are back online.";
        }

        UpdateSocialUi();
    }

    private async Task LoadRanksAsync()
    {
        var session = _auth.LoadStoredSession();
        if (session is null) return;
        var me = session.UserId;
        var accepted = _friends.Where(f => f.IsAccepted).ToList();
        var ids = accepted.Select(f => f.Row.PeerId(me)).Prepend(me).Distinct().ToList();
        var names = accepted.Where(f => f.Peer is not null).ToDictionary(f => f.Row.PeerId(me), f => f.Peer!.Label);
        names[me] = "You";
        var today = DateOnly.FromDateTime(DateTime.Now);
        // Core returns an all-zero board without any network call when sharing is off.
        _ranks = await _executor.RunAsync(s => _social.FetchLeaderboardAsync(s, LeaderboardWindow.Week, ids, names, today, _settings.ShareStudy));
    }

    private void RenderSocialContent()
    {
        SocialContent.Children.Clear();
        var session = _auth.LoadStoredSession();
        var now = DateTimeOffset.Now;
        SocialModeText.Text = _localOnly
            ? "Local Study Tracking Only: your study minutes stay on this PC."
            : _settings.ShareStudy ? $"Live · {(_realtime.State == RealtimeState.Connected ? "connected" : _realtime.State.ToString().ToLowerInvariant())}" : "Study sharing is off: nothing about your study time leaves this PC.";

        if (_socialTab == 3 || _localOnly && _socialTab != 3)
        {
            if (_localOnly && _socialTab != 3)
            {
                SocialContent.Children.Add(Line(session is null ? "Sign in to SeeLumi for friends, ranks and groups. Your stats below work offline." : "Friends, ranks and groups come back automatically when SeeLumi is reachable.", primary: false, size: 11));
            }

            RenderStats();
            return;
        }

        switch (_socialTab)
        {
            case 0:
                RenderFriends(session!.UserId, now);
                break;
            case 1:
                RenderRanks();
                break;
            default:
                RenderGroups();
                break;
        }
    }

    private void RenderFriends(string me, DateTimeOffset now)
    {
        if (_friends.Count == 0)
        {
            SocialContent.Children.Add(Line("No friends yet. Share your SeeLumi username to connect.", primary: false));
            return;
        }

        foreach (var f in _friends.OrderByDescending(f => f.IsAccepted))
        {
            var live = _realtime.Presences.TryGetValue(f.Row.PeerId(me), out var p) ? p : f.LivePresence;
            var entry = f with { LivePresence = live };
            var name = $"{f.Peer?.AvatarEmoji ?? "🙂"} {f.Peer?.Label ?? "Lumi friend"}";
            var minutes = live is { TodayMinutes: > 0 } ? $" · {live.TodayMinutes} min today" : string.Empty;
            SocialContent.Children.Add(Card(Stack(Line(name, bold: true), Line(entry.StatusText(now) + minutes, primary: false, size: 11))));
        }
    }

    private void RenderRanks()
    {
        if (!_settings.ShareStudy)
        {
            SocialContent.Children.Add(Line("Turn on \"Share my study time\" to compare with friends. While it is off, Lumi sends no study data and fetches none.", primary: false));
            return;
        }

        foreach (var r in _ranks)
        {
            var medal = r.Rank switch { 1 => "🥇", 2 => "🥈", 3 => "🥉", _ => $"#{r.Rank}" };
            var card = Card(Stack(Line($"{medal} {r.DisplayName}", bold: r.IsCurrentUser), Line($"{r.Minutes} min this week · {r.StreakDays}-day streak", primary: false, size: 11)));
            SocialContent.Children.Add(card);
        }

        if (_ranks.Count == 0) SocialContent.Children.Add(Line("No study time logged this week yet.", primary: false));
    }

    private void RenderGroups()
    {
        if (_groups.Count == 0)
        {
            SocialContent.Children.Add(Line("You are not in a study group yet.", primary: false));
            return;
        }

        foreach (var g in _groups)
        {
            var studying = g.MemberIds.Count(id => _realtime.Presences.TryGetValue(id, out var p) && p.State == "studying");
            var detail = $"{g.MemberIds.Count} members{(studying > 0 ? $" · {studying} studying now" : string.Empty)}{(string.IsNullOrEmpty(g.InviteCode) ? string.Empty : $" · invite {g.InviteCode}")}";
            SocialContent.Children.Add(Card(Stack(Line($"{g.Emoji ?? "📚"} {g.Name}", bold: true), Line(detail, primary: false, size: 11))));
        }
    }

    private void RenderStats()
    {
        var stats = StudyStats.From(_ledger, DateOnly.FromDateTime(DateTime.Now));
        SocialContent.Children.Add(Card(Stack(
            Line($"Today {stats.TodayMinutes} min · Week {stats.WeekMinutes} min · Month {stats.MonthMinutes} min", bold: true),
            Line($"Streak {stats.CurrentStreak} days · Best {stats.LongestStreak} days", primary: false, size: 11))));

        var max = Math.Max(1, stats.Last7Days.Max(d => d.Minutes));
        var bars = new Grid { Height = 64, ColumnSpacing = 6 };
        var accent = (Brush)Application.Current.Resources["LumiAccent"];
        for (var i = 0; i < stats.Last7Days.Count; i++)
        {
            var (day, minutes) = stats.Last7Days[i];
            bars.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var column = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, Spacing = 2 };
            column.Children.Add(new Rectangle { Height = Math.Max(2, 44.0 * minutes / max), RadiusX = 3, RadiusY = 3, Fill = accent });
            column.Children.Add(new TextBlock { Text = day.ToString("ddd")[..2], FontSize = 10, HorizontalAlignment = HorizontalAlignment.Center, Foreground = (Brush)Application.Current.Resources["LumiSecondaryText"] });
            ToolTipService.SetToolTip(column, $"{day:ddd d MMM}: {minutes} min");
            Grid.SetColumn(column, i);
            bars.Children.Add(column);
        }

        SocialContent.Children.Add(bars);
    }

    // MARK: - Account

    private async void SignIn_Click(object sender, RoutedEventArgs e) =>
        await RunSocialAsync(async () => await _auth.SignInWithPasswordAsync(EmailBox.Text, SocialPasswordBox.Password), "Signed in to SeeLumi.", reload: true);

    private async void SignUp_Click(object sender, RoutedEventArgs e) =>
        await RunSocialAsync(async () =>
        {
            var (outcome, _) = await _auth.SignUpAsync(EmailBox.Text, SocialPasswordBox.Password);
            if (outcome == SignUpOutcome.ConfirmationRequired)
            {
                SocialStatus.Text = "Check your inbox to confirm your email, then sign in.";
            }
        }, null, reload: true);

    // The system browser opens through the WinRT Launcher (no subprocess); the OAuth loopback listener binds 127.0.0.1 only.
    private async void Google_Click(object sender, RoutedEventArgs e) =>
        await RunSocialAsync(async () => await _auth.SignInWithGoogleAsync(uri => _ = Windows.System.Launcher.LaunchUriAsync(uri)), "Signed in with Google.", reload: true);

    private async void SignOut_Click(object sender, RoutedEventArgs e)
    {
        _realtime.Disconnect();
        await RunSocialAsync(async () => await _auth.SignOutAsync(s => _social.MarkOfflineAsync(s)), "Signed out. Local study tracking stays on this PC.");
        _friends = [];
        _ranks = [];
        _groups = [];
        _localOnly = true;
        UpdateSocialUi();
    }

    private async void ShareStudy_Toggled(object sender, RoutedEventArgs e)
    {
        if (_initializing) return;
        _settings = _settings with { ShareStudy = ShareStudyToggle.IsOn };
        LocalStorage.SaveSettings(_settings);
        if (!_localOnly)
        {
            try
            {
                await LoadRanksAsync();
            }
            catch (Exception ex) when (ex is SocialException or HttpRequestException or TaskCanceledException)
            {
                SocialStatus.Text = ex.Message;
            }
        }

        RenderSocialContent();
    }

    private async Task RunSocialAsync(Func<Task> action, string? success, bool reload = false)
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
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or IOException or System.Text.Json.JsonException)
        {
            Diagnostics.CrashGuard.Log("Social request", ex);
            SocialStatus.Text = "SeeLumi did not respond properly. Try again in a moment.";
        }

        UpdateSocialUi();
        if (reload) await LoadSocialAsync();
    }
}
