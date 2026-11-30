# ────────────────────────────────────────────────────────────────
# Build (or rebuild) users_distro.xlsx with the standard layout.
#
#   pwsh ResetDistroWorkbook.ps1               → clear every row (a backup is kept)
#   pwsh ResetDistroWorkbook.ps1 -KeepData     → refresh the layout, keep the rows
#   pwsh ResetDistroWorkbook.ps1 -KeepData -LoadGroups
#                                              → also pull every distribution group
#                                                from Exchange into the Groups tab
#                                                (powers the dropdowns)
#
# Users sheet (read by AddUserToDistro.ps1 / RemoveUserFromDistro.ps1):
#   UserEmail | DistributionGroup1-3 | DisplayName | FirstName | LastName | Check
#   Name columns are optional: they're only used when an address outside the
#   organization has to be created as a mail contact.
# ────────────────────────────────────────────────────────────────
param(
    [switch]$KeepData,
    [switch]$LoadGroups,
    [switch]$Force,       # skip the "are you sure" prompt
    [string]$WorkbookPath, # use this workbook instead of searching for it (the app passes it)
    [string]$ImportPath    # JSON rows to add (with -KeepData) or to start from (without); written by the app's Import
)

Import-Module (Join-Path $PSScriptRoot ".." "Shared" "ExchangeAdmin.psm1") -Force -DisableNameChecking
Initialize-ExchangeAdmin -NoExchange:(-not $LoadGroups)

$ExcelFile    = "users_distro.xlsx"
$SheetName    = "Users"
$TemplateRows = 200
$HeaderRow    = 3
$FirstRow     = $HeaderRow + 1
$LastRow      = $HeaderRow + $TemplateRows
$GroupCount   = 3

$Headers = @("UserEmail") + (1..$GroupCount | ForEach-Object { "DistributionGroup$_" }) + @("DisplayName", "FirstName", "LastName", "Check")
# A email · B-D groups · E-G optional names · H check · I spacer · J-M help panel
$Widths  = @(34, 32, 32, 32, 24, 15, 15, 15, 3, 16, 30, 30, 30)

Write-Banner "Distribution list workbook" $(if ($KeepData) { "Refresh layout, keep rows" } else { "Reset: clear all rows" })

$filePath = if ($WorkbookPath) { $WorkbookPath } else { Find-AdminWorkbook -FileName $ExcelFile -Area "DistributionList" -ScriptRoot $PSScriptRoot 3>$null 6>$null }
if (-not $filePath) {
    $filePath = Join-Path $PSScriptRoot $ExcelFile
    Write-Host "ℹ️  Creating a new workbook: $filePath" -ForegroundColor Yellow
} else {
    Write-Host "📄 Workbook: $filePath"
}

# ── Gather what to carry over ──
$keptRows = @()
$groups   = @()
if (Test-Path $filePath) {
    if ($KeepData) {
        $keptRows = Import-AdminSheet -Path $filePath -WorksheetName $SheetName
        Write-Host "📋 Keeping $($keptRows.Count) row(s)."
    } elseif (-not $Force) {
        $count = @(Import-AdminSheet -Path $filePath -WorksheetName $SheetName).Count
        if ($count -and -not (Read-YesNo "⚠️  This clears $count row(s) (a backup is saved first). Continue?")) {
            Write-Host "❌ Cancelled. Nothing changed." -ForegroundColor Red
            return
        }
    }
    $groups = Read-LookupSheet $filePath "Groups"
}

if ($ImportPath) {
    $imported = @(Get-Content -Raw -LiteralPath $ImportPath -Encoding utf8 | ConvertFrom-Json)
    Write-Host "📥 Importing $($imported.Count) row(s)."
    $keptRows = @($keptRows) + $imported
}
# Room for every row, plus space to add more by hand
$LastRow = $HeaderRow + [Math]::Max($TemplateRows, @($keptRows).Count + 50)

if ($LoadGroups) {
    Connect-ExchangeAdmin
    Write-Step "Loading distribution groups from Exchange..."
    $groups = Get-DistributionGroup -ResultSize Unlimited |
        Sort-Object DisplayName |
        ForEach-Object {
            [PSCustomObject]@{
                GroupEmail  = "$($_.PrimarySmtpAddress)"
                DisplayName = $_.DisplayName
                Type        = "$($_.RecipientTypeDetails)" -replace 'MailUniversal', '' -replace 'Group$', ''
                ManagedBy   = ($_.ManagedBy | Select-Object -First 2) -join ", "
            }
        }
    Write-Host "✅ $($groups.Count) group(s) loaded." -ForegroundColor Green
}

if (Test-Path $filePath) {
    Assert-WorkbookClosed $filePath
    $backup = Backup-Workbook $filePath
    Write-Host "🗂  Backup saved: $backup" -ForegroundColor DarkGray
}

# Build into a temp file first so a failure never leaves a half-written workbook
$tempPath = Join-Path ([IO.Path]::GetTempPath()) ("distro_" + [guid]::NewGuid() + ".xlsx")
$pkg = Open-ExcelPackage -Path $tempPath -Create

# ════════════════════════════════════════════════════════════════
# Users sheet
# ════════════════════════════════════════════════════════════════
$ws = Add-Worksheet -ExcelPackage $pkg -WorksheetName $SheetName
Initialize-Sheet $ws $Palette.Navy
Set-ColumnWidths $ws $Widths
Add-SheetBanner $ws "A1:M1" "📧  Distribution List Changes" `
    "One person per row → pick up to $GroupCount groups → save → run Add or Remove from the Exchange Admin menu. Grey columns are optional."
$ws.View.FreezePanes($FirstRow, 2)

for ($i = 0; $i -lt $Headers.Count; $i++) { $ws.Cells[$HeaderRow, ($i + 1)].Value = $Headers[$i] }
Set-HeaderStyle $ws.Cells["A${HeaderRow}:D${HeaderRow}"] $Palette.Navy
Set-HeaderStyle $ws.Cells["E${HeaderRow}:G${HeaderRow}"] $Palette.Slate
Set-HeaderStyle $ws.Cells["H${HeaderRow}"] $Palette.Gold
$ws.Cells["H${HeaderRow}"].Style.HorizontalAlignment = "Center"
$ws.Row($HeaderRow).Height = 24

# Header tooltips
$tips = @{
    A = "Email of the person to add/remove. Internal users, or external addresses (they become mail contacts on Add)."
    B = "Group email, alias or name. Dropdown lists the Groups tab; you can also type any group."
    E = "Optional: only used when an external address is created as a mail contact."
    H = "Automatic check: ✓ Ready, ✗ bad email, ⚠ no group, ⚠ duplicate row."
}
foreach ($col in $tips.Keys) {
    $ws.Cells["$col$HeaderRow"].AddComment($tips[$col], "Exchange Admin") | Out-Null
}

$data = $ws.Cells["A${FirstRow}:H${LastRow}"]
Set-Border $data
$data.Style.VerticalAlignment = "Center"
for ($r = $FirstRow; $r -le $LastRow; $r++) { $ws.Row($r).Height = 26 }
Add-RowBanding $ws "A${FirstRow}:G${LastRow}"
Set-FontColor $ws.Cells["E${FirstRow}:G${LastRow}"] $Palette.TextGray

# Check column: per-cell formulas (a range formula becomes a shared formula, which Excel flags as corrupt)
for ($r = $FirstRow; $r -le $LastRow; $r++) {
    $ws.Cells["H$r"].Formula = (
        "IF(`$A$r=`"`",`"`"," +
        "IF(ISERROR(FIND(`"@`",`$A$r)),`"✗ Bad email`"," +
        "IF(COUNTIF(`$B${r}:`$D${r},`"?*`")=0,`"⚠ No group`"," +
        "IF(COUNTIF(`$A`$${FirstRow}:`$A`$${LastRow},`$A$r)>1,`"⚠ Duplicate`",`"✓ Ready`"))))")
}
$check = $ws.Cells["H${FirstRow}:H${LastRow}"]
$check.Style.HorizontalAlignment = "Center"
$check.Style.Font.Bold = $true
Add-ExpressionFormat $ws "H${FirstRow}:H${LastRow}" "LEFT(`$H$FirstRow,1)=`"✓`"" $Palette.Green $Palette.GreenText
Add-ExpressionFormat $ws "H${FirstRow}:H${LastRow}" "LEFT(`$H$FirstRow,1)=`"⚠`"" $Palette.Amber $Palette.AmberText
Add-ExpressionFormat $ws "H${FirstRow}:H${LastRow}" "LEFT(`$H$FirstRow,1)=`"✗`"" $Palette.Red $Palette.RedText
# Flag duplicate emails in column A too
Add-ExpressionFormat $ws "A${FirstRow}:A${LastRow}" "AND(`$A$FirstRow<>`"`",COUNTIF(`$A`$${FirstRow}:`$A`$${LastRow},`$A$FirstRow)>1)" $Palette.Amber $Palette.AmberText

# Group dropdowns from the Groups tab; the error alert is off so any group can still be typed
$dropdown = @{
    Worksheet         = $ws
    Range             = "B${FirstRow}:D${LastRow}"
    ValidationType    = "List"
    Formula           = "Groups!`$A`$2:`$A`$2000"
    ShowErrorMessage  = $false
    ShowPromptMessage = $true
    PromptTitle       = "Distribution group"
    PromptBody        = "Pick from the list or type a group's email/name."
}
Add-ExcelDataValidationRule @dropdown

# Carry over rows
$r = $FirstRow
foreach ($row in $keptRows) {
    if ($r -gt $LastRow) { Write-Host "⚠️  More than $TemplateRows rows; the rest were not kept." -ForegroundColor Yellow; break }
    $ws.Cells["A$r"].Value = $row.UserEmail
    $groupValues = @(Get-PrefixedValues $row "DistributionGroup")
    for ($g = 0; $g -lt [Math]::Min($GroupCount, $groupValues.Count); $g++) { $ws.Cells[$r, (2 + $g)].Value = $groupValues[$g] }
    if ($groupValues.Count -gt $GroupCount) { Write-Host "⚠️  $($row.UserEmail) had $($groupValues.Count) groups; only $GroupCount fit." -ForegroundColor Yellow }
    $ws.Cells["E$r"].Value = $row.DisplayName
    $ws.Cells["F$r"].Value = $row.FirstName
    $ws.Cells["G$r"].Value = $row.LastName
    $r++
}

# ── Help panel (J:M) ──
$p = $HeaderRow
$p = Add-PanelSection $ws $p "J" "M" "HOW TO USE" @(
    @("1. Fill rows",  "Enter each person's email and up to $GroupCount groups. Use the dropdown or type a group's email."),
    @("2. Check",      "Column H should read ✓ Ready. Fix anything amber or red first."),
    @("3. Save",       "Press ⌘S. The scripts read the saved file, not what's on screen."),
    @("4. Run",        "Double-click Exchange Admin.command and choose Add or Remove. You'll see the full plan before anything changes."),
    @("5. Review",     "A colour-coded results workbook opens from the Results folder when the run finishes.")
)
$p = Add-PanelSection $ws $p "J" "M" "WHAT EACH ACTION DOES" @(
    @("Add",       "Adds each user to each listed group. Skips people already in the group. External addresses that aren't in the directory can be created as mail contacts (you're asked first).", $Palette.Green, $Palette.GreenText),
    @("Remove",    "Removes each user from each listed group. You must type REMOVE to confirm. Name columns are ignored.", $Palette.Red, $Palette.RedText),
    @("Export",    "Lists every member of one or more groups into a formatted workbook.", $Palette.Blue, $Palette.BlueText),
    @("Reset",     "Clears all rows (a backup goes to the Backups folder) or refreshes the layout while keeping rows.", $Palette.Gray, $Palette.GrayText)
) -LabelHex $Palette.Navy
$p = Add-PanelSection $ws $p "J" "M" "CHECK COLUMN" @(
    @("✓ Ready",     "Row will be processed.", $Palette.Green, $Palette.GreenText),
    @("⚠ No group",  "Email entered but no group in B-D.", $Palette.Amber, $Palette.AmberText),
    @("⚠ Duplicate", "Same email appears on more than one row.", $Palette.Amber, $Palette.AmberText),
    @("✗ Bad email", "Not an email address; this row is skipped.", $Palette.Red, $Palette.RedText)
) -HeaderHex $Palette.Gold
$p = Add-PanelSection $ws $p "J" "M" "TIPS" @(
    @("Dropdowns", "Menu → 'Refresh group dropdown' fills the Groups tab with every distribution group in Exchange."),
    @("Bulk",      "Paste a column of emails into A, then fill B down (select B, ⌘D) to put everyone in the same group."),
    @("Names",     "DisplayName / FirstName / LastName only matter for new external contacts. If blank, the email is used as the name."),
    @("Start over","Menu → 'Reset distro workbook'. The old copy is kept in DistributionList/Backups.")
) -HeaderHex $Palette.Slate

# ════════════════════════════════════════════════════════════════
# Groups sheet (dropdown source)
# ════════════════════════════════════════════════════════════════
$groupNote = if ($groups.Count) {
    "$($groups.Count) group(s). Column A feeds the dropdowns on the Users tab. Refresh from the Exchange Admin menu → 'Refresh group dropdown'. You can also add rows by hand."
} else {
    "Empty. Run the Exchange Admin menu → 'Refresh group dropdown' to load every distribution group, or type group emails in column A yourself."
}
Add-LookupSheet -Package $pkg -Name "Groups" -Headers @("GroupEmail", "DisplayName", "Type", "ManagedBy") `
    -Rows $groups -Note $groupNote -Widths @(38, 36, 14, 40) | Out-Null

$pkg.Workbook.View.ActiveTab = 0
$pkg.Workbook.Properties.Title = "Distribution List Changes"
Close-ExcelPackage $pkg

Move-Item -LiteralPath $tempPath -Destination $filePath -Force

Write-Host "`n✅ Workbook ready: $filePath" -ForegroundColor Green
Write-Host "   Rows kept: $($keptRows.Count) · Groups in dropdown: $($groups.Count)" -ForegroundColor Green
Complete-ExchangeAdmin
