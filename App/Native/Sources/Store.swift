// Free + Pro: what Pro includes, the prices shown in the app, and the upgrade sheet
// (buy, enter a license key, or start the 14-day trial).
import SwiftUI
import AppKit

enum Store {
    /// Where "Buy Pro" goes. Replace with your checkout link (e.g. a Paddle or Lemon Squeezy
    /// hosted checkout) once the store is set up, then rebuild.
    static let purchaseURL = URL(string: "https://github.com/Shouganaii/exchange-admin#pricing")!
    static let supportEmail = "support@example.com"

    static let proPrice = "$49"
    static let proPeriod = "per admin, per year"
    static let teamPrice = "$149"
    static let teamPeriod = "per year, up to 5 admins"

    /// Pro features beyond the task areas the engine marks Pro.
    static let proFeatures: [(icon: String, title: String, detail: String)] = [
        ("waveform.path.ecg.rectangle", "Mail troubleshooting", "Message trace, mailbox size & archive, risky inbox rules, recover deleted email, quarantine, email apps & devices"),
        ("shield.lefthalf.filled", "Advanced management", "Compromised account check with fixes, deleted mailbox restore, litigation hold, group health"),
        ("square.and.arrow.down.on.square", "Import from any spreadsheet", "Bring people in from Excel or CSV in any column layout, cleaned and de-duplicated"),
        ("tablecells", "Excel reports", "Save any result as a formatted Excel workbook"),
    ]
    static let freeFeatures = "Distribution & Microsoft 365 groups, mailbox and calendar access, mailboxes, contacts, offboarding, the activity log and CSV export are free, with no time limit."
}

extension Theme {
    static let pro = Color(red: 0.95, green: 0.64, blue: 0.16)
}

/// Small "Pro" tag for locked tasks.
struct ProTag: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "lock.fill").font(.system(size: 7, weight: .bold))
            Text("PRO").font(.system(size: 8.5, weight: .heavy)).tracking(0.6)
        }
        .foregroundStyle(Theme.pro)
        .padding(.horizontal, 5).padding(.vertical, 2)
        .background(Theme.pro.opacity(0.13), in: Capsule())
    }
}

/// Shown in place of a Pro task's form when this copy doesn't have Pro.
struct ProLockCard: View {
    @EnvironmentObject var app: AppState
    let op: OperationDef

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            IconTile(symbol: "lock.open.fill", size: 48, color: Theme.pro).shine()
            VStack(alignment: .leading, spacing: 8) {
                Text("\(op.title) is part of Exchange Admin Pro").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                Text(app.entitlement == .trialEnded
                     ? "Your free trial has ended. Pro is \(Store.proPrice) \(Store.proPeriod). Everything you used before stays free."
                     : "Try every Pro tool free for \(LicenseStore.trialDays) days, no payment details needed. Afterwards Pro is \(Store.proPrice) \(Store.proPeriod).")
                    .font(.callout).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                Text("Open **How this tool works** above to see exactly what it does.").font(.caption).foregroundStyle(Theme.faint)
                HStack(spacing: 10) {
                    if app.entitlement == .free {
                        Button { app.startTrial() } label: { Label("Start free trial", systemImage: "sparkles") }.buttonStyle(.neonPrimary)
                        Button("See Pro") { app.showUpgrade = true }.buttonStyle(.neon(.secondary))
                    } else {
                        Button { app.showUpgrade = true } label: { Label("Upgrade to Pro", systemImage: "sparkles") }.buttonStyle(.neonPrimary)
                    }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(LinearGradient(colors: [Theme.pro.opacity(0.12), Theme.pro.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .glassSurface()
    }
}

/// The plan line at the bottom of the sidebar.
struct PlanStatus: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        Button { app.showUpgrade = true } label: {
            HStack(spacing: 8) {
                Image(systemName: app.entitlement.hasPro ? "checkmark.seal.fill" : "sparkles")
                    .foregroundStyle(Theme.pro)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(detail).font(.caption2).foregroundStyle(Theme.faint).lineLimit(1)
                }
                Spacer()
                if !app.entitlement.hasPro || isTrial { Text("Upgrade").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.pro) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.vertical, 9)
    }

    private var isTrial: Bool { if case .trial = app.entitlement { return true } else { return false } }
    private var title: String {
        switch app.entitlement {
        case .free, .trialEnded: return "Free plan"
        case .trial(let d): return "Pro trial · \(d) day\(d == 1 ? "" : "s") left"
        case .pro(let i): return "Exchange Admin \(i.planName)"
        case .expired: return "Pro expired"
        }
    }
    private var detail: String {
        switch app.entitlement {
        case .free: return "Try Pro free for \(LicenseStore.trialDays) days"
        case .trialEnded: return "Trial ended · Pro from \(Store.proPrice)/year"
        case .trial: return "All Pro tools unlocked"
        case .pro(let i): return "Licensed to \(i.name)"
        case .expired(let i): return "Ended \(i.expires) · renew to keep Pro"
        }
    }
}

/// Plans, purchase, license key entry and trial.
struct UpgradeView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var error: String?
    @State private var confirmRemove = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                IconTile(symbol: "sparkles", size: 52, color: Theme.pro).shine()
                VStack(alignment: .leading, spacing: 3) {
                    GradientTitle(text: "Exchange Admin Pro", size: 24)
                    Text(statusLine).font(.callout).foregroundStyle(Theme.dim)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(Store.proFeatures, id: \.title) { f in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: f.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.pro).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(f.detail).font(.caption).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Text(Store.freeFeatures).font(.caption).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
            .padding(16)
            .glassSurface()

            HStack(spacing: 12) {
                priceCard("Pro", Store.proPrice, Store.proPeriod)
                priceCard("Pro Team", Store.teamPrice, Store.teamPeriod)
            }

            if case .pro(let info) = app.entitlement {
                licensedBox(info)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Have a license key?").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    HStack {
                        TextField("XA1.…", text: $key).textFieldStyle(.roundedBorder).font(Theme.mono(11))
                            .onSubmit(activate)
                        Button("Activate", action: activate).buttonStyle(.neon(.secondary)).disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let error { Text(error).font(.caption).foregroundStyle(Theme.danger) }
                    Text("Keys are checked on this Mac. Nothing is sent anywhere.").font(.caption2).foregroundStyle(Theme.faint)
                }
            }

            HStack {
                if app.entitlement == .free {
                    Button("Start \(LicenseStore.trialDays)-day free trial") { app.startTrial(); dismiss() }.buttonStyle(.neon(.secondary))
                }
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(.neonGhost).keyboardShortcut(.cancelAction)
                if !isLicensed {
                    Button { NSWorkspace.shared.open(Store.purchaseURL) } label: { Label("Buy Pro", systemImage: "cart") }
                        .buttonStyle(.neonPrimary)
                }
            }
        }
        .padding(26)
        .frame(width: 560)
        .background(Theme.base)
        .alert("Remove the license from this Mac?", isPresented: $confirmRemove) {
            Button("Cancel", role: .cancel) { }
            Button("Remove", role: .destructive) { app.removeLicense() }
        } message: {
            Text("Pro tools lock until a key is entered again. Use this when moving your license to another Mac.")
        }
    }

    private var isLicensed: Bool { if case .pro = app.entitlement { return true } else { return false } }

    private var statusLine: String {
        switch app.entitlement {
        case .free: return "The everyday tools are free. Pro adds troubleshooting and power tools."
        case .trial(let d): return "Your trial has \(d) day\(d == 1 ? "" : "s") left."
        case .trialEnded: return "Your trial has ended. Your free tools keep working."
        case .pro: return "Thank you for supporting Exchange Admin."
        case .expired(let i): return "Your license ended on \(i.expires). Renew to unlock Pro again."
        }
    }

    private func priceCard(_ name: String, _ price: String, _ period: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.dim)
            Text(price).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(Theme.text)
            Text(period).font(.caption).foregroundStyle(Theme.faint)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface()
    }

    private func licensedBox(_ info: LicenseInfo) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Licensed to \(info.name)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Text("\(info.planName) · \(info.seats) admin\(info.seats == 1 ? "" : "s") · \(info.email) · renews \(info.expires)")
                    .font(.caption).foregroundStyle(Theme.dim)
            }
            Spacer()
            Button("Remove…") { confirmRemove = true }.buttonStyle(.neonGhost)
        }
        .padding(14)
        .glassSurface()
    }

    private func activate() {
        do {
            try app.activate(key: key)
            error = nil
            key = ""
        } catch {
            self.error = error.localizedDescription
        }
    }
}
