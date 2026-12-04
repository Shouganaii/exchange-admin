using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Text;

namespace ExchangeAdmin;

/// The child-process side: hosts PowerShell in-process (PowerShell SDK), so the app needs
/// no PowerShell installed, and runs the same engine scripts as the Mac app.
internal static class EngineHost
{
    private static readonly UTF8Encoding Utf8 = new(false);

    /// --engine --data DIR --workspace DIR [--stub FILE (test builds only)]
    public static int RunEngine(string[] args)
    {
        string? Arg(string name) { int i = Array.IndexOf(args, name); return i >= 0 && i + 1 < args.Length ? args[i + 1] : null; }
        var data = Arg("--data") ?? Paths.Data;
        var workspace = Arg("--workspace") ?? Paths.Workspace;

        // Protocol lines go to stdout as UTF-8; everything the scripts print goes to stderr (the log)
        Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), Utf8) { AutoFlush = true });
        var log = new StreamWriter(Console.OpenStandardError(), Utf8) { AutoFlush = true };

        var script = new StringBuilder();
#if XA_TESTING
        var stub = Arg("--stub");
        if (!string.IsNullOrEmpty(stub)) script.Append($". {Q(stub)}; ");
#endif
        script.Append($"& {Q(Path.Combine(Paths.Engine, "App", "Host.ps1"))} -DataPath {Q(data)} -WorkspaceRoot {Q(workspace)}");
        return Run(script.ToString(), log);
    }

    /// ExchangeAdmin.exe [-NoLogo] [-NoProfile] [-NonInteractive] -File script.ps1 [-Switch] [-Name value]...
    /// Only scripts inside the app's own payload may run.
    public static int RunFile(string[] args, int fileIndex)
    {
        Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), Utf8) { AutoFlush = true });
        var log = new StreamWriter(Console.OpenStandardError(), Utf8) { AutoFlush = true };
        if (fileIndex + 1 >= args.Length) { log.WriteLine("-File needs a script path"); return 64; }

        // Compare long-form paths: %TEMP% can be spelled with 8.3 short names (RUNNER~1) in one place and not another
        var path = LongPath(Path.GetFullPath(args[fileIndex + 1]));
        var payload = LongPath(Paths.Payload).TrimEnd(Path.DirectorySeparatorChar);
        if (!path.StartsWith(payload + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) || !File.Exists(path))
        {
            log.WriteLine($"Refusing to run a script outside the app: {path} (app files: {payload})");
            return 64;
        }

        var script = new StringBuilder($"& {Q(path)}");
        for (int i = fileIndex + 2; i < args.Length; i++)
        {
            var a = args[i];
            if (a.StartsWith('-') && a.Length > 1 && char.IsLetter(a[1]))
            {
                bool hasValue = i + 1 < args.Length && !(args[i + 1].StartsWith('-') && args[i + 1].Length > 1 && char.IsLetter(args[i + 1][1]));
                script.Append(' ').Append('-').Append(new string(a.Skip(1).Where(char.IsLetterOrDigit).ToArray()));
                if (hasValue) script.Append(' ').Append(Q(args[++i]));
            }
            else script.Append(' ').Append(Q(a));
        }
        // Like pwsh -File: the exit code is the script's own `exit N` ($LASTEXITCODE), or 1 if it threw
        script.Append("; $global:__xaExit = $LASTEXITCODE");
        log.WriteLine($"[-File] {path}");
        return Run(script.ToString(), log, echoOutput: true);
    }

    private static int Run(string script, StreamWriter log, bool echoOutput = false)
    {
        // The bundled modules come first; the Shared module imports them from XA_MODULES explicitly
        Environment.SetEnvironmentVariable("XA_MODULES", Paths.Modules);
        var existing = Environment.GetEnvironmentVariable("PSModulePath");
        Environment.SetEnvironmentVariable("PSModulePath", string.IsNullOrEmpty(existing) ? Paths.Modules : Paths.Modules + ";" + existing);

        var iss = InitialSessionState.CreateDefault();
        iss.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;   // the scripts are verified by Integrity, not signed
        using var runspace = RunspaceFactory.CreateRunspace(iss);
        runspace.Open();
        using var ps = PowerShell.Create(runspace);

        ps.Streams.Information.DataAdded += (s, e) => { log.WriteLine(((PSDataCollection<InformationRecord>)s!)[e.Index].MessageData); };
        ps.Streams.Warning.DataAdded += (s, e) => { log.WriteLine("WARNING: " + ((PSDataCollection<WarningRecord>)s!)[e.Index].Message); };
        ps.Streams.Error.DataAdded += (s, e) => { log.WriteLine("ERROR: " + ((PSDataCollection<ErrorRecord>)s!)[e.Index]); };

        int exit = 0;
        try
        {
            ps.AddScript(script);
            var output = new PSDataCollection<PSObject>();
            if (echoOutput) output.DataAdded += (s, e) => Console.Out.WriteLine(((PSDataCollection<PSObject>)s!)[e.Index]);
            ps.Invoke(null, output);
            if (echoOutput && runspace.SessionStateProxy.GetVariable("__xaExit") is { } code)
            {
                try { exit = Convert.ToInt32(code); } catch { exit = 0; }
            }
        }
        catch (Exception ex)
        {
            // A script's own `exit N` arrives as an ExitException (sometimes wrapped)
            if ((ex as ExitException ?? ex.InnerException as ExitException) is { } done)
            {
                try { exit = Convert.ToInt32(done.Argument ?? 0); } catch { exit = 1; }
            }
            else
            {
                log.WriteLine("ERROR: " + ex);
                exit = 1;
            }
        }
        return exit;
    }

    private static string Q(string s) => "'" + s.Replace("'", "''") + "'";

    [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
    private static extern uint GetLongPathName(string shortPath, StringBuilder longPath, uint size);

    private static string LongPath(string p)
    {
        var sb = new StringBuilder(32768);
        uint n = GetLongPathName(p, sb, (uint)sb.Capacity);
        return n > 0 && n < sb.Capacity ? sb.ToString() : p;
    }
}
