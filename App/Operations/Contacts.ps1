# External mail contacts

# "Jane Doe <jane@x.com>", "jane@x.com", or two tab-separated columns (name / email in either order)
function ConvertFrom-ContactLine([string]$Line) {
    $Line = $Line.Trim()
    if (-not $Line) { return $null }
    if ($Line -match '^(?<name>.*?)\s*<(?<email>[^<>\s]+@[^<>\s]+)>$') { return @{ Name = $Matches.name.Trim('"', ' '); Email = $Matches.email } }
    $cells = $Line -split "\t|,(?=[^,]*@)" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    $email = $cells | Where-Object { $_ -match '@' } | Select-Object -First 1
    $name  = ($cells | Where-Object { $_ -notmatch '@' }) -join " "
    if ($email) { return @{ Name = $name; Email = $email } }
    return $null
}

Register-AdminOperation @{
    Id = "contact-create"; Category = "Contacts"; Title = "Create mail contacts"; Icon = "contact"
    Description = "Add outside people to the address book so they can be added to groups and found in Outlook."
    Fields = @(
        @{ Name = "Contacts"; Label = "Contacts"; Type = "textarea"; Required = $true
           Help = "One per line: Jane Doe <jane@partner.com>, or paste Name and Email columns from Excel." }
        @{ Name = "Groups"; Label = "Also add them to these groups"; Type = "list"; Lookup = "dls" }
        @{ Name = "Hidden"; Label = "Hide from the address book"; Type = "toggle"; Default = $false }
    )
    Process = {
        param($Options, $DryRun)
        $entries = @($Options.Contacts -split "\r?\n" | ForEach-Object { ConvertFrom-ContactLine $_ } | Where-Object { $_ })
        if (-not $entries.Count) { throw "No email addresses found in the Contacts box." }
        $bypass = Get-BypassSplat "Add-DistributionGroupMember"

        Invoke-ForEachItem ($entries | ForEach-Object { $_.Email }) {
            param($email)
            $entry = $entries | Where-Object { $_.Email -eq $email } | Select-Object -First 1
            if (-not (Test-EmailAddress $email)) { Add-OpResult $email "" "InvalidEmail" "Not a valid email address"; return }
            $display = if ($entry.Name) { $entry.Name } else { $email }
            $first, $last = if ($entry.Name -match '\s') { $entry.Name -split '\s+', 2 } else { $entry.Name, $null }

            $rcpt = Resolve-Recipient $email
            if ($rcpt) { Add-OpResult $email "(contact)" "AlreadyExists" "Already in the directory as '$($rcpt.DisplayName)' ($($rcpt.RecipientTypeDetails))" }
            elseif ($DryRun) { Add-OpResult $email "(contact)" "WouldCreate" "Contact '$display' will be created" }
            else { $rcpt = New-AdminContact -Email $email -DisplayName $display -FirstName $first -LastName $last -Hidden:$Options.Hidden }

            foreach ($name in $Options.Groups) {
                $group = Resolve-DistributionGroup $name
                if (-not $group) { Add-OpResult $email $name "GroupNotFound" "No distribution group matches"; continue }
                $label = Format-GroupLabel $group
                $members = Get-DLMemberSet $group
                if ($members.Contains($email)) { Add-OpResult $email $label "AlreadyMember" "Already a member"; continue }
                if ($DryRun) { Add-OpResult $email $label "WouldAdd" "Will be added"; continue }
                if (-not $rcpt) { continue }
                Invoke-WithRetry { Add-DistributionGroupMember -Identity $group.Identity -Member $email @bypass -ErrorAction Stop }
                [void]$members.Add($email)
                Add-OpResult $email $label "Added" "Added to group"
            }
        }
    }
}

Register-AdminOperation @{
    Id = "contact-remove"; Category = "Contacts"; Title = "Delete mail contacts"; Icon = "trash"; Advanced = $true
    Description = "Delete mail contacts. They're removed from every group they were in."
    Destructive = $true
    Fields = @(@{ Name = "Contacts"; Label = "Contact email addresses"; Type = "list"; Lookup = "people"; Required = $true })
    Process = {
        param($Options, $DryRun)
        Invoke-ForEachItem $Options.Contacts {
            param($email)
            $contact = Get-MailContact -Identity $email -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $contact) { Add-OpResult $email "" "NotFound" "No mail contact with this address"; return }
            if ($DryRun) { Add-OpResult $email "$($contact.DisplayName)" "WouldDelete" "Contact will be deleted"; return }
            Remove-MailContact -Identity $contact.Identity -Confirm:$false -ErrorAction Stop
            Add-OpResult $email "$($contact.DisplayName)" "Deleted" "Contact deleted"
        }
    }
}
