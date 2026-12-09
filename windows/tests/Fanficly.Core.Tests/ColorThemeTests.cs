using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>The color theme and its icon (#271), matching the Apple app's
/// <c>ColorThemeTests</c>.</summary>
public class ColorThemeTests
{
    [Fact]
    public void DefaultIsPurple_WhenNothingIsStored()
    {
        Assert.Equal(ColorTheme.Purple, ColorThemes.Default);
        Assert.Equal(ColorTheme.Purple, ColorThemes.FromRaw(null));
    }

    [Theory]
    [InlineData("sunset")]
    [InlineData("")]
    [InlineData("Purple")]
    public void UnknownStoredValue_FallsBackToPurple(string raw) =>
        Assert.Equal(ColorTheme.Purple, ColorThemes.FromRaw(raw));

    [Fact]
    public void RawValues_RoundTrip_AndMatchTheAppleApp()
    {
        Assert.Equal("app.colorTheme", ColorThemes.StorageKey);
        Assert.Equal("app.iconTheme", ColorThemes.IconStorageKey);
        Assert.Equal(["purple", "ao3Red", "blue", "green", "teal", "rose", "graphite"],
            ColorThemes.All.Select(t => t.RawValue()));
        foreach (var theme in ColorThemes.All)
            Assert.Equal(theme, ColorThemes.FromRaw(theme.RawValue()));
    }

    [Fact]
    public void StoredInTheSettingsStore_RoundTrips()
    {
        var store = new InMemoryKeyValueStore();
        Assert.Equal(ColorTheme.Purple, ColorThemes.FromRaw(store.GetString(ColorThemes.StorageKey)));
        store.SetString(ColorThemes.StorageKey, ColorTheme.Ao3Red.RawValue());
        Assert.Equal(ColorTheme.Ao3Red, ColorThemes.FromRaw(store.GetString(ColorThemes.StorageKey)));
        // The icon is its own choice: unset, it stays purple whatever the color.
        Assert.Equal(ColorTheme.Purple, ColorThemes.FromRaw(store.GetString(ColorThemes.IconStorageKey)));
        store.SetString(ColorThemes.IconStorageKey, ColorTheme.Teal.RawValue());
        Assert.Equal(ColorTheme.Teal, ColorThemes.FromRaw(store.GetString(ColorThemes.IconStorageKey)));
        Assert.Equal(ColorTheme.Ao3Red, ColorThemes.FromRaw(store.GetString(ColorThemes.StorageKey)));
    }

    [Fact]
    public void PurpleIsTheOriginalBrandColor_AndAO3RedIsAO3s()
    {
        Assert.Equal(0x3B2E8Cu, ColorTheme.Purple.Light().Hex);
        Assert.Equal(0x8472E6u, ColorTheme.Purple.Dark().Hex);
        Assert.Equal(0x990000u, ColorTheme.Ao3Red.Light().Hex);
    }

    [Fact]
    public void PurplesRamp_IsWhatTheAppAlwaysInstalled()
    {
        var ramp = ColorTheme.Purple.Ramp();
        Assert.Equal(0x4B3BC0u, ramp.Base.Hex);
        Assert.Equal(0x8472E6u, ramp.Light2.Hex);
        Assert.Equal(0x3B2E8Cu, ramp.Dark2.Hex);
        Assert.Equal(0x100C24u, ramp.OnAccentDark.Hex);
    }

    [Fact]
    public void EveryRamp_UsesTheThemesOwnAccents()
    {
        foreach (var theme in ColorThemes.All)
        {
            var ramp = theme.Ramp();
            Assert.Equal(theme.Light(), ramp.Dark2);
            Assert.Equal(theme.Dark(), ramp.Light2);
        }
    }

    [Fact]
    public void AccentsPassWcagAA()
    {
        var white = new ThemeRgb(0xFFFFFF);
        var black = new ThemeRgb(0x000000);
        var darkRow = new ThemeRgb(0x1C1C1E);
        foreach (var theme in ColorThemes.All)
        {
            Assert.True(theme.Light().ContrastWith(white) >= 4.5, $"{theme} on white");
            Assert.True(theme.Dark().ContrastWith(black) >= 4.5, $"{theme} on black");
            // An accent button's text: white on the light accent, the dark
            // ramp's text on the dark accent.
            Assert.True(theme.Ramp().OnAccentDark.ContrastWith(theme.Dark()) >= 4.5, $"{theme} button text, dark");
            // White on a light-theme accent fill (WinUI fills with Dark1), at rest
            // and hovered (90 % opacity over the window's #F3F3F3).
            var fill = theme.Ramp().Dark1;
            Assert.True(white.ContrastWith(fill) >= 4.5, $"white on {theme} fill");
            Assert.True(white.ContrastWith(fill.Mix(new ThemeRgb(0xF3F3F3), 0.1)) >= 4.5, $"white on hovered {theme} fill");
            if (theme != ColorTheme.Purple) // purple keeps the colors it always had
            {
                Assert.True(theme.Dark().ContrastWith(darkRow) >= 4.5, $"{theme} on dark rows");
                Assert.True(theme.Dark().ContrastWith(new ThemeRgb(0x2C2C2C)) >= 4.5, $"{theme} on a dark card");
            }
        }
    }

    [Fact]
    public void Icons_PurpleKeepsTheAppIcon_OthersHaveTheirOwn()
    {
        Assert.Equal(Path.Combine("Assets", "Fanficly.ico"), ColorTheme.Purple.IconPath());
        Assert.Equal(Path.Combine("Assets", "Themes", "AppIcon-AO3Red.ico"), ColorTheme.Ao3Red.IconPath());
        Assert.Equal(ColorThemes.All.Count, ColorThemes.All.Select(t => t.IconPath()).Distinct().Count());
    }

    [Fact]
    public void EveryIconFileIsInTheApp()
    {
        var assets = FindAppFolder();
        foreach (var theme in ColorThemes.All)
        {
            Assert.True(File.Exists(Path.Combine(assets, theme.IconPath())), theme.IconPath());
            Assert.True(File.Exists(Path.Combine(assets, theme.PreviewPath())), theme.PreviewPath());
        }
    }

    private static string FindAppFolder()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "src", "Fanficly.App")))
            dir = dir.Parent;
        Assert.NotNull(dir);
        return Path.Combine(dir!.FullName, "src", "Fanficly.App");
    }
}
