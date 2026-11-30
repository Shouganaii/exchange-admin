# ────────────────────────────────────────────────────────────────
# Remove users from distribution groups listed in users_distro.xlsx
#
# Uses the same sheet as AddUserToDistro.ps1. Name columns are ignored.
# Flow: read workbook → show plan → type REMOVE → sign in → remove → summary + report
# ────────────────────────────────────────────────────────────────

Import-Module (Join-Path $PSScriptRoot ".." "Shared" "ExchangeAdmin.psm1") -Force -DisableNameChecking
Initialize-ExchangeAdmin

$ExcelFile = "users_distro.xlsx"

Write-Banner "Remove from distribution groups" "Source: $ExcelFile"

$excelPath = Find-AdminWorkbook -FileName $ExcelFile -Area "DistributionList" -ScriptRoot $PSScriptRoot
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
    $groups = @(Get-PrefixedValues $row "DistributionGroup")
    if (-not $groups.Count) {
        $problems.Add((New-AdminResult $email "" "NoTarget" "No distribution group on this row")); continue
    }
    foreach ($group in $groups) {
        $key = "$($email.ToLower())|$($group.ToLower())"
        if ($seen[$key]) { continue }
        $seen[$key] = $true
        $tasks.Add([PSCustomObject]@{ User = $email; Target = $group; Detail = $null })
    }
}

if (-not $tasks.Count) {
    Write-Host "`nℹ️  Nothing to do: no rows with both a valid email and a group." -ForegroundColor Yellow
    if ($problems.Count) { Write-AdminSummary $problems }
    return
}

if (-not (Confirm-AdminPlan -Tasks $tasks -Verb "REMOVE from distribution groups" -TargetLabel "Group" -Problems $problems -ConfirmWord "REMOVE")) {
    Write-Host "❌ Cancelled. No changes made." -ForegroundColor Red
    return
}

Connect-ExchangeAdmin
$results = [System.Collections.Generic.List[object]]::new()
$problems | ForEach-Object { $results.Add($_) }

$bypass = @{}
if ((Get-Command Remove-DistributionGroupMember).Parameters.ContainsKey("BypassSecurityGroupManagerCheck")) {
    $bypass.BypassSecurityGroupManagerCheck = $true
}

# Resolve each group once and cache its members (address → member identity)
Write-Step "Checking groups..."
$groupInfo = @{}
foreach ($name in ($tasks.Target | Sort-Object -Unique)) {
    $group = Get-DistributionGroup -Identity $name -ErrorAction SilentlyContinue
    if (-not $group) {
        Write-Host "  ❌ Not found: $name" -ForegroundColor Red
        $groupInfo[$name] = $null
        continue
    }
    $members = @{}
    Get-DistributionGroupMember -Identity $group.Identity -ResultSize Unlimited -ErrorAction SilentlyContinue |
        ForEach-Object { if ($_.PrimarySmtpAddress) { $members["$($_.PrimarySmtpAddress)".ToLower()] = $_ } }
    $groupInfo[$name] = @{ Group = $group; Members = $members; Label = "$($group.DisplayName) <$($group.PrimarySmtpAddress)>" }
    Write-Host "  ✅ $($group.DisplayName) ($($members.Count) members)" -ForegroundColor Green
}

Write-Step "Removing members..."
$i = 0
foreach ($task in $tasks) {
    $i++
    Write-Progress -Activity "Removing from distribution groups" -Status "$($task.User) ✕ $($task.Target)" -PercentComplete (100 * $i / $tasks.Count)
    $info = $groupInfo[$task.Target]
    if (-not $info) {
        $results.Add((New-AdminResult $task.User $task.Target "GroupNotFound" "No distribution group matches this name/email")); continue
    }

    # Match on primary address, or on any address of the person's recipient object
    $member = $info.Members[$task.User.ToLower()]
    if (-not $member) {
        $recipient = Get-Recipient -Identity $task.User -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($recipient) { $member = $info.Members["$($recipient.PrimarySmtpAddress)".ToLower()] }
    }
    if (-not $member) {
        Write-Host "  • $($task.User) isn't in $($info.Group.DisplayName)" -ForegroundColor DarkGray
        $results.Add((New-AdminResult $task.User $info.Label "NotMember" "Wasn't a member; nothing to remove")); continue
    }

    try {
        Remove-DistributionGroupMember -Identity $info.Group.Identity -Member "$($member.PrimarySmtpAddress)" -Confirm:$false @bypass -ErrorAction Stop
        Write-Host "  ✅ $($task.User) ✕ $($info.Group.DisplayName)" -ForegroundColor Green
        $results.Add((New-AdminResult $task.User $info.Label "Removed" "Removed from group"))
    } catch {
        Write-Host "  ❌ $($task.User) ✕ $($info.Group.DisplayName): $($_.Exception.Message)" -ForegroundColor Red
        $results.Add((New-AdminResult $task.User $info.Label "Failed" $_.Exception.Message))
    }
}
Write-Progress -Activity "Removing from distribution groups" -Completed

Write-AdminSummary $results "REMOVE SUMMARY"
Export-AdminReport -Results $results -Folder (Split-Path $excelPath) -FileStem "DistroRemove" `
    -Title "Distribution Group Removals" -Columns @("Time", "User", "Target", "Status", "Message") -Widths @(10, 34, 48, 16, 60) | Out-Null
Complete-ExchangeAdmin
