using System.Text;
using Fanficly.Core;

namespace Fanficly.App.Platform;

/// <summary>
/// Keeps the Fanficly Cloud sign-in (Swift: the Keychain item in
/// <c>CloudSync</c>) encrypted with Windows' Data Protection API in
/// <c>Credentials\cloud_session.bin</c>, next to the AO3 cookie but under its
/// own entropy. Only this Windows user can read it; signing out deletes it.
/// </summary>
public sealed class ProtectedCloudTokens(string directory) : ICloudTokenStore
{
    private static readonly byte[] Entropy = "io.github.yennster.fanficly.cloud"u8.ToArray();

    private string FilePath => Path.Combine(directory, "cloud_session.bin");

    public CloudTokens? Load()
    {
        try
        {
            if (!File.Exists(FilePath)) return null;
            var plain = ProtectedCookieVault.Unprotect(File.ReadAllBytes(FilePath), Entropy);
            return plain is null ? null : CloudHttp.Decode(Encoding.UTF8.GetString(plain));
        }
        catch (Exception e)
        {
            AppHost.Log($"Cloud sign-in read failed: {e.Message}");
            return null;
        }
    }

    public void Save(CloudTokens? tokens)
    {
        try
        {
            if (tokens is null)
            {
                File.Delete(FilePath);
                return;
            }
            Directory.CreateDirectory(directory);
            var data = ProtectedCookieVault.Protect(Encoding.UTF8.GetBytes(CloudHttp.Encode(tokens)), Entropy);
            var temp = FilePath + ".tmp";
            File.WriteAllBytes(temp, data);
            File.Move(temp, FilePath, overwrite: true);
        }
        catch (Exception e)
        {
            AppHost.Log($"Cloud sign-in write failed: {e.Message}");
        }
    }
}
