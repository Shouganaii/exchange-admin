# Shared calendar permissions (same logic as SharedCalendar/*.ps1)

$CalendarRights = @("Editor", "PublishingEditor", "Owner", "Author", "NonEditingAuthor", "PublishingAuthor",
                    "Contributor", "Reviewer", "LimitedDetails", "AvailabilityOnly", "None")
# Exchange can only email a sharing invitation for these levels
$InviteRights = @("AvailabilityOnly", "LimitedDetails", "Reviewer", "Editor")
$CalendarTargets = @{ Label = "Calendars"; Lookup = "calendars"; Help = "Email of the mailbox that owns the calendar (shared, room or person)." }

Register-AdminOperation @{
    Id = "cal-grant"; Category = "Calendars"; Title = "Grant calendar access"; Icon = "calendar-plus"
    Description = "Give people access to shared, room or personal calendars. Existing access is updated to the new level. Sharing invitations are emailed where Exchange supports it."
    Kind = "pairs"; Workbook = "calendar"
    Users = @{ Label = "People"; Lookup = "people" }; Targets = $CalendarTargets
    Fields = @(
        @{ Name = "AccessRights"; Label = "Access level"; Type = "select"; Options = $CalendarRights; Default = "Editor"
           Help = "Editor: full edit · Author: own events · Reviewer: read all · LimitedDetails: subject & location · AvailabilityOnly: free/busy" }
        @{ Name = "SendInvite"; Label = "Email a sharing invitation (Editor, Reviewer, LimitedDetails, AvailabilityOnly)"; Type = "toggle"; Default = $true }
    )
    Process = {
        param($Pairs, $Options, $DryRun)
        $setCanInvite = (Get-Command Set-MailboxFolderPermission).Parameters.ContainsKey("SendNotificationToUser")
        Invoke-ForEachItem $Pairs {
            param($p)
            $rights = if ($p.Rights -and $CalendarRights -contains $p.Rights) { $p.Rights } else { $Options.AccessRights }
            $extra = @{ AccessRights = $rights }
            try { $calId = Get-CalendarFolderId $p.Target }
            catch { Add-OpResult $p.User $p.Target "CalendarNotFound" $_.Exception.Message $extra; return }

            $existing = Get-MailboxFolderPermission -Identity $calId -User $p.User -ErrorAction SilentlyContinue
            if ($existing -and @($existing.AccessRights).Count -eq 1 -and $existing.AccessRights -contains $rights) {
                Add-OpResult $p.User $p.Target "AlreadyHasAccess" "Already has $rights" $extra; return
            }
            $before = if ($existing) { $existing.AccessRights -join ", " }
            if ($DryRun) {
                if ($existing) { Add-OpResult $p.User $p.Target "WouldUpdate" "$before → $rights" $extra }
                else { Add-OpResult $p.User $p.Target "WouldGrant" "Will get $rights" $extra }
                return
            }

            $params = @{ Identity = $calId; User = $p.User; AccessRights = $rights; ErrorAction = "Stop" }
            # Passing SendNotificationToUser with an unsupported level makes the whole change fail
            $invite = $Options.SendInvite -and ($InviteRights -contains $rights) -and (-not $existing -or $setCanInvite)
            if ($invite) { $params.SendNotificationToUser = $true }
            if ($existing) { Set-MailboxFolderPermission @params | Out-Null } else { Add-MailboxFolderPermission @params | Out-Null }

            $note = if ($invite) { "sharing invite emailed" } else { "no invite: they add it in Outlook via Add calendar → From directory" }
            Write-OpLog "$($p.User) → $($p.Target) as $rights ($note)" "ok"
            if ($existing) { Add-OpResult $p.User $p.Target "Updated" "Changed from $before; $note" $extra }
            else { Add-OpResult $p.User $p.Target "Granted" "Granted; $note" $extra }
        }
    }
}

# Other routes that still expose the calendar after a user's own entry is gone
function Get-RemainingCalendarAccess([string]$CalendarId, [string]$Mailbox, [string]$User) {
    $notes = @()
    $perms = Get-Cached "calperms:$CalendarId" { @(Get-MailboxFolderPermission -Identity $CalendarId -ErrorAction SilentlyContinue) }

    $default = $perms | Where-Object { "$($_.User.DisplayName)" -eq "Default" }
    if ($default -and -not ($default.AccessRights | Where-Object { $_ -in @("None", "AvailabilityOnly") })) {
        $notes += "Default (everyone) has $($default.AccessRights -join ', ')"
    }
    foreach ($entry in $perms) {
        $name = "$($entry.User.DisplayName)"
        if ($name -in @("Default", "Anonymous") -or ($entry.AccessRights -contains "None")) { continue }
        $rcpt = Resolve-Recipient $name
        if (-not $rcpt -or "$($rcpt.RecipientTypeDetails)" -notmatch "Group") { continue }
        $members = if ("$($rcpt.RecipientTypeDetails)" -eq "GroupMailbox") {
            Get-UnifiedGroupLinks -Identity $rcpt.Identity -LinkType Members -ResultSize Unlimited -ErrorAction SilentlyContinue
        } else {
            Get-DistributionGroupMember -Identity $rcpt.Identity -ResultSize Unlimited -ErrorAction SilentlyContinue
        }
        if ($members | Where-Object { "$($_.PrimarySmtpAddress)" -eq $User }) {
            $notes += "member of '$name', which has $($entry.AccessRights -join ', ')"
        }
    }
    $full = Get-MailboxPermission -Identity $Mailbox -User $User -ErrorAction SilentlyContinue |
        Where-Object { $_.AccessRights -contains "FullAccess" -and -not $_.IsInherited -and -not $_.Deny }
    if ($full) { $notes += "has Full Access to the whole mailbox (use Remove mailbox access)" }
    return $notes
}

Register-AdminOperation @{
    Id = "cal-remove"; Category = "Calendars"; Title = "Remove calendar access"; Icon = "calendar-minus"
    Description = "Remove people's calendar permissions, and flag anyone who can still see the calendar another way (Default permission, a group, or Full Access)."
    Kind = "pairs"; Workbook = "calendar"; Destructive = $true
    Users = @{ Label = "People"; Lookup = "people" }; Targets = $CalendarTargets
    Process = {
        param($Pairs, $Options, $DryRun)
        Invoke-ForEachItem $Pairs {
            param($p)
            try { $calId = Get-CalendarFolderId $p.Target }
            catch { Add-OpResult $p.User $p.Target "CalendarNotFound" $_.Exception.Message; return }

            $existing = Get-MailboxFolderPermission -Identity $calId -User $p.User -ErrorAction SilentlyContinue
            if (-not $existing) {
                $other = Get-RemainingCalendarAccess $calId $p.Target $p.User
                if ($other) { Add-OpResult $p.User $p.Target "StillHasAccess" ("No direct entry, but: " + ($other -join "; ")) }
                else { Add-OpResult $p.User $p.Target "NoAccess" "Had no permission on this calendar" }
                return
            }
            $before = $existing.AccessRights -join ", "
            $extra = @{ PreviousRights = $before }
            if ($DryRun) { Add-OpResult $p.User $p.Target "WouldRemove" "Currently $before" $extra; return }

            Remove-MailboxFolderPermission -Identity $calId -User $p.User -Confirm:$false -ErrorAction Stop
            $other = Get-RemainingCalendarAccess $calId $p.Target $p.User
            if ($other) {
                Write-OpLog "$($p.User) removed from $($p.Target) but still has access: $($other -join '; ')" "warn"
                Add-OpResult $p.User $p.Target "StillHasAccess" ("Own entry removed, but: " + ($other -join "; ")) $extra
            } else {
                Write-OpLog "$($p.User) ✕ $($p.Target) (was $before)" "ok"
                Add-OpResult $p.User $p.Target "Removed" "Removed (was $before)" $extra
            }
        }
    }
}

Register-AdminOperation @{
    Id = "cal-permissions"; Category = "Calendars"; Title = "Who has access?"; Icon = "search"
    Description = "List every permission entry on the chosen calendars, including Default (everyone) and Anonymous."
    ReadOnly = $true
    Fields = @(@{ Name = "Calendars"; Label = "Calendars"; Type = "list"; Lookup = "calendars"; Required = $true })
    Process = {
        param($Options, $DryRun)
        Invoke-ForEachItem $Options.Calendars {
            param($name)
            try { $calId = Get-CalendarFolderId $name }
            catch { Add-OpResult "" $name "CalendarNotFound" $_.Exception.Message; return }
            $perms = @(Get-MailboxFolderPermission -Identity $calId -ErrorAction Stop)
            Write-OpLog "$($name): $($perms.Count) entr$(if ($perms.Count -eq 1) { 'y' } else { 'ies' })" "ok"
            foreach ($perm in $perms) {
                $who = if ($perm.User.RecipientPrincipal) { "$($perm.User.RecipientPrincipal.PrimarySmtpAddress)" } else { "$($perm.User.DisplayName)" }
                if (-not $who) { $who = "$($perm.User)" }
                Add-OpResult $who $name "Found" "$($perm.User.DisplayName)" @{ AccessRights = ($perm.AccessRights -join ", ") }
            }
        }
    }
}

Register-AdminOperation @{
    Id = "cal-default"; Category = "Calendars"; Title = "Organization-wide visibility"; Icon = "users"; Advanced = $true
    Description = "Set what everyone in the organization (the Default entry) can see on these calendars."
    Fields = @(
        @{ Name = "Calendars"; Label = "Calendars"; Type = "list"; Lookup = "calendars"; Required = $true }
        @{ Name = "Level"; Label = "Everyone can see"; Type = "select"; Options = @("AvailabilityOnly", "LimitedDetails", "Reviewer", "None"); Default = "AvailabilityOnly"
           Help = "AvailabilityOnly is Exchange's normal default (free/busy only)." }
    )
    Process = {
        param($Options, $DryRun)
        Invoke-ForEachItem $Options.Calendars {
            param($name)
            try { $calId = Get-CalendarFolderId $name }
            catch { Add-OpResult "Default" $name "CalendarNotFound" $_.Exception.Message; return }
            $current = Get-MailboxFolderPermission -Identity $calId -User Default -ErrorAction SilentlyContinue
            $before = if ($current) { $current.AccessRights -join ", " } else { "(none)" }
            if ($before -eq $Options.Level) { Add-OpResult "Default" $name "Unchanged" "Already $before"; return }
            if ($DryRun) { Add-OpResult "Default" $name "WouldUpdate" "$before → $($Options.Level)"; return }
            Set-MailboxFolderPermission -Identity $calId -User Default -AccessRights $Options.Level -ErrorAction Stop
            Add-OpResult "Default" $name "Updated" "$before → $($Options.Level)"
        }
    }
}
