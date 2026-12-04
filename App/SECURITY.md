# Exchange Admin app: security overview

Prepared for information security review. This describes how the app is built, what it can reach, what it stores, and which controls are configurable. It is a self-assessment against common secure-development guidance (OWASP ASVS L1/L2 themes, least privilege, auditability), **not** a formal certification. Approval is your infosec team's decision.

## 1. What it is

A native macOS app for Exchange Online administrators. It runs entirely on the admin's own Mac:

```
 Exchange Admin.app (SwiftUI window)
        │  private stdin/stdout pipes to its own child process (no network port)
        ▼
 PowerShell 7 engine (Contents/Resources/Engine: Host.ps1 → Core.ps1, Engine.ps1, Operations/)
        │  ExchangeOnlineManagement module (Microsoft)
        ▼
 Exchange Online (HTTPS, Microsoft endpoints only)
```

- No server, web server, cloud service, database or third-party API is involved. The only remote system it talks to is Microsoft 365 (`outlook.office365.com`, `login.microsoftonline.com`).
- All changes are made with Microsoft's official **ExchangeOnlineManagement** PowerShell module, using the signed-in admin's own permissions.
- The engine scripts and `settings.json` are copied **inside the signed app bundle** at build time, so the code signature covers them (section 4).
- An optional browser version (`App/Server.ps1`, for Windows or troubleshooting) shares the same engine; its extra controls are in section 3b.

## 2. Authentication and authorization

| Control | Implementation |
|---|---|
| Sign-in | `Connect-ExchangeOnline` (Microsoft MSAL, modern auth). MFA, Conditional Access, PIM and sign-in risk policies all apply as for any admin sign-in. |
| Credentials | The app never sees, prompts for, stores or logs passwords. Tokens are held in memory by Microsoft's module and discarded on sign-out. |
| What an admin can do | Exactly what their Exchange RBAC role allows; Exchange enforces it server-side. The app adds no privileges. |
| Tenant restriction | `AllowedTenantIds` in `settings.json`: sign-ins to any other tenant are disconnected immediately and logged. |
| Admin allow-list | `AllowedAdmins` in `settings.json`: only these accounts may use the app. |
| Read-only mode | `ReadOnlyMode: true` blocks all changes server-side; previews and reports still work (for helpdesk or auditors). |
| Session lifetime | Automatic sign-out after `IdleSignOutMinutes` (default 30) of inactivity and after `MaxSessionHours` (default 8), and always when the app quits. |

### Least-privilege role

The **Recipient Management** role group covers the everyday operations. The troubleshooting and advanced tools need more, and each one checks for its cmdlets and explains a missing role instead of failing:

| Tool | Extra role |
|---|---|
| Message trace; sent-mail check in Compromised account check | Message Tracking |
| Recover deleted email; copying a deleted mailbox | Mailbox Import Export |
| Quarantine | Quarantine Administrator or Security Administrator |
| Litigation hold | Legal Hold |
| Audit-log check in Compromised account check | View-Only Audit Logs |

To build a narrower custom role, these are the cmdlets used:

```
Get-Recipient, Get-EXORecipient, Get-EXOMailbox, Get-Mailbox, Set-Mailbox, New-Mailbox
Get-DistributionGroup, New-DistributionGroup, Set-DistributionGroup, Remove-DistributionGroup
Get-DistributionGroupMember, Add-DistributionGroupMember, Remove-DistributionGroupMember
Get-UnifiedGroup, Set-UnifiedGroup, Get-UnifiedGroupLinks, Add-UnifiedGroupLinks, Remove-UnifiedGroupLinks
Get-MailboxPermission, Add-MailboxPermission, Remove-MailboxPermission
Get-RecipientPermission, Add-RecipientPermission, Remove-RecipientPermission
Get-MailboxFolderStatistics, Get-MailboxFolderPermission, Add-MailboxFolderPermission,
  Set-MailboxFolderPermission, Remove-MailboxFolderPermission
Get-MailboxAutoReplyConfiguration, Set-MailboxAutoReplyConfiguration
Get-MailContact, New-MailContact, Set-MailContact, Remove-MailContact, Set-MailUser
Get-AcceptedDomain, Get-EXOMailboxStatistics, Enable-Mailbox (-Archive)
Get-InboxRule, Disable-InboxRule, Enable-InboxRule, Remove-InboxRule
Get-EXOCASMailbox, Set-CASMailbox, Get-EXOMobileDeviceStatistics, Remove-MobileDevice
Get-MessageTraceV2, Get-MessageTraceDetailV2 (or Get-MessageTrace / Get-MessageTraceDetail)
Get-RecoverableItems, Restore-RecoverableItems
Get-QuarantineMessage, Release-QuarantineMessage
Search-UnifiedAuditLog
New-MailboxRestoreRequest, Get-MailboxRestoreRequest, Get-MailboxRestoreRequestStatistics
```

To see which roles grant a cmdlet: `Get-ManagementRole -Cmdlet Add-MailboxPermission`. Pairing the admin role with **PIM just-in-time activation** is recommended.

## 3. Local interface (native app)

| Threat | Control |
|---|---|
| Access from the network or other machines | The native app opens **no listening socket**. The window and its engine talk over the anonymous stdin/stdout pipes of a parent/child process pair. |
| Other local apps or web pages sending commands | Not possible: the pipes exist only between the app and the engine process it started; there is no port, file, URL scheme or IPC service to connect to. |
| Engine left running | When the app quits or crashes the pipe closes; the engine signs out of Exchange Online and exits. |
| Malformed or oversized input | The engine accepts one JSON request per line (5 MB cap), answers parse errors as errors, and keeps running. |
| Cross-site scripting | Not applicable: there is no web content. Directory data is shown with native SwiftUI text views, which never interpret markup. |

## 3a. Windows app (`Windows/`, `ExchangeAdmin.exe`)

The Windows app is a single self-contained `ExchangeAdmin.exe`. It installs nothing, and it doesn't need PowerShell or .NET on the PC.

| Threat | Control |
|---|---|
| Access from the network or other machines | **No listening socket**, as on the Mac. The window starts `ExchangeAdmin.exe --engine` as a hidden child process. That process hosts PowerShell in-process through the PowerShell SDK, and the two talk over the child's anonymous stdin/stdout pipes. |
| Other apps or web pages sending commands | The interface runs in WebView2 from the app's own files through a virtual host name (`app.exchange-admin.example`), and nothing is served over the network. Messages are accepted only from that origin. The window forwards only an allowlist of engine commands and answers the license commands itself; anything else is refused before it reaches the engine. |
| Navigation and new windows | Navigation to any other origin is cancelled, new windows are blocked, and permission requests (camera, location and so on) are denied. Dev tools, context menus, browser shortcuts, autofill and password saving are off. |
| Content injection | The page carries the same Content-Security-Policy as the browser version, as a `<meta>` tag (`default-src 'none'; script-src 'self'; style-src 'self'; …`). All DOM is built with `textContent`/`createElement`. |
| Tampering with the app's files | The exe unpacks its payload (engine scripts, interface, modules) into the per-user .NET single-file folder. `build.ps1` records the SHA-256 of every payload file, and that manifest is compiled into the exe. At every launch each file must match, and any added code file (`.ps1`, `.psm1`, `.psd1`, `.dll`, `.js` and so on) is refused. A tampered copy won't start. The exe itself should be Authenticode-signed for distribution (see section 8). |
| Running arbitrary scripts through the exe | The engine re-launches the exe as `ExchangeAdmin.exe -File script.ps1` for workbook resets. That mode runs only scripts inside the app's verified payload. |
| Engine left running | Closing the window closes the pipe, and the engine signs out of Exchange Online and exits (it is killed after 8 seconds if needed). |
| Data at rest | `%LOCALAPPDATA%\Exchange Admin` holds the activity log, reports, license and WebView2 profile. The folders that hold directory data, and the license and trial files, get an access list for the current user only, with inheritance removed (the Windows equivalent of the Mac's `0700`/`0600`). Workbooks are in `Documents\Exchange Admin`. |
| Sign-in | Microsoft's own sign-in page opens in the default browser, as on the Mac. Web Account Manager isn't used because the hidden engine has no console window to parent it. MFA and Conditional Access apply. |
| Test hooks | The fake-tenant loader and the UI test driver are compiled only into `ExchangeAdmin-Test.exe` (`-Test` builds). The release exe doesn't contain them. |

## 3b. Browser version only (`App/Server.ps1`)

Use the native app on Macs and the Windows app on PCs. If the browser version is used (for troubleshooting via `Exchange Admin (browser).command`), these additional controls apply:

| Threat | Control |
|---|---|
| Access from other machines | The listener binds to `127.0.0.1` only (not `0.0.0.0`); it's unreachable from the network. |
| Other local apps / web pages calling the API | Every API call needs a 256-bit random key generated per launch from the OS CSPRNG (`RandomNumberGenerator`), compared in constant time. |
| Key leakage | The key is passed to the browser in the URL **fragment** (never sent in HTTP requests, never in server logs), moved to `sessionStorage`, and removed from the address bar. It's also written to `App/Data/session.json` with `0600` permissions so the launcher can reopen a running session; the file is deleted on exit. |
| Cross-site request forgery | The API rejects requests whose `Origin` isn't the app's own, or whose `Sec-Fetch-Site` isn't `same-origin`; POST bodies must be `application/json`; the key header can't be set by a cross-site form. |
| DNS rebinding | Requests whose `Host` isn't exactly `127.0.0.1:<port>` are refused. |
| Clickjacking / content injection | `Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; frame-ancestors 'none'…`, plus `X-Frame-Options: DENY`, `nosniff`, `no-referrer`, `COOP`/`CORP same-origin`. No inline script, no third-party scripts, fonts or CDNs. |
| Cross-site scripting from directory data | The UI builds every element with `textContent`/`createElement`; display names and messages are never parsed as HTML. |
| Path traversal | Static files are served only from `App/ui` after path canonicalization, and only for known file types. "Open file" actions accept a fixed keyword, never a path. |
| Oversized or malformed input | 5 MB request cap; JSON parsing only; at most `MaxPairsPerRun` (default 5,000) changes per run. |

## 4. Command and input handling

- Operations are a fixed, code-reviewed catalog (`App/Operations/*.ps1`). The browser chooses an operation **id** and supplies values; it can't send PowerShell.
- Values are passed to cmdlets as **typed parameters**; nothing is built into a command string, and `Invoke-Expression` is never used. The one OPATH filter (group memberships) escapes quotes in the distinguished name.
- Destructive operations require typed confirmation (`CONFIRM`) in the UI, and the UI encourages a preview (dry run) first. A preview runs only read cmdlets (`Get-*` and `Search-UnifiedAuditLog`). Releasing malware or high-confidence phishing from quarantine, deleting inbox rules, removing devices, turning off litigation hold and applying Compromised account check fixes all need typed confirmation.
- **Tamper check:** at launch the app validates its own code signature (`SecStaticCodeCheckValidity`, strict, all architectures, nested code). If any sealed file was changed after signing, including an engine script or `settings.json`, it refuses to start the engine.
- **Clearing a workbook** accepts only the fixed keywords `distro` / `calendar`. It refuses while the workbook is open in Excel, saves a backup first, runs the sealed reset script in a separate non-interactive PowerShell process, is blocked in read-only mode, and is written to the activity log.
- **Importing data** reads only a file the admin picks in a standard Open dialog, or drops onto the window. Only `.xlsx`, `.csv`, `.tsv` and `.txt` are accepted, up to 20 MB, and pasted text has the same limit. Cell values are written to the workbook as plain text, never as formulas. The engine writes through the sealed reset script via a temporary owner-only file that is deleted afterwards, keeps a backup, refuses while Excel has the workbook open, is blocked in read-only mode, and logs the import.
- **Test hooks are compiled out:** the fake-tenant loader and UI test driver exist only in builds made with `build.sh --test` (`XA_TESTING`); release builds don't contain them.

## 5. Data at rest

Native app data lives in `~/Library/Application Support/Exchange Admin/` (the browser version uses `App/Data/`).

| Location | Contents | Protection |
|---|---|---|
| `Logs/activity.jsonl` | Audit trail: time, machine, local user, admin UPN, operation, mode, per-row results (emails, group names, statuses) | Directory `0700`, file `0600`; pruned after `LogRetentionDays` (default 365) |
| `Results/*.xlsx` | Reports the admin chooses to save | `0600`; deleted after `ReportRetentionDays` (default 90) |
| `Logs/engine.log` | Console output from the engine (no tokens or secrets) | `0600` |
| `license.key`, `trial-started` | The Pro license key (licensee name, email, plan, seats, expiry, signature) and the trial start date | `0600`; checked offline against a built-in Ed25519 public key, so no licensing server is ever contacted |
| `App/Data/session.json` (browser version only) | Port, process id, per-launch key | `0600`; deleted on exit |

CSV exports go where the admin chooses in the Save dialog.

There are no credentials, refresh tokens or mailbox contents on disk. Recommend FileVault, which is standard for admin devices.

CSV downloads neutralize spreadsheet formula injection (cells starting `= + - @` are prefixed with `'`).

## 6. Audit

- **Local:** every preview, change, sign-in, refused sign-in, sign-out and automatic sign-out is appended to `activity.jsonl` and visible on the app's Activity page.
- **Tenant:** Exchange records every admin cmdlet in the Microsoft 365 unified audit log (Purview → Audit; `Search-UnifiedAuditLog -RecordType ExchangeAdmin`), independent of this app. That is the authoritative record.

## 7. Supply chain

| Component | Source | Notes |
|---|---|---|
| PowerShell 7 | Microsoft (Homebrew cask or MSI) | Signed by Microsoft |
| ExchangeOnlineManagement | PowerShell Gallery, publisher Microsoft | Authenticode-signed |
| ImportExcel | PowerShell Gallery, community (Doug Finke), MIT | Used only to read the workbooks and write reports locally; no network use |
| App code | This folder: Swift (Apple SDK frameworks only), PowerShell; HTML/CSS/JS for the browser version | No npm/pip/Swift packages, no CDN; built locally with Apple's `swiftc` by `App/Native/build.sh` |

**Distribution.** `App/Native/package.sh` produces a drag-to-install disk image of the sealed app and prints its SHA-256. For use beyond the build Mac, sign it with the organization's Developer ID and notarize it (`--sign … --notarize PROFILE`). An ad-hoc build is blocked by Gatekeeper when downloaded, and that is intended. The installed app stores workbooks in `~/Documents/Exchange Admin` and logs and reports in `~/Library/Application Support/Exchange Admin` (owner-only).

**Portable copy.** `App/Native/portable.sh` seals PowerShell 7 (keeping Microsoft's own signatures) and fixed versions of both modules inside the app bundle, so the app's code signature covers them. The engine imports those exact copies and never downloads modules. The start-up signature check rejects a copy in which any sealed file was changed; this was tested by editing a sealed module. No tenant data is written to the drive: workbooks, logs and reports stay in the signed-in Mac user's own folders.

Recommend pinning module versions in your deployment (e.g. `Install-Module ExchangeOnlineManagement -RequiredVersion …`) and reviewing updates.

## 8. Residual risks and recommendations

| Risk | Recommendation |
|---|---|
| The default build is **ad-hoc signed**. The tamper check then catches accidental or naive edits, but someone with write access could rebuild and re-sign it. macOS doesn't verify ad-hoc apps against a publisher. | Sign with your organization's Developer ID (`App/Native/build.sh --sign "Developer ID Application: …"`), notarize it, and deploy through MDM (Jamf/Intune) to `/Applications`, owned by root and read-only to admins. Then the signature, and the policy sealed inside it, can't be changed by the user. |
| The Windows exe is **unsigned** by default. Windows SmartScreen warns on first run. Someone could rebuild a modified exe with a matching manifest. | Sign `ExchangeAdmin.exe` with your organization's code-signing certificate (or Azure Trusted Signing) and deploy it through Intune or a read-only share. Publish its SHA-256, which `build.ps1` prints. |
| The source folder (`App/`, `Shared/`) is editable by whoever has it. | Keep the source in your repository with change review; distribute only the signed app. |
| A malicious process running as the same user can still act as that user (e.g. drive the UI). | Same-user processes are already inside the trust boundary on macOS; keep admin work on dedicated or privileged-access devices. |
| Bulk changes can affect many objects. | Use previews, `MaxPairsPerRun`, read-only mode for non-change staff, and PIM for the admin role. |

## 9. Configuration (`App/settings.json`)

Copy `settings.example.json` to `settings.json`, then rebuild (`Setup.command` or `App/Native/build.sh`): the file is sealed into the signed app, so users can't loosen the policy without breaking the signature. Missing keys keep their defaults.

```json
{
  "IdleSignOutMinutes": 30,
  "MaxSessionHours": 8,
  "AllowedTenantIds": ["<your tenant GUID>"],
  "AllowedAdmins": [],
  "ReadOnlyMode": false,
  "LogRetentionDays": 365,
  "ReportRetentionDays": 90,
  "MaxPairsPerRun": 5000
}
```

## 10. Verification performed

Reproduce with `App/Tests/run-tests.sh`. It runs the engine against an in-memory stub tenant (`StubExchange.ps1`) with throwaway data folders; no real tenant is contacted.

- **Functional:** all 38 operations run end to end in preview and apply mode (88 runs, plus 10 security checks), including passes against the changed state: message trace with failure reasons, mailbox size and archive, inbox-rule flagging and deletion, item recovery, quarantine release (malware skipped), email apps and devices, compromised account check with fixes, litigation hold, deleted-mailbox copy and group health.
- **Native engine pipe:** catalog and streamed runs over the pipe; clear-workbook empties a throwaway copy, keeps a backup and refuses unknown keywords; unknown operations, unknown commands, non-keyword "open" targets and malformed lines are refused while the engine keeps running; closing the pipe stops the engine cleanly.
- **Native app UI** (test build driving the real window): add members preview → apply; removals stay disabled until CONFIRM is typed, and the dialog warns when the exact changes weren't previewed; forms and the Activity log render. Editing one sealed engine script makes the app refuse to start ("modified since it was signed").
- **Browser version API:** no key → 401; wrong key → 401; foreign `Origin` → 403; `Sec-Fetch-Site: cross-site` → 403; form-encoded POST → 415; `../` and `%2e%2e` traversal → 404; unknown operation → 400; 6 MB body → rejected; CSP header present; script payloads in directory data render as text.
- **Static:** no `Invoke-Expression`, `[scriptblock]::Create`, `eval`, `innerHTML` or similar sinks; release binary contains no test hooks.
- **File permissions:** data folders `0700`; logs and reports `0600`.

**Not yet performed:** an independent penetration test, and a run against a live tenant. Recommend a first run against a test tenant or test objects.
