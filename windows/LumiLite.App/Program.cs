using System.Runtime.CompilerServices;
using LumiLite.App.Diagnostics;
using Microsoft.UI.Dispatching;
using Microsoft.Windows.ApplicationModel.DynamicDependency;

namespace LumiLite.App;

/// <summary>
/// Custom entry point (XAML's generated Main is disabled in the .csproj). Order matters: crash logging first,
/// then the Windows App Runtime bootstrap, and only then any WinUI type. A failure at any step shows a native
/// dialog and lands in <c>%LOCALAPPDATA%\LumiLite\crash.log</c>.
/// </summary>
public static class Program
{
    // Keep in sync with Microsoft.WindowsAppSDK in LumiLite.App.csproj and with installer/LumiLite.iss.
    internal const string WindowsAppSdkLabel = "1.8";
    private const uint WindowsAppSdkMajorMinor = 0x00010008;

    // Runtime MSIX version that ships with Microsoft.WindowsAppSDK 1.8.260921001 (8000.994.2142.0),
    // from WindowsAppSDK-VersionInfo.json in the Microsoft.WindowsAppSDK.Runtime package.
    private const ulong MinRuntimeVersion = 0x1F4003E2085E0000;

    [STAThread]
    private static int Main()
    {
        CrashGuard.Install();

        if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 17763))
        {
            CrashGuard.ReportUnsupportedOs();
            return 1;
        }

        try
        {
            if (!Bootstrap.TryInitialize(WindowsAppSdkMajorMinor, string.Empty, new PackageVersion(MinRuntimeVersion),
                    Bootstrap.InitializeOptions.None, out var hr))
            {
                CrashGuard.ReportMissingWindowsAppRuntime(hr);
                return 1;
            }
        }
        catch (Exception ex)
        {
            // Typically Microsoft.WindowsAppRuntime.Bootstrap.dll missing from the install folder.
            CrashGuard.ReportStartupFailure("Windows App Runtime bootstrap", ex);
            return 1;
        }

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
        finally
        {
            Bootstrap.Shutdown();
        }
    }

    // Separate, non-inlined method so no WinUI type is touched before the bootstrap above has succeeded.
    [MethodImpl(MethodImplOptions.NoInlining)]
    private static void StartXaml()
    {
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Microsoft.UI.Xaml.Application.Start(_ =>
        {
            try
            {
                SynchronizationContext.SetSynchronizationContext(
                    new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
                _ = new App();
            }
            catch (Exception ex)
            {
                // App.xaml resources (XamlControlsResources / LumiLite.pri) failed to load.
                CrashGuard.ReportStartupFailure("Loading App.xaml", ex);
                Environment.Exit(1);
            }
        });
    }
}
