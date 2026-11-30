# Test double for the Exchange Online cmdlets: an in-memory fake tenant.
# Loaded only by App/Tests/run-tests.sh; never used by the real app.
$global:T = @{
  r = @{}   # address -> recipient
  members = @{ 'ops@contoso.com' = [System.Collections.Generic.List[string]]@('alice@contoso.com') }
  links = @{ 'team@contoso.com|Members' = [System.Collections.Generic.List[string]]@('alice@contoso.com'); 'team@contoso.com|Owners' = [System.Collections.Generic.List[string]]@('alice@contoso.com') }
  fa = @{}; sa = @{}; cal = @{ 'tickets@contoso.com:\Calendar|Default' = 'AvailabilityOnly' }; oof = @{}
}
function global:NewR($addr, $type, $name) {
  $o = [pscustomobject]@{ PrimarySmtpAddress=$addr; DisplayName=$name; Name=$name; Alias=$addr.Split('@')[0]; Identity=$addr; Guid=[guid]::NewGuid();
     DistinguishedName="CN=$name"; RecipientTypeDetails=$type; EmailAddresses=@("SMTP:$addr"); HiddenFromAddressListsEnabled=$false;
     ManagedBy=@(); RequireSenderAuthenticationEnabled=$true; GrantSendOnBehalfTo=@(); ForwardingSmtpAddress=$null; ForwardingAddress=$null; DeliverToMailboxAndForward=$false; ExternalEmailAddress=$null; ExternalDirectoryObjectId=$null;
     ProhibitSendQuota='49.5 GB (53,150,220,288 bytes)'; ArchiveStatus='None'; ArchiveGuid=[guid]::Empty; AutoExpandingArchiveEnabled=$false; ExchangeGuid=[guid]::NewGuid();
     LitigationHoldEnabled=$false; LitigationHoldDate=$null; LitigationHoldOwner=$null; LitigationHoldDuration='Unlimited'; InPlaceHolds=@(); RetentionPolicy='Default MRM Policy';
     RetainDeletedItemsFor='14.00:00:00'; DelayHoldApplied=$false; ComplianceTagHoldApplied=$false; GroupMemberCount=1; GroupExternalMemberCount=0; AccessType='Private' }
  $global:T.r[$addr.ToLower()] = $o; $o }
NewR 'alice@contoso.com' UserMailbox 'Alice' | Out-Null
NewR 'bob@contoso.com' UserMailbox 'Bob' | Out-Null
NewR 'tickets@contoso.com' SharedMailbox 'Tickets' | Out-Null
NewR 'room1@contoso.com' RoomMailbox 'Room 1' | Out-Null
(NewR 'ops@contoso.com' MailUniversalDistributionGroup 'Ops Team').ManagedBy = @('Alice')
(NewR 'team@contoso.com' GroupMailbox 'Team').ManagedBy = @('Alice')
NewR 'partner@ext.com' MailContact 'Partner' | Out-Null
function global:TR($id) { if (-not $id) { return $null }; $k = "$id".ToLower(); if ($global:T.r[$k]) { return $global:T.r[$k] }; $global:T.r.Values | ? { $_.Name -eq $id -or $_.DisplayName -eq $id } | select -first 1 }
function global:Get-ConnectionInformation { [pscustomobject]@{ State='Connected'; TokenStatus='Active'; UserPrincipalName='admin@contoso.com'; TenantID='11111111-1111-1111-1111-111111111111' } }
function global:Connect-ExchangeOnline { [CmdletBinding()] param($UserPrincipalName, [switch]$ShowBanner) }
function global:Disconnect-ExchangeOnline { [CmdletBinding(SupportsShouldProcess)] param() }
function global:Start-Sleep { param($Seconds) }
function global:Start-Process { param($FilePath, $ArgumentList) }
function global:Get-Recipient { [CmdletBinding()] param($Identity, $Filter, $RecipientTypeDetails, $ResultSize)
  if ($Filter) { $dn = ($Filter -replace "^Members -eq '(.*)'$", '$1'); $who = $global:T.r.Values | ? DistinguishedName -eq $dn | select -first 1
    $global:T.members.Keys | ? { $global:T.members[$_] -contains $who.PrimarySmtpAddress } | % { TR $_ }
    $global:T.links.Keys | ? { $_ -like '*|Members' -and $global:T.links[$_] -contains $who.PrimarySmtpAddress } | % { TR ($_.Split('|')[0]) }; return }
  TR $Identity }
function global:Get-EXORecipient { [CmdletBinding()] param($RecipientTypeDetails, $ResultSize) $global:T.r.Values }
function global:Get-EXOMailbox { [CmdletBinding()] param($Identity, $Properties, $RecipientTypeDetails, $ResultSize, [switch]$SoftDeletedMailbox)
  if ($SoftDeletedMailbox) { return $global:T.deleted }
  if ($Identity) { $x = TR $Identity; if ($x -and $x.RecipientTypeDetails -like '*Mailbox' -and $x.RecipientTypeDetails -ne 'GroupMailbox') { $x } else { throw "The mailbox $Identity couldn't be found" } } else { $global:T.r.Values | ? RecipientTypeDetails -in @($RecipientTypeDetails) } }
function global:New-Mailbox { [CmdletBinding()] param([switch]$Shared, $Name, $DisplayName, $PrimarySmtpAddress, $Alias) $a = if ($PrimarySmtpAddress) { $PrimarySmtpAddress } else { "$Alias@contoso.com" }; NewR $a SharedMailbox $DisplayName }
function global:Set-Mailbox { [CmdletBinding()] param($Identity, $Type, $GrantSendOnBehalfTo, $ForwardingSmtpAddress, $ForwardingAddress, $DeliverToMailboxAndForward, $HiddenFromAddressListsEnabled, $EmailAddresses, $LitigationHoldEnabled, $LitigationHoldDuration, $RetentionComment, $RetainDeletedItemsFor)
  $m = TR $Identity
  if ($PSBoundParameters.ContainsKey('LitigationHoldEnabled')) { $m.LitigationHoldEnabled = $LitigationHoldEnabled; $m.LitigationHoldDate = Get-Date; $m.LitigationHoldOwner = 'admin@contoso.com' }
  if ($LitigationHoldDuration) { $m.LitigationHoldDuration = if ($LitigationHoldDuration -eq 'Unlimited') { 'Unlimited' } else { "$LitigationHoldDuration.00:00:00" } }
  if ($RetainDeletedItemsFor) { $m.RetainDeletedItemsFor = "$RetainDeletedItemsFor.00:00:00" }
  if ($PSBoundParameters.ContainsKey('Type')) { $m.RecipientTypeDetails = if ($Type -eq 'Shared') { 'SharedMailbox' } else { 'UserMailbox' } }
  if ($GrantSendOnBehalfTo) { if ($GrantSendOnBehalfTo.Add) { $m.GrantSendOnBehalfTo += (TR $GrantSendOnBehalfTo.Add).Name } else { $n = (TR $GrantSendOnBehalfTo.Remove).Name; $m.GrantSendOnBehalfTo = @($m.GrantSendOnBehalfTo | ? { $_ -ne $n }) } }
  if ($PSBoundParameters.ContainsKey('ForwardingSmtpAddress')) { $m.ForwardingSmtpAddress = $ForwardingSmtpAddress; $m.DeliverToMailboxAndForward = $DeliverToMailboxAndForward }
  if ($PSBoundParameters.ContainsKey('HiddenFromAddressListsEnabled')) { $m.HiddenFromAddressListsEnabled = $HiddenFromAddressListsEnabled }
  if ($EmailAddresses) { if ($EmailAddresses.Add) { $m.EmailAddresses += $EmailAddresses.Add } else { $m.EmailAddresses = @($m.EmailAddresses | ? { $_ -ne $EmailAddresses.Remove }) } } }
function global:Get-DistributionGroup { [CmdletBinding()] param($Identity, $ResultSize) if ($Identity) { $x = TR $Identity; if ($x -and $x.RecipientTypeDetails -like 'MailUniversal*') { $x } } else { $global:T.r.Values | ? RecipientTypeDetails -like 'MailUniversal*' } }
function global:New-DistributionGroup { [CmdletBinding()] param($Name, $DisplayName, $Type, $PrimarySmtpAddress, $Alias, $ManagedBy, $Members) $a = if ($PrimarySmtpAddress) { $PrimarySmtpAddress } else { "$Alias@contoso.com" }; $g = NewR $a MailUniversalDistributionGroup $DisplayName; $global:T.members[$a] = [System.Collections.Generic.List[string]]@($Members); $g }
function global:Set-DistributionGroup { [CmdletBinding()] param($Identity, $ManagedBy, $RequireSenderAuthenticationEnabled, $HiddenFromAddressListsEnabled, $EmailAddresses, [switch]$BypassSecurityGroupManagerCheck)
  $g = TR $Identity
  if ($ManagedBy) { if ($ManagedBy.Add) { $g.ManagedBy += (TR $ManagedBy.Add).Name } else { $n = (TR $ManagedBy.Remove).Name; $g.ManagedBy = @($g.ManagedBy | ? { $_ -ne $n }) } }
  if ($PSBoundParameters.ContainsKey('RequireSenderAuthenticationEnabled')) { $g.RequireSenderAuthenticationEnabled = $RequireSenderAuthenticationEnabled }
  if ($PSBoundParameters.ContainsKey('HiddenFromAddressListsEnabled')) { $g.HiddenFromAddressListsEnabled = $HiddenFromAddressListsEnabled } }
function global:Remove-DistributionGroup { [CmdletBinding(SupportsShouldProcess)] param($Identity, [switch]$BypassSecurityGroupManagerCheck) $global:T.r.Remove("$Identity".ToLower()) }
function global:Get-DistributionGroupMember { [CmdletBinding()] param($Identity, $ResultSize) $g = TR $Identity; $global:T.members["$($g.PrimarySmtpAddress)"] | % { TR $_ } }
function global:Add-DistributionGroupMember { [CmdletBinding()] param($Identity, $Member, [switch]$BypassSecurityGroupManagerCheck) $g = TR $Identity; if (-not (TR $Member)) { throw "Couldn't find object $Member" }; $global:T.members["$($g.PrimarySmtpAddress)"].Add($Member) }
function global:Remove-DistributionGroupMember { [CmdletBinding(SupportsShouldProcess)] param($Identity, $Member, [switch]$BypassSecurityGroupManagerCheck) $g = TR $Identity; [void]$global:T.members["$($g.PrimarySmtpAddress)"].Remove($Member) }
function global:Get-UnifiedGroup { [CmdletBinding()] param($Identity, $ResultSize) if ($Identity) { $x = TR $Identity; if ($x.RecipientTypeDetails -eq 'GroupMailbox') { $x } } else { $global:T.r.Values | ? RecipientTypeDetails -eq GroupMailbox } }
function global:Set-UnifiedGroup { [CmdletBinding()] param($Identity, $HiddenFromAddressListsEnabled, $EmailAddresses) }
function global:Get-UnifiedGroupLinks { [CmdletBinding()] param($Identity, $LinkType, $ResultSize) $global:T.links["$Identity|$LinkType"] | % { TR $_ } }
function global:Add-UnifiedGroupLinks { [CmdletBinding(SupportsShouldProcess)] param($Identity, $LinkType, $Links) $k = "$Identity|$LinkType"; if (-not $global:T.links[$k]) { $global:T.links[$k] = [System.Collections.Generic.List[string]]::new() }; $global:T.links[$k].Add($Links) }
function global:Remove-UnifiedGroupLinks { [CmdletBinding(SupportsShouldProcess)] param($Identity, $LinkType, $Links) [void]$global:T.links["$Identity|$LinkType"].Remove($Links) }
function global:Get-MailboxPermission { [CmdletBinding()] param($Identity, $User) $global:T.fa.Keys | ? { $_ -like "$Identity|*" -and (-not $User -or $_ -eq "$Identity|$User") } | % { [pscustomobject]@{ User=$_.Split('|')[1]; AccessRights=@('FullAccess'); IsInherited=$false; Deny=$false } } }
function global:Add-MailboxPermission { [CmdletBinding(SupportsShouldProcess)] param($Identity, $User, $AccessRights, $InheritanceType, $AutoMapping) $global:T.fa["$Identity|$User"] = 1; [pscustomobject]@{} }
function global:Remove-MailboxPermission { [CmdletBinding(SupportsShouldProcess)] param($Identity, $User, $AccessRights, $InheritanceType) $global:T.fa.Remove("$Identity|$User") }
function global:Get-RecipientPermission { [CmdletBinding()] param($Identity, $Trustee) $global:T.sa.Keys | ? { $_ -like "$Identity|*" -and (-not $Trustee -or $_ -eq "$Identity|$Trustee") } | % { [pscustomobject]@{ Trustee=$_.Split('|')[1]; AccessRights=@('SendAs') } } }
function global:Add-RecipientPermission { [CmdletBinding(SupportsShouldProcess)] param($Identity, $Trustee, $AccessRights) $global:T.sa["$Identity|$Trustee"] = 1; [pscustomobject]@{} }
function global:Remove-RecipientPermission { [CmdletBinding(SupportsShouldProcess)] param($Identity, $Trustee, $AccessRights) $global:T.sa.Remove("$Identity|$Trustee") }
function global:Get-MailboxFolderStatistics { [CmdletBinding()] param($Identity, $FolderScope) if (-not (TR $Identity)) { throw "Mailbox $Identity not found" }; [pscustomobject]@{ FolderType='Calendar'; Name='Calendar' } }
function global:Get-MailboxFolderPermission { [CmdletBinding()] param($Identity, $User)
  $global:T.cal.Keys | ? { $_ -like "$Identity|*" -and (-not $User -or $_ -eq "$Identity|$User") } | % { $u = $_.Split('|')[1]; [pscustomobject]@{ User=[pscustomobject]@{ DisplayName=$(if ($u -eq 'Default') { 'Default' } else { (TR $u).DisplayName }); RecipientPrincipal=$(if ($u -ne 'Default') { TR $u }) }; AccessRights=@($global:T.cal[$_]) } } }
function global:Add-MailboxFolderPermission { [CmdletBinding()] param($Identity, $User, $AccessRights, [switch]$SendNotificationToUser) $global:T.cal["$Identity|$User"] = $AccessRights; [pscustomobject]@{} }
function global:Set-MailboxFolderPermission { [CmdletBinding()] param($Identity, $User, $AccessRights, [switch]$SendNotificationToUser) $global:T.cal["$Identity|$User"] = $AccessRights; [pscustomobject]@{} }
function global:Remove-MailboxFolderPermission { [CmdletBinding(SupportsShouldProcess)] param($Identity, $User) $global:T.cal.Remove("$Identity|$User") }
function global:Get-MailboxAutoReplyConfiguration { [CmdletBinding()] param($Identity) [pscustomobject]@{ AutoReplyState = $(if ($global:T.oof[$Identity]) { $global:T.oof[$Identity] } else { 'Disabled' }) } }
function global:Set-MailboxAutoReplyConfiguration { [CmdletBinding()] param($Identity, $AutoReplyState, $InternalMessage, $ExternalMessage, $ExternalAudience, $StartTime, $EndTime) $global:T.oof[$Identity] = $AutoReplyState }
function global:Get-MailContact { [CmdletBinding()] param($Identity) $x = TR $Identity; if ($x.RecipientTypeDetails -eq 'MailContact') { $x } }
function global:New-MailContact { [CmdletBinding()] param($Name, $DisplayName, $ExternalEmailAddress, $FirstName, $LastName) NewR $ExternalEmailAddress MailContact $DisplayName }
function global:Set-MailContact { [CmdletBinding()] param($Identity, $HiddenFromAddressListsEnabled, $EmailAddresses) }
function global:Remove-MailContact { [CmdletBinding(SupportsShouldProcess)] param($Identity) $global:T.r.Remove("$Identity".ToLower()) }
function global:Set-MailUser { [CmdletBinding()] param($Identity, $HiddenFromAddressListsEnabled, $EmailAddresses) }

# ── Mail troubleshooting / advanced management ──
$global:T.rules = [System.Collections.Generic.List[object]]@(
  [pscustomobject]@{ Name='Newsletters'; RuleIdentity='1001'; Enabled=$true; Description='If the message includes "newsletter" move it to Newsletters'; MoveToFolder='alice@contoso.com:\Newsletters'; ForwardTo=$null; ForwardAsAttachmentTo=$null; RedirectTo=$null; DeleteMessage=$false; SoftDeleteMessage=$false },
  [pscustomobject]@{ Name='.'; RuleIdentity='1002'; Enabled=$true; Description='If the message includes "invoice" forward it to attacker and move it to RSS Feeds'; MoveToFolder='alice@contoso.com:\RSS Feeds'; ForwardTo=@('"Pay" [SMTP:pay@evil.example]'); ForwardAsAttachmentTo=$null; RedirectTo=$null; DeleteMessage=$false; SoftDeleteMessage=$false })
$global:T.cas = @{}
$global:T.devices = [System.Collections.Generic.List[object]]@([pscustomobject]@{ Identity='alice\ExchangeActiveSyncDevices\iPhone§ABC'; DeviceId='ABC123'; DeviceFriendlyName="Alice's iPhone"; DeviceModel='iPhone'; DeviceType='iPhone'; DeviceOS='iOS 19.1'; ClientType='EAS'; DeviceAccessState='Allowed'; FirstSyncTime=(Get-Date).AddHours(-20); LastSuccessSync=(Get-Date).AddMinutes(-5); Mailbox='alice@contoso.com' })
$global:T.deleted = @([pscustomobject]@{ PrimarySmtpAddress='leaver@contoso.com'; DisplayName='Lee Leaver'; Alias='leaver'; Name='Lee Leaver'; RecipientTypeDetails='UserMailbox'; WhenSoftDeleted=(Get-Date).AddDays(-6); ExchangeGuid=[guid]::NewGuid() })
$global:T.restores = [System.Collections.Generic.List[object]]::new()
function global:Get-AcceptedDomain { [CmdletBinding()] param() [pscustomobject]@{ DomainName='contoso.com' } }
function global:Get-MessageTraceV2 { [CmdletBinding()] param($SenderAddress, $RecipientAddress, $StartDate, $EndDate, $Status, $MessageId, $Subject, $SubjectFilterType, $ResultSize)
  $all = @(
    [pscustomobject]@{ Received=(Get-Date).AddHours(-3).ToUniversalTime(); SenderAddress='bob@contoso.com'; RecipientAddress='alice@contoso.com'; Subject='Quarterly report'; Status='Delivered'; FromIP='10.0.0.5'; Size=48211; MessageTraceId=[guid]::NewGuid() },
    [pscustomobject]@{ Received=(Get-Date).AddHours(-2).ToUniversalTime(); SenderAddress='bob@contoso.com'; RecipientAddress='typo@fabrikam.example'; Subject='Quarterly report'; Status='Failed'; FromIP='10.0.0.5'; Size=48211; MessageTraceId=[guid]::NewGuid() },
    [pscustomobject]@{ Received=(Get-Date).AddHours(-1).ToUniversalTime(); SenderAddress='promo@spam.example'; RecipientAddress='alice@contoso.com'; Subject='You won!'; Status='Quarantined'; FromIP='203.0.113.9'; Size=9120; MessageTraceId=[guid]::NewGuid() })
  $all | ? { (-not $SenderAddress -or $_.SenderAddress -eq $SenderAddress) -and (-not $RecipientAddress -or $_.RecipientAddress -eq $RecipientAddress) -and (-not $Status -or $_.Status -eq $Status) -and (-not $Subject -or $_.Subject -like "*$Subject*") } }
function global:Get-MessageTraceDetailV2 { [CmdletBinding()] param($MessageTraceId, $RecipientAddress)
  [pscustomobject]@{ Event='Receive'; Detail='Message received' }
  [pscustomobject]@{ Event='Fail'; Detail='550 5.1.10 RESOLVER.ADR.RecipientNotFound; recipient not found' } }
function global:Get-EXOMailboxStatistics { [CmdletBinding()] param($Identity, [switch]$Archive)
  if ($Archive) { return [pscustomobject]@{ TotalItemSize='2 GB (2,147,483,648 bytes)'; ItemCount=9000 } }
  $big = "$Identity" -eq 'alice@contoso.com'
  [pscustomobject]@{ TotalItemSize=$(if ($big) { '47.1 GB (50,573,000,000 bytes)' } else { '1.1 GB (1,181,116,006 bytes)' }); ItemCount=$(if ($big) { 182000 } else { 4100 }); TotalDeletedItemSize='310 MB (325,058,560 bytes)'; DeletedItemCount=812 } }
function global:Enable-Mailbox { [CmdletBinding()] param($Identity, [switch]$Archive) (TR $Identity).ArchiveStatus = 'Active'; [pscustomobject]@{} }
function global:Get-InboxRule { [CmdletBinding()] param($Mailbox) if ("$Mailbox" -eq 'alice@contoso.com') { $global:T.rules } }
function global:Disable-InboxRule { [CmdletBinding(SupportsShouldProcess)] param($Mailbox, $Identity) ($global:T.rules | ? RuleIdentity -eq $Identity).Enabled = $false }
function global:Enable-InboxRule { [CmdletBinding(SupportsShouldProcess)] param($Mailbox, $Identity) ($global:T.rules | ? RuleIdentity -eq $Identity).Enabled = $true }
function global:Remove-InboxRule { [CmdletBinding(SupportsShouldProcess)] param($Mailbox, $Identity) $r = $global:T.rules | ? RuleIdentity -eq $Identity; [void]$global:T.rules.Remove($r) }
function global:Get-RecoverableItems { [CmdletBinding()] param($Identity, $SubjectContains, $FilterItemType, $FilterStartTime, $FilterEndTime, $ResultSize, $SourceFolder)
  @([pscustomobject]@{ Subject='Contract draft v3'; ItemClass='IPM.Note'; LastModifiedTime=(Get-Date).AddDays(-2); LastParentPath='Inbox\Legal'; OriginalFolderExists=$true; EntryID='E1'; SourceFolder='RecoverableItems' },
    [pscustomobject]@{ Subject='Team lunch'; ItemClass='IPM.Note'; LastModifiedTime=(Get-Date).AddDays(-1); LastParentPath='Inbox'; OriginalFolderExists=$false; EntryID='E2'; SourceFolder='DeletedItems' }) |
    ? { -not $SubjectContains -or $_.Subject -like "*$SubjectContains*" } }
function global:Restore-RecoverableItems { [CmdletBinding()] param($Identity, $EntryID) [pscustomobject]@{ ResultStatus='Succeeded' } }
function global:Get-QuarantineMessage { [CmdletBinding()] param($RecipientAddress, $SenderAddress, $Subject, $StartReceivedDate, $EndReceivedDate, $QuarantineTypes, $PageSize, $Page)
  if ($Page -gt 1) { return }
  @([pscustomobject]@{ Identity='q1'; ReceivedTime=(Get-Date).AddHours(-5); SenderAddress='promo@spam.example'; RecipientAddress=@('alice@contoso.com'); Subject='You won!'; QuarantineTypes='Spam'; ReleaseStatus='NotReleased'; Expires=(Get-Date).AddDays(10); PolicyName='Default' },
    [pscustomobject]@{ Identity='q2'; ReceivedTime=(Get-Date).AddHours(-4); SenderAddress='bad@evil.example'; RecipientAddress=@('alice@contoso.com'); Subject='Invoice.zip'; QuarantineTypes='Malware'; ReleaseStatus='NotReleased'; Expires=(Get-Date).AddDays(25); PolicyName='Default' }) |
    ? { (-not $RecipientAddress -or $_.RecipientAddress -contains $RecipientAddress) -and (-not $QuarantineTypes -or $_.QuarantineTypes -eq $QuarantineTypes) } }
function global:Release-QuarantineMessage { [CmdletBinding()] param($Identity, [switch]$ReleaseToAll, [switch]$ReportFalsePositive) }
function global:Get-EXOCASMailbox { [CmdletBinding()] param($Identity, $Properties)
  $k = "$Identity".ToLower()
  if (-not $global:T.cas[$k]) { $global:T.cas[$k] = [pscustomobject]@{ OWAEnabled=$true; MAPIEnabled=$true; ActiveSyncEnabled=$true; PopEnabled=$true; ImapEnabled=$true; SmtpClientAuthenticationDisabled=$null } }
  $global:T.cas[$k] }
function global:Set-CASMailbox { [CmdletBinding()] param($Identity, $OWAEnabled, $MAPIEnabled, $ActiveSyncEnabled, $PopEnabled, $ImapEnabled, $SmtpClientAuthenticationDisabled)
  $c = Get-EXOCASMailbox -Identity $Identity; foreach ($k in $PSBoundParameters.Keys) { if ($k -notin @('Identity', 'ErrorAction')) { $c.$k = $PSBoundParameters[$k] } } }
function global:Get-EXOMobileDeviceStatistics { [CmdletBinding()] param($Mailbox) $global:T.devices | ? Mailbox -eq "$Mailbox" }
function global:Remove-MobileDevice { [CmdletBinding(SupportsShouldProcess)] param($Identity) $d = $global:T.devices | ? Identity -eq $Identity; [void]$global:T.devices.Remove($d) }
function global:Search-UnifiedAuditLog { [CmdletBinding()] param($StartDate, $EndDate, $UserIds, $Operations, $ResultSize)
  [pscustomobject]@{ Operations='New-InboxRule'; CreationDate=(Get-Date).AddHours(-19); AuditData='{"ClientIP":"198.51.100.7:51234","Parameters":[{"Name":"Name","Value":"."},{"Name":"ForwardTo","Value":"pay@evil.example"}]}' }
  [pscustomobject]@{ Operations='UserLoggedIn'; CreationDate=(Get-Date).AddHours(-20); AuditData='{"ClientIP":"198.51.100.7"}' }
  [pscustomobject]@{ Operations='UserLoggedIn'; CreationDate=(Get-Date).AddHours(-2); AuditData='{"ClientIP":"10.0.0.5"}' } }
function global:New-MailboxRestoreRequest { [CmdletBinding()] param($Name, $SourceMailbox, $TargetMailbox, [switch]$AllowLegacyDNMismatch, $TargetRootFolder)
  $r = [pscustomobject]@{ Name=$Name; Identity=$Name; Status='Queued'; Source='leaver'; Target=$TargetMailbox }; $global:T.restores.Add($r); $r }
function global:Get-MailboxRestoreRequest { [CmdletBinding()] param($ResultSize) $global:T.restores }
function global:Get-MailboxRestoreRequestStatistics { [CmdletBinding()] param($Identity) [pscustomobject]@{ SourceAlias='leaver'; TargetAlias='bob'; PercentComplete=40; ItemsTransferred=1200; BytesTransferred='310 MB (325,058,560 bytes)' } }
