using LumiLite.App.Services;
using LumiLite.Core.Productivity;
using LumiLite.Core.Social;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace LumiLite.App;

/// <summary>Focus tab: Pomodoro (feeds local study tracking), File Shelf (drag &amp; drop) and clipboard history.</summary>
public sealed partial class PillWindow
{
    private readonly PomodoroTimer _pomodoro = new();
    private readonly ClipboardHistory _clipboard = new();
    private readonly FileShelf _shelf = new();
    private readonly DispatcherQueueTimer _pomodoroTimer;
    private readonly DispatcherQueueTimer _clipboardExpiryTimer;
    private DateTimeOffset? _focusStartedAt;
    private string? _lastCopiedByLumi;

    // MARK: - Pomodoro

    private bool PomodoroVisible => _hover.IsExpanded && Tabs.SelectedIndex == FocusTabIndex && !_messages.IsLocked;

    private void UpdatePomodoroUi()
    {
        var now = DateTimeOffset.Now;
        var remaining = _pomodoro.Remaining(now);
        PomodoroTimeText.Text = $"{(int)remaining.TotalMinutes:00}:{remaining.Seconds:00}";
        PomodoroPhaseText.Text = _pomodoro.Phase switch
        {
            PomodoroPhase.Focus => $"Focus · block {_pomodoro.CompletedFocusBlocks % PomodoroTimer.FocusBlocksBeforeLongBreak + 1} of {PomodoroTimer.FocusBlocksBeforeLongBreak}",
            PomodoroPhase.ShortBreak => "Short break",
            _ => "Long break",
        };
        PomodoroStartButton.Content = _pomodoro.IsRunning ? "Pause" : _pomodoro.IsPaused ? "Resume" : "Start";
        SchedulePomodoroTick();
    }

    /// <summary>
    /// One one-shot timer: once per second only while the Focus tab is on screen, otherwise a single wake-up
    /// at the phase end (so a running Pomodoro still completes, without ticking in the background).
    /// </summary>
    private void SchedulePomodoroTick()
    {
        _pomodoroTimer.Stop();
        if (_pomodoro.PhaseEndsAt is not { } end) return;
        var untilEnd = end - DateTimeOffset.Now;
        var wait = PomodoroVisible ? TimeSpan.FromMilliseconds(1000 - DateTimeOffset.Now.Millisecond) : untilEnd;
        Arm(_pomodoroTimer, wait < untilEnd ? wait : untilEnd);
    }

    private void OnPomodoroTick()
    {
        var completion = _pomodoro.Complete(DateTimeOffset.Now);
        if (completion is not null) _ = RecordPomodoroAsync(completion);
        UpdatePomodoroUi();
    }

    private void PomodoroStart_Click(object sender, RoutedEventArgs e)
    {
        var now = DateTimeOffset.Now;
        if (_pomodoro.IsRunning)
        {
            _pomodoro.Pause(now);
        }
        else
        {
            if (_pomodoro.Phase == PomodoroPhase.Focus && !_pomodoro.IsPaused) _focusStartedAt = now;
            _pomodoro.Start(now);
        }

        UpdatePomodoroUi();
    }

    private void PomodoroReset_Click(object sender, RoutedEventArgs e)
    {
        _pomodoro.Reset();
        _focusStartedAt = null;
        UpdatePomodoroUi();
    }

    private async Task RecordPomodoroAsync(PomodoroCompletion completion)
    {
        if (completion.Phase != PomodoroPhase.Focus) return;
        var subject = string.IsNullOrWhiteSpace(FocusSubjectBox.Text) ? "Focus" : FocusSubjectBox.Text.Trim();
        var today = DateOnly.FromDateTime(DateTime.Now);
        _ledger.Add(today, subject, completion.Minutes);
        LocalStorage.SaveLedger(_ledger);
        RenderSocialContent();

        // shareStudy == false keeps everything on this PC: no study_days write, no session insert.
        if (_auth.LoadStoredSession() is null || !_settings.ShareStudy) return;
        var subjects = _ledger.Days[StudyDayKey.For(today)];
        var started = _focusStartedAt ?? completion.StartedAt;
        await RunSocialAsync(async () =>
        {
            await _executor.RunAsync(s => _social.UpsertStudyDayAsync(s, today, _ledger.MinutesOn(today), subjects, shareStudy: _settings.ShareStudy));
            await _executor.RunAsync(s => _social.InsertStudySessionAsync(s, subject, started, completion.Minutes, null));
        }, "Focus block synced to SeeLumi.");
    }

    // MARK: - Clipboard history (WM_CLIPBOARDUPDATE, no polling)

    private async void OnClipboardUpdated()
    {
        if (!_settings.ClipboardHistory) return;
        try
        {
            var content = Clipboard.GetContent();
            if (!content.Contains(StandardDataFormats.Text)) return;
            var text = await content.GetTextAsync();
            if (text == _lastCopiedByLumi)
            {
                _lastCopiedByLumi = null;
                return;
            }

            if (_clipboard.Record(text, DateTimeOffset.Now)) RenderClipboard();
        }
        catch (Exception ex) when (ex is System.Runtime.InteropServices.COMException or UnauthorizedAccessException)
        {
            // Another app holds the clipboard open; the next update re-syncs.
        }
    }

    private void RenderClipboard()
    {
        ClipboardList.Children.Clear();
        foreach (var entry in _clipboard.Entries)
        {
            var preview = entry.Text.Length > 80 ? entry.Text[..80] + "…" : entry.Text;
            var button = new Button { Content = preview.ReplaceLineEndings(" "), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left, Tag = entry };
            button.Click += (_, _) =>
            {
                var package = new DataPackage();
                package.SetText(entry.Text);
                _lastCopiedByLumi = entry.Text;
                Clipboard.SetContent(package);
            };
            ClipboardList.Children.Add(button);
        }

        if (_clipboard.Entries.Count == 0) ClipboardList.Children.Add(Line(_settings.ClipboardHistory ? "Nothing copied yet." : "Clipboard history is off (Settings).", primary: false, size: 11));
        if (_clipboard.NextExpiry is { } expiry) Arm(_clipboardExpiryTimer, expiry - DateTimeOffset.Now);
        else _clipboardExpiryTimer.Stop();
    }

    private void PruneClipboard()
    {
        _clipboard.PruneExpired(DateTimeOffset.Now);
        RenderClipboard();
    }

    // MARK: - File Shelf (drag & drop)

    /// <summary>
    /// Picking up a file in Explorer deactivates and collapses the card, so dragging onto the pill has to open it:
    /// the whole window accepts the drop and switches to the shelf.
    /// </summary>
    private void Root_DragEnter(object sender, DragEventArgs e)
    {
        if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        _hoverTimer.Stop();
        ApplyHoverIntent(_hover.Click());
        Tabs.SelectedIndex = FocusTabIndex;
    }

    private void Root_DragLeave(object sender, DragEventArgs e) => CollapseAfterDrag();

    private void CollapseAfterDrag()
    {
        _hover.PointerExited(DateTimeOffset.Now);
        ScheduleHoverTimer();
    }

    private void Shelf_DragOver(object sender, DragEventArgs e)
    {
        if (e.DataView.Contains(StandardDataFormats.StorageItems))
        {
            e.AcceptedOperation = DataPackageOperation.Link;
            e.DragUIOverride.Caption = "Add to File Shelf";
        }
    }

    private async void Shelf_Drop(object sender, DragEventArgs e)
    {
        if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        var items = await e.DataView.GetStorageItemsAsync();
        _hover.PointerEntered(DateTimeOffset.Now); // Stay open so the new item is visible; leaving the card collapses it as usual.
        _shelf.Add(items.Select(i => i.Path).Where(p => !string.IsNullOrEmpty(p)), DateTimeOffset.Now);
        LocalStorage.SaveShelf(_shelf.Items);
        RenderShelf();
    }

    private void RenderShelf()
    {
        if (_initializing) _shelf.Load(LocalStorage.LoadShelf());
        ShelfList.Children.Clear();
        foreach (var item in _shelf.Items)
        {
            var open = new HyperlinkButton { Content = item.Name, Padding = new Thickness(0) };
            open.Click += async (_, _) => await OpenShelfItemAsync(item);
            var remove = new Button { Content = "✕", Padding = new Thickness(6, 0, 6, 0) };
            remove.Click += (_, _) =>
            {
                _shelf.Remove(item.Path);
                LocalStorage.SaveShelf(_shelf.Items);
                RenderShelf();
            };
            var row = new Grid { ColumnSpacing = 6 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(open);
            Grid.SetColumn(remove, 1);
            row.Children.Add(remove);
            ShelfList.Children.Add(row);
        }
    }

    private static async Task OpenShelfItemAsync(ShelfItem item)
    {
        try
        {
            if (Directory.Exists(item.Path))
            {
                await Windows.System.Launcher.LaunchFolderAsync(await StorageFolder.GetFolderFromPathAsync(item.Path));
            }
            else if (File.Exists(item.Path))
            {
                await Windows.System.Launcher.LaunchFileAsync(await StorageFile.GetFileFromPathAsync(item.Path));
            }
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or FileNotFoundException or System.Runtime.InteropServices.COMException)
        {
            // Moved or deleted since it was shelved.
        }
    }

    private void ShelfClear_Click(object sender, RoutedEventArgs e)
    {
        _shelf.Clear();
        LocalStorage.SaveShelf(_shelf.Items);
        RenderShelf();
    }
}
