# ────────────────────────────────────────────────────────────────
# Core.ps1: everything the Exchange Admin app does, independent of how the
# interface talks to it. Dot-sourced by the two front ends:
#
#   Host.ps1    → the native Mac app (private stdin/stdout pipe, no network)
#   Server.ps1  → the browser version (loopback HTTP, for Windows / fallback)
#
# Callers set $DataPath (writable data folder) and optionally $WorkspaceRoot
# (the folder holding DistributionList/ and SharedCalendar/) before dot-sourcing.
# Commands go through Invoke-AppCommand; see App/SECURITY.md for the controls.
# ────────────────────────────────────────────────────────────────

$ErrorActionPreference = "Stop"
$AppRoot   = $PSScriptRoot
$RepoRoot  = Split-Path $AppRoot
$Workspace = if ($WorkspaceRoot) { $WorkspaceRoot } else { $RepoRoot }
$DataRoot  = if ($DataPath) { $DataPath } else { Join-Path $AppRoot "Data" }
$Reports   = Join-Path $DataRoot "Results"   # Export-AdminReport writes to <folder>/Results
$Logs      = Join-Path $DataRoot "Logs"
New-Item -ItemType Directory -Path $Reports, $Logs -Force | Out-Null

# ── Settings (App/settings.json overrides these defaults) ──
$Settings = [ordered]@{
    IdleSignOutMinutes   = 30      # sign out of Exchange after this long without activity
    MaxSessionHours      = 8       # force a fresh sign-in after this long, even if active
    AllowedTenantIds     = @()     # e.g. ["00000000-0000-0000-0000-000000000000"]; empty = any tenant
    AllowedAdmins        = @()     # e.g. ["admin@contoso.com"]; empty = any account Exchange accepts
    ReadOnlyMode         = $false  # $true: only previews and read-only reports are allowed
    LogRetentionDays     = 365     # activity log entries older than this are pruned at start-up
    ReportRetentionDays  = 90      # Excel reports older than this are deleted at start-up
    MaxPairsPerRun       = 5000
}
$settingsPath = Join-Path $AppRoot "settings.json"
if (Test-Path $settingsPath) {
    $custom = Get-Content -Raw -LiteralPath $settingsPath | ConvertFrom-Json -AsHashtable
    foreach ($k in $custom.Keys) { if ($Settings.Contains($k)) { $Settings[$k] = $custom[$k] } }
}

Import-Module (Join-Path $RepoRoot "Shared" "ExchangeAdmin.psm1") -Force -DisableNameChecking
Initialize-ExchangeAdmin
. (Join-Path $AppRoot "Engine.ps1")
Get-ChildItem (Join-Path $AppRoot "Operations") -Filter *.ps1 | Sort-Object Name | ForEach-Object { . $_.FullName }
. (Join-Path $AppRoot "Import.ps1")

$LookupCache  = @{}
$HistoryPath  = Join-Path $Logs "activity.jsonl"
$MaxBodyBytes = 5MB

$script:LastActivity    = Get-Date
$script:ConnectedAt     = $null
$script:SignedOutReason = $null
$script:StopServer      = $false

# Owner-only permissions for anything that holds directory data or a session key
# (macOS/Linux: chmod. Windows: an access list for the current user only, inheritance removed.)
function Protect-Path([string]$Path, [string]$Mode) {
    if ($IsMacOS -or $IsLinux) { & chmod $Mode $Path 2>$null; return }
    if (-not $IsWindows -or -not (Test-Path -LiteralPath $Path)) { return }
    try {
        $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
        $isDir = Test-Path -LiteralPath $Path -PathType Container
        $acl = if ($isDir) { [System.Security.AccessControl.DirectorySecurity]::new() } else { [System.Security.AccessControl.FileSecurity]::new() }
        $acl.SetAccessRuleProtection($true, $false)
        $inherit = if ($isDir) { "ContainerInherit, ObjectInherit" } else { "None" }
        $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($me, "FullControl", $inherit, "None", "Allow"))
        if ($isDir) { [System.IO.FileSystemAclExtensions]::SetAccessControl([System.IO.DirectoryInfo]::new($Path), $acl) }
        else { [System.IO.FileSystemAclExtensions]::SetAccessControl([System.IO.FileInfo]::new($Path), $acl) }
    } catch { Write-Host "⚠️  Couldn't restrict access to $($Path): $($_.Exception.Message)" -ForegroundColor Yellow }
}
# Runs one of the app's own scripts (workbook reset/import) in a separate PowerShell process and
# waits for it. Start-Process -Wait also waits when "PowerShell" is the Windows app's own exe, a
# windowed program that the & operator wouldn't wait for. Returns @{ ExitCode; Output }.
function Invoke-SealedScript([string]$Script, [string[]]$Arguments) {
    $exe = (Get-Process -Id $PID).Path
    $out = Join-Path ([IO.Path]::GetTempPath()) ("xa-run-" + [guid]::NewGuid().ToString("N"))
    try {
        $argList = @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $Script) + @($Arguments) | ForEach-Object { '"' + ("$_" -replace '"', '\"') + '"' }
        $p = Microsoft.PowerShell.Management\Start-Process -FilePath $exe -ArgumentList $argList -Wait -PassThru -NoNewWindow -RedirectStandardOutput "$out.o" -RedirectStandardError "$out.e"
        return @{ ExitCode = $p.ExitCode; Output = @(Get-Content -LiteralPath "$out.o", "$out.e" -ErrorAction SilentlyContinue) }
    } finally {
        Remove-Item -LiteralPath "$out.o", "$out.e" -Force -ErrorAction SilentlyContinue
    }
}

Protect-Path $DataRoot "700"
Protect-Path $Reports "700"
Protect-Path $Logs "700"

# ── Retention ──
if (Test-Path $HistoryPath) {
    $cutoff = (Get-Date).AddDays(-[int]$Settings.LogRetentionDays)
    $kept = Get-Content -LiteralPath $HistoryPath -Encoding utf8 | Where-Object {
        try { ([datetime]($_ | ConvertFrom-Json).time) -ge $cutoff } catch { $false }
    }
    Set-Content -LiteralPath $HistoryPath -Value $kept -Encoding utf8
}
Get-ChildItem $Reports -Filter *.xlsx -ErrorAction SilentlyContinue |
    Where-Object LastWriteTime -lt (Get-Date).AddDays(-[int]$Settings.ReportRetentionDays) | Remove-Item -Force

# A request error with a status code (front ends map it to HTTP codes or a pipe error)
function New-AppError([int]$Status, [string]$Message) {
    $err = [System.InvalidOperationException]::new($Message)
    $err.Data["AppStatus"] = $Status
    return $err
}

# Front ends override this to push unsolicited notices (e.g. automatic sign-out) to the UI
function Send-AppNotice([hashtable]$Notice) { }

# ════════════════════════════════════════════════════════════════
# Session policy
# ════════════════════════════════════════════════════════════════

function Get-AppStatus {
    $conn = Get-ExchangeConnection
    @{
        connected        = [bool]$conn
        upn              = if ($conn) { $conn.UserPrincipalName } else { $null }
        tenantId         = if ($conn) { "$($conn.TenantID)" } else { $null }
        operations       = $script:Operations.Count
        readOnlyMode     = [bool]$Settings.ReadOnlyMode
        idleMinutes      = [int]$Settings.IdleSignOutMinutes
        maxPairs         = [int]$Settings.MaxPairsPerRun
        signedOutReason  = $script:SignedOutReason
        reportsFolder    = $Reports
    }
}

function Disconnect-AppSession([string]$Reason) {
    $who = (Get-ExchangeConnection).UserPrincipalName
    if (Get-ExchangeConnection) { Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue }
    $LookupCache.Clear()
    $script:ConnectedAt = $null
    $script:SignedOutReason = $Reason
    if ($Reason) {
        Write-Host "🔒 $Reason" -ForegroundColor Yellow
        Write-AuditEntry @{ op = "sign-out"; title = "Automatic sign-out"; mode = "Session"; admin = $who; counts = @{ Info = 1 }; results = @(@{ Status = "Info"; Message = $Reason }) } | Out-Null
        Send-AppNotice @{ type = "signedOut"; reason = $Reason }
    }
}

function Invoke-SessionPolicy {
    if (-not $script:ConnectedAt) { return }
    if (((Get-Date) - $script:LastActivity).TotalMinutes -ge [int]$Settings.IdleSignOutMinutes) {
        Disconnect-AppSession "Signed out after $($Settings.IdleSignOutMinutes) minutes of inactivity."
    } elseif (((Get-Date) - $script:ConnectedAt).TotalHours -ge [double]$Settings.MaxSessionHours) {
        Disconnect-AppSession "Signed out: sessions last at most $($Settings.MaxSessionHours) hours. Sign in again to continue."
    }
}

function Connect-AppSession([string]$Upn) {
    Write-Host "`n🔐 Signing in to Exchange Online (finish in the Microsoft sign-in window)..." -ForegroundColor Cyan
    $params = @{ ShowBanner = $false; ErrorAction = "Stop" }
    if ($Upn) { $params.UserPrincipalName = $Upn }
    # Windows: the hidden engine has no console window for the Web Account Manager prompt,
    # so sign in through the default browser, as on macOS
    if ($IsWindows -and (Get-Command Connect-ExchangeOnline).Parameters.ContainsKey("DisableWAM")) { $params.DisableWAM = $true }
    Connect-ExchangeOnline @params
    $conn = Get-ExchangeConnection

    # Organization policy: only approved tenants / admin accounts
    $tenants = @($Settings.AllowedTenantIds | Where-Object { $_ })
    $admins  = @($Settings.AllowedAdmins | Where-Object { $_ })
    $problem = if ($tenants.Count -and "$($conn.TenantID)" -notin $tenants) { "Tenant $($conn.TenantID) isn't approved for this app." }
               elseif ($admins.Count -and $conn.UserPrincipalName -notin $admins) { "$($conn.UserPrincipalName) isn't an approved admin account for this app." }
    if ($problem) {
        Disconnect-AppSession $null
        Write-AuditEntry @{ op = "sign-in"; title = "Sign-in refused"; mode = "Denied"; admin = $conn.UserPrincipalName; counts = @{ Error = 1 }; results = @(@{ Status = "Error"; Message = $problem }) } | Out-Null
        throw (New-AppError 403 $problem)
    }

    $script:ConnectedAt = Get-Date
    $script:SignedOutReason = $null
    $LookupCache.Clear()
    Write-AuditEntry @{ op = "sign-in"; title = "Signed in"; mode = "Session"; admin = $conn.UserPrincipalName; counts = @{ Info = 1 } } | Out-Null
    Write-Host "✅ Signed in as $($conn.UserPrincipalName)" -ForegroundColor Green
}

# Signs out and records it when the app closes
function Close-AppSession {
    if (Get-ExchangeConnection) {
        Write-AuditEntry @{ op = "sign-out"; title = "App closed"; mode = "Session"; counts = @{ Info = 1 } } | Out-Null
        Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue
    }
}

# ════════════════════════════════════════════════════════════════
# Audit log (append-only JSON lines, owner-only permissions)
# ════════════════════════════════════════════════════════════════

function Write-AuditEntry([hashtable]$Entry) {
    $record = [ordered]@{
        id        = [guid]::NewGuid().ToString("N").Substring(0, 12)
        time      = (Get-Date).ToString("o")
        machine   = [Environment]::MachineName
        localUser = [Environment]::UserName
    }
    foreach ($k in $Entry.Keys) { $record[$k] = $Entry[$k] }
    if (-not $record.Contains("admin")) { $record.admin = (Get-ExchangeConnection).UserPrincipalName }
    $isNew = -not (Test-Path $HistoryPath)
    Add-Content -LiteralPath $HistoryPath -Value ($record | ConvertTo-Json -Depth 8 -Compress) -Encoding utf8
    if ($isNew) { Protect-Path $HistoryPath "600" }
    return $record
}

function Read-History([int]$Limit = 100, [string]$Id) {
    if (-not (Test-Path $HistoryPath)) { return @() }
    $lines = @(Get-Content -LiteralPath $HistoryPath -Tail 1000 -Encoding utf8)
    [array]::Reverse($lines)
    $items = foreach ($line in $lines) {
        try { $item = $line | ConvertFrom-Json -AsHashtable } catch { continue }
        if ($Id) { if ($item.id -eq $Id) { return , $item } else { continue } }
        $item.Remove("results"); $item
    }
    if ($Id) { throw (New-AppError 404 "Activity entry not found") }
    return @($items | Select-Object -First $Limit)
}

# ════════════════════════════════════════════════════════════════
# Commands
# ════════════════════════════════════════════════════════════════

# Address book lists that feed the autocomplete in the UI (cached until refreshed / sign-out)
$LookupQueries = @{
    people    = { Get-EXORecipient -RecipientTypeDetails UserMailbox, SharedMailbox, MailUser, MailContact, GuestMailUser -ResultSize 5000 }
    dls       = { Get-DistributionGroup -ResultSize 5000 }
    m365      = { Get-UnifiedGroup -ResultSize 5000 }
    mailboxes = { Get-EXOMailbox -RecipientTypeDetails UserMailbox, SharedMailbox -ResultSize 5000 }
    calendars = { Get-EXOMailbox -RecipientTypeDetails SharedMailbox, RoomMailbox, EquipmentMailbox -ResultSize 5000 }
}
function Get-Lookup([string]$Kind, [bool]$Refresh) {
    if (-not $LookupQueries.ContainsKey($Kind)) { throw (New-AppError 400 "Unknown list") }
    if ($Refresh -or -not $LookupCache.ContainsKey($Kind)) {
        # Exchange warns about groups with inconsistent settings while listing them; that's noise here
        $LookupCache[$Kind] = @(& { $WarningPreference = "SilentlyContinue"; & $LookupQueries[$Kind] } | Sort-Object DisplayName | ForEach-Object {
            @{ v = "$($_.PrimarySmtpAddress)"; l = "$($_.DisplayName)" }
        } | Where-Object { $_.v })
    }
    return , $LookupCache[$Kind]
}

# Rows from the existing Excel workbooks → pairs for the pair-based operations
function Get-WorkbookPairs([string]$Source) {
    switch ($Source) {
        "distro" {
            $path = Find-AdminWorkbook -FileName "users_distro.xlsx" -Area "DistributionList" -ScriptRoot (Join-Path $Workspace "DistributionList")
            if (-not $path) { throw "users_distro.xlsx not found" }
            $pairs = foreach ($row in (Import-AdminSheet -Path $path -WorksheetName "Users")) {
                foreach ($g in (Get-PrefixedValues $row "DistributionGroup")) {
                    @{ user = "$($row.UserEmail)"; target = $g; name = "$($row.DisplayName)"; firstName = "$($row.FirstName)"; lastName = "$($row.LastName)" }
                }
            }
        }
        "calendar" {
            $path = Find-AdminWorkbook -FileName "users_calendar.xlsx" -Area "SharedCalendar" -ScriptRoot (Join-Path $Workspace "SharedCalendar")
            if (-not $path) { throw "users_calendar.xlsx not found" }
            $setAll = Get-AdminSheetCell -Path $path -WorksheetName "Users" -Header "SetAllRights"
            $pairs = foreach ($row in (Import-AdminSheet -Path $path -WorksheetName "Users")) {
                $rights = if ("$($row.AccessRights)") { "$($row.AccessRights)" } else { $setAll }
                foreach ($c in (Get-PrefixedValues $row "Calendar")) { @{ user = "$($row.UserEmail)"; target = $c; rights = $rights } }
            }
        }
        default { throw (New-AppError 400 "Unknown workbook") }
    }
    # The same person + target on several rows only needs doing once
    $seen = @{}
    $unique = @($pairs | Where-Object {
        $k = "$($_.user)|$($_.target)".ToLower()
        if ($seen.ContainsKey($k)) { $false } else { $seen[$k] = $true; $true }
    })
    return @{ pairs = $unique; duplicates = @($pairs).Count - $unique.Count }
}

# Policy checks that must pass before a run starts streaming
function Assert-RunAllowed([hashtable]$Body) {
    $op = $script:Operations["$($Body.op)"]
    if (-not $op) { throw (New-AppError 400 "Unknown operation") }
    if ($Settings.ReadOnlyMode -and -not $op.ReadOnly -and -not $Body.dryRun) {
        throw (New-AppError 403 "This app is in read-only mode: only previews and reports are allowed.")
    }
    if (@($Body.pairs).Count -gt [int]$Settings.MaxPairsPerRun) {
        throw (New-AppError 400 "Too many changes in one run (limit $($Settings.MaxPairsPerRun)).")
    }
}

# Runs an operation, streaming start/log/progress/result events and a final done
# (or error) event to $Stream (any object with WriteLine/Flush), and audits it.
function Invoke-AppRun([hashtable]$Body, $Stream) {
    $op = $script:Operations["$($Body.op)"]
    $started = Get-Date
    try {
        $run = Invoke-AdminOperation -Id $Body.op -Request $Body -Stream $Stream
        $results = @($run.results)
        $counts = @{}
        foreach ($r in $results) { $counts[$r.Status] = 1 + [int]$counts[$r.Status] }
        $entry = Write-AuditEntry @{
            seconds  = [math]::Round(((Get-Date) - $started).TotalSeconds, 1)
            op       = $Body.op
            title    = $op.Title
            category = $op.Category
            mode     = $run.mode
            counts   = $counts
            results  = @($results | Select-Object -First 5000)
        }
        $script:RunStream = $Stream   # Invoke-AdminOperation detaches the stream when it finishes
        $summary = @{ type = "done"; counts = $counts; mode = $run.mode; seconds = $entry.seconds; historyId = $entry.id }
        Send-RunEvent $summary
        return $summary
    } catch {
        $script:RunStream = $Stream
        Write-Host "   ❌ $($_.Exception.Message)" -ForegroundColor Red
        if ($script:RunResults -and $script:RunResults.Count) {
            Write-AuditEntry @{ op = $Body.op; title = $op.Title; category = $op.Category; mode = "Stopped"; counts = @{ Error = 1 }; results = @($script:RunResults) } | Out-Null
        }
        Send-RunEvent @{ type = "error"; message = $_.Exception.Message }
        return @{ type = "error"; message = $_.Exception.Message }
    } finally {
        $script:RunStream = $null
    }
}

function Save-Report([hashtable]$Body) {
    $rows = @($Body.results | ForEach-Object { [PSCustomObject]$_ })
    if (-not $rows.Count) { throw (New-AppError 400 "Nothing to save.") }
    $columns = @($Body.columns | Where-Object { $_ -is [string] })
    if (-not $columns.Count) { $columns = @($rows[0].PSObject.Properties.Name) }
    $widths = $columns | ForEach-Object { switch ($_) { "Time" { 10 } "Status" { 18 } "Message" { 60 } default { 30 } } }
    $stem = ("$($Body.title)" -replace '[^\w\-]+', '_').Trim("_")
    if (-not $stem) { $stem = "Report" }
    if ($stem.Length -gt 60) { $stem = $stem.Substring(0, 60) }
    $path = Export-AdminReport -Results $rows -Folder $DataRoot -FileStem $stem -Title "$($Body.title)" -Columns $columns -Widths $widths
    Protect-Path $path "600"
    return $path
}

# Empties the Users sheet of a workbook (layout kept, backup saved in its Backups folder).
# Runs the bundled reset script in its own PowerShell process so it can't prompt or hang.
$WorkbookInfo = @{
    distro   = @{ File = "users_distro.xlsx";   Area = "DistributionList"; Script = "ResetDistroWorkbook.ps1" }
    calendar = @{ File = "users_calendar.xlsx"; Area = "SharedCalendar";   Script = "ResetCalendarWorkbook.ps1" }
}
function Clear-AppWorkbook([string]$Source) {
    $info = $WorkbookInfo[$Source]
    if (-not $info) { throw (New-AppError 400 "Unknown workbook") }
    $path = Find-AdminWorkbook -FileName $info.File -Area $info.Area -ScriptRoot (Join-Path $Workspace $info.Area)
    if (-not $path) { throw (New-AppError 404 "$($info.File) not found") }
    if (Test-WorkbookOpen $path) { throw (New-AppError 409 "$($info.File) is open in Excel. Save and close it there, then try again.") }
    $rows = @(Import-AdminSheet -Path $path -WorksheetName "Users").Count
    $reset = Join-Path $RepoRoot $info.Area $info.Script
    $run = Invoke-SealedScript $reset @("-Force", "-WorkbookPath", $path)
    if ($run.ExitCode -ne 0) { throw "Couldn't clear $($info.File): $(($run.Output | Where-Object { "$_".Trim() } | Select-Object -Last 2) -join ' ')" }
    $backup = Get-ChildItem (Join-Path (Split-Path $path) "Backups") -Filter "*.xlsx" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    Write-AuditEntry @{ op = "workbook-clear"; title = "Cleared $($info.File)"; category = "Workbooks"; mode = "Apply"; counts = @{ Removed = $rows }
                        results = @(@{ Target = $path; Status = "Removed"; Message = "Cleared $rows row(s); backup: $($backup.FullName)" }) } | Out-Null
    return @{ cleared = $rows; path = $path; backup = "$($backup.FullName)" }
}

# The installed app keeps its workbooks in ~/Documents/Exchange Admin: create any that
# are missing (empty, current layout) so the workbook tasks work from the first launch.
function Initialize-AppWorkbooks {
    foreach ($info in $WorkbookInfo.Values) {
        $path = Join-Path $Workspace $info.Area $info.File
        if (Test-Path -LiteralPath $path) { continue }
        New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null
        $reset = Join-Path $RepoRoot $info.Area $info.Script
        $run = Invoke-SealedScript $reset @("-Force", "-WorkbookPath", $path)
        if ($run.ExitCode -ne 0) { Write-Host "⚠️  Couldn't create $($path): $(($run.Output | Where-Object { "$_".Trim() } | Select-Object -Last 1))" -ForegroundColor Yellow }
        else { Write-Host "📄 Created $path" -ForegroundColor DarkGray }
    }
}
Initialize-AppWorkbooks

# Only these fixed locations can be opened; nothing from the request becomes a path
function Open-AppLocation([string]$What) {
    $target = switch ($What) {
        "reports"  { $Reports }
        "distro"   { Find-AdminWorkbook -FileName "users_distro.xlsx" -Area "DistributionList" -ScriptRoot (Join-Path $Workspace "DistributionList") }
        "calendar" { Find-AdminWorkbook -FileName "users_calendar.xlsx" -Area "SharedCalendar" -ScriptRoot (Join-Path $Workspace "SharedCalendar") }
        default    { throw (New-AppError 400 "Unknown item") }
    }
    if (-not $target) { throw "Workbook not found" }
    Open-AdminFile $target
}

# One entry point for every front end. $Stream is only used by "run".
function Invoke-AppCommand([string]$Name, [hashtable]$Arguments, $Stream) {
    if (-not $Arguments) { $Arguments = @{} }
    if ($Name -ne "status") { $script:LastActivity = Get-Date }   # the background status poll isn't activity
    switch ($Name) {
        "status"     { return (Get-AppStatus) }
        "operations" { return , @(Get-OperationCatalog) }
        "connect"    { Connect-AppSession "$($Arguments.upn)"; return (Get-AppStatus) }
        "disconnect" {
            Write-AuditEntry @{ op = "sign-out"; title = "Signed out"; mode = "Session"; counts = @{ Info = 1 } } | Out-Null
            Disconnect-AppSession $null
            return (Get-AppStatus)
        }
        "lookup" {
            if (-not (Get-ExchangeConnection)) { return , @() }
            return , (Get-Lookup "$($Arguments.kind)" ([bool]$Arguments.refresh))
        }
        "workbook"   { return (Get-WorkbookPairs "$($Arguments.source)") }
        "import-preview"  { return (Get-ImportPreview $Arguments) }
        "workbook-status" { return (Get-DistroWorkbookStatus) }
        "import-workbook" { return (Import-DistroWorkbook $Arguments) }
        "clear-workbook" {
            if ($Settings.ReadOnlyMode) { throw (New-AppError 403 "This app is in read-only mode.") }
            return (Clear-AppWorkbook "$($Arguments.source)")
        }
        "run"        { Assert-RunAllowed $Arguments; return (Invoke-AppRun $Arguments $Stream) }
        "history" {
            if ($Arguments.id) { return (Read-History -Id "$($Arguments.id)") }
            return , @(Read-History)
        }
        "report"     { return @{ path = (Save-Report $Arguments) } }
        "open"       { Open-AppLocation "$($Arguments.what)"; return @{ ok = $true } }
        "shutdown"   { $script:StopServer = $true; return @{ ok = $true } }
        default      { throw (New-AppError 404 "Unknown command") }
    }
}
