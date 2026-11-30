# Look-ups about people, and the offboarding checklist

# Every distribution / security / Microsoft 365 group a recipient is directly in
function Get-RecipientMemberships($Recipient) {
    $dn = "$($Recipient.DistinguishedName)" -replace "'", "''"
    Get-Recipient -Filter "Members -eq '$dn'" -RecipientTypeDetails MailUniversalDistributionGroup, MailUniversalSecurityGroup, GroupMailbox -ResultSize Unlimited -ErrorAction Stop |
        Sort-Object DisplayName
}

Register-AdminOperation @{
    Id = "user-memberships"; Category = "People & offboarding"; Title = "What groups is someone in?"; Icon = "search"
    Description = "List every distribution, security and Microsoft 365 group these people belong to directly. Send the results to Remove members to take them out."
    ReadOnly = $true
    Fields = @(@{ Name = "Users"; Label = "People"; Type = "list"; Lookup = "people"; Required = $true })
    Process = {
        param($Options, $DryRun)
        Invoke-ForEachItem $Options.Users {
            param($email)
            $rcpt = Resolve-Recipient $email
            if (-not $rcpt) { Add-OpResult $email "" "UserNotFound" "Not in the directory"; return }
            $groups = @(Get-RecipientMemberships $rcpt)
            Write-OpLog "$($email): $($groups.Count) group(s)" "ok"
            if (-not $groups.Count) { Add-OpResult $email "" "Info" "Not a direct member of any group" }
            foreach ($g in $groups) {
                $type = switch ("$($g.RecipientTypeDetails)") { "GroupMailbox" { "Microsoft 365" } "MailUniversalSecurityGroup" { "Security" } default { "Distribution" } }
                Add-OpResult $email "$($g.PrimarySmtpAddress)" "Member" "$($g.DisplayName)" @{ GroupType = $type }
            }
        }
    }
}

Register-AdminOperation @{
    Id = "recipient-info"; Category = "People & offboarding"; Title = "Look up a recipient"; Icon = "id"
    Description = "Show what an address is (mailbox, shared mailbox, group, contact…), its aliases, forwarding and whether it's hidden from the address book."
    ReadOnly = $true
    Fields = @(@{ Name = "Recipients"; Label = "Addresses or names"; Type = "list"; Lookup = "people"; Required = $true })
    Process = {
        param($Options, $DryRun)
        Invoke-ForEachItem $Options.Recipients {
            param($name)
            $rcpt = Resolve-Recipient $name
            if (-not $rcpt) { Add-OpResult $name "" "NotFound" "Nothing in the directory uses this address or name"; return }
            $aliases = @($rcpt.EmailAddresses | Where-Object { "$_" -clike "smtp:*" } | ForEach-Object { "$_".Substring(5) })
            $extra = [ordered]@{
                Name      = $rcpt.DisplayName
                Type      = "$($rcpt.RecipientTypeDetails)"
                Aliases   = $aliases -join ", "
                Hidden    = if ($rcpt.HiddenFromAddressListsEnabled) { "Yes" } else { "No" }
                Forwarding = ""
            }
            if ("$($rcpt.RecipientTypeDetails)" -like "*Mailbox" -and "$($rcpt.RecipientTypeDetails)" -ne "GroupMailbox") {
                $mbx = Resolve-Mailbox $name
                if ($mbx.ForwardingSmtpAddress) { $extra.Forwarding = "$($mbx.ForwardingSmtpAddress)" -replace '^smtp:', '' }
                elseif ($mbx.ForwardingAddress) { $extra.Forwarding = "$($mbx.ForwardingAddress)" }
            }
            Add-OpResult (Get-RecipientAddress $rcpt) "" "Found" "$($rcpt.RecipientTypeDetails)" $extra
        }
    }
}

Register-AdminOperation @{
    Id = "offboard"; Category = "People & offboarding"; Title = "Offboard a leaver"; Icon = "door"
    Description = "One checklist for someone leaving: take them out of every group, give a manager access, forward mail, set an auto-reply, hide them and convert the mailbox to shared. Preview first to see every step."
    Destructive = $true
    Fields = @(
        @{ Name = "User"; Label = "Person leaving"; Type = "email"; Lookup = "people"; Required = $true }
        @{ Name = "RemoveGroups"; Label = "Remove from all distribution & security groups"; Type = "toggle"; Default = $true }
        @{ Name = "RemoveM365"; Label = "Remove from all Microsoft 365 groups / Teams"; Type = "toggle"; Default = $true }
        @{ Name = "Delegates"; Label = "Give these people Full Access to the mailbox"; Type = "list"; Lookup = "people"; Help = "Usually their manager." }
        @{ Name = "ForwardTo"; Label = "Forward new mail to"; Type = "email"; Lookup = "people"; Help = "Leave blank to skip." }
        @{ Name = "AutoReply"; Label = "Automatic reply"; Type = "textarea"; Help = "Leave blank to skip. Sent to internal and external senders." }
        @{ Name = "Hide"; Label = "Hide from the address book"; Type = "toggle"; Default = $true }
        @{ Name = "ConvertToShared"; Label = "Convert to a shared mailbox (frees the license)"; Type = "toggle"; Default = $true }
    )
    Process = {
        param($Options, $DryRun)
        $email = $Options.User
        $rcpt = Resolve-Recipient $email
        if (-not $rcpt) { Add-OpResult $email "" "UserNotFound" "Not in the directory"; return }
        $mbx = Resolve-Mailbox $email
        $step = { param($Target, $Status, $Message) Add-OpResult $email $Target $Status $Message @{ Step = $Target } }

        # 1. Group memberships
        if ($Options.RemoveGroups -or $Options.RemoveM365) {
            $groups = @(Get-RecipientMemberships $rcpt | Where-Object {
                ($Options.RemoveM365 -and "$($_.RecipientTypeDetails)" -eq "GroupMailbox") -or
                ($Options.RemoveGroups -and "$($_.RecipientTypeDetails)" -ne "GroupMailbox") })
            Write-OpLog "$($groups.Count) group membership(s) to remove" "info"
            $bypass = Get-BypassSplat "Remove-DistributionGroupMember"
            $addr = Get-RecipientAddress $rcpt
            Invoke-ForEachItem ($groups | ForEach-Object { "$($_.PrimarySmtpAddress)" }) {
                param($groupAddr)
                $g = $groups | Where-Object { "$($_.PrimarySmtpAddress)" -eq $groupAddr } | Select-Object -First 1
                $target = "Group: $($g.DisplayName)"
                if ($DryRun) { & $step $target "WouldRemove" "Will be removed from $groupAddr"; return }
                if ("$($g.RecipientTypeDetails)" -eq "GroupMailbox") {
                    $owners = Get-UnifiedLinkSet $g "Owners"
                    if ($owners.Contains($addr)) { Remove-UnifiedGroupLinks -Identity $g.Identity -LinkType Owners -Links $addr -Confirm:$false -ErrorAction Stop }
                    Remove-UnifiedGroupLinks -Identity $g.Identity -LinkType Members -Links $addr -Confirm:$false -ErrorAction Stop
                } else {
                    Remove-DistributionGroupMember -Identity $g.Identity -Member $addr -Confirm:$false @bypass -ErrorAction Stop
                }
                & $step $target "Removed" "Removed from $groupAddr"
            }
        }

        if (-not $mbx) {
            Write-OpLog "$email has no mailbox; mailbox steps skipped" "warn"
            & $step "Mailbox steps" "Skipped" "No mailbox (contact or mail user)"
            return
        }

        # 2. Delegate access
        foreach ($delegate in $Options.Delegates) {
            $target = "Full Access: $delegate"
            try {
                if ($DryRun) { & $step $target "WouldGrant" "$delegate will be able to open the mailbox"; continue }
                Add-MailboxPermission -Identity $mbx.Identity -User $delegate -AccessRights FullAccess -InheritanceType All -AutoMapping $true -Confirm:$false -ErrorAction Stop | Out-Null
                & $step $target "Granted" "$delegate can open the mailbox"
            } catch { & $step $target "Failed" $_.Exception.Message }
        }

        # 3. Forwarding
        if ($Options.ForwardTo) {
            try {
                if ($DryRun) { & $step "Forwarding" "WouldUpdate" "New mail will forward to $($Options.ForwardTo) (copy kept)" }
                else {
                    Set-Mailbox -Identity $mbx.Identity -ForwardingSmtpAddress "smtp:$($Options.ForwardTo)" -DeliverToMailboxAndForward $true -ErrorAction Stop
                    & $step "Forwarding" "Updated" "Forwarding to $($Options.ForwardTo) (copy kept)"
                }
            } catch { & $step "Forwarding" "Failed" $_.Exception.Message }
        }

        # 4. Automatic reply
        if ($Options.AutoReply) {
            try {
                if ($DryRun) { & $step "Automatic reply" "WouldUpdate" "Auto-reply will be turned on" }
                else {
                    Set-MailboxAutoReplyConfiguration -Identity $mbx.Identity -AutoReplyState Enabled -InternalMessage $Options.AutoReply `
                        -ExternalMessage $Options.AutoReply -ExternalAudience All -ErrorAction Stop
                    & $step "Automatic reply" "Updated" "Auto-reply on"
                }
            } catch { & $step "Automatic reply" "Failed" $_.Exception.Message }
        }

        # 5. Hide from the address book
        if ($Options.Hide) {
            try {
                if ($mbx.HiddenFromAddressListsEnabled) { & $step "Address book" "Unchanged" "Already hidden" }
                elseif ($DryRun) { & $step "Address book" "WouldUpdate" "Will be hidden" }
                else { Set-Mailbox -Identity $mbx.Identity -HiddenFromAddressListsEnabled $true -ErrorAction Stop; & $step "Address book" "Hidden" "Hidden from the address book" }
            } catch { & $step "Address book" "Failed" $_.Exception.Message }
        }

        # 6. Convert to shared (last, so the earlier steps run against the user mailbox)
        if ($Options.ConvertToShared) {
            try {
                if ("$($mbx.RecipientTypeDetails)" -eq "SharedMailbox") { & $step "Mailbox type" "Unchanged" "Already shared" }
                elseif ($DryRun) { & $step "Mailbox type" "WouldUpdate" "Will become a shared mailbox" }
                else { Set-Mailbox -Identity $mbx.Identity -Type Shared -ErrorAction Stop; & $step "Mailbox type" "Converted" "Now shared: remove the license in the Microsoft 365 admin center" }
            } catch { & $step "Mailbox type" "Failed" $_.Exception.Message }
        }
        Write-OpLog "Offboarding steps for $email $(if ($DryRun) { 'previewed' } else { 'finished' }). Sign-in blocking and licenses are handled in the Microsoft 365 admin center." "info"
    }
}
