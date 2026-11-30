# Mailbox management: shared mailboxes, type conversion, forwarding, auto-replies,
# email addresses and address book visibility

Register-AdminOperation @{
    Id = "shared-create"; Category = "Mailboxes"; Title = "Create shared mailbox"; Icon = "inbox"
    Description = "Create a shared mailbox and give its team Full Access + Send As in one step. Shared mailboxes don't need a license (up to 50 GB)."
    Fields = @(
        @{ Name = "DisplayName"; Label = "Display name"; Type = "text"; Required = $true; Help = "e.g. Ticket Office" }
        @{ Name = "Email"; Label = "Email address or alias"; Type = "text"; Required = $true; Help = "tickets@yourdomain.com, or just tickets" }
        @{ Name = "Members"; Label = "People who get access"; Type = "list"; Lookup = "people"; Help = "They get Full Access and Send As." }
        @{ Name = "AutoMapping"; Label = "Add it to their Outlook automatically"; Type = "toggle"; Default = $true }
    )
    Process = {
        param($Options, $DryRun)
        $existing = Get-Recipient -Identity $Options.Email -ErrorAction SilentlyContinue
        if ($existing) { Add-OpResult "" $Options.Email "AlreadyExists" "Address is already used by '$($existing.DisplayName)' ($($existing.RecipientTypeDetails))"; return }
        if ($DryRun) {
            Add-OpResult "" $Options.Email "WouldCreate" "Shared mailbox '$($Options.DisplayName)'"
            foreach ($m in $Options.Members) { Add-OpResult $m $Options.Email "WouldGrant" "Full Access + Send As" }
            return
        }

        $params = @{ Shared = $true; Name = $Options.DisplayName; DisplayName = $Options.DisplayName; ErrorAction = "Stop" }
        if ($Options.Email -match "@") { $params.PrimarySmtpAddress = $Options.Email } else { $params.Alias = $Options.Email }
        $mbx = New-Mailbox @params
        $address = "$($mbx.PrimarySmtpAddress)"
        Write-OpLog "Created shared mailbox $($Options.DisplayName) <$address>" "ok"
        Add-OpResult "" $address "Created" "Shared mailbox '$($Options.DisplayName)'"

        Invoke-ForEachItem $Options.Members {
            param($member)
            # A brand-new mailbox can take a minute before permissions can be set
            Invoke-WithRetry -Attempts 8 -DelaySeconds 10 -Action {
                Add-MailboxPermission -Identity $address -User $member -AccessRights FullAccess -InheritanceType All -AutoMapping $Options.AutoMapping -Confirm:$false -ErrorAction Stop | Out-Null
            }
            Invoke-WithRetry { Add-RecipientPermission -Identity $address -Trustee $member -AccessRights SendAs -Confirm:$false -ErrorAction Stop | Out-Null }
            Write-OpLog "$member → $($address): Full Access + Send As" "ok"
            Add-OpResult $member $address "Granted" "Full Access + Send As"
        }
    }
}

Register-AdminOperation @{
    Id = "mbx-convert"; Category = "Mailboxes"; Title = "Convert mailbox type"; Icon = "repeat"; Advanced = $true
    Description = "Convert user mailboxes to shared (common when someone leaves: keep the mail, free the license) or shared back to regular. A regular mailbox needs a license."
    DangerWhen = @{ Type = "Regular" }
    Fields = @(
        @{ Name = "Mailboxes"; Label = "Mailboxes"; Type = "list"; Lookup = "mailboxes"; Required = $true }
        @{ Name = "Type"; Label = "Convert to"; Type = "select"; Options = @("Shared", "Regular"); Default = "Shared" }
    )
    Process = {
        param($Options, $DryRun)
        $wanted = if ($Options.Type -eq "Shared") { "SharedMailbox" } else { "UserMailbox" }
        Invoke-ForEachItem $Options.Mailboxes {
            param($name)
            $mbx = Resolve-Mailbox $name
            if (-not $mbx) { Add-OpResult "" $name "MailboxNotFound" "No mailbox matches"; return }
            $current = "$($mbx.RecipientTypeDetails)"
            if ($current -eq $wanted) { Add-OpResult "" $name "Unchanged" "Already $current"; return }
            if ($current -notin @("SharedMailbox", "UserMailbox")) { Add-OpResult "" $name "Skipped" "$current can't be converted"; return }
            if ($DryRun) { Add-OpResult "" $name "WouldUpdate" "$current → $wanted"; return }
            Set-Mailbox -Identity $mbx.Identity -Type $Options.Type -ErrorAction Stop
            $note = if ($Options.Type -eq "Shared") { "you can now remove its license (keep it if it has an archive or litigation hold)" } else { "assign a license within 30 days" }
            Add-OpResult "" $name "Converted" "$current → $wanted; $note"
        }
    }
}

Register-AdminOperation @{
    Id = "mbx-forwarding"; Category = "Mailboxes"; Title = "Email forwarding"; Icon = "forward"
    Description = "Forward a mailbox's incoming mail to another address, or stop forwarding. Forwarding outside the organization may be blocked by your outbound spam policy."
    Fields = @(
        @{ Name = "Mailboxes"; Label = "Mailboxes"; Type = "list"; Lookup = "mailboxes"; Required = $true }
        @{ Name = "Action"; Label = "Action"; Type = "select"; Options = @("Forward", "Stop forwarding"); Default = "Forward" }
        @{ Name = "ForwardTo"; Label = "Forward to"; Type = "email"; Lookup = "people"; Help = "Required when forwarding." }
        @{ Name = "KeepCopy"; Label = "Keep a copy in the original mailbox"; Type = "toggle"; Default = $true }
    )
    Process = {
        param($Options, $DryRun)
        $stop = $Options.Action -eq "Stop forwarding"
        if (-not $stop -and -not (Test-EmailAddress $Options.ForwardTo)) { throw "Enter a valid 'Forward to' address." }
        Invoke-ForEachItem $Options.Mailboxes {
            param($name)
            $mbx = Resolve-Mailbox $name
            if (-not $mbx) { Add-OpResult "" $name "MailboxNotFound" "No mailbox matches"; return }
            $current = "$($mbx.ForwardingSmtpAddress)" -replace '^smtp:', ''
            if (-not $current -and $mbx.ForwardingAddress) { $current = "$($mbx.ForwardingAddress)" }
            if ($stop) {
                if (-not $current) { Add-OpResult "" $name "Unchanged" "Wasn't forwarding"; return }
                if ($DryRun) { Add-OpResult "" $name "WouldUpdate" "Will stop forwarding to $current"; return }
                Set-Mailbox -Identity $mbx.Identity -ForwardingSmtpAddress $null -ForwardingAddress $null -DeliverToMailboxAndForward $false -ErrorAction Stop
                Add-OpResult "" $name "Updated" "Stopped forwarding to $current"
            } else {
                $copy = if ($Options.KeepCopy) { "keeping a copy" } else { "no copy kept" }
                if ($current -eq $Options.ForwardTo -and [bool]$mbx.DeliverToMailboxAndForward -eq $Options.KeepCopy) { Add-OpResult "" $name "Unchanged" "Already forwarding to $current"; return }
                if ($DryRun) { Add-OpResult "" $name "WouldUpdate" "Will forward to $($Options.ForwardTo) ($copy)$(if ($current) { "; currently $current" })"; return }
                Set-Mailbox -Identity $mbx.Identity -ForwardingSmtpAddress "smtp:$($Options.ForwardTo)" -DeliverToMailboxAndForward $Options.KeepCopy -ErrorAction Stop
                Add-OpResult "" $name "Updated" "Forwarding to $($Options.ForwardTo) ($copy)"
            }
        }
    }
}

Register-AdminOperation @{
    Id = "mbx-autoreply"; Category = "Mailboxes"; Title = "Automatic replies"; Icon = "message"
    Description = "Turn out-of-office replies on, schedule them, or turn them off for one or more mailboxes."
    Fields = @(
        @{ Name = "Mailboxes"; Label = "Mailboxes"; Type = "list"; Lookup = "mailboxes"; Required = $true }
        @{ Name = "State"; Label = "Replies"; Type = "select"; Options = @("On", "Scheduled", "Off"); Default = "On" }
        @{ Name = "InternalMessage"; Label = "Message to people in the organization"; Type = "textarea"; Help = "Plain text or simple HTML." }
        @{ Name = "ExternalMessage"; Label = "Message to outside senders"; Type = "textarea"; Help = "Leave blank to use the same message." }
        @{ Name = "ExternalAudience"; Label = "Reply to outside senders"; Type = "select"; Options = @("All", "Known", "None"); Default = "All"; Help = "Known = only people in their contacts." }
        @{ Name = "Start"; Label = "Start (scheduled)"; Type = "datetime" }
        @{ Name = "End"; Label = "End (scheduled)"; Type = "datetime" }
    )
    Process = {
        param($Options, $DryRun)
        $state = @{ On = "Enabled"; Scheduled = "Scheduled"; Off = "Disabled" }[$Options.State]
        $params = @{ AutoReplyState = $state }
        if ($state -ne "Disabled") {
            if (-not $Options.InternalMessage) { throw "Enter the reply message." }
            $params.InternalMessage  = $Options.InternalMessage
            $params.ExternalMessage  = if ($Options.ExternalMessage) { $Options.ExternalMessage } else { $Options.InternalMessage }
            $params.ExternalAudience = $Options.ExternalAudience
        }
        if ($state -eq "Scheduled") {
            if (-not $Options.Start -or -not $Options.End) { throw "Scheduled replies need a start and end." }
            $params.StartTime = [datetime]$Options.Start
            $params.EndTime   = [datetime]$Options.End
        }
        $when = if ($state -eq "Scheduled") { " from $($params.StartTime.ToString('g')) to $($params.EndTime.ToString('g'))" } else { "" }
        Invoke-ForEachItem $Options.Mailboxes {
            param($name)
            $mbx = Resolve-Mailbox $name
            if (-not $mbx) { Add-OpResult "" $name "MailboxNotFound" "No mailbox matches"; return }
            $current = (Get-MailboxAutoReplyConfiguration -Identity $mbx.Identity -ErrorAction Stop).AutoReplyState
            if ($DryRun) { Add-OpResult "" $name "WouldUpdate" "$current → $state$when"; return }
            Set-MailboxAutoReplyConfiguration -Identity $mbx.Identity @params -ErrorAction Stop
            Add-OpResult "" $name "Updated" "Automatic replies: $state$when"
        }
    }
}

Register-AdminOperation @{
    Id = "recipient-addresses"; Category = "Mailboxes"; Title = "Email aliases"; Icon = "at"; Advanced = $true
    Description = "Add or remove extra email addresses (aliases) on a mailbox, group or contact. Mail to an alias lands in the same place."
    DangerWhen = @{ Action = "Remove" }
    Fields = @(
        @{ Name = "Recipient"; Label = "Mailbox, group or contact"; Type = "email"; Lookup = "people"; Required = $true }
        @{ Name = "Addresses"; Label = "Aliases"; Type = "list"; Required = $true; Help = "Full addresses on one of your accepted domains." }
        @{ Name = "Action"; Label = "Action"; Type = "select"; Options = @("Add", "Remove"); Default = "Add" }
    )
    Process = {
        param($Options, $DryRun)
        $rcpt = Resolve-Recipient $Options.Recipient
        if (-not $rcpt) { Add-OpResult "" $Options.Recipient "NotFound" "No recipient matches"; return }
        $primary = Get-RecipientAddress $rcpt
        $existing = @($rcpt.EmailAddresses | ForEach-Object { "$_" -replace '^smtp:', '' })
        Invoke-ForEachItem $Options.Addresses {
            param($alias)
            if (-not (Test-EmailAddress $alias)) { Add-OpResult $alias $primary "InvalidEmail" "Not a valid address"; return }
            $has = [bool]($existing | Where-Object { $_ -eq $alias })
            if ($Options.Action -eq "Add") {
                if ($has) { Add-OpResult $alias $primary "Unchanged" "Already an address on this recipient"; return }
                $taken = Get-Recipient -Identity $alias -ErrorAction SilentlyContinue
                if ($taken) { Add-OpResult $alias $primary "Failed" "Already used by '$($taken.DisplayName)'"; return }
                if ($DryRun) { Add-OpResult $alias $primary "WouldAdd" "Alias will be added"; return }
                Set-RecipientProperty $rcpt @{ EmailAddresses = @{ Add = "smtp:$alias" } }
                Add-OpResult $alias $primary "Added" "Alias added"
            } else {
                if (-not $has) { Add-OpResult $alias $primary "NotFound" "Isn't an address on this recipient"; return }
                if ($alias -eq $primary) { Add-OpResult $alias $primary "Skipped" "That's the primary address; change the primary first"; return }
                if ($DryRun) { Add-OpResult $alias $primary "WouldRemove" "Alias will be removed"; return }
                Set-RecipientProperty $rcpt @{ EmailAddresses = @{ Remove = "smtp:$alias" } }
                Add-OpResult $alias $primary "Removed" "Alias removed"
            }
        }
    }
}

Register-AdminOperation @{
    Id = "recipient-gal"; Category = "Mailboxes"; Title = "Address book visibility"; Icon = "eye"; Advanced = $true
    Description = "Hide mailboxes, groups or contacts from the global address list (they still receive mail), or show them again."
    Fields = @(
        @{ Name = "Recipients"; Label = "Mailboxes, groups or contacts"; Type = "list"; Lookup = "people"; Required = $true }
        @{ Name = "Action"; Label = "Action"; Type = "select"; Options = @("Hide", "Show"); Default = "Hide" }
    )
    Process = {
        param($Options, $DryRun)
        $hide = $Options.Action -eq "Hide"
        Invoke-ForEachItem $Options.Recipients {
            param($name)
            $rcpt = Resolve-Recipient $name
            if (-not $rcpt) { Add-OpResult "" $name "NotFound" "No recipient matches"; return }
            if ([bool]$rcpt.HiddenFromAddressListsEnabled -eq $hide) { Add-OpResult "" $name "Unchanged" "Already $(if ($hide) { 'hidden' } else { 'visible' })"; return }
            if ($DryRun) { Add-OpResult "" $name "WouldUpdate" "Will be $(if ($hide) { 'hidden' } else { 'shown' })"; return }
            Set-RecipientProperty $rcpt @{ HiddenFromAddressListsEnabled = $hide }
            Add-OpResult "" $name $(if ($hide) { "Hidden" } else { "Shown" }) "$($rcpt.RecipientTypeDetails)"
        }
    }
}
