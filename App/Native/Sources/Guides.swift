// In-depth guides for each task area, shown on the category pages and in each
// task's "About this task" panel.
import SwiftUI

struct CategoryGuide {
    let tagline: String
    let overview: String
    let whenToUse: [String]
    let goodToKnow: [String]
    let role: String
}

enum Guides {
    static let categories: [String: CategoryGuide] = [
        "Distribution groups": CategoryGuide(
            tagline: "Email lists that deliver one message to many people.",
            overview: "A distribution group (DL) is a mail-enabled list: a message sent to its address goes to every member. It has no shared inbox, calendar or files; Microsoft 365 groups cover those. Mail-enabled security groups also show up here. They carry mail and grant access to resources.",
            whenToUse: [
                "Someone joins or leaves a team mailing list.",
                "Copying one list's members into another: List members, then Export → Send rows to → Add members.",
                "Letting outside partners or vendors email a list.",
                "Creating a list for a new project, or retiring one that's no longer used.",
            ],
            goodToKnow: [
                "Outside addresses can be added: Add members creates a mail contact for them first.",
                "Groups with owners normally accept changes only from owners. Your admin role bypasses that check, and the change is still audited.",
                "New members get mail right away. The offline address book in Outlook can take up to a day to show the change.",
                "Deleting a group can't be undone from this app. Export its members first.",
            ],
            role: "Recipient Management, or Distribution Groups for membership only"),
        "Microsoft 365 groups": CategoryGuide(
            tagline: "The groups behind Teams: shared inbox, calendar, files and Planner.",
            overview: "Microsoft 365 (Unified) groups power Microsoft Teams, Outlook group mailboxes, SharePoint team sites and Planner. Members can use all of them, and owners can also manage membership and settings. A change here also applies to the matching team in Teams.",
            whenToUse: [
                "Giving someone a team's files, calendar and conversations.",
                "Making a colleague a co-owner, e.g. before the current owner leaves.",
                "Checking who is in a team for an access review.",
            ],
            goodToKnow: [
                "Owners are always members too: adding an owner also adds them as a member.",
                "Removing a member who is also an owner removes both. \"Remove as owner\" keeps their membership.",
                "Teams can take a few hours to reflect a membership change.",
                "Guests must already be invited in Entra ID before they can be added.",
            ],
            role: "Recipient Management"),
        "Mailbox access": CategoryGuide(
            tagline: "Let people open, send as, or send on behalf of another mailbox.",
            overview: "Delegated access to a user or shared mailbox. Full Access lets someone open the mailbox and read everything in it. Send As makes mail look like it came from the mailbox itself. Send on Behalf shows \"Alex on behalf of Help Desk\". Each permission is granted on its own.",
            whenToUse: [
                "A team needs a shared mailbox in Outlook.",
                "An assistant manages a manager's email.",
                "Covering a leaver's or absent colleague's mailbox.",
                "Audits: who can read or send from this mailbox?",
            ],
            goodToKnow: [
                "With auto-mapping, Full Access mailboxes appear in Outlook automatically, usually within an hour.",
                "Access granted through a group isn't affected by removing the person directly; Who has access? shows both.",
                "Send As and Send on Behalf can take up to an hour to start working.",
            ],
            role: "Recipient Management"),
        "Calendars": CategoryGuide(
            tagline: "Share calendars and control what everyone can see.",
            overview: "Permissions on a mailbox's Calendar folder, from free/busy only (AvailabilityOnly), through Reviewer (read every event), to Editor (create and change events). Organization-wide visibility changes the Default entry, which applies to everyone without their own permission.",
            whenToUse: [
                "Sharing a room, team or shared calendar.",
                "Giving an assistant edit rights to a manager's calendar.",
                "Removing access when someone changes role.",
            ],
            goodToKnow: [
                "Calendar permissions cover the Calendar folder only, not the inbox.",
                "Grant can email a sharing invitation so the calendar appears in the person's Outlook.",
                "Remove calendar access warns when another route still gives access, e.g. Full Access to the whole mailbox.",
            ],
            role: "Recipient Management"),
        "Mailboxes": CategoryGuide(
            tagline: "Shared mailboxes, forwarding, auto-replies and addresses.",
            overview: "Settings on the mailbox itself rather than on who can reach it. Create shared team inboxes and convert mailboxes between user and shared (shared mailboxes under 50 GB need no license). You can also forward mail elsewhere, set out-of-office replies, manage extra email addresses, and hide recipients from the address book.",
            whenToUse: [
                "A new team inbox (support@, billing@).",
                "Keeping a leaver's mailbox as a shared mailbox.",
                "Forwarding a leaver's new mail to their manager.",
                "Out-of-office replies, now or on a schedule.",
                "Adding an alias after a name change.",
            ],
            goodToKnow: [
                "Converting a shared mailbox back to a user mailbox needs a license assigned afterwards.",
                "Forwarding to outside addresses may be blocked by your outbound spam policy.",
                "Hidden recipients still receive mail; they just don't appear in the address book.",
            ],
            role: "Recipient Management"),
        "Contacts": CategoryGuide(
            tagline: "People outside your organization, listed in your address book.",
            overview: "Mail contacts represent external email addresses inside your directory. They can be added to distribution groups and found in the address book, but they have no mailbox and can't sign in.",
            whenToUse: [
                "Adding a vendor or partner to a distribution group.",
                "Bulk-loading contacts pasted from an Excel sheet.",
            ],
            goodToKnow: [
                "Add members (Distribution groups) creates contacts automatically when needed.",
                "Deleting a contact also removes it from every group it belonged to.",
            ],
            role: "Recipient Management, or Mail Recipients"),
        "People & offboarding": CategoryGuide(
            tagline: "See one person's footprint, and clean it up when they leave.",
            overview: "Tools centred on one person: every group they're in, what kind of recipient they are, and a leaver checklist. The checklist removes them from groups, gives delegate access, sets forwarding and an auto-reply, hides them from the address book and converts the mailbox to shared, all in one run you can preview.",
            whenToUse: [
                "Someone leaves the organization.",
                "Matching a new starter to a colleague: What groups is someone in?, then Export → Send rows to → Add members.",
                "Help desk lookups: \"what is this address?\"",
            ],
            goodToKnow: [
                "Always preview the offboarding run first; every step can be switched off.",
                "Offboarding doesn't block sign-in or remove licenses. Do that in the Microsoft 365 admin center or Entra ID.",
            ],
            role: "Recipient Management"),
        "Mail troubleshooting": CategoryGuide(
            tagline: "Answer \"where did my email go?\" and fix the usual mailbox problems.",
            overview: "The help desk toolkit for mail that goes missing or misbehaves. Trace any message through Exchange Online and see why it failed. Check how full mailboxes are and turn on archives. Find inbox rules that forward, delete or hide mail. Bring back items someone deleted. Release mail held in quarantine. Control which email apps and phones can connect. Most tools here only read until you choose an action, and every change can be previewed.",
            whenToUse: [
                "\"I never got the email\" or \"my email bounced\": start with Message trace.",
                "\"My mailbox is full\" or \"I can't send\": Mailbox size & archive.",
                "Mail disappearing or going to odd folders: Inbox rules.",
                "\"I deleted something important\": Recover deleted email.",
                "A message is stuck in quarantine: Quarantine.",
                "A phone stopped syncing, or POP/IMAP must be turned off: Email apps & devices.",
            ],
            goodToKnow: [
                "Message trace covers 90 days, searched 10 days at a time. New mail takes 5–10 minutes to appear.",
                "Some tools need roles beyond Recipient Management: Message Tracking, Mailbox Import Export (recovery) and Quarantine Administrator. The tool says so if one is missing.",
                "If an account may be compromised, use Compromised account check under Advanced management instead of fixing pieces one at a time.",
            ],
            role: "Recipient Management, plus the role named in each tool"),
        "Advanced management": CategoryGuide(
            tagline: "High-impact tools for incidents, legal holds and tenant clean-up.",
            overview: "Tools for senior admins that act across a whole mailbox or the whole organization. Respond to a compromised account in one guided pass. List deleted mailboxes and recover their mail into another mailbox. Put mailboxes on litigation hold and control how long deleted items are kept. Scan every group for missing owners, leavers and risky settings. They're hidden from the sidebar until Show advanced tasks is on, and the riskiest actions need typed confirmation.",
            whenToUse: [
                "A user reports phishing or odd sent mail: Compromised account check.",
                "Someone left and their mailbox was deleted, but the manager needs the mail: Deleted mailboxes.",
                "Legal or HR asks to preserve a mailbox: Litigation hold & retention.",
                "Quarterly access reviews or tidying up groups: Group health report.",
            ],
            goodToKnow: [
                "Always preview first and export the results to Excel as a record for the ticket or case.",
                "Identity steps (password reset, revoking sessions, blocking sign-in) happen in Entra ID, not in Exchange.",
                "Turning off a litigation hold needs sign-off from Legal or Compliance. The app asks you to type CONFIRM.",
                "Deleted mailboxes are recoverable for 30 days. Deleted distribution groups can't be recovered.",
            ],
            role: "Recipient Management, plus Legal Hold, Mailbox Import Export and View-Only Audit Logs where noted"),
    ]

    /// The task that reverses another, for the "Undo with" hint.
    static let undo: [String: String] = [
        "dl-add-members": "dl-remove-members", "dl-remove-members": "dl-add-members",
        "m365-add": "m365-remove", "m365-remove": "m365-add",
        "mbx-grant": "mbx-revoke", "mbx-revoke": "mbx-grant",
        "cal-grant": "cal-remove", "cal-remove": "cal-grant",
        "contact-create": "contact-remove", "dl-create": "dl-delete",
    ]
}

/// Facts about one task, derived from its definition.
struct TaskFacts: View {
    @EnvironmentObject var app: AppState
    let op: OperationDef

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            fact("eye", op.readOnly ? "Reads only. Nothing in Exchange is changed." :
                    op.destructive ? "Removes or deletes. Preview first; applying needs typed CONFIRM." :
                    "Makes changes. Preview shows exactly what will change first.")
            if op.isPairs {
                fact("square.grid.3x3", "Bulk: every \(op.users!.label.lowercased().dropLast()) is paired with every \(op.targets!.label.lowercased().dropLast()), up to \(app.status.maxPairs) changes per run.")
            }
            if let wb = op.workbook {
                fact("tablecells", "Can read its rows from \(wb == "distro" ? "users_distro.xlsx" : "users_calendar.xlsx").")
            }
            if let undoId = Guides.undo[op.id], let u = app.byId[undoId] {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.uturn.backward").frame(width: 18).foregroundStyle(Theme.primary)
                    Text("Undo with").foregroundStyle(Theme.dim)
                    Button(u.title) { app.selection = .op(u.id) }.buttonStyle(.neonGhost)
                }
                .font(.callout)
            }
            if let role = op.guide?.role ?? Guides.categories[op.category]?.role {
                fact("person.badge.key", "Exchange role needed: \(role).")
            }
        }
    }

    private func fact(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(Theme.primary)
            Text(text).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}

/// A task's in-depth guide: how it works, what each result means, tips and the cmdlets it runs.
struct TaskGuideView: View {
    let guide: TaskGuide

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("How it works") {
                Text(guide.how).font(.callout).foregroundStyle(Theme.text.opacity(0.88)).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
            }
            if !guide.results.isEmpty {
                section("Reading the results") {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(guide.results, id: \.status) { r in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                StatusChip(status: r.status).frame(width: 128, alignment: .leading)
                                Text(r.meaning).font(.callout).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            if !guide.tips.isEmpty {
                section("Tips") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(guide.tips, id: \.self) { t in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("▸").font(Theme.mono(12, .bold)).foregroundStyle(Theme.warning)
                                Text(t).font(.callout).foregroundStyle(Theme.text.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            if !guide.cmdlets.isEmpty {
                section("Under the hood") {
                    Text(guide.cmdlets.joined(separator: "  ·  ")).font(Theme.mono(11.5)).foregroundStyle(Theme.dim).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Theme.label(title)).font(Theme.labelFont(10)).tracking(Theme.labelTracking).foregroundStyle(Theme.portal ? Theme.dim : Theme.primary.opacity(0.8))
            content()
        }
    }
}

/// A full page explaining one area, with every task in it.
struct CategoryView: View {
    @EnvironmentObject var app: AppState
    let category: String

    var body: some View {
        let guide = Guides.categories[category]
        let ops = app.ops.filter { $0.category == category }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHero(symbol: Icons.category(category), hue: Theme.hue(category), crumb: "Guides", title: category, subtitle: guide?.tagline) {
                    EmptyView()
                } trailing: {
                    Text("\(ops.count) tasks").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.hue(category))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.hue(category).opacity(0.12), in: Capsule())
                }
                .appear()

                if let g = guide {
                    Card(title: "What it is") {
                        Text(g.overview).foregroundStyle(Theme.text.opacity(0.9)).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                    }
                    .appear(delay: 0.05)
                    HStack(alignment: .top, spacing: 14) {
                        Card(title: "When to use it") { bullets(g.whenToUse, Theme.primary) }
                        Card(title: "Good to know") { bullets(g.goodToKnow, Theme.warning) }
                    }
                    .appear(delay: 0.1)
                }

                Card(title: "Tasks", subtitle: "\(ops.count) in this area. Pin the ones you use most for quick access.") {
                    VStack(spacing: 10) {
                        ForEach(Array(ops.enumerated()), id: \.element.id) { i, op in
                            TaskRow(op: op).appear(delay: 0.12 + Double(i) * 0.03)
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func bullets(_ items: [String], _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items, id: \.self) { t in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("▸").font(Theme.mono(12, .bold)).foregroundStyle(color)
                    Text(t).foregroundStyle(Theme.text.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One task in a list: icon, title, description, badges, pin.
struct TaskRow: View {
    @EnvironmentObject var app: AppState
    let op: OperationDef
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: Icons.symbol(op.icon), size: 34, danger: op.destructive, color: Theme.hue(op.category))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(op.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    if op.readOnly { Badge(text: "Read-only", color: Theme.success) }
                    if op.isPairs { Badge(text: "Bulk", color: Theme.primary) }
                    if op.destructive { Badge(text: "Removes", color: Theme.danger) }
                    if op.advanced { Badge(text: "Advanced", color: Theme.secondary) }
                }
                Text(op.summary).font(.callout).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            PinButton(opId: op.id)
        }
        .padding(13)
        .background(Theme.panel.opacity(hover ? 0.95 : 0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(hover ? Theme.hue(op.category).opacity(0.45) : Theme.line))
        .shadow(color: .black.opacity(hover ? 0.08 : 0), radius: 10, y: 4)
        .offset(x: hover ? 3 : 0)
        .contentShape(Rectangle())
        .onHover { hover = $0 && Theme.hoverEffects }
        .onTapGesture { app.selection = .op(op.id) }
        .animation(Theme.spring(0.3, 0.75), value: hover)
    }
}

struct PinButton: View {
    @EnvironmentObject var app: AppState
    let opId: String
    var body: some View {
        let pinned = app.isPinned(opId)
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { app.togglePin(opId) }
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(pinned ? Theme.primary : Theme.faint)
                .rotationEffect(.degrees(pinned ? 0 : 35))
                .glowShadow(color: pinned ? Theme.primary.opacity(0.7) : .clear, radius: 4)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(pinned ? "Unpin from Quick access" : "Pin to Quick access")
    }
}

/// White glyph on a glossy rounded square of the area's hue (red for removals).
struct IconTile: View {
    let symbol: String
    var size: CGFloat = 44
    var danger = false
    var color: Color? = nil
    var body: some View {
        let c = danger ? Theme.danger : (color ?? Theme.primary)
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(shape.fill(LinearGradient(colors: [c.opacity(0.8), c], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.26), .clear], startPoint: .top, endPoint: .center)))
            .overlay(shape.strokeBorder(.white.opacity(0.2), lineWidth: 0.6))
            .shadow(color: c.opacity(0.32), radius: size * 0.16, y: size * 0.08)
    }
}
