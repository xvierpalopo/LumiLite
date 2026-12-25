using System.Runtime.InteropServices;

namespace LumiLite.App.Interop;

/// <summary>
/// One window subclass that turns Win32 broadcast messages into events, so nothing polls:
/// <c>WM_CLIPBOARDUPDATE</c> (via <c>AddClipboardFormatListener</c>), <c>WM_WTSSESSION_CHANGE</c>
/// (screen lock/unlock via <c>WTSRegisterSessionNotification</c>) and <c>WM_POWERBROADCAST</c> (sleep/resume).
/// It also keeps the window frameless: the borderless presenter leaves a dialog frame that Windows paints in the
/// classic style (a light 3 px line around the pill) once a window region is set.
/// </summary>
internal sealed class WindowMessageHub : IDisposable
{
    private const uint WM_NCCALCSIZE = 0x0083;
    private const uint WM_NCPAINT = 0x0085;
    private const uint WM_NCACTIVATE = 0x0086;
    private const uint WM_CLIPBOARDUPDATE = 0x031D;
    private const uint WM_WTSSESSION_CHANGE = 0x02B1;
    private const uint WM_POWERBROADCAST = 0x0218;
    private const int WTS_SESSION_LOCK = 0x7;
    private const int WTS_SESSION_UNLOCK = 0x8;
    private const int PBT_APMSUSPEND = 0x4;
    private const int PBT_APMRESUMESUSPEND = 0x7;
    private const int PBT_APMRESUMEAUTOMATIC = 0x12;
    private const int NOTIFY_FOR_THIS_SESSION = 0;
    private static readonly UIntPtr SubclassId = new(0x4C756D69); // "Lumi"

    private readonly IntPtr _hwnd;
    private readonly SubclassProc _proc;
    private bool _clipboardListening;
    private bool _disposed;

    public WindowMessageHub(IntPtr hwnd)
    {
        _hwnd = hwnd;
        _proc = WndProc; // Kept in a field so the delegate is never collected while subclassed.
        SetWindowSubclass(hwnd, _proc, SubclassId, UIntPtr.Zero);
        WTSRegisterSessionNotification(hwnd, NOTIFY_FOR_THIS_SESSION);
    }

    public event Action? ClipboardUpdated;
    public event Action? SessionLocked;
    public event Action? SessionUnlocked;
    public event Action? Suspending;
    public event Action? Resumed;

    public bool IsLocked { get; private set; }

    public void SetClipboardListening(bool enabled)
    {
        if (enabled == _clipboardListening) return;
        _clipboardListening = enabled ? AddClipboardFormatListener(_hwnd) : !RemoveClipboardFormatListener(_hwnd);
    }

    private IntPtr WndProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam, UIntPtr id, UIntPtr refData)
    {
        switch (msg)
        {
            case WM_NCCALCSIZE when wParam != IntPtr.Zero:
            case WM_NCPAINT:
                return IntPtr.Zero; // The client area is the whole window, so there is no frame to measure or paint.
            case WM_NCACTIVATE:
                return DefSubclassProc(hwnd, msg, wParam, new IntPtr(-1)); // -1: change state without repainting a frame.
            case WM_CLIPBOARDUPDATE:
                ClipboardUpdated?.Invoke();
                break;
            case WM_WTSSESSION_CHANGE when wParam.ToInt32() == WTS_SESSION_LOCK:
                IsLocked = true;
                SessionLocked?.Invoke();
                break;
            case WM_WTSSESSION_CHANGE when wParam.ToInt32() == WTS_SESSION_UNLOCK:
                IsLocked = false;
                SessionUnlocked?.Invoke();
                break;
            case WM_POWERBROADCAST when wParam.ToInt32() == PBT_APMSUSPEND:
                Suspending?.Invoke();
                break;
            case WM_POWERBROADCAST when wParam.ToInt32() is PBT_APMRESUMEAUTOMATIC or PBT_APMRESUMESUSPEND:
                Resumed?.Invoke();
                break;
        }

        return DefSubclassProc(hwnd, msg, wParam, lParam);
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        SetClipboardListening(false);
        WTSUnRegisterSessionNotification(_hwnd);
        RemoveWindowSubclass(_hwnd, _proc, SubclassId);
    }

    private delegate IntPtr SubclassProc(IntPtr hWnd, uint uMsg, IntPtr wParam, IntPtr lParam, UIntPtr uIdSubclass, UIntPtr dwRefData);

    [DllImport("comctl32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetWindowSubclass(IntPtr hWnd, SubclassProc pfnSubclass, UIntPtr uIdSubclass, UIntPtr dwRefData);

    [DllImport("comctl32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool RemoveWindowSubclass(IntPtr hWnd, SubclassProc pfnSubclass, UIntPtr uIdSubclass);

    [DllImport("comctl32.dll")]
    private static extern IntPtr DefSubclassProc(IntPtr hWnd, uint uMsg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AddClipboardFormatListener(IntPtr hwnd);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool RemoveClipboardFormatListener(IntPtr hwnd);

    [DllImport("wtsapi32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool WTSRegisterSessionNotification(IntPtr hWnd, int dwFlags);

    [DllImport("wtsapi32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool WTSUnRegisterSessionNotification(IntPtr hWnd);
}
