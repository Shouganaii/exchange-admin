# Exchange Admin: project overview

**Designed and developed by [Shouganaii](https://github.com/Shouganaii)** · version 3.0 · macOS 13+

Exchange Admin is a native Mac app that turns day-to-day Exchange Online administration into guided, previewable tasks. It replaces a folder of one-off PowerShell scripts and hand-edited spreadsheets with one signed app. The app runs only on the admin's Mac, signs in with their own Microsoft account (MFA included), and is designed to pass an information-security review.

---

## The problem

Exchange Online admin work is mostly PowerShell: adding people to distribution lists, granting mailbox and calendar access, offboarding leavers, tracing lost mail. The usual workflow was:

- running a script against an Excel sheet, with no way to see what would change before it changed
- copy-pasting addresses out of Outlook and fixing the formatting by hand
- having no record of who ran what, and no guard against a typo removing the wrong people
- needing PowerShell knowledge for every task, so the work couldn't be handed to someone else

## What I built

The project started as standalone scripts (still in `DistributionList/`, `SharedCalendar/` and `ExportDistributionListMembers/`) and grew in stages:

1. **A text-menu tool** (`ExchangeAdmin.ps1`) that wrapped the scripts.
2. **A local web UI** (`App/Server.ps1` + `App/ui/`) served from PowerShell on localhost.
3. **A native SwiftUI Mac app** (`App/Native/`). I moved to this to remove the network port entirely and give it a proper signed app bundle, which was the main infosec ask.

The current app has **38 tasks in 9 areas**:

| Area | Highlights |
|---|---|
| Distribution groups | Bulk add/remove with automatic mail contacts for outside addresses, owners, external senders |
| Microsoft 365 groups | Members and owners in bulk |
| Mailbox access | Full Access, Send As, Send on Behalf; "who has access?" |
| Calendars | Grant/remove with detection of other routes that still give access |
| Mailboxes | Shared mailboxes, user ↔ shared conversion, forwarding, auto-replies, aliases |
| Contacts | Bulk create from pasted Excel rows |
| Mail troubleshooting | Message trace, mailbox size & archive, risky inbox rules, recover deleted items, quarantine release, POP/IMAP/SMTP/phone access |
| People & offboarding | Group membership lookup and a one-checklist leaver offboarding |
| Advanced management | Compromised-account check (7 signals, optional fixes), deleted-mailbox restore, litigation hold, group health |

Every task follows the same flow: **fill in → Preview changes → review the results → Apply**. Every task also has an in-app guide covering what it does step by step, what each result status means, the exact cmdlets it runs, and the Exchange role it needs.

## Architecture

```mermaid
flowchart LR
    subgraph Mac["Admin's Mac (nothing listens on the network)"]
        UI["SwiftUI app<br/>Exchange Admin.app"]
        Engine["PowerShell 7 engine<br/>Host.ps1 → Core.ps1 → Engine.ps1"]
        Ops["App/Operations/*.ps1<br/>38 task definitions"]
        Files["Workbooks (~/Documents)<br/>Activity log & reports (0600)"]
        UI -- "JSON over private stdin/stdout pipe" --> Engine
        Engine --> Ops
        Engine --> Files
    end
    Engine -- "ExchangeOnlineManagement<br/>modern auth + MFA" --> EXO["Exchange Online"]
```

- **One definition per task.** Each task is a `Register-AdminOperation @{…}` block: its fields, preview/apply logic, danger rules, result columns and guide text. The Swift UI renders forms, results tables and help panels from that metadata, so adding a task is a PowerShell-only change.
- **Private pipe protocol.** The app starts the engine as a child process and talks to it over the child's own stdin/stdout, so no port is opened. Requests are one JSON object per line. Replies and progress events are prefixed with a record-separator marker (`␞XA:`) so stray console output can never be read as a reply. When the app quits or crashes, the pipe closes and the engine signs out of Exchange.
- **Tamper-sealed bundle.** The engine scripts and the security policy (`settings.json`) are copied inside the signed app. On launch the app checks its own code signature and refuses to start if anything has changed.
- **Windows app.** `Windows/` is a C# WebView2 shell that hosts PowerShell in-process (PowerShell SDK) and runs the same engine scripts over the same pipe protocol. It ships as one self-contained `ExchangeAdmin.exe`: no installer, nothing to install, and an integrity manifest checked at every launch. The interface is the shared web UI in `App/ui`, styled to match the Mac app.
- **Portable build.** `portable.sh` seals PowerShell 7 and the two modules inside the bundle as well, so one copy runs from a flash drive on any Apple silicon Mac with nothing installed. The bundled PowerShell keeps Microsoft's own signature.

## Security design

Written to be reviewed by an infosec team; the full write-up is in [App/SECURITY.md](App/SECURITY.md).

- No stored passwords: Microsoft modern authentication, MFA and Conditional Access apply.
- Policy controls: restrict to named tenants or named admins, read-only mode, idle sign-out (30 min), maximum session (8 h), log and report retention.
- Preview first. Removals and deletions require typing CONFIRM, and runs are capped at a set number of changes.
- Input handling: tasks come from a fixed catalog (the UI sends a task id and values, never PowerShell). Values reach cmdlets as typed parameters; nothing is built into a command string, and `Invoke-Expression` is never used.
- Audit: an activity log on the Mac (`activity.jsonl`) plus Exchange's own unified audit log.
- Data at rest: reports and temporary files are owner-only (0600) and pruned automatically. Workbooks are backed up before every change.

## Technology

| Layer | Tools |
|---|---|
| App | Swift, SwiftUI, AppKit interop, Security framework, built with `swiftc` (no Xcode project needed) |
| Engine | PowerShell 7, ExchangeOnlineManagement 3.x, ImportExcel |
| UI design | Frosted-glass theme, animated backdrop, spring transitions, count-up statistics, configurable in `theme.json`, respects Reduce Motion |
| Packaging | Hardened-runtime code signing, `hdiutil` disk image, optional Developer ID notarization, SHA-256 printed for IT |
| Testing | Python test harness against a stubbed Exchange tenant |

Codebase: about 4,700 lines of Swift, 4,100 lines of PowerShell and 1,400 lines of web UI.

## Testing

`App/Tests/run-tests.sh` runs **113 checks** without touching a real tenant:

- `StubExchange.ps1` fakes every Exchange cmdlet the app uses, with realistic recipients, permissions, rules, devices and audit records.
- `api_tests.py` previews and applies every task, then runs the security checks: missing or wrong session token, foreign origins and cross-site requests, path traversal, unknown commands, oversized requests, and the Content-Security-Policy header.
- `host_tests.py` drives the native app's pipe protocol: malformed input, workbook import and clear, and engine shutdown when the pipe closes.

## Building it

```bash
Setup.command                      # first time: installs PowerShell 7 + modules, builds the app
App/Native/build.sh                # rebuild the app
App/Native/package.sh              # dist/Exchange Admin <version>.dmg
App/Native/portable.sh --dest /Volumes/USB   # self-contained copy for a flash drive
App/Tests/run-tests.sh             # test suite
```

See [README.md](README.md) for day-to-day use.

## Business model

Free + Pro (see [README → Pricing](README.md#pricing)). The everyday tasks are free. Pro ($49 per admin per year, or $149 for a team of up to 5) adds Mail troubleshooting, Advanced management, spreadsheet import and Excel reports, with a 14-day in-app trial.
- **License keys:** Ed25519-signed and checked offline (`Sources/License.swift`). The app still never contacts anything but Microsoft.
- **The signing key** stays in the owner's Keychain. Keys are issued with `App/Native/Licensing/license.sh`.
- **Source code:** published under a source-available [license](LICENSE). The signed app is distributed under the [EULA](EULA.md).

---

© 2026 Shouganaii. All rights reserved. See [LICENSE](LICENSE).
