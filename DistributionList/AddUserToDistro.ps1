# ────────────────────────────────────────────────────────────────
# Add users (and external contacts) to distribution groups from users_distro.xlsx
#
# Replaces the three older add scripts:
#   - Internal users are added directly.
#   - Addresses that aren't in the directory can be created as mail contacts
#     first (you're asked), using DisplayName / FirstName / LastName if given.
#   - People already in a group are skipped, never re-added.
#
# Flow: read workbook → show plan → confirm → sign in → add → summary + report
# ────────────────────────────────────────────────────────────────

Import-Module (Join-Path $PSScriptRoot ".." "Shared" "ExchangeAdmin.psm1") -Force -DisableNameChecking
Initialize-ExchangeAdmin

$ExcelFile = "users_distro.xlsx"

Write-Banner "Add to distribution groups" "Source: $ExcelFile"

$excelPath = Find-AdminWorkbook -FileName $ExcelFile -Area "DistributionList" -ScriptRoot $PSScriptRoot
if (-not $excelPath) { return }
Write-Host "📄 $excelPath"
Write-UnsavedWarning $excelPath

# ── Build the task list from the sheet ──
$rows     = Import-AdminSheet -Path $excelPath -WorksheetName "Users"
$tasks    = [System.Collections.Generic.List[object]]::new()
$problems = [System.Collections.Generic.List[object]]::new()
$people   = @{}   # email → name info for contact creation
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
    $people[$email.ToLower()] = $row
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

if (-not (Confirm-AdminPlan -Tasks $tasks -Verb "ADD to distribution groups" -TargetLabel "Group" -Problems $problems)) {
    Write-Host "❌ Cancelled. No changes made." -ForegroundColor Red
    return
}

Connect-ExchangeAdmin
$results = [System.Collections.Generic.List[object]]::new()
$problems | ForEach-Object { $results.Add($_) }

# Admins can manage groups they don't own only with this switch (available to Org/Recipient Management)
$bypass = @{}
if ((Get-Command Add-DistributionGroupMember).Parameters.ContainsKey("BypassSecurityGroupManagerCheck")) {
    $bypass.BypassSecurityGroupManagerCheck = $true
}

# ── Resolve every group once and cache its members ──
Write-Step "Checking groups..."
$groupInfo = @{}
foreach ($name in ($tasks.Target | Sort-Object -Unique)) {
    $group = Get-DistributionGroup -Identity $name -ErrorAction SilentlyContinue
    if (-not $group) {
        Write-Host "  ❌ Not found: $name" -ForegroundColor Red
        $groupInfo[$name] = $null
        continue
    }
    $members = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    Get-DistributionGroupMember -Identity $group.Identity -ResultSize Unlimited -ErrorAction SilentlyContinue |
        ForEach-Object { if ($_.PrimarySmtpAddress) { [void]$members.Add("$($_.PrimarySmtpAddress)") } }
    $groupInfo[$name] = @{ Group = $group; Members = $members; Label = "$($group.DisplayName) <$($group.PrimarySmtpAddress)>" }
    Write-Host "  ✅ $($group.DisplayName) ($($members.Count) members)" -ForegroundColor Green
}

# ── Resolve every person once; offer to create contacts for unknown addresses ──
Write-Step "Checking people..."
$known   = @{}
$missing = @()
foreach ($email in ($tasks.User | Sort-Object -Unique)) {
    $recipient = Get-Recipient -Identity $email -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($recipient) { $known[$email.ToLower()] = $recipient } else { $missing += $email }
}
Write-Host "  ✅ $($known.Count) found in the directory" -ForegroundColor Green

if ($missing.Count) {
    Write-Host "  ⚠️  $($missing.Count) not in the directory (likely external):" -ForegroundColor Yellow
    $missing | ForEach-Object { Write-Host "     • $_" -ForegroundColor Yellow }
    if (Read-YesNo "  Create mail contacts for them so they can be added?" -DefaultYes) {
        foreach ($email in $missing) {
            $info    = $people[$email.ToLower()]
            $display = if ($info.DisplayName) { $info.DisplayName } elseif ($info.FirstName -or $info.LastName) { "$($info.FirstName) $($info.LastName)".Trim() } else { $email }
            $contactParams = @{
                Name                 = $display
                DisplayName          = $display
                ExternalEmailAddress = $email
                ErrorAction          = "Stop"
            }
            if ($info.FirstName) { $contactParams.FirstName = $info.FirstName }
            if ($info.LastName)  { $contactParams.LastName  = $info.LastName }
            try {
                try { $contact = New-MailContact @contactParams }
                catch {
                    # Name must be unique in the directory; fall back to "Name (email)"
                    if ($_.Exception.Message -notmatch "already exists|is already being used") { throw }
                    $contactParams.Name = "$display ($email)"
                    $contact = New-MailContact @contactParams
                }
                $known[$email.ToLower()] = $contact
                Write-Host "  📇 Contact created: $display <$email>" -ForegroundColor Cyan
                $results.Add((New-AdminResult $email "(mail contact)" "ContactCreated" "Created as '$display'"))
            } catch {
                Write-Host "  ❌ Couldn't create contact for $($email): $($_.Exception.Message)" -ForegroundColor Red
                $results.Add((New-AdminResult $email "(mail contact)" "CreateFailed" $_.Exception.Message))
            }
        }
        # New contacts take a moment to become usable as group members
        if ($results | Where-Object Status -eq "ContactCreated") { Start-Sleep -Seconds 5 }
    }
}

# ── Add ──
Write-Step "Adding members..."
$i = 0
foreach ($task in $tasks) {
    $i++
    Write-Progress -Activity "Adding to distribution groups" -Status "$($task.User) → $($task.Target)" -PercentComplete (100 * $i / $tasks.Count)
    $info = $groupInfo[$task.Target]

    if (-not $info) {
        $results.Add((New-AdminResult $task.User $task.Target "GroupNotFound" "No distribution group matches this name/email")); continue
    }
    $recipient = $known[$task.User.ToLower()]
    if (-not $recipient) {
        $results.Add((New-AdminResult $task.User $info.Label "UserNotFound" "Not in the directory and no contact was created")); continue
    }
    if ($info.Members.Contains("$($recipient.PrimarySmtpAddress)") -or $info.Members.Contains($task.User)) {
        Write-Host "  • $($task.User) already in $($info.Group.DisplayName)" -ForegroundColor DarkGray
        $results.Add((New-AdminResult $task.User $info.Label "AlreadyMember" "Already a member")); continue
    }

    $attempt = 0
    while ($true) {
        $attempt++
        try {
            Add-DistributionGroupMember -Identity $info.Group.Identity -Member "$($recipient.PrimarySmtpAddress)" @bypass -ErrorAction Stop
            [void]$info.Members.Add("$($recipient.PrimarySmtpAddress)")
            Write-Host "  ✅ $($task.User) → $($info.Group.DisplayName)" -ForegroundColor Green
            $results.Add((New-AdminResult $task.User $info.Label "Added" "Added to group"))
            break
        } catch {
            $msg = $_.Exception.Message
            if ($msg -match "already a member") {
                $results.Add((New-AdminResult $task.User $info.Label "AlreadyMember" "Already a member")); break
            }
            # A just-created contact may not be visible yet: wait and retry
            if ($attempt -lt 3 -and $msg -match "couldn't be found|could not be found|wasn't found") { Start-Sleep -Seconds 10; continue }
            Write-Host "  ❌ $($task.User) → $($info.Group.DisplayName): $msg" -ForegroundColor Red
            $results.Add((New-AdminResult $task.User $info.Label "Failed" $msg))
            break
        }
    }
}
Write-Progress -Activity "Adding to distribution groups" -Completed

Write-AdminSummary $results "ADD SUMMARY"
Export-AdminReport -Results $results -Folder (Split-Path $excelPath) -FileStem "DistroAdd" `
    -Title "Distribution Group Additions" -Columns @("Time", "User", "Target", "Status", "Message") -Widths @(10, 34, 48, 16, 60) | Out-Null
Complete-ExchangeAdmin
