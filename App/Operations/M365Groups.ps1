# Microsoft 365 groups (Teams / Outlook groups)

$M365Targets = @{ Label = "Microsoft 365 groups"; Lookup = "m365"; Email = $false; Help = "Group email or name." }
$RoleField   = @{ Name = "Role"; Label = "Role"; Type = "select"; Options = @("Member", "Owner"); Default = "Member"; Help = "Owners are also made members." }

Register-AdminOperation @{
    Id = "m365-add"; Category = "Microsoft 365 groups"; Title = "Add members / owners"; Icon = "user-plus"
    Description = "Add people to Microsoft 365 groups (the groups behind Teams and shared Outlook groups) as members or owners."
    Kind = "pairs"
    Users = @{ Label = "People"; Lookup = "people"; Help = "People in your organization, or existing guests." }; Targets = $M365Targets
    Fields = @($RoleField)
    Process = {
        param($Pairs, $Options, $DryRun)
        Invoke-ForEachItem $Pairs {
            param($p)
            $group = Resolve-UnifiedGroup $p.Target
            if (-not $group) { Add-OpResult $p.User $p.Target "GroupNotFound" "No Microsoft 365 group matches"; return }
            $label = Format-GroupLabel $group
            $rcpt = Resolve-Recipient $p.User
            if (-not $rcpt) { Add-OpResult $p.User $label "UserNotFound" "Not in the directory (invite them as a guest first)"; return }
            $addr = Get-RecipientAddress $rcpt
            $members = Get-UnifiedLinkSet $group "Members"
            $owners  = Get-UnifiedLinkSet $group "Owners"

            if ($Options.Role -eq "Owner" -and $owners.Contains($addr)) { Add-OpResult $p.User $label "Unchanged" "Already an owner"; return }
            if ($Options.Role -eq "Member" -and $members.Contains($addr)) { Add-OpResult $p.User $label "AlreadyMember" "Already a member"; return }
            if ($DryRun) { Add-OpResult $p.User $label "WouldAdd" "Will be added as $($Options.Role.ToLower())"; return }

            if (-not $members.Contains($addr)) {
                Add-UnifiedGroupLinks -Identity $group.Identity -LinkType Members -Links $addr -Confirm:$false -ErrorAction Stop
                [void]$members.Add($addr)
            }
            if ($Options.Role -eq "Owner") {
                Add-UnifiedGroupLinks -Identity $group.Identity -LinkType Owners -Links $addr -Confirm:$false -ErrorAction Stop
                [void]$owners.Add($addr)
            }
            Write-OpLog "$($p.User) → $($group.DisplayName) ($($Options.Role))" "ok"
            Add-OpResult $p.User $label "Added" "Added as $($Options.Role.ToLower())"
        }
    }
}

Register-AdminOperation @{
    Id = "m365-remove"; Category = "Microsoft 365 groups"; Title = "Remove members / owners"; Icon = "user-minus"
    Description = "Remove people from Microsoft 365 groups. Removing a member who is also an owner removes both. Exchange won't remove a group's last owner."
    Kind = "pairs"; Destructive = $true
    Users = @{ Label = "People"; Lookup = "people" }; Targets = $M365Targets
    Fields = @(@{ Name = "Role"; Label = "Remove as"; Type = "select"; Options = @("Member", "Owner"); Default = "Member"; Help = "Owner: keeps them as a member, just takes away ownership." })
    Process = {
        param($Pairs, $Options, $DryRun)
        Invoke-ForEachItem $Pairs {
            param($p)
            $group = Resolve-UnifiedGroup $p.Target
            if (-not $group) { Add-OpResult $p.User $p.Target "GroupNotFound" "No Microsoft 365 group matches"; return }
            $label = Format-GroupLabel $group
            $rcpt = Resolve-Recipient $p.User
            $addr = if ($rcpt) { Get-RecipientAddress $rcpt } else { $p.User }
            $members = Get-UnifiedLinkSet $group "Members"
            $owners  = Get-UnifiedLinkSet $group "Owners"
            $isOwner = $owners.Contains($addr)

            if ($Options.Role -eq "Owner") {
                if (-not $isOwner) { Add-OpResult $p.User $label "NotMember" "Isn't an owner"; return }
                if ($DryRun) { Add-OpResult $p.User $label "WouldRemove" "Ownership will be removed (stays a member)"; return }
                Remove-UnifiedGroupLinks -Identity $group.Identity -LinkType Owners -Links $addr -Confirm:$false -ErrorAction Stop
                [void]$owners.Remove($addr)
                Add-OpResult $p.User $label "Removed" "No longer an owner"
                return
            }
            if (-not $members.Contains($addr)) { Add-OpResult $p.User $label "NotMember" "Not a member; nothing to remove"; return }
            if ($DryRun) { Add-OpResult $p.User $label "WouldRemove" "Will be removed$(if ($isOwner) { ' (also as owner)' })"; return }
            if ($isOwner) {
                Remove-UnifiedGroupLinks -Identity $group.Identity -LinkType Owners -Links $addr -Confirm:$false -ErrorAction Stop
                [void]$owners.Remove($addr)
            }
            Remove-UnifiedGroupLinks -Identity $group.Identity -LinkType Members -Links $addr -Confirm:$false -ErrorAction Stop
            [void]$members.Remove($addr)
            Write-OpLog "$($p.User) ✕ $($group.DisplayName)" "ok"
            Add-OpResult $p.User $label "Removed" "Removed$(if ($isOwner) { ' (was also an owner)' })"
        }
    }
}

Register-AdminOperation @{
    Id = "m365-members"; Category = "Microsoft 365 groups"; Title = "List members"; Icon = "list"
    Description = "Show the members and owners of Microsoft 365 groups."
    ReadOnly = $true
    Fields = @(@{ Name = "Groups"; Label = "Microsoft 365 groups"; Type = "list"; Lookup = "m365"; Required = $true })
    Process = {
        param($Options, $DryRun)
        Invoke-ForEachItem $Options.Groups {
            param($name)
            $group = Resolve-UnifiedGroup $name
            if (-not $group) { Add-OpResult "" $name "GroupNotFound" "No Microsoft 365 group matches"; return }
            $owners = Get-UnifiedLinkSet $group "Owners"
            $links = @(Get-UnifiedGroupLinks -Identity $group.Identity -LinkType Members -ResultSize Unlimited | Sort-Object DisplayName)
            Write-OpLog "$($group.DisplayName): $($links.Count) member(s), $($owners.Count) owner(s)" "ok"
            foreach ($m in $links) {
                $addr = "$($m.PrimarySmtpAddress)"
                $role = if ($owners.Contains($addr)) { "Owner" } else { "Member" }
                Add-OpResult $addr "$($group.PrimarySmtpAddress)" $role "" @{ Name = $m.DisplayName; Type = "$($m.RecipientTypeDetails)" }
            }
        }
    }
}
