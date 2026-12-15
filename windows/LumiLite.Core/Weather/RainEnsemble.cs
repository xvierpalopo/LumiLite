using System.Globalization;
using System.Text.Json;

namespace LumiLite.Core.Weather;

public enum RainIntensity
{
    Light,
    Moderate,
    Heavy,
}

public static class RainIntensityText
{
    public static string Label(this RainIntensity i) => i switch
    {
        RainIntensity.Light => "Light Rain",
        RainIntensity.Moderate => "Moderate Rain",
        _ => "Heavy Rain",
    };

    public static string ShortWord(this RainIntensity i) => i switch
    {
        RainIntensity.Light => "light",
        RainIntensity.Moderate => "moderate",
        _ => "heavy",
    };
}

public sealed record OpenMeteoMinuteSlot(DateTimeOffset Time, IReadOnlyList<double> ModelPrecipitationsMm);

public sealed record BmkgForecastSlot(DateTimeOffset Time, double Precipitation3hMm, int WeatherCode, string DescriptionEn)
{
    public bool IsWet => WeatherCode >= 60;
}

public sealed record MergedRainSlot(DateTimeOffset Time, double MedianMm, double Chance, int SourceCount)
{
    public bool IsWet => MedianMm >= RainEnsembleEngine.WetThresholdMmPer15Min;
}

public sealed record RainWindow(
    DateTimeOffset Start,
    DateTimeOffset End,
    double PeakRateMmPerHour,
    double MaxChance,
    RainIntensity Intensity,
    int AgreeingSources,
    int TotalSources)
{
    public bool IsConfident => MaxChance >= RainEnsembleEngine.ConfidentChanceThreshold;
}

public sealed record RainAlertSummary(string Headline, string Detail, RainWindow? Window, string? UmbrellaClassPrompt);

/// <summary>BMKG + six-model Open-Meteo ensemble (lumi-spec §3.1), ported from macOS <c>RainEnsembleEngine</c>.</summary>
public static class RainEnsembleEngine
{
    public const double WetThresholdMmPer15Min = 0.12;
    public const double ConfidentChanceThreshold = 0.7;
    public static readonly TimeSpan BmkgMatchWindow = TimeSpan.FromSeconds(5400);
    public static readonly TimeSpan SlotDuration = TimeSpan.FromMinutes(15);

    public static IReadOnlyList<MergedRainSlot> Merge(IEnumerable<OpenMeteoMinuteSlot> openMeteo, IReadOnlyList<BmkgForecastSlot> bmkg)
    {
        var merged = new List<MergedRainSlot>();
        foreach (var slot in openMeteo)
        {
            var sources = slot.ModelPrecipitationsMm.ToList();
            if (FindNearestBmkg(slot.Time, bmkg) is { } nearest)
            {
                sources.Add(Math.Max(nearest.Precipitation3hMm / 12.0, nearest.IsWet ? WetThresholdMmPer15Min : 0.0));
            }

            if (sources.Count == 0)
            {
                continue;
            }

            var wet = sources.Count(v => v >= WetThresholdMmPer15Min);
            merged.Add(new MergedRainSlot(slot.Time, Median(sources), (double)wet / sources.Count, sources.Count));
        }

        return merged;
    }

    public static IReadOnlyList<RainWindow> DetectRainWindows(IEnumerable<MergedRainSlot> slots)
    {
        var windows = new List<RainWindow>();
        var current = new List<MergedRainSlot>();
        var dry = 0;

        void Flush()
        {
            if (current.Count == 0)
            {
                return;
            }

            var peak = current.Max(s => s.MedianMm * 4.0);
            var maxChance = current.Max(s => s.Chance);
            var total = current.Max(s => s.SourceCount);
            var agreeing = total > 0 ? Math.Max(1, Math.Min(total, (int)Math.Round(maxChance * total, MidpointRounding.AwayFromZero))) : 0;
            windows.Add(new RainWindow(current[0].Time, current[^1].Time + SlotDuration, peak, maxChance, ClassifyIntensity(peak), agreeing, total));
            current.Clear();
        }

        foreach (var slot in slots.OrderBy(s => s.Time))
        {
            if (slot.IsWet)
            {
                dry = 0;
                current.Add(slot);
            }
            else if (current.Count > 0)
            {
                dry++;
                if (dry >= 2)
                {
                    Flush();
                    dry = 0;
                }
            }
        }

        Flush();
        return windows;
    }

    public static RainIntensity ClassifyIntensity(double mmPerHour) =>
        mmPerHour < 2.5 ? RainIntensity.Light : mmPerHour < 7.5 ? RainIntensity.Moderate : RainIntensity.Heavy;

    public static RainAlertSummary BuildAlert(
        IReadOnlyList<RainWindow> windows,
        DateTimeOffset now,
        string? upcomingClassName = null,
        DateTimeOffset? upcomingClassStart = null)
    {
        var relevant = windows.Where(w => w.End > now && w.Start <= now.AddHours(8)).ToList();
        var primary = relevant.FirstOrDefault(w => w.IsConfident) ?? relevant.FirstOrDefault();

        string? umbrella = null;
        if (upcomingClassName is not null && upcomingClassStart is { } classStart && classStart >= now && classStart <= now.AddHours(3))
        {
            var overlap = windows.Any(w => w.Start <= classStart.AddHours(1) && w.End >= classStart.AddMinutes(-30));
            if (overlap)
            {
                umbrella = $"Bring an umbrella to {upcomingClassName}";
            }
        }

        if (primary is null)
        {
            return new RainAlertSummary("No rain expected for the next 8 hours", "Clear conditions across ensemble forecasts.", null, umbrella);
        }

        var end = primary.End.ToString("HH:mm", CultureInfo.InvariantCulture);
        var agreement = primary.TotalSources > 1
            ? $"{primary.AgreeingSources} of {primary.TotalSources} forecasts"
            : $"{(int)Math.Round(primary.MaxChance * 100)}% model agreement";

        string headline;
        if (primary.Start <= now)
        {
            var minutesLeft = Math.Max(1, (primary.End - now).TotalMinutes);
            headline = primary.IsConfident
                ? $"Raining now ({primary.Intensity.ShortWord()}). It should stop {RelativeMinutesText(minutesLeft)}, around {end}."
                : $"{primary.Intensity.Label()} possible now ({agreement}), until about {end}.";
        }
        else
        {
            var when = RelativeMinutesText(Math.Max(1, (primary.Start - now).TotalMinutes));
            headline = primary.IsConfident
                ? $"Rain {when} ({primary.Intensity.ShortWord()}), easing around {end}."
                : $"{primary.Intensity.Label()} possible {when} ({agreement}), until about {end}.";
        }

        return new RainAlertSummary(headline, agreement, primary, umbrella);
    }

    public static string RelativeMinutesText(double minutes)
    {
        if (minutes <= 3) return "in a few minutes";
        if (minutes < 50)
        {
            var rounded = Math.Max(5, (int)Math.Round(minutes / 5.0, MidpointRounding.AwayFromZero) * 5);
            return $"in {rounded} minutes";
        }

        if (minutes < 80) return "in about an hour";
        var halfHours = Math.Round(minutes / 30.0, MidpointRounding.AwayFromZero) / 2.0;
        return halfHours % 1 == 0
            ? $"in about {(int)halfHours} hours"
            : $"in about {(int)Math.Floor(halfHours)}½ hours";
    }

    public static double Median(IReadOnlyCollection<double> values)
    {
        if (values.Count == 0) return 0;
        var sorted = values.OrderBy(v => v).ToArray();
        var mid = sorted.Length / 2;
        return sorted.Length % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2.0 : sorted[mid];
    }

    private static BmkgForecastSlot? FindNearestBmkg(DateTimeOffset time, IReadOnlyList<BmkgForecastSlot> bmkg)
    {
        BmkgForecastSlot? nearest = null;
        var smallest = double.MaxValue;
        foreach (var slot in bmkg)
        {
            var diff = Math.Abs((time - slot.Time).TotalSeconds);
            if (diff <= BmkgMatchWindow.TotalSeconds && diff < smallest)
            {
                smallest = diff;
                nearest = slot;
            }
        }

        return nearest;
    }
}

public static class WeatherCodes
{
    /// <summary>Rainy WMO code predicate (<c>OU</c>): 51–67, 80–82, ≥ 95.</summary>
    public static bool IsRainCode(int code) => code is >= 51 and <= 67 or >= 80 and <= 82 || code >= 95;
}

public static class WeatherEndpoints
{
    public const string OpenMeteoModels = "ecmwf_ifs025,gfs_seamless,icon_seamless,ukmo_seamless,jma_seamless,meteofrance_seamless";
    public static readonly TimeSpan AlertCheckInterval = TimeSpan.FromMinutes(10);
    public static readonly TimeSpan CacheLifetime = TimeSpan.FromMinutes(20);
    public static readonly TimeSpan LocationRefresh = TimeSpan.FromMinutes(30);

    public static Uri OpenMeteoEnsemble(double latitude, double longitude) => new(
        "https://api.open-meteo.com/v1/forecast?" +
        $"latitude={F(latitude)}&longitude={F(longitude)}&models={OpenMeteoModels}" +
        "&minutely_15=precipitation&forecast_minutely_15=48&past_days=2&forecast_days=7" +
        "&current=temperature_2m" +
        "&hourly=temperature_2m,weather_code,precipitation_probability,precipitation,uv_index,apparent_temperature,cloud_cover,relative_humidity_2m,wind_speed_10m" +
        "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,uv_index_max" +
        "&timezone=auto");

    public static Uri BmkgForecast(string adm4) =>
        new($"https://api.bmkg.go.id/publik/prakiraan-cuaca?adm4={Uri.EscapeDataString(adm4)}");

    public static Uri NominatimReverse(double latitude, double longitude) =>
        new($"https://nominatim.openstreetmap.org/reverse?lat={F(latitude)}&lon={F(longitude)}&format=jsonv2&zoom=14&accept-language=id");

    private static string F(double v) => v.ToString("0.#####", CultureInfo.InvariantCulture);
}

public static class BmkgParser
{
    private static readonly TimeSpan Wib = TimeSpan.FromHours(7);

    /// <summary>Flattens <c>data[0].cuaca[][]</c> into forecast slots (naive timestamps are WIB).</summary>
    public static IReadOnlyList<BmkgForecastSlot> Parse(string json)
    {
        var result = new List<BmkgForecastSlot>();
        using var doc = JsonDocument.Parse(json);
        if (!doc.RootElement.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Array || data.GetArrayLength() == 0)
        {
            return result;
        }

        if (!data[0].TryGetProperty("cuaca", out var cuaca) || cuaca.ValueKind != JsonValueKind.Array)
        {
            return result;
        }

        foreach (var group in cuaca.EnumerateArray())
        {
            if (group.ValueKind != JsonValueKind.Array) continue;
            foreach (var item in group.EnumerateArray())
            {
                var raw = Str(item, "datetime") ?? Str(item, "local_datetime");
                if (ParseDate(raw) is not { } time) continue;
                result.Add(new BmkgForecastSlot(time, Num(item, "tp"), (int)Num(item, "weather"), Str(item, "weather_desc_en") ?? string.Empty));
            }
        }

        return result;
    }

    public static DateTimeOffset? ParseDate(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        if (raw.EndsWith('Z') || raw.Contains('+') || (raw.Length > 19 && raw.LastIndexOf('-') > 10))
        {
            if (DateTimeOffset.TryParse(raw, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var iso)) return iso;
        }

        return DateTime.TryParseExact(raw, "yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var naive)
            ? new DateTimeOffset(naive, Wib)
            : null;
    }

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static double Num(JsonElement e, string name)
    {
        if (!e.TryGetProperty(name, out var v)) return 0;
        return v.ValueKind switch
        {
            JsonValueKind.Number => v.GetDouble(),
            JsonValueKind.String when double.TryParse(v.GetString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) => d,
            _ => 0,
        };
    }
}

public static class WeatherChartMath
{
    public const double SlotWidth = 50.5;
    public const double ViewHeight = 58;

    /// <summary>Hourly spline y-mapping (<c>kU</c>): <c>46 - ((t - min) / max(3, max - min)) * 28</c>.</summary>
    public static double TemperatureY(double temp, double min, double max) =>
        46 - ((temp - min) / Math.Max(3, max - min)) * 28;

    /// <summary>Cubic Bézier control points between two samples (<c>C midX y0, midX y1, x1 y1</c>).</summary>
    public static (PointPair C1, PointPair C2) BezierControls(double x0, double y0, double x1, double y1)
    {
        var midX = (x0 + x1) / 2;
        return (new PointPair(midX, y0), new PointPair(midX, y1));
    }

    public readonly record struct PointPair(double X, double Y);
}
