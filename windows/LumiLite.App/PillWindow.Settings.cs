using LumiLite.App.Services;
using LumiLite.Core.Appearance;
using LumiLite.Core.Campus;
using LumiLite.Core.Geometry;
using LumiLite.Core.Interaction;
using LumiLite.Core.Mascot;
using LumiLite.Core.Schedule;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace LumiLite.App;

/// <summary>Settings tab: theme + live glass slider, hover dwell, launch at login, campus/faculty (two-step switch), toggles.</summary>
public sealed partial class PillWindow
{
    private void InitializeControls()
    {
        foreach (var preset in MascotPreset.All) PresetBox.Items.Add(preset.Name);
        foreach (var preset in ThemeRules.GlassPresets)
        {
            var button = new Button { Content = preset.Name, Tag = preset.Transparency };
            button.Click += (_, _) => GlassSlider.Value = Math.Round(preset.Transparency * 100);
            GlassPresetPanel.Children.Add(button);
        }

        PresetBox.SelectedItem = (MascotPreset.Find(_settings.MascotPreset) ?? MascotPreset.Default).Name;
        CalmToggle.IsOn = _settings.LumiCalm;
        ThemeBox.SelectedIndex = (int)_settings.Theme;
        GlassSlider.Value = Math.Round(ThemeRules.ClampTransparency(_settings.GlassTransparency) * 100);
        DwellSlider.Value = HoverIntentController.ClampDwell(TimeSpan.FromSeconds(_settings.HoverDwellSeconds)).TotalSeconds;
        LaunchAtLoginToggle.IsOn = LaunchAtLoginService.IsEnabled();
        ProactiveToggle.IsOn = _settings.ProactiveWeatherAlerts;
        ClipboardToggle.IsOn = _settings.ClipboardHistory;
        DockBox.SelectedIndex = (int)_settings.DockEdge;
        UpdateCampusControls();
        RenderClipboard();
    }

    private void UpdateCampusControls()
    {
        SelectWithoutEvents(() =>
        {
            CampusBox.SelectedIndex = (int)_settings.Campus;
            FacultyBox.SelectedIndex = (int)_settings.Faculty;
            Emas3Toggle.IsOn = _settings.IncludeUIEmas3;
            TeamsToggle.IsOn = _settings.IncludeItbTeams;
        });
        var isUI = _settings.Campus == CampusKind.UI;
        FacultyBox.Visibility = isUI ? Visibility.Visible : Visibility.Collapsed;
        // Non-Fasilkom already uses EMAS 3 (and never connects to SCELE); the extra toggle is Fasilkom-only.
        Emas3Toggle.Visibility = isUI && _settings.Faculty == UIFacultyMode.Fasilkom ? Visibility.Visible : Visibility.Collapsed;
        TeamsToggle.Visibility = _settings.Campus == CampusKind.ITB ? Visibility.Visible : Visibility.Collapsed;
    }

    private void SaveSettings(AppSettings next)
    {
        _settings = next;
        LocalStorage.SaveSettings(_settings);
    }

    // MARK: - Appearance

    private void ThemeBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializing || ThemeBox.SelectedItem is not ComboBoxItem { Tag: string tag } || !Enum.TryParse<ThemeMode>(tag, out var mode)) return;
        SaveSettings(_settings with { Theme = mode });
        ApplyTheme();
        UpdateAcademicUi();
        RenderSocialContent();
    }

    private void GlassSlider_ValueChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_initializing) return;
        var t = ThemeRules.ClampTransparency(e.NewValue / 100.0);
        // Live: the acrylic tint/luminosity update immediately while dragging; disk write is debounced.
        _settings = _settings with { GlassTransparency = t };
        _backdrop.Apply(_settings.Theme, t, _hover.IsExpanded);
        Arm(_glassSaveTimer, TimeSpan.FromMilliseconds(250));
    }

    private void DwellSlider_ValueChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_initializing) return;
        var dwell = HoverIntentController.ClampDwell(TimeSpan.FromSeconds(e.NewValue));
        SaveSettings(_settings with { HoverDwellSeconds = dwell.TotalSeconds });
        var wasExpanded = _hover.IsExpanded;
        _hover = new HoverIntentController(dwell);
        if (wasExpanded) _hover.Click();
    }

    private void PresetBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializing || PresetBox.SelectedItem is not string name) return;
        SaveSettings(_settings with { MascotPreset = name });
        RenderEyes();
    }

    private void Calm_Toggled(object sender, RoutedEventArgs e)
    {
        if (_initializing) return;
        SaveSettings(_settings with { LumiCalm = CalmToggle.IsOn });
        UpdateDeadlineUi();
        UpdateEyeAnimatorState();
    }

    private void DockBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializing || DockBox.SelectedItem is not ComboBoxItem { Tag: string tag } || !Enum.TryParse<DockEdge>(tag, out var edge)) return;
        SaveSettings(_settings with { DockEdge = edge, DockOffset = 0 });
        ApplyLayout();
    }

    // MARK: - System

    private void LaunchAtLogin_Toggled(object sender, RoutedEventArgs e)
    {
        if (_initializing) return;
        try
        {
            LaunchAtLoginService.SetEnabled(LaunchAtLoginToggle.IsOn);
            SettingsStatus.Text = LaunchAtLoginToggle.IsOn ? "Lumi Lite will start when you sign in to Windows." : "Launch at login turned off.";
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or System.Security.SecurityException or IOException)
        {
            SelectWithoutEvents(() => LaunchAtLoginToggle.IsOn = LaunchAtLoginService.IsEnabled());
            SettingsStatus.Text = "Windows blocked the startup entry (policy?).";
        }
    }

    private void Proactive_Toggled(object sender, RoutedEventArgs e)
    {
        if (_initializing) return;
        SaveSettings(_settings with { ProactiveWeatherAlerts = ProactiveToggle.IsOn });
    }

    private void Clipboard_Toggled(object sender, RoutedEventArgs e)
    {
        if (_initializing) return;
        SaveSettings(_settings with { ClipboardHistory = ClipboardToggle.IsOn });
        _messages.SetClipboardListening(ClipboardToggle.IsOn);
        if (!ClipboardToggle.IsOn) _clipboard.Clear();
        RenderClipboard();
    }

    // MARK: - Campus

    private async void CampusBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializing || CampusBox.SelectedItem is not ComboBoxItem { Tag: string tag } || !Enum.TryParse<CampusKind>(tag, out var campus)) return;
        if (!await ConfirmCampusSwitchAsync(new CampusSelection(campus, _settings.Faculty))) UpdateCampusControls();
    }

    private async void FacultyBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializing || FacultyBox.SelectedItem is not ComboBoxItem { Tag: string tag } || !Enum.TryParse<UIFacultyMode>(tag, out var faculty)) return;
        if (!await ConfirmCampusSwitchAsync(new CampusSelection(_settings.Campus, faculty))) UpdateCampusControls();
    }

    private void Emas3_Toggled(object sender, RoutedEventArgs e)
    {
        if (_initializing) return;
        SaveSettings(_settings with { IncludeUIEmas3 = Emas3Toggle.IsOn });
        UpdateAcademicUi();
    }

    private void Teams_Toggled(object sender, RoutedEventArgs e)
    {
        if (_initializing) return;
        SaveSettings(_settings with { IncludeItbTeams = TeamsToggle.IsOn });
        UpdateAcademicUi();
    }

    private void ForgetCampus_Click(object sender, RoutedEventArgs e)
    {
        foreach (var name in CampusCredentials.SecretNames(_settings.Campus)) SecretStore.Delete(name);
        LocalStorage.DeleteCampusCache(_settings.Campus);
        _campusCache = null;
        _edunexDeadlines = [];
        _moodleKeyDeadlines = [];
        _syncError = null;
        SettingsStatus.Text = "Campus tokens, keys and cached schedule removed from this PC.";
        UpdateAcademicUi();
        UpdateDeadlineUi();
    }
}
