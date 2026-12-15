namespace LumiLite.Core.Mascot;

/// <summary>Lumi's original 5×3 pixel eye sprites (exact copy of the macOS <c>eyesXB</c> matrices).</summary>
public static class EyeSprites
{
    public const int Width = 5;
    public const int Height = 3;
    public const string DefaultEye = "sharp";

    private static readonly Dictionary<string, string[]> Sprites = new(StringComparer.Ordinal)
    {
        ["sharp"] = [".....", "ww...", ".www."],
        ["soft"] = [".www.", "wwwww", ".www."],
        ["ring"] = [".www.", "w...w", ".www."],
        ["tiny"] = [".....", "..ww.", "..ww."],
        ["sparkle"] = ["..w..", ".www.", "..w.."],
        ["flat"] = [".....", "ww...", ".wwww"],
        ["steep"] = ["w....", "www..", "..www"],
        ["half"] = [".....", ".....", "wwwww"],
        ["dash"] = [".....", "wwwww", "....."],
        ["happy"] = ["..w..", ".w.w.", "w...w"],
        ["closed"] = [".....", "w...w", ".www."],
        ["sad"] = ["....w", "..ww.", "ww..."],
        ["worried"] = ["..www", ".wwww", "ww..."],
        ["angry"] = ["w....", ".ww..", "...ww"],
    };

    public static IReadOnlyCollection<string> Keys => Sprites.Keys;

    public static string[] Sprite(string? key) => key is not null && Sprites.TryGetValue(key, out var s) ? s : Sprites[DefaultEye];

    /// <summary>
    /// Pixel cells (column, row) for both eyes in a 16-cell-wide grid. The right eye is the mirrored sprite,
    /// matching the macOS renderer (left at −4 − gap/2, right at +3 + gap/2 around the face centre).
    /// </summary>
    public static IReadOnlyList<(int X, int Y)> Cells(string? eyeKey, double gazeOffsetX = 0, double gap = 0)
    {
        var sprite = Sprite(eyeKey);
        var cells = new List<(int, int)>();
        var shift = (int)Math.Round(gazeOffsetX, MidpointRounding.AwayFromZero);
        const int centre = 8;
        var leftOrigin = (int)Math.Round(centre - 4 - gap / 2 - Width / 2.0 + 0.5, MidpointRounding.AwayFromZero) + shift;
        var rightOrigin = (int)Math.Round(centre + 3 + gap / 2 - Width / 2.0 + 0.5, MidpointRounding.AwayFromZero) + shift;
        for (var row = 0; row < Height; row++)
        {
            for (var col = 0; col < Width; col++)
            {
                if (sprite[row][col] != '.') cells.Add((leftOrigin + col, row));
                if (sprite[row][Width - 1 - col] != '.') cells.Add((rightOrigin + col, row));
            }
        }

        return cells;
    }
}

public enum IdleEyeMicroKind
{
    Blink,
    GlanceLeft,
    GlanceRight,
    GlanceLeftThenRight,
}

public sealed record IdleEyeFrame(string? EyeKey, double GazeOffsetX, TimeSpan Duration);

/// <summary>Host-provided one-shot scheduler (a <c>DispatcherQueueTimer</c> with <c>IsRepeating = false</c> in the app).</summary>
public interface IOneShotScheduler
{
    IDisposable Schedule(TimeSpan delay, Action callback);
}

/// <summary>
/// Strictly sparse idle eye micro-animator (parity with macOS <c>LumiIdleEyeMicroAnimator</c>).
/// Exactly one one-shot is armed at a time (1.8–3.6 s apart; the very first after 1.5–2.5 s); ~27% are
/// ~175 ms blinks and ~73% are left/right/sweep glances held 0.55–0.95 s. Nothing is armed while the
/// panel is expanded, hidden, hovered, in calm mode, or while the screen is locked / the PC sleeps.
/// </summary>
public sealed class IdleEyeMicroAnimator
{
    public static readonly TimeSpan InitialMinInterval = TimeSpan.FromSeconds(1.5);
    public static readonly TimeSpan InitialMaxInterval = TimeSpan.FromSeconds(2.5);
    public static readonly TimeSpan MinInterval = TimeSpan.FromSeconds(1.8);
    public static readonly TimeSpan MaxInterval = TimeSpan.FromSeconds(3.6);
    public static readonly TimeSpan MinGlanceHold = TimeSpan.FromSeconds(0.55);
    public static readonly TimeSpan MaxGlanceHold = TimeSpan.FromSeconds(0.95);
    public const double GlanceAmplitudeX = 3.0;
    public const double BlinkProbability = 0.27;

    private readonly IOneShotScheduler _scheduler;
    private readonly Func<double> _random;
    private IDisposable? _pending;
    private long _generation;
    private bool _visible;
    private bool _idle = true;
    private bool _calm;
    private bool _hovering;
    private bool _expanded;
    private bool _initialDone;

    public IdleEyeMicroAnimator(IOneShotScheduler scheduler, Func<double>? random = null)
    {
        _scheduler = scheduler;
        _random = random ?? Random.Shared.NextDouble;
    }

    public event Action<IdleEyeFrame?>? FrameChanged;

    public IdleEyeFrame? CurrentFrame { get; private set; }
    public bool IsSuspendedForSystemState { get; private set; }
    public bool IsPlayingBurst { get; private set; }
    public bool HasPendingOneShot => _pending is not null;
    public TimeSpan? LastScheduledDelay { get; private set; }
    public IdleEyeMicroKind? LastKind { get; private set; }

    public bool CanRun => _visible && _idle && !_calm && !_hovering && !_expanded && !IsSuspendedForSystemState;

    public void UpdateState(bool isVisible, bool isIdle, bool isCalm, bool isHovering, bool isExpanded)
    {
        _visible = isVisible;
        _idle = isIdle;
        _calm = isCalm;
        _hovering = isHovering;
        _expanded = isExpanded;
        Reconcile();
    }

    public void HandleLockOrSleep()
    {
        IsSuspendedForSystemState = true;
        StopAll();
    }

    public void HandleUnlockOrWake()
    {
        IsSuspendedForSystemState = false;
        Reconcile();
    }

    public void StopAll()
    {
        _generation++;
        _pending?.Dispose();
        _pending = null;
        _initialDone = false;
        IsPlayingBurst = false;
        SetFrame(null);
    }

    public static IdleEyeMicroKind PickKind(double u)
    {
        var c = Math.Clamp(u, 0, 0.9999);
        if (c < BlinkProbability) return IdleEyeMicroKind.Blink;
        if (c < 0.53) return IdleEyeMicroKind.GlanceLeft;
        if (c < 0.79) return IdleEyeMicroKind.GlanceRight;
        return IdleEyeMicroKind.GlanceLeftThenRight;
    }

    public static TimeSpan PickDelay(double u) => Lerp(MinInterval, MaxInterval, u);

    public static TimeSpan PickInitialDelay(double u) => Lerp(InitialMinInterval, InitialMaxInterval, u);

    public static IReadOnlyList<IdleEyeFrame> Frames(IdleEyeMicroKind kind, double holdUnit)
    {
        var hold = Lerp(MinGlanceHold, MaxGlanceHold, holdUnit);
        static TimeSpan Ms(double ms) => TimeSpan.FromMilliseconds(ms);
        return kind switch
        {
            IdleEyeMicroKind.Blink => [new("half", 0, Ms(45)), new("closed", 0, Ms(85)), new("half", 0, Ms(45))],
            IdleEyeMicroKind.GlanceLeft => [new(null, -1.6, Ms(60)), new(null, -GlanceAmplitudeX, hold), new(null, -1.4, Ms(60))],
            IdleEyeMicroKind.GlanceRight => [new(null, 1.6, Ms(60)), new(null, GlanceAmplitudeX, hold), new(null, 1.4, Ms(60))],
            _ =>
            [
                new(null, -1.6, Ms(55)),
                new(null, -GlanceAmplitudeX, TimeSpan.FromTicks(Math.Max(Ms(280).Ticks, (long)(hold.Ticks * 0.46)))),
                new(null, 0, Ms(65)),
                new(null, GlanceAmplitudeX, TimeSpan.FromTicks(Math.Max(Ms(280).Ticks, (long)(hold.Ticks * 0.54)))),
                new(null, 1.4, Ms(55)),
            ],
        };
    }

    private void Reconcile()
    {
        if (!CanRun)
        {
            StopAll();
            return;
        }

        if (IsPlayingBurst || _pending is not null) return;
        var delay = _initialDone ? PickDelay(_random()) : PickInitialDelay(_random());
        LastScheduledDelay = delay;
        var gen = _generation;
        _pending = _scheduler.Schedule(delay, () =>
        {
            if (gen != _generation || !CanRun) return;
            _pending = null;
            StartBurst();
        });
    }

    private void StartBurst()
    {
        _generation++;
        _initialDone = true;
        IsPlayingBurst = true;
        var kind = PickKind(_random());
        LastKind = kind;
        PlayFrame(Frames(kind, _random()), 0, _generation);
    }

    private void PlayFrame(IReadOnlyList<IdleEyeFrame> frames, int index, long gen)
    {
        if (gen != _generation || !CanRun || index >= frames.Count)
        {
            _pending = null;
            IsPlayingBurst = false;
            SetFrame(null);
            if (gen == _generation) Reconcile();
            return;
        }

        SetFrame(frames[index]);
        _pending = _scheduler.Schedule(frames[index].Duration, () =>
        {
            if (gen != _generation) return;
            PlayFrame(frames, index + 1, gen);
        });
    }

    private void SetFrame(IdleEyeFrame? frame)
    {
        if (CurrentFrame == frame) return;
        CurrentFrame = frame;
        FrameChanged?.Invoke(frame);
    }

    private static TimeSpan Lerp(TimeSpan min, TimeSpan max, double u) =>
        min + TimeSpan.FromTicks((long)((max - min).Ticks * Math.Clamp(u, 0, 0.9999)));
}
