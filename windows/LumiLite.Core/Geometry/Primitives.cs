namespace LumiLite.Core.Geometry;

/// <summary>Platform-agnostic point in Windows screen space (physical or DIP pixels, Y grows downward).</summary>
public readonly record struct PointD(double X, double Y)
{
    public double DistanceTo(PointD other) => Math.Sqrt(Math.Pow(other.X - X, 2) + Math.Pow(other.Y - Y, 2));
}

public readonly record struct SizeD(double Width, double Height)
{
    public SizeD Scaled(double factor) => new(Width * factor, Height * factor);
}

/// <summary>Axis-aligned rectangle in Windows screen space (Y grows downward, like Win32 <c>RECT</c>).</summary>
public readonly record struct RectD(double X, double Y, double Width, double Height)
{
    public double Left => X;
    public double Top => Y;
    public double Right => X + Width;
    public double Bottom => Y + Height;
    public double CenterX => X + Width / 2.0;
    public double CenterY => Y + Height / 2.0;
    public PointD Center => new(CenterX, CenterY);
    public SizeD Size => new(Width, Height);
    public bool IsEmpty => Width <= 0 || Height <= 0;

    public static RectD FromLTRB(double left, double top, double right, double bottom) =>
        new(left, top, Math.Max(0, right - left), Math.Max(0, bottom - top));

    public static RectD CenteredAt(PointD center, SizeD size) =>
        new(center.X - size.Width / 2.0, center.Y - size.Height / 2.0, size.Width, size.Height);

    /// <summary>Rounds every edge to whole pixels (matches Win32 <c>SetWindowPos</c> integer coordinates).</summary>
    public RectD Rounded() =>
        new(Math.Round(X), Math.Round(Y), Math.Round(Width), Math.Round(Height));
}
