# Advanced management: high-impact tools for incidents, legal and clean-up work.
# Compromised account check, deleted mailboxes, litigation hold & retention, group health.
# Uses the helpers in MailTroubleshooting.ps1. Every task here is Advanced (hidden until
# "Show advanced tasks" is on).

# ── Compromised account check ──

Register-AdminOperation @{
    Id = "compromise-check"; Category = "Advanced management"; Title = "Compromised account check"; Icon = "alert-user"; Advanced = $true
    Description = "Check a mailbox for the signs of a taken-over account: outside forwarding, risky inbox rules, unexpected delegates, new devices, a burst of sent mail and recent rule changes. Preview reports; Apply fixes what you switch on."
    Destructive = $true
    Columns = @{ User = "Mailbox"; Target = "Check"; Message = "Finding" }
    Fields = @(
        @{ Name = "User"; Label = "Mailbox to check"; Type = "email"; Lookup = "mailboxes"; Required = $true }
        @{ Name = "Lookback"; Label = "Look back"; Type = "select"; Options = @("1 day", "3 days", "7 days"); Default = "3 days"; Help = "For sent mail, new devices and the audit log." }
        @{ Name = "FixForwarding"; Label = "Stop mailbox forwarding"; Type = "toggle"; Default = $true }
        @{ Name = "FixRules"; Label = "Turn off flagged inbox rules"; Type = "toggle"; Default = $true }
        @{ Name = "FixProtocols"; Label = "Turn off POP, IMAP and SMTP sending"; Type = "toggle"; Default = $true }
        @{ Name = "FixDevices"; Label = "Remove devices first synced in the look-back period"; Type = "toggle"; Default = $false }
    )
    Guide = @{
        How = "Runs the Exchange side of a compromised-account investigation in one pass. It checks mailbox forwarding, inbox rules (with the same risk checks as Inbox rules), who has Full Access, Send As or Send on Behalf, which email apps are on, which devices synced recently, how much mail the account sent in the look-back period, and the audit log for rule, forwarding and permission changes and sign-in addresses. Preview only reports. Apply also turns off what you've switched on: forwarding, flagged rules, POP/IMAP/SMTP, and new devices. Nothing else is changed. Delegates are listed for you to review and remove with Remove mailbox access."
        Results = @(
            @{ Status = "Clear"; Meaning = "Nothing suspicious found for this check." }
            @{ Status = "Warning"; Meaning = "Needs attention: a likely sign of compromise." }
            @{ Status = "Info"; Meaning = "Worth reviewing, but often normal (delegates, sign-in addresses, protocols)." }
            @{ Status = "WouldUpdate"; Meaning = "Apply will fix this." }
            @{ Status = "Updated"; Meaning = "Fixed." }
            @{ Status = "Skipped"; Meaning = "Couldn't check: usually a missing role, such as View-Only Audit Logs for the audit log." }
        )
        Tips = @(
            "Do the identity steps first in Entra ID or the Microsoft 365 admin center: reset the password, revoke sessions (sign out everywhere) and check MFA methods. This tool doesn't change sign-in settings.",
            "The sent-mail check is a guide, not proof. 300+ messages or 100+ outside recipients in the period is flagged.",
            "Audit log entries can take 30 minutes to 24 hours to appear, so a recent change may not show up yet.",
            "Export the results to Excel before applying. They're a record for the incident ticket.",
            "Check whether the account was blocked from sending (restricted entities) in the Defender portal."
        )
        Cmdlets = @("Get-EXOMailbox", "Get-InboxRule", "Get-MailboxPermission", "Get-RecipientPermission", "Get-EXOCASMailbox", "Get-EXOMobileDeviceStatistics", "Get-MessageTraceV2", "Search-UnifiedAuditLog", "Set-Mailbox", "Disable-InboxRule", "Set-CASMailbox", "Remove-MobileDevice")
        Role = "Recipient Management, plus View-Only Audit Logs and Message Tracking for those checks"
    }
    Process = {
        param($Options, $DryRun)
        $mbx = Resolve-Mailbox $Options.User
        if (-not $mbx) { Add-OpResult $Options.User "" "MailboxNotFound" "No mailbox matches"; return }
        $addr = "$($mbx.PrimarySmtpAddress)"
        $since = Get-LookbackStart $Options.Lookback
        $check = { param($Name, $Status, $Message, $Extra) Add-OpResult $addr $Name $Status $Message $Extra }
        $total = 7
        $progress = @{ n = 0 }
        $next = { param($Label) Set-OpProgress $progress.n $total $Label; $progress.n++ }

        # 1. Mailbox forwarding
        & $next "Forwarding"
        try {
            $fwd = "$($mbx.ForwardingSmtpAddress)" -replace '^smtp:', ''
            if (-not $fwd -and $mbx.ForwardingAddress) { $fwd = "$($mbx.ForwardingAddress)" }
            if (-not $fwd) { & $check "Forwarding" "Clear" "Mailbox isn't forwarding" }
            else {
                $where = if (Test-ExternalAddress $fwd) { "outside the organization" } else { "inside the organization" }
                & $check "Forwarding" "Warning" "Forwards to $fwd ($where)$(if (-not $mbx.DeliverToMailboxAndForward) { ', without keeping a copy' })"
                if ($Options.FixForwarding) {
                    if ($DryRun) { & $check "Forwarding" "WouldUpdate" "Forwarding to $fwd will be stopped" }
                    else {
                        Set-Mailbox -Identity $addr -ForwardingSmtpAddress $null -ForwardingAddress $null -DeliverToMailboxAndForward $false -ErrorAction Stop
                        & $check "Forwarding" "Updated" "Stopped forwarding to $fwd"
                    }
                }
            }
        } catch { & $check "Forwarding" "Failed" $_.Exception.Message }

        # 2. Inbox rules
        & $next "Inbox rules"
        try {
            $rules = @(Get-InboxRule -Mailbox $addr -ErrorAction Stop)
            $flagged = @($rules | Where-Object { (Get-InboxRuleFlags $_).Count })
            if (-not $flagged.Count) { & $check "Inbox rules" "Clear" "$($rules.Count) rule(s), none risky" }
            foreach ($rule in $flagged) {
                $target = "Inbox rule: $($rule.Name)"
                & $check $target "Warning" "$((Get-InboxRuleFlags $rule) -join '; ')$(if (-not $rule.Enabled) { ' (rule is off)' })"
                if ($Options.FixRules -and $rule.Enabled) {
                    if ($DryRun) { & $check $target "WouldUpdate" "Rule will be turned off (kept for review)" }
                    else {
                        Disable-InboxRule -Mailbox $addr -Identity (Get-RuleId $rule) -Confirm:$false -ErrorAction Stop
                        & $check $target "Updated" "Rule turned off"
                    }
                }
            }
        } catch { & $check "Inbox rules" "Failed" $_.Exception.Message }

        # 3. Delegates
        & $next "Delegates"
        try {
            $delegates = [System.Collections.Generic.List[string]]::new()
            Get-MailboxPermission -Identity $addr -ErrorAction Stop |
                Where-Object { -not $_.IsInherited -and -not $_.Deny -and "$($_.User)" -notmatch '^NT AUTHORITY\\|^S-1-5' -and "$($_.AccessRights)" -match 'FullAccess' } |
                ForEach-Object { $delegates.Add("Full Access: $($_.User)") }
            Get-RecipientPermission -Identity $addr -ErrorAction SilentlyContinue |
                Where-Object { "$($_.Trustee)" -notmatch '^NT AUTHORITY\\|^S-1-5' -and "$($_.AccessRights)" -match 'SendAs' } |
                ForEach-Object { $delegates.Add("Send As: $($_.Trustee)") }
            foreach ($d in @($mbx.GrantSendOnBehalfTo)) { if ("$d") { $delegates.Add("Send on Behalf: $d") } }
            if (-not $delegates.Count) { & $check "Delegates" "Clear" "Nobody else has access" }
            foreach ($d in $delegates) { & $check "Delegates" "Info" "$d. Remove with Remove mailbox access if unexpected." }
        } catch { & $check "Delegates" "Failed" $_.Exception.Message }

        # 4. Email apps
        & $next "Email apps"
        try {
            $cas = Get-EXOCASMailbox -Identity $addr -Properties SmtpClientAuthenticationDisabled -ErrorAction Stop
            $legacy = @("POP", "IMAP", "SMTP sending") | Where-Object { (Get-MailAppState $cas $_) -ne "Off" }
            if (-not $legacy) { & $check "Email apps" "Clear" "POP, IMAP and SMTP sending are off" }
            else {
                & $check "Email apps" "Info" "Allowed: $(@($legacy) -join ', ')"
                if ($Options.FixProtocols) {
                    $params = @{}
                    foreach ($app in $legacy) { $params += Get-MailAppSetting $app $false }
                    if ($DryRun) { & $check "Email apps" "WouldUpdate" "Will turn off $(@($legacy) -join ', ')" }
                    else {
                        Set-CASMailbox -Identity $addr @params -ErrorAction Stop
                        & $check "Email apps" "Updated" "Turned off $(@($legacy) -join ', ')"
                    }
                }
            }
        } catch { & $check "Email apps" "Failed" $_.Exception.Message }

        # 5. Devices
        & $next "Devices"
        try {
            $devices = Get-MailDevices $addr
            $new = @($devices | Where-Object { $_.FirstSyncTime -and [datetime]$_.FirstSyncTime -ge $since })
            if (-not $devices.Count) { & $check "Devices" "Clear" "No phones or tablets synced" }
            elseif (-not $new.Count) { & $check "Devices" "Clear" "$($devices.Count) device(s), none new in the period" }
            foreach ($d in $new) {
                $label = "Device: $(Format-DeviceName $d)"
                & $check $label "Warning" "First synced $(Format-When $d.FirstSyncTime) · $($d.DeviceOS) · $($d.ClientType) · ID $($d.DeviceId)"
                if ($Options.FixDevices) {
                    if ($DryRun) { & $check $label "WouldUpdate" "Device will be removed" }
                    else {
                        Remove-MobileDevice -Identity $d.Identity -Confirm:$false -ErrorAction Stop
                        & $check $label "Updated" "Device removed"
                    }
                }
            }
        } catch { & $check "Devices" "Failed" $_.Exception.Message }

        # 6. Sent mail volume
        & $next "Sent mail"
        try {
            $traceCmd = if (Get-Command Get-MessageTraceV2 -ErrorAction SilentlyContinue) { "Get-MessageTraceV2" } elseif (Get-Command Get-MessageTrace -ErrorAction SilentlyContinue) { "Get-MessageTrace" }
            if (-not $traceCmd) { & $check "Sent mail" "Skipped" "Needs the Message Tracking role" }
            else {
                $tp = @{ SenderAddress = $addr; StartDate = $since; EndDate = Get-Date; ErrorAction = "Stop" }
                if ($traceCmd -eq "Get-MessageTraceV2") { $tp.ResultSize = 5000 } else { $tp.PageSize = 5000 }
                $sent = @(& $traceCmd @tp)
                $external = @($sent | ForEach-Object { "$($_.RecipientAddress)" } | Where-Object { Test-ExternalAddress $_ } | Select-Object -Unique)
                $failed = @($sent | Where-Object { "$($_.Status)" -eq "Failed" }).Count
                $msg = "$($sent.Count) message(s) sent, $($external.Count) outside recipient(s), $failed failed"
                $status = if ($sent.Count -ge 300 -or $external.Count -ge 100) { "Warning" } else { "Clear" }
                & $check "Sent mail" $status $msg
            }
        } catch { & $check "Sent mail" "Failed" $_.Exception.Message }

        # 7. Audit log: rule / forwarding / permission changes, and sign-in addresses
        & $next "Audit log"
        try {
            if (-not (Get-Command Search-UnifiedAuditLog -ErrorAction SilentlyContinue)) { & $check "Audit log" "Skipped" "Needs the View-Only Audit Logs role" }
            else {
                $ops = "New-InboxRule", "Set-InboxRule", "UpdateInboxRules", "Set-Mailbox", "Add-MailboxPermission", "Add-RecipientPermission", "UserLoggedIn"
                $records = @(Search-UnifiedAuditLog -StartDate $since -EndDate (Get-Date) -UserIds $addr -Operations $ops -ResultSize 1000 -ErrorAction Stop)
                $ips = @{}
                $changes = 0
                foreach ($r in $records) {
                    $data = try { "$($r.AuditData)" | ConvertFrom-Json } catch { $null }
                    $ip = "$($data.ClientIP)$($data.ClientIPAddress)" -replace '^\[?([^\]]+?)\]?(:\d+)?$', '$1'
                    if ("$($r.Operations)" -eq "UserLoggedIn") { if ($ip) { $ips[$ip] = 1 + [int]$ips[$ip] }; continue }
                    $changes++
                    $detail = (@($data.Parameters) | Where-Object { $_.Name } | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join "; "
                    & $check "Audit: $($r.Operations)" "Warning" "$(Format-When $r.CreationDate)$(if ($ip) { " from $ip" })$(if ($detail) { " · $detail" })"
                }
                if (-not $changes) { & $check "Audit log" "Clear" "No rule, forwarding or permission changes by this account in the period" }
                if ($ips.Count) {
                    $top = ($ips.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 8 | ForEach-Object { "$($_.Key) ($($_.Value))" }) -join ", "
                    & $check "Sign-in addresses" "Info" "$($ips.Count) address(es): $top"
                }
            }
        } catch { & $check "Audit log" "Skipped" "Audit search failed: $($_.Exception.Message)" }

        Set-OpProgress $total $total "Done"
        Write-OpLog "Exchange checks done. Next, in Entra ID: reset the password, revoke sessions and review MFA methods." "info"
    }
}

# ── Deleted mailboxes ──

Register-AdminOperation @{
    Id = "deleted-mailboxes"; Category = "Advanced management"; Title = "Deleted mailboxes"; Icon = "undelete"; Advanced = $true
    Description = "List mailboxes deleted in the last 30 days, copy a deleted mailbox's mail into another mailbox, and track the copy's progress."
    Columns = @{ User = "Mailbox"; Target = "Copied into" }
    Fields = @(
        @{ Name = "Action"; Label = "Action"; Type = "select"; Options = @("List deleted mailboxes", "Copy contents into a mailbox", "Check copy progress"); Default = "List deleted mailboxes" }
        @{ Name = "Deleted"; Label = "Deleted mailbox"; Type = "text"; Help = "Address or name, from the list. Also filters the list." }
        @{ Name = "Target"; Label = "Copy into this mailbox"; Type = "email"; Lookup = "mailboxes" }
        @{ Name = "Folder"; Label = "Into this folder"; Type = "text"; Help = "e.g. Recovered - Alex. Leave blank to merge into the matching folders." }
    )
    Guide = @{
        How = "When a licensed user is deleted, or a shared mailbox is removed, the mailbox is soft-deleted and kept for 30 days. List shows these mailboxes with when they were deleted and how many days are left. Copy contents starts a mailbox restore request that copies the deleted mailbox's mail, calendar and contacts into an existing mailbox, usually the manager's or a shared mailbox, optionally inside a folder of its own. The deleted mailbox isn't changed. Check copy progress shows every restore request and how far it has got."
        Results = @(
            @{ Status = "Found"; Meaning = "A soft-deleted mailbox that can still be recovered." }
            @{ Status = "WouldCopy"; Meaning = "Apply will start copying." }
            @{ Status = "Started"; Meaning = "Copy queued. Large mailboxes can take hours." }
            @{ Status = "InProgress"; Meaning = "Copying. The PercentComplete column shows progress." }
            @{ Status = "Completed"; Meaning = "Finished. The mail is in the target mailbox." }
        )
        Tips = @(
            "To bring a deleted user back exactly as they were, with their own mailbox, restore the user in the Microsoft 365 admin center (Users → Deleted users) within 30 days. Their mailbox reconnects automatically.",
            "Deleted Microsoft 365 groups (and their Teams) are restored from Teams & groups → Deleted groups in the admin center, also within 30 days.",
            "Distribution groups can't be recovered once deleted. Export their members before deleting.",
            "Use a folder name so recovered mail doesn't mix with the target's own mail."
        )
        Cmdlets = @("Get-EXOMailbox -SoftDeletedMailbox", "New-MailboxRestoreRequest", "Get-MailboxRestoreRequest", "Get-MailboxRestoreRequestStatistics")
        Role = "Mailbox Import Export for copying (listing needs Recipient Management)"
    }
    Process = {
        param($Options, $DryRun)
        $matchDeleted = {
            param($m)
            -not $Options.Deleted -or $Options.Deleted -in @("$($m.PrimarySmtpAddress)", "$($m.DisplayName)", "$($m.Alias)", "$($m.Name)")
        }
        switch ($Options.Action) {
            "List deleted mailboxes" {
                $all = @(Get-EXOMailbox -SoftDeletedMailbox -Properties WhenSoftDeleted -ResultSize Unlimited -ErrorAction Stop | Where-Object { & $matchDeleted $_ })
                Write-OpLog "$($all.Count) deleted mailbox(es)" "ok"
                if (-not $all.Count) { Add-OpResult $Options.Deleted "" "Info" "No deleted mailboxes$(if ($Options.Deleted) { ' match' }). They're kept for 30 days." }
                foreach ($m in ($all | Sort-Object WhenSoftDeleted -Descending)) {
                    $left = if ($m.WhenSoftDeleted) { [math]::Max(0, 30 - [int]((Get-Date) - [datetime]$m.WhenSoftDeleted).TotalDays) } else { "" }
                    Add-OpResult "$($m.PrimarySmtpAddress)" "" "Found" "$($m.DisplayName)" ([ordered]@{ Type = "$($m.RecipientTypeDetails)"; Deleted = Format-When $m.WhenSoftDeleted; DaysLeft = "$left" })
                }
            }
            "Copy contents into a mailbox" {
                if (-not $Options.Deleted -or -not $Options.Target) { throw "Enter the deleted mailbox and the mailbox to copy into." }
                Assert-AdminCommand "New-MailboxRestoreRequest" "Mailbox Import Export"
                $source = @(Get-EXOMailbox -SoftDeletedMailbox -Properties WhenSoftDeleted -ResultSize Unlimited -ErrorAction Stop | Where-Object { & $matchDeleted $_ } | Sort-Object WhenSoftDeleted -Descending)
                if (-not $source.Count) { Add-OpResult $Options.Deleted $Options.Target "NotFound" "No deleted mailbox matches. Run List deleted mailboxes to see the names."; return }
                if ($source.Count -gt 1) { Write-OpLog "$($source.Count) deleted mailboxes match; using the most recently deleted" "warn" }
                $src = $source[0]
                $target = Resolve-Mailbox $Options.Target
                if (-not $target) { Add-OpResult "$($src.PrimarySmtpAddress)" $Options.Target "MailboxNotFound" "The target mailbox doesn't exist"; return }
                $into = "$($target.PrimarySmtpAddress)$(if ($Options.Folder) { " → $($Options.Folder)" })"
                if ($DryRun) { Add-OpResult "$($src.PrimarySmtpAddress)" $into "WouldCopy" "Mail from $($src.DisplayName) (deleted $(Format-When $src.WhenSoftDeleted)) will be copied"; return }
                $params = @{
                    Name = "Exchange Admin restore $($src.Alias) $(Get-Date -Format 'yyyyMMdd-HHmm')"
                    SourceMailbox = "$($src.ExchangeGuid)"; TargetMailbox = "$($target.PrimarySmtpAddress)"
                    AllowLegacyDNMismatch = $true; ErrorAction = "Stop"
                }
                if ($Options.Folder) { $params.TargetRootFolder = $Options.Folder }
                $req = New-MailboxRestoreRequest @params
                Add-OpResult "$($src.PrimarySmtpAddress)" $into "Started" "Copy queued as '$($params.Name)'. Check progress later." @{ Request = "$($req.Name)" }
            }
            "Check copy progress" {
                Assert-AdminCommand "Get-MailboxRestoreRequest" "Mailbox Import Export"
                $requests = @(Get-MailboxRestoreRequest -ResultSize Unlimited -ErrorAction Stop)
                if (-not $requests.Count) { Add-OpResult "" "" "Info" "No restore requests"; return }
                foreach ($r in $requests) {
                    $s = Get-MailboxRestoreRequestStatistics -Identity $r.Identity -ErrorAction SilentlyContinue
                    $status = switch -Wildcard ("$($r.Status)") { "Completed*" { "Completed" } "Failed" { "Failed" } "Queued" { "InProgress" } "InProgress" { "InProgress" } default { "$($r.Status)" } }
                    Add-OpResult "$($s.SourceAlias)" "$($s.TargetAlias)" $status "$($r.Name)" ([ordered]@{
                        PercentComplete = if ($null -ne $s.PercentComplete) { "$($s.PercentComplete)%" } else { "" }
                        Items           = "$($s.ItemsTransferred)"
                        Copied          = "$($s.BytesTransferred)" -replace '\s*\(.*$', ''
                    })
                }
            }
        }
    }
}

# ── Litigation hold & retention ──

Register-AdminOperation @{
    Id = "litigation-hold"; Category = "Advanced management"; Title = "Litigation hold & retention"; Icon = "hold"; Advanced = $true
    Description = "See every hold on a mailbox and how long deleted items are kept. Put mailboxes on litigation hold, take them off, or keep deleted items for the 30-day maximum."
    DangerWhen = @{ Action = "Turn off litigation hold" }
    Columns = @{ Target = "Mailbox" }
    Fields = @(
        @{ Name = "Mailboxes"; Label = "Mailboxes"; Type = "list"; Lookup = "mailboxes"; Required = $true }
        @{ Name = "Action"; Label = "Action"; Type = "select"; Options = @("Check", "Turn on litigation hold", "Turn off litigation hold", "Keep deleted items for 30 days"); Default = "Check" }
        @{ Name = "Duration"; Label = "Hold for (days)"; Type = "text"; Help = "Leave blank to hold indefinitely. Counted from when each item was received." }
        @{ Name = "Note"; Label = "Note shown to the person in Outlook"; Type = "textarea"; Help = "Optional, e.g. 'Your mailbox is on hold for legal reasons. Contact Legal with questions.'" }
    )
    Guide = @{
        How = "Litigation hold keeps everything in a mailbox, including edited and permanently deleted items, so nothing can be destroyed during a legal case or investigation. The person can still use the mailbox normally. Check lists every hold on each mailbox: litigation hold (with date, owner and duration), other holds from Microsoft Purview retention policies and eDiscovery cases, delay hold (the 30 days after a hold is removed), the retention policy and how long deleted items are kept. Keep deleted items for 30 days raises the recovery window from the default 14 days."
        Results = @(
            @{ Status = "Found"; Meaning = "Current hold and retention settings." }
            @{ Status = "WouldUpdate"; Meaning = "Apply will change the hold." }
            @{ Status = "Updated"; Meaning = "Changed. Holds can take up to 60 minutes to take effect." }
        )
        Tips = @(
            "Litigation hold needs Exchange Online Plan 2, E3/E5, or the Exchange Online Archiving add-on.",
            "Get approval from Legal or Compliance before turning a hold off. After it's off, a 30-day delay hold still protects the content, then it can be purged.",
            "Holds from Purview retention policies or eDiscovery appear under OtherHolds. Manage them in the Microsoft Purview portal, not here.",
            "A mailbox on hold keeps growing in Recoverable Items. Watch it with Mailbox size & archive.",
            "Keep a leaver's mailbox on hold before converting or deleting it if it may be needed later."
        )
        Cmdlets = @("Get-EXOMailbox", "Set-Mailbox -LitigationHoldEnabled", "Set-Mailbox -RetainDeletedItemsFor")
        Role = "Legal Hold (for litigation hold), Recipient Management (for retention)"
    }
    Process = {
        param($Options, $DryRun)
        $action = $Options.Action
        if ($action -like "*litigation hold") {
            $cmd = Get-Command Set-Mailbox -ErrorAction SilentlyContinue
            if (-not $cmd -or -not $cmd.Parameters.ContainsKey("LitigationHoldEnabled")) { throw "Your admin account can't change litigation hold. It needs the Legal Hold role; once it's assigned, sign out and back in." }
        }
        $days = $null
        if ($action -eq "Turn on litigation hold" -and $Options.Duration) {
            if ("$($Options.Duration)" -notmatch '^\d+$' -or [int]$Options.Duration -lt 1 -or [int]$Options.Duration -gt 36500) { throw "Hold for (days) must be a whole number of days, or blank for indefinitely." }
            $days = [int]$Options.Duration
        }
        $props = "LitigationHoldEnabled", "LitigationHoldDate", "LitigationHoldOwner", "LitigationHoldDuration", "InPlaceHolds", "RetentionPolicy", "RetainDeletedItemsFor", "DelayHoldApplied", "ComplianceTagHoldApplied"
        Invoke-ForEachItem $Options.Mailboxes {
            param($name)
            $mbx = Get-EXOMailbox -Identity $name -Properties $props -ErrorAction SilentlyContinue
            if (-not $mbx) { Add-OpResult "" $name "MailboxNotFound" "No mailbox matches"; return }
            $addr = "$($mbx.PrimarySmtpAddress)"
            $duration = "$($mbx.LitigationHoldDuration)"
            $holdText = if ($mbx.LitigationHoldEnabled) {
                "On since $(Format-When $mbx.LitigationHoldDate)$(if ($mbx.LitigationHoldOwner) { " by $($mbx.LitigationHoldOwner)" }), $(if (-not $duration -or $duration -eq 'Unlimited') { 'indefinite' } else { ($duration -replace '\..*$', '') + ' days' })"
            } else { "Off" }
            $retained = try { "$(([timespan]"$($mbx.RetainDeletedItemsFor)").Days) days" } catch { "$($mbx.RetainDeletedItemsFor)" }
            $others = @($mbx.InPlaceHolds | Where-Object { "$_" })
            $extra = [ordered]@{
                LitigationHold = $holdText
                OtherHolds     = if ($others.Count) { "$($others.Count) (Purview retention or eDiscovery)" } else { "None" }
                DelayHold      = if ($mbx.DelayHoldApplied) { "Yes" } else { "No" }
                RetentionPolicy = "$($mbx.RetentionPolicy)"
                DeletedItemsKept = $retained
            }
            switch ($action) {
                "Check" {
                    $status = if ($mbx.LitigationHoldEnabled -or $others.Count -or $mbx.DelayHoldApplied) { "On hold" } else { "No hold" }
                    Add-OpResult "" $addr "Found" $status $extra
                }
                "Turn on litigation hold" {
                    $wanted = if ($days) { "$days days" } else { "indefinite" }
                    if ($mbx.LitigationHoldEnabled -and (($days -and $duration -like "$days.*") -or (-not $days -and ($duration -eq 'Unlimited' -or -not $duration)))) { Add-OpResult "" $addr "Unchanged" "Already on hold ($wanted)" $extra; return }
                    if ($DryRun) { Add-OpResult "" $addr "WouldUpdate" "Litigation hold will be turned on ($wanted)" $extra; return }
                    $params = @{ LitigationHoldEnabled = $true; ErrorAction = "Stop" }
                    if ($days) { $params.LitigationHoldDuration = $days } else { $params.LitigationHoldDuration = "Unlimited" }
                    if ($Options.Note) { $params.RetentionComment = $Options.Note }
                    Set-Mailbox -Identity $addr @params
                    Add-OpResult "" $addr "Updated" "Litigation hold on ($wanted). Takes up to 60 minutes to apply." $extra
                }
                "Turn off litigation hold" {
                    if (-not $mbx.LitigationHoldEnabled) { Add-OpResult "" $addr "Unchanged" "Not on litigation hold" $extra; return }
                    if ($DryRun) { Add-OpResult "" $addr "WouldUpdate" "Litigation hold will be turned off; delay hold keeps content 30 more days$(if ($others.Count) { '. Other holds stay in place' })" $extra; return }
                    Set-Mailbox -Identity $addr -LitigationHoldEnabled $false -ErrorAction Stop
                    Add-OpResult "" $addr "Updated" "Litigation hold off. Content stays protected for 30 more days by delay hold." $extra
                }
                "Keep deleted items for 30 days" {
                    if ($retained -eq "30 days") { Add-OpResult "" $addr "Unchanged" "Already keeps deleted items for 30 days" $extra; return }
                    if ($DryRun) { Add-OpResult "" $addr "WouldUpdate" "Deleted items kept $retained → 30 days" $extra; return }
                    Set-Mailbox -Identity $addr -RetainDeletedItemsFor 30 -ErrorAction Stop
                    Add-OpResult "" $addr "Updated" "Deleted items now kept for 30 days" $extra
                }
            }
        }
    }
}

# ── Group health report ──

Register-AdminOperation @{
    Id = "group-health"; Category = "Advanced management"; Title = "Group health report"; Icon = "health"; Advanced = $true
    Description = "Scan every distribution and Microsoft 365 group for problems: no owner, owners who've left, no members, guests, public access and outside senders."
    ReadOnly = $true
    Columns = @{ User = "Owners"; Target = "Group"; Message = "Findings" }
    Fields = @(
        @{ Name = "Types"; Label = "Groups to scan"; Type = "checks"; Options = @("Distribution groups", "Microsoft 365 groups"); Default = @("Distribution groups", "Microsoft 365 groups") }
        @{ Name = "Show"; Label = "Show"; Type = "select"; Options = @("Problems only", "Every group"); Default = "Problems only" }
        @{ Name = "CheckEmpty"; Label = "Find empty distribution groups (slower: reads each group's members)"; Type = "toggle"; Default = $false }
    )
    Guide = @{
        How = "Reads every group of the types you pick and checks its owners and settings. Each owner is looked up to see whether they still exist, or have become a shared or hidden mailbox (usually a sign they've left). Microsoft 365 groups report their member and guest counts directly. Distribution groups are only checked for members when you turn that on, because it reads each group separately. Nothing is changed. Send the results to Excel, or to Add / remove owners, to fix them."
        Results = @(
            @{ Status = "Issue"; Meaning = "Needs fixing: no owner, an owner who no longer exists or has left, or no members." }
            @{ Status = "Review"; Meaning = "Worth a look: a single owner, guests, public access, outside senders allowed or hidden from the address book." }
            @{ Status = "Healthy"; Meaning = "No findings (shown with 'Every group')." }
        )
        Tips = @(
            "Groups without an owner can't be managed by their users, and requests go to IT. Give each group at least two owners.",
            "Run it quarterly, export it to Excel and share it with group owners for an access review.",
            "Public Microsoft 365 groups let anyone in the organization join and read the files. Make them private if they hold sensitive work.",
            "In a large organization the scan can take several minutes. Progress is shown as it goes."
        )
        Cmdlets = @("Get-DistributionGroup", "Get-DistributionGroupMember", "Get-UnifiedGroup", "Get-Recipient")
    }
    Process = {
        param($Options, $DryRun)
        $types = @($Options.Types)
        if (-not $types.Count) { throw "Pick at least one kind of group to scan." }
        $everything = $Options.Show -eq "Every group"
        $tally = @{ issue = 0; review = 0; total = 0 }

        # Owners are stored as names; flag the ones that no longer exist or look like leavers
        $ownerIssues = {
            param($Owners)
            foreach ($o in @($Owners | Where-Object { "$_" })) {
                $r = Resolve-Recipient "$o"
                if (-not $r) { "owner '$o' no longer exists" }
                elseif ("$($r.RecipientTypeDetails)" -eq "SharedMailbox" -or $r.HiddenFromAddressListsEnabled) { "owner '$($r.DisplayName)' may have left (shared or hidden mailbox)" }
            }
        }
        $report = {
            param($Group, $Type, $Owners, $Issues, $Reviews, $Members)
            $tally.total++
            $status = if ($Issues.Count) { $tally.issue++; "Issue" } elseif ($Reviews.Count) { $tally.review++; "Review" } else { "Healthy" }
            if ($status -eq "Healthy" -and -not $everything) { return }
            $findings = @($Issues) + @($Reviews)
            Add-OpResult (@($Owners | Where-Object { "$_" }) -join ", ") "$($Group.PrimarySmtpAddress)" $status $(if ($findings.Count) { $findings -join "; " } else { "No findings" }) ([ordered]@{
                Name = "$($Group.DisplayName)"; Type = $Type; Members = "$Members"
            })
        }

        if ("Distribution groups" -in $types) {
            $dls = @(& { $WarningPreference = "SilentlyContinue"; Get-DistributionGroup -ResultSize Unlimited -ErrorAction Stop })
            Write-OpLog "$($dls.Count) distribution group(s)" "info"
            $n = 0
            foreach ($g in $dls) {
                $n++
                Set-OpProgress ($n - 1) $dls.Count "$($g.DisplayName)"
                $owners = @($g.ManagedBy | Where-Object { "$_" -and "$_" -notmatch '^Organization Management$' })
                $issues = [System.Collections.Generic.List[string]]::new()
                $reviews = [System.Collections.Generic.List[string]]::new()
                if (-not $owners.Count) { $issues.Add("no owner") } else { foreach ($i in (& $ownerIssues $owners)) { $issues.Add($i) } }
                $members = ""
                if ($Options.CheckEmpty) {
                    $first = @(Get-DistributionGroupMember -Identity $g.Identity -ResultSize 1 -ErrorAction SilentlyContinue)
                    $members = if ($first.Count) { "1+" } else { "0" }
                    if (-not $first.Count) { $issues.Add("no members") }
                }
                if ($owners.Count -eq 1) { $reviews.Add("only one owner") }
                if ($g.RequireSenderAuthenticationEnabled -eq $false) { $reviews.Add("accepts mail from outside senders") }
                if ($g.HiddenFromAddressListsEnabled) { $reviews.Add("hidden from the address book") }
                $type = if ("$($g.RecipientTypeDetails)" -eq "MailUniversalSecurityGroup") { "Security" } else { "Distribution" }
                & $report $g $type $owners $issues $reviews $members
            }
        }

        if ("Microsoft 365 groups" -in $types) {
            $ugs = @(& { $WarningPreference = "SilentlyContinue"; Get-UnifiedGroup -ResultSize Unlimited -ErrorAction Stop })
            Write-OpLog "$($ugs.Count) Microsoft 365 group(s)" "info"
            $n = 0
            foreach ($g in $ugs) {
                $n++
                Set-OpProgress ($n - 1) $ugs.Count "$($g.DisplayName)"
                $owners = @($g.ManagedBy | Where-Object { "$_" })
                $issues = [System.Collections.Generic.List[string]]::new()
                $reviews = [System.Collections.Generic.List[string]]::new()
                if (-not $owners.Count) { $issues.Add("no owner") } else { foreach ($i in (& $ownerIssues $owners)) { $issues.Add($i) } }
                if ($null -ne $g.GroupMemberCount -and [int]$g.GroupMemberCount -eq 0) { $issues.Add("no members") }
                if ($owners.Count -eq 1) { $reviews.Add("only one owner") }
                if ([int]$g.GroupExternalMemberCount -gt 0) { $reviews.Add("$($g.GroupExternalMemberCount) guest(s)") }
                if ("$($g.AccessType)" -eq "Public") { $reviews.Add("public: anyone in the organization can join") }
                if ($g.RequireSenderAuthenticationEnabled -eq $false) { $reviews.Add("accepts mail from outside senders") }
                & $report $g "Microsoft 365" $owners $issues $reviews "$($g.GroupMemberCount)"
            }
        }
        Set-OpProgress 1 1 "Done"
        Write-OpLog "$($tally.total) group(s) scanned: $($tally.issue) with issues, $($tally.review) to review" $(if ($tally.issue) { "warn" } else { "ok" })
    }
}
