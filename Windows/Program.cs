// Exchange Admin for Windows. One ExchangeAdmin.exe runs in three modes:
//   (no arguments)            the app window (WebView2) — starts the engine as a child process
//   --engine --data D --workspace W
//                             the engine: hosts PowerShell and runs App/Host.ps1, talking to
//                             the window over its own stdin/stdout pipes (no network port)
//   -File script.ps1 [args]   runs one script, like pwsh -File. The engine uses this for
//                             workbook resets, because inside this app "the PowerShell
//                             executable" is ExchangeAdmin.exe itself.
namespace ExchangeAdmin;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        if (args.Length > 0 && args[0] == "--engine")
            return EngineHost.RunEngine(args);
        int file = Array.FindIndex(args, a => a.Equals("-File", StringComparison.OrdinalIgnoreCase));
        if (file >= 0)
            return EngineHost.RunFile(args, file);

        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);

        // Tamper check: every engine, interface and module file must match the manifest
        // compiled into this exe, or the app refuses to start.
        var problem = Integrity.Verify();
        if (problem != null)
        {
            MessageBox.Show($"This copy of Exchange Admin has been modified since it was built, so it won't start.\n\n{problem}\n\nDownload a fresh copy.",
                "Exchange Admin", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 2;
        }

        using var single = new Mutex(true, @"Local\ExchangeAdmin.Window", out bool first);
        if (!first)
        {
            MessageBox.Show("Exchange Admin is already open.", "Exchange Admin", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 0;
        }
        Application.Run(new MainForm());
        return 0;
    }
}
