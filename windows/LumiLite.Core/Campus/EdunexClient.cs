using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.RegularExpressions;
using LumiLite.Core.Mascot;

namespace LumiLite.Core.Campus;

public sealed record EdunexCourse(int CourseId, IReadOnlyList<int> RelatedCourseIds, string CourseCode, string CourseName)
{
    public IEnumerable<int> AllCourseIds => RelatedCourseIds.Prepend(CourseId).Distinct();
}

public sealed class EdunexException(string message, bool isUnauthorized = false) : Exception(message)
{
    public bool IsUnauthorized { get; } = isUnauthorized;
}

/// <summary>Read-only Edunex ITB REST client (parity with macOS <c>EdunexRESTClient</c>).</summary>
public sealed partial class EdunexClient(HttpClient http)
{
    public async Task<IReadOnlyList<AcademicDeadline>> FetchAllDeadlinesAsync(string token, CancellationToken ct = default)
    {
        var courses = ParseCourses(await GetAsync("course/presences/list", token, ct).ConfigureAwait(false));
        var byId = new Dictionary<string, AcademicDeadline>();
        foreach (var course in courses)
        {
            foreach (var cid in course.AllCourseIds)
            {
                var query = $"?filter%5Bcourse_id%5D%5Bis%5D={cid}&page%5Blimit%5D=0";
                foreach (var t in ParseTasks(await GetAsync("course/tasks" + query, token, ct).ConfigureAwait(false), course.CourseName))
                {
                    byId[t.Id] = t;
                }

                try
                {
                    foreach (var e in ParseExams(await GetAsync("exam/exams" + query, token, ct).ConfigureAwait(false), course))
                    {
                        byId[e.Id] = e;
                    }
                }
                catch (EdunexException ex) when (!ex.IsUnauthorized)
                {
                    // Exams are optional; a course without the exam module must not fail the whole sync.
                }
            }
        }

        return byId.Values.OrderBy(d => d.IsSubmitted).ThenBy(d => d.DueAt).ThenBy(d => d.Title, StringComparer.Ordinal).ToList();
    }

    public static IReadOnlyList<EdunexCourse> ParseCourses(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        var list = root.ValueKind == JsonValueKind.Array ? root : root.TryGetProperty("data", out var d) && d.ValueKind == JsonValueKind.Array ? d : throw new EdunexException("Invalid /course/presences/list payload.");
        var items = list.EnumerateArray().OrderBy(i => ParentSuffix().IsMatch(Str(i, "courses_name")) ? 1 : 0).ToList();
        var grouped = new Dictionary<string, EdunexCourse>();
        foreach (var item in items)
        {
            if (Int(item, "course_id") is not { } courseId) continue;
            var code = Str(item, "course_code");
            if (code.Length == 0) continue;
            var name = ParentSuffix().Replace(Str(item, "courses_name") is { Length: > 0 } n ? n : code, string.Empty).Trim();
            var key = $"{code}|{Int(item, "class_id") ?? 0}";
            grouped[key] = grouped.TryGetValue(key, out var existing)
                ? existing with { RelatedCourseIds = [.. existing.RelatedCourseIds, courseId] }
                : new EdunexCourse(courseId, [], code, name.Length == 0 ? code : name);
        }

        return grouped.Values.OrderBy(c => c.CourseCode, StringComparer.Ordinal).ToList();
    }

    public static IReadOnlyList<AcademicDeadline> ParseTasks(string json, string courseName)
    {
        using var doc = JsonDocument.Parse(json);
        if (!doc.RootElement.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Array) throw new EdunexException("Invalid /course/tasks envelope.");
        var result = new List<AcademicDeadline>();
        foreach (var item in data.EnumerateArray())
        {
            if (Int(item, "id") is not { } id || !item.TryGetProperty("attributes", out var attrs) || attrs.ValueKind != JsonValueKind.Object) continue;
            var title = Str(attrs, "name");
            if (title.Length == 0 || Edunex.ParseTimestamp(Str(attrs, "end_at")) is not { } due) continue;
            var showScore = Edunex.ParseFlag(attrs.TryGetProperty("show_score", out var ss) ? ss : null);
            var answers = attrs.TryGetProperty("answers", out var ans) && ans.ValueKind == JsonValueKind.Array
                ? ans.EnumerateArray().Select(a => new EdunexAnswer(
                    Edunex.ParseFlag(a.TryGetProperty("is_sent", out var s) ? s : null),
                    Edunex.ParseTimestamp(Str(a, "updated_at")),
                    Edunex.ParseTimestamp(Str(a, "verified_at")),
                    showScore,
                    a.TryGetProperty("score", out var sc) && sc.ValueKind == JsonValueKind.Number ? sc.GetDouble() : null)).ToList()
                : [];
            var course = Str(attrs, "course_name") is { Length: > 0 } cn ? cn : courseName;
            result.Add(Edunex.ToDeadline($"itb-edunex-task-{id}", title, course, due, Edunex.MapAnswers(answers)));
        }

        return result;
    }

    public static IReadOnlyList<AcademicDeadline> ParseExams(string json, EdunexCourse course)
    {
        using var doc = JsonDocument.Parse(json);
        if (!doc.RootElement.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Array) throw new EdunexException("Invalid /exam/exams envelope.");
        var result = new List<AcademicDeadline>();
        foreach (var item in data.EnumerateArray())
        {
            if (Int(item, "id") is not { } id) continue;
            var attrs = item.TryGetProperty("attributes", out var a) && a.ValueKind == JsonValueKind.Object ? a : item;
            var title = Str(attrs, "name") is { Length: > 0 } n ? n : Str(attrs, "title") is { Length: > 0 } t ? t : $"Ujian {course.CourseCode}";
            if ((Edunex.ParseTimestamp(Str(attrs, "end_at")) ?? Edunex.ParseTimestamp(Str(attrs, "start_at"))) is not { } due) continue;
            result.Add(Edunex.ToDeadline($"itb-edunex-exam-{id}", title, course.CourseName, due, SubmissionStatus.New));
        }

        return result;
    }

    private async Task<string> GetAsync(string relative, string token, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(Edunex.ApiBase, relative));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Accept.ParseAdd("application/json");
        using var response = await http.SendAsync(request, ct).ConfigureAwait(false);
        // Only 401 means the token expired. A 403 can come from one course the student may not read.
        if (response.StatusCode is HttpStatusCode.Unauthorized)
        {
            throw new EdunexException("Edunex session expired. Sign in again.", isUnauthorized: true);
        }

        if (!response.IsSuccessStatusCode) throw new EdunexException($"Edunex request failed (HTTP {(int)response.StatusCode}).");
        return await response.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
    }

    private static string Str(JsonElement e, string key) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()!.Trim() : string.Empty;

    private static int? Int(JsonElement e, string key)
    {
        if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty(key, out var v)) return null;
        if (v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out var i)) return i;
        return v.ValueKind == JsonValueKind.String && int.TryParse(v.GetString(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var s) ? s : null;
    }

    [GeneratedRegex(@"\s*\[Parent Class\]\s*$", RegexOptions.IgnoreCase)]
    private static partial Regex ParentSuffix();
}
