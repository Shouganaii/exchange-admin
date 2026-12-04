// Test builds only (XaTesting=true): XA_SCRIPT=<steps.json> drives the window against the fake
// tenant (XA_STUB) and saves PNG snapshots of the page to XA_SNAPS. Release builds compile none of this.
//   [{"wait": 2}, {"waitFor": "document.querySelector('.hero-card') !== null"}, {"js": "location.hash='#/op/x'"},
//    {"snap": "01-home"}, {"quit": true}]
#if XA_TESTING
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;

namespace ExchangeAdmin;

internal static class TestDriver
{
    private static bool _started;

    public static async Task RunIfRequested(Form form, CoreWebView2 core)
    {
        if (_started) return;
        var path = Environment.GetEnvironmentVariable("XA_SCRIPT");
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return;
        _started = true;
        var outDir = Directory.CreateDirectory(Environment.GetEnvironmentVariable("XA_SNAPS") ?? Path.GetTempPath()).FullName;
        var trace = Path.Combine(outDir, "driver.log");
        void Log(string s) => File.AppendAllText(trace, $"{DateTime.Now:HH:mm:ss.fff} {s}\n");

        foreach (var step in JsonNode.Parse(File.ReadAllText(path))!.AsArray())
        {
            var (cmd, arg) = step!.AsObject().First();
            Log(cmd + " " + arg?.ToJsonString());
            try
            {
                switch (cmd)
                {
                    case "wait":
                        await Task.Delay(TimeSpan.FromSeconds(arg!.GetValue<double>()));
                        break;
                    case "waitFor":
                        for (int i = 0; i < 120; i++)
                        {
                            if (await core.ExecuteScriptAsync($"!!({arg!.GetValue<string>()})") == "true") break;
                            await Task.Delay(250);
                        }
                        break;
                    case "js":
                        Log("  → " + await core.ExecuteScriptAsync(arg!.GetValue<string>()));
                        break;
                    case "snap":
                        using (var fs = File.Create(Path.Combine(outDir, arg!.GetValue<string>() + ".png")))
                            await core.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, fs);
                        break;
                    case "quit":
                        form.Close();
                        return;
                }
            }
            catch (Exception ex) { Log("  ✗ " + ex.Message); }
        }
    }
}
#endif
