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
        _window = new PillWindow();
        _window.Activate();
    }
}
