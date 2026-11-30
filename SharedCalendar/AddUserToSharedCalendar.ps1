# ────────────────────────────────────────────────────────────────
# Give users access to shared calendars from users_calendar.xlsx
#
#   UserEmail        | Calendar1           | Calendar2         | AccessRights
#   jdoe@contoso.com | teamcal@contoso.com | rooms@contoso.com | Editor
#
#   - Calendar*    : email of the mailbox (user, shared or room) that owns the calendar
#   - AccessRights : per-row level; blank rows fall back to SetAllRights, then $DefaultAccessRights
#
# Flow: read workbook → show plan → confirm → sign in → grant → summary + report
# ────────────────────────────────────────────────────────────────

$DefaultAccessRights = "Editor"
$SendInvite          = $true   # Email the user a sharing invitation so the calendar shows up in Outlook

# Exchange can only send a sharing invitation for these levels; any other level
# is granted silently and the user has to open the calendar in Outlook themselves
$InviteRights = @("AvailabilityOnly", "LimitedDetails", "Reviewer", "Editor")
$ValidRights  = @("Owner", "PublishingEditor", "Editor", "PublishingAuthor", "Author", "NonEditingAuthor",
                  "Reviewer", "Contributor", "AvailabilityOnly", "LimitedDetails", "None")

Import-Module (Join-Path $PSScriptRoot ".." "Shared" "ExchangeAdmin.psm1") -Force -DisableNameChecking
Initialize-ExchangeAdmin

$ExcelFile = "users_calendar.xlsx"

Write-Banner "Grant shared calendar access" "Source: $ExcelFile"

$excelPath = Find-AdminWorkbook -FileName $ExcelFile -Area "SharedCalendar" -ScriptRoot $PSScriptRoot
if (-not $excelPath) { return }
Write-Host "📄 $excelPath"
Write-UnsavedWarning $excelPath

# AccessRights cells that follow SetAllRights are formulas; if the workbook was never
# saved by Excel they have no stored value, so read the control cell directly.
$setAll = Get-AdminSheetCell -Path $excelPath -WorksheetName "Users" -Header "SetAllRights"
$fallbackRights = if ($ValidRights -contains $setAll) { $setAll } else { $DefaultAccessRights }

$rows     = Import-AdminSheet -Path $excelPath -WorksheetName "Users"
$tasks    = [System.Collections.Generic.List[object]]::new()
$problems = [System.Collections.Generic.List[object]]::new()
$seen     = @{}

foreach ($row in $rows) {
    $email = "$($row.UserEmail)"
    if (-not (Test-EmailAddress $email)) {
        $problems.Add((New-AdminResult $email "" "InvalidEmail" "Not a valid email address")); continue
    }
    $rights = if ("$($row.AccessRights)") { "$($row.AccessRights)" } else { $fallbackRights }
    $rights = $ValidRights | Where-Object { $_ -eq $rights } | Select-Object -First 1   # normalise case
    if (-not $rights) {
        $problems.Add((New-AdminResult $email "" "Error" "Unknown AccessRights '$($row.AccessRights)'")); continue
    }
    $calendars = @(Get-PrefixedValues $row "Calendar")
    if (-not $calendars.Count) {
        $problems.Add((New-AdminResult $email "" "NoTarget" "No calendar on this row")); continue
    }
    foreach ($calendar in $calendars) {
        $key = "$($email.ToLower())|$($calendar.ToLower())"
        if ($seen[$key]) { continue }
        $seen[$key] = $true
        $tasks.Add([PSCustomObject]@{ User = $email; Target = $calendar; Detail = $rights })
    }
}

if (-not $tasks.Count) {
    Write-Host "`nℹ️  Nothing to do: no rows with both a valid email and a calendar." -ForegroundColor Yellow
    if ($problems.Count) { Write-AdminSummary $problems }
    return
}

if (-not (Confirm-AdminPlan -Tasks $tasks -Verb "GRANT calendar access" -TargetLabel "Calendar" -Problems $problems)) {
    Write-Host "❌ Cancelled. No changes made." -ForegroundColor Red
    return
}

Connect-ExchangeAdmin
$results = [System.Collections.Generic.List[object]]::new()
$problems | ForEach-Object { $results.Add((New-AdminResult $_.User $_.Target $_.Status $_.Message @{ AccessRights = "" })) }

# Older module versions can't send an invitation when updating an existing permission
$setCanInvite = (Get-Command Set-MailboxFolderPermission).Parameters.ContainsKey("SendNotificationToUser")

# Resolve a mailbox's calendar folder path (handles non-English folder names like "Kalender")
$calendarPathCache = @{}
function Get-CalendarFolderId([string]$Mailbox) {
    if ($calendarPathCache.ContainsKey($Mailbox)) { return $calendarPathCache[$Mailbox] }
    $folder = Get-MailboxFolderStatistics -Identity $Mailbox -FolderScope Calendar -ErrorAction Stop |
        Where-Object { $_.FolderType -eq "Calendar" } |
        Select-Object -First 1
    $folderName = if ($folder) { $folder.Name } else { "Calendar" }
    $id = "${Mailbox}:\$folderName"
    $calendarPathCache[$Mailbox] = $id
    return $id
}

Write-Step "Granting access..."
$i = 0
foreach ($task in $tasks) {
    $i++
    Write-Progress -Activity "Granting calendar access" -Status "$($task.User) → $($task.Target)" -PercentComplete (100 * $i / $tasks.Count)
    $userEmail = $task.User
    $calendarOwner = $task.Target
    $accessRights = $task.Detail
    $extra = @{ AccessRights = $accessRights }

    try {
        $calendarId = Get-CalendarFolderId $calendarOwner
    } catch {
        Write-Host "  ❌ $($calendarOwner): calendar not found ($($_.Exception.Message))" -ForegroundColor Red
        $results.Add((New-AdminResult $userEmail $calendarOwner "CalendarNotFound" $_.Exception.Message $extra)); continue
    }

    try {
        # Add-MailboxFolderPermission fails if the user already has an entry, so update instead
        $existing = Get-MailboxFolderPermission -Identity $calendarId -User $userEmail -ErrorAction SilentlyContinue
        if ($existing -and ($existing.AccessRights -contains $accessRights) -and $existing.AccessRights.Count -eq 1) {
            Write-Host "  • $userEmail already has $accessRights on $calendarOwner" -ForegroundColor DarkGray
            $results.Add((New-AdminResult $userEmail $calendarOwner "AlreadyHasAccess" "Already had $accessRights" $extra)); continue
        }

        $params = @{
            Identity     = $calendarId
            User         = $userEmail
            AccessRights = $accessRights
            ErrorAction  = "Stop"
        }
        # Passing SendNotificationToUser with an unsupported level makes the whole change fail
        $canInvite = $SendInvite -and ($InviteRights -contains $accessRights) -and (-not $existing -or $setCanInvite)
        if ($canInvite) { $params.SendNotificationToUser = $true }

        if ($existing) {
            $before = $existing.AccessRights -join ", "
            Set-MailboxFolderPermission @params | Out-Null
            $status = "Updated"; $action = "Changed from $before"
        } else {
            Add-MailboxFolderPermission @params | Out-Null
            $status = "Granted"; $action = "Granted"
        }

        $inviteNote = if ($canInvite) { "sharing invite emailed" }
            elseif (-not $SendInvite) { "no invite (`$SendInvite is off)" }
            elseif ($InviteRights -notcontains $accessRights) { "no invite ($accessRights can't be sent as an invite): user opens the calendar manually" }
            else { "no invite (this module version can't invite on updates): user opens the calendar manually" }

        Write-Host "  ✅ $userEmail → $calendarOwner as $accessRights" -ForegroundColor Green
        Write-Host "     ✉️  $inviteNote" -ForegroundColor $(if ($canInvite) { "DarkGreen" } else { "Yellow" })
        $results.Add((New-AdminResult $userEmail $calendarOwner $status "$action; $inviteNote" $extra))
    } catch {
        Write-Host "  ❌ $userEmail → $($calendarOwner): $($_.Exception.Message)" -ForegroundColor Red
        $results.Add((New-AdminResult $userEmail $calendarOwner "Error" $_.Exception.Message $extra))
    }
}
Write-Progress -Activity "Granting calendar access" -Completed

Write-AdminSummary $results "GRANT SUMMARY"

if ($results | Where-Object { $_.Status -in @("Granted", "Updated") }) {
    # Granting access doesn't put the calendar in the user's Outlook; they have to accept or add it
    Write-Host "`n📬 Next step for each user:" -ForegroundColor Cyan
    Write-Host "  • Invite emailed: open the 'shared their calendar with you' email and click Accept / Add calendar." -ForegroundColor Cyan
    Write-Host "  • No invite: Outlook Calendar → Add Calendar → From directory (Open Shared Calendar in classic Outlook) and enter the calendar's email." -ForegroundColor Cyan
}

Export-AdminReport -Results $results -Folder (Split-Path $excelPath) -FileStem "CalendarGrant" `
    -Title "Shared Calendar Access Granted" -Columns @("Time", "User", "Target", "AccessRights", "Status", "Message") `
    -Widths @(10, 32, 32, 16, 16, 64) | Out-Null
Complete-ExchangeAdmin
