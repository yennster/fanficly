using System.Globalization;

namespace Fanficly.Core;

/// <summary>Loads and saves the per-work reading position.</summary>
public static class ReadingProgressStore
{
    /// <summary>The saved chapter + paragraph anchor for a work, or null.</summary>
    public static (int Chapter, int Paragraph)? Load(int ao3Id, LibraryStore store) =>
        store.GetReadingProgress(ao3Id) is { } rec ? (rec.ChapterIndex, rec.ParagraphIndex) : null;

    /// <summary>Where the reader opens a work: this device's saved place, unless
    /// <paramref name="synced"/>, the last-read entry synced from another device
    /// (<see cref="WidgetProgressStore.Load"/>), is for this work and strictly
    /// newer (see <see cref="OpeningProgressPolicy"/>, #160). When the synced entry
    /// wins, this PC takes it as its own record (#337): the
    /// <see cref="ReadingProgress"/> row and the saved work's <c>LastRead*</c> move
    /// to the synced place, stamped with the synced entry's own date, not now. So
    /// the Library row shows it, a later open finds it after the other device has
    /// read a different story (the synced entry holds only one), and it isn't
    /// stamped as newer than it is: the backup merge, which keeps the newer
    /// <c>UpdatedAt</c>, still orders it correctly. Later calls tie and change
    /// nothing. The Swift <c>ReadingProgressStore.openingAnchor</c>.</summary>
    public static ReadingAnchor? LoadForOpening(int ao3Id, LibraryStore store, WidgetStoryProgress? synced)
    {
        var rec = store.GetReadingProgress(ao3Id);
        var anchor = OpeningProgressPolicy.Anchor(
            ao3Id, rec is null ? null : new ReadingAnchor(rec.ChapterIndex, rec.ParagraphIndex), rec?.UpdatedAt, synced);
        if (anchor is { } place
            && OpeningProgressPolicy.AdoptedEntry(ao3Id, rec is not null, rec?.UpdatedAt, synced) is { UpdatedAt: { } syncedAt } entry)
        {
            Adopt(entry, place, syncedAt, rec, store);
        }
        return anchor;
    }

    /// <summary>Writes a synced place into this PC's records with its own date.
    /// Nothing else a save does: the synced entry already holds it (no widget
    /// write) and nothing was read here (no streak day).</summary>
    private static void Adopt(WidgetStoryProgress entry, ReadingAnchor place, DateTimeOffset syncedAt,
                              ReadingProgress? rec, LibraryStore store)
    {
        if (rec is not null)
        {
            rec.ChapterIndex = place.Chapter;
            rec.ParagraphIndex = place.Paragraph;
            if (entry.Title.Length > 0) rec.Title = entry.Title;
            if (entry.Author.Length > 0) rec.Author = entry.Author;
            rec.UpdatedAt = syncedAt;
        }
        else
        {
            store.Insert(new ReadingProgress(entry.Id, place.Chapter, place.Paragraph, entry.Title, entry.Author, syncedAt));
        }

        if (store.GetWork(entry.Id) is { } work && (work.LastReadAt is not { } lastRead || lastRead < syncedAt))
        {
            work.LastReadAt = syncedAt;
            work.LastReadChapter = place.Chapter;
            work.LastReadProgress = entry.ClampedProgress;
        }

        using (LibrarySyncManager.ReadingActivity()) store.TrySave();
    }

    /// <summary>Saves the reading position, stamps the saved work's
    /// <c>LastRead*</c> fields, and — when <paramref name="progress"/> is known —
    /// feeds the last-read widget store with the same timestamp (so a resume
    /// tap on this device always ties, never overrides). Also records a
    /// reading event for the streak. It doesn't rebuild the library widgets'
    /// data: saves come every 1.5 s while reading and those lists show nothing
    /// a place changes (#165).</summary>
    public static void Save(int ao3Id, int chapter, int paragraph, string title, string author,
                            LibraryStore store, double? progress = null, bool syncWidgetImmediately = false)
    {
        var now = DateTimeOffset.Now;
        if (store.GetReadingProgress(ao3Id) is { } rec)
        {
            rec.ChapterIndex = chapter;
            rec.ParagraphIndex = paragraph;
            rec.Title = title;
            rec.Author = author;
            rec.UpdatedAt = now;
        }
        else
        {
            store.Insert(new ReadingProgress(ao3Id, chapter, paragraph, title, author, now));
        }

        if (store.GetWork(ao3Id) is { } work)
        {
            work.LastReadAt = now;
            work.LastReadChapter = chapter;
            if (progress is { } p) work.LastReadProgress = p;
        }

        using (LibrarySyncManager.ReadingActivity()) store.TrySave();

        // A hidden work never becomes the last-read entry: hiding it from the
        // work page closes the reader, whose closing save would otherwise put
        // its title straight back in the widget and the jump list (#209).
        if (progress is { } value && !HiddenWorkStore.IsHidden(ao3Id, store))
        {
            LibraryHooks.SaveWidgetProgress?.Invoke(new WidgetProgressUpdate(
                ao3Id, title, author, value, chapter, paragraph, now, syncWidgetImmediately));
        }

        LibraryHooks.RecordReadingEvent?.Invoke();
    }
}

// MARK: - Reading statistics

/// <summary>A half-open date interval [Start, End) — Foundation's <c>DateInterval</c>
/// as the Stats screen uses it.</summary>
public readonly record struct DateSpan(DateTimeOffset Start, DateTimeOffset End)
{
    public bool Contains(DateTimeOffset date) => date >= Start && date < End;

    /// <summary>The calendar week / month / year (or day) containing
    /// <paramref name="date"/> in <paramref name="timeZone"/> (local by default) —
    /// <c>Calendar.dateInterval(of:for:)</c>. Weeks start on
    /// <paramref name="firstDayOfWeek"/> (the current culture's by default).</summary>
    public static DateSpan Of(StatsCalendarUnit unit, DateTimeOffset date, TimeZoneInfo? timeZone = null, DayOfWeek? firstDayOfWeek = null)
    {
        var tz = timeZone ?? TimeZoneInfo.Local;
        var wall = TimeZoneInfo.ConvertTime(date, tz).DateTime.Date;
        DateTime start, end;
        switch (unit)
        {
            case StatsCalendarUnit.Day:
                start = wall;
                end = wall.AddDays(1);
                break;
            case StatsCalendarUnit.Week:
                var first = firstDayOfWeek ?? CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek;
                var back = ((int)wall.DayOfWeek - (int)first + 7) % 7;
                start = wall.AddDays(-back);
                end = start.AddDays(7);
                break;
            case StatsCalendarUnit.Month:
                start = new DateTime(wall.Year, wall.Month, 1);
                end = start.AddMonths(1);
                break;
            default:
                start = new DateTime(wall.Year, 1, 1);
                end = start.AddYears(1);
                break;
        }
        return new DateSpan(ReadingStatsAggregator.StartOfDay(start, tz), ReadingStatsAggregator.StartOfDay(end, tz));
    }
}

public enum StatsCalendarUnit { Day, Week, Month, Year }

/// <summary>A pure snapshot of a <see cref="ReadingStat"/>, so the aggregation
/// that drives the Stats screen can be tested away from the database.</summary>
public sealed record ReadingStatSnapshot(
    int Ao3Id,
    string Title,
    string Author,
    IReadOnlyList<string> Fandoms,
    IReadOnlyList<string> Categories,
    IReadOnlyList<string> Relationships,
    string Rating,
    int WordCount,
    DateTimeOffset FirstReadAt,
    DateTimeOffset LastReadAt,
    double TotalSeconds,
    IReadOnlyDictionary<string, double> DaySeconds,
    /// <summary>Furthest reading position reached, 0…1.</summary>
    double MaxProgress = 0,
    /// <summary>Whether the underlying AO3 work is a completed work.</summary>
    bool WorkIsComplete = false)
{
    /// <summary>Clamped progress, defensive against out-of-range stored values.</summary>
    public double Progress => Math.Min(Math.Max(MaxProgress, 0), 1);

    /// <summary>Whether the reader finished the work — the same rule the Library
    /// row uses for its "Finished" badge (<see cref="ReadingCompletion"/>). Only
    /// finished works count toward "stories read", the yearly goal and the rating
    /// prompt; a work in progress read to its latest chapter is only caught up
    /// (#171).</summary>
    public bool IsFinished => Completion == ReadingCompletionKind.Finished;

    /// <summary>Read to the end of what's posted: finished, or caught up on a
    /// work in progress. Either is a fair sample of the reader's pace.</summary>
    public bool ReachedEnd => Completion is not null;

    public ReadingCompletionKind? Completion => ReadingCompletion.Of(Progress, WorkIsComplete);

    /// <summary>Words actually read: full length scaled by how far the reader
    /// got. Crediting the whole work for merely opening it was the bug.</summary>
    public int WordsRead => (int)Math.Round(WordCount * Progress, MidpointRounding.AwayFromZero);

    public bool Equals(ReadingStatSnapshot? other) =>
        other is not null &&
        Ao3Id == other.Ao3Id && Title == other.Title && Author == other.Author &&
        Fandoms.SequenceEqual(other.Fandoms) && Categories.SequenceEqual(other.Categories) &&
        Relationships.SequenceEqual(other.Relationships) && Rating == other.Rating &&
        WordCount == other.WordCount && FirstReadAt == other.FirstReadAt && LastReadAt == other.LastReadAt &&
        TotalSeconds.Equals(other.TotalSeconds) &&
        DaySeconds.Count == other.DaySeconds.Count &&
        DaySeconds.All(kv => other.DaySeconds.TryGetValue(kv.Key, out var v) && v.Equals(kv.Value)) &&
        MaxProgress.Equals(other.MaxProgress) && WorkIsComplete == other.WorkIsComplete;

    public override int GetHashCode() => HashCode.Combine(Ao3Id, Title, WordCount, TotalSeconds, MaxProgress);
}

/// <summary>A name with a tally (work count) for the "top fandoms / ships /
/// authors" lists. <see cref="Id"/> is the name, for stable list identity.</summary>
public readonly record struct ReadingTagCount(string Name, int Count)
{
    public string Id => Name;
}

/// <summary>The aggregated numbers shown on the Stats screen for one scope —
/// all-time or a single week/month/year period.</summary>
public sealed record ReadingStatsSummary(
    int StoriesRead,
    double TotalSeconds,
    int TotalWords,
    IReadOnlyList<ReadingTagCount> TopFandoms,
    IReadOnlyList<ReadingTagCount> TopCategories,
    IReadOnlyList<ReadingTagCount> TopRelationships,
    IReadOnlyList<ReadingTagCount> TopAuthors)
{
    public static ReadingStatsSummary Empty { get; } = new(0, 0, 0, [], [], [], []);

    public bool Equals(ReadingStatsSummary? other) =>
        other is not null &&
        StoriesRead == other.StoriesRead && TotalSeconds.Equals(other.TotalSeconds) && TotalWords == other.TotalWords &&
        TopFandoms.SequenceEqual(other.TopFandoms) && TopCategories.SequenceEqual(other.TopCategories) &&
        TopRelationships.SequenceEqual(other.TopRelationships) && TopAuthors.SequenceEqual(other.TopAuthors);

    public override int GetHashCode() => HashCode.Combine(StoriesRead, TotalSeconds, TotalWords, TopFandoms.Count);
}

/// <summary>Where the reader stands against their yearly goal (RM-011,
/// ReadingGoalProgress), from <see cref="ReadingStatsAggregator.GoalProgress"/>.
/// The goal is per-device (<see cref="ReadingGoal.StorageKey"/>) and never synced.</summary>
public sealed record ReadingGoalProgress(int Goal, int Finished, int Expected)
{
    /// <summary>0…1 for the progress ring; stays full once the goal is passed.</summary>
    public double Fraction => Goal > 0 ? Math.Min((double)Finished / Goal, 1) : 0;
    public bool IsComplete => Finished >= Goal;
    /// <summary>Stories ahead of an even pace (negative when behind).</summary>
    public int Ahead => Finished - Expected;

    /// <summary>"Goal reached", "On pace", "3 ahead", "2 behind".</summary>
    public string PaceLabel =>
        IsComplete ? "Goal reached"
        : Ahead == 0 ? "On pace"
        : Ahead > 0 ? $"{Ahead} ahead"
        : $"{-Ahead} behind";
}

public static class ReadingGoal
{
    /// <summary>Stories to finish this year; 0 means no goal. Per-device, not
    /// synced or backed up. The Swift <c>@AppStorage</c> key.</summary>
    public const string StorageKey = "reading.yearlyGoal";
}

/// <summary>Pure aggregation over <see cref="ReadingStatSnapshot"/>s. Time is
/// bucketed per calendar day, so any <see cref="DateSpan"/> (a week, month,
/// year, or null for all-time) rolls up from the same data.</summary>
public static class ReadingStatsAggregator
{
    /// <summary>"yyyy-MM-dd" in the given time zone (local by default) — the
    /// <see cref="ReadingStat.DaySeconds"/> key.</summary>
    public static string DayKey(DateTimeOffset date, TimeZoneInfo? timeZone = null) =>
        TimeZoneInfo.ConvertTime(date, timeZone ?? TimeZoneInfo.Local).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    /// <summary>Parse a "yyyy-MM-dd" key back to the start of that day.</summary>
    public static DateTimeOffset? DateFromDayKey(string key, TimeZoneInfo? timeZone = null)
    {
        if (!DateTime.TryParseExact(key, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var day))
            return null;
        return StartOfDay(day, timeZone ?? TimeZoneInfo.Local);
    }

    /// <summary>The instant a wall-clock date's day starts in <paramref name="tz"/>
    /// (skipping forward past a DST gap at midnight, as Foundation does).</summary>
    internal static DateTimeOffset StartOfDay(DateTime wallDate, TimeZoneInfo tz)
    {
        var wall = DateTime.SpecifyKind(wallDate.Date, DateTimeKind.Unspecified);
        var probe = wall;
        for (var i = 0; i < 24 * 4 && tz.IsInvalidTime(probe); i++) probe = probe.AddMinutes(15);
        return new DateTimeOffset(probe, tz.GetUtcOffset(probe));
    }

    /// <summary>The span from the earliest to the latest day with recorded
    /// reading, used to bound the period navigator. Null when there's no data.</summary>
    public static (DateTimeOffset Lower, DateTimeOffset Upper)? DataDateRange(
        IEnumerable<ReadingStatSnapshot> snapshots, TimeZoneInfo? timeZone = null)
    {
        DateTimeOffset? lo = null, hi = null;
        foreach (var snapshot in snapshots)
            foreach (var key in snapshot.DaySeconds.Keys)
            {
                if (DateFromDayKey(key, timeZone) is not { } d) continue;
                if (lo is null || d < lo) lo = d;
                if (hi is null || d > hi) hi = d;
            }
        return lo is { } l && hi is { } h ? (l, h) : null;
    }

    /// <summary>Aggregate snapshots for a scope. <paramref name="interval"/> null
    /// means all-time; otherwise only days within [Start, End) count — both for
    /// the time total and for which works/tags are included.</summary>
    public static ReadingStatsSummary Summarize(IEnumerable<ReadingStatSnapshot> snapshots, DateSpan? interval,
                                                TimeZoneInfo? timeZone = null, int topCount = 8)
    {
        // Per snapshot: seconds read inside the interval (all-time = total).
        double SecondsInScope(ReadingStatSnapshot s)
        {
            if (interval is not { } span) return s.TotalSeconds;
            var sum = 0.0;
            foreach (var (key, secs) in s.DaySeconds)
            {
                if (DateFromDayKey(key, timeZone) is not { } day) continue;
                // Interval is [start, end); a day key is the start of its day.
                if (day >= span.Start && day < span.End) sum += secs;
            }
            return sum;
        }

        // Whether the work was read on any day inside the interval. This, not
        // "time > 0", decides period membership so works backfilled from old
        // reading history — a read date but zero recorded time — still show up
        // in their week/month/year (and the yearly wrap).
        bool WasReadInScope(ReadingStatSnapshot s)
        {
            if (interval is not { } span) return true;
            foreach (var key in s.DaySeconds.Keys)
            {
                if (DateFromDayKey(key, timeZone) is not { } day) continue;
                if (day >= span.Start && day < span.End) return true;
            }
            return false;
        }

        var scoped = snapshots
            .Where(s => interval is null || WasReadInScope(s))
            .Select(s => (Snapshot: s, Seconds: SecondsInScope(s)))
            .ToList();
        if (scoped.Count == 0) return ReadingStatsSummary.Empty;

        var totalSeconds = scoped.Sum(x => x.Seconds);
        var works = scoped.Select(x => x.Snapshot).ToList();
        // Words read reflects how far the reader got; stories read counts only
        // works the reader finished.
        var totalWords = works.Sum(w => w.WordsRead);

        return new ReadingStatsSummary(
            StoriesRead: works.Count(w => w.IsFinished),
            TotalSeconds: totalSeconds,
            TotalWords: totalWords,
            TopFandoms: Rank(works.SelectMany(w => w.Fandoms), topCount),
            TopCategories: Rank(works.SelectMany(w => w.Categories), topCount),
            TopRelationships: Rank(works.SelectMany(w => w.Relationships), topCount),
            TopAuthors: Rank(works.Where(w => w.Author.Length > 0).Select(w => w.Author), topCount));
    }

    /// <summary>Progress toward a yearly goal of <paramref name="goal"/> finished
    /// stories, given how many the reader has finished so far in the year
    /// containing <paramref name="now"/>. Null when there's no goal (zero or
    /// negative), which hides the ring. Pace compares against an even spread
    /// across the year, rounded down so nobody starts January 1st already behind.</summary>
    public static ReadingGoalProgress? GoalProgress(int finished, int goal, DateTimeOffset now, TimeZoneInfo? timeZone = null)
    {
        if (goal <= 0) return null;
        var year = DateSpan.Of(StatsCalendarUnit.Year, now, timeZone);
        var length = (year.End - year.Start).TotalSeconds;
        var elapsed = length > 0 ? Math.Clamp((now - year.Start).TotalSeconds / length, 0, 1) : 0;
        var expected = (int)Math.Floor(goal * elapsed);
        return new ReadingGoalProgress(goal, Math.Max(finished, 0), expected);
    }

    /// <summary>Tally occurrences of each name, most common first. Ties break
    /// alphabetically so the order is deterministic.</summary>
    public static IReadOnlyList<ReadingTagCount> Rank(IEnumerable<string> names, int topCount)
    {
        var counts = new Dictionary<string, int>();
        foreach (var raw in names)
        {
            var name = raw.Trim();
            if (name.Length == 0) continue;
            counts[name] = counts.GetValueOrDefault(name) + 1;
        }
        return counts
            .Select(kv => new ReadingTagCount(kv.Key, kv.Value))
            .OrderByDescending(t => t.Count)
            .ThenBy(t => t.Name, StringComparer.Ordinal)
            .Take(topCount)
            .ToList();
    }
}

/// <summary>Settings → Reading Stats (Swift's <c>ReadingStatsSetting</c>): whether
/// the app keeps reading stats. On unless the reader turns it off. Off, nothing
/// new is recorded, the Stats tab and the Library's stats strip are hidden, and
/// the backfill waits. What's already recorded stays (and stays in the sync
/// folder's backup), so turning it back on shows it again. Per device.</summary>
public static class ReadingStatsSetting
{
    public const string Key = "reading.stats.enabled";

    public static bool IsEnabled(IKeyValueStore? settings = null) =>
        (settings ?? KeyValueStores.Default).GetBool(Key, true);
}

/// <summary>Records active reading time into <see cref="ReadingStat"/> rows.</summary>
public static class ReadingStatsStore
{
    /// <summary>Record <paramref name="seconds"/> of active reading for a work,
    /// creating or updating its row and refreshing the metadata snapshot. Time
    /// is bucketed into the calendar day of <paramref name="date"/>. Non-empty
    /// metadata overwrites the snapshot; empty fields are left untouched so a
    /// later read lacking metadata can't wipe it. Progress only ever advances.
    /// Returns true when this call is what finished the story (it wasn't
    /// finished before, it is now) — the cue for the rating prompt. With
    /// Reading Stats turned off in Settings it records nothing and returns false.</summary>
    public static bool Record(int ao3Id, string title, string author,
                              IReadOnlyList<string> fandoms, IReadOnlyList<string> categories,
                              IReadOnlyList<string> relationships,
                              string rating, int wordCount, double seconds, LibraryStore store,
                              double progress = 0, bool isComplete = false,
                              DateTimeOffset? date = null, TimeZoneInfo? timeZone = null,
                              IKeyValueStore? settings = null)
    {
        if (!ReadingStatsSetting.IsEnabled(settings)) return false;
        if (!double.IsFinite(seconds) || seconds < 0) return false;
        var when = date ?? DateTimeOffset.Now;
        bool justFinished;
        var clampedProgress = double.IsFinite(progress) ? Math.Min(Math.Max(progress, 0), 1) : 0;
        var dayKey = ReadingStatsAggregator.DayKey(when, timeZone);
        if (store.GetReadingStat(ao3Id) is { } stat)
        {
            var wasFinished = stat.Snapshot.IsFinished;
            if (title.Length > 0) stat.Title = title;
            if (author.Length > 0) stat.Author = author;
            if (fandoms.Count > 0) stat.Fandoms = fandoms;
            if (categories.Count > 0) stat.Categories = categories;
            if (relationships.Count > 0) stat.Relationships = relationships;
            if (rating.Length > 0) stat.Rating = rating;
            if (wordCount > 0) stat.WordCount = wordCount;
            stat.LastReadAt = when;
            stat.TotalSeconds += seconds;
            var days = new Dictionary<string, double>(stat.DaySeconds);
            days[dayKey] = days.GetValueOrDefault(dayKey) + seconds;
            stat.DaySeconds = days;
            if (isComplete && !stat.WorkIsComplete)
            {
                // A work in progress has just been completed. Its furthest point
                // was measured against fewer chapters, so being caught up then
                // isn't having read it now (#171): start again from where the
                // reader is. A span still at the opening position reports no
                // progress, so wait for one that has some.
                if (clampedProgress > 0)
                {
                    stat.MaxProgress = clampedProgress;
                    stat.WorkIsComplete = true;
                }
            }
            else
            {
                stat.MaxProgress = Math.Max(stat.MaxProgress, clampedProgress);
            }
            justFinished = !wasFinished && stat.Snapshot.IsFinished;
        }
        else
        {
            var created = new ReadingStat(
                ao3Id, title, author, fandoms, categories, relationships, rating, wordCount,
                firstReadAt: when, lastReadAt: when,
                totalSeconds: seconds, daySeconds: new Dictionary<string, double> { [dayKey] = seconds },
                maxProgress: clampedProgress, workIsComplete: isComplete);
            store.Insert(created);
            justFinished = created.Snapshot.IsFinished;
        }
        using (LibrarySyncManager.ReadingActivity()) store.TrySave();
        return justFinished;
    }

    /// <summary>Every <see cref="ReadingStat"/> as a value snapshot for aggregation.</summary>
    public static IReadOnlyList<ReadingStatSnapshot> Snapshots(LibraryStore store) =>
        store.All<ReadingStat>().Select(s => s.Snapshot).ToList();
}

/// <summary>Seeds <see cref="ReadingStat"/> rows from reading history that
/// predates the Stats feature, so people who'd already read fics don't open
/// the Stats tab to a blank screen.
///
/// The source is every <see cref="ReadingProgress"/> row, enriched with the
/// saved <see cref="Work"/>'s metadata, plus any Work with a LastReadAt. Words
/// read and "finished" come from saved reading progress — never the full
/// length of a work merely opened. The app never recorded historical reading
/// time, so backfilled rows carry zero seconds; a zero-valued day bucket on the
/// last-read date still dates each read so it lands in the right period.
///
/// It also enriches stat rows that predate progress tracking (MaxProgress 0),
/// without touching their real recorded time. Runs after the launch restore
/// (so synced history is covered too); a per-id lookup and a one-shot flag
/// keep it from duplicating rows or lowering progress.</summary>
public static class ReadingStatsBackfill
{
    /// <summary>v2: also enriches stat rows created before progress was tracked.</summary>
    public const string BackfilledKey = "reading.stats.backfilled.v2";

    /// <summary>A value view of one previously-read work.</summary>
    public sealed record Candidate(
        int Ao3Id,
        string Title,
        string Author,
        IReadOnlyList<string> Fandoms,
        IReadOnlyList<string> Categories,
        IReadOnlyList<string> Relationships,
        string Rating,
        int WordCount,
        /// <summary>Furthest progress the existing history shows, 0…1.</summary>
        double MaxProgress,
        bool IsComplete,
        DateTimeOffset ReadDate);

    /// <summary>Run the migration once, then set the flag.</summary>
    public static void RunIfNeeded(LibraryStore store, IKeyValueStore? defaults = null)
    {
        var settings = defaults ?? KeyValueStores.Default;
        if (settings.GetBool(BackfilledKey)) return;
        // Reading Stats turned off: wait, unflagged, so it runs once they're back on.
        if (!ReadingStatsSetting.IsEnabled(settings)) return;
        Backfill(store);
        settings.SetBool(BackfilledKey, true);
    }

    /// <summary>The insertion + enrichment pass, without the flag gate. Returns
    /// the number of new rows inserted (enrichment isn't counted).</summary>
    public static int Backfill(LibraryStore store)
    {
        var inserted = 0;
        var changed = false;
        foreach (var c in Candidates(store))
        {
            if (store.GetReadingStat(c.Ao3Id) is { } stat)
            {
                // Only fill in a missing (zero) progress, never lower a value the
                // live recorder set. Time and day buckets are left untouched.
                if (stat.MaxProgress == 0 && c.MaxProgress > 0)
                {
                    stat.MaxProgress = c.MaxProgress;
                    changed = true;
                }
                if (c.IsComplete && !stat.WorkIsComplete)
                {
                    stat.WorkIsComplete = true;
                    changed = true;
                }
                continue;
            }
            var dayKey = ReadingStatsAggregator.DayKey(c.ReadDate);
            store.Insert(new ReadingStat(
                c.Ao3Id, c.Title, c.Author, c.Fandoms, c.Categories, c.Relationships, c.Rating, c.WordCount,
                firstReadAt: c.ReadDate, lastReadAt: c.ReadDate,
                totalSeconds: 0, daySeconds: new Dictionary<string, double> { [dayKey] = 0 },
                maxProgress: c.MaxProgress, workIsComplete: c.IsComplete));
            inserted++;
        }
        if (inserted > 0 || changed) store.TrySave();
        return inserted;
    }

    /// <summary>One candidate per previously-read work: ReadingProgress rows
    /// joined to their saved Work, unioned with any Work that has a LastReadAt
    /// but no progress row. Progress-only works carry just title/author.</summary>
    public static IReadOnlyList<Candidate> Candidates(LibraryStore store)
    {
        var works = store.All<Work>();
        var worksById = new Dictionary<int, Work>();
        foreach (var w in works) worksById.TryAdd(w.Ao3Id, w);
        var progress = store.All<ReadingProgress>();

        // How far through a work the existing data shows: the saved
        // LastReadProgress fraction, else the chapter reached over the chapter
        // count. Unknown ⇒ 0.
        static double Fraction(Work? work, int? chapter)
        {
            if (work?.LastReadProgress is { } p && double.IsFinite(p) && p > 0) return Math.Min(1, p);
            if (work is not null && (chapter ?? work.LastReadChapter) is { } ch && ch >= 1)
            {
                var total = Math.Max(work.TotalChapters ?? 0, work.ChapterCount);
                if (total > 1) return Math.Min(1, (double)ch / total);
            }
            return 0;
        }

        var byId = new Dictionary<int, Candidate>();
        foreach (var p in progress)
        {
            worksById.TryGetValue(p.Ao3Id, out var work);
            byId[p.Ao3Id] = new Candidate(
                p.Ao3Id,
                work?.Title ?? p.Title,
                work?.AuthorName ?? p.Author,
                work?.Fandoms ?? [],
                work?.Categories ?? [],
                work?.Relationships ?? [],
                work?.Rating ?? "",
                work?.WordCount ?? 0,
                Fraction(work, p.ChapterIndex),
                work?.IsComplete ?? false,
                p.UpdatedAt);
        }
        foreach (var work in works)
        {
            if (work.LastReadAt is null || byId.ContainsKey(work.Ao3Id)) continue;
            byId[work.Ao3Id] = new Candidate(
                work.Ao3Id, work.Title, work.AuthorName, work.Fandoms, work.Categories, work.Relationships,
                work.Rating, work.WordCount, Fraction(work, null), work.IsComplete,
                work.LastReadAt ?? DateTimeOffset.Now);
        }
        return byId.Values.ToList();
    }
}

/// <summary>Reading-time estimates ("~45 min") from the reader's own pace
/// (Swift <c>ReadingSpeed</c>, RM-003). Computed from <see cref="ReadingStat"/>
/// on the fly, so nothing new is persisted.</summary>
public static class ReadingSpeed
{
    /// <summary>The pace used until there's enough of the reader's own reading.</summary>
    public const double DefaultWordsPerMinute = 250;
    /// <summary>Personal paces outside 120–600 are almost always a reader left
    /// open or skimmed, so they're clamped rather than trusted.</summary>
    public const double MinWordsPerMinute = 120, MaxWordsPerMinute = 600;
    /// <summary>Finished works with recorded time needed before the personal pace is used.</summary>
    public const int MinimumFinishedWorks = 3;

    /// <summary>Personal words per minute: the median of each finished work's own
    /// pace (words read over active minutes, clamped to 120–600), counting only
    /// works with recorded time (backfilled reads have none). Per work, so one
    /// long work skimmed to the end or a re-read can't swing every estimate.
    /// <see cref="DefaultWordsPerMinute"/> until there are
    /// <see cref="MinimumFinishedWorks"/> such works.</summary>
    public static double WordsPerMinute(IEnumerable<ReadingStatSnapshot> snapshots)
    {
        var paces = snapshots
            .Where(s => s.ReachedEnd && s.TotalSeconds > 0 && s.WordsRead > 0)
            .Select(s => Math.Clamp(s.WordsRead / (s.TotalSeconds / 60), MinWordsPerMinute, MaxWordsPerMinute))
            .Order()
            .ToList();
        if (paces.Count < MinimumFinishedWorks) return DefaultWordsPerMinute;
        var mid = paces.Count / 2;
        return paces.Count % 2 == 0 ? (paces[mid - 1] + paces[mid]) / 2 : paces[mid];
    }

    private sealed record CachedPace(LibraryStore Store, int Version, double Pace);
    private static readonly object s_gate = new();
    private static LibraryStore? s_watched;
    private static int s_version;
    private static CachedPace? s_cached;

    /// <summary>The pace from every stat in the library, cached until the
    /// library next saves a <see cref="ReadingStat"/> (Swift sets it once near
    /// the root), so result rows don't each copy every stat.</summary>
    public static double WordsPerMinute(LibraryStore store)
    {
        lock (s_gate)
        {
            if (!ReferenceEquals(store, s_watched))
            {
                if (s_watched is not null) s_watched.Changed -= Invalidate;
                s_watched = store;
                store.Changed += Invalidate;
                Interlocked.Increment(ref s_version);
            }
        }
        var version = Volatile.Read(ref s_version);
        if (s_cached is { } cached && cached.Version == version && ReferenceEquals(cached.Store, store)) return cached.Pace;
        var pace = WordsPerMinute(store.All<ReadingStat>().Select(s => s.Snapshot));
        s_cached = new CachedPace(store, version, pace);
        return pace;
    }

    // Raised on the saving thread, possibly under the store's lock, so it only
    // bumps the version and never takes s_gate.
    private static void Invalidate(LibraryEntityKinds kinds)
    {
        if ((kinds & LibraryEntityKinds.ReadingStats) != 0) Interlocked.Increment(ref s_version);
    }

    /// <summary>Whole minutes to read <paramref name="words"/> (rounded), null for no words.</summary>
    public static int? Minutes(int words, double wordsPerMinute)
    {
        if (words <= 0) return null;
        var pace = wordsPerMinute > 0 ? wordsPerMinute : DefaultWordsPerMinute;
        return (int)Math.Round(words / pace, MidpointRounding.AwayFromZero);
    }

    /// <summary>"&lt;1 min", "~45 min", "~2 hr 5 min", or "~12 hr" (past ten
    /// hours the minutes are noise). Null when there's no word count.</summary>
    public static string? Estimate(int words, double wordsPerMinute = DefaultWordsPerMinute)
    {
        if (Minutes(words, wordsPerMinute) is not { } total) return null;
        if (total < 1) return "<1 min";
        if (total < 60) return $"~{total} min";
        int hours = total / 60, rest = total % 60;
        return rest == 0 || hours >= 10 ? $"~{hours} hr" : $"~{hours} hr {rest} min";
    }

    /// <summary>The Narrator form of <see cref="Estimate"/>: "About 2 hours 5 minutes to read".</summary>
    public static string? SpokenEstimate(int words, double wordsPerMinute = DefaultWordsPerMinute)
    {
        if (Minutes(words, wordsPerMinute) is not { } total) return null;
        if (total < 1) return "Under a minute to read";
        static string Unit(int n, string name) => $"{n} {name}{(n == 1 ? "" : "s")}";
        if (total < 60) return $"About {Unit(total, "minute")} to read";
        int hours = total / 60, rest = total % 60;
        return rest == 0 || hours >= 10
            ? $"About {Unit(hours, "hour")} to read"
            : $"About {Unit(hours, "hour")} {Unit(rest, "minute")} to read";
    }
}

/// <summary>The Stats screen's number formats (Swift <c>StatsView.formatDuration</c>
/// / <c>formatWords</c>).</summary>
public static class StatsFormat
{
    /// <summary>"12h 34m" / "45m" / "&lt;1m" / "0m". Active reading time, never zero-padded.</summary>
    public static string FormatDuration(double seconds)
    {
        var total = (int)Math.Round(seconds, MidpointRounding.AwayFromZero);
        if (total < 60) return total <= 0 ? "0m" : "<1m";
        var hours = total / 3600;
        var minutes = total % 3600 / 60;
        if (hours > 0) return minutes > 0 ? $"{hours}h {minutes}m" : $"{hours}h";
        return $"{minutes}m";
    }

    /// <summary>Compact word count: "1.2M", "340K", "8,500" (grouped per culture).</summary>
    public static string FormatWords(int words)
    {
        if (words >= 1_000_000) return (words / 1_000_000.0).ToString("0.0", CultureInfo.InvariantCulture) + "M";
        if (words >= 10_000) return $"{words / 1000}K";
        return words.ToString("N0", CultureInfo.CurrentCulture);
    }
}

public enum ReadingCompletionKind { Finished, CaughtUp }

/// <summary>How far a reader has got with a work once they reach the end of
/// what's posted (#171; Swift: <c>ReadingCompletion</c>). Progress is measured
/// against the chapters posted, so reading the latest chapter of a "10/40" work
/// gives 1.0: that's being caught up, not finishing it. One rule for the Library
/// row, search badges and Stats.</summary>
public static class ReadingCompletion
{
    /// <summary>Finished: a complete work read to the end (95% is enough, for
    /// end notes and comments). Caught up: a work in progress read to its latest
    /// chapter, which doesn't count as a story read, toward the yearly goal or
    /// for the rating prompt. Null while the reader is still partway.</summary>
    public static ReadingCompletionKind? Of(double progress, bool isComplete)
    {
        if (!double.IsFinite(progress)) return null;
        if (isComplete) return progress >= 0.95 ? ReadingCompletionKind.Finished : null;
        return progress >= 0.99 ? ReadingCompletionKind.CaughtUp : null;
    }

    /// <summary>A saved position (0…1 of the chapters posted when it was saved),
    /// capped at the share of today's chapters the reader has reached, so new
    /// chapters posted since read as partway again instead of staying at 100%.
    /// Progress within chapter n of N never passes n / N, so this only lowers
    /// stale values.</summary>
    public static double Progress(double raw, int? chapterReached, int chaptersPosted)
    {
        var p = double.IsFinite(raw) ? Math.Clamp(raw, 0, 1) : 0;
        if (chapterReached is not { } chapter || chapter < 1 || chaptersPosted <= chapter) return p;
        return Math.Min(p, (double)chapter / chaptersPosted);
    }

    /// <summary>Two devices' furthest points for one work, merged in sync. When
    /// only one side knows the work is complete, its progress (restarted when
    /// the work was completed) wins over the other side's, which was measured
    /// against fewer chapters; otherwise the furthest point. Null (an older
    /// backup without the flag) is unknown, so it falls back to the furthest
    /// point.</summary>
    public static double MergedProgress(double a, bool? aComplete, double b, bool? bComplete)
    {
        if (aComplete == true && bComplete == false) return a;
        if (bComplete == true && aComplete == false) return b;
        return Math.Max(a, b);
    }

    /// <summary>"Caught up (10/40)", or "(10/?)" while the total isn't known.</summary>
    public static string CaughtUpText(int chaptersPosted, int? totalChapters) =>
        $"Caught up ({chaptersPosted}/{(totalChapters is { } total ? total.ToString(System.Globalization.CultureInfo.InvariantCulture) : "?")})";

    public static string CaughtUpAccessibilityLabel(int chaptersPosted, int? totalChapters)
    {
        var posted = chaptersPosted == 1 ? "1 chapter" : $"{chaptersPosted} chapters";
        return totalChapters is { } total ? $"Caught up, {posted} of {total}" : $"Caught up, {posted} so far";
    }
}
