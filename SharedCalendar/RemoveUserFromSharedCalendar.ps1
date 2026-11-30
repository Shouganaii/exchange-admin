# ────────────────────────────────────────────────────────────────
# Remove users from shared calendars listed in users_calendar.xlsx
#
# Uses the same sheet as AddUserToSharedCalendar.ps1; AccessRights is ignored.
# Also reports any other route that still gives the user access (Default
# permission, a group on the calendar, or Full Access to the mailbox).
#
# Removing access doesn't delete the calendar from the user's Outlook list;
# it just stops showing events. The user can right-click it and remove it.
# ────────────────────────────────────────────────────────────────

Import-Module (Join-Path $PSScriptRoot ".." "Shared" "ExchangeAdmin.psm1") -Force -DisableNameChecking
Initialize-ExchangeAdmin

$ExcelFile = "users_calendar.xlsx"

Write-Banner "Remove shared calendar access" "Source: $ExcelFile"

$excelPath = Find-AdminWorkbook -FileName $ExcelFile -Area "SharedCalendar" -ScriptRoot $PSScriptRoot
if (-not $excelPath) { return }
Write-Host "📄 $excelPath"
Write-UnsavedWarning $excelPath

$rows     = Import-AdminSheet -Path $excelPath -WorksheetName "Users"
$tasks    = [System.Collections.Generic.List[object]]::new()
$problems = [System.Collections.Generic.List[object]]::new()
$seen     = @{}

foreach ($row in $rows) {
    $email = "$($row.UserEmail)"
    if (-not (Test-EmailAddress $email)) {
        $problems.Add((New-AdminResult $email "" "InvalidEmail" "Not a valid email address")); continue
    }
    $calendars = @(Get-PrefixedValues $row "Calendar")
    if (-not $calendars.Count) {
        $problems.Add((New-AdminResult $email "" "NoTarget" "No calendar on this row")); continue
    }
    foreach ($calendar in $calendars) {
        $key = "$($email.ToLower())|$($calendar.ToLower())"
        if ($seen[$key]) { continue }
        $seen[$key] = $true
        $tasks.Add([PSCustomObject]@{ User = $email; Target = $calendar; Detail = $null })
    }
}

if (-not $tasks.Count) {
    Write-Host "`nℹ️  Nothing to do: no rows with both a valid email and a calendar." -ForegroundColor Yellow
    if ($problems.Count) { Write-AdminSummary $problems }
    return
}

if (-not (Confirm-AdminPlan -Tasks $tasks -Verb "REMOVE calendar access" -TargetLabel "Calendar" -Problems $problems -ConfirmWord "REMOVE")) {
    Write-Host "❌ Cancelled. No changes made." -ForegroundColor Red
    return
}

Connect-ExchangeAdmin
$results = [System.Collections.Generic.List[object]]::new()
$problems | ForEach-Object { $results.Add((New-AdminResult $_.User $_.Target $_.Status $_.Message @{ PreviousRights = "" })) }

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

# Removing the user's own entry doesn't help if they can still reach the calendar another way.
# Returns a list of those other routes (empty when the user is fully cut off).
$folderPermCache = @{}
function Get-RemainingAccess([string]$CalendarId, [string]$Mailbox, [string]$User) {
    $notes = @()

    if (-not $folderPermCache.ContainsKey($CalendarId)) {
        $folderPermCache[$CalendarId] = @(Get-MailboxFolderPermission -Identity $CalendarId -ErrorAction SilentlyContinue)
    }
    $perms = $folderPermCache[$CalendarId]

    # 1. Default = everyone in the organization
    $default = $perms | Where-Object { "$($_.User.DisplayName)" -eq "Default" }
    if ($default -and -not ($default.AccessRights | Where-Object { $_ -in @("None", "AvailabilityOnly") })) {
        $notes += "Default (everyone in the org) has $($default.AccessRights -join ', ') on this calendar"
    }

    # 2. Groups on the calendar that the user belongs to (direct membership only)
    foreach ($entry in $perms) {
        $name = "$($entry.User.DisplayName)"
        if ($name -in @("Default", "Anonymous") -or ($entry.AccessRights -contains "None")) { continue }

        $recipient = Get-Recipient -Identity $name -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $recipient -or "$($recipient.RecipientTypeDetails)" -notmatch "Group") { continue }

        $members = if ("$($recipient.RecipientTypeDetails)" -eq "GroupMailbox") {
            Get-UnifiedGroupLinks -Identity $recipient.Identity -LinkType Members -ResultSize Unlimited -ErrorAction SilentlyContinue
        } else {
            Get-DistributionGroupMember -Identity $recipient.Identity -ResultSize Unlimited -ErrorAction SilentlyContinue
        }
        if ($members | Where-Object { "$($_.PrimarySmtpAddress)" -eq $User }) {
            $notes += "member of group '$name', which has $($entry.AccessRights -join ', ') on this calendar"
        }
    }

    # 3. Full Access to the whole mailbox: Outlook auto-adds the mailbox, calendar included
    $fullAccess = Get-MailboxPermission -Identity $Mailbox -User $User -ErrorAction SilentlyContinue |
        Where-Object { $_.AccessRights -contains "FullAccess" -and -not $_.IsInherited -and -not $_.Deny }
    if ($fullAccess) {
        $notes += "has Full Access to the $Mailbox mailbox (remove with: Remove-MailboxPermission -Identity $Mailbox -User $User -AccessRights FullAccess)"
    }

    return $notes
}

Write-Step "Removing access..."
$i = 0
foreach ($task in $tasks) {
    $i++
    Write-Progress -Activity "Removing calendar access" -Status "$($task.User) ✕ $($task.Target)" -PercentComplete (100 * $i / $tasks.Count)
    $userEmail = $task.User
    $calendarOwner = $task.Target

    try {
        $calendarId = Get-CalendarFolderId $calendarOwner
    } catch {
        Write-Host "  ❌ $($calendarOwner): calendar not found ($($_.Exception.Message))" -ForegroundColor Red
        $results.Add((New-AdminResult $userEmail $calendarOwner "CalendarNotFound" $_.Exception.Message @{ PreviousRights = "" })); continue
    }

    try {
        $existing = Get-MailboxFolderPermission -Identity $calendarId -User $userEmail -ErrorAction SilentlyContinue
        if (-not $existing) {
            $remaining = Get-RemainingAccess $calendarId $calendarOwner $userEmail
            if ($remaining) {
                Write-Host "  ⚠️  $userEmail has no direct entry on $calendarOwner, but can still see it:" -ForegroundColor Yellow
                $remaining | ForEach-Object { Write-Host "     • $_" -ForegroundColor Yellow }
                $results.Add((New-AdminResult $userEmail $calendarOwner "StillHasAccess" ("No direct entry; " + ($remaining -join "; ")) @{ PreviousRights = "" }))
            } else {
                Write-Host "  • $userEmail had no access to $calendarOwner" -ForegroundColor DarkGray
                $results.Add((New-AdminResult $userEmail $calendarOwner "NoAccess" "User had no permission on this calendar" @{ PreviousRights = "" }))
            }
            continue
        }

        $previousRights = $existing.AccessRights -join ", "
        Remove-MailboxFolderPermission -Identity $calendarId -User $userEmail -Confirm:$false -ErrorAction Stop

        $stillThere = Get-MailboxFolderPermission -Identity $calendarId -User $userEmail -ErrorAction SilentlyContinue
        $remaining  = if (-not $stillThere) { Get-RemainingAccess $calendarId $calendarOwner $userEmail }
        $extra = @{ PreviousRights = $previousRights }

        if ($stillThere) {
            Write-Host "  ⚠️  $userEmail still has access to $calendarOwner" -ForegroundColor Yellow
            $results.Add((New-AdminResult $userEmail $calendarOwner "Failed" "Permission still present after removal" $extra))
        } elseif ($remaining) {
            Write-Host "  ⚠️  Removed $userEmail's entry (was $previousRights), but they can still see $($calendarOwner):" -ForegroundColor Yellow
            $remaining | ForEach-Object { Write-Host "     • $_" -ForegroundColor Yellow }
            $results.Add((New-AdminResult $userEmail $calendarOwner "StillHasAccess" ("Own entry removed; " + ($remaining -join "; ")) $extra))
        } else {
            Write-Host "  ✅ $userEmail ✕ $calendarOwner (was $previousRights)" -ForegroundColor Green
            $results.Add((New-AdminResult $userEmail $calendarOwner "Removed" "Removed successfully" $extra))
        }
    } catch {
        Write-Host "  ❌ $userEmail ✕ $($calendarOwner): $($_.Exception.Message)" -ForegroundColor Red
        $results.Add((New-AdminResult $userEmail $calendarOwner "Error" $_.Exception.Message @{ PreviousRights = "" }))
    }
}
Write-Progress -Activity "Removing calendar access" -Completed

Write-AdminSummary $results "REMOVE SUMMARY"
if ($results | Where-Object Status -eq "Removed") {
    Write-Host "`n📬 The calendar may still be listed in their Outlook but will stop showing events." -ForegroundColor Cyan
    Write-Host "   They can right-click it and choose Remove / Delete Calendar to clear it." -ForegroundColor Cyan
}

Export-AdminReport -Results $results -Folder (Split-Path $excelPath) -FileStem "CalendarRemove" `
    -Title "Shared Calendar Access Removed" -Columns @("Time", "User", "Target", "PreviousRights", "Status", "Message") `
    -Widths @(10, 32, 32, 16, 16, 64) | Out-Null
Complete-ExchangeAdmin
