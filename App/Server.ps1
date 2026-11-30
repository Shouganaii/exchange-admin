# ────────────────────────────────────────────────────────────────
# Exchange Admin app: browser version (Windows, or a fallback on the Mac)
#
#   pwsh App/Server.ps1            → starts on 127.0.0.1 and opens the browser
#   pwsh App/Server.ps1 -NoBrowser → starts without opening the browser
#
# On the Mac, Exchange Admin.app is the native app and opens no network port
# (see Host.ps1). This front end serves App/ui over a loopback-only API protected
# by a random per-launch key. The app's logic lives in Core.ps1; security controls
# are described in App/SECURITY.md; organization policy goes in App/settings.json.
# ────────────────────────────────────────────────────────────────
param(
    [int]$Port = 8765,
    [switch]$NoBrowser,
    [string]$DataPath   # override App/Data (used by the test suite)
)

$UiRoot   = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "ui"))
. (Join-Path $PSScriptRoot "Core.ps1")

# ── Per-launch secret: 256 bits from the OS CSPRNG ──
$TokenBytes  = [byte[]]::new(32)
[System.Security.Cryptography.RandomNumberGenerator]::Fill($TokenBytes)
$Token       = [Convert]::ToHexString($TokenBytes).ToLower()
$TokenUtf8   = [Text.Encoding]::ASCII.GetBytes($Token)

$Utf8         = [System.Text.UTF8Encoding]::new($false)
$SessionFile  = Join-Path $DataRoot "session.json"
$MimeTypes    = @{ ".html" = "text/html"; ".js" = "text/javascript"; ".css" = "text/css"; ".svg" = "image/svg+xml"; ".png" = "image/png" }
$SecurityHeaders = [ordered]@{
    "Content-Security-Policy"      = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
    "X-Frame-Options"              = "DENY"
    "X-Content-Type-Options"       = "nosniff"
    "Referrer-Policy"              = "no-referrer"
    "Cross-Origin-Opener-Policy"   = "same-origin"
    "Cross-Origin-Resource-Policy" = "same-origin"
    "Permissions-Policy"           = "camera=(), microphone=(), geolocation=(), clipboard-read=()"
    "Cache-Control"                = "no-store"
}

# ════════════════════════════════════════════════════════════════
# HTTP helpers
# ════════════════════════════════════════════════════════════════

function Send-Bytes($Context, [byte[]]$Bytes, [string]$ContentType, [int]$Status = 200) {
    $res = $Context.Response
    $res.StatusCode = $Status
    $res.ContentType = $ContentType
    foreach ($h in $SecurityHeaders.Keys) { $res.Headers[$h] = $SecurityHeaders[$h] }
    $res.ContentLength64 = $Bytes.Length
    $res.OutputStream.Write($Bytes, 0, $Bytes.Length)
}

function Send-Json($Context, $Data, [int]$Status = 200) {
    $json = if ($null -eq $Data) { "null" } else { ConvertTo-Json -InputObject $Data -Depth 10 -Compress }
    Send-Bytes $Context $Utf8.GetBytes($json) "application/json; charset=utf-8" $Status
}

function Read-JsonBody($Context) {
    $req = $Context.Request
    if ($req.ContentLength64 -gt $MaxBodyBytes) { throw [System.IO.InvalidDataException]::new("Request too large") }
    $reader = [IO.StreamReader]::new($req.InputStream, $Utf8)
    $buffer = [char[]]::new($MaxBodyBytes + 1)
    $read = $reader.ReadBlock($buffer, 0, $buffer.Length)
    if ($read -gt $MaxBodyBytes) { throw [System.IO.InvalidDataException]::new("Request too large") }
    $text = [string]::new($buffer, 0, $read)
    if (-not $text.Trim()) { return @{} }
    return ($text | ConvertFrom-Json -AsHashtable -Depth 20)
}

function Send-Static($Context, [string]$RelPath) {
    if (-not $RelPath -or $RelPath -eq "/") { $RelPath = "/index.html" }
    $full = [IO.Path]::GetFullPath((Join-Path $UiRoot $RelPath.TrimStart("/")))
    # Path traversal guard: only files inside App/ui are served
    if (-not $full.StartsWith($UiRoot + [IO.Path]::DirectorySeparatorChar) -or -not (Test-Path -LiteralPath $full -PathType Leaf)) {
        Send-Json $Context @{ error = "Not found" } 404; return
    }
    $type = $MimeTypes[[IO.Path]::GetExtension($full)]
    if (-not $type) { Send-Json $Context @{ error = "Not found" } 404; return }
    if ($type -like "text/*") { $type += "; charset=utf-8" }
    Send-Bytes $Context ([IO.File]::ReadAllBytes($full)) $type
}

function Test-Token([string]$Presented) {
    if (-not $Presented) { return $false }
    $bytes = [Text.Encoding]::ASCII.GetBytes($Presented)
    return $bytes.Length -eq $TokenUtf8.Length -and
        [System.Security.Cryptography.CryptographicOperations]::FixedTimeEquals($bytes, $TokenUtf8)
}

# ════════════════════════════════════════════════════════════════
# Router
# ════════════════════════════════════════════════════════════════

function Invoke-Route($Context) {
    $req  = $Context.Request
    $path = $req.Url.AbsolutePath
    $verb = $req.HttpMethod
    $origin = "http://127.0.0.1:$Port"

    # DNS-rebinding guard: only answer to the loopback address we bound
    if ($req.UserHostName -ne "127.0.0.1:$Port") { Send-Json $Context @{ error = "Forbidden" } 403; return }

    if (-not $path.StartsWith("/api/")) {
        if ($verb -ne "GET") { Send-Json $Context @{ error = "Method not allowed" } 405; return }
        Send-Static $Context $path; return
    }

    # Cross-site request guards: a page on any other origin can't call the API
    $reqOrigin = $req.Headers["Origin"]
    $fetchSite = $req.Headers["Sec-Fetch-Site"]
    if (($reqOrigin -and $reqOrigin -ne $origin) -or ($fetchSite -and $fetchSite -notin @("same-origin", "none"))) {
        Send-Json $Context @{ error = "Forbidden" } 403; return
    }
    if (-not (Test-Token $req.Headers["X-Admin-Token"])) {
        Send-Json $Context @{ error = "Session expired: reopen the app from its launcher." } 401; return
    }
    if ($verb -eq "POST" -and "$($req.ContentType)" -notlike "application/json*") {
        Send-Json $Context @{ error = "Expected JSON" } 415; return
    }

    try {
        $q = $req.QueryString
        switch -Regex ("$verb $path") {
            "^GET /api/status$"      { Send-Json $Context (Invoke-AppCommand "status"); break }
            "^GET /api/operations$"  { Send-Json $Context (Invoke-AppCommand "operations"); break }
            "^GET /api/lookup$"      { Send-Json $Context (Invoke-AppCommand "lookup" @{ kind = $q["kind"]; refresh = ($q["refresh"] -eq "1") }); break }
            "^GET /api/history$"     { Send-Json $Context (Invoke-AppCommand "history" @{ id = $q["id"] }); break }
            "^POST /api/run$"        { Invoke-RunRequest $Context (Read-JsonBody $Context); break }
            "^POST /api/report$"     { $saved = Invoke-AppCommand "report" (Read-JsonBody $Context); Send-Json $Context @{ path = (Split-Path $saved.path -Leaf) }; break }
            "^POST /api/(connect|disconnect|workbook|open|shutdown)$" {
                Send-Json $Context (Invoke-AppCommand $Matches[1] (Read-JsonBody $Context)); break
            }
            default                  { Send-Json $Context @{ error = "Not found" } 404 }
        }
    } catch [System.IO.InvalidDataException] {
        try { Send-Json $Context @{ error = $_.Exception.Message } 413 } catch {}
    } catch {
        $code = $_.Exception.Data["AppStatus"]
        if (-not $code) { $code = 500; Write-Host "   ❌ $verb $($path): $($_.Exception.Message)" -ForegroundColor Red }
        try { Send-Json $Context @{ error = $_.Exception.Message } $code } catch {}
    }
}

# Streams a run as newline-delimited JSON over a chunked response
function Invoke-RunRequest($Context, [hashtable]$Body) {
    Assert-RunAllowed $Body   # throws a 400/403 before anything is streamed
    $res = $Context.Response
    $res.StatusCode = 200
    $res.ContentType = "application/x-ndjson; charset=utf-8"
    foreach ($h in $SecurityHeaders.Keys) { $res.Headers[$h] = $SecurityHeaders[$h] }
    $res.SendChunked = $true
    $writer = [IO.StreamWriter]::new($res.OutputStream, $Utf8)
    try { Invoke-AppRun $Body $writer | Out-Null }
    finally { try { $writer.Dispose() } catch {} }
}

# ════════════════════════════════════════════════════════════════
# Main loop
# ════════════════════════════════════════════════════════════════

$listener = $null
foreach ($candidate in $Port..($Port + 20)) {
    $try = [System.Net.HttpListener]::new()
    $try.Prefixes.Add("http://127.0.0.1:$candidate/")
    try { $try.Start(); $listener = $try; $Port = $candidate; break } catch { $try.Close() }
}
if (-not $listener) { throw "No free port between $Port and $($Port + 20)." }

$url = "http://127.0.0.1:$Port/#t=$Token"

# Lets the launcher reopen a running app instead of starting a second one (owner-only file)
[ordered]@{ pid = $PID; port = $Port; url = $url; started = (Get-Date).ToString("o") } | ConvertTo-Json | Set-Content -LiteralPath $SessionFile -Encoding utf8
Protect-Path $SessionFile "600"

Write-Host ""
Write-Host "  ╔══════════════════════════════════════════════════════╗" -ForegroundColor DarkCyan
Write-Host "  ║              EXCHANGE ADMIN · app running             ║" -ForegroundColor Cyan
Write-Host "  ╚══════════════════════════════════════════════════════╝" -ForegroundColor DarkCyan
Write-Host "   $($script:Operations.Count) operations · http://127.0.0.1:$Port (loopback only)" -ForegroundColor Gray
if ($Settings.ReadOnlyMode) { Write-Host "   Read-only mode is on." -ForegroundColor Yellow }
Write-Host "   Quit from the app (⏻) or press Ctrl+C here.`n" -ForegroundColor DarkGray

if (-not $NoBrowser) {
    if ($IsMacOS) { Start-Process "open" -ArgumentList $url } elseif ($IsWindows) { Start-Process $url } else { Start-Process "xdg-open" -ArgumentList $url }
}

try {
    while ($listener.IsListening -and -not $script:StopServer) {
        $pending = $listener.GetContextAsync()
        while (-not $pending.Wait(500)) { Invoke-SessionPolicy }   # short waits keep Ctrl+C and idle sign-out responsive
        $context = $pending.Result
        Invoke-SessionPolicy
        try { Invoke-Route $context }
        finally { try { $context.Response.Close() } catch {} }
    }
}
finally {
    $listener.Stop()
    $listener.Close()
    Close-AppSession
    Remove-Item -LiteralPath $SessionFile -Force -ErrorAction SilentlyContinue
    Write-Host "`n👋 Exchange Admin stopped and signed out." -ForegroundColor Cyan
}
