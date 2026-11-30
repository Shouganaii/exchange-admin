# Distribution groups and mail-enabled security groups

$PeopleField = @{ Label = "People"; Lookup = "people"; Help = "Email addresses. Paste a whole column from Excel." }
$GroupsField = @{ Label = "Groups"; Lookup = "dls"; Email = $false; Help = "Group email, alias or name." }

Register-AdminOperation @{
    Id = "dl-add-members"; Category = "Distribution groups"; Title = "Add members"; Icon = "user-plus"
    Description = "Add people to one or more distribution groups. Anyone already in a group is skipped. Addresses outside your organization can be created as mail contacts first."
    Kind = "pairs"; Workbook = "distro"
    Users = $PeopleField; Targets = $GroupsField
    Fields = @(
        @{ Name = "CreateContacts"; Label = "Create mail contacts for addresses not in the directory"; Type = "toggle"; Default = $true }
    )
    Process = {
        param($Pairs, $Options, $DryRun)
        $bypass = Get-BypassSplat "Add-DistributionGroupMember"
        $people = Resolve-People -Pairs $Pairs -CreateContacts:$Options.CreateContacts -DryRun:$DryRun
        Invoke-ForEachItem $Pairs {
            param($p)
            $group = Resolve-DistributionGroup $p.Target
            if (-not $group) { Add-OpResult $p.User $p.Target "GroupNotFound" "No distribution group matches this name or email"; return }
            $label = Format-GroupLabel $group
            $rcpt = $people[$p.User.ToLower()]
            if (-not $rcpt) { Add-OpResult $p.User $label "UserNotFound" "Not in the directory and no contact was created"; return }
            $members = Get-DLMemberSet $group
            $addr = Get-RecipientAddress $rcpt
            if ($members.Contains($addr) -or $members.Contains($p.User)) { Add-OpResult $p.User $label "AlreadyMember" "Already a member"; return }
            if ($DryRun) { Add-OpResult $p.User $label "WouldAdd" "Will be added"; return }
            try {
                Invoke-WithRetry { Add-DistributionGroupMember -Identity $group.Identity -Member $addr @bypass -ErrorAction Stop }
            } catch {
                if ($_.Exception.Message -match "already a member") { Add-OpResult $p.User $label "AlreadyMember" "Already a member"; return }
                throw
            }
            [void]$members.Add($addr)
            Write-OpLog "$($p.User) → $($group.DisplayName)" "ok"
            Add-OpResult $p.User $label "Added" "Added to group"
        }
    }
}

Register-AdminOperation @{
    Id = "dl-remove-members"; Category = "Distribution groups"; Title = "Remove members"; Icon = "user-minus"
    Description = "Remove people from one or more distribution groups. People who aren't members are reported and skipped."
    Kind = "pairs"; Workbook = "distro"; Destructive = $true
    Users = $PeopleField; Targets = $GroupsField
    Process = {
        param($Pairs, $Options, $DryRun)
        $bypass = Get-BypassSplat "Remove-DistributionGroupMember"
        Invoke-ForEachItem $Pairs {
            param($p)
            $group = Resolve-DistributionGroup $p.Target
            if (-not $group) { Add-OpResult $p.User $p.Target "GroupNotFound" "No distribution group matches this name or email"; return }
            $label = Format-GroupLabel $group
            $members = Get-DLMemberSet $group
            $addr = $p.User
            if (-not $members.Contains($addr)) {
                $rcpt = Resolve-Recipient $p.User
                if ($rcpt) { $addr = Get-RecipientAddress $rcpt }
            }
            if (-not $members.Contains($addr)) { Add-OpResult $p.User $label "NotMember" "Not a member; nothing to remove"; return }
            if ($DryRun) { Add-OpResult $p.User $label "WouldRemove" "Will be removed"; return }
            Remove-DistributionGroupMember -Identity $group.Identity -Member $addr -Confirm:$false @bypass -ErrorAction Stop
            [void]$members.Remove($addr)
            Write-OpLog "$($p.User) ✕ $($group.DisplayName)" "ok"
            Add-OpResult $p.User $label "Removed" "Removed from group"
        }
    }
}

Register-AdminOperation @{
    Id = "dl-members"; Category = "Distribution groups"; Title = "List members"; Icon = "list"
    Description = "Show everyone in one or more groups. Save the results as an Excel report, or send them straight into another task (for example, copy members to a different group)."
    ReadOnly = $true
    Fields = @(
        @{ Name = "Groups"; Label = "Groups"; Type = "list"; Lookup = "dls"; Required = $true }
    )
    Process = {
        param($Options, $DryRun)
        Invoke-ForEachItem $Options.Groups {
            param($name)
            $group = Resolve-DistributionGroup $name
            if (-not $group) { Add-OpResult "" $name "GroupNotFound" "No distribution group matches"; return }
            $members = @(Get-DistributionGroupMember -Identity $group.Identity -ResultSize Unlimited | Sort-Object DisplayName)
            Write-OpLog "$($group.DisplayName): $($members.Count) member(s)" "ok"
            foreach ($m in $members) {
                Add-OpResult (Get-RecipientAddress $m) "$($group.PrimarySmtpAddress)" "Member" "" @{ Name = $m.DisplayName; Type = "$($m.RecipientTypeDetails)" }
            }
        }
    }
}

Register-AdminOperation @{
    Id = "dl-create"; Category = "Distribution groups"; Title = "Create group"; Icon = "plus-square"
    Description = "Create a new distribution group (or mail-enabled security group) with owners and starting members."
    Fields = @(
        @{ Name = "DisplayName"; Label = "Display name"; Type = "text"; Required = $true; Help = "Shown in the address book, e.g. Ticket Operations" }
        @{ Name = "Email"; Label = "Email address or alias"; Type = "text"; Required = $true; Help = "ticketops@yourdomain.com, or just ticketops to use the default domain" }
        @{ Name = "GroupType"; Label = "Type"; Type = "select"; Options = @("Distribution", "Security"); Default = "Distribution" }
        @{ Name = "Owners"; Label = "Owners"; Type = "list"; Lookup = "people"; Help = "Can manage membership in Outlook. Leave blank to make you the owner." }
        @{ Name = "Members"; Label = "Members"; Type = "list"; Lookup = "people" }
        @{ Name = "AllowExternal"; Label = "Allow email from outside the organization"; Type = "toggle"; Default = $false }
        @{ Name = "Hidden"; Label = "Hide from the address book"; Type = "toggle"; Default = $false }
    )
    Process = {
        param($Options, $DryRun)
        $existing = Get-Recipient -Identity $Options.Email -ErrorAction SilentlyContinue
        if ($existing) { Add-OpResult "" $Options.Email "AlreadyExists" "Address is already used by '$($existing.DisplayName)' ($($existing.RecipientTypeDetails))"; return }
        $summary = "$($Options.GroupType) group · $(@($Options.Owners).Count) owner(s) · $(@($Options.Members).Count) member(s) · external mail $(if ($Options.AllowExternal) { 'allowed' } else { 'blocked' })"
        if ($DryRun) { Add-OpResult "" $Options.Email "WouldCreate" $summary; return }

        $params = @{ Name = $Options.DisplayName; DisplayName = $Options.DisplayName; Type = $Options.GroupType; ErrorAction = "Stop" }
        if ($Options.Email -match "@") { $params.PrimarySmtpAddress = $Options.Email } else { $params.Alias = $Options.Email }
        if (@($Options.Owners).Count)  { $params.ManagedBy = @($Options.Owners) }
        if (@($Options.Members).Count) { $params.Members = @($Options.Members) }
        $group = New-DistributionGroup @params
        Invoke-WithRetry {
            Set-DistributionGroup -Identity $group.Identity -RequireSenderAuthenticationEnabled (-not $Options.AllowExternal) `
                -HiddenFromAddressListsEnabled $Options.Hidden -ErrorAction Stop
        }
        Write-OpLog "Created $($group.DisplayName) <$($group.PrimarySmtpAddress)>" "ok"
        Add-OpResult "" "$($group.PrimarySmtpAddress)" "Created" $summary
    }
}

Register-AdminOperation @{
    Id = "dl-owners"; Category = "Distribution groups"; Title = "Add / remove owners"; Icon = "shield"; Advanced = $true
    Description = "Change who can manage a group's membership."
    Kind = "pairs"; DangerWhen = @{ Action = "Remove" }
    Users = @{ Label = "Owners"; Lookup = "people" }; Targets = $GroupsField
    Fields = @(
        @{ Name = "Action"; Label = "Action"; Type = "select"; Options = @("Add", "Remove"); Default = "Add" }
    )
    Process = {
        param($Pairs, $Options, $DryRun)
        $bypass = Get-BypassSplat "Set-DistributionGroup"
        Invoke-ForEachItem $Pairs {
            param($p)
            $group = Resolve-DistributionGroup $p.Target
            if (-not $group) { Add-OpResult $p.User $p.Target "GroupNotFound" "No distribution group matches"; return }
            $label = Format-GroupLabel $group
            $rcpt = Resolve-Recipient $p.User
            if (-not $rcpt) { Add-OpResult $p.User $label "UserNotFound" "Not in the directory"; return }
            $isOwner = [bool]($group.ManagedBy | Where-Object { Test-SameRecipient $_ $rcpt })
            $addr = Get-RecipientAddress $rcpt
            if ($Options.Action -eq "Add") {
                if ($isOwner) { Add-OpResult $p.User $label "Unchanged" "Already an owner"; return }
                if ($DryRun) { Add-OpResult $p.User $label "WouldAdd" "Will become an owner"; return }
                Set-DistributionGroup -Identity $group.Identity -ManagedBy @{ Add = $addr } @bypass -ErrorAction Stop
                Add-OpResult $p.User $label "Added" "Now an owner"
            } else {
                if (-not $isOwner) { Add-OpResult $p.User $label "NotMember" "Isn't an owner"; return }
                if ($DryRun) { Add-OpResult $p.User $label "WouldRemove" "Will no longer be an owner"; return }
                Set-DistributionGroup -Identity $group.Identity -ManagedBy @{ Remove = $addr } @bypass -ErrorAction Stop
                Add-OpResult $p.User $label "Removed" "No longer an owner"
            }
            Clear-Cached "dl:$($p.Target.ToLower())"
        }
    }
}

Register-AdminOperation @{
    Id = "dl-external"; Category = "Distribution groups"; Title = "External senders"; Icon = "globe"; Advanced = $true
    Description = "Allow or block email to these groups from outside the organization."
    Fields = @(
        @{ Name = "Groups"; Label = "Groups"; Type = "list"; Lookup = "dls"; Required = $true }
        @{ Name = "Setting"; Label = "Setting"; Type = "select"; Options = @("Allow external senders", "Internal senders only"); Default = "Allow external senders" }
    )
    Process = {
        param($Options, $DryRun)
        $requireAuth = $Options.Setting -eq "Internal senders only"
        $bypass = Get-BypassSplat "Set-DistributionGroup"
        Invoke-ForEachItem $Options.Groups {
            param($name)
            $group = Resolve-DistributionGroup $name
            if (-not $group) { Add-OpResult "" $name "GroupNotFound" "No distribution group matches"; return }
            $label = Format-GroupLabel $group
            if ($group.RequireSenderAuthenticationEnabled -eq $requireAuth) { Add-OpResult "" $label "Unchanged" "Already: $($Options.Setting)"; return }
            if ($DryRun) { Add-OpResult "" $label "WouldUpdate" "Will change to: $($Options.Setting)"; return }
            Set-DistributionGroup -Identity $group.Identity -RequireSenderAuthenticationEnabled $requireAuth @bypass -ErrorAction Stop
            Add-OpResult "" $label "Updated" $Options.Setting
        }
    }
}

Register-AdminOperation @{
    Id = "dl-delete"; Category = "Distribution groups"; Title = "Delete group"; Icon = "trash"; Advanced = $true
    Description = "Permanently delete distribution groups. The preview shows how many members each one has."
    Destructive = $true
    Fields = @(
        @{ Name = "Groups"; Label = "Groups"; Type = "list"; Lookup = "dls"; Required = $true }
    )
    Process = {
        param($Options, $DryRun)
        $bypass = Get-BypassSplat "Remove-DistributionGroup"
        Invoke-ForEachItem $Options.Groups {
            param($name)
            $group = Resolve-DistributionGroup $name
            if (-not $group) { Add-OpResult "" $name "GroupNotFound" "No distribution group matches"; return }
            $label = Format-GroupLabel $group
            $count = (Get-DLMemberSet $group).Count
            if ($DryRun) { Add-OpResult "" $label "WouldDelete" "Has $count member(s)"; return }
            Remove-DistributionGroup -Identity $group.Identity -Confirm:$false @bypass -ErrorAction Stop
            Write-OpLog "Deleted $label" "ok"
            Add-OpResult "" $label "Deleted" "Deleted (had $count member(s))"
        }
    }
}
