# ────────────────────────────────────────────────────────────────
# Import.ps1: turns any pasted table or spreadsheet into users_distro.xlsx rows.
#
#   Read-ImportTable   pasted text (tabs from Excel, CSV) or a .xlsx / .csv / .txt
#                      file → header row + data rows (the header row is found
#                      automatically; title rows above it are skipped)
#   Get-ImportMapping  guesses which column is the email, groups and names
#   ConvertTo-DistroRows  applies a mapping → clean rows (emails extracted from
#                      "Name <email>" cells and lower-cased, group cells split on
#                      ; , |, one person's rows merged, missing names derived)
#
# Dot-sourced by Core.ps1; the "import-preview" / "import-workbook" commands use it.
# ────────────────────────────────────────────────────────────────

Add-Type -AssemblyName Microsoft.VisualBasic   # TextFieldParser handles quoted CSV fields
$ImportMaxBytes = 20MB
$EmailPattern   = "[A-Za-z0-9._%+'\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"
$ImportTargets  = @("UserEmail", "DistributionGroup1", "DistributionGroup2", "DistributionGroup3", "DisplayName", "FirstName", "LastName")

function Split-DelimitedText([string]$Text) {
    $first = ($Text -split "\r?\n", 2)[0]
    $delim = if ($first.Contains("`t")) { "`t" }
             elseif (($first.Split(";").Count) -gt ($first.Split(",").Count)) { ";" }
             else { "," }
    $parser = [Microsoft.VisualBasic.FileIO.TextFieldParser]::new([IO.StringReader]::new($Text))
    $parser.SetDelimiters($delim)
    $parser.HasFieldsEnclosedInQuotes = $true
    $rows = [System.Collections.Generic.List[object]]::new()
    try {
        while (-not $parser.EndOfData) {
            try { $fields = $parser.ReadFields() } catch { continue }
            if ($fields) { $rows.Add([string[]]$fields) }
        }
    } finally { $parser.Close() }
    return , $rows
}

function Read-ImportRaw([hashtable]$Source) {
    if ($Source.text) {
        if ($Source.text.Length -gt $ImportMaxBytes) { throw (New-AppError 413 "That's too much to paste at once (20 MB limit).") }
        return @{ rows = (Split-DelimitedText $Source.text); label = "Pasted data" }
    }
    $path = "$($Source.path)"
    if (-not $path) { throw (New-AppError 400 "Nothing to import.") }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw (New-AppError 404 "File not found: $path") }
    $item = Get-Item -LiteralPath $path
    if ($item.Length -gt $ImportMaxBytes) { throw (New-AppError 413 "$($item.Name) is larger than 20 MB.") }
    switch ($item.Extension.ToLower()) {
        { $_ -in ".csv", ".txt", ".tsv" } {
            return @{ rows = (Split-DelimitedText (Get-Content -Raw -LiteralPath $path -Encoding utf8)); label = $item.Name }
        }
        ".xlsx" {
            if ($item.Name.StartsWith("~$")) { throw (New-AppError 415 "That's Excel's temporary lock file. Choose the workbook itself.") }
            try {
                $sheet = @(Get-ExcelSheetInfo -Path $path)[0].Name
                $data = @(Import-Excel -Path $path -WorksheetName $sheet -NoHeader -ErrorAction Stop)
            } catch {
                throw (New-AppError 415 "$($item.Name) can't be read. It may be protected by a password or a sensitivity label. In Excel, select the rows, copy, and use Paste from clipboard instead, or save a copy as .csv.")
            }
            $rows = [System.Collections.Generic.List[object]]::new()
            foreach ($r in $data) { $rows.Add([string[]]@($r.PSObject.Properties.Value | ForEach-Object { "$_" })) }
            return @{ rows = $rows; label = "$($item.Name) · sheet ""$sheet""" }
        }
        ".xls" { throw (New-AppError 415 "Old .xls files can't be read. Open it in Excel and save as .xlsx or .csv.") }
        default { throw (New-AppError 415 "Import .xlsx, .csv or .txt files.") }
    }
}

function Get-NormalizedHeader([string]$Text) { ($Text.ToLower() -replace '[^a-z0-9]', '') }

function Get-HeaderKind([string]$Header) {
    $h = Get-NormalizedHeader $Header
    if (-not $h) { return $null }
    if ($h -match 'group|^dls?\d*$|distribution|list|^teams?\d*$|^team(name|email)?$') { return "group" }
    if ($h -match '^(useremail|email\d*|emailaddress|mail|upn|userprincipalname|primarysmtpaddress|smtp|smtpaddress|address|login|workemail|businessemail)$' -or $h -match 'email') { return "email" }
    if ($h -match '^(firstname|givenname|first|fname|forename|preferredfirstname|preferredname)$') { return "first" }
    if ($h -match '^(lastname|surname|sn|familyname|last|lname)$') { return "last" }
    if ($h -match '^(displayname|fullname|name|employeename|employee|person|username|contactname)$') { return "display" }
    return $null
}

function Test-LooksLikeEmail([string]$Value) { $Value -match "^\s*$EmailPattern\s*$" -or $Value -match "<$EmailPattern>" }

# Finds the header row (skipping title rows) and returns headers + data rows
function Read-ImportTable([hashtable]$Source) {
    $raw = Read-ImportRaw $Source
    $all = @($raw.rows | Where-Object { @($_ | Where-Object { "$_".Trim() }).Count -gt 0 })
    if (-not $all.Count) { throw (New-AppError 400 "No rows found.") }
    $width = ($all | ForEach-Object { $_.Count } | Measure-Object -Maximum).Maximum

    $headerIndex = -1
    for ($i = 0; $i -lt [Math]::Min(15, $all.Count); $i++) {
        $cells = @($all[$i])
        $known = @($cells | Where-Object { Get-HeaderKind $_ }).Count
        $emails = @($cells | Where-Object { Test-LooksLikeEmail $_ }).Count
        $filled = @($cells | Where-Object { "$_".Trim() }).Count
        # A header row has a recognizable column name and no addresses; a lone title cell above the table doesn't count
        if ($known -ge 1 -and $emails -eq 0 -and ($filled -ge 2 -or $width -eq 1)) { $headerIndex = $i; break }
        if ($emails -gt 0) { break }   # data starts here and no header was found above it
    }
    $headers = for ($c = 0; $c -lt $width; $c++) {
        $h = if ($headerIndex -ge 0 -and $c -lt $all[$headerIndex].Count) { "$($all[$headerIndex][$c])".Trim() } else { "" }
        if ($h) { $h } else { "Column $([char](65 + [Math]::Min($c, 25)))" }
    }
    $data = @($all | Select-Object -Skip ($headerIndex + 1))
    return @{ headers = @($headers); rows = $data; label = $raw.label; headerFound = ($headerIndex -ge 0) }
}

# Column index per target (-1 = not mapped), guessed from headers, then from the values
function Get-ImportMapping($Table) {
    $map = [ordered]@{}
    foreach ($t in $ImportTargets) { $map[$t] = -1 }
    $groupCols = @()
    for ($c = 0; $c -lt $Table.headers.Count; $c++) {
        switch (Get-HeaderKind $Table.headers[$c]) {
            "email"   { if ($map.UserEmail -lt 0) { $map.UserEmail = $c } }
            "group"   { $groupCols += $c }
            "display" { if ($map.DisplayName -lt 0) { $map.DisplayName = $c } }
            "first"   { if ($map.FirstName -lt 0) { $map.FirstName = $c } }
            "last"    { if ($map.LastName -lt 0) { $map.LastName = $c } }
        }
    }
    for ($g = 0; $g -lt [Math]::Min(3, $groupCols.Count); $g++) { $map["DistributionGroup$($g + 1)"] = $groupCols[$g] }

    if ($map.UserEmail -lt 0) {
        # No email header: pick the column whose values are mostly email addresses
        $sample = @($Table.rows | Select-Object -First 200)
        $best = -1; $bestScore = 0
        for ($c = 0; $c -lt $Table.headers.Count; $c++) {
            if ($c -in $groupCols) { continue }
            $values = @($sample | ForEach-Object { if ($c -lt $_.Count) { "$($_[$c])" } } | Where-Object { $_.Trim() })
            if (-not $values.Count) { continue }
            $score = @($values | Where-Object { Test-LooksLikeEmail $_ }).Count / $values.Count
            if ($score -gt $bestScore) { $best = $c; $bestScore = $score }
        }
        if ($bestScore -ge 0.5) { $map.UserEmail = $best }
    }
    return $map
}

function Get-ImportCell($Row, [int]$Index) {
    if ($Index -lt 0 -or $Index -ge $Row.Count) { return "" }
    return "$($Row[$Index])".Trim()
}

# Applies the mapping. $DefaultGroups fill rows that have no group of their own.
function ConvertTo-DistroRows($Table, $Mapping, [string[]]$DefaultGroups) {
    $people = [ordered]@{}   # email → row (one person's rows are merged)
    $skipped = @{ NoEmail = 0; InvalidEmail = 0 }
    $bad = [System.Collections.Generic.List[string]]::new()
    foreach ($row in $Table.rows) {
        $cell = Get-ImportCell $row ([int]$Mapping.UserEmail)
        $email = if ($cell -match $EmailPattern) { $Matches[0].ToLower() } else { $null }
        if (-not $cell) { $skipped.NoEmail++; continue }
        if (-not $email) { $skipped.InvalidEmail++; if ($bad.Count -lt 10) { $bad.Add($cell) }; continue }

        $groups = foreach ($g in 1..3) {
            (Get-ImportCell $row ([int]$Mapping["DistributionGroup$g"])) -split '[;,|\r\n]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
        }
        $groups = @($groups | ForEach-Object { if ($_ -match "^.*<($EmailPattern)>$") { $Matches[1].ToLower() } else { $_ } })
        if (-not $groups.Count -and $DefaultGroups) { $groups = @($DefaultGroups) }

        $display = Get-ImportCell $row ([int]$Mapping.DisplayName)
        if (-not $display -and $cell -match "^(.+?)\s*<$EmailPattern>") { $display = $Matches[1].Trim(' "''') }
        $first = Get-ImportCell $row ([int]$Mapping.FirstName)
        $last  = Get-ImportCell $row ([int]$Mapping.LastName)
        if (-not $display -and ($first -or $last)) { $display = "$first $last".Trim() }
        if ($display -and -not $first -and -not $last) {
            if ($display -match '^\s*([^,]+),\s*(.+)$') { $last = $Matches[1].Trim(); $first = $Matches[2].Trim() }
            elseif ($display -match '^(\S+)\s+(.+)$') { $first = $Matches[1]; $last = $Matches[2] }
        }

        if (-not $people.Contains($email)) {
            $people[$email] = [ordered]@{ UserEmail = $email; Groups = [System.Collections.Generic.List[string]]::new(); DisplayName = $display; FirstName = $first; LastName = $last }
        }
        $p = $people[$email]
        foreach ($g in $groups) { if (-not ($p.Groups | Where-Object { $_ -ieq $g })) { $p.Groups.Add($g) } }
        if (-not $p.DisplayName) { $p.DisplayName = $display }
        if (-not $p.FirstName) { $p.FirstName = $first }
        if (-not $p.LastName) { $p.LastName = $last }
    }

    # The workbook holds 3 groups per row; extra groups continue on another row for the same person
    $rows = foreach ($p in $people.Values) {
        $chunks = [System.Collections.Generic.List[object]]::new()
        for ($i = 0; $i -lt $p.Groups.Count; $i += 3) { $chunks.Add(@($p.Groups | Select-Object -Skip $i -First 3)) }
        if (-not $chunks.Count) { $chunks.Add(@()) }
        foreach ($chunk in $chunks) {
            [PSCustomObject][ordered]@{
                UserEmail = $p.UserEmail
                DistributionGroup1 = "$($chunk[0])"; DistributionGroup2 = "$($chunk[1])"; DistributionGroup3 = "$($chunk[2])"
                DisplayName = "$($p.DisplayName)"; FirstName = "$($p.FirstName)"; LastName = "$($p.LastName)"
                Status = if ($chunk.Count) { "Ready" } else { "NoGroup" }
            }
        }
    }
    $rows = @($rows)
    return @{
        rows = $rows
        stats = [ordered]@{
            people = $people.Count; rows = $rows.Count
            ready = @($rows | Where-Object Status -eq "Ready").Count
            noGroup = @($rows | Where-Object Status -eq "NoGroup").Count
            noEmail = $skipped.NoEmail; invalidEmail = $skipped.InvalidEmail
        }
        invalidSamples = @($bad)
    }
}

# Rows already in the workbook, keyed by email → groups, so appending the same data twice adds nothing
function Get-ExistingDistroRows([string]$Path) {
    $existing = @{}
    if (-not $Path -or -not (Test-Path $Path)) { return $existing }
    foreach ($row in (Import-AdminSheet -Path $Path -WorksheetName "Users")) {
        $email = "$($row.UserEmail)".Trim().ToLower()
        if (-not $email) { continue }
        if (-not $existing.ContainsKey($email)) { $existing[$email] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
        foreach ($g in (Get-PrefixedValues $row "DistributionGroup")) { [void]$existing[$email].Add("$g".Trim()) }
    }
    return $existing
}

# Splits rows into new ones and ones whose person already has all of those groups in the workbook
function Select-NewDistroRows($Rows, [hashtable]$Existing) {
    $new = [System.Collections.Generic.List[object]]::new()
    $already = 0
    foreach ($r in $Rows) {
        $have = $Existing[$r.UserEmail]
        $groups = @($r.DistributionGroup1, $r.DistributionGroup2, $r.DistributionGroup3 | Where-Object { $_ })
        if ($have -and (($groups.Count -and -not @($groups | Where-Object { -not $have.Contains($_) }).Count) -or (-not $groups.Count))) { $already++; continue }
        $new.Add($r)
    }
    return @{ rows = $new; already = $already }
}

function Get-DistroWorkbookPath {
    $info = $WorkbookInfo.distro
    $path = Find-AdminWorkbook -FileName $info.File -Area $info.Area -ScriptRoot (Join-Path $Workspace $info.Area) 6>$null
    if (-not $path) { $path = Join-Path $Workspace $info.Area $info.File }
    return $path
}

# What's in users_distro.xlsx right now, so the import can say what it will change
function Get-DistroWorkbookStatus {
    $path = Get-DistroWorkbookPath
    $status = [ordered]@{ file = (Split-Path $path -Leaf); exists = (Test-Path $path); rows = 0; people = 0; duplicates = 0; open = $false }
    if (-not $status.exists) { return $status }
    $rows = @(Import-AdminSheet -Path $path -WorksheetName "Users" | Where-Object { "$($_.UserEmail)".Trim() })
    $keys = @($rows | ForEach-Object { ("$($_.UserEmail)".Trim().ToLower()) + "|" + ((@(Get-PrefixedValues $_ "DistributionGroup") | ForEach-Object { "$_".ToLower() } | Sort-Object) -join ";") })
    $status.rows = $rows.Count
    $status.people = @($rows | ForEach-Object { "$($_.UserEmail)".Trim().ToLower() } | Sort-Object -Unique).Count
    $status.duplicates = $keys.Count - @($keys | Sort-Object -Unique).Count
    $status.open = [bool](Test-WorkbookOpen $path)
    return $status
}

function Get-ImportRequest([hashtable]$Arguments) {
    $source = @{ text = $Arguments.text; path = $Arguments.path }
    $table = Read-ImportTable $source
    $auto = Get-ImportMapping $table
    $mapping = [ordered]@{}
    foreach ($t in $ImportTargets) {
        $v = if ($Arguments.mapping -and $Arguments.mapping.Contains($t)) { [int]$Arguments.mapping[$t] } else { $auto[$t] }
        $mapping[$t] = if ($v -ge 0 -and $v -lt $table.headers.Count) { $v } else { -1 }
    }
    $defaults = @(Split-AdminList $Arguments.defaultGroups)
    $converted = ConvertTo-DistroRows $table $mapping $defaults
    # Appending: leave out people who are already in the workbook with the same groups
    $converted.stats.alreadyInWorkbook = 0
    if ("$($Arguments.mode)" -ne "replace") {
        $split = Select-NewDistroRows $converted.rows (Get-ExistingDistroRows (Get-DistroWorkbookPath))
        $converted.rows = @($split.rows)
        $converted.stats.alreadyInWorkbook = $split.already
        $converted.stats.rows = $converted.rows.Count
        $converted.stats.ready = @($converted.rows | Where-Object Status -eq "Ready").Count
        $converted.stats.noGroup = @($converted.rows | Where-Object Status -eq "NoGroup").Count
    }
    return @{ table = $table; mapping = $mapping; converted = $converted }
}

# "import-preview": what an import would write, without touching the workbook
function Get-ImportPreview([hashtable]$Arguments) {
    $r = Get-ImportRequest $Arguments
    return @{
        source = $r.table.label
        headerFound = $r.table.headerFound
        headers = @($r.table.headers)
        sample = @($r.table.rows | Select-Object -First 4 | ForEach-Object { , @($_) })
        mapping = $r.mapping
        rows = @($r.converted.rows | Select-Object -First 300)
        stats = $r.converted.stats
        invalidSamples = $r.converted.invalidSamples
        workbook = (Get-DistroWorkbookStatus)
    }
}

# "import-workbook": writes the rows into users_distro.xlsx (append or replace; backup first)
function Import-DistroWorkbook([hashtable]$Arguments) {
    if ($Settings.ReadOnlyMode) { throw (New-AppError 403 "This app is in read-only mode.") }
    $r = Get-ImportRequest $Arguments
    $rows = @($r.converted.rows | Select-Object UserEmail, DistributionGroup1, DistributionGroup2, DistributionGroup3, DisplayName, FirstName, LastName)
    if (-not $rows.Count) {
        if ($r.converted.stats.alreadyInWorkbook) { throw (New-AppError 400 "Everyone in this data is already in the workbook with those groups. Nothing to add.") }
        throw (New-AppError 400 "No rows with a valid email address to import.")
    }

    $info = $WorkbookInfo.distro
    $path = Get-DistroWorkbookPath
    if ((Test-Path $path) -and (Test-WorkbookOpen $path)) { throw (New-AppError 409 "$($info.File) is open in Excel. Save and close it there, then try again.") }

    $append = "$($Arguments.mode)" -ne "replace"
    $existing = if ($append -and (Test-Path $path)) { @(Import-AdminSheet -Path $path -WorksheetName "Users").Count } else { 0 }
    $temp = Join-Path ([IO.Path]::GetTempPath()) ("xa-import-" + [guid]::NewGuid().ToString("N") + ".json")
    try {
        ConvertTo-Json -InputObject $rows -Depth 4 | Set-Content -LiteralPath $temp -Encoding utf8
        Protect-Path $temp "600"
        $reset = Join-Path $RepoRoot $info.Area $info.Script
        $pwsh = (Get-Process -Id $PID).Path
        $flags = @("-Force", "-WorkbookPath", $path, "-ImportPath", $temp)
        if ($append) { $flags += "-KeepData" }
        $output = & $pwsh -NoLogo -NoProfile -NonInteractive -File $reset @flags 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Couldn't write $($info.File): $(($output | Select-Object -Last 2) -join ' ')" }
    } finally {
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    }
    $backup = Get-ChildItem (Join-Path (Split-Path $path) "Backups") -Filter "*.xlsx" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    Write-AuditEntry @{ op = "workbook-import"; title = "Imported into $($info.File)"; category = "Workbooks"; mode = "Apply"
                        counts = @{ Added = $rows.Count }
                        results = @(@{ Target = $path; Status = "Added"; Message = "$($rows.Count) row(s) from $($r.table.label) ($(if ($append) { "added to $existing existing" } else { "replaced all rows" }))" }) } | Out-Null
    return @{ imported = $rows.Count; existing = $existing; append = $append; alreadyInWorkbook = $r.converted.stats.alreadyInWorkbook; path = $path; backup = "$($backup.FullName)" }
}
