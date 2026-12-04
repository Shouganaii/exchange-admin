using System.Reflection;
using System.Security.Cryptography;

namespace ExchangeAdmin;

/// The Windows counterpart of the Mac app's code-signature check. build.ps1 records the
/// SHA-256 of every file in Payload\ in manifest.sha256, which is compiled into the exe.
/// At launch every listed file must exist with that hash, and no code file may have been
/// added (a planted .ps1 or .dll would otherwise be loaded by PowerShell).
internal static class Integrity
{
    private static readonly string[] CodeExtensions = [".ps1", ".psm1", ".psd1", ".ps1xml", ".dll", ".js", ".html", ".css", ".json", ".exe"];

    public static string? Verify()
    {
        using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("manifest.sha256");
        if (stream == null)
        {
#if DEBUG
            return null;   // developer build without a staged payload
#else
            return "The build has no integrity manifest.";
#endif
        }

        var expected = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        using (var reader = new StreamReader(stream))
        {
            string? line;
            while ((line = reader.ReadLine()) != null)
            {
                var parts = line.Split("  ", 2);
                if (parts.Length == 2) expected[parts[1].Replace('/', '\\')] = parts[0];
            }
        }

        var root = Paths.Payload;
        if (!Directory.Exists(root)) return "The app's files are missing.";

        foreach (var (rel, hash) in expected)
        {
            var full = Path.Combine(root, rel);
            if (!File.Exists(full)) return $"Missing: {rel}";
            using var f = File.OpenRead(full);
            if (!Convert.ToHexString(SHA256.HashData(f)).Equals(hash, StringComparison.OrdinalIgnoreCase))
                return $"Changed: {rel}";
        }

        foreach (var file in Directory.EnumerateFiles(root, "*", SearchOption.AllDirectories))
        {
            var rel = Path.GetRelativePath(root, file);
            if (!expected.ContainsKey(rel) && CodeExtensions.Contains(Path.GetExtension(file).ToLowerInvariant()))
                return $"Added: {rel}";
        }
        return null;
    }
}
