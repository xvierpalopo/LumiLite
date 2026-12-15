using LumiLite.App.Sync;
using Microsoft.UI.Xaml;

namespace LumiLite.App;

public partial class App : Application
{
    private PillWindow? _window;

    public App()
    {
        InitializeComponent();
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        // A sync window's temp profile is deleted on every teardown path; this also clears any left by a crash or kill.
        EphemeralWebSyncWindow.PurgeStaleFolders();
        _window = new PillWindow();
        _window.Activate();
    }
}
