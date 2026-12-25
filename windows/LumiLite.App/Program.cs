using System.Runtime.CompilerServices;
using LumiLite.App.Diagnostics;
using Microsoft.UI.Dispatching;

namespace LumiLite.App;

/// <summary>
/// Custom entry point (XAML's generated Main is disabled in the .csproj). Order matters: crash logging first,
/// OS version check next, and only then any WinUI type. The app ships self-contained with the .NET 9 and
/// Windows App SDK 1.8 runtimes side-by-side, so no dynamic runtime bootstrap is needed. A failure at any step
/// shows a native dialog and lands in <c>%LOCALAPPDATA%\LumiLite\crash.log</c>.
/// </summary>
public static class Program
{
    // Keep in sync with Microsoft.WindowsAppSDK in LumiLite.App.csproj (referenced by CrashGuard).
    internal const string WindowsAppSdkLabel = "1.8";

    [STAThread]
    private static int Main()
    {
        CrashGuard.Install();

        if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 17763))
        {
            CrashGuard.ReportUnsupportedOs();
            return 1;
        }

        // Launch at login plus a manual start must not leave two pills writing the same settings.
        using var instance = new Mutex(initiallyOwned: true, @"Local\LumiLite.SingleInstance", out var isFirst);
        if (!isFirst) return 0;

        try
        {
            StartXaml();
            return 0;
        }
        catch (Exception ex)
        {
            CrashGuard.ReportStartupFailure("WinUI startup", ex);
            return 1;
        }
    }

    // Separate, non-inlined method so no WinUI type is loaded before CrashGuard and the OS check run.
    [MethodImpl(MethodImplOptions.NoInlining)]
    private static void StartXaml()
    {
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Microsoft.UI.Xaml.Application.Start(p =>
        {
            try
            {
                SynchronizationContext.SetSynchronizationContext(
                    new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
                _ = new App();
            }
            catch (Exception ex)
            {
                // App.xaml resources (XamlControlsResources / resources.pri) failed to load.
                CrashGuard.ReportStartupFailure("Loading App.xaml", ex);
                Environment.Exit(1);
            }
        });
    }
}
