using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;

namespace LumiLite.App.Diagnostics;

/// <summary>
/// Last line of defence against a silent exit: every fatal error is appended to
/// <c>%LOCALAPPDATA%\LumiLite\crash.log</c> and shown once in a native <c>MessageBoxW</c>
/// (no WinUI dependency, so it still works when the Windows App Runtime itself is missing).
/// </summary>
internal static class CrashGuard
{
    private const string Title = "Lumi Lite";
    private const string WindowsAppRuntimeUrl = "https://aka.ms/windowsappsdk/1.8/latest/windowsappruntimeinstall-x64.exe";
    private const string IssuesUrl = "https://github.com/xvierpalopo/LumiLite/issues";
    private const long MaxLogBytes = 512 * 1024;
    private const int REGDB_E_CLASSNOTREG = unchecked((int)0x80040154);

    private static readonly object Gate = new();
    private static int _dialogShown;

    public static string LogPath { get; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LumiLite", "crash.log");

    public static void Install()
    {
        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
        {
            var ex = e.ExceptionObject as Exception ?? new InvalidOperationException(e.ExceptionObject?.ToString());
            Log("AppDomain.UnhandledException", ex);
            ShowOnce($"Lumi Lite hit an unexpected error and has to close.\n\n{ex.GetType().Name}: {ex.Message}\n\n{Footer()}");
        };
        TaskScheduler.UnobservedTaskException += (_, e) =>
        {
            Log("TaskScheduler.UnobservedTaskException", e.Exception);
            e.SetObserved(); // A failed background request must not take the app down.
        };
    }

    public static void ReportUnsupportedOs()
    {
        Log("Startup", null, $"Unsupported Windows version {Environment.OSVersion.Version}.");
        ShowOnce($"Lumi Lite needs Windows 10 version 1809 (build 17763) or newer.\n\nThis PC runs Windows {Environment.OSVersion.Version}.\n\n{Footer()}");
    }

    public static void ReportMissingWindowsAppRuntime(int hr)
    {
        Log("Windows App Runtime bootstrap", null, $"Bootstrap.TryInitialize failed: HRESULT 0x{hr:X8}.");
        ShowOnce(
            $"Lumi Lite could not start the Windows App Runtime {Program.WindowsAppSdkLabel} (x64) (error 0x{hr:X8}).\n\n" +
            "It is usually missing or older than this version of Lumi Lite needs. Run LumiLite-Setup.exe again, " +
            "or install it yourself from:\n" + WindowsAppRuntimeUrl + "\n\n" + Footer());
    }

    public static void ReportStartupFailure(string stage, Exception ex)
    {
        Log(stage, ex);
        var hint = LooksLikeMissingRuntime(ex)
            ? $"A Windows component Lumi Lite depends on is missing. Run LumiLite-Setup.exe again, or install the Windows App Runtime {Program.WindowsAppSdkLabel} (x64) from:\n{WindowsAppRuntimeUrl}\n\n"
            : string.Empty;
        ShowOnce($"Lumi Lite could not start ({stage}).\n\n{ex.GetType().Name}: {ex.Message}\n\n{hint}{Footer()}");
    }

    /// <summary>Appends one entry; never throws (a broken log must not hide the original error).</summary>
    public static void Log(string context, Exception? ex, string? detail = null)
    {
        try
        {
            var sb = new StringBuilder()
                .AppendLine($"==== {DateTimeOffset.Now:yyyy-MM-dd HH:mm:ss zzz}  {context}")
                .AppendLine($"Lumi Lite {AppVersion()} | Windows {Environment.OSVersion.Version} | " +
                            $"{RuntimeInformation.ProcessArchitecture} | {RuntimeInformation.FrameworkDescription}")
                .AppendLine($"Base directory: {AppContext.BaseDirectory}");
            if (detail is not null) sb.AppendLine(detail);
            if (ex is not null) sb.AppendLine($"HRESULT 0x{ex.HResult:X8}").AppendLine(ex.ToString());
            sb.AppendLine();

            lock (Gate)
            {
                Directory.CreateDirectory(Path.GetDirectoryName(LogPath)!);
                if (File.Exists(LogPath) && new FileInfo(LogPath).Length > MaxLogBytes) File.Delete(LogPath);
                File.AppendAllText(LogPath, sb.ToString());
            }
        }
        catch
        {
            // Nothing sensible left to do.
        }
    }

    private static bool LooksLikeMissingRuntime(Exception ex)
    {
        for (var e = ex; e is not null; e = e.InnerException)
        {
            if (e is DllNotFoundException or FileNotFoundException or TypeInitializationException ||
                e.HResult == REGDB_E_CLASSNOTREG)
            {
                return true;
            }
        }

        return false;
    }

    private static string Footer() =>
        $"Details were saved to:\n{LogPath}\n\nPlease attach that file when you report the problem at {IssuesUrl}.";

    private static string AppVersion() =>
        Assembly.GetEntryAssembly()?.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "unknown";

    private static void ShowOnce(string message)
    {
        if (Interlocked.Exchange(ref _dialogShown, 1) != 0) return;
        try
        {
            MessageBoxW(IntPtr.Zero, message, Title, MB_OK | MB_ICONERROR | MB_SETFOREGROUND | MB_TOPMOST);
        }
        catch
        {
            // user32 unavailable (e.g. Server Core): the log file still has everything.
        }
    }

    private const uint MB_OK = 0x0;
    private const uint MB_ICONERROR = 0x10;
    private const uint MB_SETFOREGROUND = 0x10000;
    private const uint MB_TOPMOST = 0x40000;

    [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int MessageBoxW(IntPtr hWnd, string text, string caption, uint type);
}
