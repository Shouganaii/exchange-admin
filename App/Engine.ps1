# ────────────────────────────────────────────────────────────────
# Engine.ps1: operation registry + run plumbing for the Exchange Admin app
#
# An operation is a hashtable registered with Register-AdminOperation:
#
#   Id, Category, Title, Description, Icon
#   Kind        'pairs' → runs over (User, Target) pairs, e.g. people × groups
#               'form'  → runs once with the form values
#   Users / Targets  (pairs only) @{ Label; Lookup; Help; Email }
#   Fields      option inputs: @{ Name; Label; Type; Default; Options; Lookup; Required; Help }
#               Types: text, email, list, textarea, select, checks, toggle, datetime
#   Destructive $true → UI asks for typed confirmation
#   DangerWhen  @{ Field = 'Value' } → destructive only when an option has that value
#   ReadOnly    $true → reports only, no preview / apply split
#   Advanced    $true → uncommon task, hidden in the app's sidebar until "Show advanced tasks"
#   Workbook    'distro' | 'calendar' → "Load from workbook" fills the pairs
#   Pro         $true → needs Exchange Admin Pro (default: the Mail troubleshooting and
#               Advanced management areas); the app shows an upgrade card instead of running it
#   Process     { param($Pairs, $Options, $DryRun) } or { param($Options, $DryRun) }
#
# Inside Process, report through Add-OpResult / Write-OpLog / Set-OpProgress.
# With $DryRun, look up current state and report Would* statuses without changing anything.
#
# Engine helpers use $__-prefixed locals: scriptblocks passed to them resolve
# variables dynamically, so ordinary names here would shadow the caller's.
# ────────────────────────────────────────────────────────────────

$script:Operations   = [ordered]@{}
$script:ProCategories = @("Mail troubleshooting", "Advanced management")
$script:RunStream    = $null
$script:RunResults   = $null
$script:RunCache     = @{}
$script:ProgressDone = 0

function Register-AdminOperation([hashtable]$Op) {
    foreach ($required in "Id", "Category", "Title", "Process") {
        if (-not $Op[$required]) { throw "Operation '$($Op.Id)' is missing $required" }
    }
    if (-not $Op.Kind)   { $Op.Kind = "form" }
    if (-not $Op.Fields) { $Op.Fields = @() }
    if ($null -eq $Op.Pro) { $Op.Pro = $Op.Category -in $script:ProCategories }
    $script:Operations[$Op.Id] = $Op
}

# Definitions for the UI (everything except the code)
function Get-OperationCatalog {
    foreach ($op in $script:Operations.Values) {
        $copy = [ordered]@{}
        foreach ($key in $op.Keys) { if ($key -ne "Process") { $copy[$key] = $op[$key] } }
        [PSCustomObject]$copy
    }
}

# ════════════════════════════════════════════════════════════════
# Streaming to the browser (newline-delimited JSON)
# ════════════════════════════════════════════════════════════════

function Send-RunEvent([hashtable]$Event) {
    if (-not $script:RunStream) { return }
    try {
        $script:RunStream.WriteLine(($Event | ConvertTo-Json -Compress -Depth 8))
        $script:RunStream.Flush()
    } catch { $script:RunStream = $null }   # browser went away; keep running, keep logging
}

function Write-OpLog {
    param([string]$Text, [ValidateSet("info", "ok", "warn", "error", "muted")][string]$Level = "info")
    Send-RunEvent @{ type = "log"; level = $Level; text = $Text; time = (Get-Date).ToString("HH:mm:ss") }
    $color = @{ info = "Gray"; ok = "Green"; warn = "Yellow"; error = "Red"; muted = "DarkGray" }[$Level]
    Write-Host "   $Text" -ForegroundColor $color
}

function Add-OpResult {
    param([string]$User, [string]$Target, [string]$Status, [string]$Message, [System.Collections.IDictionary]$Extra)
    $result = New-AdminResult -User $User -Target $Target -Status $Status -Message $Message -Extra $Extra
    $script:RunResults.Add($result)
    Send-RunEvent @{ type = "result"; row = $result }
}

function Set-OpProgress([int]$Done, [int]$Total, [string]$Label) {
    Send-RunEvent @{ type = "progress"; done = $Done; total = $Total; label = $Label }
}

# Runs $Body once per item with progress; an exception on one item is recorded
# as Failed and the loop carries on.
function Invoke-ForEachItem {
    param([object[]]$Items, [scriptblock]$Body)
    $__items = @($Items)
    $__n = 0
    foreach ($__item in $__items) {
        $__n++
        $__label = if ($__item -is [string]) { $__item } else { "$($__item.User) → $($__item.Target)" }
        Set-OpProgress ($__n - 1) $__items.Count $__label
        try { $null = & $Body $__item }   # stray cmdlet output must not leak into results
        catch {
            $__user   = if ($__item -is [string]) { "" } else { "$($__item.User)" }
            $__target = if ($__item -is [string]) { $__item } else { "$($__item.Target)" }
            Write-OpLog "$($__label): $($_.Exception.Message)" "error"
            Add-OpResult $__user $__target "Failed" $_.Exception.Message
        }
    }
    Set-OpProgress $__items.Count $__items.Count "Done"
}

# Runs an operation by id. $Request = @{ pairs; options; dryRun } (parsed JSON).
function Invoke-AdminOperation {
    param([string]$Id, [hashtable]$Request, $Stream)

    $op = $script:Operations[$Id]
    if (-not $op) { throw "Unknown operation '$Id'" }
    if (-not (Get-ExchangeConnection)) { throw "Not signed in to Exchange Online. Click Sign in first." }

    $script:RunStream  = $Stream
    $script:RunResults = [System.Collections.Generic.List[object]]::new()
    $script:RunCache   = @{}

    $options = @{}
    if ($Request.options) { foreach ($k in $Request.options.Keys) { $options[$k] = $Request.options[$k] } }
    foreach ($field in $op.Fields) {
        $value = $options[$field.Name]
        $empty = ($null -eq $value) -or ($value -is [string] -and -not $value.Trim()) -or ($value -is [array] -and -not $value.Count)
        if ($empty -and $null -ne $field.Default) { $options[$field.Name] = $field.Default; $empty = $false }
        if ($empty -and $field.Required) { throw "'$($field.Label)' is required." }
        if ($field.Type -in @("list", "checks")) { $options[$field.Name] = @(Split-AdminList $options[$field.Name]) }
        if ($field.Type -eq "toggle") { $options[$field.Name] = [bool]$options[$field.Name] }
        if ($field.Type -in @("text", "email", "textarea", "select", "datetime") -and $options[$field.Name] -is [string]) {
            $options[$field.Name] = $options[$field.Name].Trim()
        }
    }

    $dryRun = [bool]$Request.dryRun -and -not $op.ReadOnly
    $mode = if ($op.ReadOnly) { "Run" } elseif ($dryRun) { "Preview" } else { "Apply" }
    Write-Host "`n▸ $mode · $($op.Title)" -ForegroundColor Cyan
    Send-RunEvent @{ type = "start"; op = $Id; title = $op.Title; dryRun = $dryRun }

    if ($op.Kind -eq "pairs") {
        $pairs = @(ConvertTo-AdminPairs $Request.pairs -UsersAreEmails:($op.Users.Email -ne $false))
        if (-not $pairs.Count) { throw "Add at least one $($op.Users.Label.ToLower()) and one $($op.Targets.Label.ToLower())." }
        $null = & $op.Process $pairs $options $dryRun
    } else {
        $null = & $op.Process $options $dryRun
    }

    $results = $script:RunResults
    $script:RunStream = $null
    return @{ results = $results; dryRun = $dryRun; mode = $mode }
}

# Normalises pairs from the browser: trims, drops blanks, de-duplicates,
# reports invalid emails as results instead of failing the run.
function ConvertTo-AdminPairs {
    param($RawPairs, [switch]$UsersAreEmails)
    $seen = @{}
    foreach ($raw in @($RawPairs)) {
        if (-not $raw) { continue }
        $pair = [ordered]@{}
        foreach ($k in $raw.Keys) { $pair[$k.Substring(0, 1).ToUpper() + $k.Substring(1)] = "$($raw[$k])".Trim() }
        if (-not $pair.User -or -not $pair.Target) { continue }
        if ($UsersAreEmails -and -not (Test-EmailAddress $pair.User)) {
            Add-OpResult $pair.User $pair.Target "InvalidEmail" "Not a valid email address"; continue
        }
        $key = "$($pair.User.ToLower())|$($pair.Target.ToLower())"
        if ($seen[$key]) { continue }
        $seen[$key] = $true
        [PSCustomObject]$pair
    }
}

# Accepts an array or a pasted blob (lines, commas, semicolons, tabs)
function Split-AdminList($Value) {
    $parts = foreach ($v in @($Value)) { "$v" -split "[\r\n,;\t]+" }
    $parts | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique
}

# ════════════════════════════════════════════════════════════════
# Lookups with a per-run cache
# ════════════════════════════════════════════════════════════════

function Get-Cached([string]$__key, [scriptblock]$__fetch) {
    if (-not $script:RunCache.ContainsKey($__key)) { $script:RunCache[$__key] = & $__fetch }
    return , $script:RunCache[$__key]   # comma keeps sets/lists from being unrolled
}
function Clear-Cached([string]$Prefix) {
    foreach ($k in @($script:RunCache.Keys)) { if ($k -like "$Prefix*") { $script:RunCache.Remove($k) } }
}

function Resolve-Recipient([string]$Id) {
    Get-Cached "rcpt:$($Id.ToLower())" { Get-Recipient -Identity $Id -ErrorAction SilentlyContinue | Select-Object -First 1 }
}
function Resolve-DistributionGroup([string]$Id) {
    Get-Cached "dl:$($Id.ToLower())" { Get-DistributionGroup -Identity $Id -ErrorAction SilentlyContinue | Select-Object -First 1 }
}
function Resolve-UnifiedGroup([string]$Id) {
    Get-Cached "ug:$($Id.ToLower())" { Get-UnifiedGroup -Identity $Id -ErrorAction SilentlyContinue | Select-Object -First 1 }
}
function Resolve-Mailbox([string]$Id) {
    Get-Cached "mbx:$($Id.ToLower())" {
        Get-EXOMailbox -Identity $Id -Properties GrantSendOnBehalfTo, ForwardingSmtpAddress, ForwardingAddress, DeliverToMailboxAndForward, HiddenFromAddressListsEnabled -ErrorAction SilentlyContinue |
            Select-Object -First 1
    }
}

# Primary SMTP address as a plain string (contacts fall back to their external address)
function Get-RecipientAddress($Recipient) {
    $addr = "$($Recipient.PrimarySmtpAddress)"
    if (-not $addr -and $Recipient.ExternalEmailAddress) { $addr = "$($Recipient.ExternalEmailAddress)" -replace '^smtp:', '' }
    return $addr
}

function Format-GroupLabel($Group) { "$($Group.DisplayName) <$($Group.PrimarySmtpAddress)>" }

# Members of a distribution group as a case-insensitive set of addresses (cached per run)
function Get-DLMemberSet($Group) {
    Get-Cached "dlm:$($Group.Guid)" {
        $__set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        Get-DistributionGroupMember -Identity $Group.Identity -ResultSize Unlimited -ErrorAction SilentlyContinue |
            ForEach-Object { $__a = Get-RecipientAddress $_; if ($__a) { [void]$__set.Add($__a) } }
        , $__set
    }
}

function Get-UnifiedLinkSet($Group, [string]$LinkType) {
    Get-Cached "ugl:$($Group.Guid):$LinkType" {
        $__set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        Get-UnifiedGroupLinks -Identity $Group.Identity -LinkType $LinkType -ResultSize Unlimited -ErrorAction SilentlyContinue |
            ForEach-Object { if ($_.PrimarySmtpAddress) { [void]$__set.Add("$($_.PrimarySmtpAddress)") } }
        , $__set
    }
}

# Properties like ManagedBy / GrantSendOnBehalfTo hold names, not addresses:
# match a value against every way the recipient can be identified.
function Test-SameRecipient($Value, $Recipient) {
    if (-not $Recipient -or -not "$Value") { return $false }
    $v = "$Value"
    foreach ($id in @($Recipient.Name, $Recipient.Alias, $Recipient.DisplayName, $Recipient.Identity,
                      $Recipient.DistinguishedName, $Recipient.ExternalDirectoryObjectId, (Get-RecipientAddress $Recipient))) {
        if ($id -and $v -eq "$id") { return $true }
    }
    return $false
}

# Admins can change groups they don't own only with this switch (Org / Recipient Management)
function Get-BypassSplat([string]$Command) {
    $splat = @{}
    $cmd = Get-Command $Command -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Parameters.ContainsKey("BypassSecurityGroupManagerCheck")) { $splat.BypassSecurityGroupManagerCheck = $true }
    return $splat
}

# Newly created objects take a little while to replicate: retry "not found" errors
function Invoke-WithRetry([scriptblock]$Action, [int]$Attempts = 4, [int]$DelaySeconds = 8) {
    for ($__try = 1; ; $__try++) {
        try { return & $Action }
        catch {
            if ($__try -ge $Attempts -or $_.Exception.Message -notmatch "couldn't be found|could not be found|wasn't found|not found on") { throw }
            Write-OpLog "Waiting for Exchange to catch up (attempt $__try of $Attempts)..." "muted"
            Start-Sleep -Seconds $DelaySeconds
        }
    }
}

# Calendar folder path, handling localized names ("Kalender", "Calendrier"...)
function Get-CalendarFolderId([string]$Mailbox) {
    Get-Cached "cal:$($Mailbox.ToLower())" {
        $__folder = Get-MailboxFolderStatistics -Identity $Mailbox -FolderScope Calendar -ErrorAction Stop |
            Where-Object { $_.FolderType -eq "Calendar" } | Select-Object -First 1
        "${Mailbox}:\$(if ($__folder) { $__folder.Name } else { 'Calendar' })"
    }
}

# Applies Set-* parameters to any recipient by picking the right cmdlet for its type
function Set-RecipientProperty($Recipient, [hashtable]$Params) {
    $type = "$($Recipient.RecipientTypeDetails)"
    $id = $Recipient.Identity
    switch -Wildcard ($type) {
        "GroupMailbox"   { Set-UnifiedGroup -Identity $id @Params -ErrorAction Stop; break }
        "*Mailbox"       { Set-Mailbox -Identity $id @Params -ErrorAction Stop; break }
        "MailUniversal*" { $b = Get-BypassSplat "Set-DistributionGroup"; Set-DistributionGroup -Identity $id @Params @b -ErrorAction Stop; break }
        "RoomList"       { Set-DistributionGroup -Identity $id @Params -ErrorAction Stop; break }
        "MailContact"    { Set-MailContact -Identity $id @Params -ErrorAction Stop; break }
        "*MailUser"      { Set-MailUser -Identity $id @Params -ErrorAction Stop; break }
        default          { throw "Don't know how to change a '$type' recipient" }
    }
}

# Resolves the people in a set of pairs. Missing addresses can be created as mail
# contacts (or reported as WouldCreate in a preview). Returns email(lower) → recipient.
function Resolve-People {
    param([object[]]$Pairs, [switch]$CreateContacts, [switch]$DryRun)
    $people = @{}
    $byUser = $Pairs | Group-Object { $_.User.ToLower() }
    foreach ($group in $byUser) {
        $first = $group.Group[0]
        $rcpt = Resolve-Recipient $first.User
        if ($rcpt) { $people[$group.Name] = $rcpt; continue }
        if (-not $CreateContacts) { continue }

        $display = if ($first.Name) { $first.Name } elseif ($first.FirstName -or $first.LastName) { "$($first.FirstName) $($first.LastName)".Trim() } else { $first.User }
        if ($DryRun) {
            Add-OpResult $first.User "(new mail contact)" "WouldCreate" "Not in the directory; a mail contact '$display' will be created"
            $people[$group.Name] = [PSCustomObject]@{ PrimarySmtpAddress = $first.User; Planned = $true }
            continue
        }
        $people[$group.Name] = New-AdminContact -Email $first.User -DisplayName $display -FirstName $first.FirstName -LastName $first.LastName
    }
    return $people
}

function New-AdminContact {
    param([string]$Email, [string]$DisplayName, [string]$FirstName, [string]$LastName, [switch]$Hidden)
    if (-not $DisplayName) { $DisplayName = $Email }
    $params = @{ Name = $DisplayName; DisplayName = $DisplayName; ExternalEmailAddress = $Email; ErrorAction = "Stop" }
    if ($FirstName) { $params.FirstName = $FirstName }
    if ($LastName)  { $params.LastName  = $LastName }
    try {
        try { $contact = New-MailContact @params }
        catch {
            # Name must be unique in the directory: fall back to "Name (email)"
            if ($_.Exception.Message -notmatch "already exists|already being used|is already used") { throw }
            $params.Name = "$DisplayName ($Email)"
            $contact = New-MailContact @params
        }
        if ($Hidden) { Set-MailContact -Identity $contact.Identity -HiddenFromAddressListsEnabled $true -ErrorAction SilentlyContinue }
        Write-OpLog "Created mail contact $DisplayName <$Email>" "ok"
        Add-OpResult $Email "(new mail contact)" "ContactCreated" "Created as '$DisplayName'"
        return $contact
    } catch {
        Write-OpLog "Couldn't create contact for $($Email): $($_.Exception.Message)" "error"
        Add-OpResult $Email "(new mail contact)" "CreateFailed" $_.Exception.Message
        return $null
    }
}
