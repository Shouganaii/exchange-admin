# Exchange Admin

<p align="center"><img src="docs/hero.png" alt="Exchange Admin: Exchange Online admin, without the PowerShell" width="100%"></p>

<p align="center">
  <a href="https://github.com/Shouganaii/exchange-admin/releases/latest"><b>⬇ Download for Mac or Windows</b></a> ·
  <a href="#pricing">Pricing</a> ·
  <a href="PROJECT.md">How it's built</a> ·
  <a href="App/SECURITY.md">Security review</a> ·
  <a href="LICENSE">License</a>
</p>

<p align="center"><b>Created by <a href="https://github.com/Shouganaii">Shouganaii</a>.</b> Free for everyday tasks · Pro from $49/year · macOS 13+ and Windows 10/11</p>

## See it in action

https://github.com/user-attachments/assets/2b07fad5-1318-4fdc-934d-70801267bf0c

<p align="center"><sub>The 30-second tour (turn the sound on) · <a href="https://github.com/Shouganaii/exchange-admin/releases/download/v3.1/Exchange-Admin-promo.mp4">download in 1080p</a></sub></p>

<p align="center"><img src="docs/tour.gif" alt="A tour of Exchange Admin: home, bulk add, preview, import, message trace, compromised account check and Pro" width="100%"></p>

| | |
|---|---|
| <img src="docs/screenshots/03-preview.png" alt="Preview of a bulk add"><br>**Preview before you apply.** Every change is shown first; nothing happens until you confirm. | <img src="docs/screenshots/02-bulk-form.png" alt="Pasting addresses"><br>**Paste anything.** Outlook To: lines and Excel columns become clean, de-duplicated lists. |
| <img src="docs/screenshots/07-compromise-check.png" alt="Compromised account check"><br>**Compromised account check.** Forwarding, hidden rules, new devices and audit events, with fixes. | <img src="docs/screenshots/06-message-trace.png" alt="Message trace"><br>**Message trace.** Find out where an email went and why. |
| <img src="docs/screenshots/01-home.png" alt="Home screen"><br>**38 guided tasks** in one window, with a ⌘K jump bar and pinned favourites. | <img src="docs/screenshots/09-import.png" alt="Spreadsheet import"><br>**Import from any spreadsheet.** Columns are matched for you. |

<sub>Screenshots use a built-in demo tenant (Contoso); no real organization's data is shown.</sub>

## About

A native app for Mac and Windows for everyday Exchange Online admin work: distribution groups, Microsoft 365 groups, mailbox access, calendars, shared mailboxes, contacts and offboarding. It runs entirely on your computer in its own window, with no web server or browser tab, and signs in with your normal Microsoft admin account (MFA included).

## Quick start

1. **First time:** double-click `Setup.command`. It installs PowerShell 7 and Microsoft's Exchange module, builds the app, and gets everything ready.
2. Double-click **`Exchange Admin.app`**.
3. Click **Sign in** (top right) and finish signing in on Microsoft's page, which opens in your browser.
4. Pick a task in the sidebar, fill it in, click **Preview changes** (⌘↩), check the results, then **Apply**.

> Drag `Exchange Admin.app` to your Dock for one-click access. Quitting (⌘Q or closing the window) also signs you out.

## Pricing

| | **Free** | **Pro** | **Pro Team** |
|---|---|---|---|
| Price | $0, no time limit | **$49** per admin, per year | **$149** per year, up to 5 admins |
| Groups, Microsoft 365 groups, mailbox & calendar access, mailboxes, contacts, offboarding | ✓ | ✓ | ✓ |
| Activity log, CSV export, copy into Excel | ✓ | ✓ | ✓ |
| Mail troubleshooting (message trace, quarantine, inbox rules, recover deleted email…) | | ✓ | ✓ |
| Advanced management (compromised account check, deleted mailboxes, litigation hold, group health) | | ✓ | ✓ |
| Import people from any Excel / CSV file | | ✓ | ✓ |
| Formatted Excel reports | | ✓ | ✓ |

Try every Pro tool free for 14 days from inside the app, with no card needed. Keys are checked on your Mac and nothing is sent anywhere. To buy, open **Exchange Admin → Exchange Admin Pro…** in the app (store link coming soon).

## Installing it as a regular app

`App/Native/package.sh` builds **`dist/Exchange Admin <version>.dmg`**, a disk image to drag into Applications (or `~/Applications` if your Mac doesn't let you write to `/Applications`).

- **The installed app is self-contained.** It doesn't need this folder. It keeps the workbooks in **`~/Documents/Exchange Admin`** (empty ones are created on first launch) and the activity log and reports in `~/Library/Application Support/Exchange Admin`.
- **It needs PowerShell 7 on the Mac.** On first launch it installs the ExchangeOnlineManagement and ImportExcel modules from the PowerShell Gallery if they're missing.
- **The copy inside this folder is for development.** It keeps using the workbooks in `DistributionList/` and `SharedCalendar/` here.
- **Giving it to colleagues:** a plain build is ad-hoc signed, so other Macs block it when it's downloaded. Sign and notarize it with your organization's Apple Developer ID:
  ```
  App/Native/package.sh --sign "Developer ID Application: Contoso (TEAMID)" --notarize PROFILE
  ```
  The script prints the disk image's SHA-256 so IT can check the file they deploy.

## What it can do (38 tasks)

| Area | Tasks |
|---|---|
| **Distribution groups** | Add members (creates contacts for outside addresses) · Remove members · List members · Create group · Add/remove owners · Allow/block external senders · Delete group |
| **Microsoft 365 groups** | Add members/owners · Remove members/owners · List members |
| **Mailbox access** | Grant Full Access / Send As / Send on Behalf · Remove them · Who has access? |
| **Calendars** | Grant access · Remove access (flags other routes that still give access) · Who has access? · Organization-wide visibility |
| **Mailboxes** | Create shared mailbox (with team access) · Convert user ↔ shared · Email forwarding · Automatic replies · Email aliases · Hide/show in address book |
| **Contacts** | Create mail contacts (paste from Excel) · Delete contacts |
| **Mail troubleshooting** | **Message trace** (delivered / failed / quarantined, with the reason) · Mailbox size & archive · Inbox rules (flags forwarding, deleting and hiding rules) · Recover deleted email · Quarantine (find and release) · Email apps & devices (POP, IMAP, SMTP, phone sync) |
| **People & offboarding** | What groups is someone in? · Look up a recipient · **Offboard a leaver** (groups, delegate access, forwarding, auto-reply, hide, convert to shared in one checklist) |
| **Advanced management** | **Compromised account check** (forwarding, rules, delegates, apps, new devices, sent-mail burst, audit log, with optional fixes) · Deleted mailboxes (list, copy into another mailbox, track progress) · Litigation hold & retention · Group health report |

Every task has a **How this tool works** panel: what it does step by step, what each result status means, tips, and the exact cmdlets it runs. Some troubleshooting and advanced tools need an extra Exchange role (Message Tracking, Mailbox Import Export, Quarantine Administrator, Legal Hold, View-Only Audit Logs). The panel names it, and the tool tells you if your account is missing it.

### Working in bulk

Bulk tasks pair every person with every target. Two ways to fill them:
- **Pick lists:** type, pick from the directory, or paste anything: an Excel column, an Outlook To: line ("Doe, Jane <jane.doe@…>; …"). The app pulls out every address, lower-cases it, drops duplicates, and lists each one neatly with its directory name. Invalid entries are flagged, and **Remove invalid** clears them.
- **Import people (distribution groups):** click **Import people…** in the workbook panel, or drop a file onto it. A short guided flow follows: **Add data** (drop or choose a `.xlsx` / `.csv` file, or paste rows copied from Excel) → **Check columns** → **Choose groups** → **Review and save** → **Preview changes**. The app finds the header row (even under a title), matches the email, group and name columns, and cleans the data:
  - pulls addresses out of "Name <email>" cells and lower-cases them
  - splits "a@x.com; b@x.com" into separate groups and merges duplicate people
  - fills first and last names from "Doe, Jane"
  - skips rows without a valid email, and tells you how many

  You can fix any column match, and add groups for anyone without one. On review, you choose:
  - **Add new people:** people already in the workbook are skipped, so importing twice adds nobody.
  - **Replace everything:** this also clears out duplicate rows.

  A backup is saved first either way. Duplicate rows in the workbook are ignored when it loads.
- **From workbook:** load the rows from `users_distro.xlsx` / `users_calendar.xlsx`. When the batch is done, **Clear workbook…** empties the rows for the next batch. The layout is kept, and a backup is saved in the workbook's `Backups` folder first.

Results can be filtered, exported as CSV, copied straight into Excel, saved as a formatted Excel report, or **sent into another task**. For example, run "What groups is someone in?" and send the rows to "Remove members"; they arrive as a list of exact pairs you can trim before previewing.

### Finding your way around

- **Quick access:** pin the tasks you use most (📌 on any task, or right-click it in the sidebar). They appear at the top of the sidebar and on the home screen.
- **Advanced tasks:** 12 less common tools (group owners, external senders, deleting groups, org-wide calendar visibility, mailbox conversion, aliases, address-book visibility, deleting contacts, and the four Advanced management tools) are hidden until you turn on **Show advanced tasks** at the bottom of the sidebar. Search always finds every task.
- **Guides:** each area has a guide page (ⓘ next to the sidebar heading, or **Guide** on the home screen) explaining what it is, when to use each task, and what to watch out for. Each task also has an **About this task** panel: what it changes, how to undo it, and the Exchange role it needs.

## Safety and security

- **Runs only on this computer.** A native app with no network port: the window talks to its PowerShell engine over a private pipe that nothing else can reach.
- **Tamper check.** The engine scripts and your `settings.json` are sealed inside the signed app; if they're changed, the app refuses to start.
- **Microsoft sign-in.** Modern authentication with MFA and Conditional Access. The app never sees or stores passwords.
- **Preview first.** Every change can be previewed; removals and deletions need you to type CONFIRM.
- **Audited.** Every run is on the **Activity** page (and in `~/Library/Application Support/Exchange Admin/Logs/activity.jsonl`); Exchange also records it in the Microsoft 365 audit log.
- **Auto sign-out** after 30 idle minutes, after 8 hours, and when you quit.
- **Policy controls** in `App/settings.json`: restrict to your tenant, restrict to named admins, read-only mode, retention. Run Setup (or `App/Native/build.sh`) after editing it to seal it into the app.

Full details for infosec review: **[App/SECURITY.md](App/SECURITY.md)**.

## Changing the look

Colors, layout style and animation live in `App/Native/theme.json`:
- **Mode and colors:** light or dark, plus the window, card, text and accent colors.
- **Layout style:** `portal` gives breadcrumbs and sentence-case labels (the default look); `console` gives code-style labels. You can also set corner roundness, card shadow and `glass` (frosted, see-through cards; turn it off for solid cards).
- **Animation:** switches for each effect: drifting colour backdrop, dot grid, pulsing status dot, hover lift and shine, and page transitions (blur-in pages, staggered cards, numbers that count up). There are also settings for glow strength and speed. Animations stop automatically when macOS **Reduce motion** is on.

Each task area also has its own colour (icons, page banners, sidebar), set in `Theme.hue` in `App/Native/Sources/Theme.swift`.

Edit it, then run `App/Native/build.sh` (or `Setup.command`) to rebuild. Missing or invalid files fall back to the built-in "Calm slate" theme.

## Windows

**Download `ExchangeAdmin.exe`** from [Releases](https://github.com/Shouganaii/exchange-admin/releases/latest) and double-click it. It's **one file with nothing to install**: run it from the Desktop, Downloads or a USB stick. It carries its own PowerShell, the Exchange and Excel modules, and the same engine and 38 tools as the Mac app.

- **Needs:** Windows 10 or 11 (64-bit) with the Microsoft Edge WebView2 Runtime, which is built into Windows 11 and most Windows 10 PCs. If it's missing, the app offers Microsoft's download page.
- **Data:** the activity log, reports and license go in `%LOCALAPPDATA%\Exchange Admin`, and the workbooks in `Documents\Exchange Admin`. The exe never writes next to itself.
- **First launch** takes a few extra seconds while it unpacks its files. Later launches are quicker.
- **Safety:** no network port (the window talks to its engine over private pipes), and a tamper check on every launch. Sign-in uses Microsoft's page in your browser. See [SECURITY.md → Windows app](App/SECURITY.md).
- **License keys** work on both Mac and Windows.
- **"Windows protected your PC":** until the exe is code-signed, SmartScreen shows this on first run. Click **More info → Run anyway**. For wider rollout, sign it with a code-signing certificate.
- **Building it:** on Windows with the .NET 8 SDK and PowerShell 7, run `pwsh Windows/build.ps1`. GitHub Actions builds and tests it on every push (engine tests, pipe tests against the exe, and a scripted run of the window with screenshots).
- **Not in the Windows version yet:** the guided spreadsheet import wizard. Paste rows from Excel, or load from the workbook, instead.

## Taking it to another Mac (portable copy)

`App/Native/portable.sh` builds **`dist/Exchange Admin Portable/`**: the app with PowerShell 7 and the ExchangeOnlineManagement and ImportExcel modules sealed inside it (about 290 MB). It runs on any Apple silicon Mac with macOS 13 or later, with nothing installed, straight from a flash drive or copied anywhere.

```
App/Native/portable.sh --dest /Volumes/YOUR-USB
```

- **The drive only carries the app.** On each Mac the data goes where the installed app puts it: workbooks in `~/Documents/Exchange Admin`, the activity log and reports in `~/Library/Application Support/Exchange Admin`. To bring your workbooks along, copy the `~/Documents/Exchange Admin` folder.
- **Everything on the drive is covered by the app's signature,** including PowerShell and the modules. If anything is changed, the app refuses to start.
- **Intel Macs** use their own installed PowerShell 7, because the bundled copy is the Apple silicon build.
- **Builds on macOS 27 with only the Command Line Tools** use the newest macOS 26 SDK they include, because SwiftUI on the macOS 27 SDK needs a plugin that comes only with full Xcode. `build.sh` handles this automatically.

## Folder layout

```
ExchangeAdminScripts/
├── Exchange Admin.app            ← start here (built by Setup.command)
├── Exchange Admin (browser).command  browser version with a visible console, for troubleshooting
├── Setup.command                 ← first-time setup / repair / rebuild
├── App/
│   ├── Native/                   the Mac app: SwiftUI sources + build.sh
│   ├── Host.ps1                  engine entry point for the Mac app (private pipe)
│   ├── Core.ps1                  sign-in, session policy, audit log, commands (shared)
│   ├── Engine.ps1                operation framework
│   ├── Operations/*.ps1          the 38 tasks, one file per area (add new tasks here)
│   ├── Server.ps1 · ui/          shared interface (also used by the Windows app) + browser version
│   ├── settings.example.json     security policy template
│   ├── SECURITY.md               security overview for infosec
│   └── Tests/run-tests.sh        automated tests against a fake tenant
├── Windows/                      the Windows app: C# WebView2 shell + build.ps1 → ExchangeAdmin.exe
├── Shared/ExchangeAdmin.psm1     shared helpers (Excel, reports)
├── DistributionList/ · SharedCalendar/   the original scripts (the Excel workbooks are created blank on first run)
├── ExportDistributionListMembers/
└── ExchangeAdmin.ps1             the earlier text-menu version (still works)
```

Your activity log and saved reports live in `~/Library/Application Support/Exchange Admin/`.

## Adding a new task

Add a `Register-AdminOperation @{ ... }` block to a file in `App/Operations/` (add `Advanced = $true` for rarely used tools, `Pro = $true` to make it a Pro feature, `Guide = @{ How; Results; Tips; Cmdlets; Role }` for the in-app explanation and `Columns` to name the result columns). The app builds its form automatically from the definition; see the header of `App/Engine.ps1` for the fields. Support `$DryRun` so the task can be previewed, run `App/Tests/run-tests.sh`, then rebuild the app with `App/Native/build.sh` (the scripts are sealed inside it).

## Requirements

- macOS 13+ and the Xcode command line tools to build the Mac app (`xcode-select --install`). Windows 10/11: the self-contained `ExchangeAdmin.exe` (see **Windows** above)
- PowerShell 7 and the `ExchangeOnlineManagement` + `ImportExcel` modules (Setup installs them)
- An Exchange admin role such as **Recipient Management** (see SECURITY.md for a least-privilege list)

## Troubleshooting

| Symptom | Fix |
|---|---|
| "Exchange Admin couldn't start" | The window shows why; **Show log** opens `~/Library/Application Support/Exchange Admin/Logs/engine.log`. |
| "Modified since it was signed" | A file inside the app changed. Run `Setup.command` to rebuild it. |
| Sign-in never finishes | Click **Cancel** next to the spinner (restarts the engine) and try again. |
| Signed out unexpectedly | Idle (30 min) or maximum session (8 h) sign-out. Sign in again; the limits are set in `App/settings.json`. |
| macOS says the app is from an unidentified developer | Run `Setup.command`, or right-click the app → Open once. For wide rollout, sign it or deploy through MDM (see SECURITY.md). |
| "You don't have sufficient permissions" | Your Exchange role doesn't allow that change; Exchange enforces this, not the app. |
