# ────────────────────────────────────────────────────────────────
# Export the members of one or more distribution groups to a formatted workbook
#
#   pwsh ExportDLUsers.ps1                          → prompts for the group(s)
#   pwsh ExportDLUsers.ps1 -Group a@x.com,b@x.com   → no prompt
#
# Output: Results/DLMembers_<date>.xlsx with an Overview tab and one tab per group.
# Members are also offered as a ready-to-paste list for users_distro.xlsx.
# ────────────────────────────────────────────────────────────────
param([string[]]$Group)

Import-Module (Join-Path $PSScriptRoot ".." "Shared" "ExchangeAdmin.psm1") -Force -DisableNameChecking
Initialize-ExchangeAdmin

Write-Banner "Export distribution group members" "One tab per group, plus an overview"

if (-not $Group) {
    $answer = Read-Host "`n📨 Group email(s) or name(s), separated by commas"
    $Group = $answer -split "[,;]" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}
if (-not $Group) { Write-Host "ℹ️  No group entered. Nothing to do." -ForegroundColor Yellow; return }

Connect-ExchangeAdmin

$overview = [System.Collections.Generic.List[object]]::new()
$sheets   = [System.Collections.Generic.List[object]]::new()

foreach ($name in $Group) {
    Write-Step "Reading $name..."
    $dl = Get-DistributionGroup -Identity $name -ErrorAction SilentlyContinue
    if (-not $dl) {
        Write-Host "  ❌ Group not found" -ForegroundColor Red
        $overview.Add([PSCustomObject]@{ Group = $name; DisplayName = ""; Members = 0; Status = "GroupNotFound"; ManagedBy = "" })
        continue
    }

    $members = @(Get-DistributionGroupMember -Identity $dl.Identity -ResultSize Unlimited |
        Sort-Object DisplayName |
        ForEach-Object {
            [PSCustomObject]@{
                DisplayName = $_.DisplayName
                Email       = "$($_.PrimarySmtpAddress)"
                Type        = "$($_.RecipientTypeDetails)" -replace 'Mailbox$', '' -replace '^Mail', ''
                Department  = $_.Department
                Title       = $_.Title
            }
        })

    Write-Host "  ✅ $($dl.DisplayName): $($members.Count) member(s)" -ForegroundColor Green
    $members | Select-Object -First 15 | Format-Table DisplayName, Email, Type -AutoSize | Out-String | Write-Host
    if ($members.Count -gt 15) { Write-Host "  …and $($members.Count - 15) more (all in the workbook)" -ForegroundColor DarkGray }

    $overview.Add([PSCustomObject]@{
        Group       = "$($dl.PrimarySmtpAddress)"
        DisplayName = $dl.DisplayName
        Members     = $members.Count
        Status      = "Exported"
        ManagedBy   = ($dl.ManagedBy | Select-Object -First 3) -join ", "
    })
    $sheets.Add(@{ Group = $dl; Members = $members })
}

if (-not $sheets.Count) {
    Write-Host "`n❌ None of the groups were found. Nothing exported." -ForegroundColor Red
    Complete-ExchangeAdmin
    return
}

# ── Workbook ──
$outFolder = Join-Path $PSScriptRoot "Results"
New-Item -ItemType Directory -Path $outFolder -Force | Out-Null
$stem = if ($sheets.Count -eq 1) { ($sheets[0].Group.Alias -replace '[^\w\-]', '_') } else { "$($sheets.Count)Groups" }
$path = Join-Path $outFolder ("DLMembers_${stem}_" + (Get-Date -Format "yyyy-MM-dd_HHmmss") + ".xlsx")
$stamp = "Exported $(Get-Date -Format 'ddd d MMM yyyy, h:mm tt') by $((Get-ExchangeConnection).UserPrincipalName)"

$pkg = Open-ExcelPackage -Path $path -Create
Add-ReportSheet -Package $pkg -SheetName "Overview" -Title "Distribution Group Members" -Subtitle $stamp `
    -Rows $overview -Columns @("Group", "DisplayName", "Members", "Status", "ManagedBy") -Widths @(38, 34, 12, 16, 50) | Out-Null

$usedNames = @{ overview = $true }
foreach ($sheet in $sheets) {
    # Sheet names: max 31 chars, no []:*?/\ and unique
    $base = ($sheet.Group.DisplayName -replace '[\[\]:\*\?/\\]', '').Trim()
    if ($base.Length -gt 28) { $base = $base.Substring(0, 28) }
    $sheetName = $base; $n = 2
    while ($usedNames[$sheetName.ToLower()]) { $sheetName = "$base $n"; $n++ }
    $usedNames[$sheetName.ToLower()] = $true

    Add-ReportSheet -Package $pkg -SheetName $sheetName -Title $sheet.Group.DisplayName `
        -Subtitle "$($sheet.Group.PrimarySmtpAddress) · $($sheet.Members.Count) member(s) · $stamp" `
        -Rows $sheet.Members -Columns @("DisplayName", "Email", "Type", "Department", "Title") `
        -Widths @(30, 38, 18, 24, 30) -StatusColumn $null | Out-Null
}
Close-ExcelPackage $pkg

Write-Host "`n📊 Members exported:" -ForegroundColor Green
Write-Host "   $path" -ForegroundColor Cyan
Show-InFinder $path

# Handy for moving people between groups: copy the emails straight into users_distro.xlsx
$allEmails = $sheets.Members.Email | Where-Object { $_ } | Sort-Object -Unique
if ($allEmails -and (Read-YesNo "`n📋 Copy all $(@($allEmails).Count) member email(s) to the clipboard (paste into column A of users_distro.xlsx)?")) {
    ($allEmails -join [Environment]::NewLine) | Set-Clipboard
    Write-Host "✅ Copied." -ForegroundColor Green
}

Complete-ExchangeAdmin
