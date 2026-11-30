# Mail troubleshooting: message trace, mailbox size and archive, inbox rules,
# deleted-item recovery, quarantine, and email apps & devices.
# The helpers here are also used by AdvancedManagement.ps1.

# ── Helpers ──

# Exchange only gives an admin the cmdlets their roles allow, so a missing cmdlet means a missing role
function Assert-AdminCommand([string]$Command, [string]$Role) {
    if (-not (Get-Command $Command -ErrorAction SilentlyContinue)) {
        throw "Your admin account can't run $Command. It needs the $Role role; once it's assigned, sign out and back in."
    }
}

# "1.5 GB (1,610,612,736 bytes)" → 1610612736; "Unlimited" → $null
function ConvertTo-Bytes($Quantity) {
    if ($null -eq $Quantity) { return $null }
    if ($Quantity -is [long] -or $Quantity -is [int] -or $Quantity -is [double]) { return [long]$Quantity }
    if ("$Quantity" -match '\(([\d,.]+) bytes\)') { return [long]($Matches[1] -replace '[,.]', '') }
    return $null
}

function Format-Bytes($Bytes) {
    if ($null -eq $Bytes -or "$Bytes" -eq "") { return "" }
    $b = [double]$Bytes
    foreach ($unit in "B", "KB", "MB", "GB") {
        if ($b -lt 1024) { return "{0:0.#} {1}" -f $b, $unit }
        $b /= 1024
    }
    return "{0:0.##} TB" -f $b
}

function Format-When($Value) {
    if (-not $Value) { return "" }
    try { return ([datetime]$Value).ToLocalTime().ToString("g") } catch { return "$Value" }
}

# Start/end of a "Last N days/hours" picker
function Get-LookbackStart([string]$Choice) {
    if ($Choice -match '^(\d+) hour') { return (Get-Date).AddHours(-[int]$Matches[1]) }
    if ($Choice -match '^(\d+) day')  { return (Get-Date).AddDays(-[int]$Matches[1]) }
    throw "Unknown time range '$Choice'"
}

function Get-AcceptedDomainSet {
    Get-Cached "domains" {
        $__set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        Get-AcceptedDomain -ErrorAction SilentlyContinue | ForEach-Object { [void]$__set.Add("$($_.DomainName)") }
        , $__set
    }
}

function Test-ExternalAddress([string]$Address) {
    if ($Address -notmatch '@(.+)$') { return $false }
    return -not (Get-AcceptedDomainSet).Contains($Matches[1])
}

# Forward/redirect targets look like '"Bob" [SMTP:bob@fabrikam.com]' or '"Ann" [EX:/o=…]'
function Get-RuleAddresses($Rule) {
    foreach ($a in @($Rule.ForwardTo) + @($Rule.ForwardAsAttachmentTo) + @($Rule.RedirectTo)) {
        if (-not "$a") { continue }
        if ("$a" -match 'SMTP:([^\]\s]+)') { $Matches[1] }
        elseif ("$a" -match '^[^\s"]+@[^\s"]+$') { "$a" }
        else { ("$a" -replace '\s*\[EX:.*$', '').Trim('"', ' ') }
    }
}

# Why an inbox rule looks risky (the usual signs of a compromised account); empty = nothing unusual
$HiddenRuleFolders = "RSS Feeds|RSS Subscriptions|Conversation History|Archive|Deleted Items|Junk Email|Notes"
function Get-InboxRuleFlags($Rule) {
    $flags = [System.Collections.Generic.List[string]]::new()
    foreach ($addr in (Get-RuleAddresses $Rule)) {
        if (Test-ExternalAddress $addr) { $flags.Add("sends mail outside to $addr") }
    }
    if ($Rule.DeleteMessage -or $Rule.SoftDeleteMessage) { $flags.Add("deletes messages") }
    if ("$($Rule.MoveToFolder)" -match "($HiddenRuleFolders)\s*$") { $flags.Add("moves mail to $($Matches[1]), where it's easy to miss") }
    if ("$($Rule.Name)" -match '^[\W_]{0,3}$') { $flags.Add("has a blank or punctuation-only name") }
    return , $flags
}

function Get-RuleId($Rule) { if ($Rule.RuleIdentity) { "$($Rule.RuleIdentity)" } else { "$($Rule.Name)" } }

function Format-RuleSummary($Rule) {
    $text = ("$($Rule.Description)" -replace '\s+', ' ').Trim()
    if (-not $text) { $text = "$($Rule.Name)" }
    if ($text.Length -gt 240) { $text = $text.Substring(0, 240) + "…" }
    return $text
}

# Email apps a mailbox can use (Set-CASMailbox switches). SMTP sending is stored inverted.
$MailApps = [ordered]@{
    "Outlook on the web" = "OWAEnabled"
    "Outlook desktop"    = "MAPIEnabled"
    "Mobile phone sync"  = "ActiveSyncEnabled"
    "POP"                = "PopEnabled"
    "IMAP"               = "ImapEnabled"
    "SMTP sending"       = "SmtpClientAuthenticationDisabled"
}
function Get-MailAppState($Cas, [string]$App) {
    $prop = $MailApps[$App]
    $value = $Cas.$prop
    if ($prop -eq "SmtpClientAuthenticationDisabled") {
        if ($null -eq $value -or "$value" -eq "") { return "Default" }
        return $(if ($value) { "Off" } else { "On" })
    }
    return $(if ($value) { "On" } else { "Off" })
}
function Get-MailAppSetting([string]$App, [bool]$On) {
    $prop = $MailApps[$App]
    if ($prop -eq "SmtpClientAuthenticationDisabled") { return @{ $prop = -not $On } }
    return @{ $prop = $On }
}

function Get-MailDevices([string]$Mailbox) {
    @(Get-EXOMobileDeviceStatistics -Mailbox $Mailbox -ErrorAction SilentlyContinue)
}
function Format-DeviceName($Device) {
    $name = @($Device.DeviceFriendlyName, $Device.DeviceModel, $Device.DeviceType) | Where-Object { "$_" } | Select-Object -First 1
    if ($name) { "$name" } else { "$($Device.DeviceId)" }
}

# ── Message trace ──

$TraceStatuses = @("Any", "Delivered", "Failed", "Pending", "Quarantined", "FilteredAsSpam", "Expanded")

Register-AdminOperation @{
    Id = "msg-trace"; Category = "Mail troubleshooting"; Title = "Message trace"; Icon = "trace"
    Description = "Find out what happened to an email: delivered, failed, quarantined or filtered as spam, with the reason. Covers the last 90 days, 10 days per search."
    ReadOnly = $true
    Columns = @{ User = "Sender"; Target = "Recipient"; Message = "Subject" }
    Fields = @(
        @{ Name = "Sender"; Label = "From"; Type = "email"; Lookup = "people"; Help = "Leave blank for any sender." }
        @{ Name = "Recipient"; Label = "To"; Type = "email"; Lookup = "people"; Help = "Leave blank for any recipient." }
        @{ Name = "Subject"; Label = "Subject contains"; Type = "text" }
        @{ Name = "Range"; Label = "Sent in the last"; Type = "select"; Options = @("1 hour", "24 hours", "2 days", "7 days", "10 days", "Custom dates"); Default = "2 days" }
        @{ Name = "Start"; Label = "From date (custom)"; Type = "datetime" }
        @{ Name = "End"; Label = "To date (custom)"; Type = "datetime"; Help = "Leave blank for now." }
        @{ Name = "Status"; Label = "Delivery status"; Type = "select"; Options = $TraceStatuses; Default = "Any" }
        @{ Name = "MessageId"; Label = "Message ID"; Type = "text"; Help = "Optional. From the message headers, e.g. <abc123@mail.example.com>." }
        @{ Name = "Explain"; Label = "Explain failures (reads delivery details for up to 25 problem messages)"; Type = "toggle"; Default = $true }
    )
    Guide = @{
        How = "Searches Exchange Online's message tracking log for messages that match the sender, recipient, subject and dates you give. Each row is one message to one recipient, so a message sent to five people shows five rows. When 'Explain failures' is on, the delivery details of failed, quarantined, spam-filtered and pending messages are read too, and the final event (for example 'Fail: 550 5.1.1 recipient not found') goes in the Reason column."
        Results = @(
            @{ Status = "Delivered"; Meaning = "Reached the recipient's mailbox. If they can't find it, check their Junk Email folder and inbox rules." }
            @{ Status = "Failed"; Meaning = "Not delivered. The Reason column has the error, such as an unknown recipient, a full mailbox or a blocked sender." }
            @{ Status = "Quarantined"; Meaning = "Held by a protection policy. Release it with Quarantine." }
            @{ Status = "FilteredAsSpam"; Meaning = "Delivered to Junk Email, or held as spam." }
            @{ Status = "Pending"; Meaning = "Still being delivered or being retried. Check again in a few minutes." }
            @{ Status = "Expanded"; Meaning = "Sent to a distribution group and expanded to its members. Trace a member to follow it further." }
        )
        Tips = @(
            "New messages take 5–10 minutes to appear in a trace.",
            "Only 10 days can be searched at a time, going back up to 90 days. Use Custom dates for older mail.",
            "Search by sender alone to see everything someone sent, which helps when an account is sending spam.",
            "Up to 5,000 messages are shown. Add a recipient or subject to narrow a busy search.",
            "Export the results to Excel to share them with the person who reported the problem."
        )
        Cmdlets = @("Get-MessageTraceV2", "Get-MessageTraceDetailV2")
        Role = "Message Tracking (included in Organization Management, Compliance Management and View-Only Organization Management)"
    }
    Process = {
        param($Options, $DryRun)
        if (-not ($Options.Sender -or $Options.Recipient -or $Options.Subject -or $Options.MessageId)) { throw "Enter a sender, recipient, subject or message ID to search for." }
        foreach ($f in "Sender", "Recipient") {
            if ($Options[$f] -and -not (Test-EmailAddress $Options[$f])) { throw "'$($Options[$f])' isn't a valid email address." }
        }
        $end = Get-Date
        if ($Options.Range -eq "Custom dates") {
            if (-not $Options.Start) { throw "Pick a From date for a custom range." }
            $start = [datetime]$Options.Start
            if ($Options.End) { $end = [datetime]$Options.End }
        } else { $start = Get-LookbackStart $Options.Range }
        if ($start -ge $end) { throw "The From date must be before the To date." }
        if ($start -lt (Get-Date).AddDays(-90)) { throw "Message trace only goes back 90 days." }
        if (($end - $start).TotalDays -gt 10.01) { throw "Search at most 10 days at a time." }

        $v2 = [bool](Get-Command Get-MessageTraceV2 -ErrorAction SilentlyContinue)
        $traceCmd = if ($v2) { "Get-MessageTraceV2" } else { "Get-MessageTrace" }
        Assert-AdminCommand $traceCmd "Message Tracking"
        $params = @{ StartDate = $start; EndDate = $end; ErrorAction = "Stop" }
        if ($Options.Sender)    { $params.SenderAddress = $Options.Sender }
        if ($Options.Recipient) { $params.RecipientAddress = $Options.Recipient }
        if ($Options.MessageId) { $params.MessageId = $Options.MessageId }
        if ($Options.Status -ne "Any") { $params.Status = $Options.Status }
        if ($v2) {
            if ($Options.Subject) { $params.Subject = $Options.Subject; $params.SubjectFilterType = "Contains" }
            $params.ResultSize = 5000
        } else { $params.PageSize = 5000 }

        Write-OpLog "Searching $($start.ToString('g')) – $($end.ToString('g'))…" "muted"
        $rows = @(& $traceCmd @params)
        if (-not $v2 -and $Options.Subject) {
            $rows = @($rows | Where-Object { "$($_.Subject)".IndexOf($Options.Subject, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
        }
        Write-OpLog "$($rows.Count) message(s) found" "ok"
        if ($rows.Count -ge 5000) { Write-OpLog "Showing the first 5,000. Add a recipient or subject to narrow the search." "warn" }
        if (-not $rows.Count) {
            Add-OpResult $Options.Sender $Options.Recipient "Info" "No messages match. New mail takes 5–10 minutes to appear in a trace."
            return
        }

        $detailCmd = if ($v2) { "Get-MessageTraceDetailV2" } else { "Get-MessageTraceDetail" }
        $explained = 0
        $i = 0
        $sorted = @($rows | Sort-Object { [datetime]$_.Received } -Descending)
        foreach ($m in $sorted) {
            $i++
            if ($i % 200 -eq 0) { Set-OpProgress $i $sorted.Count "Listing messages" }
            $status = "$($m.Status)"
            $reason = ""
            if ($Options.Explain -and $status -in @("Failed", "Quarantined", "FilteredAsSpam", "Pending") -and $explained -lt 25) {
                $explained++
                Set-OpProgress $i $sorted.Count "Reading delivery details"
                try {
                    $events = @(& $detailCmd -MessageTraceId $m.MessageTraceId -RecipientAddress $m.RecipientAddress -ErrorAction Stop)
                    $last = $events | Where-Object { "$($_.Event)" -notin @("Receive", "Submit") } | Select-Object -Last 1
                    if ($last) { $reason = "$($last.Event): $($last.Detail)" }
                } catch { $reason = "Couldn't read the delivery details: $($_.Exception.Message)" }
            }
            Add-OpResult "$($m.SenderAddress)" "$($m.RecipientAddress)" $status "$($m.Subject)" ([ordered]@{
                Received = Format-When $m.Received
                Size     = Format-Bytes (ConvertTo-Bytes $m.Size)
                FromIP   = "$($m.FromIP)"
                Reason   = $reason
            })
        }
        Set-OpProgress $sorted.Count $sorted.Count "Done"
    }
}

# ── Mailbox size & archive ──

Register-AdminOperation @{
    Id = "mbx-size"; Category = "Mail troubleshooting"; Title = "Mailbox size & archive"; Icon = "gauge"
    Description = "See how full mailboxes are, how much sits in Recoverable Items and whether the archive is on. Turn the archive on for mailboxes that are filling up."
    Columns = @{ Target = "Mailbox" }
    Fields = @(
        @{ Name = "Mailboxes"; Label = "Mailboxes"; Type = "list"; Lookup = "mailboxes"; Help = "Leave blank to check every user and shared mailbox. That can take several minutes in a large organization." }
        @{ Name = "Report"; Label = "Show"; Type = "select"; Options = @("Every mailbox checked", "80% full or more", "95% full or more"); Default = "Every mailbox checked" }
        @{ Name = "Action"; Label = "Action"; Type = "select"; Options = @("Check only", "Turn on archive"); Default = "Check only" }
    )
    Guide = @{
        How = "Reads each mailbox's size and item count and compares them with its 'prohibit send' quota, the point where the person can no longer send mail. It also shows the space used by Recoverable Items (deleted mail kept for recovery and holds) and the archive's status and size. With 'Turn on archive', mailboxes without an archive get one. Exchange then moves older mail into it according to the mailbox's retention policy, which by default moves mail older than two years."
        Results = @(
            @{ Status = "Healthy"; Meaning = "Under 90% of the quota." }
            @{ Status = "NearlyFull"; Meaning = "90% or more. Turn the archive on, or have them empty Deleted Items and large attachments." }
            @{ Status = "OverQuota"; Meaning = "At or over the quota. The person can't send mail until space is freed." }
            @{ Status = "ArchiveEnabled"; Meaning = "The archive was turned on just now." }
        )
        Tips = @(
            "Most mailboxes have a 50 GB or 100 GB quota, depending on the license.",
            "A large Recoverable Items figure usually means a hold. It doesn't count against the main quota but has its own 30 GB or 100 GB limit.",
            "The archive needs Exchange Online Plan 2, an E3/E5 license, or the Exchange Online Archiving add-on. Shared mailboxes need a license for an archive.",
            "Older mail isn't moved into a new archive straight away. The background assistant can take up to 7 days.",
            "Turning on an archive can't be undone from this app."
        )
        Cmdlets = @("Get-EXOMailbox", "Get-EXOMailboxStatistics", "Enable-Mailbox -Archive")
    }
    Process = {
        param($Options, $DryRun)
        $enable = $Options.Action -eq "Turn on archive"
        $names = @($Options.Mailboxes)
        if (-not $names.Count) {
            if ($enable) { throw "List the mailboxes to turn the archive on for." }
            Write-OpLog "Listing every user and shared mailbox…" "muted"
            $names = @(Get-EXOMailbox -RecipientTypeDetails UserMailbox, SharedMailbox -ResultSize Unlimited -ErrorAction Stop | ForEach-Object { "$($_.PrimarySmtpAddress)" })
            Write-OpLog "$($names.Count) mailbox(es) to check" "info"
        }
        $minPct = switch ($Options.Report) { "80% full or more" { 80 } "95% full or more" { 95 } default { 0 } }
        $tally = @{ hidden = 0 }
        Invoke-ForEachItem $names {
            param($name)
            $mbx = Get-EXOMailbox -Identity $name -Properties ProhibitSendQuota, ArchiveStatus, ArchiveGuid, AutoExpandingArchiveEnabled -ErrorAction SilentlyContinue
            if (-not $mbx) { Add-OpResult "" $name "MailboxNotFound" "No mailbox matches"; return }
            $addr = "$($mbx.PrimarySmtpAddress)"
            $stats = Get-EXOMailboxStatistics -Identity $addr -ErrorAction Stop
            $used = ConvertTo-Bytes $stats.TotalItemSize
            $quota = ConvertTo-Bytes $mbx.ProhibitSendQuota
            $pct = if ($quota -and $null -ne $used) { [math]::Round(100.0 * $used / $quota) } else { $null }
            $hasArchive = "$($mbx.ArchiveStatus)" -eq "Active" -or ("$($mbx.ArchiveGuid)" -and "$($mbx.ArchiveGuid)" -ne [guid]::Empty.ToString())
            $archive = "None"
            if ($hasArchive) {
                $a = Get-EXOMailboxStatistics -Identity $addr -Archive -ErrorAction SilentlyContinue
                $archive = "On$(if ($mbx.AutoExpandingArchiveEnabled) { ' (auto-expanding)' }), $(Format-Bytes (ConvertTo-Bytes $a.TotalItemSize)) used"
            }
            if (-not $enable -and $null -ne $pct -and $pct -lt $minPct) { $tally.hidden++; return }

            $extra = [ordered]@{
                Used             = Format-Bytes $used
                Quota            = if ($quota) { Format-Bytes $quota } else { "Unlimited" }
                PercentFull      = if ($null -ne $pct) { "$pct%" } else { "" }
                Items            = "$($stats.ItemCount)"
                RecoverableItems = Format-Bytes (ConvertTo-Bytes $stats.TotalDeletedItemSize)
                Archive          = $archive
            }
            if ($enable) {
                if ($hasArchive) { Add-OpResult "" $addr "Unchanged" "Archive is already on" $extra; return }
                if ($DryRun) { Add-OpResult "" $addr "WouldUpdate" "Archive will be turned on" $extra; return }
                Enable-Mailbox -Identity $addr -Archive -ErrorAction Stop | Out-Null
                $extra.Archive = "On (just enabled)"
                Add-OpResult "" $addr "ArchiveEnabled" "Archive turned on. Older mail moves there over the next few days." $extra
                return
            }
            $status, $message = if ($null -eq $pct) { "Healthy", "No quota set" }
                elseif ($pct -ge 100) { "OverQuota", "Full: can't send mail until space is freed" }
                elseif ($pct -ge 90) { "NearlyFull", "$pct% full" }
                else { "Healthy", "$pct% full" }
            if ($status -ne "Healthy" -and -not $hasArchive) { $message += ". Turning on the archive will help." }
            Add-OpResult "" $addr $status $message $extra
        }
        if ($tally.hidden) { Write-OpLog "$($tally.hidden) mailbox(es) under $minPct% not shown" "muted" }
    }
}

# ── Inbox rules ──

Register-AdminOperation @{
    Id = "inbox-rules"; Category = "Mail troubleshooting"; Title = "Inbox rules"; Icon = "rules"
    Description = "List a mailbox's inbox rules and flag risky ones (forwarding outside, deleting or hiding mail). Turn rules off or on, or delete them."
    DangerWhen = @{ Action = "Delete" }
    Columns = @{ User = "Mailbox"; Target = "Rule"; Message = "What it does" }
    Fields = @(
        @{ Name = "Mailboxes"; Label = "Mailboxes"; Type = "list"; Lookup = "mailboxes"; Required = $true }
        @{ Name = "Action"; Label = "Action"; Type = "select"; Options = @("List", "Turn off", "Turn on", "Delete"); Default = "List" }
        @{ Name = "Which"; Label = "Which rules"; Type = "select"; Options = @("Flagged rules only", "Rules named below", "All rules"); Default = "Flagged rules only"; Help = "Used when turning rules off or on, or deleting." }
        @{ Name = "RuleNames"; Label = "Rule names"; Type = "list"; Help = "Exact names from the List results." }
    )
    Guide = @{
        How = "Reads the server-side inbox rules on each mailbox (the ones created in Outlook or Outlook on the web) and checks each against the patterns attackers use after taking over an account. Flagged rules forward or redirect mail outside your domains, delete messages, move mail into folders nobody looks at (RSS Feeds, Conversation History, Archive, Deleted Items, Junk Email), or have a blank or punctuation-only name. Turning a rule off keeps it so the person can review it. Deleting removes it for good."
        Results = @(
            @{ Status = "Rule"; Meaning = "A rule that doesn't match any risky pattern." }
            @{ Status = "Flagged"; Meaning = "Matches a risky pattern. The Flags column says why. Check with the person before assuming it's malicious." }
            @{ Status = "Updated"; Meaning = "The rule was turned off or on." }
            @{ Status = "Deleted"; Meaning = "The rule was removed." }
        )
        Tips = @(
            "Run List first and send the results to Excel as a record before changing anything.",
            "Forwarding can also be set on the mailbox itself rather than in a rule. Check Email forwarding as well.",
            "Rules that exist only in the Outlook desktop app (client-only rules) aren't listed. They run only while Outlook is open.",
            "If an account was compromised, use Compromised account check under Advanced management. It covers rules, forwarding, delegates and devices together."
        )
        Cmdlets = @("Get-InboxRule", "Disable-InboxRule", "Enable-InboxRule", "Remove-InboxRule", "Get-AcceptedDomain")
    }
    Process = {
        param($Options, $DryRun)
        $action = $Options.Action
        if ($action -ne "List" -and $Options.Which -eq "Rules named below" -and -not $Options.RuleNames.Count) { throw "Enter the rule names to $($action.ToLower())." }
        Invoke-ForEachItem $Options.Mailboxes {
            param($name)
            $mbx = Resolve-Mailbox $name
            if (-not $mbx) { Add-OpResult $name "" "MailboxNotFound" "No mailbox matches"; return }
            $addr = "$($mbx.PrimarySmtpAddress)"
            $rules = @(Get-InboxRule -Mailbox $addr -ErrorAction Stop)
            Write-OpLog "$($addr): $($rules.Count) rule(s)" "info"
            if (-not $rules.Count) { Add-OpResult $addr "" "Info" "No inbox rules"; return }

            if ($action -eq "List") {
                foreach ($rule in $rules) {
                    $flags = Get-InboxRuleFlags $rule
                    Add-OpResult $addr "$($rule.Name)" $(if ($flags.Count) { "Flagged" } else { "Rule" }) (Format-RuleSummary $rule) ([ordered]@{
                        Enabled = if ($rule.Enabled) { "Yes" } else { "No" }
                        Flags   = $flags -join "; "
                    })
                }
                return
            }

            $chosen = switch ($Options.Which) {
                "All rules"         { $rules }
                "Rules named below" { $rules | Where-Object { "$($_.Name)" -in $Options.RuleNames } }
                default             { $rules | Where-Object { (Get-InboxRuleFlags $_).Count } }
            }
            if ($Options.Which -eq "Rules named below") {
                foreach ($n in $Options.RuleNames) {
                    if (-not ($rules | Where-Object { "$($_.Name)" -eq $n })) { Add-OpResult $addr $n "NotFound" "No rule with this name" }
                }
            }
            if (-not @($chosen).Count) { Add-OpResult $addr "" "Unchanged" "No rules to $($action.ToLower())"; return }
            foreach ($rule in @($chosen)) {
                $rid = Get-RuleId $rule
                try {
                    switch ($action) {
                        "Turn off" {
                            if (-not $rule.Enabled) { Add-OpResult $addr "$($rule.Name)" "Unchanged" "Already off"; continue }
                            if ($DryRun) { Add-OpResult $addr "$($rule.Name)" "WouldUpdate" "Will be turned off"; continue }
                            Disable-InboxRule -Mailbox $addr -Identity $rid -Confirm:$false -ErrorAction Stop
                            Add-OpResult $addr "$($rule.Name)" "Updated" "Turned off"
                        }
                        "Turn on" {
                            if ($rule.Enabled) { Add-OpResult $addr "$($rule.Name)" "Unchanged" "Already on"; continue }
                            if ($DryRun) { Add-OpResult $addr "$($rule.Name)" "WouldUpdate" "Will be turned on"; continue }
                            Enable-InboxRule -Mailbox $addr -Identity $rid -Confirm:$false -ErrorAction Stop
                            Add-OpResult $addr "$($rule.Name)" "Updated" "Turned on"
                        }
                        "Delete" {
                            if ($DryRun) { Add-OpResult $addr "$($rule.Name)" "WouldDelete" (Format-RuleSummary $rule); continue }
                            Remove-InboxRule -Mailbox $addr -Identity $rid -Confirm:$false -ErrorAction Stop
                            Add-OpResult $addr "$($rule.Name)" "Deleted" "Rule removed"
                        }
                    }
                } catch { Add-OpResult $addr "$($rule.Name)" "Failed" $_.Exception.Message }
            }
        }
    }
}

# ── Recover deleted email ──

$ItemTypes = [ordered]@{ "Email" = "IPM.Note"; "Calendar items" = "IPM.Appointment"; "Contacts" = "IPM.Contact"; "Tasks" = "IPM.Task"; "Everything" = $null }

Register-AdminOperation @{
    Id = "recover-items"; Category = "Mail troubleshooting"; Title = "Recover deleted email"; Icon = "recover"
    Description = "Find items someone deleted (even after emptying Deleted Items) and put them back where they were. Preview lists what was found; Apply restores it."
    Columns = @{ User = "Mailbox"; Target = "Back to folder"; Message = "Subject" }
    Fields = @(
        @{ Name = "Mailbox"; Label = "Mailbox"; Type = "email"; Lookup = "mailboxes"; Required = $true }
        @{ Name = "Subject"; Label = "Subject contains"; Type = "text"; Help = "Leave blank to list everything in the date range." }
        @{ Name = "ItemType"; Label = "Type"; Type = "select"; Options = @($ItemTypes.Keys); Default = "Email" }
        @{ Name = "Range"; Label = "Deleted in the last"; Type = "select"; Options = @("1 day", "7 days", "14 days", "30 days"); Default = "14 days" }
        @{ Name = "Limit"; Label = "At most"; Type = "select"; Options = @("50", "200", "1000"); Default = "200"; Help = "Items to find and restore in one run." }
    )
    Guide = @{
        How = "Deleted items go to Deleted Items first. When that's emptied, or the person presses Shift+Delete, they move to the hidden Recoverable Items folder and stay there for 14 days by default (up to 30). This tool searches both places by subject, type and deletion date. Preview lists every match with the folder it came from. Apply puts each item back in that folder, or in the Inbox (Calendar, Contacts or Tasks for those types) if the folder no longer exists."
        Results = @(
            @{ Status = "WouldRestore"; Meaning = "Found. Apply will put it back." }
            @{ Status = "Restored"; Meaning = "Back in the mailbox. The person may need to refresh Outlook." }
        )
        Tips = @(
            "Items past the retention window are gone, unless the mailbox is on hold. Litigation hold & retention under Advanced management shows the window.",
            "Narrow the search with a subject word to restore only what's needed. Restoring a whole folder's worth of deleted mail is hard to undo.",
            "Restored items keep their original dates and appear in their old folder, not at the top of the Inbox."
        )
        Cmdlets = @("Get-RecoverableItems", "Restore-RecoverableItems")
        Role = "Mailbox Import Export (not included in Organization Management by default)"
    }
    Process = {
        param($Options, $DryRun)
        Assert-AdminCommand "Get-RecoverableItems" "Mailbox Import Export"
        $mbx = Resolve-Mailbox $Options.Mailbox
        if (-not $mbx) { Add-OpResult $Options.Mailbox "" "MailboxNotFound" "No mailbox matches"; return }
        $addr = "$($mbx.PrimarySmtpAddress)"
        $params = @{ Identity = $addr; FilterStartTime = Get-LookbackStart $Options.Range; FilterEndTime = Get-Date; ResultSize = [int]$Options.Limit; ErrorAction = "Stop" }
        if ($Options.Subject) { $params.SubjectContains = $Options.Subject }
        if ($ItemTypes[$Options.ItemType]) { $params.FilterItemType = $ItemTypes[$Options.ItemType] }
        $items = @(Get-RecoverableItems @params)
        Write-OpLog "$($items.Count) deleted item(s) found" "ok"
        if (-not $items.Count) { Add-OpResult $addr "" "Info" "Nothing found. Items older than the retention window (14 days by default) can't be recovered."; return }
        $n = 0
        foreach ($item in $items) {
            $n++
            Set-OpProgress ($n - 1) $items.Count "$($item.Subject)"
            $folder = if ($item.OriginalFolderExists -eq $false) { "Default folder (original was deleted)" } else { "$($item.LastParentPath)" }
            $extra = [ordered]@{ Deleted = Format-When $item.LastModifiedTime; Type = "$($item.ItemClass)" -replace '^IPM\.', ''; FoundIn = "$($item.SourceFolder)" }
            if ($DryRun) { Add-OpResult $addr $folder "WouldRestore" "$($item.Subject)" $extra; continue }
            try {
                Restore-RecoverableItems -Identity $addr -EntryID $item.EntryID -ErrorAction Stop | Out-Null
                Add-OpResult $addr $folder "Restored" "$($item.Subject)" $extra
            } catch { Add-OpResult $addr $folder "Failed" "$($item.Subject): $($_.Exception.Message)" $extra }
        }
        Set-OpProgress $items.Count $items.Count "Done"
    }
}

# ── Quarantine ──

$QuarantineReasons = [ordered]@{ "Any" = $null; "Spam" = "Spam"; "Bulk" = "Bulk"; "Phishing" = "Phish"; "High-confidence phishing" = "HighConfPhish"; "Malware" = "Malware"; "Mail flow rule" = "TransportRule"; "Blocked file type" = "FileTypeBlock" }

Register-AdminOperation @{
    Id = "quarantine"; Category = "Mail troubleshooting"; Title = "Quarantine"; Icon = "quarantine"
    Description = "Find email held in quarantine and release it to the people it was sent to. Malware and high-confidence phishing are only released when you allow it."
    DangerWhen = @{ AllowDangerous = $true }
    Columns = @{ User = "Sender"; Target = "Recipients"; Message = "Subject" }
    Fields = @(
        @{ Name = "Recipient"; Label = "To"; Type = "email"; Lookup = "people" }
        @{ Name = "Sender"; Label = "From"; Type = "email" }
        @{ Name = "Subject"; Label = "Subject contains"; Type = "text" }
        @{ Name = "Range"; Label = "Received in the last"; Type = "select"; Options = @("1 day", "2 days", "7 days", "14 days", "30 days"); Default = "7 days" }
        @{ Name = "Reason"; Label = "Quarantined as"; Type = "select"; Options = @($QuarantineReasons.Keys); Default = "Any" }
        @{ Name = "Action"; Label = "Action"; Type = "select"; Options = @("Find", "Release"); Default = "Find" }
        @{ Name = "ReportFalsePositive"; Label = "Also report released mail to Microsoft as not junk"; Type = "toggle"; Default = $false }
        @{ Name = "AllowDangerous"; Label = "Allow releasing malware and high-confidence phishing"; Type = "toggle"; Default = $false; Help = "Only when you're sure the message is safe. Applying then needs typed confirmation." }
    )
    Guide = @{
        How = "Lists messages Microsoft Defender for Office 365 or Exchange Online Protection is holding in quarantine for the recipient, sender or subject you give, with the reason it was held and when it expires. With Release, each message goes to all of its original recipients. Messages held as malware or high-confidence phishing are skipped unless you turn on the 'Allow releasing' switch."
        Results = @(
            @{ Status = "Quarantined"; Meaning = "Being held. The Reason and Expires columns say why and until when." }
            @{ Status = "WouldRelease"; Meaning = "Apply will release it." }
            @{ Status = "Released"; Meaning = "Released to its recipients. It arrives within a few minutes." }
            @{ Status = "Skipped"; Meaning = "Malware or high-confidence phishing. Not released without the 'Allow releasing' switch." }
        )
        Tips = @(
            "Quarantined mail is kept for 15 days by default (up to 30), then deleted.",
            "If a message isn't here, Message trace shows whether it was delivered, failed or sent to Junk Email.",
            "Reporting a false positive helps Microsoft's filters learn, but doesn't change your policies. To always allow a sender, use the Tenant Allow/Block List in the Defender portal.",
            "Release can't be undone. A released message lands in the inbox like any other email."
        )
        Cmdlets = @("Get-QuarantineMessage", "Release-QuarantineMessage")
        Role = "Quarantine Administrator, Security Administrator or Organization Management"
    }
    Process = {
        param($Options, $DryRun)
        Assert-AdminCommand "Get-QuarantineMessage" "Quarantine Administrator or Security Administrator"
        if (-not ($Options.Recipient -or $Options.Sender -or $Options.Subject)) { throw "Enter a recipient, sender or subject to search for." }
        $params = @{ StartReceivedDate = Get-LookbackStart $Options.Range; EndReceivedDate = Get-Date; PageSize = 1000; ErrorAction = "Stop" }
        if ($Options.Recipient) { $params.RecipientAddress = $Options.Recipient }
        if ($Options.Sender)    { $params.SenderAddress = $Options.Sender }
        if ($Options.Subject)   { $params.Subject = $Options.Subject }
        if ($QuarantineReasons[$Options.Reason]) { $params.QuarantineTypes = $QuarantineReasons[$Options.Reason] }
        $found = [System.Collections.Generic.List[object]]::new()
        for ($page = 1; $page -le 5; $page++) {
            $batch = @(Get-QuarantineMessage @params -Page $page)
            foreach ($m in $batch) { $found.Add($m) }
            if ($batch.Count -lt 1000) { break }
        }
        Write-OpLog "$($found.Count) quarantined message(s) found" "ok"
        if (-not $found.Count) { Add-OpResult $Options.Sender $Options.Recipient "Info" "Nothing in quarantine matches. Try Message trace."; return }

        $release = $Options.Action -eq "Release"
        $n = 0
        foreach ($m in $found) {
            $n++
            Set-OpProgress ($n - 1) $found.Count "$($m.Subject)"
            $type = if ($m.QuarantineTypes) { "$($m.QuarantineTypes)" } else { "$($m.Type)" }
            $recipients = @($m.RecipientAddress) -join ", "
            $extra = [ordered]@{ Received = Format-When $m.ReceivedTime; Reason = $type; Expires = Format-When $m.Expires; Policy = "$($m.PolicyName)" }
            $released = "$($m.ReleaseStatus)" -match '^Released$' -or $m.Released -eq $true
            if (-not $release) {
                Add-OpResult "$($m.SenderAddress)" $recipients $(if ($released) { "Released" } else { "Quarantined" }) "$($m.Subject)" $extra
                continue
            }
            if ($released) { Add-OpResult "$($m.SenderAddress)" $recipients "Unchanged" "Already released: $($m.Subject)" $extra; continue }
            if ($type -match 'Malware|HighConf|High Confidence' -and -not $Options.AllowDangerous) {
                Add-OpResult "$($m.SenderAddress)" $recipients "Skipped" "$type isn't released unless 'Allow releasing malware and high-confidence phishing' is on" $extra
                continue
            }
            if ($DryRun) { Add-OpResult "$($m.SenderAddress)" $recipients "WouldRelease" "$($m.Subject)" $extra; continue }
            try {
                $rp = @{ Identity = $m.Identity; ReleaseToAll = $true; ErrorAction = "Stop" }
                if ($Options.ReportFalsePositive) { $rp.ReportFalsePositive = $true }
                Release-QuarantineMessage @rp | Out-Null
                Add-OpResult "$($m.SenderAddress)" $recipients "Released" "$($m.Subject)" $extra
            } catch { Add-OpResult "$($m.SenderAddress)" $recipients "Failed" "$($m.Subject): $($_.Exception.Message)" $extra }
        }
        Set-OpProgress $found.Count $found.Count "Done"
    }
}

# ── Email apps & devices ──

Register-AdminOperation @{
    Id = "mail-apps"; Category = "Mail troubleshooting"; Title = "Email apps & devices"; Icon = "devices"
    Description = "See which email apps (Outlook, phone sync, POP, IMAP, SMTP) a mailbox can use and which phones are synced. Turn apps on or off, or remove a device."
    DangerWhen = @{ Action = "Remove devices" }
    Columns = @{ User = "Mailbox"; Target = "App or device" }
    Fields = @(
        @{ Name = "Mailboxes"; Label = "Mailboxes"; Type = "list"; Lookup = "mailboxes"; Required = $true }
        @{ Name = "Action"; Label = "Action"; Type = "select"; Options = @("Show settings & devices", "Turn on", "Turn off", "Remove devices"); Default = "Show settings & devices" }
        @{ Name = "Apps"; Label = "Apps (for Turn on / Turn off)"; Type = "checks"; Options = @($MailApps.Keys); Default = @("POP", "IMAP") }
        @{ Name = "Devices"; Label = "Devices to remove"; Type = "list"; Help = "Device names or IDs from the Show results." }
    )
    Guide = @{
        How = "Shows the email protocols each mailbox can use, read from its client access settings: Outlook on the web, Outlook desktop (MAPI), mobile phone sync (Exchange ActiveSync, used by the Mail apps on iPhone and Android), POP, IMAP and authenticated SMTP sending (used by scanners, printers and older apps). Every phone or tablet that has synced the mailbox is listed with its model, OS, app and last sync time. Turning an app off stops new connections within about an hour. Removing a device deletes its sync partnership, but the device can sync again unless mobile sync is turned off."
        Results = @(
            @{ Status = "Found"; Meaning = "Mailbox settings. Each app shows On, Off or Default (follows the organization setting)." }
            @{ Status = "Device"; Meaning = "A phone or tablet synced to the mailbox." }
            @{ Status = "Updated"; Meaning = "Apps were turned on or off." }
            @{ Status = "Removed"; Meaning = "The device's sync partnership was deleted." }
        )
        Tips = @(
            "Turning off Outlook desktop disconnects Outlook for Windows and Mac. Use it only if you mean to.",
            "POP and IMAP are rarely needed and are a common route for password-spray attacks. Many organizations turn them off for everyone.",
            "SMTP sending is often needed by multifunction printers and line-of-business apps that send mail. Check before turning it off.",
            "Removing a device isn't a remote wipe. To wipe a lost phone, use Intune or the Microsoft 365 admin center."
        )
        Cmdlets = @("Get-EXOCASMailbox", "Set-CASMailbox", "Get-EXOMobileDeviceStatistics", "Remove-MobileDevice")
    }
    Process = {
        param($Options, $DryRun)
        $action = $Options.Action
        if ($action -in @("Turn on", "Turn off") -and -not $Options.Apps.Count) { throw "Pick at least one app to $($action.ToLower())." }
        if ($action -eq "Remove devices" -and -not $Options.Devices.Count) { throw "Enter the devices to remove (names or IDs from Show settings & devices)." }
        Invoke-ForEachItem $Options.Mailboxes {
            param($name)
            $mbx = Resolve-Mailbox $name
            if (-not $mbx) { Add-OpResult $name "" "MailboxNotFound" "No mailbox matches"; return }
            $addr = "$($mbx.PrimarySmtpAddress)"
            switch ($action) {
                "Show settings & devices" {
                    $cas = Get-EXOCASMailbox -Identity $addr -Properties SmtpClientAuthenticationDisabled -ErrorAction Stop
                    $extra = [ordered]@{}
                    foreach ($app in $MailApps.Keys) { $extra[$app] = Get-MailAppState $cas $app }
                    $off = @($MailApps.Keys | Where-Object { $extra[$_] -eq "Off" })
                    Add-OpResult $addr "Email apps" "Found" $(if ($off.Count) { "Off: $($off -join ', ')" } else { "Every app allowed" }) $extra
                    foreach ($d in (Get-MailDevices $addr)) {
                        Add-OpResult $addr (Format-DeviceName $d) "Device" "$($d.DeviceOS) · $($d.ClientType)" ([ordered]@{
                            DeviceId  = "$($d.DeviceId)"
                            LastSync  = Format-When $d.LastSuccessSync
                            FirstSync = Format-When $d.FirstSyncTime
                            Access    = "$($d.DeviceAccessState)"
                        })
                    }
                }
                { $_ -in @("Turn on", "Turn off") } {
                    $on = $action -eq "Turn on"
                    $cas = Get-EXOCASMailbox -Identity $addr -Properties SmtpClientAuthenticationDisabled -ErrorAction Stop
                    $params = @{}
                    $changes = foreach ($app in $Options.Apps) {
                        if (-not $MailApps.Contains($app)) { continue }
                        $now = Get-MailAppState $cas $app
                        if ($now -eq $(if ($on) { "On" } else { "Off" })) { continue }
                        $params += Get-MailAppSetting $app $on
                        "$app $($now.ToLower()) → $(if ($on) { 'on' } else { 'off' })"
                    }
                    if (-not $params.Count) { Add-OpResult $addr "Email apps" "Unchanged" "Already $(if ($on) { 'on' } else { 'off' }): $($Options.Apps -join ', ')"; return }
                    if ($DryRun) { Add-OpResult $addr "Email apps" "WouldUpdate" ($changes -join "; "); return }
                    Set-CASMailbox -Identity $addr @params -ErrorAction Stop
                    Add-OpResult $addr "Email apps" "Updated" ($changes -join "; ")
                }
                "Remove devices" {
                    $devices = Get-MailDevices $addr
                    foreach ($wanted in $Options.Devices) {
                        $match = @($devices | Where-Object { $wanted -in @("$($_.DeviceId)", "$($_.DeviceFriendlyName)", "$($_.DeviceModel)", (Format-DeviceName $_)) })
                        if (-not $match.Count) { Add-OpResult $addr $wanted "NotFound" "No device with this name or ID on this mailbox"; continue }
                        foreach ($d in $match) {
                            $label = Format-DeviceName $d
                            if ($DryRun) { Add-OpResult $addr $label "WouldRemove" "Sync partnership will be deleted (last sync $(Format-When $d.LastSuccessSync))"; continue }
                            try {
                                Remove-MobileDevice -Identity $d.Identity -Confirm:$false -ErrorAction Stop
                                Add-OpResult $addr $label "Removed" "Removed. It can sync again unless mobile phone sync is turned off."
                            } catch { Add-OpResult $addr $label "Failed" $_.Exception.Message }
                        }
                    }
                }
            }
        }
    }
}
