namespace LumiLite.Core.Interaction;

public enum HoverIntent
{
    None,
    Expand,
    Collapse,
}

/// <summary>
/// Event-driven hover intent with a 0.45 s dwell before expanding and a 0.40 s
/// grace before collapsing (parity with macOS). There is no cursor polling: the host calls
/// <see cref="PointerEntered"/> / <see cref="PointerExited"/> from window events and arms a
/// single one-shot timer for <see cref="NextDeadline"/>, then calls <see cref="Evaluate"/>.
/// </summary>
public sealed class HoverIntentController
{
    public static readonly TimeSpan DefaultDwell = TimeSpan.FromSeconds(0.45);
    public static readonly TimeSpan DefaultCollapseGrace = TimeSpan.FromSeconds(0.40);
    public static readonly TimeSpan MinDwell = TimeSpan.FromSeconds(0.15);
    public static readonly TimeSpan MaxDwell = TimeSpan.FromSeconds(3.0);

    private DateTimeOffset? _expandAt;
    private DateTimeOffset? _collapseAt;

    public HoverIntentController(TimeSpan? dwell = null, TimeSpan? collapseGrace = null)
    {
        Dwell = ClampDwell(dwell ?? DefaultDwell);
        CollapseGrace = TimeSpan.FromTicks(Math.Clamp((collapseGrace ?? DefaultCollapseGrace).Ticks, TimeSpan.FromSeconds(0.1).Ticks, TimeSpan.FromSeconds(2).Ticks));
    }

    public static TimeSpan ClampDwell(TimeSpan dwell) => TimeSpan.FromTicks(Math.Clamp(dwell.Ticks, MinDwell.Ticks, MaxDwell.Ticks));

    public TimeSpan Dwell { get; }
    public TimeSpan CollapseGrace { get; }
    public bool IsExpanded { get; private set; }
    public bool IsPointerInside { get; private set; }

    public DateTimeOffset? NextDeadline => _expandAt ?? _collapseAt;

    public void PointerEntered(DateTimeOffset now)
    {
        IsPointerInside = true;
        _collapseAt = null;
        if (!IsExpanded)
        {
            _expandAt = now + Dwell;
        }
    }

    public void PointerExited(DateTimeOffset now)
    {
        IsPointerInside = false;
        _expandAt = null;
        if (IsExpanded)
        {
            _collapseAt = now + CollapseGrace;
        }
    }

    /// <summary>Immediate expand from a click (no dwell).</summary>
    public HoverIntent Click()
    {
        _expandAt = null;
        _collapseAt = null;
        if (IsExpanded)
        {
            return HoverIntent.None;
        }

        IsExpanded = true;
        return HoverIntent.Expand;
    }

    /// <summary>App deactivation / virtual desktop switch collapses immediately.</summary>
    public HoverIntent ForceCollapse()
    {
        _expandAt = null;
        _collapseAt = null;
        if (!IsExpanded)
        {
            return HoverIntent.None;
        }

        IsExpanded = false;
        return HoverIntent.Collapse;
    }

    public HoverIntent Evaluate(DateTimeOffset now)
    {
        if (_expandAt is { } expandAt && now >= expandAt && IsPointerInside)
        {
            _expandAt = null;
            IsExpanded = true;
            return HoverIntent.Expand;
        }

        if (_collapseAt is { } collapseAt && now >= collapseAt && !IsPointerInside)
        {
            _collapseAt = null;
            IsExpanded = false;
            return HoverIntent.Collapse;
        }

        return HoverIntent.None;
    }
}
