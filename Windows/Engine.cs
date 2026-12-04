using System.Diagnostics;
using System.Text;

namespace ExchangeAdmin;

/// The window's side of the engine: starts `ExchangeAdmin.exe --engine` as a hidden child
/// process and exchanges JSON lines with it over the child's stdin/stdout. No port is opened,
/// and no other process can send it commands. Closing the pipe signs out and stops it.
internal sealed class Engine : IDisposable
{
    public const string Marker = "\u001EXA:";
    private readonly Process _process;
    private readonly StreamWriter _log;
    private readonly object _writeLock = new();

    /// A protocol message from the engine (the JSON after the marker).
    public event Action<string>? Message;
    /// The engine exited (crash, or after the pipe closed).
    public event Action<int>? Exited;

    public Engine()
    {
        _log = new StreamWriter(new FileStream(Paths.EngineLog, FileMode.Append, FileAccess.Write, FileShare.ReadWrite), new UTF8Encoding(false)) { AutoFlush = true };
        _log.WriteLine($"──── {DateTime.Now:yyyy-MM-dd HH:mm:ss} starting engine");

        var psi = new ProcessStartInfo(Environment.ProcessPath!)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = new UTF8Encoding(false),
            StandardErrorEncoding = new UTF8Encoding(false),
            StandardInputEncoding = new UTF8Encoding(false),
            WorkingDirectory = Paths.Data,
        };
        psi.ArgumentList.Add("--engine");
        psi.ArgumentList.Add("--data"); psi.ArgumentList.Add(Paths.Data);
        psi.ArgumentList.Add("--workspace"); psi.ArgumentList.Add(Paths.Workspace);
#if XA_TESTING
        var stub = Environment.GetEnvironmentVariable("XA_STUB");
        if (!string.IsNullOrEmpty(stub)) { psi.ArgumentList.Add("--stub"); psi.ArgumentList.Add(stub); }
#endif

        _process = new Process { StartInfo = psi, EnableRaisingEvents = true };
        _process.OutputDataReceived += (_, e) =>
        {
            if (e.Data == null) return;
            if (e.Data.StartsWith(Marker, StringComparison.Ordinal)) Message?.Invoke(e.Data[Marker.Length..]);
            else _log.WriteLine(e.Data);
        };
        _process.ErrorDataReceived += (_, e) => { if (e.Data != null) _log.WriteLine(e.Data); };
        _process.Exited += (_, _) =>
        {
            int code = 0;
            try { code = _process.ExitCode; } catch { }
            _log.WriteLine($"──── engine stopped ({code})");
            Exited?.Invoke(code);
        };
        _process.Start();
        _process.BeginOutputReadLine();
        _process.BeginErrorReadLine();
    }

    /// Sends one request line: {"id":…, "cmd":…, "args":{…}}
    public void Send(string jsonLine)
    {
        lock (_writeLock)
        {
            if (_process.HasExited) throw new InvalidOperationException("The engine isn't running.");
            _process.StandardInput.WriteLine(jsonLine);
            _process.StandardInput.Flush();
        }
    }

    public bool IsRunning => !_process.HasExited;

    /// Closes the pipe (the engine signs out of Exchange and exits), then waits briefly.
    public void Dispose()
    {
        try
        {
            if (!_process.HasExited)
            {
                lock (_writeLock) _process.StandardInput.Close();
                if (!_process.WaitForExit(8000)) _process.Kill(entireProcessTree: true);
            }
        }
        catch { /* already gone */ }
        _process.Dispose();
        _log.Dispose();
    }
}
