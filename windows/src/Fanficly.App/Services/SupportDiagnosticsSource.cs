using System.Globalization;
using System.Runtime.InteropServices;
using Fanficly.App.Platform;
using Fanficly.App.Views.Reader;
using Fanficly.Core;

namespace Fanficly.App.Services;

/// <summary>Reads the app as it is now for the support diagnostics (Swift's
/// <c>SupportDiagnostics.current</c>). Counts come from the local library; nothing
/// here asks AO3 or Fanficly Cloud anything. Never the PC's name, the account or
/// anything a reader saved: the text can go to a public GitHub discussion.</summary>
internal static class SupportDiagnosticsSource
{
    /// <summary>Call on the UI thread: records and <see cref="CloudPlusStore"/> live there.</summary>
    public static SupportDiagnostics Current()
    {
        var library = AppHost.Library;
        var works = library.Works;
        var settings = KeyValueStores.Default;
        var auth = AppHost.Auth;
        return new SupportDiagnostics
        {
            AppVersion = AppHost.AppVersion,
            Build = PackageBuild(),
            Device = "PC",
            Model = Model(),
            OsName = "Windows",
            OsVersion = Environment.OSVersion.Version.ToString(),
            Language = CultureInfo.CurrentUICulture.Name,
            TextSize = $"{Math.Round(UI.UI.TextScale * 100)}%",
            AO3 = !auth.IsLoggedIn ? AO3SessionState.SignedOut
                : auth.IsSessionExpired ? AO3SessionState.SessionExpired : AO3SessionState.SignedIn,
            CloudSignedIn = CloudSync.Shared?.IsSignedIn == true,
            CloudPlus = CloudPlusStore.IsUnlocked,
            LibraryBackup = AppHost.Sync.IsSyncEnabled,
            BackupProblem = AppHost.Sync.BackupProblem is not null,
            Works = works.Count,
            Downloaded = works.Count(WorkPersistence.IsDownloaded),
            Folders = library.All<CustomFolder>().Count,
            FollowedWorks = works.Count(w => w.IsFollowed),
            FollowedAuthors = library.All<FollowedAuthor>().Count,
            Subscriptions = library.Subscriptions().Count,
            FilterMature = settings.GetBool(ContentControl.FilterMatureKey, true),
            HiddenWorks = library.All<HiddenWork>().Count,
            BlockedTerms = library.All<BlockedTerm>().Count,
            ReadingMode = ReaderPrefs.Mode.DisplayName(),
            FontSize = (int)Math.Round(ReaderPrefs.FontSizePt),
            StoryImages = settings.GetBool(ReaderPrefs.ShowImagesKey),
            Errors = AO3ErrorLog.Shared.Summary,
            Crashes = AppHost.IsDemoMode ? CrashHistory.Empty : CrashHistory.Load(AppPaths.CrashHistory),
        };
    }

    internal static string PackageBuild()
    {
        if (!AppPaths.IsPackaged) return "unpackaged";
        try
        {
            var v = Windows.ApplicationModel.Package.Current.Id.Version;
            return $"{v.Major}.{v.Minor}.{v.Build}.{v.Revision}";
        }
        catch (Exception e) when (e is InvalidOperationException or COMException)
        {
            return "packaged";
        }
    }

    /// <summary>The maker's model name (as an iPhone's model id), never the PC's own name.</summary>
    private static string Model()
    {
        var arch = RuntimeInformation.OSArchitecture.ToString().ToLowerInvariant();
        try
        {
            var product = new Windows.Security.ExchangeActiveSyncProvisioning.EasClientDeviceInformation().SystemProductName;
            return string.IsNullOrWhiteSpace(product) ? arch : $"{product.Trim()}, {arch}";
        }
        catch (Exception e) when (e is COMException or UnauthorizedAccessException)
        {
            return arch;
        }
    }
}
