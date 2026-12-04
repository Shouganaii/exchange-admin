using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Crypto.Signers;

namespace ExchangeAdmin;

/// Free + Pro, the same scheme as the Mac app (App/Native/Sources/License.swift):
/// a key is XA1.<payload>.<signature>, base64url, Ed25519-signed by the owner's private key.
/// Keys are checked here, offline: the app never contacts a licensing server.
internal static class License
{
    private const string PublicKey = "SV7UrfQ2qzgI/fiEi0qwOdcqurorNRteSPhebYcMawc=";
    public const int TrialDays = 14;

    // Prices and checkout shown in the app (keep in step with App/Native/Sources/Store.swift)
    public const string PurchaseUrl = "https://github.com/Shouganaii/exchange-admin#pricing";
    private static readonly JsonObject Prices = new()
    {
        ["pro"] = "$49", ["proPeriod"] = "per admin, per year",
        ["team"] = "$149", ["teamPeriod"] = "per year, up to 5 admins",
    };

    public sealed record Info(string id, string name, string email, string plan, int seats, string issued, string expires);

    private static string KeyPath => Path.Combine(Paths.Data, "license.key");
    private static string TrialPath => Path.Combine(Paths.Data, "trial-started");
    // A second copy of the trial start, so deleting one file doesn't reset it
    private static string TrialPath2 => Path.Combine(Directory.CreateDirectory(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Exchange Admin")).FullName, ".trial");

    public static Info Decode(string key)
    {
        var parts = key.Trim().Replace("\r", "").Replace("\n", "").Replace(" ", "").Split('.');
        if (parts.Length != 3 || parts[0] != "XA1") throw new InvalidDataException("That doesn't look like a license key. Paste the whole key, starting with XA1.");
        byte[] payload, signature;
        try { payload = FromBase64Url(parts[1]); signature = FromBase64Url(parts[2]); }
        catch { throw new InvalidDataException("That doesn't look like a license key. Paste the whole key, starting with XA1."); }

        var verifier = new Ed25519Signer();
        verifier.Init(false, new Ed25519PublicKeyParameters(Convert.FromBase64String(PublicKey), 0));
        verifier.BlockUpdate(payload, 0, payload.Length);
        if (!verifier.VerifySignature(signature)) throw new InvalidDataException("This license key isn't valid. Check it was copied completely, or contact support.");

        var info = JsonSerializer.Deserialize<Info>(payload) ?? throw new InvalidDataException("This license key isn't valid.");
        if (info.plan is not ("pro" or "team")) throw new InvalidDataException("This key is for a different product.");
        return info;
    }

    private static bool IsCurrent(Info info) =>
        DateTime.TryParseExact(info.expires, "yyyy-MM-dd", null, System.Globalization.DateTimeStyles.AssumeUniversal | System.Globalization.DateTimeStyles.AdjustToUniversal, out var end)
        && DateTime.UtcNow < end.AddDays(1);

    private static DateTime? TrialStarted()
    {
        foreach (var p in new[] { TrialPath, TrialPath2 })
            if (File.Exists(p) && DateTime.TryParseExact(File.ReadAllText(p).Trim(), "yyyy-MM-dd", null, System.Globalization.DateTimeStyles.AssumeUniversal, out var d))
                return d.ToUniversalTime();
        return null;
    }

    /// What the interface needs: plan (free | trial | trialEnded | pro | expired) and details.
    public static JsonObject Status()
    {
        var o = new JsonObject { ["trialDays"] = TrialDays, ["prices"] = Prices.DeepClone(), ["purchaseUrl"] = PurchaseUrl };
        if (File.Exists(KeyPath))
        {
            try
            {
                var info = Decode(File.ReadAllText(KeyPath));
                o["plan"] = IsCurrent(info) ? "pro" : "expired";
                o["name"] = info.name; o["email"] = info.email; o["seats"] = info.seats; o["expires"] = info.expires;
                o["planName"] = info.plan == "team" ? "Pro Team" : "Pro";
                return o;
            }
            catch { /* unreadable key: treat as no key */ }
        }
        if (TrialStarted() is { } start)
        {
            int used = (int)(DateTime.UtcNow - start).TotalDays;
            o["plan"] = used < TrialDays ? "trial" : "trialEnded";
            o["daysLeft"] = Math.Max(0, TrialDays - used);
            return o;
        }
        o["plan"] = "free";
        return o;
    }

    public static JsonObject Activate(string key)
    {
        var info = Decode(key);
        if (!IsCurrent(info)) throw new InvalidDataException($"This key ended on {info.expires}. Renew to get a new key.");
        WritePrivate(KeyPath, key.Trim());
        return Status();
    }

    public static JsonObject StartTrial()
    {
        if (TrialStarted() == null && !File.Exists(KeyPath))
        {
            var today = DateTime.UtcNow.ToString("yyyy-MM-dd");
            WritePrivate(TrialPath, today);
            WritePrivate(TrialPath2, today);
        }
        return Status();
    }

    public static JsonObject Remove()
    {
        try { File.Delete(KeyPath); } catch { }
        return Status();
    }

    /// Writes a file only the current Windows user can read (like chmod 600 on the Mac).
    private static void WritePrivate(string path, string text)
    {
        File.WriteAllText(path, text, new UTF8Encoding(false));
        var acl = new FileSecurity();
        acl.SetAccessRuleProtection(true, false);
        acl.AddAccessRule(new FileSystemAccessRule(WindowsIdentity.GetCurrent().User!, FileSystemRights.FullControl, AccessControlType.Allow));
        new FileInfo(path).SetAccessControl(acl);
    }

    private static byte[] FromBase64Url(string s)
    {
        s = s.Replace('-', '+').Replace('_', '/');
        while (s.Length % 4 != 0) s += "=";
        return Convert.FromBase64String(s);
    }
}
