using System.Text.Json.Serialization;

namespace LumiLite.Core.Productivity;

public enum PomodoroPhase
{
    Focus,
    ShortBreak,
    LongBreak,
}

public sealed record PomodoroCompletion(PomodoroPhase Phase, DateTimeOffset StartedAt, int Minutes);

/// <summary>
/// Timestamp-based Pomodoro (25/5/15, long break every 4 focus blocks). It never ticks by itself: the host
/// arms one one-shot timer for <see cref="PhaseEndsAt"/> and only refreshes the countdown label while visible.
/// A finished focus block is reported so it can be added to the local study ledger.
/// </summary>
public sealed class PomodoroTimer
{
    public static readonly TimeSpan Focus = TimeSpan.FromMinutes(25);
    public static readonly TimeSpan ShortBreak = TimeSpan.FromMinutes(5);
    public static readonly TimeSpan LongBreak = TimeSpan.FromMinutes(15);
    public const int FocusBlocksBeforeLongBreak = 4;

    private TimeSpan _remainingWhenPaused;
    private DateTimeOffset? _phaseStartedAt;

    public PomodoroPhase Phase { get; private set; } = PomodoroPhase.Focus;
    public DateTimeOffset? PhaseEndsAt { get; private set; }
    public bool IsRunning => PhaseEndsAt is not null;
    public bool IsPaused => PhaseEndsAt is null && _remainingWhenPaused > TimeSpan.Zero;
    public int CompletedFocusBlocks { get; private set; }

    public static TimeSpan DurationOf(PomodoroPhase phase) => phase switch
    {
        PomodoroPhase.Focus => Focus,
        PomodoroPhase.ShortBreak => ShortBreak,
        _ => LongBreak,
    };

    public TimeSpan Remaining(DateTimeOffset now) =>
        PhaseEndsAt is { } end ? (end > now ? end - now : TimeSpan.Zero) : IsPaused ? _remainingWhenPaused : DurationOf(Phase);

    public void Start(DateTimeOffset now)
    {
        if (IsRunning) return;
        var remaining = IsPaused ? _remainingWhenPaused : DurationOf(Phase);
        _phaseStartedAt ??= now;
        PhaseEndsAt = now + remaining;
        _remainingWhenPaused = TimeSpan.Zero;
    }

    public void Pause(DateTimeOffset now)
    {
        if (PhaseEndsAt is not { } end) return;
        _remainingWhenPaused = end > now ? end - now : TimeSpan.Zero;
        PhaseEndsAt = null;
    }

    public void Reset()
    {
        PhaseEndsAt = null;
        _remainingWhenPaused = TimeSpan.Zero;
        _phaseStartedAt = null;
        Phase = PomodoroPhase.Focus;
    }

    /// <summary>Call when the one-shot fires (or on wake). Returns the finished phase once its end time has passed.</summary>
    public PomodoroCompletion? Complete(DateTimeOffset now)
    {
        if (PhaseEndsAt is not { } end || now < end) return null;
        var finished = new PomodoroCompletion(Phase, _phaseStartedAt ?? end - DurationOf(Phase), (int)Math.Round(DurationOf(Phase).TotalMinutes));
        if (Phase == PomodoroPhase.Focus)
        {
            CompletedFocusBlocks++;
            Phase = CompletedFocusBlocks % FocusBlocksBeforeLongBreak == 0 ? PomodoroPhase.LongBreak : PomodoroPhase.ShortBreak;
        }
        else
        {
            Phase = PomodoroPhase.Focus;
        }

        PhaseEndsAt = null;
        _phaseStartedAt = null;
        return finished;
    }
}

public sealed record ClipboardEntry([property: JsonPropertyName("text")] string Text, [property: JsonPropertyName("at")] DateTimeOffset CopiedAt);

/// <summary>
/// In-memory clipboard history (parity with macOS <c>ClipboardHistoryStore</c>): 10 items, 600 characters each,
/// secrets skipped, auto-cleared after N minutes. It is never written to disk.
/// </summary>
public sealed class ClipboardHistory
{
    public const int MaxItems = 10;
    public const int MaxCharacters = 600;
    private static readonly string[] SecretPrefixes = ["sk-", "ghp_", "gho_", "github_pat_", "xoxb-", "xoxa-", "xoxp-", "AKIA", "eyJ", "AIza", "sb_secret_", "sbp_"];
    private readonly List<ClipboardEntry> _entries = [];

    public IReadOnlyList<ClipboardEntry> Entries => _entries;
    public bool SkipSecrets { get; set; } = true;
    public int AutoClearMinutes { get; set; } = 5;

    public static bool LooksLikeSecret(string text)
    {
        var t = text.Trim();
        return SecretPrefixes.Any(p => t.StartsWith(p, StringComparison.Ordinal)) || (t.Length >= 32 && !t.Contains(' ') && t.Count(char.IsDigit) >= 4 && t.Count(char.IsLetter) >= 8 && t.All(c => c > ' '));
    }

    public bool Record(string? raw, DateTimeOffset now)
    {
        var text = raw?.Trim() ?? string.Empty;
        if (text.Length == 0 || (SkipSecrets && LooksLikeSecret(text))) return false;
        if (text.Length > MaxCharacters) text = text[..MaxCharacters];
        _entries.RemoveAll(e => e.Text == text);
        _entries.Insert(0, new ClipboardEntry(text, now));
        if (_entries.Count > MaxItems) _entries.RemoveRange(MaxItems, _entries.Count - MaxItems);
        return true;
    }

    /// <summary>Earliest time an entry expires, for a single one-shot timer (null when nothing to clear).</summary>
    public DateTimeOffset? NextExpiry => AutoClearMinutes > 0 && _entries.Count > 0 ? _entries.Min(e => e.CopiedAt).AddMinutes(AutoClearMinutes) : null;

    public int PruneExpired(DateTimeOffset now) => AutoClearMinutes <= 0 ? 0 : _entries.RemoveAll(e => now - e.CopiedAt >= TimeSpan.FromMinutes(AutoClearMinutes));

    public void Remove(ClipboardEntry entry) => _entries.Remove(entry);

    public void Clear() => _entries.Clear();
}

public sealed record ShelfItem([property: JsonPropertyName("path")] string Path, [property: JsonPropertyName("name")] string Name, [property: JsonPropertyName("added")] DateTimeOffset AddedAt);

/// <summary>File shelf for drag-and-drop: deduplicated by full path, newest first (no limit or auto-clear, as on macOS).</summary>
public sealed class FileShelf
{
    private readonly List<ShelfItem> _items = [];

    public IReadOnlyList<ShelfItem> Items => _items;

    public int Add(IEnumerable<string> paths, DateTimeOffset now)
    {
        var added = 0;
        foreach (var raw in paths)
        {
            if (string.IsNullOrWhiteSpace(raw)) continue;
            var full = System.IO.Path.GetFullPath(raw);
            _items.RemoveAll(i => string.Equals(i.Path, full, StringComparison.OrdinalIgnoreCase));
            _items.Insert(0, new ShelfItem(full, System.IO.Path.GetFileName(full.TrimEnd(System.IO.Path.DirectorySeparatorChar, System.IO.Path.AltDirectorySeparatorChar)), now));
            added++;
        }

        return added;
    }

    public void Remove(string path) => _items.RemoveAll(i => string.Equals(i.Path, path, StringComparison.OrdinalIgnoreCase));

    public void Clear() => _items.Clear();

    public void Load(IEnumerable<ShelfItem>? items)
    {
        _items.Clear();
        if (items is not null) _items.AddRange(items.Where(i => !string.IsNullOrWhiteSpace(i.Path)));
    }
}

/// <summary>Launch-at-login entry for <c>HKCU\Software\Microsoft\Windows\CurrentVersion\Run</c> (no admin, no MSIX needed).</summary>
public static class LaunchAtLogin
{
    public const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    public const string ValueName = "LumiLite";
    public const string AutostartArgument = "--autostart";

    public static string CommandFor(string exePath) =>
        string.IsNullOrWhiteSpace(exePath) ? throw new ArgumentException("Executable path is required.", nameof(exePath)) : $"\"{exePath.Trim('"')}\" {AutostartArgument}";

    /// <summary>True only when the stored command points at this exact executable (a stale copy elsewhere does not count).</summary>
    public static bool IsRegisteredFor(string? storedCommand, string exePath) =>
        storedCommand is not null && string.Equals(storedCommand.Trim(), CommandFor(exePath), StringComparison.OrdinalIgnoreCase);
}
