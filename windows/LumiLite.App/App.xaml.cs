using LumiLite.App.Diagnostics;
using LumiLite.App.Sync;
using Microsoft.UI.Xaml;

namespace LumiLite.App;

public partial class App : Application
{
    private PillWindow? _window;
    private bool _started;

    public App()
    {
        InitializeComponent();
        UnhandledException += OnUnhandledException;
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        try
        {
            // A sync window's temp profile is deleted on every teardown path; this also clears any left by a crash or kill.
            EphemeralWebSyncWindow.PurgeStaleFolders();
            _window = new PillWindow();
            _window.Activate();
            _started = true;
        }
        catch (Exception ex)
        {
            CrashGuard.ReportStartupFailure("Creating the main window", ex);
            Exit();
        }
    }

    private void OnUnhandledException(object sender, Microsoft.UI.Xaml.UnhandledExceptionEventArgs e)
    {
        e.Handled = true;
        if (!_started)
        {
            CrashGuard.ReportStartupFailure("Startup", e.Exception);
            Exit();
            return;
        }

        // After startup a single failed handler should not close the pill; keep a trace for bug reports.
        CrashGuard.Log("Application.UnhandledException", e.Exception, e.Message);
    }
}
