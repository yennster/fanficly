using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>The window icons (#271), matching the Apple app's <c>AppIconOptionTests</c>.</summary>
public class AppIconTests
{
    [Fact]
    public void RawValues_MatchTheAppleApp_AndTheColorThemes()
    {
        Assert.Equal(
            [
                "purple", "ao3Red", "blue", "green", "teal", "rose", "graphite",
                "cherryBlossom", "flowers", "crown", "hearts", "sparkle", "spellbook",
                "memo", "sunny", "shapes", "moon", "plant",
            ],
            AppIcons.All.Select(i => i.RawValue()));
        foreach (var theme in ColorThemes.All)
        {
            Assert.Equal(theme.RawValue(), AppIcons.For(theme).RawValue());
            Assert.Equal(theme, AppIcons.For(theme).MatchingTheme());
        }
    }

    [Fact]
    public void UnknownOrMissing_IsPurple()
    {
        Assert.Equal(AppIcon.Purple, AppIcons.FromRaw(null));
        Assert.Equal(AppIcon.Purple, AppIcons.FromRaw("disco"));
        Assert.Equal(AppIcon.Crown, AppIcons.FromRaw("crown"));
        // A color theme's icon stored before the extra icons reads the same.
        Assert.Equal(AppIcon.Ao3Red, AppIcons.FromRaw("ao3Red"));
    }

    [Fact]
    public void Groups()
    {
        Assert.Equal([AppIcon.CherryBlossom, AppIcon.Flowers, AppIcon.Crown, AppIcon.Hearts, AppIcon.Sparkle, AppIcon.Spellbook],
            AppIcons.In(AppIconGroup.Cutesy));
        Assert.Equal([AppIcon.Memo, AppIcon.Sunny, AppIcon.Shapes, AppIcon.Moon, AppIcon.Plant],
            AppIcons.In(AppIconGroup.Incognito));
        Assert.Equal(ColorThemes.All.Count, AppIcons.In(AppIconGroup.Colors).Count);
        foreach (var icon in AppIcons.All.Where(i => i.Group() != AppIconGroup.Colors))
            Assert.Null(icon.MatchingTheme());
    }

    [Fact]
    public void TitlesAndAssetNames()
    {
        Assert.Equal("Red", AppIcon.Ao3Red.Title());
        Assert.Equal("Cherry Blossom", AppIcon.CherryBlossom.Title());
        Assert.Equal("AO3Red", AppIcon.Ao3Red.AssetName());
        Assert.Equal("CherryBlossom", AppIcon.CherryBlossom.AssetName());
        Assert.Equal(AppIcons.All.Count, AppIcons.All.Select(i => i.Title()).Distinct().Count());
    }

    [Fact]
    public void PurpleKeepsTheAppIcon_OthersHaveTheirOwn()
    {
        Assert.Equal(Path.Combine("Assets", "Fanficly.ico"), AppIcon.Purple.IconPath());
        Assert.Equal(Path.Combine("Assets", "Themes", "AppIcon-Moon.ico"), AppIcon.Moon.IconPath());
        Assert.Equal(AppIcons.All.Count, AppIcons.All.Select(i => i.IconPath()).Distinct().Count());
    }

    [Fact]
    public void EveryIconFileIsInTheApp()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "src", "Fanficly.App")))
            dir = dir.Parent;
        Assert.NotNull(dir);
        var app = Path.Combine(dir!.FullName, "src", "Fanficly.App");
        foreach (var icon in AppIcons.All)
        {
            Assert.True(File.Exists(Path.Combine(app, icon.IconPath())), icon.IconPath());
            Assert.True(File.Exists(Path.Combine(app, icon.PreviewPath())), icon.PreviewPath());
        }
    }
}
