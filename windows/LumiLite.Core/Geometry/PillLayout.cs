using LumiLite.Core.Mascot;

namespace LumiLite.Core.Geometry;

public enum PresentationMode
{
    Idle,
    Peek,
    Alert,
    Briefing,
    Expanded,
}

public enum AlertKind
{
    None,
    Volume,
    Brightness,
    NowPlaying,
    Battery,
    LockKey,
    PomodoroDone,
    Status,
    LumiDeadline,
    WeatherProactive,
}

public sealed record PillLayoutSettings
{
    public double Scale { get; init; } = 1.0;
    public bool LumiEnabled { get; init; } = true;
    public bool LumiClock { get; init; } = true;
    public bool LumiCalm { get; init; }
    public double CardWidth { get; init; } = 440;
    public double CardHeight { get; init; } = 360;
    public DockEdge DockEdge { get; init; } = DockEdge.Top;
}

public sealed record PillLayoutSpec(double BodyWidth, double BodyHeight, double CornerRadius, double ShadowMargin, ExpandDirection Direction)
{
    public SizeD BodySize => new(BodyWidth, BodyHeight);

    /// <summary>Total window size in physical pixels for the given DPI scale (1.0 = 96 DPI).</summary>
    public SizeD WindowSize(double dpiScale, double userScale) =>
        new SizeD(BodyWidth + ShadowMargin * 2, BodyHeight + ShadowMargin * 2).Scaled(dpiScale * userScale);
}

/// <summary>
/// Pill/card sizes for each presentation mode, mirroring macOS <c>NotchGeometryEngine</c>
/// (non-notch "floating pill" branch, which is what every Windows display uses).
/// </summary>
public static class PillLayoutEngine
{
    public const double LiveStripHeight = 34;
    public const double PeekStripHeight = 40;
    public const double BriefingCardWidth = 440;
    public const double BriefingMinHeight = 168;
    public const double BriefingMaxHeight = 368;
    public static readonly SizeD CinematicDeadlineCardSize = new(420, 176);
    public static readonly SizeD StandardDeadlineCardSize = new(392, 96);

    public static double ClampScale(double scale) => Math.Clamp(scale, 0.8, 1.4);

    public static PillLayoutSpec Layout(
        PresentationMode mode,
        PillLayoutSettings settings,
        AlertKind alert = AlertKind.None,
        DeadlineUrgencyTier deadlineTier = DeadlineUrgencyTier.None,
        bool isTimerRunning = false,
        int briefingItemCount = 0)
    {
        var direction = EdgeDocking.ExpandDirectionFor(settings.DockEdge);
        var timerPad = isTimerRunning ? 64.0 : 0.0;
        var sideDocked = settings.DockEdge is DockEdge.Left or DockEdge.Right;

        switch (mode)
        {
            case PresentationMode.Idle:
                if (sideDocked)
                {
                    var compact = (settings.LumiEnabled && settings.LumiClock) || isTimerRunning;
                    return new PillLayoutSpec(50, compact ? 108 : 80, 16, 0, direction);
                }

                var w = Math.Min(504, 140 + (settings.LumiEnabled && settings.LumiClock ? 30 : 0) + timerPad);
                return new PillLayoutSpec(w, LiveStripHeight, 13, 0, direction);

            case PresentationMode.Peek:
                return new PillLayoutSpec(300 + timerPad, PeekStripHeight, 16, 0, direction);

            case PresentationMode.Alert:
                var (size, radius) = AlertSize(alert, deadlineTier, settings.LumiCalm);
                return new PillLayoutSpec(size.Width, size.Height, radius, 0, direction);

            case PresentationMode.Briefing:
                var briefing = BriefingCardSize(briefingItemCount);
                return new PillLayoutSpec(briefing.Width, briefing.Height, 30, 16, direction);

            default:
                var cardW = Math.Clamp(settings.CardWidth, 400, 490);
                var cardH = Math.Clamp(settings.CardHeight, 220, 430);
                return new PillLayoutSpec(cardW, cardH, 32, 18, direction);
        }
    }

    public static (SizeD Size, double Radius) AlertSize(AlertKind alert, DeadlineUrgencyTier tier, bool isCalm) => alert switch
    {
        AlertKind.Volume or AlertKind.Brightness => (new SizeD(290, 40), 16),
        AlertKind.NowPlaying => (new SizeD(360, 56), 24),
        AlertKind.LumiDeadline => tier.IsCinematicCard(isCalm)
            ? (CinematicDeadlineCardSize, 30)
            : (StandardDeadlineCardSize, 28),
        AlertKind.WeatherProactive => (new SizeD(392, 84), 26),
        _ => (new SizeD(340, 48), 22),
    };

    /// <summary>Briefing card grows with up to 4 agenda rows (≈ 50pt per row) between min/max height.</summary>
    public static SizeD BriefingCardSize(int itemCount)
    {
        var rows = Math.Clamp(itemCount, 0, 4);
        var height = Math.Clamp(BriefingMinHeight + rows * 50, BriefingMinHeight, BriefingMaxHeight);
        return new SizeD(BriefingCardWidth, height);
    }
}
