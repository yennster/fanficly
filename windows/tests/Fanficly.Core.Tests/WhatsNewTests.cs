using System.Runtime.CompilerServices;
using System.Text.RegularExpressions;

namespace Fanficly.Core.Tests;

/// <summary>What's New (#422; the Swift WhatsNewTests): the shared changelog's
/// releases for this app, which Settings → About → What's New lists.</summary>
public sealed partial class WhatsNewTests
{
    private const string Sample = """
        {
          "about": "ignored",
          "releases": [
            { "version": "2.1.0", "themes": [
                { "icon": "sparkles", "title": "Both", "detail": "Everywhere." },
                { "icon": "bell", "title": "Mac", "detail": "Apple only.", "platforms": ["apple"] },
                { "icon": "book", "title": "PC", "detail": "Windows only.", "platforms": ["windows"] }
            ] },
            { "version": "2.0.1", "date": "2026-11-02", "themes": [
                { "icon": "book", "title": "PC", "detail": "Windows only.", "platforms": ["windows"] }
            ] },
            { "version": "2.0.0", "date": "2026-10-19", "platforms": ["apple"], "themes": [
                { "icon": "book", "title": "Old", "detail": "From the release's platforms." }
            ] }
          ]
        }
        """;

    [Fact]
    public void KeepsOnlyThisAppsThemes_AndDropsEmptyReleases()
    {
        var windows = WhatsNew.Parse(Sample);
        Assert.Equal(["2.1.0", "2.0.1"], windows.Select(r => r.Version));
        Assert.Equal(["Both", "PC"], windows[0].Themes.Select(t => t.Title));
        Assert.Equal(new DateOnly(2026, 11, 2), windows[1].Date);
        Assert.Null(windows[0].Date);

        var apple = WhatsNew.Parse(Sample, "apple");
        Assert.Equal(["2.1.0", "2.0.0"], apple.Select(r => r.Version));
        Assert.Equal(["Both", "Mac"], apple[0].Themes.Select(t => t.Title));
        Assert.Equal(["Old"], apple[1].Themes.Select(t => t.Title));
    }

    [Fact]
    public void ShowsOnlyShippedReleases() =>
        Assert.Equal(["2.0.1"], WhatsNew.Released(WhatsNew.Parse(Sample)).Select(r => r.Version));

    [Fact]
    public void DisplayVersion_DropsATrailingZero()
    {
        Assert.Equal("1.14", new WhatsNewRelease("1.14.0", null, []).DisplayVersion);
        Assert.Equal("1.11.1", new WhatsNewRelease("1.11.1", null, []).DisplayVersion);
    }

    private static string AppFolder([CallerFilePath] string here = "") =>
        Path.GetFullPath(Path.Combine(Path.GetDirectoryName(here)!, "..", "..", "src", "Fanficly.App"));

    [GeneratedRegex(@"\[""([a-z0-9.]+)""\]\s*=|Symbols\.Add\(""([a-z0-9.]+)""")]
    private static partial Regex SymbolName();

    [Fact]
    public void TheEmbeddedChangelogIsValid_AndEveryIconHasAGlyph()
    {
        var all = WhatsNew.Parse(WhatsNew.EmbeddedJson(), "apple").Concat(WhatsNew.Parse(WhatsNew.EmbeddedJson()));
        var mine = WhatsNew.AllReleases;
        Assert.NotEmpty(mine);
        Assert.Equal(mine.Count, mine.Select(r => r.Version).Distinct().Count());

        // The icons are SF Symbol names; the app's Symbols map draws each one.
        var mapped = Directory.EnumerateFiles(Path.Combine(AppFolder(), "UI"), "*.cs")
            .SelectMany(file => SymbolName().Matches(File.ReadAllText(file))
                .Select(m => m.Groups[1].Success ? m.Groups[1].Value : m.Groups[2].Value))
            .ToHashSet();
        foreach (var release in all)
            foreach (var theme in release.Themes)
            {
                Assert.False(string.IsNullOrWhiteSpace(theme.Title), release.Version);
                Assert.False(string.IsNullOrWhiteSpace(theme.Detail), release.Version);
                Assert.True(mapped.Contains(theme.Icon), $"{release.Version}: no Windows glyph for {theme.Icon} (UI/Symbols.cs)");
            }
    }
}
