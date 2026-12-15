namespace LumiLite.Core.Geometry;

/// <summary>Four-edge magnetic docking (parity with macOS <c>NotchDockEdge</c>).</summary>
public enum DockEdge
{
    Top,
    Bottom,
    Left,
    Right,
}

public enum ExpandDirection
{
    Down,
    Up,
    Right,
    Left,
}

public sealed record EdgeSnapResult(DockEdge Edge, double Offset, bool SnappedToCenter, RectD IndicatorFrame);

/// <summary>
/// Pure docking math for the Windows floating pill. Windows has no hardware notch, so the
/// "physical notch" snap of the macOS build becomes a magnetic snap to the top-center of the
/// monitor. All coordinates use Windows screen space (Y grows downward). <c>monitorBounds</c>
/// is the full monitor rectangle and <c>workArea</c> excludes the taskbar / app bars
/// (the equivalent of <c>SHAppBarMessage(ABM_GETTASKBARPOS)</c> used by Lumi for Windows).
/// </summary>
public static class EdgeDocking
{
    public const double TopCenterMagneticPullThreshold = 32;
    public const double IndicatorThickness = 6;
    public const double EdgeInset = 12;

    public static ExpandDirection ExpandDirectionFor(DockEdge edge) => edge switch
    {
        DockEdge.Top => ExpandDirection.Down,
        DockEdge.Bottom => ExpandDirection.Up,
        DockEdge.Left => ExpandDirection.Right,
        DockEdge.Right => ExpandDirection.Left,
        _ => ExpandDirection.Down,
    };

    public static bool IsHorizontal(DockEdge edge) => edge is DockEdge.Top or DockEdge.Bottom;

    /// <summary>
    /// Inclusive hit test with extra tolerance on the docked screen edge, so a cursor pushed flush
    /// against the edge of the monitor still counts as inside the pill.
    /// </summary>
    public static bool IsPointInsideHitbox(
        PointD point,
        RectD rect,
        DockEdge dockEdge,
        double edgeTolerance = 2.0,
        double innerTolerance = 0.5)
    {
        if (rect.IsEmpty)
        {
            return false;
        }

        var leftTol = dockEdge == DockEdge.Left ? edgeTolerance : innerTolerance;
        var rightTol = dockEdge == DockEdge.Right ? edgeTolerance : innerTolerance;
        var topTol = dockEdge == DockEdge.Top ? edgeTolerance : innerTolerance;
        var bottomTol = dockEdge == DockEdge.Bottom ? edgeTolerance : innerTolerance;

        return point.X >= rect.Left - leftTol
            && point.X <= rect.Right + rightTol
            && point.Y >= rect.Top - topTol
            && point.Y <= rect.Bottom + bottomTol;
    }

    public static EdgeSnapResult SnapToNearestEdge(
        PointD capsuleCenter,
        SizeD capsuleSize,
        RectD monitorBounds,
        RectD workArea,
        double centerSnapThreshold = TopCenterMagneticPullThreshold)
    {
        var x = Math.Clamp(capsuleCenter.X, monitorBounds.Left, monitorBounds.Right);
        var y = Math.Clamp(capsuleCenter.Y, monitorBounds.Top, monitorBounds.Bottom);

        var candidates = new (DockEdge Edge, double Distance)[]
        {
            (DockEdge.Top, y - monitorBounds.Top),
            (DockEdge.Bottom, monitorBounds.Bottom - y),
            (DockEdge.Left, x - monitorBounds.Left),
            (DockEdge.Right, monitorBounds.Right - x),
        };

        var best = candidates[0];
        foreach (var candidate in candidates)
        {
            if (candidate.Distance < best.Distance)
            {
                best = candidate;
            }
        }

        var rawOffset = IsHorizontal(best.Edge) ? x - monitorBounds.CenterX : y - monitorBounds.CenterY;
        var offset = ClampStoredEdgePosition(best.Edge, rawOffset, capsuleSize, monitorBounds, workArea);

        var snapped = false;
        if (best.Edge == DockEdge.Top && Math.Abs(offset) <= centerSnapThreshold)
        {
            offset = 0;
            snapped = true;
        }

        return new EdgeSnapResult(best.Edge, offset, snapped, IndicatorFrame(best.Edge, offset, capsuleSize, monitorBounds));
    }

    public static double ClampStoredEdgePosition(
        DockEdge edge,
        double offset,
        SizeD capsuleSize,
        RectD monitorBounds,
        RectD workArea)
    {
        if (IsHorizontal(edge))
        {
            var half = capsuleSize.Width / 2.0 + EdgeInset;
            var min = workArea.Left + half;
            var max = workArea.Right - half;
            var raw = monitorBounds.CenterX + offset;
            var clamped = min <= max ? Math.Clamp(raw, min, max) : workArea.CenterX;
            return Math.Round(clamped - monitorBounds.CenterX);
        }
        else
        {
            var half = Math.Min(Math.Max(capsuleSize.Height / 2.0, 48.0), Math.Max(48.0, workArea.Height * 0.35));
            var min = workArea.Top + half;
            var max = workArea.Bottom - half;
            var raw = monitorBounds.CenterY + offset;
            var clamped = min <= max ? Math.Clamp(raw, min, max) : workArea.CenterY;
            return Math.Round(clamped - monitorBounds.CenterY);
        }
    }

    /// <summary>
    /// Window frame for a pill of <paramref name="size"/> docked to <paramref name="edge"/>.
    /// The pill hugs the work area so it never sits underneath the taskbar.
    /// </summary>
    public static RectD FrameFor(DockEdge edge, double offset, SizeD size, RectD monitorBounds, RectD workArea)
    {
        var clampedOffset = ClampStoredEdgePosition(edge, offset, size, monitorBounds, workArea);
        double x, y;
        switch (edge)
        {
            case DockEdge.Top:
                x = monitorBounds.CenterX + clampedOffset - size.Width / 2.0;
                y = workArea.Top;
                break;
            case DockEdge.Bottom:
                x = monitorBounds.CenterX + clampedOffset - size.Width / 2.0;
                y = workArea.Bottom - size.Height;
                break;
            case DockEdge.Left:
                x = workArea.Left;
                y = monitorBounds.CenterY + clampedOffset - size.Height / 2.0;
                break;
            default:
                x = workArea.Right - size.Width;
                y = monitorBounds.CenterY + clampedOffset - size.Height / 2.0;
                break;
        }

        return new RectD(x, y, size.Width, size.Height).Rounded();
    }

    public static RectD IndicatorFrame(DockEdge edge, double offset, SizeD capsuleSize, RectD monitorBounds)
    {
        var capsuleLength = IsHorizontal(edge) ? capsuleSize.Width : capsuleSize.Height;
        var length = Math.Min(220, Math.Max(110, capsuleLength));
        return edge switch
        {
            DockEdge.Top => new RectD(Math.Round(monitorBounds.CenterX + offset - length / 2.0), monitorBounds.Top, length, IndicatorThickness),
            DockEdge.Bottom => new RectD(Math.Round(monitorBounds.CenterX + offset - length / 2.0), monitorBounds.Bottom - IndicatorThickness, length, IndicatorThickness),
            DockEdge.Left => new RectD(monitorBounds.Left, Math.Round(monitorBounds.CenterY + offset - length / 2.0), IndicatorThickness, length),
            _ => new RectD(monitorBounds.Right - IndicatorThickness, Math.Round(monitorBounds.CenterY + offset - length / 2.0), IndicatorThickness, length),
        };
    }
}
