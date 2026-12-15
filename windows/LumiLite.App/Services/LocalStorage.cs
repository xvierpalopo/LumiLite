using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using LumiLite.Core.Campus;
using LumiLite.Core.Geometry;
using LumiLite.Core.Social;

namespace LumiLite.App.Services;

public sealed record AppSettings
{
    public DockEdge DockEdge { get; init; } = DockEdge.Top;
    public double DockOffset { get; init; }
    public bool LumiCalm { get; init; }
    public string MascotPreset { get; init; } = "Classic";
    public CampusKind Campus { get; init; } = CampusKind.UI;
    public bool ShareStudy { get; init; }
}

/// <summary>Per-user storage under %LOCALAPPDATA%\LumiLite (unpackaged apps have no ApplicationData).</summary>
public static class LocalStorage
{
    public static string Root
    {
        get
        {
            var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LumiLite");
            Directory.CreateDirectory(dir);
            return dir;
        }
    }

    public static AppSettings LoadSettings()
    {
        try
        {
            var path = Path.Combine(Root, "settings.json");
            return File.Exists(path) ? JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(path)) ?? new AppSettings() : new AppSettings();
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
        {
            return new AppSettings();
        }
    }

    public static void SaveSettings(AppSettings settings) => WriteAtomic("settings.json", JsonSerializer.Serialize(settings));

    public static LocalStudyLedger LoadLedger()
    {
        var path = Path.Combine(Root, "study-ledger.json");
        return LocalStudyLedger.Deserialize(File.Exists(path) ? File.ReadAllText(path) : null);
    }

    public static void SaveLedger(LocalStudyLedger ledger) => WriteAtomic("study-ledger.json", ledger.Serialize());

    internal static void WriteAtomic(string name, string contents)
    {
        var path = Path.Combine(Root, name);
        var tmp = path + ".tmp";
        File.WriteAllText(tmp, contents);
        File.Move(tmp, path, overwrite: true);
    }
}

/// <summary>
/// Secrets (SeeLumi session, Moodle security key) encrypted with DPAPI for the current Windows
/// user. Plaintext passwords are never written anywhere.
/// </summary>
public static class SecretStore
{
    private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("LumiLite.Windows.v1");

    public static void Save(string name, string secret)
    {
        var blob = ProtectedData.Protect(Encoding.UTF8.GetBytes(secret), Entropy, DataProtectionScope.CurrentUser);
        var path = Path.Combine(LocalStorage.Root, name + ".bin");
        var tmp = path + ".tmp";
        File.WriteAllBytes(tmp, blob);
        File.Move(tmp, path, overwrite: true);
    }

    public static string? Load(string name)
    {
        var path = Path.Combine(LocalStorage.Root, name + ".bin");
        if (!File.Exists(path)) return null;
        try
        {
            return Encoding.UTF8.GetString(ProtectedData.Unprotect(File.ReadAllBytes(path), Entropy, DataProtectionScope.CurrentUser));
        }
        catch (CryptographicException)
        {
            Delete(name);
            return null;
        }
    }

    public static void Delete(string name)
    {
        var path = Path.Combine(LocalStorage.Root, name + ".bin");
        if (File.Exists(path)) File.Delete(path);
    }
}

public sealed class DpapiSessionStore : ISessionStore
{
    private const string Name = "seelumi-session";
    public void Save(SocialSession session) => SecretStore.Save(Name, session.Serialize());
    public SocialSession? Load() => SocialSession.Deserialize(SecretStore.Load(Name));
    public void Delete() => SecretStore.Delete(Name);
}
