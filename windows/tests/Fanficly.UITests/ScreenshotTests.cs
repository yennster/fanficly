using FlaUI.Core.Tools;
using FlaUI.Core.WindowsAPI;
using Xunit.Abstractions;

namespace Fanficly.UITests;

/// <summary>
/// Walks the demo app through the same screens as the Apple app's
/// <c>ScreenshotTests.runCaptureFlow</c> and saves each as a PNG, with the
/// same names (01-home … 12-bookmarks), at three window sizes. Output goes to
/// <c>FANFICLY_SCREENSHOTS</c>, else <c>windows/artifacts/screenshots</c>, one
/// folder per size. A screen that can't be reached is reported, and the test
/// fails if any are missing, so a stale picture can't go unnoticed.
/// </summary>
public sealed class ScreenshotTests(ITestOutputHelper output)
{
    private static string OutputRoot =>
        Environment.GetEnvironmentVariable("FANFICLY_SCREENSHOTS") is { Length: > 0 } dir
            ? dir
            : Path.Combine(AppSession.WindowsRoot, "artifacts", "screenshots");

    /// <summary>Every icon the app uses, a page at a time, into <c>icons/</c>, and
    /// fails naming any icon this PC's icon font can't draw (it would show as
    /// an empty box).</summary>
    [Fact]
    public void CaptureIconGallery()
    {
        using var s = AppSession.Launch(FormFactor.Desktop, "-iconGallery");
        Assert.True(s.WaitForHeader("Icons", 10), "The icon gallery didn't open.");
        var folder = Path.Combine(OutputRoot, "icons");
        var scroller = s.Window.FindAllDescendants()
            .FirstOrDefault(e => e.Patterns.Scroll.PatternOrDefault?.VerticallyScrollable.ValueOrDefault == true);
        var scroll = scroller?.Patterns.Scroll.PatternOrDefault;
        var viewSize = Math.Max(5, scroll?.VerticalViewSize.ValueOrDefault ?? 100);
        for (var page = 0; page < 20; page++)
        {
            var percent = Math.Min(100, page * viewSize * 0.95);
            scroll?.SetScrollPercent(-1, percent);
            s.Settle(500);
            s.Snap(folder, $"icons-{page + 1}");
            if (scroll is null || percent >= 100) break;
        }

        var missing = new List<string>();
        var checkedCount = 0;
        foreach (var text in s.Window.FindAllDescendants(cf => cf.ByControlType(FlaUI.Core.Definitions.ControlType.Text)))
        {
            var m = System.Text.RegularExpressions.Regex.Match(text.Properties.Name.ValueOrDefault ?? "", @"^(\S+)\s+U\+([0-9A-F]{4,5})$");
            if (!m.Success) continue;
            checkedCount++;
            var cp = Convert.ToInt32(m.Groups[2].Value, 16);
            if (!IconFont.CanDraw(cp, out var family)) missing.Add($"{m.Groups[1].Value} U+{cp:X4} ({family})");
        }
        output.WriteLine($"Checked {checkedCount} icons.");
        foreach (var m in missing) output.WriteLine($"MISSING-ICON {m}");
        Assert.True(checkedCount > 0, "No icons found in the gallery.");
        Assert.True(missing.Count == 0, $"Icons the font can't draw: {string.Join(", ", missing)}");
    }

    [Theory]
    [InlineData("desktop")]
    [InlineData("tablet")]
    [InlineData("compact")]
    [InlineData("store")]
    public void CaptureMainScreens(string size)
    {
        var folder = Path.Combine(OutputRoot, size);
        var missing = new List<string>();
        var taken = new List<string>();

        void Snap(AppSession s, string name)
        {
            taken.Add(s.Snap(folder, name));
            output.WriteLine($"saved {name}");
        }

        void Step(string name, Func<bool> reach, AppSession s, int settle = 900)
        {
            bool ok;
            try { ok = reach(); }
            catch (Exception e) { output.WriteLine($"{name}: {e.Message}"); ok = false; }
            if (!ok)
            {
                missing.Add(name);
                // A picture of where it got stuck, outside the size folders so
                // it never reaches docs/ or the Store art.
                try { s.Snap(Path.Combine(OutputRoot, "failures"), $"{size}-{name}"); } catch (Exception) { }
                return;
            }
            s.Settle(settle);
            Snap(s, name);
        }

        using (var s = AppSession.Launch(FormFactor.Named(size)))
        {
            s.Settle(900);
            Snap(s, "01-home");

            Step("04-library", () => s.OpenTab("library"), s);
            Step("05-browse", () => s.OpenTab("browse"), s);
            Step("05-browse-fandoms", () => s.Tap(6, "TV Shows") && s.ByIdPrefix("browse.fandom.", 8) is not null || s.HeaderTitle == "TV Shows", s);
            s.GoBack();
            Step("10-popular", () => s.OpenTab("popular"), s);
            Step("06-recently-viewed", () => s.OpenTab("recentlyViewed"), s);
            Step("12-bookmarks", () => s.OpenTab("bookmarks") && s.ByIdPrefix("work.", 8) is not null, s);
            Step("07-reader-settings", () => s.OpenTab("settings") && s.Tap(6, "settings.reader", "Theme & typography"), s);
            s.GoBack();
            Step("08-privacy", () => s.WaitForHeader("Settings", 4) && s.Tap(6, "settings.privacy", "What this app sees and stores"), s);
        }

        // Search, the reader, comments and narration last, from a fresh launch,
        // as on Apple platforms: a reader left open would sit under the other tabs.
        using (var s = AppSession.Launch(FormFactor.Named(size)))
        {
            Step("02-search-results", () =>
            {
                if (!s.OpenTab("search")) return false;
                var box = s.Find(6, "search.box");
                if (box is null) { output.WriteLine("02-search-results: no search box"); return false; }
                // The end state of tapping the "Slow Burn" suggestion and typing
                // "complete": two chips over a page of results.
                const string query = "tag:\"Slow Burn\" complete";
                box.Focus();
                s.Keys(VirtualKeyShort.CONTROL, VirtualKeyShort.KEY_A);
                s.Type(query);
                if (box.Patterns.Value.PatternOrDefault is { } value && value.Value.ValueOrDefault != query)
                {
                    // Typing went elsewhere (focus moved): set the text directly.
                    output.WriteLine($"02-search-results: typed text read back as \"{value.Value.ValueOrDefault}\"");
                    value.SetValue(query);
                    box.Focus();
                }
                s.Keys(VirtualKeyShort.ENTER);
                if (s.ByIdPrefix("work.", 10) is not null) return true;
                // Once more, in case Enter landed before the box had focus.
                output.WriteLine($"02-search-results: no results after the first Enter; header \"{s.HeaderTitle}\"");
                box.Focus();
                s.Keys(VirtualKeyShort.ENTER);
                if (s.ByIdPrefix("work.", 10) is not null) return true;
                output.WriteLine("02-search-results: no results after the second Enter");
                return false;
            }, s);

            Step("03-reader", () =>
            {
                if (s.ByIdPrefix("work.", 4) is not { } row) return false;
                var before = s.HeaderTitle;
                s.Activate(row);
                return s.Find(10, "reader.content", "reader.page") is not null
                       || Retry.WhileFalse(() => s.HeaderTitle != before, TimeSpan.FromSeconds(8)).Result;
            }, s, settle: 1500);

            Step("11-comments", () =>
            {
                if (!s.Tap(4, "work.options", "Work options")) return false;
                if (!s.Tap(4, "work.options.comments", "Comments")) return false;
                return s.Find(8, "comments.list", "comment.composer", "comments.composer") is not null;
            }, s, settle: 1200);
            // Close the comments (a sheet closes with Esc; a page goes back).
            s.Keys(VirtualKeyShort.ESCAPE);
            if (s.Find(1, "comments.list") is not null) s.GoBack();

            Step("09-tts", () =>
            {
                if (s.Tap(3, "reader.listen", "Listen to chapter", "Listen")) return true;
                return s.Tap(3, "reader.aa", "Reader settings")
                       && s.Tap(4, "reader.listen", "Listen to chapter", "Listen");
            }, s, settle: 1500);
            s.Tap(1, "speech.stop", "Stop");
        }

        output.WriteLine($"{taken.Count} screenshots in {folder}");
        Assert.True(missing.Count == 0, $"Couldn't reach: {string.Join(", ", missing)}");
    }

    /// <summary>What's New (#422) for review, into <c>whats-new/&lt;size&gt;</c> (not a
    /// folder the docs or Store art read): the Settings row and the history it
    /// opens (the app doesn't pop it up after an update).</summary>
    [Theory]
    [InlineData("desktop")]
    [InlineData("tablet")]
    [InlineData("compact")]
    public void CaptureWhatsNew(string size)
    {
        var folder = Path.Combine(OutputRoot, "whats-new", size);
        using var s = AppSession.Launch(FormFactor.Named(size));
        Assert.True(s.OpenTab("settings"));
        var row = s.ById("settings.whatsNew");
        Assert.NotNull(row);
        row!.Patterns.ScrollItem.PatternOrDefault?.ScrollIntoView();
        s.Settle(800);
        s.Snap(folder, "whats-new-1-settings-row");
        s.Activate(row);
        Assert.True(s.WaitForHeader("What's New"), $"What's New's header reads \"{s.HeaderTitle}\".");
        s.Settle(1000);
        s.Snap(folder, "whats-new-2-history");
    }

    /// <summary>The Library's Fanficly Cloud line and + menu for review, into
    /// <c>library-cloud/&lt;size&gt;</c>: the line and the line opening Settings →
    /// Fanficly Cloud. The + menu's two items are checked, not pictured (a flyout
    /// is a popup the window capture leaves out).</summary>
    [Theory]
    [InlineData("desktop")]
    [InlineData("compact")]
    public void CaptureLibraryCloudStatus(string size)
    {
        var folder = Path.Combine(OutputRoot, "library-cloud", size);
        using var s = AppSession.Launch(FormFactor.Named(size), "-demoCloudStatus");
        Assert.True(s.OpenTab("library"));
        var status = s.ById("library.cloudStatus");
        Assert.NotNull(status);
        Assert.Contains("Fanficly Cloud", status!.Name ?? "");
        s.Settle(800);
        s.Snap(folder, "library-cloud-1-status");
        if (s.ById("library.addEPUBs") is { } add)
        {
            s.Activate(add);
            Assert.NotNull(s.ById("library.addEPUBFiles", 4));
            Assert.NotNull(s.ById("library.addEPUBFolder", 2));
            s.Keys(VirtualKeyShort.ESCAPE);
            s.Settle(400);
        }
        s.Activate(status);
        Assert.True(s.WaitForHeader("Fanficly Cloud"), $"Fanficly Cloud's header reads \"{s.HeaderTitle}\".");
        s.Settle(1000);
        s.Snap(folder, "library-cloud-2-settings");
    }

    /// <summary>Settings → Get Help for review, into <c>get-help/&lt;size&gt;</c> (not a
    /// folder the docs or Store art read): the Settings row and the screen.</summary>
    [Theory]
    [InlineData("desktop")]
    [InlineData("compact")]
    public void CaptureGetHelp(string size)
    {
        var folder = Path.Combine(OutputRoot, "get-help", size);
        using var s = AppSession.Launch(FormFactor.Named(size));
        Assert.True(s.OpenTab("settings"));
        var row = s.ById("settings.support");
        Assert.NotNull(row);
        row!.Patterns.ScrollItem.PatternOrDefault?.ScrollIntoView();
        s.Settle(800);
        s.Snap(folder, "get-help-1-settings-row");
        s.Activate(row);
        Assert.True(s.WaitForHeader("Get Help"), $"Get Help's header reads \"{s.HeaderTitle}\".");
        s.Settle(1000);
        s.Snap(folder, "get-help-2-screen");
    }

    /// <summary>Settings → App color &amp; icon (#271) for review, into
    /// <c>color-themes/&lt;size&gt;</c> (not a folder the docs or Store art read):
    /// purple, then Red picked (the offer to match the icon, accepted), then
    /// Teal in dark mode. It also checks the pixels: the preview's built-in switch
    /// turns red at once, and so does Settings' own switch behind the page, so
    /// the accent reaches controls on screen and off it without a relaunch.
    /// Demo mode's settings are in memory, so nothing carries over.</summary>
    [Theory]
    [InlineData("desktop")]
    [InlineData("compact")]
    public void CaptureColorThemes(string size)
    {
        var folder = Path.Combine(OutputRoot, "color-themes", size);
        using (var s = AppSession.Launch(FormFactor.Named(size)))
        {
            OpenColorThemes(s);
            s.Snap(folder, "1-purple");
            Assert.False(HasRed(s.ById("settings.colorTheme.preview"), topOnly: true), "The purple preview already shows red.");
            Assert.True(s.Tap(4, "settings.colorTheme.ao3Red"), "No Red swatch.");
            Assert.True(s.ById("settings.colorTheme.offer.use", 8) is not null, "Picking Red didn't offer the matching icon.");
            s.Settle(600);
            s.Snap(folder, "2-offer-icon");
            Assert.True(HasRed(s.ById("settings.colorTheme.preview"), topOnly: true), "The preview's built-in controls didn't take Red.");
            Assert.True(s.Tap(4, "settings.colorTheme.offer.use"));
            s.Settle(1000);
            var icon = s.ById("settings.iconTheme.ao3Red");
            Assert.True(icon?.Patterns.SelectionItem.PatternOrDefault?.IsSelected.Value == true, "The Red icon isn't selected.");
            s.Snap(folder, "3-ao3-red");
            // Alt+Left with a swatch focused goes back, not to the color on its left.
            s.GoBack();
            Assert.True(s.WaitForHeader("Settings"), $"Alt+Left left \"{s.HeaderTitle}\" up.");
            s.Settle(800);
            Assert.Contains(", Red", s.ById("settings.colorTheme")?.Name ?? "");
            // Settings was off screen when the color changed. Its "Show reading
            // progress" switch is on by default, so its fill is the accent.
            var toggle = s.ById("settings.showReadingProgress");
            Assert.True(HasRed(toggle), "Settings' own switch, off screen during the change, kept the old accent.");
            s.Snap(folder, "4-settings");
        }
        using (var s = AppSession.Launch(FormFactor.Named(size), "-set", "app.theme=dark"))
        {
            OpenColorThemes(s);
            Assert.True(s.Tap(4, "settings.colorTheme.teal"), "No Teal swatch.");
            Assert.True(s.ById("settings.colorTheme.offer.use", 8) is not null, "Picking Teal didn't offer the matching icon.");
            s.Settle(1000);
            s.Snap(folder, "5-teal-dark");
            // The three icon groups act as one choice: a cute icon clears purple.
            Assert.True(s.Tap(4, "settings.iconTheme.crown"), "No Crown icon.");
            s.Settle(600);
            Assert.True(s.ById("settings.iconTheme.crown")?.Patterns.SelectionItem.PatternOrDefault?.IsSelected.Value == true, "The Crown icon isn't selected.");
            Assert.False(s.ById("settings.iconTheme.purple")?.Patterns.SelectionItem.PatternOrDefault?.IsSelected.Value == true, "Purple stayed selected next to Crown.");
        }
        // Without Fanficly Cloud+: Cloud+ is offered, locked icons can't
        // be picked, and a locked color is only tried, gone again on leaving.
        using (var s = AppSession.Launch(FormFactor.Named(size), "-set", "app.cloudPlus=false"))
        {
            OpenColorThemes(s);
            Assert.True(s.ById("settings.cloudPlus.get", 8) is not null, "Locked, the screen didn't offer Fanficly Cloud+.");
            Assert.True(s.ById("settings.iconTheme.ao3Red")?.IsEnabled == false, "A locked icon can be picked.");
            Assert.True(s.Tap(4, "settings.colorTheme.ao3Red"), "No Red swatch.");
            s.Settle(1000);
            Assert.True(HasRed(s.ById("settings.colorTheme.preview"), topOnly: true), "Trying Red didn't show it.");
            Assert.True(s.ById("settings.colorTheme.offer.use", 2) is null, "A color being tried offered its icon.");
            s.Snap(folder, "6-locked-try");
            var focused = s.Automation.FocusedElement();
            var focus = focused is null ? "nothing" : $"{focused.Properties.AutomationId.ValueOrDefault} \"{focused.Properties.Name.ValueOrDefault}\"";
            s.GoBack();
            var back = s.WaitForHeader("Settings");
            if (!back) s.Snap(folder, "7-locked-back-failed");
            Assert.True(back, $"Alt+Left left \"{s.HeaderTitle}\" up (focus on {focus}).");
            s.Settle(800);
            Assert.DoesNotContain(", Red", s.ById("settings.colorTheme")?.Name ?? "");
            Assert.False(HasRed(s.ById("settings.showReadingProgress")), "A color only tried stayed after leaving the screen.");
            s.Snap(folder, "7-locked-back");

            OpenColorThemes(s);
            Assert.True(s.Tap(4, "settings.cloudPlus.get"), "No Get Fanficly Cloud+ row.");
            Assert.True(s.ById("cloudPlus.unlock", 8) is not null, "Get Fanficly Cloud+ didn't open the unlock dialog.");
            foreach (var feature in new[] { "colors", "icons", "badge", "edits", "extension", "shelves", "stats" })
                Assert.True(s.ById($"cloudPlus.feature.{feature}", 2) is not null, $"The unlock dialog left out {feature}.");
            s.Settle(1000);
            s.Snap(folder, "8-unlock");
            var inDialog = s.Automation.FocusedElement();
            var dialogFocus = inDialog is null ? "nothing" : $"{inDialog.Properties.AutomationId.ValueOrDefault} \"{inDialog.Properties.Name.ValueOrDefault}\"";
            s.Keys(VirtualKeyShort.ESCAPE);
            s.Settle(600);
            var closed = s.ById("cloudPlus.unlock", 1) is null;
            if (!closed) s.Snap(folder, "8-unlock-esc-failed");
            Assert.True(closed, $"Esc didn't close the unlock dialog (focus on {dialogFocus}, header \"{s.HeaderTitle}\").");
            Assert.Equal("App color & icon", s.HeaderTitle);
        }

        static void OpenColorThemes(AppSession s)
        {
            Assert.True(s.OpenTab("settings"));
            Assert.True(s.Tap(5, "settings.colorTheme"), "No App color & icon row in Settings.");
            Assert.True(s.WaitForHeader("App color & icon"), $"The row opened \"{s.HeaderTitle}\".");
            s.Settle(800);
        }

        // Red's fills (#990000 and the switch's #890000) and nothing purple or
        // grey. topOnly: the preview's first row (the built-in button, link and
        // switch), not its tag chips, which are the app's own brushes.
        static bool HasRed(FlaUI.Core.AutomationElements.AutomationElement? element, bool topOnly = false)
        {
            Assert.NotNull(element);
            BringIntoView(element!, topOnly ? 120 : int.MaxValue);
            using var bitmap = FlaUI.Core.Capturing.Capture.Element(element).Bitmap;
            var height = topOnly ? Math.Min(bitmap.Height, 60) : bitmap.Height;
            for (var y = 0; y < height; y += 2)
                for (var x = 0; x < bitmap.Width; x += 2)
                {
                    var p = bitmap.GetPixel(x, y);
                    if (p.R > 110 && p.G < 50 && p.B < 50) return true;
                }
            return false;
        }

        // The capture is of the screen, so the part checked must be on it. The
        // preview sits below the Cloud+ section, under the fold. WinUI's
        // bring-into-view scrolls with an animation, so wait for it, then check
        // the element's top `needed` pixels really are inside the scroller and
        // step the scroller until they are.
        static void BringIntoView(FlaUI.Core.AutomationElements.AutomationElement element, int needed)
        {
            element.Patterns.ScrollItem.PatternOrDefault?.ScrollIntoView();
            Thread.Sleep(800);
            var scroller = element.Parent;
            while (scroller is not null && scroller.Patterns.Scroll.PatternOrDefault?.VerticallyScrollable.ValueOrDefault != true)
                scroller = scroller.Parent;
            if (scroller?.Patterns.Scroll.PatternOrDefault is not { } scroll) return;
            bool Inside()
            {
                var view = scroller.BoundingRectangle;
                var rect = element.BoundingRectangle;
                var bottom = rect.Top + Math.Min(rect.Height, Math.Min(needed, view.Height));
                return rect.Top >= view.Top && bottom <= view.Bottom;
            }
            for (var step = 0; step < 60 && !Inside(); step++)
            {
                var down = element.BoundingRectangle.Top >= scroller.BoundingRectangle.Top;
                scroll.Scroll(FlaUI.Core.Definitions.ScrollAmount.NoAmount,
                    down ? FlaUI.Core.Definitions.ScrollAmount.SmallIncrement : FlaUI.Core.Definitions.ScrollAmount.SmallDecrement);
                Thread.Sleep(150);
            }
            Thread.Sleep(500);
            Assert.True(Inside(), $"Couldn't scroll {element.AutomationId} into view.");
        }
    }

    /// <summary>The reader page by page, a page into the chapter: a two-page
    /// spread on a wide window, one page on an upright one. "store" and
    /// "store-tablet" feed the Store art (windows/scripts/make_store_art.py).</summary>
    [Theory]
    [InlineData("desktop")]
    [InlineData("tablet")]
    [InlineData("store")]
    [InlineData("store-tablet")]
    public void CaptureReaderPages(string size)
    {
        var folder = Path.Combine(OutputRoot, size);
        using var s = AppSession.Launch(FormFactor.Named(size),
            "-demoLongChapters", "-set", "reader.mode.windows=pageByPage", "fanficly://resume/90001");
        var footer = s.ById("reader.pageFooter", 25);
        Assert.True(footer is not null, "The page-by-page reader didn't open.");
        Retry.WhileTrue(() => s.ById("reader.pageFooter", 1)?.Name == "Laying out pages", TimeSpan.FromSeconds(10));
        s.Settle(800);
        // Past the chapter's title page, by keyboard: in a capture-scale window
        // most of the page is off the screen, where a click can't reach.
        var before = s.ById("reader.pageFooter", 2)?.Name;
        s.Keys(VirtualKeyShort.NEXT);
        Retry.WhileTrue(() => s.ById("reader.pageFooter", 1)?.Name == before, TimeSpan.FromSeconds(4));
        s.Settle(1200);
        output.WriteLine($"{size}: {s.ById("reader.pageFooter", 2)?.Name}");
        s.Snap(folder, "13-reader-spread");
    }
}
