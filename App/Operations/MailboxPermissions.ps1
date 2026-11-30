# Mailbox delegation: Full Access, Send As, Send on Behalf

$PermissionChoices = @("FullAccess", "SendAs", "SendOnBehalf")
$MailboxTargets = @{ Label = "Mailboxes"; Lookup = "mailboxes"; Help = "Shared or user mailboxes." }

# Current state of one permission for one delegate on one mailbox
function Test-MailboxPermission($Mailbox, $Delegate, [string]$Permission) {
    $addr = Get-RecipientAddress $Delegate
    switch ($Permission) {
        "FullAccess" {
            return [bool](Get-MailboxPermission -Identity $Mailbox.Identity -User $addr -ErrorAction SilentlyContinue |
                Where-Object { $_.AccessRights -contains "FullAccess" -and -not $_.IsInherited -and -not $_.Deny })
        }
        "SendAs" {
            return [bool](Get-RecipientPermission -Identity $Mailbox.Identity -Trustee $addr -ErrorAction SilentlyContinue |
                Where-Object { $_.AccessRights -contains "SendAs" })
        }
        "SendOnBehalf" {
            return [bool]($Mailbox.GrantSendOnBehalfTo | Where-Object { Test-SameRecipient $_ $Delegate })
        }
    }
}

Register-AdminOperation @{
    Id = "mbx-grant"; Category = "Mailbox access"; Title = "Grant mailbox access"; Icon = "key"
    Description = "Give people Full Access (open the mailbox), Send As (send as the mailbox) and/or Send on Behalf on shared or user mailboxes."
    Kind = "pairs"
    Users = @{ Label = "People"; Lookup = "people"; Help = "Who gets access." }; Targets = $MailboxTargets
    Fields = @(
        @{ Name = "Permissions"; Label = "Permissions"; Type = "checks"; Options = $PermissionChoices; Default = @("FullAccess", "SendAs") }
        @{ Name = "AutoMapping"; Label = "Add the mailbox to their Outlook automatically (Full Access)"; Type = "toggle"; Default = $true }
    )
    Process = {
        param($Pairs, $Options, $DryRun)
        Invoke-ForEachItem $Pairs {
            param($p)
            $mbx = Resolve-Mailbox $p.Target
            if (-not $mbx) { Add-OpResult $p.User $p.Target "MailboxNotFound" "No mailbox matches"; return }
            $rcpt = Resolve-Recipient $p.User
            if (-not $rcpt) { Add-OpResult $p.User $p.Target "UserNotFound" "Not in the directory"; return }
            $addr = Get-RecipientAddress $rcpt
            foreach ($perm in $Options.Permissions) {
                $extra = @{ Permission = $perm }
                if (Test-MailboxPermission $mbx $rcpt $perm) { Add-OpResult $p.User $p.Target "AlreadyHasAccess" "Already has $perm" $extra; continue }
                if ($DryRun) { Add-OpResult $p.User $p.Target "WouldGrant" "Will get $perm" $extra; continue }
                try {
                    switch ($perm) {
                        "FullAccess"   { Add-MailboxPermission -Identity $mbx.Identity -User $addr -AccessRights FullAccess -InheritanceType All -AutoMapping $Options.AutoMapping -Confirm:$false -ErrorAction Stop | Out-Null }
                        "SendAs"       { Add-RecipientPermission -Identity $mbx.Identity -Trustee $addr -AccessRights SendAs -Confirm:$false -ErrorAction Stop | Out-Null }
                        "SendOnBehalf" { Set-Mailbox -Identity $mbx.Identity -GrantSendOnBehalfTo @{ Add = $addr } -ErrorAction Stop }
                    }
                    Write-OpLog "$($p.User) → $($p.Target): $perm" "ok"
                    Add-OpResult $p.User $p.Target "Granted" "$perm granted" $extra
                } catch {
                    Write-OpLog "$($p.User) → $($p.Target) $($perm): $($_.Exception.Message)" "error"
                    Add-OpResult $p.User $p.Target "Failed" $_.Exception.Message $extra
                }
            }
            Clear-Cached "mbx:$($p.Target.ToLower())"
        }
    }
}

Register-AdminOperation @{
    Id = "mbx-revoke"; Category = "Mailbox access"; Title = "Remove mailbox access"; Icon = "key-off"
    Description = "Take away Full Access, Send As and/or Send on Behalf. Outlook drops an auto-mapped mailbox within a few hours."
    Kind = "pairs"; Destructive = $true
    Users = @{ Label = "People"; Lookup = "people" }; Targets = $MailboxTargets
    Fields = @(
        @{ Name = "Permissions"; Label = "Permissions"; Type = "checks"; Options = $PermissionChoices; Default = $PermissionChoices }
    )
    Process = {
        param($Pairs, $Options, $DryRun)
        Invoke-ForEachItem $Pairs {
            param($p)
            $mbx = Resolve-Mailbox $p.Target
            if (-not $mbx) { Add-OpResult $p.User $p.Target "MailboxNotFound" "No mailbox matches"; return }
            $rcpt = Resolve-Recipient $p.User
            if (-not $rcpt) { $rcpt = [PSCustomObject]@{ PrimarySmtpAddress = $p.User } }
            $addr = Get-RecipientAddress $rcpt
            foreach ($perm in $Options.Permissions) {
                $extra = @{ Permission = $perm }
                if (-not (Test-MailboxPermission $mbx $rcpt $perm)) { Add-OpResult $p.User $p.Target "NoAccess" "Didn't have $perm" $extra; continue }
                if ($DryRun) { Add-OpResult $p.User $p.Target "WouldRemove" "$perm will be removed" $extra; continue }
                try {
                    switch ($perm) {
                        "FullAccess"   { Remove-MailboxPermission -Identity $mbx.Identity -User $addr -AccessRights FullAccess -InheritanceType All -Confirm:$false -ErrorAction Stop }
                        "SendAs"       { Remove-RecipientPermission -Identity $mbx.Identity -Trustee $addr -AccessRights SendAs -Confirm:$false -ErrorAction Stop }
                        "SendOnBehalf" { Set-Mailbox -Identity $mbx.Identity -GrantSendOnBehalfTo @{ Remove = $addr } -ErrorAction Stop }
                    }
                    Write-OpLog "$($p.User) ✕ $($p.Target): $perm" "ok"
                    Add-OpResult $p.User $p.Target "Removed" "$perm removed" $extra
                } catch {
                    Write-OpLog "$($p.User) ✕ $($p.Target) $($perm): $($_.Exception.Message)" "error"
                    Add-OpResult $p.User $p.Target "Failed" $_.Exception.Message $extra
                }
            }
            Clear-Cached "mbx:$($p.Target.ToLower())"
        }
    }
}

Register-AdminOperation @{
    Id = "mbx-permissions"; Category = "Mailbox access"; Title = "Who has access?"; Icon = "search"
    Description = "List everyone with Full Access, Send As or Send on Behalf on the chosen mailboxes."
    ReadOnly = $true
    Fields = @(@{ Name = "Mailboxes"; Label = "Mailboxes"; Type = "list"; Lookup = "mailboxes"; Required = $true })
    Process = {
        param($Options, $DryRun)
        Invoke-ForEachItem $Options.Mailboxes {
            param($name)
            $mbx = Resolve-Mailbox $name
            if (-not $mbx) { Add-OpResult "" $name "MailboxNotFound" "No mailbox matches"; return }
            $target = "$($mbx.PrimarySmtpAddress)"
            $n = 0
            Get-MailboxPermission -Identity $mbx.Identity -ErrorAction SilentlyContinue |
                Where-Object { $_.AccessRights -contains "FullAccess" -and -not $_.IsInherited -and -not $_.Deny -and "$($_.User)" -notmatch "^NT AUTHORITY" } |
                ForEach-Object { $n++; Add-OpResult "$($_.User)" $target "Found" "" @{ Permission = "FullAccess" } }
            Get-RecipientPermission -Identity $mbx.Identity -ErrorAction SilentlyContinue |
                Where-Object { $_.AccessRights -contains "SendAs" -and "$($_.Trustee)" -notmatch "^NT AUTHORITY" } |
                ForEach-Object { $n++; Add-OpResult "$($_.Trustee)" $target "Found" "" @{ Permission = "SendAs" } }
            foreach ($delegate in @($mbx.GrantSendOnBehalfTo)) {
                if ($delegate) { $n++; Add-OpResult "$delegate" $target "Found" "" @{ Permission = "SendOnBehalf" } }
            }
            Write-OpLog "$($target): $n permission entr$(if ($n -eq 1) { 'y' } else { 'ies' })" "ok"
            if (-not $n) { Add-OpResult "" $target "Info" "No delegates" }
        }
    }
}
