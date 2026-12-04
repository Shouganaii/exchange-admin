using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace ExchangeAdmin;

/// The app window: a WebView2 control showing the shared interface (App/ui), served from the
/// app's own files through a virtual host name (nothing is served over the network). The page
/// talks to this window through WebView2's message channel; this window relays an allowlist of
/// commands to the engine and answers the license commands itself.
internal sealed class MainForm : Form
{
    private const string Host = "app.exchange-admin.example";
    private const string Origin = "https://" + Host;

    // Engine commands the page may send. Everything else is refused here, before the engine.
    private static readonly HashSet<string> EngineCommands =
    [
        "status", "operations", "connect", "disconnect", "lookup", "workbook", "import-preview", "workbook-status",
        "import-workbook", "clear-workbook", "run", "history", "report", "open",
    ];
    private const int MaxMessage = 5 * 1024 * 1024;

    private readonly WebView2 _web = new() { Dock = DockStyle.Fill, DefaultBackgroundColor = Color.FromArgb(242, 244, 247) };
    private Engine? _engine;

    public MainForm()
    {
        Text = "Exchange Admin";
        Icon = Icon.ExtractAssociatedIcon(Environment.ProcessPath!);
        BackColor = Color.FromArgb(242, 244, 247);
        MinimumSize = new Size(980, 660);
        Size = new Size(1280, 840);
        StartPosition = FormStartPosition.CenterScreen;
        Controls.Add(_web);
        Load += async (_, _) => await StartAsync();
        FormClosing += (_, _) => _engine?.Dispose();   // closing the pipe signs out of Exchange
    }

    private async Task StartAsync()
    {
        try
        {
            var env = await CoreWebView2Environment.CreateAsync(null, Paths.WebViewData);
            await _web.EnsureCoreWebView2Async(env);
        }
        catch (WebView2RuntimeNotFoundException)
        {
            if (MessageBox.Show("Exchange Admin needs the Microsoft Edge WebView2 Runtime, which is part of Windows 11 and most Windows 10 PCs but is missing here.\n\nOpen Microsoft's download page now?",
                    "Exchange Admin", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) == DialogResult.Yes)
                OpenInBrowser("https://developer.microsoft.com/microsoft-edge/webview2/");
            Close();
            return;
        }

        var core = _web.CoreWebView2;
        var s = core.Settings;
#if XA_TESTING
        s.AreDevToolsEnabled = true;
#else
        s.AreDevToolsEnabled = false;
#endif
        s.AreDefaultContextMenusEnabled = false;
        s.IsStatusBarEnabled = false;
        s.AreBrowserAcceleratorKeysEnabled = false;   // no reload, print, find or devtools shortcuts
        s.IsGeneralAutofillEnabled = false;
        s.IsPasswordAutosaveEnabled = false;
        s.AreHostObjectsAllowed = false;
        s.IsWebMessageEnabled = true;

        core.SetVirtualHostNameToFolderMapping(Host, Paths.Ui, CoreWebView2HostResourceAccessKind.Deny);
        // Only the app's own pages; links to anything else never load inside the window
        core.NavigationStarting += (_, e) => { if (!e.Uri.StartsWith(Origin + "/", StringComparison.OrdinalIgnoreCase)) e.Cancel = true; };
        core.NewWindowRequested += (_, e) => e.Handled = true;
        core.WebMessageReceived += OnWebMessage;
        core.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;

        StartEngine();
        core.Navigate(Origin + "/index.html");
#if XA_TESTING
        core.NavigationCompleted += async (_, _) => await TestDriver.RunIfRequested(this, core);
#endif
    }

    private void StartEngine()
    {
        _engine?.Dispose();
        _engine = new Engine();
        _engine.Message += json => Post(json);
        _engine.Exited += code => BeginInvoke(() =>
        {
            if (IsDisposed || Disposing) return;
            Post(JsonSerializer.Serialize(new { id = 0, @event = new { type = "signedOut", reason = "The Exchange engine stopped. Sign in again to continue." } }));
            if (MessageBox.Show(this, $"The Exchange engine stopped unexpectedly (code {code}). Restart it?\n\nDetails are in {Paths.EngineLog}",
                    "Exchange Admin", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) == DialogResult.Yes)
                StartEngine();
        });
    }

    private void Post(string json)
    {
        if (IsDisposed) return;
        if (InvokeRequired) { BeginInvoke(() => Post(json)); return; }
        try { _web.CoreWebView2?.PostWebMessageAsJson(json); } catch { /* window closing */ }
    }

    private void Reply(long id, bool ok, JsonNode? data = null, string? error = null) =>
        Post(new JsonObject { ["id"] = id, ["ok"] = ok, ["data"] = data, ["error"] = error }.ToJsonString());

    private void OnWebMessage(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        if (!e.Source.StartsWith(Origin + "/", StringComparison.OrdinalIgnoreCase)) return;
        var raw = e.WebMessageAsJson;
        if (raw.Length > MaxMessage) return;

        long id = 0;
        try
        {
            var msg = JsonNode.Parse(raw)!.AsObject();
            id = msg["id"]!.GetValue<long>();
            var cmd = msg["cmd"]!.GetValue<string>();
            var args = msg["args"] as JsonObject ?? new JsonObject();

            switch (cmd)
            {
                case "license-status": Reply(id, true, License.Status()); return;
                case "license-activate": Reply(id, true, License.Activate(args["key"]?.GetValue<string>() ?? "")); return;
                case "trial-start": Reply(id, true, License.StartTrial()); return;
                case "license-remove": Reply(id, true, License.Remove()); return;
                case "open-purchase": OpenInBrowser(License.PurchaseUrl); Reply(id, true); return;
                case "quit": Reply(id, true); BeginInvoke(Close); return;
            }

            if (!EngineCommands.Contains(cmd)) throw new InvalidOperationException("Unknown request");
            if (_engine is not { IsRunning: true }) throw new InvalidOperationException("The Exchange engine isn't running.");
            _engine.Send(new JsonObject { ["id"] = id, ["cmd"] = cmd, ["args"] = args.DeepClone() }.ToJsonString());
        }
        catch (Exception ex)
        {
            Reply(id, false, null, ex.Message);
        }
    }

    private static void OpenInBrowser(string url) =>
        Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
}
