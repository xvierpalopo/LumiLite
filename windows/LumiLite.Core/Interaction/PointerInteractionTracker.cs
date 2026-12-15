using LumiLite.Core.Geometry;

namespace LumiLite.Core.Interaction;

public enum PointerActionKind
{
    None,
    BeginDrag,
    UpdateDrag,
    EndDrag,
    DirectExpandClick,
}

public readonly record struct PointerAction(PointerActionKind Kind, PointD Start = default, PointD Current = default)
{
    public static readonly PointerAction None = new(PointerActionKind.None);
}

/// <summary>Deterministic click-vs-drag tracker (6 px threshold, parity with macOS).</summary>
public sealed class PointerInteractionTracker
{
    public const double DefaultDragThreshold = 6.0;

    private PointD? _down;

    public PointerInteractionTracker(double dragThreshold = DefaultDragThreshold)
    {
        DragThreshold = Math.Max(1.0, dragThreshold);
    }

    public double DragThreshold { get; }
    public bool IsTracking { get; private set; }
    public bool IsDragging { get; private set; }

    public PointerAction PointerDown(PointD screenPoint)
    {
        IsTracking = true;
        IsDragging = false;
        _down = screenPoint;
        return PointerAction.None;
    }

    public PointerAction PointerMoved(PointD screenPoint)
    {
        if (!IsTracking || _down is not { } start)
        {
            return PointerAction.None;
        }

        if (IsDragging)
        {
            return new PointerAction(PointerActionKind.UpdateDrag, start, screenPoint);
        }

        if (start.DistanceTo(screenPoint) > DragThreshold)
        {
            IsDragging = true;
            return new PointerAction(PointerActionKind.BeginDrag, start, screenPoint);
        }

        return PointerAction.None;
    }

    public PointerAction PointerUp(PointD screenPoint)
    {
        if (!IsTracking)
        {
            return PointerAction.None;
        }

        var wasDragging = IsDragging;
        var start = _down ?? screenPoint;
        Cancel();
        return wasDragging
            ? new PointerAction(PointerActionKind.EndDrag, start, screenPoint)
            : new PointerAction(PointerActionKind.DirectExpandClick, start, screenPoint);
    }

    public void Cancel()
    {
        IsTracking = false;
        IsDragging = false;
        _down = null;
    }
}
