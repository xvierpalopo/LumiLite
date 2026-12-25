using System.Runtime.InteropServices;

namespace LumiLite.App.Interop;

/// <summary>
/// Minimal Win32 surface for the floating pill. Mirrors what Lumi for Windows imports
/// (SetWindowRgn, DwmSetWindowAttribute, GetWindowLongPtrW/SetWindowLongPtrW, GetCursorPos,
/// GetLastInputInfo) without subprocesses or polling loops.
/// </summary>
internal static class NativeMethods
{
    public const int GWL_STYLE = -16;
    public const int GWL_EXSTYLE = -20;
    private const long FrameStyles = 0x00C00000L | 0x00040000L;              // WS_CAPTION (border + dialog frame), WS_THICKFRAME
    private const long FrameExStyles = 0x1L | 0x100L | 0x200L | 0x20000L;    // DLGMODALFRAME, WINDOWEDGE, CLIENTEDGE, STATICEDGE
    private const uint SWP_REFRAME = 0x0001 | 0x0002 | 0x0004 | 0x0010 | 0x0020; // NOSIZE, NOMOVE, NOZORDER, NOACTIVATE, FRAMECHANGED
    public const long WS_EX_TOOLWINDOW = 0x00000080L;
    public const long WS_EX_APPWINDOW = 0x00040000L;

    public const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
    public const int DWMWA_BORDER_COLOR = 34;
    public const int DWMWCP_DONOTROUND = 1;
    public const uint DWMWA_COLOR_NONE = 0xFFFFFFFE;

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct LASTINPUTINFO
    {
        public uint cbSize;
        public uint dwTime;
    }

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW", SetLastError = true)]
    public static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW", SetLastError = true)]
    public static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int x, int y, int cx, int cy, uint flags);

    [DllImport("user32.dll")]
    public static extern int SetWindowRgn(IntPtr hWnd, IntPtr hRgn, [MarshalAs(UnmanagedType.Bool)] bool bRedraw);

    [DllImport("gdi32.dll")]
    public static extern IntPtr CreateRoundRectRgn(int x1, int y1, int x2, int y2, int cx, int cy);

    [DllImport("gdi32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool DeleteObject(IntPtr hObject);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool GetCursorPos(out POINT lpPoint);

    [DllImport("user32.dll")]
    public static extern uint GetDpiForWindow(IntPtr hwnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref uint value, int size);

    /// <summary>Hide from the taskbar and Alt+Tab (tool window), like Tauri's <c>skip_taskbar</c>.</summary>
    public static void MakeToolWindow(IntPtr hwnd)
    {
        var ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64();
        ex = (ex | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW;
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(ex));
    }

    /// <summary>
    /// The borderless presenter still leaves a dialog frame on the window. Once a window region is set Windows paints
    /// it in the classic style: a light 3 px line around the pill. Strip it so the client area fills the window.
    /// </summary>
    public static void RemoveFrame(IntPtr hwnd)
    {
        SetWindowLongPtr(hwnd, GWL_STYLE, new IntPtr(GetWindowLongPtr(hwnd, GWL_STYLE).ToInt64() & ~FrameStyles));
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64() & ~FrameExStyles));
        SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, SWP_REFRAME);
    }

    /// <summary>We draw our own pill shape, so turn off Windows 11 auto rounding and the accent border.</summary>
    public static void DisableDwmChrome(IntPtr hwnd)
    {
        var corner = DWMWCP_DONOTROUND;
        DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref corner, sizeof(int));
        var border = DWMWA_COLOR_NONE;
        DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, ref border, sizeof(uint));
    }

    /// <summary>
    /// Clips the window to a rounded rectangle. Everything outside the region is click-through
    /// at the OS level, so there is no cursor polling to toggle click-through.
    /// </summary>
    public static void ApplyRoundedRegion(IntPtr hwnd, int width, int height, int radius)
    {
        var region = CreateRoundRectRgn(0, 0, width + 1, height + 1, radius * 2, radius * 2);
        if (region == IntPtr.Zero) return;
        if (SetWindowRgn(hwnd, region, true) == 0)
        {
            // The system owns the region only when SetWindowRgn succeeds; free it on failure.
            DeleteObject(region);
        }
    }

    public static (int X, int Y) CursorPosition() => GetCursorPos(out var p) ? (p.X, p.Y) : (0, 0);

    public static double DpiScale(IntPtr hwnd)
    {
        var dpi = GetDpiForWindow(hwnd);
        return dpi == 0 ? 1.0 : dpi / 96.0;
    }

    public static double IdleSeconds()
    {
        var info = new LASTINPUTINFO { cbSize = (uint)Marshal.SizeOf<LASTINPUTINFO>() };
        if (!GetLastInputInfo(ref info)) return 0;
        return unchecked((uint)Environment.TickCount - info.dwTime) / 1000.0;
    }
}
