// Operation catalog, status and history models decoded from the engine's JSON,
// plus the status colours and icons shared by every screen.
import SwiftUI

struct PartyDef {
    let label: String
    let lookup: String?
    let help: String?
    let email: Bool

    init?(_ j: JSON) {
        guard let label = j["Label"].string else { return nil }
        self.label = label
        lookup = j["Lookup"].string
        help = j["Help"].string
        email = j["Email"].bool ?? true
    }
}

struct FieldDef: Identifiable {
    let name: String
    let label: String
    let type: String
    let defaultValue: JSON
    let options: [String]
    let lookup: String?
    let required: Bool
    let help: String?
    var id: String { name }

    init(_ j: JSON) {
        name = j["Name"].string ?? ""
        label = j["Label"].string ?? name
        type = j["Type"].string ?? "text"
        defaultValue = j["Default"]
        options = j["Options"].list.compactMap(\.string)
        lookup = j["Lookup"].string
        required = j["Required"].bool ?? false
        help = j["Help"].string
    }
}

struct OperationDef: Identifiable, Hashable {
    let id: String
    let category: String
    let title: String
    let summary: String
    let icon: String
    let kind: String
    let users: PartyDef?
    let targets: PartyDef?
    let fields: [FieldDef]
    let destructive: Bool
    let dangerWhen: [String: JSON]
    let readOnly: Bool
    let advanced: Bool
    /// Needs Exchange Admin Pro (or the trial).
    let pro: Bool
    let workbook: String?
    let guide: TaskGuide?
    /// Result column titles for this task, e.g. User → "Sender".
    let columns: [String: String]

    var isPairs: Bool { kind == "pairs" && users != nil && targets != nil }

    init?(_ j: JSON) {
        guard let id = j["Id"].string else { return nil }
        self.id = id
        category = j["Category"].string ?? "Other"
        title = j["Title"].string ?? id
        summary = j["Description"].string ?? ""
        icon = j["Icon"].string ?? "list"
        kind = j["Kind"].string ?? "form"
        users = PartyDef(j["Users"])
        targets = PartyDef(j["Targets"])
        fields = j["Fields"].list.map(FieldDef.init)
        destructive = j["Destructive"].bool ?? false
        dangerWhen = j["DangerWhen"].object ?? [:]
        readOnly = j["ReadOnly"].bool ?? false
        advanced = j["Advanced"].bool ?? false
        pro = j["Pro"].bool ?? false
        workbook = j["Workbook"].string
        guide = TaskGuide(j["Guide"])
        columns = (j["Columns"].object ?? [:]).compactMapValues(\.string)
    }

    /// Removals / deletions need typed confirmation.
    func isDestructive(_ options: [String: JSON]) -> Bool {
        if destructive { return true }
        if dangerWhen.isEmpty { return false }
        return dangerWhen.allSatisfy { options[$0.key] == $0.value }
    }

    static func == (a: OperationDef, b: OperationDef) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// The in-depth explanation a task carries in its definition (Guide = @{...}).
struct TaskGuide {
    let how: String
    let results: [(status: String, meaning: String)]
    let tips: [String]
    let cmdlets: [String]
    let role: String?

    init?(_ j: JSON) {
        guard let how = j["How"].string else { return nil }
        self.how = how
        results = j["Results"].list.compactMap { r in r["Status"].string.map { ($0, r["Meaning"].string ?? "") } }
        tips = j["Tips"].list.compactMap(\.string)
        cmdlets = j["Cmdlets"].list.compactMap(\.string)
        role = j["Role"].string
    }
}

struct AppStatus {
    var connected = false
    var upn: String?
    var tenantId: String?
    var readOnlyMode = false
    var idleMinutes = 30
    var maxPairs = 5000
    var signedOutReason: String?

    init() {}
    init(_ j: JSON) {
        connected = j["connected"].bool ?? false
        upn = j["upn"].string
        tenantId = j["tenantId"].string
        readOnlyMode = j["readOnlyMode"].bool ?? false
        idleMinutes = j["idleMinutes"].int ?? 30
        maxPairs = j["maxPairs"].int ?? 5000
        signedOutReason = j["signedOutReason"].string
    }
}

struct LookupItem: Hashable {
    let value: String
    let label: String
}

struct HistoryItem: Identifiable, Hashable {
    let id: String
    let time: Date?
    let op: String
    let title: String
    let category: String
    let mode: String
    let admin: String
    let counts: [(String, Int)]

    init(_ j: JSON) {
        id = j["id"].string ?? UUID().uuidString
        time = j["time"].string.flatMap(HistoryItem.parseDate)
        op = j["op"].string ?? ""
        title = j["title"].string ?? ""
        category = j["category"].string ?? ""
        mode = j["mode"].string ?? ""
        admin = j["admin"].string ?? ""
        counts = (j["counts"].object ?? [:]).map { ($0.key, $0.value.int ?? 0) }.sorted { $0.1 > $1.1 }
    }

    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        // PowerShell's "o" format has 7 fractional digits; trim to milliseconds
        let trimmed = s.replacingOccurrences(of: #"(\.\d{3})\d+"#, with: "$1", options: .regularExpression)
        return f.date(from: trimmed)
    }

    static func == (a: HistoryItem, b: HistoryItem) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

// MARK: Status colours (mirror of Shared/ExchangeAdmin.psm1 and the web UI)

enum StatusFamily: Int, CaseIterable {
    case red, amber, violet, green, blue, gray

    static func of(_ status: String) -> StatusFamily {
        if status.hasPrefix("Would") { return .violet }
        switch status {
        case "Added", "Removed", "Granted", "Updated", "Success", "ContactCreated", "Exported", "Created", "Deleted", "Converted", "Hidden", "Shown",
             "Delivered", "Healthy", "ArchiveEnabled", "Restored", "Released", "Clear", "Started", "Completed":
            return .green
        case "Unchanged", "AlreadyMember", "AlreadyHasAccess", "AlreadyExists", "Member", "Owner", "Found", "Info",
             "Rule", "Device", "Expanded", "Pending", "InProgress", "Review":
            return .blue
        case "StillHasAccess", "GroupNotFound", "CalendarNotFound", "MailboxNotFound", "UserNotFound", "InvalidEmail", "NoTarget", "Warning",
             "Flagged", "NearlyFull", "Quarantined", "FilteredAsSpam", "Issue":
            return .amber
        case "Failed", "Error", "CreateFailed", "OverQuota":
            return .red
        default:
            return .gray
        }
    }

    var color: Color {
        switch self {
        case .red: return Theme.danger
        case .amber: return Theme.warning
        case .violet: return Theme.secondary
        case .green: return Theme.success
        case .blue: return Theme.primary
        case .gray: return Theme.dim
        }
    }
}

/// "AlreadyMember" → "Already Member"
func pretty(_ s: String) -> String {
    s.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
}

struct StatusChip: View {
    let status: String
    var count: Int? = nil
    var body: some View {
        let c = StatusFamily.of(status).color
        HStack(spacing: 5) {
            Circle().fill(c).frame(width: 5, height: 5).glowShadow(color: c, radius: 2)
            Text(count.map { "\($0) \(pretty(status))" } ?? pretty(status))
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 7).padding(.vertical, 2)
        .foregroundStyle(c)
        .background(c.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(c.opacity(0.3), lineWidth: 0.5))
    }
}

// MARK: Icons (operation icon names → SF Symbols)

enum Icons {
    static func symbol(_ name: String) -> String {
        switch name {
        case "home": return "house"
        case "clock": return "clock"
        case "user-plus": return "person.badge.plus"
        case "user-minus": return "person.badge.minus"
        case "users": return "person.3"
        case "list": return "list.bullet"
        case "plus-square": return "plus.square"
        case "shield": return "shield"
        case "shield-check": return "checkmark.shield"
        case "globe": return "globe"
        case "trash": return "trash"
        case "key": return "key"
        case "key-off": return "lock.open"
        case "search": return "magnifyingglass"
        case "calendar": return "calendar"
        case "calendar-plus": return "calendar.badge.plus"
        case "calendar-minus": return "calendar.badge.minus"
        case "inbox": return "tray"
        case "repeat": return "arrow.triangle.2.circlepath"
        case "forward": return "arrowshape.turn.up.right"
        case "message": return "text.bubble"
        case "at": return "at"
        case "eye": return "eye"
        case "contact": return "person.crop.rectangle"
        case "id": return "person.text.rectangle"
        case "door": return "door.left.hand.open"
        case "grid": return "square.grid.2x2"
        case "lock": return "lock"
        case "file": return "doc"
        case "trace": return "paperplane"
        case "gauge": return "chart.pie"
        case "rules": return "line.3.horizontal.decrease.circle"
        case "recover": return "arrow.uturn.backward.circle"
        case "quarantine": return "exclamationmark.shield"
        case "devices": return "iphone"
        case "alert-user": return "person.crop.circle.badge.exclamationmark"
        case "undelete": return "trash.slash"
        case "hold": return "lock.shield"
        case "health": return "stethoscope"
        default: return "list.bullet"
        }
    }

    static let categoryOrder = ["Distribution groups", "Microsoft 365 groups", "Mailbox access", "Calendars", "Mailboxes", "Mail troubleshooting", "Contacts", "People & offboarding", "Advanced management"]

    static func category(_ name: String) -> String {
        switch name {
        case "Distribution groups": return "person.3"
        case "Microsoft 365 groups": return "square.grid.2x2"
        case "Mailbox access": return "key"
        case "Calendars": return "calendar"
        case "Mailboxes": return "tray"
        case "Contacts": return "person.crop.rectangle"
        case "People & offboarding": return "door.left.hand.open"
        case "Mail troubleshooting": return "wrench.and.screwdriver"
        case "Advanced management": return "gearshape.2"
        default: return "folder"
        }
    }
}
