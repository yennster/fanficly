using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>Fanficly Cloud+ (#271), matching the Apple app's <c>CloudPlusTests</c>.</summary>
public class CloudPlusUnlockTests
{
    [Fact]
    public void Keys_MatchTheAppleApp_AndFanficlyCloud()
    {
        Assert.Equal("cloud_plus", CloudPlusUnlock.Entitlement);
        Assert.Equal("app.cloudPlus", CloudPlusUnlock.CacheKey);
        Assert.Equal("stats.cloudPlusBadge", CloudPlusUnlock.BadgeKey);
        Assert.StartsWith("https://", CloudPlusUnlock.WebUrl);
    }

    [Fact]
    public void OnlyPurpleIsFree()
    {
        foreach (var theme in ColorThemes.All)
            Assert.Equal(theme == ColorTheme.Purple, CloudPlusUnlock.IsFree(theme));
    }

    [Fact]
    public void OnlyPurplesIconIsFree_AndLockedIconsShowPurple()
    {
        foreach (var icon in AppIcons.All)
        {
            Assert.Equal(icon == AppIcon.Purple, CloudPlusUnlock.IsFree(icon));
            Assert.Equal(icon, CloudPlusUnlock.Effective(icon, unlocked: true));
            Assert.Equal(AppIcon.Purple, CloudPlusUnlock.Effective(icon, unlocked: false));
        }
    }

    [Fact]
    public void Locked_ShowsPurple_Unlocked_ShowsTheChoice()
    {
        foreach (var theme in ColorThemes.All)
        {
            Assert.Equal(theme, CloudPlusUnlock.Effective(theme, unlocked: true));
            Assert.Equal(ColorTheme.Purple, CloudPlusUnlock.Effective(theme, unlocked: false));
        }
    }

    [Fact]
    public void NewInstall_IsLocked_AndLaunchUsesTheLastAnswer()
    {
        var settings = new InMemoryKeyValueStore();
        Assert.False(CloudPlusUnlock.StartsUnlocked(settings, demoMode: false));
        settings.SetBool(CloudPlusUnlock.CacheKey, true);
        Assert.True(CloudPlusUnlock.StartsUnlocked(settings, demoMode: false));
        settings.SetBool(CloudPlusUnlock.CacheKey, false);
        Assert.False(CloudPlusUnlock.StartsUnlocked(settings, demoMode: false));
    }

    [Fact]
    public void DemoMode_IsUnlocked_UnlessATestLocksIt()
    {
        var settings = new InMemoryKeyValueStore();
        Assert.True(CloudPlusUnlock.StartsUnlocked(settings, demoMode: true));
        settings.SetString(CloudPlusUnlock.CacheKey, "false"); // -set app.cloudPlus=false
        Assert.False(CloudPlusUnlock.StartsUnlocked(settings, demoMode: true));
    }

    [Fact]
    public void OnlyACurrentPassNamingCloudPlusUnlocks()
    {
        var now = new DateTimeOffset(2026, 12, 10, 12, 0, 0, TimeSpan.Zero);
        Assert.True(CloudPlusUnlock.PassUnlocks(["cloud_plus"], now.AddDays(30), now));
        Assert.True(CloudPlusUnlock.PassUnlocks(["other", "cloud_plus"], now.AddSeconds(1), now));
        Assert.False(CloudPlusUnlock.PassUnlocks(["cloud_plus"], now, now));
        Assert.False(CloudPlusUnlock.PassUnlocks(["cloud_plus"], now.AddDays(-1), now));
        Assert.False(CloudPlusUnlock.PassUnlocks([], now.AddDays(30), now));
        Assert.False(CloudPlusUnlock.PassUnlocks(["Cloud_Plus", "supporter"], now.AddDays(30), now));
    }

    [Fact]
    public void Badge_IsOnByDefault_ForSubscribersOnly()
    {
        var settings = new InMemoryKeyValueStore();
        Assert.True(CloudPlusUnlock.ShowsBadge(settings, unlocked: true));
        Assert.False(CloudPlusUnlock.ShowsBadge(settings, unlocked: false));
        settings.SetBool(CloudPlusUnlock.BadgeKey, false);
        Assert.False(CloudPlusUnlock.ShowsBadge(settings, unlocked: true));
    }

    [Fact]
    public void UnlockDialog_ListsTheAppleAppsFeatures_WithCurrentCounts()
    {
        var features = CloudPlusUnlock.Features;
        Assert.Equal(["colors", "icons", "badge", "edits", "extension", "shelves", "stats"], features.Select(f => f.Id));
        Assert.Equal(features.Count, features.Select(f => f.Symbol).Distinct().Count());
        Assert.StartsWith($"{ColorThemes.All.Count} colors", features[0].Detail);
        Assert.StartsWith($"{AppIcons.All.Count} icons", features[1].Detail);
        Assert.All(features, f => Assert.False(string.IsNullOrWhiteSpace(f.Title)));
    }
}
