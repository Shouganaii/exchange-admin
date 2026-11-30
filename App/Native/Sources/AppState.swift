// App-wide state: the engine connection, the operation catalog, sign-in
// status, address-book suggestions and transient messages.
import SwiftUI

enum SidebarItem: Hashable {
    case home
    case activity
    case category(String)
    case op(String)
}

enum EngineState: Equatable {
    case starting
    case ready
    case failed(String)
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
    var actionLabel: String? = nil
    var action: (() -> Void)? = nil
    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

@MainActor
final class AppState: ObservableObject {
    @Published var engine: EngineState = .starting
    /// What start-up is waiting for, when it isn't just starting the engine.
    @Published var startNote: String?
    @Published var status = AppStatus()
    @Published var ops: [OperationDef] = []
    @Published var selection: SidebarItem? = .home
    @Published var signingIn = false
    @Published var running = false
    @Published var lookups: [String: [LookupItem]] = [:] {
        didSet {
            // Address → display name, for showing names next to pasted addresses
            lookupNames = lookups.mapValues { items in
                Dictionary(items.map { ($0.value.lowercased(), $0.label) }, uniquingKeysWith: { a, _ in a })
            }
        }
    }
    @Published private(set) var lookupNames: [String: [String: String]] = [:]
    @Published var toast: Toast?
    @Published var historyVersion = 0
    /// Free, trial or Pro (see License.swift).
    @Published private(set) var entitlement = LicenseStore.current()
    @Published var showUpgrade = false
    var hasPro: Bool { entitlement.hasPro }

    /// True when this task needs Pro and this copy doesn't have it.
    func isLocked(_ op: OperationDef) -> Bool { op.pro && !hasPro }

    func refreshEntitlement() {
        let now = LicenseStore.current()
        if now != entitlement { entitlement = now }
    }

    func activate(key: String) throws {
        let info = try LicenseKey.decode(key)
        guard LicenseKey.isCurrent(info) else {
            throw NSError(domain: "License", code: 1, userInfo: [NSLocalizedDescriptionKey: "This key ended on \(info.expires). Renew to get a new key."])
        }
        try LicenseStore.save(key: key.trimmingCharacters(in: .whitespacesAndNewlines))
        refreshEntitlement()
        show("Pro unlocked. Licensed to \(info.name).")
    }

    func startTrial() {
        guard entitlement == .free else { return }
        LicenseStore.startTrial()
        refreshEntitlement()
        show("Pro trial started: every tool is unlocked for \(LicenseStore.trialDays) days.")
    }

    func removeLicense() {
        LicenseStore.removeKey()
        refreshEntitlement()
    }

    /// Runs `action` when Pro is available, otherwise opens the upgrade sheet.
    func requirePro(_ action: () -> Void) {
        if hasPro { action() } else { showUpgrade = true }
    }

    /// Tasks pinned to Quick access (kept between launches).
    @Published private(set) var pinned: [String] = UserDefaults.standard.stringArray(forKey: "pinnedTasks")
        ?? ["dl-add-members", "dl-remove-members", "user-memberships", "offboard"]
    /// Uncommon tasks (Advanced = $true) are hidden in the sidebar unless this is on.
    @Published var showAdvanced: Bool = UserDefaults.standard.bool(forKey: "showAdvancedTasks") {
        didSet { UserDefaults.standard.set(showAdvanced, forKey: "showAdvancedTasks") }
    }

    /// Rows handed over by "Send rows to…", picked up by the next operation screen.
    var pendingRows: [[String]]?

    func isPinned(_ id: String) -> Bool { pinned.contains(id) }
    func togglePin(_ id: String) {
        if let i = pinned.firstIndex(of: id) { pinned.remove(at: i) } else { pinned.append(id) }
        UserDefaults.standard.set(pinned, forKey: "pinnedTasks")
    }
    var pinnedOps: [OperationDef] { pinned.compactMap { byId[$0] } }
    var advancedCount: Int { ops.filter(\.advanced).count }

    let backend = Backend()
    private var lookupLoading: Set<String> = []
    private var pollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    var byId: [String: OperationDef] { Dictionary(uniqueKeysWithValues: ops.map { ($0.id, $0) }) }

    /// Tasks grouped by area. Searching always covers every task; otherwise advanced
    /// tasks are left out unless `includeAdvanced`.
    func categories(filter: String = "", includeAdvanced: Bool = true) -> [(String, [OperationDef])] {
        let f = filter.lowercased()
        var groups: [String: [OperationDef]] = [:]
        for op in ops where f.isEmpty ? (includeAdvanced || !op.advanced) : "\(op.title) \(op.summary) \(op.category)".lowercased().contains(f) {
            groups[op.category, default: []].append(op)
        }
        let order = Icons.categoryOrder + groups.keys.filter { !Icons.categoryOrder.contains($0) }.sorted()
        return order.compactMap { c in groups[c].map { (c, $0) } }
    }

    // MARK: Engine lifecycle

    func boot() async {
        engine = .starting
        backend.onNotice = { [weak self] notice in self?.handleNotice(notice) }
        backend.onExit = { [weak self] message in
            self?.engine = .failed(message)
            self?.status = AppStatus()
            self?.signingIn = false
            self?.running = false
        }
        do {
            if !backend.isRunning {
                // Check the signature off the main thread first: from a flash drive it takes a moment
                startNote = Portable.isPortable ? "Checking that this copy hasn't been modified…" : nil
                try await Task.detached(priority: .userInitiated) { try Backend.verifyOwnSignature() }.value
                startNote = nil
                try backend.start()
            }
            let catalog = try await backend.request("operations")
            ops = catalog.list.compactMap(OperationDef.init)
            status = AppStatus(try await backend.request("status"))
            engine = .ready
        } catch {
            startNote = nil
            engine = .failed(error.localizedDescription)
            return
        }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                await self?.refreshStatus()
            }
        }
    }

    func shutdown() {
        pollTask?.cancel()
        backend.stop()
    }

    private func handleNotice(_ notice: JSON) {
        if notice["type"].string == "signedOut" {
            status.connected = false
            status.upn = nil
            lookups = [:]
            show(notice["reason"].string ?? "Signed out of Exchange Online.")
        }
    }

    func refreshStatus() async {
        refreshEntitlement()
        guard engine == .ready, !running, !signingIn else { return }
        let wasConnected = status.connected
        if let s = try? await backend.request("status") {
            status = AppStatus(s)
            if wasConnected && !status.connected {
                lookups = [:]
                show(status.signedOutReason ?? "Signed out of Exchange Online.")
            }
        }
    }

    // MARK: Sign-in

    func signIn(upn: String) async {
        signingIn = true
        defer { signingIn = false }
        do {
            let args: JSON = upn.isEmpty ? [:] : ["upn": .string(upn)]
            status = AppStatus(try await backend.request("connect", args))
            show("Signed in as \(status.upn ?? "")")
        } catch {
            if engine == .ready { show("Sign-in failed: \(error.localizedDescription)", error: true) }
        }
    }

    /// A sign-in that was abandoned in the browser never returns, so restart the engine.
    func cancelSignIn() {
        signingIn = false
        Task {
            do { try backend.restart(); await boot() }
            catch { engine = .failed(error.localizedDescription) }
        }
    }

    func signOut() async {
        do { status = AppStatus(try await backend.request("disconnect")) }
        catch { show(error.localizedDescription, error: true) }
        lookups = [:]
    }

    // MARK: Suggestions

    func ensureLookup(_ kind: String?) {
        guard let kind, status.connected, lookups[kind] == nil, !lookupLoading.contains(kind) else { return }
        lookupLoading.insert(kind)
        Task {
            defer { lookupLoading.remove(kind) }
            do {
                let items = try await backend.request("lookup", ["kind": .string(kind)])
                lookups[kind] = items.list.compactMap { i in i["v"].string.map { LookupItem(value: $0, label: i["l"].string ?? "") } }
            } catch {
                show("Couldn't load suggestions: \(error.localizedDescription)", error: true)
            }
        }
    }

    // MARK: Messages

    func show(_ text: String, error: Bool = false, actionLabel: String? = nil, action: (() -> Void)? = nil) {
        toast = Toast(text: text, isError: error, actionLabel: actionLabel, action: action)
        toastTask?.cancel()
        let id = toast?.id
        toastTask = Task {
            try? await Task.sleep(nanoseconds: error ? 9_000_000_000 : 6_000_000_000)
            if toast?.id == id { toast = nil }
        }
    }

    func revealReports(file: String? = nil) {
        if let file {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)])
        } else {
            NSWorkspace.shared.open(backend.reportsURL)
        }
    }
}
