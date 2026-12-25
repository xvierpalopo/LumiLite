using System.Net;
using LumiLite.Core.Campus;
using LumiLite.Core.Weather;

namespace LumiLite.Tests;

public class ClientParsingTests
{
    [Fact]
    public void ParsesMultiModelMinutelyPrecipitation()
    {
        const string json = """
            {"utc_offset_seconds":25200,
             "minutely_15":{"time":["2026-12-15T13:00","2026-12-15T13:15"],
               "precipitation_ecmwf_ifs025":[0.0,0.4],
               "precipitation_gfs_seamless":[0.1,null],
               "precipitation_icon_seamless":[0.2,0.3]},
             "hourly":{"time":["2026-12-15T13:00"],"temperature_2m_ecmwf_ifs025":[29.5],"weather_code_ecmwf_ifs025":[61],"precipitation_probability_ecmwf_ifs025":[70]}}
            """;
        var slots = OpenMeteoParser.ParseMinutely(json);
        Assert.Equal(2, slots.Count);
        Assert.Equal(new DateTimeOffset(2026, 12, 15, 6, 0, 0, TimeSpan.Zero), slots[0].Time.ToUniversalTime());
        Assert.Equal([0.0, 0.1, 0.2], slots[0].ModelPrecipitationsMm);
        Assert.Equal([0.4, 0.3], slots[1].ModelPrecipitationsMm);

        var hourly = Assert.Single(OpenMeteoParser.ParseHourly(json));
        Assert.Equal((29.5, 61, (double?)70), (hourly.TemperatureC, hourly.WeatherCode, hourly.PrecipitationProbability));
        Assert.Empty(OpenMeteoParser.ParseMinutely("{}"));
    }

    [Fact]
    public async Task MoodleDeadlinesArePagedAndDeduplicated()
    {
        static string Page(int start, int count) =>
            "{\"events\":[" + string.Join(',', Enumerable.Range(start, count).Select(i =>
                $"{{\"id\":{i},\"name\":\"Tugas {i}\",\"timesort\":{1_800_000_000 + i},\"course\":{{\"fullname\":\"Basis Data\"}},\"action\":{{\"actionable\":{(i == 1 ? "false" : "true")}}}}}")) + "]}";

        var handler = new StubHandler(req =>
        {
            var body = req.Content!.ReadAsStringAsync().Result;
            Assert.Contains("wsfunction=core_calendar_get_action_events_by_timesort", body);
            return body.Contains("aftereventid=50") ? (HttpStatusCode.OK, Page(50, 3)) : (HttpStatusCode.OK, Page(1, 50));
        });
        var client = new MoodleClient(new HttpClient(handler), MoodleRest.Scele);
        var deadlines = await client.GetUpcomingDeadlinesAsync("tok", DateTimeOffset.FromUnixTimeSeconds(1_799_000_000));

        Assert.Equal(2, handler.Requests.Count);
        Assert.Equal(52, deadlines.Count); // ids 1..50 + 51..52 (50 duplicated)
        Assert.All(deadlines, d => Assert.False(d.IsSubmitted)); // id 1 is "actionable": false = not open yet, still to do
        Assert.Equal("scele.cs.ui.ac.id:2", deadlines[1].Id);
        Assert.Equal("Basis Data", deadlines[1].CourseName);
    }

    [Fact]
    public async Task MoodleErrorsMapToSecurityKeyGuidance()
    {
        var handler = new StubHandler(_ => (HttpStatusCode.OK, """{"error":"Invalid login, please try again","errorcode":"invalidlogin"}"""));
        var client = new MoodleClient(new HttpClient(handler), MoodleRest.Elok);
        var ex = await Assert.ThrowsAsync<MoodleException>(() => client.RequestTokenAsync("niu", "pw"));
        Assert.True(ex.NeedsSecurityKey);
        Assert.Contains("service=moodle_mobile_app", handler.Requests[0].Body);

        var invalid = new MoodleClient(new HttpClient(new StubHandler(_ => (HttpStatusCode.OK, """{"exception":"x","errorcode":"invalidtoken","message":"Invalid token"}"""))), MoodleRest.Scele);
        Assert.True((await Assert.ThrowsAsync<MoodleException>(() => invalid.GetSiteInfoAsync("bad"))).IsInvalidToken);
    }

    [Fact]
    public async Task MoodleSiteInfo()
    {
        var client = new MoodleClient(new HttpClient(new StubHandler(_ => (HttpStatusCode.OK, """{"userid":42,"fullname":"Budi"}"""))), MoodleRest.Scele);
        Assert.Equal((42, "Budi"), await client.GetSiteInfoAsync("tok"));
    }
}
