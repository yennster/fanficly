using System.Globalization;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;

namespace Fanficly.Core;

// What the app and Fanficly Cloud exchange on POST /api/v1/sync, and the pure
// rules the app merges the server's answers with. The server's side is
// fanficly-cloud's src/sync (protocol.ts and merge.ts), and the Apple app's is
// apple/Fanficly/Cloud/CloudWire.swift: keep the field names, limits and rules
// in step with both.
//
// Only AO3 works sync (ao3Id > 0): an imported book's text and details stay on
// the PC. Chapter text never leaves it either. The JSON is written and read by
// hand (Native AOT: no reflection serializer).

/// <summary>One library work as Fanficly Cloud stores it.</summary>
public sealed class CloudWork
{
    public int Ao3Id { get; set; }
    public string Title { get; set; } = "";
    public string Author { get; set; } = "";
    public string AuthorUsername { get; set; } = "";
    /// <summary>Plain text, one paragraph a line (the app keeps AO3's HTML).</summary>
    public string Summary { get; set; } = "";
    public string Rating { get; set; } = "";
    public List<string> Warnings { get; set; } = [];
    public List<string> Categories { get; set; } = [];
    public List<string> Fandoms { get; set; } = [];
    public List<string> Characters { get; set; } = [];
    public List<string> Relationships { get; set; } = [];
    public List<string> Freeforms { get; set; } = [];
    public string Language { get; set; } = "";
    public int? Words { get; set; }
    public int? ChaptersWritten { get; set; }
    public int? ChaptersTotal { get; set; }
    public bool Complete { get; set; }
    public int? Kudos { get; set; }
    public int? Hits { get; set; }
    public int? Bookmarks { get; set; }
    public int? Comments { get; set; }
    public DateTimeOffset? Published { get; set; }
    public DateTimeOffset? Updated { get; set; }
    public DateTimeOffset SavedAt { get; set; }
    public DateTimeOffset? LastReadAt { get; set; }
    public int? LastReadChapter { get; set; }
    /// <summary>How far through the work, 0 to 1.</summary>
    public double? Progress { get; set; }
    public bool Starred { get; set; }
    public DateTimeOffset? StarredAt { get; set; }
    public bool Pinned { get; set; }
    public bool Following { get; set; }
    /// <summary>When pinned or following last changed.</summary>
    public DateTimeOffset? FlagsAt { get; set; }
    public List<string> Folders { get; set; } = [];
    public DateTimeOffset? FoldersAt { get; set; }
    public string? Note { get; set; }
    public List<string> PersonalTags { get; set; } = [];
    public DateTimeOffset? NotesAt { get; set; }
    public bool Downloaded { get; set; }
    /// <summary>Only in the server's answers: saved from an assistant or the web to read later.</summary>
    public bool? WantToRead { get; set; }

    public CloudWork Clone()
    {
        var w = (CloudWork)MemberwiseClone();
        w.Warnings = [.. Warnings];
        w.Categories = [.. Categories];
        w.Fandoms = [.. Fandoms];
        w.Characters = [.. Characters];
        w.Relationships = [.. Relationships];
        w.Freeforms = [.. Freeforms];
        w.Folders = [.. Folders];
        w.PersonalTags = [.. PersonalTags];
        return w;
    }

    /// <summary>Every field the same (Swift's synthesized <c>Equatable</c>).</summary>
    public bool SameAs(CloudWork other) => CloudJson.Canonical(this) == CloudJson.Canonical(other);

    /// <summary>This work within the server's limits.</summary>
    public CloudWork Sanitized()
    {
        var w = Clone();
        w.Title = CloudLimits.Clip(Title.Length == 0 ? Ao3Id.ToString(CultureInfo.InvariantCulture) : Title, 1000);
        w.Author = CloudLimits.Clip(Author, 500);
        w.AuthorUsername = CloudLimits.Clip(AuthorUsername, 200);
        w.Summary = CloudLimits.Clip(Summary, 20000);
        w.Rating = CloudLimits.Clip(Rating, 100);
        w.Warnings = CloudLimits.List(Warnings, 10, 200);
        w.Categories = CloudLimits.List(Categories, 10, 100);
        w.Fandoms = CloudLimits.List(Fandoms, 100);
        w.Characters = CloudLimits.List(Characters, 200);
        w.Relationships = CloudLimits.List(Relationships, 200);
        w.Freeforms = CloudLimits.List(Freeforms, 300);
        w.Language = CloudLimits.Clip(Language, 100);
        w.Words = CloudLimits.Count(Words);
        w.ChaptersWritten = CloudLimits.Count(ChaptersWritten);
        w.ChaptersTotal = CloudLimits.Count(ChaptersTotal);
        w.Kudos = CloudLimits.Count(Kudos);
        w.Hits = CloudLimits.Count(Hits);
        w.Bookmarks = CloudLimits.Count(Bookmarks);
        w.Comments = CloudLimits.Count(Comments);
        w.Published = CloudLimits.Second(Published);
        w.Updated = CloudLimits.Second(Updated);
        w.SavedAt = CloudLimits.Second(SavedAt);
        w.LastReadAt = CloudLimits.Second(LastReadAt);
        w.LastReadChapter = CloudLimits.Count(LastReadChapter);
        w.Progress = CloudLimits.Fraction(Progress);
        w.StarredAt = CloudLimits.Second(StarredAt);
        w.FlagsAt = CloudLimits.Second(FlagsAt);
        w.Folders = CloudLimits.List(Folders.OrderBy(f => f, StringComparer.Ordinal).ToList(), 100, 200);
        w.FoldersAt = CloudLimits.Second(FoldersAt);
        var trimmed = Note?.Trim() ?? "";
        w.Note = trimmed.Length == 0 ? null : CloudLimits.Clip(trimmed, 20000);
        w.PersonalTags = CloudLimits.List(PersonalTags, 200, 200);
        w.NotesAt = CloudLimits.Second(NotesAt);
        w.WantToRead = null;
        return w;
    }

    /// <summary>The work as the app compares it: no stamps or device-only
    /// flags, summary lines tidied, folders in order.</summary>
    public CloudWork Comparable()
    {
        var w = Sanitized();
        w.Summary = CloudText.Lines(w.Summary);
        // The app keeps these as numbers, so "not known" reads back as 0.
        w.Words ??= 0;
        w.Kudos ??= 0;
        w.Hits ??= 0;
        w.Bookmarks ??= 0;
        w.Comments ??= 0;
        w.StarredAt = null;
        w.FlagsAt = null;
        w.FoldersAt = null;
        w.NotesAt = null;
        w.Downloaded = false;
        return w;
    }
}

public sealed record CloudDeletion(int Ao3Id, DateTimeOffset DeletedAt);

public sealed record CloudPosition(int Ao3Id, int ChapterIndex, int ParagraphIndex, string Title, string Author, DateTimeOffset UpdatedAt)
{
    public CloudPosition Sanitized() => this with
    {
        ChapterIndex = Math.Clamp(ChapterIndex, 0, 100_000),
        ParagraphIndex = Math.Clamp(ParagraphIndex, 0, 10_000_000),
        Title = CloudLimits.Clip(Title, 1000),
        Author = CloudLimits.Clip(Author, 500),
        UpdatedAt = CloudLimits.Second(UpdatedAt),
    };
}

public sealed class CloudStat
{
    public int Ao3Id { get; set; }
    public string Title { get; set; } = "";
    public string Author { get; set; } = "";
    public List<string> Fandoms { get; set; } = [];
    public List<string> Categories { get; set; } = [];
    public List<string> Relationships { get; set; } = [];
    public string Rating { get; set; } = "";
    public int WordCount { get; set; }
    public DateTimeOffset FirstReadAt { get; set; }
    public DateTimeOffset LastReadAt { get; set; }
    public double TotalSeconds { get; set; }
    /// <summary>Seconds read on each day, by the reader's local date (YYYY-MM-DD).</summary>
    public Dictionary<string, double> DaySeconds { get; set; } = [];
    public double MaxProgress { get; set; }
    public bool WorkComplete { get; set; }

    public CloudStat Clone()
    {
        var s = (CloudStat)MemberwiseClone();
        s.Fandoms = [.. Fandoms];
        s.Categories = [.. Categories];
        s.Relationships = [.. Relationships];
        s.DaySeconds = new Dictionary<string, double>(DaySeconds);
        return s;
    }

    public bool SameAs(CloudStat other) => CloudJson.Canonical(this) == CloudJson.Canonical(other);

    /// <summary>A YYYY-MM-DD key.</summary>
    public static bool IsDay(string key)
    {
        if (key.Length != 10) return false;
        for (var i = 0; i < 10; i++)
        {
            if (i is 4 or 7) { if (key[i] != '-') return false; }
            else if (key[i] is < '0' or > '9') return false;
        }
        return true;
    }

    public CloudStat Sanitized()
    {
        var s = Clone();
        s.Title = CloudLimits.Clip(Title, 1000);
        s.Author = CloudLimits.Clip(Author, 500);
        s.Fandoms = CloudLimits.List(Fandoms, 100);
        s.Categories = CloudLimits.List(Categories, 10, 100);
        s.Relationships = CloudLimits.List(Relationships, 200);
        s.Rating = CloudLimits.Clip(Rating, 100);
        s.WordCount = Math.Max(0, WordCount);
        s.FirstReadAt = CloudLimits.Second(FirstReadAt);
        s.LastReadAt = CloudLimits.Second(LastReadAt);
        // The newest 3660 days (ten years), each within a day.
        var days = new Dictionary<string, double>();
        foreach (var key in DaySeconds.Keys.Where(IsDay).OrderByDescending(k => k, StringComparer.Ordinal).Take(3660))
        {
            var v = DaySeconds[key];
            if (!double.IsFinite(v)) continue;
            days[key] = Math.Clamp(v, 0, 86400);
        }
        s.DaySeconds = days;
        s.TotalSeconds = double.IsFinite(TotalSeconds) ? Math.Clamp(TotalSeconds, 0, 1e9) : 0;
        s.MaxProgress = CloudLimits.Fraction(MaxProgress) ?? 0;
        return s;
    }
}

public sealed class CloudSyncRequest
{
    public string? Cursor { get; set; }
    public List<CloudWork> Works { get; set; } = [];
    public List<CloudDeletion> Deleted { get; set; } = [];
    public List<CloudPosition> Positions { get; set; } = [];
    public List<CloudStat> Stats { get; set; } = [];

    /// <summary>The most of each kind one request may carry (the server's <c>PUSH_LIMITS</c>).</summary>
    public const int WorksLimit = 500, DeletedLimit = 2000, PositionsLimit = 2000, StatsLimit = 1000;

    public bool IsEmpty => Works.Count == 0 && Deleted.Count == 0 && Positions.Count == 0 && Stats.Count == 0;
}

public sealed record CloudAccount(string Email, string Plan);

public sealed class CloudSyncResponse
{
    public string Cursor { get; set; } = "";
    public bool More { get; set; }
    public List<CloudWork> Works { get; set; } = [];
    public List<CloudDeletion> Deleted { get; set; } = [];
    public List<CloudPosition> Positions { get; set; } = [];
    public List<CloudStat> Stats { get; set; } = [];
    public CloudAccount? Account { get; set; }
    /// <summary>Whether the answer carried a <c>pass</c> at all (its token may still be null).</summary>
    public bool HasPass { get; set; }
    public string? PassToken { get; set; }
}

// MARK: - Limits and plain text

/// <summary>The server's limits, applied before sending: a value it would
/// refuse would fail the whole request, every sync.</summary>
public static class CloudLimits
{
    public const long MaxId = 1L << 40;

    /// <summary>At most <paramref name="max"/> UTF-16 units (what JavaScript's
    /// length counts, and .NET's), cut between characters.</summary>
    public static string Clip(string s, int max)
    {
        if (s.Length <= max) return s;
        var e = StringInfo.GetTextElementEnumerator(s);
        var end = 0;
        while (e.MoveNext())
        {
            var next = e.ElementIndex + ((string)e.Current).Length;
            if (next > max) break;
            end = next;
        }
        return s[..end];
    }

    public static List<string> List(IEnumerable<string> items, int count, int max = 500) =>
        items.Take(count).Select(i => Clip(i, max)).ToList();

    public static int? Count(int? n) => n is { } v ? Math.Max(0, v) : null;

    public static double? Fraction(double? d) => d is { } v && double.IsFinite(v) ? Math.Clamp(v, 0, 1) : null;

    /// <summary>Whole seconds, the server's precision, so a date read back compares equal.</summary>
    public static DateTimeOffset Second(DateTimeOffset d) => DateTimeOffset.FromUnixTimeSeconds(Seconds(d));

    public static DateTimeOffset? Second(DateTimeOffset? d) => d is { } v ? Second(v) : null;

    /// <summary>Unix seconds, rounded down (before 1970 too).</summary>
    public static long Seconds(DateTimeOffset d) => (long)Math.Floor((d.UtcTicks - DateTimeOffset.UnixEpoch.UtcTicks) / (double)TimeSpan.TicksPerSecond);
}

public static class CloudText
{
    /// <summary>Each line with its spaces collapsed, blank lines dropped: how
    /// the apps write summaries as text, so two spellings of one summary
    /// compare equal.</summary>
    public static string Lines(string text) =>
        string.Join("\n", text.Split(['\n', '\r', '\v', '\f', '\u0085', '\u2028', '\u2029'])
            .Select(line => string.Join(" ", line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)))
            .Where(line => line.Length > 0));

    /// <summary>A plain-text summary from the server as the HTML the app keeps
    /// (a paragraph a line), which reads back as the same text.</summary>
    public static string Html(string text) =>
        string.Concat(Lines(text).Split('\n').Where(l => l.Length > 0).Select(l => $"<p>{Escape(l)}</p>"));

    public static string Escape(string s) =>
        s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;");
}

// MARK: - Change detection

/// <summary>Digests of a work as last agreed with the server: the whole work,
/// and each part that carries an edit stamp. A part that changed on the PC
/// since goes out with a fresh stamp, so the edit beats an older one made
/// elsewhere; a part that didn't goes out without one, so the server keeps its
/// own.</summary>
public sealed record CloudWorkHashes(string All, string Notes, string Star, string Flags, string Folders)
{
    /// <summary>Marks a work whose agreed copy isn't what the PC holds, so it goes out again.</summary>
    public static readonly CloudWorkHashes Dirty = new("", "", "", "", "");
}

public static class CloudHash
{
    public static string Of(string canonical) =>
        Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(canonical)).AsSpan(0, 16));

    public static CloudWorkHashes Work(CloudWork w)
    {
        var c = w.Comparable();
        return new CloudWorkHashes(
            Of(CloudJson.Canonical(c)),
            Of(CloudJson.Strings([c.Note ?? "\u0000", .. c.PersonalTags])),
            Of(c.Starred ? "1" : "0"),
            Of($"{(c.Pinned ? 1 : 0)}{(c.Following ? 1 : 0)}"),
            Of(CloudJson.Strings(c.Folders)));
    }

    public static string Position(CloudPosition p) => Of(CloudJson.Canonical(p.Sanitized()));
    public static string Stat(CloudStat s) => Of(CloudJson.Canonical(s.Sanitized()));
}

// MARK: - Merging the server's answer

/// <summary>Which stamped parts of a work changed on the PC while a request was out.</summary>
[Flags]
public enum CloudChanged
{
    None = 0,
    Notes = 1,
    Star = 2,
    Flags = 4,
    Folders = 8,
    All = Notes | Star | Flags | Folders,
}

public static class CloudMerge
{
    public static CloudChanged Changed(CloudWorkHashes before, CloudWorkHashes now)
    {
        var c = CloudChanged.None;
        if (before.Notes != now.Notes) c |= CloudChanged.Notes;
        if (before.Star != now.Star) c |= CloudChanged.Star;
        if (before.Flags != now.Flags) c |= CloudChanged.Flags;
        if (before.Folders != now.Folders) c |= CloudChanged.Folders;
        return c;
    }

    private static long T(DateTimeOffset? d) => d is { } v ? CloudLimits.Seconds(v) : long.MinValue;

    /// <summary>Whether <paramref name="a"/> carries newer AO3 details than
    /// <paramref name="b"/> (the server's <c>fresherDetails</c>).</summary>
    public static bool FresherDetails(CloudWork a, CloudWork b)
    {
        if (T(a.Updated) != T(b.Updated)) return T(a.Updated) > T(b.Updated);
        if ((a.ChaptersWritten ?? -1) != (b.ChaptersWritten ?? -1)) return (a.ChaptersWritten ?? -1) > (b.ChaptersWritten ?? -1);
        return (a.Hits ?? -1) > (b.Hits ?? -1);
    }

    /// <summary>The PC's work after taking the server's copy in (Swift:
    /// <c>CloudMerge.work</c>).
    /// <para><paramref name="known"/>: the PC had synced this work before.
    /// Then each stamped part (notes, star, pin and follow, folders) is the
    /// server's, which already holds this PC's last edit, unless the PC
    /// changed it while the request was out (<paramref name="changed"/>). The
    /// first time, the two copies are joined the way the sync folder's backup
    /// joins two devices (newest note, star and flags OR'd, folders unioned),
    /// and whatever the server lacks goes back to it on the next request.</para>
    /// <para>AO3 details come from the fresher copy, the reading place from
    /// the one read last, and the saved date is the later one, either way.</para></summary>
    public static CloudWork Work(CloudWork local, CloudWork server, bool known, CloudChanged changed)
    {
        var s = server.Sanitized();
        var o = local.Clone();
        if (!FresherDetails(local, s))
        {
            // A tie keeps the server's, like the server does.
            o.Title = s.Title;
            o.Author = s.Author;
            o.AuthorUsername = s.AuthorUsername.Length == 0 ? local.AuthorUsername : s.AuthorUsername;
            o.Summary = CloudText.Lines(local.Summary) == CloudText.Lines(s.Summary) ? local.Summary : s.Summary;
            o.Rating = s.Rating;
            o.Warnings = s.Warnings;
            o.Categories = s.Categories;
            o.Fandoms = s.Fandoms;
            o.Characters = s.Characters;
            o.Relationships = s.Relationships;
            o.Freeforms = s.Freeforms;
            o.Language = s.Language;
            o.Words = s.Words;
            o.ChaptersWritten = s.ChaptersWritten;
            o.ChaptersTotal = s.ChaptersTotal;
            o.Complete = s.Complete;
            o.Kudos = s.Kudos;
            o.Hits = s.Hits;
            o.Bookmarks = s.Bookmarks;
            o.Comments = s.Comments;
            o.Published = s.Published;
            o.Updated = s.Updated;
        }
        var saved = CloudLimits.Second(local.SavedAt);
        o.SavedAt = saved > s.SavedAt ? saved : s.SavedAt;
        if (T(s.LastReadAt) > T(local.LastReadAt))
        {
            o.LastReadAt = s.LastReadAt;
            o.LastReadChapter = s.LastReadChapter;
            o.Progress = s.Progress;
        }

        if (known)
        {
            if (!changed.HasFlag(CloudChanged.Notes)) (o.Note, o.PersonalTags, o.NotesAt) = (s.Note, s.PersonalTags, s.NotesAt);
            if (!changed.HasFlag(CloudChanged.Star)) o.Starred = s.Starred;
            if (!changed.HasFlag(CloudChanged.Flags)) (o.Pinned, o.Following) = (s.Pinned, s.Following);
            if (!changed.HasFlag(CloudChanged.Folders)) o.Folders = s.Folders;
        }
        else
        {
            var notes = LibrarySyncManager.MergedNotes(
                new WorkNotes(local.Note, local.PersonalTags, local.NotesAt),
                new WorkNotes(s.Note, s.PersonalTags, s.NotesAt));
            (o.Note, o.PersonalTags, o.NotesAt) = (notes.Note, [.. notes.PersonalTags], notes.UpdatedAt);
            o.Starred = local.Starred || s.Starred;
            o.Pinned = local.Pinned || s.Pinned;
            o.Following = local.Following || s.Following;
            o.Folders = [.. local.Folders, .. s.Folders.Where(f => !local.Folders.Contains(f))];
        }
        return o;
    }

    /// <summary>The reading place moved last; a tie keeps the PC's.</summary>
    public static CloudPosition Position(CloudPosition local, CloudPosition server) =>
        CloudLimits.Seconds(server.UpdatedAt) > CloudLimits.Seconds(local.UpdatedAt) ? server : local;

    /// <summary>Reading time merges like the backup's: the most for each day,
    /// the widest span of dates, and a total never below the days' sum.</summary>
    public static CloudStat Stat(CloudStat local, CloudStat server)
    {
        var days = new Dictionary<string, double>(local.DaySeconds);
        foreach (var (day, seconds) in server.DaySeconds)
            days[day] = Math.Max(days.GetValueOrDefault(day), seconds);
        var o = local.Clone();
        if (o.Title.Length == 0) o.Title = server.Title;
        if (o.Author.Length == 0) o.Author = server.Author;
        if (o.Fandoms.Count == 0) o.Fandoms = [.. server.Fandoms];
        if (o.Categories.Count == 0) o.Categories = [.. server.Categories];
        if (o.Relationships.Count == 0) o.Relationships = [.. server.Relationships];
        if (o.Rating.Length == 0) o.Rating = server.Rating;
        if (o.WordCount <= 0) o.WordCount = server.WordCount;
        o.FirstReadAt = local.FirstReadAt < server.FirstReadAt ? local.FirstReadAt : server.FirstReadAt;
        o.LastReadAt = local.LastReadAt > server.LastReadAt ? local.LastReadAt : server.LastReadAt;
        o.DaySeconds = days;
        o.TotalSeconds = Math.Max(Math.Max(local.TotalSeconds, server.TotalSeconds), days.Values.Sum());
        o.MaxProgress = Math.Max(local.MaxProgress, server.MaxProgress);
        o.WorkComplete = local.WorkComplete || server.WorkComplete;
        return o;
    }
}

// MARK: - JSON

/// <summary>The wire JSON, by hand: dates as ISO 8601 in UTC with whole
/// seconds ("2026-12-10T09:41:00Z"), nulls written out (the server takes them
/// for every optional field) and <c>cursor</c> null on a first sync.</summary>
public static class CloudJson
{
    private static readonly JsonWriterOptions Options = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    public static string Date(DateTimeOffset d) =>
        CloudLimits.Second(d).UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);

    public static DateTimeOffset? ParseDate(string? text) =>
        DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var d)
            ? CloudLimits.Second(d) : null;

    public static byte[] Request(CloudSyncRequest r) => Write(w =>
    {
        w.WriteStartObject();
        if (r.Cursor is null) w.WriteNull("cursor"); else w.WriteString("cursor", r.Cursor);
        w.WriteStartArray("works");
        foreach (var work in r.Works) WriteWork(w, work);
        w.WriteEndArray();
        w.WriteStartArray("deleted");
        foreach (var d in r.Deleted)
        {
            w.WriteStartObject();
            w.WriteNumber("ao3Id", d.Ao3Id);
            w.WriteString("deletedAt", Date(d.DeletedAt));
            w.WriteEndObject();
        }
        w.WriteEndArray();
        w.WriteStartArray("positions");
        foreach (var p in r.Positions) WritePosition(w, p);
        w.WriteEndArray();
        w.WriteStartArray("stats");
        foreach (var s in r.Stats) WriteStat(w, s);
        w.WriteEndArray();
        w.WriteEndObject();
    });

    /// <summary>A fixed spelling of every field, for comparing and hashing.</summary>
    public static string Canonical(CloudWork work) => Encoding.UTF8.GetString(Write(w => WriteWork(w, work, all: true)));
    public static string Canonical(CloudPosition p) => Encoding.UTF8.GetString(Write(w => WritePosition(w, p)));
    public static string Canonical(CloudStat s) => Encoding.UTF8.GetString(Write(w => WriteStat(w, s)));
    public static string Strings(IEnumerable<string> items) => Encoding.UTF8.GetString(Write(w =>
    {
        w.WriteStartArray();
        foreach (var s in items) w.WriteStringValue(s);
        w.WriteEndArray();
    }));

    private static byte[] Write(Action<Utf8JsonWriter> body)
    {
        using var stream = new MemoryStream();
        using (var w = new Utf8JsonWriter(stream, Options)) body(w);
        return stream.ToArray();
    }

    private static void Str(Utf8JsonWriter w, string name, string? value)
    {
        if (value is null) w.WriteNull(name); else w.WriteString(name, value);
    }

    private static void Int(Utf8JsonWriter w, string name, int? value)
    {
        if (value is { } v) w.WriteNumber(name, v); else w.WriteNull(name);
    }

    private static void Dbl(Utf8JsonWriter w, string name, double? value)
    {
        if (value is { } v && double.IsFinite(v)) w.WriteNumber(name, v); else w.WriteNull(name);
    }

    private static void Day(Utf8JsonWriter w, string name, DateTimeOffset? value) => Str(w, name, value is { } d ? Date(d) : null);

    private static void List(Utf8JsonWriter w, string name, IEnumerable<string> items)
    {
        w.WriteStartArray(name);
        foreach (var s in items) w.WriteStringValue(s);
        w.WriteEndArray();
    }

    /// <summary>One work; <paramref name="all"/> adds <c>wantToRead</c>, which only the server sends.</summary>
    private static void WriteWork(Utf8JsonWriter w, CloudWork x, bool all = false)
    {
        w.WriteStartObject();
        w.WriteNumber("ao3Id", x.Ao3Id);
        w.WriteString("title", x.Title);
        w.WriteString("author", x.Author);
        w.WriteString("authorUsername", x.AuthorUsername);
        w.WriteString("summary", x.Summary);
        w.WriteString("rating", x.Rating);
        List(w, "warnings", x.Warnings);
        List(w, "categories", x.Categories);
        List(w, "fandoms", x.Fandoms);
        List(w, "characters", x.Characters);
        List(w, "relationships", x.Relationships);
        List(w, "freeforms", x.Freeforms);
        w.WriteString("language", x.Language);
        Int(w, "words", x.Words);
        Int(w, "chaptersWritten", x.ChaptersWritten);
        Int(w, "chaptersTotal", x.ChaptersTotal);
        w.WriteBoolean("complete", x.Complete);
        Int(w, "kudos", x.Kudos);
        Int(w, "hits", x.Hits);
        Int(w, "bookmarks", x.Bookmarks);
        Int(w, "comments", x.Comments);
        Day(w, "published", x.Published);
        Day(w, "updated", x.Updated);
        Day(w, "savedAt", x.SavedAt);
        Day(w, "lastReadAt", x.LastReadAt);
        Int(w, "lastReadChapter", x.LastReadChapter);
        Dbl(w, "progress", x.Progress);
        w.WriteBoolean("starred", x.Starred);
        Day(w, "starredAt", x.StarredAt);
        w.WriteBoolean("pinned", x.Pinned);
        w.WriteBoolean("following", x.Following);
        Day(w, "flagsAt", x.FlagsAt);
        List(w, "folders", x.Folders);
        Day(w, "foldersAt", x.FoldersAt);
        Str(w, "note", x.Note);
        List(w, "personalTags", x.PersonalTags);
        Day(w, "notesAt", x.NotesAt);
        w.WriteBoolean("downloaded", x.Downloaded);
        if (all && x.WantToRead is { } want) w.WriteBoolean("wantToRead", want);
        w.WriteEndObject();
    }

    private static void WritePosition(Utf8JsonWriter w, CloudPosition p)
    {
        w.WriteStartObject();
        w.WriteNumber("ao3Id", p.Ao3Id);
        w.WriteNumber("chapterIndex", p.ChapterIndex);
        w.WriteNumber("paragraphIndex", p.ParagraphIndex);
        w.WriteString("title", p.Title);
        w.WriteString("author", p.Author);
        w.WriteString("updatedAt", Date(p.UpdatedAt));
        w.WriteEndObject();
    }

    private static void WriteStat(Utf8JsonWriter w, CloudStat s)
    {
        w.WriteStartObject();
        w.WriteNumber("ao3Id", s.Ao3Id);
        w.WriteString("title", s.Title);
        w.WriteString("author", s.Author);
        List(w, "fandoms", s.Fandoms);
        List(w, "categories", s.Categories);
        List(w, "relationships", s.Relationships);
        w.WriteString("rating", s.Rating);
        w.WriteNumber("wordCount", s.WordCount);
        w.WriteString("firstReadAt", Date(s.FirstReadAt));
        w.WriteString("lastReadAt", Date(s.LastReadAt));
        w.WriteNumber("totalSeconds", double.IsFinite(s.TotalSeconds) ? s.TotalSeconds : 0);
        w.WriteStartObject("daySeconds");
        foreach (var (day, seconds) in s.DaySeconds.OrderBy(d => d.Key, StringComparer.Ordinal))
            w.WriteNumber(day, double.IsFinite(seconds) ? seconds : 0);
        w.WriteEndObject();
        w.WriteNumber("maxProgress", double.IsFinite(s.MaxProgress) ? s.MaxProgress : 0);
        w.WriteBoolean("workComplete", s.WorkComplete);
        w.WriteEndObject();
    }

    // MARK: Reading

    /// <summary>The server's answer; throws <see cref="CloudException"/> when it can't be read.</summary>
    public static CloudSyncResponse Response(ReadOnlySpan<byte> json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json.ToArray());
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) throw CloudException.Unreadable();
            var r = new CloudSyncResponse
            {
                Cursor = GetString(root, "cursor") ?? throw CloudException.Unreadable(),
                More = GetBool(root, "more"),
            };
            foreach (var e in Array(root, "works")) if (ReadWork(e) is { } w) r.Works.Add(w);
            foreach (var e in Array(root, "deleted"))
                if (GetInt(e, "ao3Id") is { } id && ParseDate(GetString(e, "deletedAt")) is { } at)
                    r.Deleted.Add(new CloudDeletion(id, at));
            foreach (var e in Array(root, "positions")) if (ReadPosition(e) is { } p) r.Positions.Add(p);
            foreach (var e in Array(root, "stats")) if (ReadStat(e) is { } s) r.Stats.Add(s);
            if (root.TryGetProperty("account", out var account) && account.ValueKind == JsonValueKind.Object
                && GetString(account, "email") is { } email && GetString(account, "plan") is { } plan)
                r.Account = new CloudAccount(email, plan);
            if (root.TryGetProperty("pass", out var pass) && pass.ValueKind == JsonValueKind.Object)
            {
                r.HasPass = true;
                r.PassToken = GetString(pass, "token");
            }
            return r;
        }
        catch (JsonException)
        {
            throw CloudException.Unreadable();
        }
    }

    private static IEnumerable<JsonElement> Array(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Array
            ? v.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.Object).ToList()
            : [];

    private static string? GetString(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static bool GetBool(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;

    private static int? GetInt(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d)
            && double.IsFinite(d) ? (int)Math.Clamp(Math.Floor(d), int.MinValue, int.MaxValue) : null;

    private static double? GetDouble(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d) && double.IsFinite(d) ? d : null;

    private static List<string> GetStrings(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Array
            ? v.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.String).Select(x => x.GetString()!).ToList()
            : [];

    private static CloudWork? ReadWork(JsonElement e)
    {
        if (GetInt(e, "ao3Id") is not { } id || ParseDate(GetString(e, "savedAt")) is not { } savedAt) return null;
        return new CloudWork
        {
            Ao3Id = id,
            Title = GetString(e, "title") ?? "",
            Author = GetString(e, "author") ?? "",
            AuthorUsername = GetString(e, "authorUsername") ?? "",
            Summary = GetString(e, "summary") ?? "",
            Rating = GetString(e, "rating") ?? "",
            Warnings = GetStrings(e, "warnings"),
            Categories = GetStrings(e, "categories"),
            Fandoms = GetStrings(e, "fandoms"),
            Characters = GetStrings(e, "characters"),
            Relationships = GetStrings(e, "relationships"),
            Freeforms = GetStrings(e, "freeforms"),
            Language = GetString(e, "language") ?? "",
            Words = GetInt(e, "words"),
            ChaptersWritten = GetInt(e, "chaptersWritten"),
            ChaptersTotal = GetInt(e, "chaptersTotal"),
            Complete = GetBool(e, "complete"),
            Kudos = GetInt(e, "kudos"),
            Hits = GetInt(e, "hits"),
            Bookmarks = GetInt(e, "bookmarks"),
            Comments = GetInt(e, "comments"),
            Published = ParseDate(GetString(e, "published")),
            Updated = ParseDate(GetString(e, "updated")),
            SavedAt = savedAt,
            LastReadAt = ParseDate(GetString(e, "lastReadAt")),
            LastReadChapter = GetInt(e, "lastReadChapter"),
            Progress = GetDouble(e, "progress"),
            Starred = GetBool(e, "starred"),
            StarredAt = ParseDate(GetString(e, "starredAt")),
            Pinned = GetBool(e, "pinned"),
            Following = GetBool(e, "following"),
            FlagsAt = ParseDate(GetString(e, "flagsAt")),
            Folders = GetStrings(e, "folders"),
            FoldersAt = ParseDate(GetString(e, "foldersAt")),
            Note = GetString(e, "note"),
            PersonalTags = GetStrings(e, "personalTags"),
            NotesAt = ParseDate(GetString(e, "notesAt")),
            Downloaded = GetBool(e, "downloaded"),
            WantToRead = e.TryGetProperty("wantToRead", out var want) && want.ValueKind is JsonValueKind.True or JsonValueKind.False
                ? want.GetBoolean() : null,
        };
    }

    private static CloudPosition? ReadPosition(JsonElement e)
    {
        if (GetInt(e, "ao3Id") is not { } id || ParseDate(GetString(e, "updatedAt")) is not { } at) return null;
        return new CloudPosition(id, GetInt(e, "chapterIndex") ?? 0, GetInt(e, "paragraphIndex") ?? 0,
            GetString(e, "title") ?? "", GetString(e, "author") ?? "", at);
    }

    private static CloudStat? ReadStat(JsonElement e)
    {
        if (GetInt(e, "ao3Id") is not { } id
            || ParseDate(GetString(e, "firstReadAt")) is not { } first
            || ParseDate(GetString(e, "lastReadAt")) is not { } last)
            return null;
        var days = new Dictionary<string, double>();
        if (e.TryGetProperty("daySeconds", out var d) && d.ValueKind == JsonValueKind.Object)
            foreach (var p in d.EnumerateObject())
                if (p.Value.ValueKind == JsonValueKind.Number && p.Value.TryGetDouble(out var v) && double.IsFinite(v))
                    days[p.Name] = v;
        return new CloudStat
        {
            Ao3Id = id,
            Title = GetString(e, "title") ?? "",
            Author = GetString(e, "author") ?? "",
            Fandoms = GetStrings(e, "fandoms"),
            Categories = GetStrings(e, "categories"),
            Relationships = GetStrings(e, "relationships"),
            Rating = GetString(e, "rating") ?? "",
            WordCount = GetInt(e, "wordCount") ?? 0,
            FirstReadAt = first,
            LastReadAt = last,
            TotalSeconds = GetDouble(e, "totalSeconds") ?? 0,
            DaySeconds = days,
            MaxProgress = GetDouble(e, "maxProgress") ?? 0,
            WorkComplete = GetBool(e, "workComplete"),
        };
    }
}
