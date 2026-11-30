# ────────────────────────────────────────────────────────────────
# ExchangeAdmin.psm1: shared plumbing for every Exchange admin script
#
#   - PowerShell 7 + module checks (installs what's missing)
#   - One Exchange Online sign-in per session (the menu app reuses it)
#   - Finding, reading and styling the Excel workbooks
#   - Plan preview / confirmation before anything changes
#   - Color-coded summary and a formatted .xlsx results report
# ────────────────────────────────────────────────────────────────

$script:Palette = @{
    Navy      = "1F3864"
    NavySoft  = "D6DCE4"
    Gold      = "BF8F00"
    GoldLight = "FFF2CC"
    Slate     = "8497B0"
    SlateSoft = "EEF1F6"
    Band      = "F7F9FC"
    Grid      = "D9D9D9"
    TextGray  = "595959"
    Green     = "E2EFDA"; GreenText = "375623"
    Amber     = "FFF2CC"; AmberText = "7F6000"
    Red       = "F8D7DA"; RedText   = "9C0006"
    Gray      = "EDEDED"; GrayText  = "404040"
    Blue      = "DDEBF7"; BlueText  = "1F4E79"
}
$script:Font = "Calibri"

# Status → color family used in the console summary and the results report
$script:StatusColors = [ordered]@{
    Green = @("Added", "Removed", "Granted", "Updated", "Success", "ContactCreated", "Exported", "Created", "Deleted", "Converted", "Hidden", "Shown")
    Blue  = @("Unchanged", "AlreadyMember", "AlreadyHasAccess", "AlreadyExists", "Member", "Owner", "Found", "Info")
    Gray  = @("Skipped", "NotMember", "NoAccess", "NotFound")
    Amber = @("StillHasAccess", "GroupNotFound", "CalendarNotFound", "MailboxNotFound", "UserNotFound", "InvalidEmail", "NoTarget", "Warning")
    Red   = @("Failed", "Error", "CreateFailed")
}

function Get-StatusFamily([string]$Status) {
    if ($Status -like "Would*") { return "Blue" }   # preview rows
    foreach ($family in $script:StatusColors.Keys) {
        if ($script:StatusColors[$family] -contains $Status) { return $family }
    }
    return "Gray"
}

# ════════════════════════════════════════════════════════════════
# Console helpers
# ════════════════════════════════════════════════════════════════

function Write-Banner {
    param([string]$Title, [string]$Subtitle)
    $line = "─" * 62
    Write-Host ""
    Write-Host $line -ForegroundColor DarkCyan
    Write-Host "  $Title" -ForegroundColor Cyan
    if ($Subtitle) { Write-Host "  $Subtitle" -ForegroundColor DarkGray }
    Write-Host $line -ForegroundColor DarkCyan
}

function Write-Step([string]$Text) { Write-Host "`n▸ $Text" -ForegroundColor Cyan }

function Read-YesNo {
    param([string]$Prompt, [switch]$DefaultYes)
    $suffix = if ($DefaultYes) { "[Y/n]" } else { "[y/N]" }
    $answer = Read-Host "$Prompt $suffix"
    if (-not $answer) { return [bool]$DefaultYes }
    return $answer -match '^[Yy]'
}

# ════════════════════════════════════════════════════════════════
# Environment and Exchange connection
# ════════════════════════════════════════════════════════════════

function Initialize-ExchangeAdmin {
    param([switch]$NoExchange)

    if ($PSVersionTable.PSVersion.Major -lt 7) {
        throw "PowerShell 7 or later is required. Run this with 'pwsh' (install from https://aka.ms/powershell)."
    }

    $modules = @("ImportExcel")
    if (-not $NoExchange) { $modules += "ExchangeOnlineManagement" }

    foreach ($module in $modules) {
        # Portable app: load the copies sealed inside the app, never ones installed on this Mac
        if ($env:XA_MODULES) {
            $manifest = Get-ChildItem -Path (Join-Path $env:XA_MODULES $module) -Filter "$module.psd1" -Recurse -Depth 1 -ErrorAction SilentlyContinue |
                Sort-Object { [version]$_.Directory.Name } -Descending | Select-Object -First 1
            if ($manifest) { Import-Module $manifest.FullName -Global -WarningAction SilentlyContinue -ErrorAction Stop; continue }
        }
        if (-not (Get-Module -ListAvailable -Name $module)) {
            Write-Host "📦 Installing $module module (one-time)..." -ForegroundColor Yellow
            Install-Module $module -Scope CurrentUser -Force -AllowClobber
        }
        Import-Module $module -WarningAction SilentlyContinue -ErrorAction Stop
    }
}

function Get-ExchangeConnection {
    if (-not (Get-Command Get-ConnectionInformation -ErrorAction SilentlyContinue)) { return $null }
    Get-ConnectionInformation -ErrorAction SilentlyContinue |
        Where-Object { $_.State -eq "Connected" -and $_.TokenStatus -ne "Expired" } |
        Select-Object -First 1
}

function Connect-ExchangeAdmin {
    $existing = Get-ExchangeConnection
    if ($existing) {
        Write-Host "🔐 Using existing Exchange Online session ($($existing.UserPrincipalName))" -ForegroundColor DarkGray
        return
    }

    Write-Host "`n🔐 Connecting to Exchange Online (a sign-in window will open)..." -ForegroundColor Cyan
    Connect-ExchangeOnline -ShowBanner:$false -ErrorAction Stop
    $info = Get-ExchangeConnection
    Write-Host "✅ Connected as $($info.UserPrincipalName)" -ForegroundColor Green
}

# Scripts call this at the end. Inside the menu app the session stays open so the
# next task doesn't need another sign-in; standalone runs disconnect.
function Complete-ExchangeAdmin {
    if ($global:ExchangeAdminMenuSession) { return }
    if (Get-ExchangeConnection) {
        Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host "🔌 Disconnected from Exchange Online." -ForegroundColor DarkGray
    }
}

# ════════════════════════════════════════════════════════════════
# Workbook location and reading
# ════════════════════════════════════════════════════════════════

# Looks next to the calling script first, then the legacy install folders
function Find-AdminWorkbook {
    param(
        [Parameter(Mandatory)][string]$FileName,
        [Parameter(Mandatory)][string]$Area,
        [Parameter(Mandatory)][string]$ScriptRoot
    )
    $candidates = @(
        (Join-Path $ScriptRoot $FileName)
        "$HOME/Documents/ExchangeAdminScripts/$Area/$FileName"
        "$HOME/Desktop/ExchangeAdminScripts/$Area/$FileName"
        "$HOME/Downloads/ExchangeAdminScripts/$Area/$FileName"
    )
    $found = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $found) {
        Write-Host "❌ Workbook '$FileName' not found. Looked in:" -ForegroundColor Red
        $candidates | ForEach-Object { Write-Host "   - $_" -ForegroundColor Red }
        Write-Host "   Create a fresh one with the 'Reset workbook' option in the menu." -ForegroundColor Yellow
        return $null
    }
    return (Resolve-Path $found).Path
}

# Excel leaves a ~$ lock file while a workbook is open, but crashes leave stale ones
# behind, so a lock only counts if Excel is running and the lock is from the last day.
function Test-WorkbookOpen([string]$Path) {
    $lock = Join-Path (Split-Path $Path) ("~`$" + (Split-Path $Path -Leaf))
    if (-not (Test-Path -LiteralPath $lock)) { return $false }
    $excelRunning = Get-Process -Name "Microsoft Excel", "EXCEL" -ErrorAction SilentlyContinue
    $recent = (Get-Item -LiteralPath $lock -Force).LastWriteTime -gt (Get-Date).AddDays(-1)
    return [bool]($excelRunning -and $recent)
}

# Before overwriting a workbook: Excel saving it later would undo our changes
function Assert-WorkbookClosed([string]$Path) {
    while (Test-WorkbookOpen $Path) {
        Write-Host "⚠️  '$(Split-Path $Path -Leaf)' is open in Excel." -ForegroundColor Yellow
        $answer = Read-Host "   Save and close it in Excel, then press Enter (or type S to skip the check)"
        if ($answer -match '^[Ss]') { break }
    }
}

# Unsaved edits aren't visible to the scripts; warn so the run isn't based on stale data
function Write-UnsavedWarning([string]$Path) {
    if (Test-WorkbookOpen $Path) {
        Write-Host "💡 The workbook is open in Excel: save it (⌘S) first, or recent edits won't be read." -ForegroundColor Yellow
        Read-Host "   Press Enter once saved"
    }
}

# Reads the data table from a sheet. The header row is found by its first column
# (so title banners above it are fine) and only the contiguous header columns are
# read (so the help panel to the right is ignored).
function Import-AdminSheet {
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$WorksheetName,
        [string]$KeyHeader = "UserEmail"
    )

    $pkg = Open-ExcelPackage -Path $Path
    try {
        $ws = if ($WorksheetName) { $pkg.Workbook.Worksheets[$WorksheetName] }
        if (-not $ws) { $ws = $pkg.Workbook.Worksheets | Select-Object -First 1 }

        $headerRow = $null
        for ($r = 1; $r -le 10; $r++) {
            if ("$($ws.Cells[$r, 1].Text)".Trim() -eq $KeyHeader) { $headerRow = $r; break }
        }
        if (-not $headerRow) { throw "Couldn't find the '$KeyHeader' header in column A of sheet '$($ws.Name)'." }

        $lastCol = 1
        while ("$($ws.Cells[$headerRow, ($lastCol + 1)].Text)".Trim()) { $lastCol++ }

        # Cells outside the table that scripts may want (e.g. the SetAllRights control)
        $sheetName = $ws.Name
        $hasData   = $ws.Dimension -and $ws.Dimension.End.Row -gt $headerRow
    }
    finally { Close-ExcelPackage $pkg -NoSave }

    if (-not $hasData) { return @() }

    $rows = Import-Excel -Path $Path -WorksheetName $sheetName -StartRow $headerRow -EndColumn $lastCol -WarningAction SilentlyContinue
    foreach ($row in $rows) {
        foreach ($prop in $row.PSObject.Properties) {
            if ($prop.Value -is [string]) { $prop.Value = $prop.Value.Trim() }
        }
    }
    return @($rows | Where-Object { "$($_.$KeyHeader)" })
}

# Value of the cell directly under a header in the first data row
# (e.g. the SetAllRights control, which may sit on a row with no UserEmail)
function Get-AdminSheetCell {
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$WorksheetName,
        [Parameter(Mandatory)][string]$Header,
        [string]$KeyHeader = "UserEmail"
    )
    $pkg = Open-ExcelPackage -Path $Path
    try {
        $ws = if ($WorksheetName) { $pkg.Workbook.Worksheets[$WorksheetName] }
        if (-not $ws) { $ws = $pkg.Workbook.Worksheets | Select-Object -First 1 }
        for ($r = 1; $r -le 10; $r++) {
            if ("$($ws.Cells[$r, 1].Text)".Trim() -ne $KeyHeader) { continue }
            for ($c = 1; $c -le 30; $c++) {
                if ("$($ws.Cells[$r, $c].Text)".Trim() -eq $Header) { return "$($ws.Cells[($r + 1), $c].Text)".Trim() }
            }
        }
    }
    finally { Close-ExcelPackage $pkg -NoSave }
    return $null
}

function Test-EmailAddress([string]$Address) {
    return $Address -match '^[^@\s]+@[^@\s]+\.[^@\s]+$'
}

# Non-empty values of every column whose name starts with $Prefix, de-duplicated
function Get-PrefixedValues($Row, [string]$Prefix) {
    $values = foreach ($prop in $Row.PSObject.Properties) {
        if ($prop.Name -like "$Prefix*" -and "$($prop.Value)".Trim()) { "$($prop.Value)".Trim() }
    }
    return @($values | Sort-Object -Unique)
}

# ════════════════════════════════════════════════════════════════
# Plan preview and results
# ════════════════════════════════════════════════════════════════

function New-AdminResult {
    param([string]$User, [string]$Target, [string]$Status, [string]$Message, [System.Collections.IDictionary]$Extra)
    $result = [ordered]@{
        Time    = (Get-Date).ToString("HH:mm:ss")
        User    = $User
        Target  = $Target
        Status  = $Status
        Message = $Message
    }
    if ($Extra) { foreach ($key in $Extra.Keys) { $result[$key] = $Extra[$key] } }
    return [PSCustomObject]$result
}

# Prints what is about to happen, grouped by target, and asks for confirmation.
# -ConfirmWord makes the user type a word (used for removals) instead of Y.
function Confirm-AdminPlan {
    param(
        [Parameter(Mandatory)]$Tasks,
        [Parameter(Mandatory)][string]$Verb,
        [string]$TargetLabel = "Target",
        [string]$ConfirmWord,
        $Problems = @()
    )

    $tasks = @($Tasks)
    Write-Step "Plan: $Verb"
    $users   = @($tasks | Select-Object -ExpandProperty User -Unique)
    $targets = @($tasks | Select-Object -ExpandProperty Target -Unique)
    Write-Host ("  {0} change(s) · {1} user(s) · {2} {3}(s)" -f $tasks.Count, $users.Count, $targets.Count, $TargetLabel.ToLower()) -ForegroundColor White

    foreach ($group in ($tasks | Group-Object Target | Sort-Object Name)) {
        Write-Host "`n  $($TargetLabel): $($group.Name)" -ForegroundColor DarkCyan
        foreach ($task in $group.Group) {
            $detail = if ($task.Detail) { "  ($($task.Detail))" } else { "" }
            Write-Host "    • $($task.User)$detail"
        }
    }

    $problems = @($Problems)
    if ($problems.Count) {
        Write-Host "`n  ⚠️  $($problems.Count) row(s) will be skipped:" -ForegroundColor Yellow
        $problems | ForEach-Object { Write-Host "    • $($_.User): $($_.Message)" -ForegroundColor Yellow }
    }

    Write-Host ""
    if ($ConfirmWord) {
        $answer = Read-Host "Type $ConfirmWord to continue (anything else cancels)"
        return $answer -ceq $ConfirmWord
    }
    return Read-YesNo "Go ahead?"
}

function Write-AdminSummary {
    param([Parameter(Mandatory)]$Results, [string]$Title = "SUMMARY")

    $consoleColor = @{ Green = "Green"; Blue = "Cyan"; Gray = "Gray"; Amber = "Yellow"; Red = "Red" }
    Write-Host "`n══════════ $Title ══════════" -ForegroundColor Magenta
    foreach ($group in (@($Results) | Group-Object Status | Sort-Object Count -Descending)) {
        $family = Get-StatusFamily $group.Name
        Write-Host ("  {0,4}  {1}" -f $group.Count, $group.Name) -ForegroundColor $consoleColor[$family]
    }
    $attention = @($Results | Where-Object { (Get-StatusFamily $_.Status) -in @("Amber", "Red") })
    if ($attention.Count) {
        Write-Host "`n  Needs attention:" -ForegroundColor Yellow
        $attention | ForEach-Object {
            Write-Host "   • $($_.User) → $($_.Target): $($_.Status), $($_.Message)" -ForegroundColor $consoleColor[(Get-StatusFamily $_.Status)]
        }
    }
    Write-Host ("═" * (24 + $Title.Length)) -ForegroundColor Magenta
}

# ════════════════════════════════════════════════════════════════
# Excel styling helpers (EPPlus, via ImportExcel)
# ════════════════════════════════════════════════════════════════

function ConvertTo-Color([string]$Hex) {
    [System.Drawing.Color]::FromArgb(
        [Convert]::ToInt32($Hex.Substring(0, 2), 16),
        [Convert]::ToInt32($Hex.Substring(2, 2), 16),
        [Convert]::ToInt32($Hex.Substring(4, 2), 16))
}

function Set-Fill($Range, [string]$Hex) {
    $Range.Style.Fill.PatternType = "Solid"
    $Range.Style.Fill.BackgroundColor.SetColor((ConvertTo-Color $Hex))
}

function Set-FontColor($Range, [string]$Hex) { $Range.Style.Font.Color.SetColor((ConvertTo-Color $Hex)) }

function Set-Border($Range, [string]$Hex = $script:Palette.Grid, [string]$Weight = "Thin") {
    foreach ($side in @("Top", "Bottom", "Left", "Right")) {
        $Range.Style.Border.$side.Style = $Weight
        $Range.Style.Border.$side.Color.SetColor((ConvertTo-Color $Hex))
    }
}

function Set-HeaderStyle($Range, [string]$FillHex = $script:Palette.Navy) {
    Set-Fill $Range $FillHex
    $Range.Style.Font.Bold = $true
    $Range.Style.Font.Color.SetColor([System.Drawing.Color]::White)
    $Range.Style.VerticalAlignment = "Center"
    Set-Border $Range $FillHex
}

function Initialize-Sheet($Worksheet, [string]$TabHex) {
    $Worksheet.View.ShowGridLines = $false
    $Worksheet.Cells.Style.Font.Name = $script:Font
    $Worksheet.Cells.Style.Font.Size = 11
    if ($TabHex) { $Worksheet.TabColor = ConvertTo-Color $TabHex }
}

function Set-ColumnWidths($Worksheet, [double[]]$Widths) {
    for ($i = 0; $i -lt $Widths.Count; $i++) { $Worksheet.Column($i + 1).Width = $Widths[$i] }
}

# Two-row title block: big title on row 1, guidance line on row 2
function Add-SheetBanner {
    param($Worksheet, [string]$Range, [string]$Title, [string]$Subtitle)

    $first = $Range.Split(":")[0] -replace '\d', ''
    $last  = $Range.Split(":")[1] -replace '\d', ''

    $titleRange = $Worksheet.Cells["${first}1:${last}1"]
    $titleRange.Merge = $true
    $Worksheet.Cells["${first}1"].Value = $Title
    Set-Fill $titleRange $script:Palette.Navy
    $titleRange.Style.Font.Bold = $true
    $titleRange.Style.Font.Size = 16
    $titleRange.Style.Font.Color.SetColor([System.Drawing.Color]::White)
    $titleRange.Style.VerticalAlignment = "Center"
    $titleRange.Style.Indent = 1
    $Worksheet.Row(1).Height = 32

    $sub = $Worksheet.Cells["${first}2:${last}2"]
    $sub.Merge = $true
    $Worksheet.Cells["${first}2"].Value = $Subtitle
    Set-Fill $sub $script:Palette.NavySoft
    $sub.Style.Font.Italic = $true
    $sub.Style.Font.Size = 10
    Set-FontColor $sub $script:Palette.Navy
    $sub.Style.VerticalAlignment = "Center"
    $sub.Style.Indent = 1
    $Worksheet.Row(2).Height = 20
}

# Section header + rows of [label, text] inside the right-hand help panel.
# Returns the next free row.
function Add-PanelSection {
    param(
        $Worksheet, [int]$Row, [string]$FirstCol, [string]$LastCol,
        [string]$Heading, [object[]]$Lines,
        [string]$HeaderHex = $script:Palette.Navy, [string]$FillHex = $script:Palette.SlateSoft,
        [string]$LabelHex = $script:Palette.Navy
    )
    $secondCol = [char]([int][char]$FirstCol + 1)

    $head = $Worksheet.Cells["${FirstCol}${Row}:${LastCol}${Row}"]
    $head.Merge = $true
    $Worksheet.Cells["${FirstCol}${Row}"].Value = $Heading
    Set-HeaderStyle $head $HeaderHex
    $head.Style.Indent = 1
    $Row++

    foreach ($line in $Lines) {
        $label, $text, $lineFill, $lineText = $line
        $Worksheet.Cells["${FirstCol}${Row}"].Value = $label
        $Worksheet.Cells["${secondCol}${Row}"].Value = $text
        $Worksheet.Cells["${secondCol}${Row}:${LastCol}${Row}"].Merge = $true

        $all = $Worksheet.Cells["${FirstCol}${Row}:${LastCol}${Row}"]
        Set-Fill $all $(if ($lineFill) { $lineFill } else { $FillHex })
        Set-Border $all "FFFFFF"
        $all.Style.Font.Size = 9
        $all.Style.VerticalAlignment = "Center"
        $all.Style.WrapText = $true
        $Worksheet.Cells["${FirstCol}${Row}"].Style.Font.Bold = $true
        Set-FontColor $Worksheet.Cells["${FirstCol}${Row}"] $(if ($lineText) { $lineText } else { $LabelHex })

        # The panel shares rows with the data table, so heights stay uniform (set by the caller)
        $Row++
    }
    return $Row + 1
}

# Zebra banding on the data entry area (applied as conditional formatting so it
# survives sorting and doesn't fight with other cell fills)
function Add-RowBanding($Worksheet, [string]$Range) {
    $cf = $Worksheet.ConditionalFormatting.AddExpression($Worksheet.Cells[$Range])
    $cf.Formula = "MOD(ROW(),2)=0"
    $cf.Style.Fill.PatternType = "Solid"
    $cf.Style.Fill.BackgroundColor.Color = ConvertTo-Color $script:Palette.Band
}

function Add-ExpressionFormat {
    param($Worksheet, [string]$Range, [string]$Formula, [string]$FillHex, [string]$TextHex, [switch]$Bold)
    $cf = $Worksheet.ConditionalFormatting.AddExpression($Worksheet.Cells[$Range])
    $cf.Formula = $Formula
    if ($FillHex) {
        $cf.Style.Fill.PatternType = "Solid"
        $cf.Style.Fill.BackgroundColor.Color = ConvertTo-Color $FillHex
    }
    if ($TextHex) { $cf.Style.Font.Color.Color = ConvertTo-Color $TextHex }
    if ($Bold) { $cf.Style.Font.Bold = $true }
}

# Writes a lookup list sheet (groups / calendars) used for dropdowns
function Add-LookupSheet {
    param($Package, [string]$Name, [string[]]$Headers, [object[]]$Rows, [string]$Note, [double[]]$Widths)

    $ws = Add-Worksheet -ExcelPackage $Package -WorksheetName $Name
    Initialize-Sheet $ws $script:Palette.Slate
    for ($i = 0; $i -lt $Headers.Count; $i++) { $ws.Cells[1, ($i + 1)].Value = $Headers[$i] }
    $lastCol = [char](64 + $Headers.Count)
    Set-HeaderStyle $ws.Cells["A1:${lastCol}1"]
    $ws.Row(1).Height = 24
    $ws.View.FreezePanes(2, 1)
    Set-ColumnWidths $ws $Widths

    $r = 2
    foreach ($row in $Rows) {
        for ($i = 0; $i -lt $Headers.Count; $i++) { $ws.Cells[$r, ($i + 1)].Value = $row.($Headers[$i]) }
        $r++
    }
    if ($r -gt 2) {
        Set-Border $ws.Cells["A2:${lastCol}$($r - 1)"]
        $ws.Cells["A1:${lastCol}$($r - 1)"].AutoFilter = $true
    }

    $noteCol = $Headers.Count + 2
    $ws.Cells[1, $noteCol].Value = $Note
    $ws.Column($noteCol).Width = 60
    $ws.Cells[1, $noteCol].Style.WrapText = $true
    $ws.Cells[1, $noteCol].Style.Font.Italic = $true
    $ws.Cells[1, $noteCol].Style.Font.Size = 10
    Set-FontColor $ws.Cells[1, $noteCol] $script:Palette.TextGray
    Set-Fill $ws.Cells[1, $noteCol] $script:Palette.GoldLight
    $ws.Row(1).Height = 54
    return $ws
}

# Reads an existing lookup sheet so a rebuild keeps it
function Read-LookupSheet([string]$Path, [string]$Name) {
    if (-not (Test-Path $Path)) { return @() }
    $sheets = (Get-ExcelSheetInfo -Path $Path).Name
    if ($sheets -notcontains $Name) { return @() }
    $pkg = Open-ExcelPackage -Path $Path
    try {
        $ws = $pkg.Workbook.Worksheets[$Name]
        $lastCol = 1
        while ("$($ws.Cells[1, ($lastCol + 1)].Text)".Trim() -and $lastCol -lt 6) { $lastCol++ }
    }
    finally { Close-ExcelPackage $pkg -NoSave }
    @(Import-Excel -Path $Path -WorksheetName $Name -EndColumn $lastCol -WarningAction SilentlyContinue |
        Where-Object { "$($_.PSObject.Properties.Value | Select-Object -First 1)".Trim() })
}

# Copies the current workbook to Backups/ before it gets rebuilt
function Backup-Workbook([string]$Path) {
    if (-not (Test-Path $Path)) { return $null }
    $folder = Join-Path (Split-Path $Path) "Backups"
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $name = [IO.Path]::GetFileNameWithoutExtension($Path) + "_" + (Get-Date -Format "yyyy-MM-dd_HHmmss") + ".xlsx"
    $dest = Join-Path $folder $name
    Copy-Item -LiteralPath $Path -Destination $dest
    # Keep the 15 most recent backups
    Get-ChildItem $folder -Filter "*.xlsx" | Sort-Object LastWriteTime -Descending | Select-Object -Skip 15 | Remove-Item -Force
    return $dest
}

# ════════════════════════════════════════════════════════════════
# Results report (.xlsx)
# ════════════════════════════════════════════════════════════════

# Adds one formatted sheet: banner, status tiles, then a filterable table.
function Add-ReportSheet {
    param(
        [Parameter(Mandatory)]$Package,
        [Parameter(Mandatory)][string]$SheetName,
        [Parameter(Mandatory)][string]$Title,
        [string]$Subtitle,
        [object[]]$Rows,
        [string[]]$Columns,
        [double[]]$Widths,
        [string]$StatusColumn = "Status"
    )

    $rows = @($Rows)
    if (-not $Columns) { $Columns = @($rows[0].PSObject.Properties.Name) }
    $lastCol = [char](64 + [Math]::Max($Columns.Count, 4))

    $ws = Add-Worksheet -ExcelPackage $Package -WorksheetName $SheetName
    Initialize-Sheet $ws $script:Palette.Navy
    if ($Widths) { Set-ColumnWidths $ws $Widths }
    Add-SheetBanner $ws "A1:${lastCol}1" $Title $Subtitle

    # Status tiles (row 4 label, row 5 count)
    $tableRow = 4
    if ($StatusColumn -and $Columns -contains $StatusColumn -and $rows.Count) {
        $col = 1
        foreach ($group in ($rows | Group-Object $StatusColumn | Sort-Object Count -Descending)) {
            if ($col -gt $Columns.Count) { break }
            $family = Get-StatusFamily $group.Name
            $fill = $script:Palette[$family]
            $text = $script:Palette["${family}Text"]
            $ws.Cells[4, $col].Value = $group.Name
            $ws.Cells[5, $col].Value = $group.Count
            $tile = $ws.Cells[4, $col, 5, $col]
            Set-Fill $tile $fill
            Set-FontColor $tile $text
            Set-Border $tile "FFFFFF" "Medium"
            $tile.Style.HorizontalAlignment = "Center"
            $ws.Cells[4, $col].Style.Font.Size = 9
            $ws.Cells[4, $col].Style.Font.Bold = $true
            $ws.Cells[5, $col].Style.Font.Size = 18
            $ws.Cells[5, $col].Style.Font.Bold = $true
            $col++
        }
        $ws.Row(5).Height = 28
        $tableRow = 7
    }

    for ($i = 0; $i -lt $Columns.Count; $i++) { $ws.Cells[$tableRow, ($i + 1)].Value = $Columns[$i] }
    $last = [char](64 + $Columns.Count)
    Set-HeaderStyle $ws.Cells["A${tableRow}:${last}${tableRow}"]
    $ws.Row($tableRow).Height = 22

    $statusIndex = [Array]::IndexOf($Columns, $StatusColumn)
    $r = $tableRow + 1
    foreach ($row in $rows) {
        for ($i = 0; $i -lt $Columns.Count; $i++) { $ws.Cells[$r, ($i + 1)].Value = "$($row.($Columns[$i]))" }
        if ($statusIndex -ge 0) {
            $family = Get-StatusFamily "$($row.$StatusColumn)"
            $cell = $ws.Cells[$r, ($statusIndex + 1)]
            Set-Fill $cell $script:Palette[$family]
            Set-FontColor $cell $script:Palette["${family}Text"]
            $cell.Style.Font.Bold = $true
        }
        $r++
    }

    if ($rows.Count) {
        $body = $ws.Cells["A$($tableRow + 1):${last}$($r - 1)"]
        Set-Border $body
        $body.Style.VerticalAlignment = "Top"
        $body.Style.WrapText = $true
        $ws.Cells["A${tableRow}:${last}$($r - 1)"].AutoFilter = $true
    } else {
        $ws.Cells[$r, 1].Value = "No rows."
        $ws.Cells[$r, 1].Style.Font.Italic = $true
    }
    $ws.View.FreezePanes($tableRow + 1, 1)
    $ws.PrinterSettings.Orientation = "Landscape"
    $ws.PrinterSettings.FitToPage = $true
    $ws.PrinterSettings.FitToWidth = 1
    $ws.PrinterSettings.FitToHeight = 0
    return $ws
}

# Saves a one-sheet results report into <folder>/Results and reveals it.
function Export-AdminReport {
    param(
        [Parameter(Mandatory)]$Results,
        [Parameter(Mandatory)][string]$Folder,
        [Parameter(Mandatory)][string]$FileStem,
        [Parameter(Mandatory)][string]$Title,
        [string[]]$Columns,
        [double[]]$Widths
    )

    $results = @($Results)
    if (-not $results.Count) { return }

    $outFolder = Join-Path $Folder "Results"
    New-Item -ItemType Directory -Path $outFolder -Force | Out-Null
    $stamp = Get-Date -Format "yyyy-MM-dd_HHmmss"
    $path = Join-Path $outFolder "${FileStem}_$stamp.xlsx"

    $who = (Get-ExchangeConnection).UserPrincipalName
    $subtitle = "Run $(Get-Date -Format 'ddd d MMM yyyy, h:mm tt')" + $(if ($who) { " · by $who" } else { "" }) + " · $($results.Count) row(s)"

    $pkg = Open-ExcelPackage -Path $path -Create
    Add-ReportSheet -Package $pkg -SheetName "Results" -Title $Title -Subtitle $subtitle -Rows $results -Columns $Columns -Widths $Widths | Out-Null
    Close-ExcelPackage $pkg

    Write-Host "`n📊 Results report saved:" -ForegroundColor Green
    Write-Host "   $path" -ForegroundColor Cyan
    Show-InFinder $path
    return $path
}

function Show-InFinder([string]$Path) {
    if ($IsMacOS) { Start-Process "open" -ArgumentList "-R", "`"$Path`"" }
    elseif ($IsWindows) { Start-Process "explorer.exe" -ArgumentList "/select,`"$Path`"" }
}

function Open-AdminFile([string]$Path) {
    if ($IsMacOS) { Start-Process "open" -ArgumentList "`"$Path`"" }
    else { Invoke-Item -LiteralPath $Path }
}

Export-ModuleMember -Function * -Variable Palette
