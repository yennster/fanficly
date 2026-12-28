using System.Diagnostics;
using FlaUI.Core.Tools;
using FlaUI.Core.WindowsAPI;

namespace Fanficly.UITests;

/// <summary>Launch, navigation and window-level behaviour, at a laptop-sized
/// window (the sidebar expanded) and a narrow one (the sidebar folded away).</summary>
public sealed partial class SmokeTests
{
    private static readonly FormFactor Laptop = new("laptop", 1280, 800);

    [Fact]
    public void LaunchesInDemoModeWithAHeader()
    {
        using var s = AppSession.Launch(Laptop);
        Assert.True(s.IsRunning);
        Assert.False(string.IsNullOrEmpty(s.HeaderTitle), "The screen header has no title.");
        Assert.NotNull(s.ById("sidebar.library"));
    }

    [Theory]
    [InlineData("laptop")]
    [InlineData("compact")]
    public void EveryTabOpensFromItsShortcut(string size)
    {
        using var s = AppSession.Launch(size == "laptop" ? Laptop : FormFactor.Compact);
        var titles = new HashSet<string>();
        foreach (var raw in AppSession.TabOrder)
        {
            Assert.True(s.OpenTab(raw), $"Ctrl shortcut didn't open {raw}.");
            var title = s.HeaderTitle;
            Assert.False(string.IsNullOrEmpty(title), $"{raw} has no header title.");
            titles.Add(title);
            Assert.True(s.IsRunning, $"The app quit opening {raw}.");
        }
        Assert.Equal(AppSession.TabOrder.Length, titles.Count);
    }

    [Fact]
    public void SidebarItemOpensItsTab()
    {
        using var s = AppSession.Launch(Laptop);
        var item = s.ById("sidebar.library");
        Assert.NotNull(item);
        s.Activate(item!);
        Assert.True(Retry.WhileFalse(() => s.IsTabSelected("library"), TimeSpan.FromSeconds(4)).Result);
        Assert.True(s.WaitForHeader("Library"));
    }

    /// <summary>Marked for Later and AO3 History have no Ctrl+number (Ctrl+1–9 are taken, as ⌘1–9
    /// are on the Mac), so they open from the sidebar and from <c>-tab</c>; demo mode
    /// is signed in, so it shows the demo list.</summary>
    [Fact]
    public void TabsWithoutAShortcutOpenFromTheSidebarAndLaunchArgument()
    {
        foreach (var raw in AppSession.TabsWithoutShortcut)
        {
            using (var s = AppSession.Launch(Laptop))
            {
                var item = s.ById($"sidebar.{raw}");
                Assert.NotNull(item);
                s.Activate(item!);
                Assert.True(Retry.WhileFalse(() => s.IsTabSelected(raw), TimeSpan.FromSeconds(4)).Result, $"The sidebar didn't open {raw}.");
                Assert.NotNull(s.ById($"{raw}.list", 8));
            }
            using (var s = AppSession.Launch(Laptop, "-tab", raw))
            {
                Assert.True(Retry.WhileFalse(() => s.IsTabSelected(raw), TimeSpan.FromSeconds(6)).Result, $"-tab didn't open {raw}.");
            }
        }
    }

    [Fact]
    public void AboutReadsItsStringsFromTheResourceTable()
    {
        using var s = AppSession.Launch(Laptop);
        Assert.True(s.OpenTab("settings"));
        var about = s.ById("settings.about");
        Assert.NotNull(about);
        s.Activate(about!);
        // A missing table or entry would show its key (About_Title) instead.
        Assert.True(s.WaitForHeader("About"), $"About's header reads \"{s.HeaderTitle}\".");
        Assert.Equal("Rate Fanficly in the Microsoft Store", s.ById("settings.rate")?.Name);
        Assert.Equal("Source on GitHub", s.ById("settings.source")?.Name);
    }

    /// <summary>Settings → What's New (#422) lists the releases from the shared changelog.</summary>
    [Fact]
    public void WhatsNewOpensFromSettings()
    {
        using var s = AppSession.Launch(Laptop);
        Assert.True(s.OpenTab("settings"));
        var row = s.ById("settings.whatsNew");
        Assert.NotNull(row);
        s.Activate(row!);
        Assert.True(s.WaitForHeader("What's New"), $"What's New's header reads \"{s.HeaderTitle}\".");
        Assert.NotNull(s.ById("settings.whatsNew.page", 8));
    }

    /// <summary>Settings → Get Help shows the diagnostics before anything is sent,
    /// with no account name in them, and both places it can go.</summary>
    [Fact]
    public void GetHelpShowsTheDiagnostics()
    {
        using var s = AppSession.Launch(Laptop);
        Assert.True(s.OpenTab("settings"));
        var row = s.ById("settings.support");
        Assert.NotNull(row);
        s.Activate(row!);
        Assert.True(s.WaitForHeader("Get Help"), $"Get Help's header reads \"{s.HeaderTitle}\".");
        var text = s.ById("support.diagnostics", 8)?.Name ?? "";
        Assert.Contains("— Diagnostics —", text);
        Assert.Contains("Crashes in the last 30 days", text);
        Assert.DoesNotContain("demo_reader", text);
        Assert.Equal("Ask in GitHub Discussions, Public", s.ById("support.discussion")?.Name);
        Assert.Equal("Email the developer, Private", s.ById("support.email")?.Name);
    }

    [Fact]
    public void LaunchArgumentOpensATab()
    {
        using var s = AppSession.Launch(Laptop, "-tab", "popular");
        Assert.True(Retry.WhileFalse(() => s.IsTabSelected("popular"), TimeSpan.FromSeconds(6)).Result);
    }

    [Fact]
    public void BackReturnsToTheTabRoot()
    {
        using var s = AppSession.Launch(Laptop);
        Assert.True(s.OpenTab("browse"));
        var root = s.HeaderTitle;
        Assert.True(s.Tap(6, "TV Shows"), "No TV Shows category on Browse.");
        Assert.True(Retry.WhileFalse(() => s.HeaderTitle != root, TimeSpan.FromSeconds(6)).Result, "TV Shows didn't open.");
        s.GoBack();
        Assert.True(s.WaitForHeader(root), "Alt+Left didn't go back.");
    }

    /// <summary>A work in a series (demo work 90003, from Recently Viewed) shows
    /// "Part 3 of …" in its header, which opens the series' works.</summary>
    [Fact]
    public void SeriesOpensFromTheWorkHeader()
    {
        using var s = AppSession.Launch(Laptop);
        Assert.True(s.OpenTab("recentlyViewed"));
        Assert.True(s.Tap(8, "history.90003"), "Of Maps and Mistakes isn't in Recently Viewed.");
        Assert.True(s.Tap(15, "work.series.5", "Part 3 of The Lighthouse Letters"), "The work header has no series row.");
        Assert.True(s.WaitForHeader("The Lighthouse Letters"), "The series didn't open.");
        Assert.NotNull(s.ById("series.works", 8));
        s.GoBack();
        // The reader hides the app header once a work loads, so look for its series row.
        Assert.True(s.ById("work.series.5", 8) is not null, "Back didn't return to the work.");
    }

    [Fact]
    public void ZoomAndFullScreenKeysKeepTheAppRunning()
    {
        using var s = AppSession.Launch(Laptop);
        s.Keys(VirtualKeyShort.CONTROL, VirtualKeyShort.OEM_PLUS);
        s.Keys(VirtualKeyShort.CONTROL, VirtualKeyShort.OEM_PLUS);
        s.Keys(VirtualKeyShort.CONTROL, VirtualKeyShort.OEM_MINUS);
        s.Keys(VirtualKeyShort.CONTROL, VirtualKeyShort.SHIFT, VirtualKeyShort.OEM_PLUS);
        s.Keys(VirtualKeyShort.CONTROL, VirtualKeyShort.SHIFT, VirtualKeyShort.OEM_MINUS);
        s.Keys(VirtualKeyShort.CONTROL, VirtualKeyShort.KEY_0);
        s.Keys(VirtualKeyShort.F11);
        s.Keys(VirtualKeyShort.F11);
        Assert.True(s.IsRunning);
        Assert.True(s.OpenTab("library"));
    }

    /// <summary>A second launch (a link, a jump-list task, a toast) hands its
    /// arguments to the running window and exits.</summary>
    [Fact]
    public void SecondLaunchIsRedirectedToTheRunningWindow()
    {
        using var s = AppSession.Launch(Laptop);
        Assert.True(s.OpenTab("search"));
        using var second = Process.Start(new ProcessStartInfo(AppSession.ExePath, "-demoMode -tab library") { UseShellExecute = false })!;
        Assert.True(second.WaitForExit(20_000), "The second copy kept running.");
        Assert.True(s.IsRunning);
        Assert.True(Retry.WhileFalse(() => s.IsTabSelected("library"), TimeSpan.FromSeconds(8)).Result,
            "The running window didn't switch to Library.");
    }

    [Fact]
    public void SearchDeepLinkOpensSearch()
    {
        using var s = AppSession.Launch(Laptop, "fanficly://search?query=slow%20burn");
        Assert.True(Retry.WhileFalse(() => s.IsTabSelected("search"), TimeSpan.FromSeconds(8)).Result);
    }
}
