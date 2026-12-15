using System.Globalization;
using System.Text.Json;

namespace LumiLite.Core.Weather;

public sealed record HourlyForecast(
    DateTimeOffset Time,
    double TemperatureC,
    int WeatherCode,
    double? PrecipitationProbability,
    double? ApparentTemperatureC = null,
    double? UvIndex = null,
    double PrecipitationMm = 0);

public sealed record DailyForecast(
    DateOnly Date,
    int WeatherCode,
    double? TempMaxC,
    double? TempMinC,
    int? PrecipitationProbabilityMax,
    double? PrecipitationSumMm,
    double? UvIndexMax);

/// <summary>Parses the multi-model Open-Meteo response (<c>timezone=auto</c> local times + <c>utc_offset_seconds</c>).</summary>
public static class OpenMeteoParser
{
    public static IReadOnlyList<OpenMeteoMinuteSlot> ParseMinutely(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        var offset = Offset(root);
        if (!root.TryGetProperty("minutely_15", out var minutely) || !minutely.TryGetProperty("time", out var times))
        {
            return [];
        }

        var series = minutely.EnumerateObject()
            .Where(p => p.Name.StartsWith("precipitation", StringComparison.Ordinal) && p.Value.ValueKind == JsonValueKind.Array)
            .Select(p => p.Value.EnumerateArray().Select(v => v.ValueKind == JsonValueKind.Number ? v.GetDouble() : (double?)null).ToArray())
            .ToList();

        var slots = new List<OpenMeteoMinuteSlot>();
        var i = 0;
        foreach (var t in times.EnumerateArray())
        {
            if (ParseLocal(t.GetString(), offset) is { } time)
            {
                var values = series.Where(s => i < s.Length && s[i] is not null).Select(s => s[i]!.Value).ToList();
                slots.Add(new OpenMeteoMinuteSlot(time, values));
            }

            i++;
        }

        return slots;
    }

    /// <summary>Reads hourly temperature/code; with several models the first model's series is used.</summary>
    public static IReadOnlyList<HourlyForecast> ParseHourly(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        var offset = Offset(root);
        if (!root.TryGetProperty("hourly", out var hourly) || !hourly.TryGetProperty("time", out var times))
        {
            return [];
        }

        var temps = Series(hourly, "temperature_2m");
        var codes = Series(hourly, "weather_code");
        var probs = Series(hourly, "precipitation_probability");
        var apparent = Series(hourly, "apparent_temperature");
        var uv = Series(hourly, "uv_index");
        var precip = Series(hourly, "precipitation", exclude: "precipitation_probability");
        var result = new List<HourlyForecast>();
        var i = 0;
        foreach (var t in times.EnumerateArray())
        {
            if (ParseLocal(t.GetString(), offset) is { } time && i < temps.Length && temps[i] is { } temp)
            {
                result.Add(new HourlyForecast(time, temp, At(codes, i) is { } c ? (int)c : 0, At(probs, i), At(apparent, i), At(uv, i), At(precip, i) ?? 0));
            }

            i++;
        }

        return result;
    }

    /// <summary>Daily rows (<c>past_days=2</c> + <c>forecast_days=7</c>), first model's series when several are present.</summary>
    public static IReadOnlyList<DailyForecast> ParseDaily(string json)
    {
        using var doc = JsonDocument.Parse(json);
        if (!doc.RootElement.TryGetProperty("daily", out var daily) || !daily.TryGetProperty("time", out var times))
        {
            return [];
        }

        var codes = Series(daily, "weather_code");
        var max = Series(daily, "temperature_2m_max");
        var min = Series(daily, "temperature_2m_min");
        var prob = Series(daily, "precipitation_probability_max");
        var sum = Series(daily, "precipitation_sum");
        var uv = Series(daily, "uv_index_max");
        var result = new List<DailyForecast>();
        var i = 0;
        foreach (var t in times.EnumerateArray())
        {
            if (DateOnly.TryParseExact(t.GetString(), "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date))
            {
                result.Add(new DailyForecast(date, At(codes, i) is { } c ? (int)c : 0, At(max, i), At(min, i), At(prob, i) is { } p ? (int)Math.Round(p) : null, At(sum, i), At(uv, i)));
            }

            i++;
        }

        return result;
    }

    public static double? ParseCurrentTemperature(string json)
    {
        using var doc = JsonDocument.Parse(json);
        if (!doc.RootElement.TryGetProperty("current", out var current)) return null;
        return current.EnumerateObject()
            .Where(p => p.Name.StartsWith("temperature_2m", StringComparison.Ordinal) && p.Value.ValueKind == JsonValueKind.Number)
            .Select(p => (double?)p.Value.GetDouble())
            .FirstOrDefault();
    }

    public static TimeSpan ParseUtcOffset(string json)
    {
        using var doc = JsonDocument.Parse(json);
        return Offset(doc.RootElement);
    }

    private static double?[] Series(JsonElement block, string prefix, string? exclude = null) => block.EnumerateObject()
        .FirstOrDefault(p => p.Name.StartsWith(prefix, StringComparison.Ordinal)
                             && (exclude is null || !p.Name.StartsWith(exclude, StringComparison.Ordinal))
                             && p.Value.ValueKind == JsonValueKind.Array)
        .Value is { ValueKind: JsonValueKind.Array } arr
            ? arr.EnumerateArray().Select(v => v.ValueKind == JsonValueKind.Number ? v.GetDouble() : (double?)null).ToArray()
            : [];

    private static double? At(double?[] series, int i) => i < series.Length ? series[i] : null;

    private static TimeSpan Offset(JsonElement root) =>
        root.TryGetProperty("utc_offset_seconds", out var o) && o.ValueKind == JsonValueKind.Number ? TimeSpan.FromSeconds(o.GetInt32()) : TimeSpan.Zero;

    private static DateTimeOffset? ParseLocal(string? raw, TimeSpan offset) =>
        DateTime.TryParseExact(raw, ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss"], CultureInfo.InvariantCulture, DateTimeStyles.None, out var local)
            ? new DateTimeOffset(local, offset)
            : null;
}
