using LumiLite.Core.Appearance;
using LumiLite.Core.Productivity;
using Microsoft.UI.Composition;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Xaml;
using Microsoft.Win32;
using WinRT;

namespace LumiLite.App.Services;

/// <summary>Launch at login through <c>HKCU\...\Run</c>: works for unpackaged apps and needs no admin rights.</summary>
public static class LaunchAtLoginService
{
    private static string ExePath => Environment.ProcessPath ?? Path.Combine(AppContext.BaseDirectory, "LumiLite.exe");

    public static bool IsEnabled()
    {
        using var key = Registry.CurrentUser.OpenSubKey(LaunchAtLogin.RunKeyPath, writable: false);
        return LaunchAtLogin.IsRegisteredFor(key?.GetValue(LaunchAtLogin.ValueName) as string, ExePath);
    }

    public static void SetEnabled(bool enabled)
    {
        using var key = Registry.CurrentUser.CreateSubKey(LaunchAtLogin.RunKeyPath, writable: true);
        if (enabled)
        {
            key.SetValue(LaunchAtLogin.ValueName, LaunchAtLogin.CommandFor(ExePath), RegistryValueKind.String);
        }
        else if (key.GetValue(LaunchAtLogin.ValueName) is not null)
        {
            key.DeleteValue(LaunchAtLogin.ValueName, throwOnMissingValue: false);
        }
    }
}

/// <summary>
/// Native window material. Liquid Glass uses <see cref="DesktopAcrylicController"/> with the transparency slider
/// driving tint/luminosity opacity live; Dark/Light use <see cref="MicaController"/>. When neither is supported
/// (e.g. Windows 10 without composition, or Remote Desktop) the caller paints an opaque surface instead.
/// </summary>
public sealed class GlassBackdropService : IDisposable
{
    private readonly Window _window;
    private readonly SystemBackdropConfiguration _config = new() { IsInputActive = true };
    private DesktopAcrylicController? _acrylic;
    private MicaController? _mica;

    public GlassBackdropService(Window window)
    {
        _window = window;
        _window.Activated += (_, e) => _config.IsInputActive = true; // Keep the material while the pill is not focused.
    }

    /// <summary>Returns false when no system backdrop could be applied (caller must use a solid surface).</summary>
    public bool Apply(ThemeMode mode, double transparency, bool expanded)
    {
        try
        {
            return ApplyCore(mode, transparency, expanded);
        }
        catch (Exception ex)
        {
            // Some GPU drivers, RDP sessions and VMs report support but fail on first use: fall back to a solid surface.
            LumiLite.App.Diagnostics.CrashGuard.Log("System backdrop unavailable, using solid surface", ex);
            Dispose();
            _unsupported = true;
            return false;
        }
    }

    private bool _unsupported;

    private bool ApplyCore(ThemeMode mode, double transparency, bool expanded)
    {
        if (_unsupported) return false;
        _config.Theme = ThemeRules.IsLightSurface(mode) ? SystemBackdropTheme.Light : SystemBackdropTheme.Dark;
        var tokens = ThemeRules.Tokens(mode);
        if (ThemeRules.IsGlass(mode) && DesktopAcrylicController.IsSupported())
        {
            DisposeMica();
            if (_acrylic is null)
            {
                _acrylic = new DesktopAcrylicController { Kind = DesktopAcrylicKind.Thin };
                _acrylic.AddSystemBackdropTarget(_window.As<ICompositionSupportsSystemBackdrop>());
                _acrylic.SetSystemBackdropConfiguration(_config);
            }

            var (tint, luminosity) = ThemeRules.GlassOpacities(mode, transparency, expanded);
            var surface = Hex.ToColor(tokens.SurfaceHex);
            _acrylic.TintColor = Windows.UI.Color.FromArgb(255, surface.R, surface.G, surface.B);
            _acrylic.TintOpacity = tint;
            _acrylic.LuminosityOpacity = luminosity;
            _acrylic.FallbackColor = surface;
            return true;
        }

        DisposeAcrylic();
        if (!ThemeRules.IsGlass(mode) && MicaController.IsSupported())
        {
            if (_mica is null)
            {
                _mica = new MicaController { Kind = MicaKind.Base };
                _mica.AddSystemBackdropTarget(_window.As<ICompositionSupportsSystemBackdrop>());
                _mica.SetSystemBackdropConfiguration(_config);
            }

            return true;
        }

        DisposeMica();
        return false;
    }

    private void DisposeAcrylic()
    {
        _acrylic?.Dispose();
        _acrylic = null;
    }

    private void DisposeMica()
    {
        _mica?.Dispose();
        _mica = null;
    }

    public void Dispose()
    {
        DisposeAcrylic();
        DisposeMica();
    }
}

public static class Hex
{
    /// <summary>Parses <c>#RRGGBB</c> or <c>#AARRGGBB</c>.</summary>
    public static Windows.UI.Color ToColor(string hex)
    {
        var h = hex.TrimStart('#');
        byte P(int i) => Convert.ToByte(h.Substring(i, 2), 16);
        return h.Length == 8 ? Windows.UI.Color.FromArgb(P(0), P(2), P(4), P(6)) : Windows.UI.Color.FromArgb(255, P(0), P(2), P(4));
    }
}
