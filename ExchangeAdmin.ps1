# ────────────────────────────────────────────────────────────────
# Exchange Admin: one menu for every task.
#
# Double-click "Exchange Admin.command" (or run: pwsh ExchangeAdmin.ps1).
# You sign in to Exchange Online once; every task after that reuses the
# session until you quit.
# ────────────────────────────────────────────────────────────────

Import-Module (Join-Path $PSScriptRoot "Shared" "ExchangeAdmin.psm1") -Force -DisableNameChecking
try { Initialize-ExchangeAdmin } catch { Write-Host "❌ $($_.Exception.Message)" -ForegroundColor Red; return }

$global:ExchangeAdminMenuSession = $true

$Distro   = Join-Path $PSScriptRoot "DistributionList"
$Calendar = Join-Path $PSScriptRoot "SharedCalendar"
$Export   = Join-Path $PSScriptRoot "ExportDistributionListMembers"

# Key, section, label, action
$MenuItems = @(
    ,@("1", "Distribution lists", "Add people to groups (creates contacts for outsiders)", { & (Join-Path $Distro "AddUserToDistro.ps1") })
    ,@("2", "Distribution lists", "Remove people from groups",                             { & (Join-Path $Distro "RemoveUserFromDistro.ps1") })
    ,@("3", "Distribution lists", "Export group members to Excel",                         { & (Join-Path $Export "ExportDLUsers.ps1") })
    ,@("4", "Shared calendars",   "Grant calendar access",                                 { & (Join-Path $Calendar "AddUserToSharedCalendar.ps1") })
    ,@("5", "Shared calendars",   "Remove calendar access",                                { & (Join-Path $Calendar "RemoveUserFromSharedCalendar.ps1") })
    ,@("D", "Workbooks",          "Open distro workbook",                                  { Open-AdminFile (Join-Path $Distro "users_distro.xlsx") })
    ,@("C", "Workbooks",          "Open calendar workbook",                                { Open-AdminFile (Join-Path $Calendar "users_calendar.xlsx") })
    ,@("G", "Workbooks",          "Refresh group dropdown from Exchange",                  { & (Join-Path $Distro "ResetDistroWorkbook.ps1") -KeepData -LoadGroups })
    ,@("K", "Workbooks",          "Refresh calendar dropdown from Exchange",               { & (Join-Path $Calendar "ResetCalendarWorkbook.ps1") -KeepData -LoadCalendars })
    ,@("RD", "Workbooks",         "Reset distro workbook (clear rows)",                    { & (Join-Path $Distro "ResetDistroWorkbook.ps1") })
    ,@("RC", "Workbooks",         "Reset calendar workbook (clear rows)",                  { & (Join-Path $Calendar "ResetCalendarWorkbook.ps1") })
    ,@("R", "Results",            "Open results folders",                                  {
        foreach ($folder in @($Distro, $Calendar, $Export)) {
            $results = Join-Path $folder "Results"
            if (Test-Path $results) { Open-AdminFile $results }
        }
    })
)

function Show-Menu {
    Clear-Host
    $conn = Get-ExchangeConnection
    Write-Host ""
    Write-Host "  ╔══════════════════════════════════════════════════════════╗" -ForegroundColor DarkCyan
    Write-Host "  ║                   EXCHANGE ADMIN TOOLS                   ║" -ForegroundColor Cyan
    Write-Host "  ╚══════════════════════════════════════════════════════════╝" -ForegroundColor DarkCyan
    if ($conn) {
        Write-Host "   🟢 Signed in as $($conn.UserPrincipalName)" -ForegroundColor Green
    } else {
        Write-Host "   ⚪ Not signed in (you'll be asked when a task needs Exchange)" -ForegroundColor DarkGray
    }

    $section = $null
    foreach ($item in $MenuItems) {
        if ($item[1] -ne $section) {
            $section = $item[1]
            Write-Host "`n   $($section.ToUpper())" -ForegroundColor DarkCyan
        }
        Write-Host ("    [{0,-2}] {1}" -f $item[0], $item[2])
    }
    Write-Host "`n   OTHER" -ForegroundColor DarkCyan
    Write-Host "    [S ] Sign out / switch account"
    Write-Host "    [Q ] Quit"
    Write-Host ""
}

try {
    while ($true) {
        Show-Menu
        $choice = (Read-Host "  Choose").Trim().ToUpper()
        if ($choice -in @("Q", "0", "EXIT")) { break }

        if ($choice -eq "S") {
            if (Get-ExchangeConnection) { Disconnect-ExchangeOnline -Confirm:$false; Write-Host "🔌 Signed out." -ForegroundColor DarkGray }
            Start-Sleep -Seconds 1
            continue
        }

        $item = $MenuItems | Where-Object { $_[0] -eq $choice } | Select-Object -First 1
        if (-not $item) { continue }

        try { & $item[3] }
        catch { Write-Host "`n❌ $($_.Exception.Message)" -ForegroundColor Red }

        Read-Host "`n  Press Enter to return to the menu" | Out-Null
    }
}
finally {
    $global:ExchangeAdminMenuSession = $false
    if (Get-ExchangeConnection) {
        Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host "🔌 Signed out of Exchange Online." -ForegroundColor DarkGray
    }
    Write-Host "👋 Bye." -ForegroundColor Cyan
}
