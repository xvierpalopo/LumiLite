using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using LumiLite.Core.Appearance;
using LumiLite.Core.Campus;
using LumiLite.Core.Geometry;
using LumiLite.Core.Mascot;
using LumiLite.Core.Productivity;
using LumiLite.Core.Schedule;
using LumiLite.Core.Social;
using LumiLite.Core.Weather;

namespace LumiLite.App.Services;

/// <summary>Plain preferences only. Secrets (tokens, keys, sessions) never go here; they live in <see cref="SecretStore"/>.</summary>
public sealed record AppSettings
{
    public DockEdge DockEdge { get; init; } = DockEdge.Top;
    public double DockOffset { get; init; }
    public bool LumiCalm { get; init; }
    public string MascotPreset { get; init; } = "Classic";
    public CampusKind Campus { get; init; } = CampusKind.UI;
    public UIFacultyMode Faculty { get; init; } = UIFacultyMode.Fasilkom;
    public bool IncludeUIEmas3 { get; init; }
    public bool IncludeItbTeams { get; init; }
    public bool ShareStudy { get; init; }
    public ThemeMode Theme { get; init; } = ThemeMode.Dark;
    public double GlassTransparency { get; init; } = ThemeRules.DefaultLiquidGlassTransparency;
    public double HoverDwellSeconds { get; init; } = 0.45;
    public bool ProactiveWeatherAlerts { get; init; } = true;
    public HashSet<string> DeliveredWeatherAlerts { get; init; } = [];
    public bool ClipboardHistory { get; init; } = true;
    public AppLanguage Language { get; init; } = AppLanguage.Id;
}

/// <summary>Offline cache of the last successful campus sync (schedule + deadlines only, no credentials).</summary>
public sealed record CampusCache
{
    public CampusKind Campus { get; init; }
    public List<ClassSession> Sessions { get; init; } = [];
    public List<AcademicDeadline> Deadlines { get; init; } = [];
    /// <summary>Last lists fetched with a saved Edunex token or Moodle key, shown while offline.</summary>
    public List<AcademicDeadline> EdunexDeadlines { get; init; } = [];
    public List<AcademicDeadline> MoodleKeyDeadlines { get; init; } = [];
    public DateTimeOffset? SyncedAt { get; init; }
    public string? SemesterLabel { get; init; }
    public Dictionary<string, string> StepErrors { get; init; } = [];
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
        try
        {
            var path = Path.Combine(Root, "study-ledger.json");
            return LocalStudyLedger.Deserialize(File.Exists(path) ? File.ReadAllText(path) : null);
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException or FormatException)
        {
            return LocalStudyLedger.Deserialize(null);
        }
    }

    public static void SaveLedger(LocalStudyLedger ledger) => WriteAtomic("study-ledger.json", ledger.Serialize());

    public static CampusCache? LoadCampusCache(CampusKind campus) => Read<CampusCache>($"campus-cache-{campus.ToString().ToLowerInvariant()}.json");

    public static void SaveCampusCache(CampusCache cache) => WriteAtomic($"campus-cache-{cache.Campus.ToString().ToLowerInvariant()}.json", JsonSerializer.Serialize(cache));

    public static void DeleteCampusCache(CampusKind campus)
    {
        var path = Path.Combine(Root, $"campus-cache-{campus.ToString().ToLowerInvariant()}.json");
        if (File.Exists(path)) File.Delete(path);
    }

    public static BmkgPlace? LoadBmkgPlace() => Read<BmkgPlace>("bmkg-place.json");

    public static void SaveBmkgPlace(BmkgPlace place) => WriteAtomic("bmkg-place.json", JsonSerializer.Serialize(place));

    public static List<ShelfItem> LoadShelf() => Read<List<ShelfItem>>("file-shelf.json") ?? [];

    public static void SaveShelf(IEnumerable<ShelfItem> items) => WriteAtomic("file-shelf.json", JsonSerializer.Serialize(items));

    private static T? Read<T>(string name)
        where T : class
    {
        try
        {
            var path = Path.Combine(Root, name);
            return File.Exists(path) ? JsonSerializer.Deserialize<T>(File.ReadAllText(path)) : null;
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException or NotSupportedException)
        {
            return null;
        }
    }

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
