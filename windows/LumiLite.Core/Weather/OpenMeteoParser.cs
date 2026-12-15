using System.Globalization;
using System.Text.Json;

namespace LumiLite.Core.Weather;

public sealed record HourlyForecast(DateTimeOffset Time, double TemperatureC, int WeatherCode, double? PrecipitationProbability);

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

        double?[] Series(string prefix) => hourly.EnumerateObject()
            .FirstOrDefault(p => p.Name.StartsWith(prefix, StringComparison.Ordinal) && p.Value.ValueKind == JsonValueKind.Array)
            .Value is { ValueKind: JsonValueKind.Array } arr
                ? arr.EnumerateArray().Select(v => v.ValueKind == JsonValueKind.Number ? v.GetDouble() : (double?)null).ToArray()
                : [];

        var temps = Series("temperature_2m");
        var codes = Series("weather_code");
        var probs = Series("precipitation_probability");
        var result = new List<HourlyForecast>();
        var i = 0;
        foreach (var t in times.EnumerateArray())
        {
            if (ParseLocal(t.GetString(), offset) is { } time && i < temps.Length && temps[i] is { } temp)
            {
                result.Add(new HourlyForecast(time, temp, i < codes.Length ? (int)(codes[i] ?? 0) : 0, i < probs.Length ? probs[i] : null));
            }

            i++;
        }

        return result;
    }

    private static TimeSpan Offset(JsonElement root) =>
        root.TryGetProperty("utc_offset_seconds", out var o) && o.ValueKind == JsonValueKind.Number ? TimeSpan.FromSeconds(o.GetInt32()) : TimeSpan.Zero;

    private static DateTimeOffset? ParseLocal(string? raw, TimeSpan offset) =>
        DateTime.TryParseExact(raw, ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss"], CultureInfo.InvariantCulture, DateTimeStyles.None, out var local)
            ? new DateTimeOffset(local, offset)
            : null;
}
