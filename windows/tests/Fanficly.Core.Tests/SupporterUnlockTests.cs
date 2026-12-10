using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>Fanficly Supporter (#271), matching the Apple app's <c>SupporterTests</c>.</summary>
public class SupporterUnlockTests
{
    [Fact]
    public void Keys_MatchTheAppleApp_AndTheStoreSetup()
    {
        Assert.Equal("supporter", SupporterUnlock.AddOnToken);
        Assert.Equal("app.supporterUnlocked", SupporterUnlock.CacheKey);
        Assert.Equal("stats.supporterBadge", SupporterUnlock.BadgeKey);
    }

    [Fact]
    public void OnlyPurpleIsFree()
    {
        foreach (var theme in ColorThemes.All)
            Assert.Equal(theme == ColorTheme.Purple, SupporterUnlock.IsFree(theme));
    }

    [Fact]
    public void Locked_ShowsPurple_Unlocked_ShowsTheChoice()
    {
        foreach (var theme in ColorThemes.All)
        {
            Assert.Equal(theme, SupporterUnlock.Effective(theme, unlocked: true));
            Assert.Equal(ColorTheme.Purple, SupporterUnlock.Effective(theme, unlocked: false));
        }
    }

    [Fact]
    public void NewInstall_IsLocked_AndLaunchUsesTheLastAnswer()
    {
        var settings = new InMemoryKeyValueStore();
        Assert.False(SupporterUnlock.StartsUnlocked(settings, demoMode: false));
        settings.SetBool(SupporterUnlock.CacheKey, true);
        Assert.True(SupporterUnlock.StartsUnlocked(settings, demoMode: false));
        settings.SetBool(SupporterUnlock.CacheKey, false);
        Assert.False(SupporterUnlock.StartsUnlocked(settings, demoMode: false));
    }

    [Fact]
    public void DemoMode_IsUnlocked_UnlessATestLocksIt()
    {
        var settings = new InMemoryKeyValueStore();
        Assert.True(SupporterUnlock.StartsUnlocked(settings, demoMode: true));
        settings.SetString(SupporterUnlock.CacheKey, "false"); // -set app.supporterUnlocked=false
        Assert.False(SupporterUnlock.StartsUnlocked(settings, demoMode: true));
    }

    [Fact]
    public void OnlyAnActiveSupporterLicenseUnlocks()
    {
        Assert.False(SupporterUnlock.Unlocks([]));
        Assert.True(SupporterUnlock.Unlocks([("supporter", true)]));
        Assert.False(SupporterUnlock.Unlocks([("supporter", false)]));
        Assert.False(SupporterUnlock.Unlocks([("Supporter", true), ("other", true), (null, true)]));
        Assert.True(SupporterUnlock.Unlocks([("other", true), ("supporter", true)]));
    }

    [Fact]
    public void Badge_IsOnByDefault_ForSupportersOnly()
    {
        var settings = new InMemoryKeyValueStore();
        Assert.True(SupporterUnlock.ShowsBadge(settings, unlocked: true));
        Assert.False(SupporterUnlock.ShowsBadge(settings, unlocked: false));
        settings.SetBool(SupporterUnlock.BadgeKey, false);
        Assert.False(SupporterUnlock.ShowsBadge(settings, unlocked: true));
    }
}
