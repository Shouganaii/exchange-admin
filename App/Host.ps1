# ────────────────────────────────────────────────────────────────
# Host.ps1: engine for the native Mac app (Exchange Admin.app)
#
# The app starts this as a child process and talks to it over the child's own
# stdin/stdout pipes, so no network port is opened and no other process can
# send it commands. One JSON request per line on stdin:
#
#   {"id": 7, "cmd": "run", "args": { ... }}
#
# Replies are lines on stdout that start with the record-separator marker below
# (anything else on stdout is console output, which the app writes to its log):
#
#   ␞XA:{"id": 7, "ok": true, "data": ...}      reply
#   ␞XA:{"id": 7, "ok": false, "error": "..."}  failed request
#   ␞XA:{"id": 7, "event": { ... }}             run progress (start/log/progress/result/done/error)
#   ␞XA:{"id": 0, "event": { ... }}             notice (ready, automatic sign-out)
#
# When the app quits (or crashes) the pipe closes, and the engine signs out of
# Exchange Online and exits.
# ────────────────────────────────────────────────────────────────
param(
    [Parameter(Mandatory)][string]$DataPath,   # e.g. ~/Library/Application Support/Exchange Admin
    [string]$WorkspaceRoot                     # folder holding DistributionList/ and SharedCalendar/
)

$Utf8 = [System.Text.UTF8Encoding]::new($false)
try { [Console]::OutputEncoding = $Utf8 } catch { }   # no console to set when hosted inside the Windows app
$Marker = "$([char]0x1E)XA:"

. (Join-Path $PSScriptRoot "Core.ps1")

# Run events for request $Id, written as protocol lines (Send-RunEvent calls WriteLine/Flush)
class PipeEventWriter {
    [string]$Prefix
    PipeEventWriter([string]$marker, [long]$id) { $this.Prefix = $marker + '{"id":' + $id + ',"event":' }
    [void] WriteLine([string]$json) { [Console]::Out.Write($this.Prefix + $json + "}`n"); [Console]::Out.Flush() }
    [void] Flush() { }
    [void] Dispose() { }
}

function Send-HostMessage([hashtable]$Message) {
    [Console]::Out.Write($Marker + (ConvertTo-Json -InputObject $Message -Depth 12 -Compress) + "`n")
    [Console]::Out.Flush()
}

function Send-AppNotice([hashtable]$Notice) { Send-HostMessage @{ id = 0; event = $Notice } }

$MaxLine = 5MB
$stdin = [IO.StreamReader]::new([Console]::OpenStandardInput(), $Utf8)

Write-Host "Exchange Admin engine started (pid $PID, $($script:Operations.Count) operations)"
Send-AppNotice @{ type = "ready"; operations = $script:Operations.Count }

try {
    $pending = $stdin.ReadLineAsync()
    while (-not $script:StopServer) {
        if (-not $pending.Wait(500)) { Invoke-SessionPolicy; continue }   # short waits keep idle sign-out on time
        $line = $pending.Result
        if ($null -eq $line) { break }   # the app closed the pipe
        Invoke-SessionPolicy

        $id = 0
        try {
            if ($line.Length -gt $MaxLine) { throw (New-AppError 413 "Request too large") }
            if (-not $line.Trim()) { $pending = $stdin.ReadLineAsync(); continue }
            $request = $line | ConvertFrom-Json -AsHashtable -Depth 20
            $id = [long]$request.id
            $args_ = if ($request.args -is [hashtable]) { $request.args } else { @{} }
            $data = Invoke-AppCommand "$($request.cmd)" $args_ ([PipeEventWriter]::new($Marker, $id))
            Send-HostMessage @{ id = $id; ok = $true; data = $data }
        } catch {
            Write-Host "   ❌ $($request.cmd): $($_.Exception.Message)" -ForegroundColor Red
            Send-HostMessage @{ id = $id; ok = $false; error = $_.Exception.Message }
        }
        if (-not $script:StopServer) { $pending = $stdin.ReadLineAsync() }
    }
} finally {
    Close-AppSession
    Write-Host "Exchange Admin engine stopped and signed out."
}
