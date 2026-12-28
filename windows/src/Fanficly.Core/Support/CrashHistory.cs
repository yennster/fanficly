using System.Globalization;

namespace Fanficly.Core;

/// <summary>The app's recent crashes, for the support diagnostics (Swift's
/// <c>CrashHistory</c>, the same line). Each entry is only when, which build and
/// the kind of crash (the exception's type name), never a message or a stack
/// trace. It stays in a file on this PC: the reader sees the line in Get Help and
/// chooses whether to send it.</summary>
public sealed record CrashHistory(IReadOnlyList<CrashHistory.Entry> Entries)
{
    public readonly record struct Entry(DateTimeOffset At, string Version, string Kind);

    public const int Keep = 10;
    public static readonly TimeSpan Window = TimeSpan.FromDays(30);

    public static CrashHistory Empty { get; } = new([]);

    /// <summary>One crash a line: the time (round-trip format), the build and the
    /// kind, split by tabs. A line that doesn't read is skipped.</summary>
    public static CrashHistory Parse(string text)
    {
        var entries = new List<Entry>();
        foreach (var line in text.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            var parts = line.Split('\t');
            if (parts.Length != 3) continue;
            if (!DateTimeOffset.TryParse(parts[0], CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var at)) continue;
            entries.Add(new Entry(at, Clean(parts[1]), Clean(parts[2])));
        }
        return Empty.Adding(entries);
    }

    public string Serialize() => string.Concat(Entries.Select(e =>
        $"{e.At.ToString("O", CultureInfo.InvariantCulture)}\t{Clean(e.Version)}\t{Clean(e.Kind)}\n"));

    public static CrashHistory Load(string path)
    {
        try { return File.Exists(path) ? Parse(File.ReadAllText(path)) : Empty; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return Empty; }
    }

    public void Save(string path) => File.WriteAllText(path, Serialize());

    /// <summary>Adds crashes, newest kept, oldest dropped past <see cref="Keep"/>;
    /// one already held isn't added again.</summary>
    public CrashHistory Adding(IEnumerable<Entry> added)
    {
        var all = Entries.ToList();
        foreach (var entry in added)
            if (!all.Contains(entry)) all.Add(entry);
        return new CrashHistory(all.OrderBy(e => e.At).TakeLast(Keep).ToList());
    }

    /// <summary>Records one crash in the file at <paramref name="path"/>, as the
    /// process ends: synchronous, and never throws.</summary>
    public static void Record(string path, Entry entry)
    {
        try { Load(path).Adding([entry]).Save(path); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    public string Line(DateTimeOffset now)
    {
        var recent = Entries.Where(e => now - e.At <= Window).ToList();
        if (recent.Count == 0) return "Crashes in the last 30 days: none";
        var last = recent.MaxBy(e => e.At);
        return $"Crashes in the last 30 days: {recent.Count} · last: {last.Kind}, {last.Version}, {Ago(last.At, now)}";
    }

    public static string Ago(DateTimeOffset at, DateTimeOffset now)
    {
        var minutes = Math.Max(0, (int)((now - at).TotalSeconds / 60));
        if (minutes == 0) return "just now";
        if (minutes < 120) return $"{minutes} min ago";
        if (minutes < 48 * 60) return $"{minutes / 60} hr ago";
        return $"{minutes / (24 * 60)} days ago";
    }

    /// <summary>A crash's kind from the exception that ended the app: its type
    /// name only, as <c>NullReferenceException</c>.</summary>
    public static string KindOf(object? exception) => exception switch
    {
        AggregateException { InnerExceptions.Count: 1 } a => KindOf(a.InnerExceptions[0]),
        Exception e => Clean(e.GetType().Name),
        _ => "Crash",
    };

    private static string Clean(string text) =>
        new(text.Where(c => !char.IsControl(c)).Take(80).ToArray());

    public bool Equals(CrashHistory? other) => other is not null && Entries.SequenceEqual(other.Entries);

    public override int GetHashCode() => Entries.Count;
}
