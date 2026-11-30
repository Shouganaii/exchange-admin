# ────────────────────────────────────────────────────────────────
# Build (or rebuild) users_calendar.xlsx with the standard layout.
#
#   pwsh ResetCalendarWorkbook.ps1             → clear every row (a backup is kept)
#   pwsh ResetCalendarWorkbook.ps1 -KeepData   → refresh the layout, keep the rows
#   pwsh ResetCalendarWorkbook.ps1 -KeepData -LoadCalendars
#                                              → also pull shared / room / equipment
#                                                mailboxes into the Calendars tab
#                                                (powers the dropdowns)
#
# Users sheet (read by AddUserToSharedCalendar.ps1 / RemoveUserFromSharedCalendar.ps1):
#   UserEmail | Calendar1 | Calendar2 | AccessRights | WhatThisAllows | SetAllRights
#   ...followed by an Access Rights Key panel on the right (ignored by the scripts).
#
#   - SetAllRights (F4): dropdown. Every AccessRights cell follows it until you
#     pick a different value for that user, so one change updates all users.
#   - AccessRights: dropdown per user, color-coded by tier. Picking a value
#     overrides SetAllRights for that row.
#   - WhatThisAllows: plain-English meaning of the row's AccessRights.
#
# AccessRightsGuide sheet: full description of every permission level.
# ────────────────────────────────────────────────────────────────
param(
    [switch]$KeepData,
    [switch]$LoadCalendars,
    [switch]$Force,       # skip the "are you sure" prompt
    [string]$WorkbookPath # use this workbook instead of searching for it (the app passes it)
)

Import-Module (Join-Path $PSScriptRoot ".." "Shared" "ExchangeAdmin.psm1") -Force -DisableNameChecking
Initialize-ExchangeAdmin -NoExchange:(-not $LoadCalendars)

$ExcelFile           = "users_calendar.xlsx"
$SheetName           = "Users"
$DefaultAccessRights = "Editor"   # Initial value of SetAllRights
$TemplateRows        = 200
$HeaderRow           = 3
$FirstRow            = $HeaderRow + 1
$LastRow             = $HeaderRow + $TemplateRows
$SetCell             = "F$FirstRow"

# Tiers: label, cell fill, accent (text) color
$Tiers = [ordered]@{
    Manage     = @{ Label = "Manage: full edit";          Fill = "E2EFDA"; Accent = "375623" }
    Contribute = @{ Label = "Contribute: add events";     Fill = "DDEBF7"; Accent = "1F4E79" }
    View       = @{ Label = "View only: no changes";      Fill = "EDE7F6"; Accent = "4A3B7A" }
    Restricted = @{ Label = "Restricted: no access";      Fill = "FCE4D6"; Accent = "843C0C" }
}

# Name, Tier, Sees, Add events, Edit / delete, What it allows (full), Typical assignment
$AccessRightsGuide = @(
    @("Editor",           "Manage",     "Full details",               "Yes", "Any event, incl. others'",   "View full details. Create, edit and delete ANY event, including other people's.",                 "Team members who manage the calendar"),
    @("PublishingEditor", "Manage",     "Full details",               "Yes", "Any event + sub-calendars",  "Same as Editor, plus can create sub-calendars (subfolders).",                                    "Calendar admins"),
    @("Owner",            "Manage",     "Full details",               "Yes", "Everything + who has access","Full control: all Editor rights plus managing who has access.",                                 "Calendar owners / delegates only"),
    @("Author",           "Contribute", "Full details",               "Yes", "Only their own events",      "View full details. Create events, and edit or delete only the events they created.",           "Contributors who post their own events"),
    @("NonEditingAuthor", "Contribute", "Full details",               "Yes", "Delete own, edit none",      "View full details. Create events and delete their own, but cannot edit any event.",            "Contributors whose posts shouldn't change"),
    @("PublishingAuthor", "Contribute", "Full details",               "Yes", "Own events + sub-calendars", "Same as Author, plus can create sub-calendars (subfolders).",                                    "Contributors who organize sub-calendars"),
    @("Contributor",      "Contribute", "Nothing",                    "Yes", "No",                         "Can create events but cannot see anything on the calendar.",                                    "Submit-only access (rare)"),
    @("Reviewer",         "View",       "Full details",               "No",  "No",                         "View full details of every event (subject, location, notes). Cannot add or change anything.", "Read-only staff who need the details"),
    @("LimitedDetails",   "View",       "Free/busy, subject, location","No", "No",                         "See free/busy time plus each event's subject and location. Cannot open notes or make changes.","Need to know what's booked, not the notes"),
    @("AvailabilityOnly", "View",       "Free/busy only",             "No",  "No",                         "See free/busy time only. No subjects, locations or details.",                                   "Scheduling visibility, no event info"),
    @("None",             "Restricted", "Nothing (calendar hidden)",  "No",  "No",                         "No access. The calendar is hidden from this user.",                                             "Block access without deleting the entry")
)
$AccessRightsList = $AccessRightsGuide | ForEach-Object { $_[0] }

$QuickPicks = @(
    @("Manages the calendar",            "Editor"),
    @("Adds only their own events",      "Author"),
    @("Reads everything",                "Reviewer"),
    @("Sees subject & location only",    "LimitedDetails"),
    @("Sees busy/free times only",       "AvailabilityOnly"),
    @("Avoid unless intended",           "Owner, Contributor")
)

$Headers = @("UserEmail", "Calendar1", "Calendar2", "AccessRights", "WhatThisAllows", "SetAllRights")

Write-Banner "Shared calendar workbook" $(if ($KeepData) { "Refresh layout, keep rows" } else { "Reset: clear all rows" })

$filePath = if ($WorkbookPath) { $WorkbookPath } else { Find-AdminWorkbook -FileName $ExcelFile -Area "SharedCalendar" -ScriptRoot $PSScriptRoot 6>$null }
if (-not $filePath) {
    $filePath = Join-Path $PSScriptRoot $ExcelFile
    Write-Host "ℹ️  Creating a new workbook: $filePath" -ForegroundColor Yellow
} else {
    Write-Host "📄 Workbook: $filePath"
}

# ── Gather what to carry over ──
$keptRows   = @()
$calendars  = @()
$setAllKept = $null
if (Test-Path $filePath) {
    if ($KeepData) {
        $keptRows   = Import-AdminSheet -Path $filePath -WorksheetName $SheetName
        $setAllKept = Get-AdminSheetCell -Path $filePath -WorksheetName $SheetName -Header "SetAllRights"
        Write-Host "📋 Keeping $($keptRows.Count) row(s)."
    } elseif (-not $Force) {
        $count = @(Import-AdminSheet -Path $filePath -WorksheetName $SheetName).Count
        if ($count -and -not (Read-YesNo "⚠️  This clears $count row(s) (a backup is saved first). Continue?")) {
            Write-Host "❌ Cancelled. Nothing changed." -ForegroundColor Red
            return
        }
    }
    $calendars = Read-LookupSheet $filePath "Calendars"
}
$setAll = if ($AccessRightsList -contains $setAllKept) { $setAllKept } else { $DefaultAccessRights }

if ($LoadCalendars) {
    Connect-ExchangeAdmin
    Write-Step "Loading shared, room and equipment mailboxes from Exchange..."
    $calendars = Get-EXOMailbox -RecipientTypeDetails SharedMailbox, RoomMailbox, EquipmentMailbox -ResultSize Unlimited |
        Sort-Object DisplayName |
        ForEach-Object {
            [PSCustomObject]@{
                CalendarEmail = "$($_.PrimarySmtpAddress)"
                DisplayName   = $_.DisplayName
                Type          = "$($_.RecipientTypeDetails)" -replace 'Mailbox$', ''
            }
        }
    Write-Host "✅ $($calendars.Count) calendar mailbox(es) loaded." -ForegroundColor Green
}

if (Test-Path $filePath) {
    Assert-WorkbookClosed $filePath
    $backup = Backup-Workbook $filePath
    Write-Host "🗂  Backup saved: $backup" -ForegroundColor DarkGray
}

$tempPath = Join-Path ([IO.Path]::GetTempPath()) ("calendar_" + [guid]::NewGuid() + ".xlsx")
$pkg = Open-ExcelPackage -Path $tempPath -Create

# ════════════════════════════════════════════════════════════════
# Users sheet
# ════════════════════════════════════════════════════════════════
$ws = Add-Worksheet -ExcelPackage $pkg -WorksheetName $SheetName
Initialize-Sheet $ws $Palette.Navy
# A-F data, G spacer, H-L key
Set-ColumnWidths $ws @(32, 30, 30, 20, 58, 18, 3, 19, 25, 11, 26, 38)
Add-SheetBanner $ws "A1:L1" "📅  Shared Calendar Access" `
    "One person per row → enter the calendar(s) → pick access in column D (or set everyone at once in F$FirstRow) → save → run from the Exchange Admin menu."
$ws.View.FreezePanes($FirstRow, 2)

for ($i = 0; $i -lt $Headers.Count; $i++) { $ws.Cells[$HeaderRow, ($i + 1)].Value = $Headers[$i] }
Set-HeaderStyle $ws.Cells["A${HeaderRow}:E${HeaderRow}"] $Palette.Navy
Set-HeaderStyle $ws.Cells["F${HeaderRow}"] $Palette.Gold
$ws.Cells["D${HeaderRow}:F${HeaderRow}"].Style.HorizontalAlignment = "Center"
$ws.Row($HeaderRow).Height = 24

$tips = @{
    A = "Email of the person getting (or losing) access."
    B = "Email of the mailbox that owns the calendar (shared, room or a person). Dropdown lists the Calendars tab; you can also type any address."
    D = "Follows SetAllRights unless you pick a value here for this person."
    F = "Change this one cell to set the access level for everyone at once."
}
foreach ($col in $tips.Keys) { $ws.Cells["$col$HeaderRow"].AddComment($tips[$col], "Exchange Admin") | Out-Null }

# Data entry area
$data = $ws.Cells["A${FirstRow}:E${LastRow}"]
Set-Border $data
$data.Style.VerticalAlignment = "Center"
for ($r = $FirstRow; $r -le $LastRow; $r++) { $ws.Row($r).Height = 22 }
Add-RowBanding $ws "A${FirstRow}:C${LastRow}"
Add-RowBanding $ws "E${FirstRow}:E${LastRow}"
$ws.Cells["D${FirstRow}:D${LastRow}"].Style.HorizontalAlignment = "Center"
$ws.Cells["D${FirstRow}:D${LastRow}"].Style.Font.Bold = $true
Add-ExpressionFormat $ws "A${FirstRow}:A${LastRow}" "AND(`$A$FirstRow<>`"`",COUNTIFS(`$A`$${FirstRow}:`$A`$${LastRow},`$A$FirstRow,`$B`$${FirstRow}:`$B`$${LastRow},`$B$FirstRow)>1)" $Palette.Amber $Palette.AmberText
Add-ExpressionFormat $ws "B${FirstRow}:B${LastRow}" "AND(`$A$FirstRow<>`"`",`$B$FirstRow=`"`",`$C$FirstRow=`"`")" $Palette.Red

# SetAllRights control
$set = $ws.Cells[$SetCell]
$set.Value = $setAll
Set-Fill $set $Palette.GoldLight
$set.Style.Font.Bold = $true
$set.Style.Font.Size = 13
$set.Style.HorizontalAlignment = "Center"
$set.Style.VerticalAlignment = "Center"
Set-Border $set $Palette.Gold "Medium"
$ws.Cells["F$($FirstRow + 1)"].Value = "▲ Change to update every user"
$ws.Cells["F$($FirstRow + 2)"].Value = "Override any row in column D"
$hint = $ws.Cells["F$($FirstRow + 1):F$($FirstRow + 2)"]
$hint.Style.Font.Italic = $true
$hint.Style.Font.Size = 9
Set-FontColor $hint $Palette.TextGray
$hint.Style.HorizontalAlignment = "Center"

$setAllRule = @{
    Worksheet         = $ws
    Range             = $SetCell
    ValidationType    = "List"
    ValueSet          = $AccessRightsList
    ShowErrorMessage  = $true
    ErrorStyle        = "stop"
    ErrorTitle        = "Invalid access right"
    ErrorBody         = "Pick a value from the dropdown."
    ShowPromptMessage = $true
    PromptTitle       = "Set rights for all users"
    PromptBody        = "Every AccessRights cell that you haven't changed by hand follows this value."
}
Add-ExcelDataValidationRule @setAllRule

# AccessRights: follows the control by formula; picking from the dropdown overrides that row.
# Formulas are set cell by cell: a range assignment makes EPPlus write a shared
# formula, which Excel removes as corrupt ("Removed Records: Shared formula").
$setRef = '$F$' + $FirstRow
for ($r = $FirstRow; $r -le $LastRow; $r++) { $ws.Cells["D$r"].Formula = $setRef }

$perUser = @{
    Worksheet         = $ws
    Range             = "D${FirstRow}:D${LastRow}"
    ValidationType    = "List"
    ValueSet          = $AccessRightsList
    ShowErrorMessage  = $true
    ErrorStyle        = "stop"
    ErrorTitle        = "Invalid access right"
    ErrorBody         = "Pick a value from the dropdown. See the Access Rights Key on the right."
    ShowPromptMessage = $true
    PromptTitle       = "Calendar access for this user"
    PromptBody        = "Follows SetAllRights ($SetCell). Pick a value here to override for this user only."
}
Add-ExcelDataValidationRule @perUser

# Calendar dropdowns from the Calendars tab; the error alert is off so any address can be typed
$calendarRule = @{
    Worksheet         = $ws
    Range             = "B${FirstRow}:C${LastRow}"
    ValidationType    = "List"
    Formula           = "Calendars!`$A`$2:`$A`$2000"
    ShowErrorMessage  = $false
    ShowPromptMessage = $true
    PromptTitle       = "Calendar mailbox"
    PromptBody        = "Pick from the list or type the calendar owner's email."
}
Add-ExcelDataValidationRule @calendarRule

# Gray AccessRights on rows without an email yet; tier colors once filled
Add-ExpressionFormat $ws "D${FirstRow}:D${LastRow}" "`$A$FirstRow=`"`"" -TextHex "A6A6A6"
foreach ($tierName in $Tiers.Keys) {
    $names = $AccessRightsGuide | Where-Object { $_[1] -eq $tierName } | ForEach-Object { $_[0] }
    $rowTest = ($names | ForEach-Object { "`$D$FirstRow=`"$_`"" }) -join ","
    $setTest = ($names | ForEach-Object { "$setRef=`"$_`"" }) -join ","
    Add-ExpressionFormat $ws "D${FirstRow}:D${LastRow}" "AND(`$A$FirstRow<>`"`",OR($rowTest))" $Tiers[$tierName].Fill $Tiers[$tierName].Accent
    Add-ExpressionFormat $ws $SetCell "OR($setTest)" $Tiers[$tierName].Fill $Tiers[$tierName].Accent
}

# WhatThisAllows: plain-English meaning of the row's rights (only once an email is entered)
$guideRange = "AccessRightsGuide!`$A`$2:`$C`$$($AccessRightsGuide.Count + 1)"
for ($r = $FirstRow; $r -le $LastRow; $r++) {
    $ws.Cells["E$r"].Formula = "IF(`$A$r=`"`",`"`",IFERROR(VLOOKUP(`$D$r,$guideRange,3,FALSE),`"`"))"
}
$what = $ws.Cells["E${FirstRow}:E${LastRow}"]
$what.Style.Font.Italic = $true
$what.Style.Font.Size = 9
$what.Style.WrapText = $true
Set-FontColor $what $Palette.TextGray

# Carry over rows: a row keeps its own rights only if it differed from SetAllRights
$r = $FirstRow
foreach ($row in $keptRows) {
    if ($r -gt $LastRow) { Write-Host "⚠️  More than $TemplateRows rows; the rest were not kept." -ForegroundColor Yellow; break }
    $ws.Cells["A$r"].Value = $row.UserEmail
    $cals = @(Get-PrefixedValues $row "Calendar")
    if ($cals.Count -gt 0) { $ws.Cells["B$r"].Value = $cals[0] }
    if ($cals.Count -gt 1) { $ws.Cells["C$r"].Value = $cals[1] }
    $rights = "$($row.AccessRights)".Trim()
    if ($rights -and $rights -ne $setAll -and $AccessRightsList -contains $rights) { $ws.Cells["D$r"].Value = $rights }
    $r++
}

# ── Access Rights Key panel (H:L) ──
$ws.Cells["H$HeaderRow"].Value = "ACCESS RIGHTS KEY"
$ws.Cells["H${HeaderRow}:L${HeaderRow}"].Merge = $true
Set-HeaderStyle $ws.Cells["H${HeaderRow}:L${HeaderRow}"] $Palette.Navy
$ws.Cells["H$HeaderRow"].Style.HorizontalAlignment = "Center"

$k = $FirstRow
$keyHeaders = @("Access level", "Sees on calendar", "Add events", "Edit / delete", "Typical assignment")
for ($i = 0; $i -lt $keyHeaders.Count; $i++) { $ws.Cells[$k, (8 + $i)].Value = $keyHeaders[$i] }
$keyHead = $ws.Cells["H${k}:L${k}"]
Set-Fill $keyHead $Palette.NavySoft
$keyHead.Style.Font.Bold = $true
$keyHead.Style.Font.Size = 10
Set-FontColor $keyHead $Palette.Navy
Set-Border $keyHead "B4C6E7"
$k++

$prevTier = $null
foreach ($entry in $AccessRightsGuide) {
    $tier = $Tiers[$entry[1]]
    $ws.Cells[$k, 8].Value  = if ($entry[0] -eq $DefaultAccessRights) { "$($entry[0])  ★" } else { $entry[0] }
    $ws.Cells[$k, 9].Value  = $entry[2]
    $ws.Cells[$k, 10].Value = if ($entry[3] -eq "Yes") { "✓ Yes" } else { "✗ No" }
    $ws.Cells[$k, 11].Value = $entry[4]
    $ws.Cells[$k, 12].Value = $entry[6]

    $line = $ws.Cells["H${k}:L${k}"]
    Set-Fill $line $tier.Fill
    Set-Border $line "FFFFFF"
    $line.Style.VerticalAlignment = "Center"
    $line.Style.Font.Size = 9
    $ws.Cells[$k, 8].Style.Font.Bold = $true
    Set-FontColor $ws.Cells[$k, 8] $tier.Accent
    $ws.Cells[$k, 10].Style.HorizontalAlignment = "Center"
    Set-FontColor $ws.Cells[$k, 10] $(if ($entry[3] -eq "Yes") { "375623" } else { "C00000" })

    # Thicker line between tiers
    if ($prevTier -and $prevTier -ne $entry[1]) {
        $line.Style.Border.Top.Style = "Medium"
        $line.Style.Border.Top.Color.SetColor([System.Drawing.Color]::White)
    }
    $prevTier = $entry[1]
    $k++
}

$k = Add-PanelSection $ws ($k + 1) "H" "L" "COLOR KEY" @(
    $Tiers.Keys | ForEach-Object { , @($_, $Tiers[$_].Label, $Tiers[$_].Fill, $Tiers[$_].Accent) }
    , @("★", "Default (SetAllRights starts here)")
)
$k = Add-PanelSection $ws $k "H" "L" "QUICK PICKS" @(
    $QuickPicks | ForEach-Object {
        if ($_[0] -like "Avoid*") { , @("→ $($_[1])", $_[0], $Palette.GoldLight, "C00000") }
        else { , @("→ $($_[1])", $_[0], $Palette.GoldLight, $Palette.Navy) }
    }
) -HeaderHex $Palette.Gold
$k = Add-PanelSection $ws $k "H" "L" "HOW TO USE" @(
    @("Add access",    "Fill UserEmail, Calendar1/2 and AccessRights, save (⌘S), then menu → Grant calendar access. You'll see the plan first.", $Tiers.Manage.Fill, $Tiers.Manage.Accent),
    @("Remove access", "Fill UserEmail and Calendar1/2 (AccessRights is ignored), save, then menu → Remove calendar access. Type REMOVE to confirm.", $Tiers.Restricted.Fill, $Tiers.Restricted.Accent),
    @("Dropdowns",     "Menu → 'Refresh calendar dropdown' lists every shared, room and equipment mailbox on the Calendars tab."),
    @("Start over",    "Menu → 'Reset calendar workbook' clears every row. A backup goes to SharedCalendar/Backups.")
)

# ════════════════════════════════════════════════════════════════
# AccessRightsGuide sheet (full descriptions; WhatThisAllows reads column C)
# ════════════════════════════════════════════════════════════════
$guide = Add-Worksheet -ExcelPackage $pkg -WorksheetName "AccessRightsGuide"
Initialize-Sheet $guide $Palette.Gold
$guideHeaders = @("AccessRights", "Tier", "What it allows", "Typical assignment")
for ($i = 0; $i -lt $guideHeaders.Count; $i++) { $guide.Cells[1, ($i + 1)].Value = $guideHeaders[$i] }
Set-HeaderStyle $guide.Cells["A1:D1"]
$guide.Row(1).Height = 24

for ($i = 0; $i -lt $AccessRightsGuide.Count; $i++) {
    $entry = $AccessRightsGuide[$i]
    $gr = $i + 2
    $tier = $Tiers[$entry[1]]
    $guide.Cells[$gr, 1].Value = $entry[0]
    $guide.Cells[$gr, 2].Value = $entry[1]
    $guide.Cells[$gr, 3].Value = $entry[5]
    $guide.Cells[$gr, 4].Value = $entry[6]
    $line = $guide.Cells["A${gr}:D${gr}"]
    Set-Fill $line $tier.Fill
    Set-Border $line "FFFFFF"
    $line.Style.WrapText = $true
    $line.Style.VerticalAlignment = "Center"
    $guide.Cells["A${gr}:B${gr}"].Style.Font.Bold = $true
    Set-FontColor $guide.Cells["A${gr}:B${gr}"] $tier.Accent
    $guide.Row($gr).Height = 32
}
Set-ColumnWidths $guide @(20, 13, 78, 40)
$guide.View.FreezePanes(2, 1)

$noteRow = $AccessRightsGuide.Count + 3
$guide.Cells["A$noteRow"].Value = "Tip: set SetAllRights (Users!$SetCell) for everyone, then pick a different AccessRights value on any row that needs something else. To put a row back on the default, type =$setRef in its AccessRights cell."
$guide.Cells["A${noteRow}:D${noteRow}"].Merge = $true
$guide.Cells["A$noteRow"].Style.WrapText = $true
$guide.Cells["A$noteRow"].Style.Font.Italic = $true
Set-FontColor $guide.Cells["A$noteRow"] $Palette.TextGray
$guide.Row($noteRow).Height = 32

# ════════════════════════════════════════════════════════════════
# Calendars sheet (dropdown source)
# ════════════════════════════════════════════════════════════════
$calendarNote = if ($calendars.Count) {
    "$($calendars.Count) calendar mailbox(es). Column A feeds the Calendar1/2 dropdowns. Refresh from the Exchange Admin menu → 'Refresh calendar dropdown'. You can also add rows by hand."
} else {
    "Empty. Run the Exchange Admin menu → 'Refresh calendar dropdown' to load shared/room/equipment mailboxes, or type calendar emails in column A yourself."
}
Add-LookupSheet -Package $pkg -Name "Calendars" -Headers @("CalendarEmail", "DisplayName", "Type") `
    -Rows $calendars -Note $calendarNote -Widths @(38, 36, 14) | Out-Null

# No pre-calculation here: EPPlus writes empty formula results as value-less text
# cells, which Excel reports as corrupt. Excel recalculates everything on open.
$pkg.Workbook.View.ActiveTab = 0
$pkg.Workbook.Properties.Title = "Shared Calendar Access"
Close-ExcelPackage $pkg

Move-Item -LiteralPath $tempPath -Destination $filePath -Force

Write-Host "`n✅ Workbook ready: $filePath" -ForegroundColor Green
Write-Host "   Rows kept: $($keptRows.Count) · SetAllRights: $setAll · Calendars in dropdown: $($calendars.Count)" -ForegroundColor Green
Complete-ExchangeAdmin
