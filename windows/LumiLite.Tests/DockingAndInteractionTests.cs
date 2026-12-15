using LumiLite.Core.Geometry;
using LumiLite.Core.Interaction;
using LumiLite.Core.Mascot;

namespace LumiLite.Tests;

public class DockingAndInteractionTests
{
    // 1920x1080 monitor with a 48 px bottom taskbar.
    private static readonly RectD Monitor = new(0, 0, 1920, 1080);
    private static readonly RectD WorkArea = new(0, 0, 1920, 1032);
    private static readonly SizeD Pill = new(170, 34);

    [Fact]
    public void SnapsToTopCenterWhenReleasedNearTopMiddle()
    {
        var result = EdgeDocking.SnapToNearestEdge(new PointD(975, 20), Pill, Monitor, WorkArea);
        Assert.Equal(DockEdge.Top, result.Edge);
        Assert.True(result.SnappedToCenter);
        Assert.Equal(0, result.Offset);
    }

    [Fact]
    public void KeepsTopOffsetOutsideMagneticThreshold()
    {
        var result = EdgeDocking.SnapToNearestEdge(new PointD(1400, 10), Pill, Monitor, WorkArea);
        Assert.Equal(DockEdge.Top, result.Edge);
        Assert.False(result.SnappedToCenter);
        Assert.Equal(440, result.Offset);
    }

    [Theory]
    [InlineData(960, 1070, DockEdge.Bottom)]
    [InlineData(5, 540, DockEdge.Left)]
    [InlineData(1915, 300, DockEdge.Right)]
    public void SnapsToNearestEdge(double x, double y, DockEdge expected)
    {
        Assert.Equal(expected, EdgeDocking.SnapToNearestEdge(new PointD(x, y), Pill, Monitor, WorkArea).Edge);
    }

    [Fact]
    public void BottomDockedFrameSitsAboveTaskbar()
    {
        var frame = EdgeDocking.FrameFor(DockEdge.Bottom, 0, Pill, Monitor, WorkArea);
        Assert.Equal(WorkArea.Bottom, frame.Bottom);
        Assert.True(frame.Bottom <= 1032);
        Assert.Equal(Monitor.CenterX, frame.CenterX);
    }

    [Fact]
    public void ClampKeepsPillInsideWorkAreaWithInset()
    {
        var offset = EdgeDocking.ClampStoredEdgePosition(DockEdge.Top, 5000, Pill, Monitor, WorkArea);
        var frame = EdgeDocking.FrameFor(DockEdge.Top, offset, Pill, Monitor, WorkArea);
        Assert.Equal(WorkArea.Right - EdgeDocking.EdgeInset, frame.Right);
    }

    [Fact]
    public void SideDockClampUsesMinimumHalfHeight()
    {
        var offset = EdgeDocking.ClampStoredEdgePosition(DockEdge.Left, -5000, new SizeD(50, 80), Monitor, WorkArea);
        Assert.Equal(48 - Monitor.CenterY, offset);
    }

    [Fact]
    public void LeftTaskbarShiftsLeftDockedFrame()
    {
        var work = new RectD(62, 0, 1858, 1080);
        var frame = EdgeDocking.FrameFor(DockEdge.Left, 0, new SizeD(50, 80), Monitor, work);
        Assert.Equal(62, frame.Left);
    }

    [Fact]
    public void IndicatorLengthIsClamped()
    {
        Assert.Equal(110, EdgeDocking.IndicatorFrame(DockEdge.Top, 0, new SizeD(50, 34), Monitor).Width);
        Assert.Equal(220, EdgeDocking.IndicatorFrame(DockEdge.Bottom, 0, new SizeD(400, 34), Monitor).Width);
        Assert.Equal(EdgeDocking.IndicatorThickness, EdgeDocking.IndicatorFrame(DockEdge.Right, 0, Pill, Monitor).Width);
    }

    [Fact]
    public void HitboxIsInclusiveOnDockedEdge()
    {
        var rect = new RectD(800, 0, 320, 34);
        Assert.True(EdgeDocking.IsPointInsideHitbox(new PointD(900, -1.5), rect, DockEdge.Top));
        Assert.False(EdgeDocking.IsPointInsideHitbox(new PointD(900, 36), rect, DockEdge.Top));
        Assert.True(EdgeDocking.IsPointInsideHitbox(new PointD(1120, 10), rect, DockEdge.Top));
        Assert.False(EdgeDocking.IsPointInsideHitbox(new PointD(900, 10), new RectD(0, 0, 0, 0), DockEdge.Top));
    }

    [Theory]
    [InlineData(DockEdge.Top, ExpandDirection.Down)]
    [InlineData(DockEdge.Bottom, ExpandDirection.Up)]
    [InlineData(DockEdge.Left, ExpandDirection.Right)]
    [InlineData(DockEdge.Right, ExpandDirection.Left)]
    public void ExpandDirectionFollowsEdge(DockEdge edge, ExpandDirection expected) =>
        Assert.Equal(expected, EdgeDocking.ExpandDirectionFor(edge));

    [Fact]
    public void PointerTrackerSeparatesClickFromDrag()
    {
        var t = new PointerInteractionTracker();
        t.PointerDown(new PointD(10, 10));
        Assert.Equal(PointerActionKind.None, t.PointerMoved(new PointD(13, 13)).Kind);
        Assert.Equal(PointerActionKind.DirectExpandClick, t.PointerUp(new PointD(13, 13)).Kind);

        t.PointerDown(new PointD(10, 10));
        Assert.Equal(PointerActionKind.BeginDrag, t.PointerMoved(new PointD(20, 10)).Kind);
        Assert.Equal(PointerActionKind.UpdateDrag, t.PointerMoved(new PointD(30, 10)).Kind);
        var end = t.PointerUp(new PointD(40, 10));
        Assert.Equal(PointerActionKind.EndDrag, end.Kind);
        Assert.Equal(new PointD(10, 10), end.Start);
        Assert.False(t.IsTracking);
    }

    [Fact]
    public void PointerUpWithoutDownIsIgnored() =>
        Assert.Equal(PointerActionKind.None, new PointerInteractionTracker().PointerUp(new PointD(1, 1)).Kind);

    [Fact]
    public void HoverRequiresFullDwellBeforeExpanding()
    {
        var t0 = DateTimeOffset.UnixEpoch;
        var hover = new HoverIntentController();
        Assert.Equal(TimeSpan.FromMilliseconds(450), hover.Dwell);
        hover.PointerEntered(t0);
        Assert.Equal(t0.AddMilliseconds(450), hover.NextDeadline);
        Assert.Equal(HoverIntent.None, hover.Evaluate(t0.AddMilliseconds(449)));
        Assert.Equal(HoverIntent.Expand, hover.Evaluate(t0.AddMilliseconds(450)));
        Assert.True(hover.IsExpanded);
    }

    [Theory]
    [InlineData(0.05, 0.15)]
    [InlineData(0.45, 0.45)]
    [InlineData(9.0, 3.0)]
    public void HoverDwellIsClampedToMacRange(double requested, double expected) =>
        Assert.Equal(TimeSpan.FromSeconds(expected), new HoverIntentController(TimeSpan.FromSeconds(requested)).Dwell);

    [Fact]
    public void SingleClickExpandsImmediatelyFromIdle()
    {
        var hover = new HoverIntentController();
        hover.PointerEntered(DateTimeOffset.UnixEpoch);
        Assert.Equal(HoverIntent.Expand, hover.Click());
        Assert.True(hover.IsExpanded);
        Assert.Null(hover.NextDeadline);
    }

    [Fact]
    public void LeavingDuringDwellCancelsExpansion()
    {
        var t0 = DateTimeOffset.UnixEpoch;
        var hover = new HoverIntentController();
        hover.PointerEntered(t0);
        hover.PointerExited(t0.AddMilliseconds(300));
        Assert.Equal(HoverIntent.None, hover.Evaluate(t0.AddSeconds(2)));
        Assert.Null(hover.NextDeadline);
    }

    [Fact]
    public void CollapseAfterGraceAndReentryCancelsCollapse()
    {
        var t0 = DateTimeOffset.UnixEpoch;
        var hover = new HoverIntentController();
        Assert.Equal(HoverIntent.Expand, hover.Click());
        hover.PointerExited(t0);
        hover.PointerEntered(t0.AddMilliseconds(200));
        Assert.Equal(HoverIntent.None, hover.Evaluate(t0.AddSeconds(1)));

        hover.PointerExited(t0.AddSeconds(2));
        Assert.Equal(HoverIntent.None, hover.Evaluate(t0.AddMilliseconds(2300)));
        Assert.Equal(HoverIntent.Collapse, hover.Evaluate(t0.AddMilliseconds(2400)));
        Assert.Equal(HoverIntent.None, hover.ForceCollapse());
    }

    [Theory]
    [InlineData(PresenceState.Online, 299, PresenceState.Online)]
    [InlineData(PresenceState.Online, 300, PresenceState.Idle)]
    [InlineData(PresenceState.Idle, 30, PresenceState.Idle)]
    [InlineData(PresenceState.Idle, 5, PresenceState.Online)]
    [InlineData(PresenceState.Dnd, 900, PresenceState.Dnd)]
    public void AutoIdleTransitions(PresenceState from, double idle, PresenceState expected) =>
        Assert.Equal(expected, IdlePresenceMachine.Next(from, idle));

    [Fact]
    public void IdlePillSizes()
    {
        var spec = PillLayoutEngine.Layout(PresentationMode.Idle, new PillLayoutSettings());
        Assert.Equal(170, spec.BodyWidth);
        Assert.Equal(34, spec.BodyHeight);
        Assert.Equal(13, spec.CornerRadius);

        var timer = PillLayoutEngine.Layout(PresentationMode.Idle, new PillLayoutSettings(), isTimerRunning: true);
        Assert.Equal(234, timer.BodyWidth);

        var side = PillLayoutEngine.Layout(PresentationMode.Idle, new PillLayoutSettings { DockEdge = DockEdge.Right, LumiClock = false });
        Assert.Equal((50d, 80d), (side.BodyWidth, side.BodyHeight));
        Assert.Equal(ExpandDirection.Left, side.Direction);
    }

    [Fact]
    public void DeadlineAlertUsesCinematicCardUnlessCalm()
    {
        var cinematic = PillLayoutEngine.Layout(PresentationMode.Alert, new PillLayoutSettings(), AlertKind.LumiDeadline, DeadlineUrgencyTier.Due1h);
        Assert.Equal((420d, 176d, 30d), (cinematic.BodyWidth, cinematic.BodyHeight, cinematic.CornerRadius));

        var calm = PillLayoutEngine.Layout(PresentationMode.Alert, new PillLayoutSettings { LumiCalm = true }, AlertKind.LumiDeadline, DeadlineUrgencyTier.Due1h);
        Assert.Equal((392d, 96d, 28d), (calm.BodyWidth, calm.BodyHeight, calm.CornerRadius));
    }

    [Fact]
    public void ExpandedCardIsClampedAndWindowIncludesShadow()
    {
        var spec = PillLayoutEngine.Layout(PresentationMode.Expanded, new PillLayoutSettings { CardWidth = 900, CardHeight = 100 });
        Assert.Equal(490, spec.BodyWidth);
        Assert.Equal(220, spec.BodyHeight);
        var window = spec.WindowSize(1.5, 1.0);
        Assert.Equal((490 + 36) * 1.5, window.Width);
        Assert.Equal(1.4, PillLayoutEngine.ClampScale(3));
    }

    [Fact]
    public void BriefingCardGrowsWithItems()
    {
        Assert.Equal(168, PillLayoutEngine.BriefingCardSize(0).Height);
        Assert.Equal(368, PillLayoutEngine.BriefingCardSize(4).Height);
        Assert.Equal(368, PillLayoutEngine.BriefingCardSize(10).Height);
    }
}
