using System.Globalization;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Serialization;
using LumiLite.Core.Mascot;

namespace LumiLite.Core.Weather;

public enum ProactiveWeatherAlertKind
{
    RainyToday,
    HotToday,
    HighUvToday,
}

public enum AlertTone
{
    Info,
    Warn,
    Danger,
}

public sealed record ProactiveWeatherAlert(string Id, ProactiveWeatherAlertKind Kind, string Title, string Subtitle, AlertTone Tone, string DateKey, DateTimeOffset TriggeredAt, bool IsPreview = false)
{
    public string DedupKey => ProactiveWeatherEvaluator.DedupKey(Kind, DateKey);
}

public sealed record ProactiveWeatherThresholds(double RainChance = 0.60, double RainPrecipitationMm = 1.0, double HotTemperatureC = 34.0, double HighUvIndex = 8.0)
{
    public static readonly ProactiveWeatherThresholds Default = new();
}

/// <summary>Everything the Weather tab and the proactive banner need from one Open-Meteo + BMKG refresh.</summary>
public sealed record WeatherSnapshot(
    TimeSpan UtcOffset,
    double? CurrentTemperatureC,
    IReadOnlyList<HourlyForecast> Hourly,
    IReadOnlyList<DailyForecast> Daily,
    IReadOnlyList<RainWindow> RainWindows)
{
    public DailyForecast? Today(DateTimeOffset now) => Daily.FirstOrDefault(d => d.Date == DateOnly.FromDateTime(now.ToOffset(UtcOffset).DateTime));

    public IReadOnlyList<HourlyForecast> HoursOn(DateOnly day) =>
        Hourly.Where(h => DateOnly.FromDateTime(h.Time.ToOffset(UtcOffset).DateTime) == day).OrderBy(h => h.Time).ToList();
}

/// <summary>Daily-deduplicated Rainy / Hot / High-UV alerts (parity with macOS <c>ProactiveWeatherAlertEvaluator</c>).</summary>
public static class ProactiveWeatherEvaluator
{
    public static string DedupKey(ProactiveWeatherAlertKind kind, string dateKey) => $"{kind}|{dateKey}";

    public static string DateKeyFor(DateTimeOffset now, TimeSpan utcOffset) => now.ToOffset(utcOffset).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    public static IReadOnlyList<ProactiveWeatherAlert> Evaluate(WeatherSnapshot snapshot, bool alertsEnabled, IReadOnlySet<string> deliveredKeys, DateTimeOffset now, AppLanguage language = AppLanguage.Id, ProactiveWeatherThresholds? thresholds = null)
    {
        if (!alertsEnabled) return [];
        var th = thresholds ?? ProactiveWeatherThresholds.Default;
        var local = now.ToOffset(snapshot.UtcOffset);
        var tomorrow = new DateTimeOffset(local.Date.AddDays(1), snapshot.UtcOffset);
        var key = DateKeyFor(now, snapshot.UtcOffset);
        var id = language == AppLanguage.Id;
        var remaining = snapshot.Hourly.Where(h => h.Time >= now.AddHours(-1) && h.Time < tomorrow).ToList();
        var today = snapshot.Today(now);
        // Whole-day figures include hours that already passed, so they only stand in when no hourly data is left.
        var dailyOnly = remaining.Count == 0;
        var alerts = new List<ProactiveWeatherAlert>();

        var rainWindow = snapshot.RainWindows.Any(w => w.End >= now && w.Start < tomorrow && (w.MaxChance >= th.RainChance || w.PeakRateMmPerHour >= th.RainPrecipitationMm));
        var rainHour = remaining.Any(h => (h.PrecipitationProbability ?? 0) / 100.0 >= th.RainChance || h.PrecipitationMm >= th.RainPrecipitationMm);
        var rainDaily = dailyOnly && (today?.PrecipitationSumMm ?? 0) >= 2.5 && (today?.PrecipitationProbabilityMax ?? 0) >= (int)Math.Round(th.RainChance * 100);
        if ((rainWindow || rainHour || rainDaily) && !deliveredKeys.Contains(DedupKey(ProactiveWeatherAlertKind.RainyToday, key)))
        {
            alerts.Add(new ProactiveWeatherAlert($"proactive-rain-{key}", ProactiveWeatherAlertKind.RainyToday,
                id ? "Hujan Terpantau Hari Ini" : "Rainy Today",
                id ? "Peluang hujan tinggi pada jam-jam tersisa hari ini. Siapkan payung." : "High chance of rain later today. Pack an umbrella before heading out.",
                AlertTone.Info, key, now));
        }

        var temps = new[] { snapshot.CurrentTemperatureC, dailyOnly ? today?.TempMaxC : null }
            .Concat(remaining.SelectMany(h => new double?[] { h.TemperatureC, h.ApparentTemperatureC }))
            .OfType<double>()
            .ToList();
        if (temps.Count > 0 && temps.Max() >= th.HotTemperatureC && !deliveredKeys.Contains(DedupKey(ProactiveWeatherAlertKind.HotToday, key)))
        {
            var t = (int)Math.Round(temps.Max());
            alerts.Add(new ProactiveWeatherAlert($"proactive-hot-{key}", ProactiveWeatherAlertKind.HotToday,
                id ? $"Cuaca Panas Hari Ini ({t}°C)" : $"Hot Today ({t}°C)",
                id ? $"Suhu puncak mencapai {t}°C. Jaga hidrasi dan pilih jalur teduh." : $"Peak temperature reaches {t}°C. Stay hydrated and stick to shade.",
                AlertTone.Warn, key, now));
        }

        var uvs = new[] { local.Hour < 16 ? today?.UvIndexMax : null }.Concat(remaining.Select(h => h.UvIndex)).OfType<double>().ToList();
        if (uvs.Count > 0 && uvs.Max() >= th.HighUvIndex && !deliveredKeys.Contains(DedupKey(ProactiveWeatherAlertKind.HighUvToday, key)))
        {
            var uv = (int)Math.Round(uvs.Max());
            alerts.Add(new ProactiveWeatherAlert($"proactive-uv-{key}", ProactiveWeatherAlertKind.HighUvToday,
                id ? $"Indeks UV Sangat Tinggi ({uv})" : $"High UV Today (UV {uv})",
                id ? "Gunakan sunscreen atau topi saat beraktivitas di luar ruangan." : "Wear sunscreen or a hat if spending time outdoors today.",
                AlertTone.Danger, key, now));
        }

        return alerts;
    }

    /// <summary>Samples behind the three "Preview Alert" buttons in the Weather tab (never deduplicated or persisted).</summary>
    public static ProactiveWeatherAlert Preview(ProactiveWeatherAlertKind kind, DateTimeOffset now, TimeSpan utcOffset, AppLanguage language = AppLanguage.Id)
    {
        var key = DateKeyFor(now, utcOffset);
        var id = language == AppLanguage.Id;
        return kind switch
        {
            ProactiveWeatherAlertKind.RainyToday => new($"preview-rain-{key}", kind, id ? "Hujan Terpantau Hari Ini" : "Rainy Today",
                id ? "Preview: Peluang hujan 80% sore ini. Siapkan payung sebelum berangkat." : "Preview: 80% chance of rain this afternoon. Pack an umbrella.", AlertTone.Info, key, now, true),
            ProactiveWeatherAlertKind.HotToday => new($"preview-hot-{key}", kind, id ? "Cuaca Panas Hari Ini (35°C)" : "Hot Today (35°C)",
                id ? "Preview: Terasa 35°C siang ini. Jaga hidrasi saat berpindah gedung." : "Preview: Feels like 35°C midday. Stay hydrated between classes.", AlertTone.Warn, key, now, true),
            _ => new($"preview-uv-{key}", kind, id ? "Indeks UV Sangat Tinggi (9)" : "High UV Today (UV 9)",
                id ? "Preview: Indeks UV mencapai 9. Gunakan sunscreen saat keluar ruangan." : "Preview: UV index reaches 9. Wear sunscreen if heading outdoors.", AlertTone.Danger, key, now, true),
        };
    }

    /// <summary>Delivered keys older than today are dropped so the set never grows without bound.</summary>
    public static HashSet<string> PruneDelivered(IEnumerable<string> keys, string todayKey) =>
        keys.Where(k => k.EndsWith("|" + todayKey, StringComparison.Ordinal)).ToHashSet();
}

public sealed record BmkgPlace(
    [property: JsonPropertyName("adm4")] string Adm4,
    [property: JsonPropertyName("village")] string Village,
    [property: JsonPropertyName("lat")] double Latitude,
    [property: JsonPropertyName("lon")] double Longitude,
    [property: JsonPropertyName("cachedAt")] DateTimeOffset CachedAt);

public sealed record WilayahItem([property: JsonPropertyName("code")] string Code, [property: JsonPropertyName("name")] string Name);

/// <summary>
/// Resolves the BMKG ADM4 (kelurahan/desa) code for a coordinate via Nominatim reverse geocoding and the
/// wilayah.id administrative lists (parity with macOS <c>BMKGClient.resolveADM4</c>). Cached for 7 days within 3 km.
/// </summary>
public sealed class BmkgLocator(HttpClient http)
{
    public static readonly TimeSpan CacheLifetime = TimeSpan.FromDays(7);
    public const double MaxCacheDistanceKm = 3.0;

    public static bool IsCacheValid(BmkgPlace? cached, double latitude, double longitude, DateTimeOffset now) =>
        cached is not null && now - cached.CachedAt < CacheLifetime && DistanceKm(cached.Latitude, cached.Longitude, latitude, longitude) <= MaxCacheDistanceKm;

    public async Task<BmkgPlace?> ResolveAsync(double latitude, double longitude, BmkgPlace? cached, CancellationToken ct = default)
    {
        if (IsCacheValid(cached, latitude, longitude, DateTimeOffset.UtcNow)) return cached;
        try
        {
            using var doc = JsonDocument.Parse(await http.GetStringAsync(WeatherEndpoints.NominatimReverse(latitude, longitude), ct).ConfigureAwait(false));
            if (!doc.RootElement.TryGetProperty("address", out var addr) || !string.Equals(Get(addr, "country_code"), "id", StringComparison.OrdinalIgnoreCase)) return null;

            var province = BestMatch(Get(addr, "state"), await ListAsync("provinces.json", ct).ConfigureAwait(false));
            if (province is null) return null;
            var regencies = await ListAsync($"regencies/{province.Code}.json", ct).ConfigureAwait(false);
            var regency = BestMatch(First(addr, "city", "county", "municipality", "region"), regencies) ?? regencies.FirstOrDefault();
            if (regency is null) return null;
            var districts = await ListAsync($"districts/{regency.Code}.json", ct).ConfigureAwait(false);
            var district = BestMatch(First(addr, "city_district", "suburb", "district", "town"), districts) ?? districts.FirstOrDefault();
            if (district is null) return null;
            var villages = await ListAsync($"villages/{district.Code}.json", ct).ConfigureAwait(false);
            var village = BestMatch(First(addr, "village", "neighbourhood", "quarter", "hamlet"), villages) ?? villages.FirstOrDefault();
            return village is null ? null : new BmkgPlace(village.Code, village.Name, latitude, longitude, DateTimeOffset.UtcNow);
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or JsonException)
        {
            return null;
        }
    }

    private async Task<IReadOnlyList<WilayahItem>> ListAsync(string path, CancellationToken ct)
    {
        var response = await http.GetFromJsonAsync<WilayahResponse>(new Uri(new Uri("https://wilayah.id/api/"), path), ct).ConfigureAwait(false);
        return response?.Data ?? [];
    }

    public static WilayahItem? BestMatch(string? query, IReadOnlyList<WilayahItem> items)
    {
        var q = NormalizeAdminName(query ?? string.Empty);
        if (q.Length == 0) return null;
        var exact = items.FirstOrDefault(i => NormalizeAdminName(i.Name) == q);
        if (exact is not null) return exact;

        var queryTokens = q.Split(' ').ToHashSet();
        WilayahItem? best = null;
        var bestScore = 0.0;
        foreach (var item in items)
        {
            var n = NormalizeAdminName(item.Name);
            double score;
            if (n.Contains(q, StringComparison.Ordinal) || q.Contains(n, StringComparison.Ordinal))
            {
                score = 0.85 + Math.Min(n.Length, q.Length) / (double)Math.Max(Math.Max(n.Length, q.Length), 1) * 0.14;
            }
            else
            {
                var tokens = n.Split(' ').ToHashSet();
                var overlap = queryTokens.Intersect(tokens).Count();
                score = overlap == 0 ? 0 : overlap / (double)Math.Max(queryTokens.Count, tokens.Count);
            }

            if (score > bestScore)
            {
                bestScore = score;
                best = item;
            }
        }

        return bestScore >= 0.4 ? best : null;
    }

    public static string NormalizeAdminName(string raw)
    {
        var s = raw.ToLowerInvariant().Replace("daerah khusus ibukota ", "dki ", StringComparison.Ordinal).Replace("daerah istimewa ", "di ", StringComparison.Ordinal);
        foreach (var prefix in new[] { "kota administrasi ", "kabupaten administrasi ", "kota ", "kabupaten ", "kab. ", "kecamatan ", "kec. ", "kelurahan ", "kel. ", "desa " })
        {
            if (s.StartsWith(prefix, StringComparison.Ordinal)) s = s[prefix.Length..];
        }

        var cleaned = new string(s.Select(c => char.IsLetterOrDigit(c) ? c : ' ').ToArray());
        return string.Join(' ', cleaned.Split(' ', StringSplitOptions.RemoveEmptyEntries));
    }

    public static double DistanceKm(double lat1, double lon1, double lat2, double lon2)
    {
        const double R = 6371.0;
        static double Rad(double d) => d * Math.PI / 180;
        var dLat = Rad(lat2 - lat1);
        var dLon = Rad(lon2 - lon1);
        var a = Math.Sin(dLat / 2) * Math.Sin(dLat / 2) + Math.Cos(Rad(lat1)) * Math.Cos(Rad(lat2)) * Math.Sin(dLon / 2) * Math.Sin(dLon / 2);
        return 2 * R * Math.Asin(Math.Min(1, Math.Sqrt(a)));
    }

    private static string? Get(JsonElement addr, string key) =>
        addr.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static string? First(JsonElement addr, params string[] keys) => keys.Select(k => Get(addr, k)).FirstOrDefault(v => !string.IsNullOrWhiteSpace(v));

    private sealed record WilayahResponse([property: JsonPropertyName("data")] List<WilayahItem> Data);
}
