using LumiLite.App.Services;
using LumiLite.Core.Campus;
using LumiLite.Core.Mascot;
using LumiLite.Core.Weather;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace LumiLite.App;

/// <summary>
/// Weather tab: BMKG (ADM4 resolved via Nominatim + wilayah.id) blended with the six-model Open-Meteo ensemble
/// (<c>past_days=2</c>, <c>forecast_days=7</c>), an interactive daily chart, and proactive Rainy/Hot/High-UV alerts.
/// Refreshes happen on expand or on demand, never on a background loop.
/// </summary>
public sealed partial class PillWindow
{
    private DateTimeOffset _weatherFetchedAt = DateTimeOffset.MinValue;
    private WeatherSnapshot? _weather;
    private int? _chartSelection;
    private ProactiveWeatherAlert? _visibleAlert;

    private static (double Lat, double Lon) CampusCoordinates(CampusKind campus) => campus switch
    {
        CampusKind.UGM => (-7.7713, 110.3776),
        CampusKind.ITB => (-6.8915, 107.6107),
        _ => (-6.3628, 106.8269),
    };

    private async Task RefreshWeatherIfStaleAsync(bool force = false)
    {
        if (!force && DateTimeOffset.Now - _weatherFetchedAt < WeatherEndpoints.CacheLifetime) return;
        _weatherFetchedAt = DateTimeOffset.Now;
        try
        {
            var (lat, lon) = CampusCoordinates(_settings.Campus);
            var json = await Http.GetStringAsync(WeatherEndpoints.OpenMeteoEnsemble(lat, lon));
            var (bmkgSlots, place) = await LoadBmkgAsync(lat, lon);
            var now = DateTimeOffset.Now;
            var merged = RainEnsembleEngine.Merge(OpenMeteoParser.ParseMinutely(json).Where(s => s.Time >= now.AddMinutes(-15)), bmkgSlots);
            var windows = RainEnsembleEngine.DetectRainWindows(merged);
            var nextClass = NextClassStart();
            var alert = RainEnsembleEngine.BuildAlert(windows, now, nextClass?.Name, nextClass?.Start);
            _weather = new WeatherSnapshot(
                OpenMeteoParser.ParseUtcOffset(json),
                OpenMeteoParser.ParseCurrentTemperature(json),
                OpenMeteoParser.ParseHourly(json),
                OpenMeteoParser.ParseDaily(json),
                windows);

            var temp = _weather.CurrentTemperatureC ?? _weather.Hourly.OrderBy(h => Math.Abs((h.Time - now).TotalMinutes)).FirstOrDefault()?.TemperatureC;
            RainHeadline.Text = temp is null ? alert.Headline : $"{temp:0}°C now · {alert.Headline}";
            UmbrellaText.Text = alert.UmbrellaClassPrompt ?? string.Empty;
            WeatherNow.Text = temp is null ? "—" : $"{temp:0}°C";
            WeatherDetail.Text = alert.Detail;
            BmkgNote.Text = place is not null
                ? $"Rain nowcast blends BMKG ({place.Village}) with 6 Open-Meteo models."
                : bmkgSlots.Count > 0 ? "Rain nowcast blends BMKG with 6 Open-Meteo models." : "BMKG is unavailable right now; using 6 Open-Meteo models.";
            DrawWeatherChart();
            EvaluateProactiveAlerts(now);
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
        {
            RainHeadline.Text = "Weather unavailable (offline?).";
            WeatherNow.Text = "—";
            _weatherFetchedAt = DateTimeOffset.MinValue;
        }
    }

    private async Task<(IReadOnlyList<BmkgForecastSlot> Slots, BmkgPlace? Place)> LoadBmkgAsync(double lat, double lon)
    {
        try
        {
            var cached = LocalStorage.LoadBmkgPlace();
            var place = BmkgLocator.IsCacheValid(cached, lat, lon, DateTimeOffset.Now) ? cached : await new BmkgLocator(Http).ResolveAsync(lat, lon, cached);
            if (place is null) return ([], null);
            if (!ReferenceEquals(place, cached)) LocalStorage.SaveBmkgPlace(place);
            var json = await Http.GetStringAsync(WeatherEndpoints.BmkgForecast(place.Adm4));
            return (BmkgParser.Parse(json), place);
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
        {
            return ([], null);
        }
    }

    private (string Name, DateTimeOffset Start)? NextClassStart()
    {
        var now = DateTime.Now;
        var next = (_campusCache?.Sessions ?? [])
            .Where(s => s.Weekday == now.DayOfWeek && s.Start > TimeOnly.FromDateTime(now))
            .OrderBy(s => s.Start)
            .FirstOrDefault();
        return next is null ? null : (next.CourseName, new DateTimeOffset(now.Date + next.Start.ToTimeSpan(), DateTimeOffset.Now.Offset));
    }

    private async void Refresh_Click(object sender, RoutedEventArgs e)
    {
        await RefreshWeatherIfStaleAsync(force: true);
        await RefreshDeadlinesWithoutWindowAsync();
    }

    // MARK: - Interactive chart (daily min–max bars + rain chance, tap/hover a day for details)

    private void WeatherChart_SizeChanged(object sender, SizeChangedEventArgs e) => DrawWeatherChart();

    private void WeatherChart_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (_weather is not { Daily.Count: > 0 } w || WeatherChart.ActualWidth <= 0) return;
        var x = e.GetCurrentPoint(WeatherChart).Position.X;
        var index = Math.Clamp((int)(x / (WeatherChart.ActualWidth / w.Daily.Count)), 0, w.Daily.Count - 1);
        if (index == _chartSelection) return;
        _chartSelection = index;
        DrawWeatherChart();
    }

    private void DrawWeatherChart()
    {
        WeatherChart.Children.Clear();
        if (_weather is not { Daily.Count: > 0 } w || WeatherChart.ActualWidth <= 0) return;
        var days = w.Daily;
        var width = WeatherChart.ActualWidth;
        var height = WeatherChart.Height;
        var slot = width / days.Count;
        var max = days.Max(d => d.TempMaxC ?? double.MinValue);
        var min = days.Min(d => d.TempMinC ?? double.MaxValue);
        if (max <= min) max = min + 1;
        var today = DateOnly.FromDateTime(DateTimeOffset.UtcNow.ToOffset(w.UtcOffset).DateTime);
        var selected = _chartSelection ?? Math.Max(0, days.ToList().FindIndex(d => d.Date == today));
        var accent = (Brush)Application.Current.Resources["LumiAccent"];
        var primary = (Brush)Application.Current.Resources["LumiPrimaryText"];
        var secondary = (Brush)Application.Current.Resources["LumiSecondaryText"];
        const double labelBand = 18;
        const double rainBand = 18;
        var plotTop = 4.0;
        var plotBottom = height - labelBand - rainBand;

        double Y(double t) => plotBottom - (t - min) / (max - min) * (plotBottom - plotTop);

        for (var i = 0; i < days.Count; i++)
        {
            var d = days[i];
            var cx = slot * i + slot / 2;
            if (i == selected)
            {
                var highlight = new Rectangle { Width = slot - 2, Height = height, RadiusX = 6, RadiusY = 6, Fill = accent, Opacity = 0.16 };
                Canvas.SetLeft(highlight, slot * i + 1);
                WeatherChart.Children.Add(highlight);
            }

            if (d.TempMaxC is { } hi && d.TempMinC is { } lo)
            {
                var bar = new Rectangle
                {
                    Width = Math.Max(4, slot * 0.28),
                    Height = Math.Max(2, Y(lo) - Y(hi)),
                    RadiusX = 3,
                    RadiusY = 3,
                    Fill = d.Date < today ? secondary : WeatherCodes.IsRainCode(d.WeatherCode) ? accent : primary,
                    Opacity = d.Date < today ? 0.55 : 0.9,
                };
                Canvas.SetLeft(bar, cx - bar.Width / 2);
                Canvas.SetTop(bar, Y(hi));
                WeatherChart.Children.Add(bar);
            }

            if (d.PrecipitationProbabilityMax is { } p)
            {
                var rain = new Rectangle { Width = Math.Max(3, slot * 0.5), Height = Math.Max(1, rainBand * p / 100.0), Fill = accent, Opacity = 0.7 };
                Canvas.SetLeft(rain, cx - rain.Width / 2);
                Canvas.SetTop(rain, plotBottom + rainBand - rain.Height);
                WeatherChart.Children.Add(rain);
            }

            var label = new TextBlock
            {
                Text = d.Date == today ? "Today" : d.Date.ToString("ddd"),
                FontSize = 10,
                Foreground = i == selected ? primary : secondary,
                Width = slot,
                TextAlignment = TextAlignment.Center,
            };
            Canvas.SetLeft(label, slot * i);
            Canvas.SetTop(label, height - labelBand + 2);
            WeatherChart.Children.Add(label);
        }

        var sel = days[Math.Clamp(selected, 0, days.Count - 1)];
        var parts = new List<string> { sel.Date == today ? "Today" : sel.Date.ToString("dddd d MMM") };
        if (sel.TempMaxC is { } smax && sel.TempMinC is { } smin) parts.Add($"{smin:0}–{smax:0}°C");
        if (sel.PrecipitationProbabilityMax is { } sp) parts.Add($"rain {sp:0}%");
        if (sel.PrecipitationSumMm is { } mm && mm > 0) parts.Add($"{mm:0.#} mm");
        if (sel.UvIndexMax is { } uv) parts.Add($"UV {uv:0.#}");
        if (sel.Date < today) parts.Add("(past)");
        ChartReadout.Text = string.Join(" · ", parts);
    }

    // MARK: - Proactive alerts (daily de-duplicated) & previews

    private void EvaluateProactiveAlerts(DateTimeOffset now)
    {
        if (_weather is null) return;
        var todayKey = ProactiveWeatherEvaluator.DateKeyFor(now, _weather.UtcOffset);
        var delivered = ProactiveWeatherEvaluator.PruneDelivered(_settings.DeliveredWeatherAlerts, todayKey);
        var alerts = ProactiveWeatherEvaluator.Evaluate(_weather, _settings.ProactiveWeatherAlerts, delivered, now, _settings.Language);
        if (alerts.Count == 0)
        {
            if (delivered.Count != _settings.DeliveredWeatherAlerts.Count)
            {
                _settings = _settings with { DeliveredWeatherAlerts = delivered };
                LocalStorage.SaveSettings(_settings);
            }

            return;
        }

        foreach (var a in alerts) delivered.Add(a.DedupKey);
        _settings = _settings with { DeliveredWeatherAlerts = delivered };
        LocalStorage.SaveSettings(_settings);
        ShowAlertBanner(alerts[0], autoExpand: true);
    }

    private void PreviewAlert_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string tag } && Enum.TryParse<ProactiveWeatherAlertKind>(tag, out var kind))
        {
            var offset = _weather?.UtcOffset ?? DateTimeOffset.Now.Offset;
            ShowAlertBanner(ProactiveWeatherEvaluator.Preview(kind, DateTimeOffset.Now, offset, _settings.Language), autoExpand: true);
        }
    }

    private void ShowAlertBanner(ProactiveWeatherAlert alert, bool autoExpand)
    {
        _visibleAlert = alert;
        AlertTitle.Text = alert.Title;
        AlertSubtitle.Text = alert.Subtitle;
        var tint = alert.Tone switch
        {
            AlertTone.Danger => DeadlineUrgency.DangerTintHex,
            AlertTone.Warn => "#f59e0b",
            _ => "#60a5fa",
        };
        var c = Hex.ToColor(tint);
        AlertBanner.Background = new SolidColorBrush(Windows.UI.Color.FromArgb(0x38, c.R, c.G, c.B));
        AlertBanner.BorderBrush = new SolidColorBrush(c);
        AlertBanner.BorderThickness = new Thickness(1);
        AlertBanner.Visibility = Visibility.Visible;
        if (autoExpand && !_hover.IsExpanded)
        {
            ApplyHoverIntent(_hover.Click());
            Arm(_bannerTimer, TimeSpan.FromSeconds(12));
        }
    }

    private void DismissAlert_Click(object sender, RoutedEventArgs e)
    {
        AlertBanner.Visibility = Visibility.Collapsed;
        _visibleAlert = null;
    }

    private void AutoCollapseAfterBanner()
    {
        if (!_hover.IsPointerInside && !_modalOpen && !IsEditingText())
        {
            AlertBanner.Visibility = Visibility.Collapsed;
            _visibleAlert = null;
            ApplyHoverIntent(_hover.ForceCollapse());
        }
    }
}
