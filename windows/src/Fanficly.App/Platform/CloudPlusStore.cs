using Fanficly.Core;

namespace Fanficly.App.Platform;

/// <summary>
/// Fanficly Cloud+'s state (#271; the Swift <c>CloudPlusStore</c>). The
/// Windows app sells nothing: Cloud+ is bought on the web
/// (<see cref="CloudPlusUnlock.WebUrl"/>) and unlocks with the signed pass
/// Fanficly Cloud issues after signing in, which calls <see cref="Update"/>.
/// Launch starts from the cached answer (<see cref="CloudPlusUnlock.CacheKey"/>).
/// <see cref="IsUnlocked"/> is the one answer every screen reads. Everything
/// runs on the UI thread.
/// </summary>
public static class CloudPlusStore
{
    public static bool IsUnlocked { get; private set; }

    /// <summary>Raised on the UI thread when <see cref="IsUnlocked"/> changes.</summary>
    public static event Action? Changed;

    /// <summary>Before the window: the cached answer, so the picked color paints at once.</summary>
    public static void Initialize() =>
        IsUnlocked = CloudPlusUnlock.StartsUnlocked(KeyValueStores.Default, AppHost.IsDemoMode);

    /// <summary>A new answer from the Cloud+ pass (checked, current or not).
    /// Demo mode keeps its own answer.</summary>
    public static void Update(bool unlocked)
    {
        if (AppHost.IsDemoMode) return;
        KeyValueStores.Default.SetBool(CloudPlusUnlock.CacheKey, unlocked);
        if (IsUnlocked == unlocked) return;
        IsUnlocked = unlocked;
        Changed?.Invoke();
    }
}
