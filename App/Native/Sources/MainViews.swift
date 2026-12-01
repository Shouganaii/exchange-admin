// Window structure: sidebar (Quick access, task areas, advanced toggle), home
// screen, activity log, the sign-in control in the toolbar, and the engine
// start-up / failure screens.
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var app: AppState
    @State private var search = ""

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 230, ideal: 270)
        } detail: {
            ZStack {
                CyberBackdrop()
                detail
                    .id(app.selection)
                    .transition(.asymmetric(insertion: .blurFade.combined(with: .offset(y: 10)), removal: .opacity))
            }
            .animation(Theme.pageTransitions ? Theme.spring(0.42, 0.88) : nil, value: app.selection)
            .toolbar { ToolbarItem(placement: .primaryAction) { ConnectionControl() } }
            .toolbarBackground(Theme.base, for: .windowToolbar)
        }
        .overlay(alignment: .bottom) { ToastView().animation(.spring(response: 0.35, dampingFraction: 0.8), value: app.toast) }
        .sheet(isPresented: $app.showUpgrade) { UpgradeView().environmentObject(app) }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        Group {
            if SidebarSnapshot.active { snapshotSidebar } else { sidebarList }
        }
        .scrollContentBackground(.hidden)
        .background(sidebarBackground)
        .searchable(text: $search, placement: .sidebar, prompt: "Find any task")
        .safeAreaInset(edge: .top) { brand }
        .safeAreaInset(edge: .bottom) { advancedToggle }
        .tint(Theme.primary)
    }

    private var sidebarList: some View {
        let searching = !search.isEmpty
        return List(selection: $app.selection) {
            Section {
                navRow("Home", "house", .home)
                navRow("Activity", "waveform.path.ecg", .activity)
            }
            if !searching {
                Section {
                    if app.pinnedOps.isEmpty {
                        Text("Pin tasks with the 📌 button to keep them here.").font(.caption).foregroundStyle(Theme.faint)
                    }
                    ForEach(app.pinnedOps) { op in opRow(op).tag(SidebarItem.op(op.id)) }
                } header: {
                    sectionHeader("Quick access", icon: "pin.fill")
                }
            }
            ForEach(app.categories(filter: search, includeAdvanced: app.showAdvanced), id: \.0) { cat, ops in
                Section {
                    ForEach(ops) { op in opRow(op).tag(SidebarItem.op(op.id)) }
                } header: {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.hue(cat)).frame(width: 6, height: 6)
                        sectionHeader(cat, icon: nil)
                        Spacer()
                        Button { app.selection = .category(cat) } label: { Image(systemName: "info.circle") }
                            .buttonStyle(.plain).foregroundStyle(Theme.faint)
                            .help("What \(cat.lowercased()) are, and when to use each task")
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    /// Test snapshots only: the same rows drawn without the native list, which the
    /// snapshot can't capture. The app itself always uses `sidebarList`.
    private var snapshotSidebar: some View {
        // An overlay doesn't change the layout's size, so the long list can't stretch the window.
        Color.clear.overlay(alignment: .top) {
            VStack(alignment: .leading, spacing: 1) {
                snapRow(.home) { navRow("Home", "house", .home) }
                snapRow(.activity) { navRow("Activity", "waveform.path.ecg", .activity) }
                sectionHeader("Quick access", icon: "pin.fill").padding(.top, 14).padding(.bottom, 4).padding(.horizontal, 8)
                ForEach(app.pinnedOps) { op in snapRow(.op(op.id)) { opRow(op) } }
                ForEach(app.categories(filter: search, includeAdvanced: app.showAdvanced), id: \.0) { cat, ops in
                    HStack(spacing: 6) {
                        Circle().fill(Theme.hue(cat)).frame(width: 6, height: 6)
                        sectionHeader(cat, icon: nil)
                    }
                    .padding(.top, 14).padding(.bottom, 4).padding(.horizontal, 8)
                    ForEach(ops) { op in snapRow(.op(op.id)) { opRow(op) } }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .clipped()
    }

    private func snapRow<C: View>(_ item: SidebarItem, @ViewBuilder _ content: () -> C) -> some View {
        content()
            .font(.system(size: 13))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(app.selection == item ? Theme.primary.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    /// Translucent over the window's sidebar material. Test snapshots (which can't draw that
    /// material) use the solid theme colour instead.
    private var sidebarBackground: Color {
        #if XA_TESTING
        if ProcessInfo.processInfo.environment["XA_SNAPS"] != nil { return Theme.base }
        #endif
        return Theme.base.opacity(0.55)
    }

    private var brand: some View {
        HStack(spacing: 10) {
            IconTile(symbol: "envelope.badge.shield.half.filled", size: 32, color: Theme.primary).shine()
            if Theme.portal {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Exchange Admin").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Exchange Online").font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text("EXCHANGE").font(Theme.mono(13, .bold)).tracking(2).foregroundStyle(Theme.text)
                    Text("ADMIN CONSOLE").font(Theme.mono(9, .semibold)).tracking(2.4).foregroundStyle(Theme.primary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var advancedToggle: some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.line)
            PlanStatus()
            Divider().overlay(Theme.line)
            Toggle(isOn: $app.showAdvanced.animation(.easeOut(duration: 0.2))) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Show advanced tasks").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                    Text("\(app.advancedCount) less common tools").font(.caption2).foregroundStyle(Theme.faint)
                }
            }
            .toggleStyle(.switch).controlSize(.mini).tint(Theme.secondary)
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(Theme.base.opacity(0.9))
    }

    private func sectionHeader(_ text: String, icon: String?) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 9)) }
            Text(Theme.label(text)).font(Theme.labelFont(10)).tracking(Theme.labelTracking)
        }
        .foregroundStyle(icon == nil ? Theme.dim : Theme.primary)
    }

    private func navRow(_ title: String, _ icon: String, _ item: SidebarItem) -> some View {
        Label { Text(title).foregroundStyle(Theme.text) } icon: { SidebarIcon(symbol: icon, color: item == .home ? Theme.primary : Theme.secondary) }
            .tag(item)
    }

    private func opRow(_ op: OperationDef) -> some View {
        HStack(spacing: 6) {
            Label { Text(op.title).foregroundStyle(Theme.text).lineLimit(1) } icon: {
                SidebarIcon(symbol: Icons.symbol(op.icon), color: op.destructive ? Theme.danger : Theme.hue(op.category))
            }
            Spacer(minLength: 0)
            if app.isLocked(op) { ProTag() }
            else if op.advanced { Text(Theme.portal ? "Advanced" : "ADV").font(Theme.labelFont(8, .bold)).foregroundStyle(Theme.secondary) }
        }
        .contextMenu {
            Button(app.isPinned(op.id) ? "Unpin from Quick access" : "Pin to Quick access") { app.togglePin(op.id) }
            Button("Open \(op.category) guide") { app.selection = .category(op.category) }
        }
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        switch app.engine {
        case .starting:
            VStack(spacing: 16) {
                NeonProgress(value: nil).frame(width: 220)
                Text(app.startNote ?? "Starting the Exchange engine…").font(Theme.mono(12)).foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center).frame(maxWidth: 420)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            VStack(spacing: 16) {
                IconTile(symbol: "exclamationmark.triangle.fill", size: 64, danger: true)
                Text("Exchange Admin couldn't start").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                Text(message).multilineTextAlignment(.center).foregroundStyle(Theme.dim).textSelection(.enabled).frame(maxWidth: 540)
                HStack {
                    Button("Try again") { Task { await app.boot() } }.buttonStyle(.neonPrimary)
                    Button("Show log") { NSWorkspace.shared.activateFileViewerSelecting([app.backend.logURL]) }.buttonStyle(.neon)
                }
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            switch app.selection ?? .home {
            case .home: HomeView()
            case .activity: ActivityView()
            case .category(let c): CategoryView(category: c)
            case .op(let id):
                if let op = app.byId[id] { OperationView(op: op) } else { HomeView() }
            }
        }
    }
}

/// Test snapshots can't capture the native vibrant sidebar list (it comes out blank or black),
/// so snapshot runs draw the sidebar with plain SwiftUI instead.
private enum SidebarSnapshot {
    static let active: Bool = {
        #if XA_TESTING
        return ProcessInfo.processInfo.environment["XA_SNAPS"] != nil
        #else
        return false
        #endif
    }()
}

struct ConnectionControl: View {
    @EnvironmentObject var app: AppState
    @State private var upn = ""

    var body: some View {
        HStack(spacing: 10) {
            if app.status.connected {
                HStack(spacing: 6) {
                    PulseDot()
                    Text(app.status.upn ?? "Signed in").font(Theme.mono(11.5)).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Theme.success.opacity(0.08), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.success.opacity(0.35), lineWidth: 0.6))
                .help("Signed in to Exchange Online as \(app.status.upn ?? "")\(app.status.tenantId.map { " · tenant \($0)" } ?? "")")
                Button("Sign out") { Task { await app.signOut() } }.buttonStyle(.neon(.secondary, compact: true))
            } else if app.signingIn {
                ProgressView().controlSize(.small)
                Text("Finish signing in in your browser…").font(.callout).foregroundStyle(Theme.dim)
                Button("Cancel") { app.cancelSignIn() }.buttonStyle(.neon(.secondary, compact: true))
            } else {
                NeonTextField(placeholder: "admin@company.com (optional)", text: $upn, mono: true) { signIn() }
                    .frame(width: 250)
                Button("Sign in") { signIn() }
                    .buttonStyle(.neon(.primary, compact: true))
                    .disabled(app.engine != .ready)
            }
        }
    }

    private func signIn() {
        let u = upn.trimmingCharacters(in: .whitespaces)
        Task { await app.signIn(upn: u) }
    }
}

struct ToastView: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        if let t = app.toast {
            let c = t.isError ? Theme.danger : Theme.primary
            HStack(spacing: 10) {
                Image(systemName: t.isError ? "exclamationmark.octagon.fill" : "checkmark.seal.fill").foregroundStyle(c)
                Text(t.text).foregroundStyle(Theme.text).lineLimit(3)
                if let label = t.actionLabel, let action = t.action {
                    Button(label) { action(); app.toast = nil }.buttonStyle(.neonGhost)
                }
                Button { app.toast = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .glassSurface(radius: 14, lifted: true)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.opacity(0.45)))
            .padding(.bottom, 84)
            .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.92)))
            .id(t.id)
        }
    }
}

// MARK: Home

struct HomeView: View {
    @EnvironmentObject var app: AppState
    @State private var recent: [HistoryItem] = []
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                hero.appear()
                jumpBar.appear(delay: 0.06)
                SignInBanner()

                if !query.isEmpty {
                    searchResults
                } else {
                    if !app.pinnedOps.isEmpty {
                        section("Quick access", "pin.fill") {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 14)], spacing: 14) {
                                ForEach(Array(app.pinnedOps.enumerated()), id: \.element.id) { i, op in
                                    QuickTile(op: op).appear(delay: 0.1 + 0.05 * Double(i))
                                }
                            }
                        }
                    }

                    section("Task areas", "square.grid.2x2") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 16)], alignment: .leading, spacing: 16) {
                            ForEach(Array(app.categories().enumerated()), id: \.element.0) { i, entry in
                                CategoryCard(category: entry.0, ops: entry.1).appear(delay: 0.16 + 0.045 * Double(i))
                            }
                        }
                    }

                    Card(title: "Recent activity") {
                        if recent.isEmpty {
                            Text("Nothing yet. Runs you do will appear here.").foregroundStyle(Theme.dim)
                        } else {
                            HistoryList(items: Array(recent.prefix(6))) { _ in app.selection = .activity }
                        }
                    }

                    Card(title: "How this app keeps changes safe") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), alignment: .top)], alignment: .leading, spacing: 16) {
                            safety("desktopcomputer", "Runs only on this Mac", "A native app with no web server or network port. The window talks to its engine over a private channel.")
                            safety("person.badge.shield.checkmark", "Microsoft sign-in", "Modern authentication with MFA and Conditional Access. No passwords are stored.")
                            safety("eye", "Preview first", "Every change can be previewed. Removals and deletions need typed confirmation.")
                            safety("list.bullet.rectangle", "Audited", "Each run is logged locally with who ran it, and Exchange records it in the Microsoft 365 audit log.")
                            safety("timer", "Auto sign-out", "Signs out after \(app.status.idleMinutes) idle minutes and when the app quits.")
                            safety("checkmark.seal", "Tamper check", "The app refuses to start if its signed engine scripts have been changed.")
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 1160, alignment: .leading)
            .frame(maxWidth: .infinity)
            .animation(Theme.spring(0.4, 0.86), value: query.isEmpty)
        }
        .navigationTitle("Exchange Admin")
        .task(id: app.historyVersion) { recent = await loadHistory(app) }
        .background {
            // ⌘K jumps to the task search
            Button("") { searchFocused = true }.keyboardShortcut("k", modifiers: .command).opacity(0).frame(width: 0, height: 0)
        }
    }

    private var hero: some View {
        PageHero(symbol: "envelope.badge.shield.half.filled", hue: Theme.primary, title: greeting,
                 subtitle: "\(app.ops.count) Exchange Online admin tasks. Pick one, preview exactly what will change, then apply.") {
            connectionPill
        } trailing: {
            HStack(spacing: 10) {
                stat(app.ops.count - app.advancedCount, "Everyday", Theme.primary)
                stat(app.advancedCount, "Advanced", Theme.secondary)
                stat(recent.count, "Recent runs", Theme.success)
            }
        }
    }

    private var connectionPill: some View {
        let on = app.status.connected
        return HStack(spacing: 6) {
            PulseDot(color: on ? Theme.success : Theme.warning)
            Text(on ? "Connected" : "Not signed in").font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(on ? Theme.success : Theme.warning)
        .padding(.leading, 4).padding(.trailing, 10).padding(.vertical, 3)
        .background((on ? Theme.success : Theme.warning).opacity(0.1), in: Capsule())
    }

    private func stat(_ n: Int, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            CountUpText(value: n).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(color)
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.dim)
        }
        .frame(minWidth: 84, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glassSurface(radius: 12)
    }

    private var jumpBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(searchFocused ? Theme.primary : Theme.faint)
            TextField("Jump to a task: try \"trace\", \"forward\" or \"owner\"", text: $query)
                .textFieldStyle(.plain).font(.system(size: 15))
                .focused($searchFocused)
                .onSubmit { if let first = matches.first { app.selection = .op(first.id) } }
            if query.isEmpty {
                Text("⌘K").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(Theme.faint)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line))
            } else {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .glassSurface(radius: 14, lifted: searchFocused)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.primary.opacity(searchFocused ? 0.55 : 0), lineWidth: 1.2))
        .animation(Theme.spring(0.3, 0.8), value: searchFocused)
    }

    private var matches: [OperationDef] { app.categories(filter: query).flatMap(\.1) }

    @ViewBuilder private var searchResults: some View {
        let found = matches
        section(found.isEmpty ? "No tasks match" : "\(found.count) matching task\(found.count == 1 ? "" : "s") · Return opens the first", "sparkle.magnifyingglass") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 14) {
                ForEach(Array(found.enumerated()), id: \.element.id) { i, op in
                    QuickTile(op: op, showSummary: true).appear(delay: 0.03 * Double(min(i, 10)))
                }
            }
        }
        .transition(.opacity.combined(with: .offset(y: 8)))
    }

    private func section<C: View>(_ title: String, _ icon: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.dim)
            content()
        }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }

    private func safety(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            SidebarIcon(symbol: icon, color: Theme.success)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Text(text).font(.callout).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A task tile on the home screen (Quick access and search results). Lifts on hover.
struct QuickTile: View {
    @EnvironmentObject var app: AppState
    let op: OperationDef
    var showSummary = false
    @State private var hover = false

    var body: some View {
        let hue = Theme.hue(op.category)
        Button { app.selection = .op(op.id) } label: {
            HStack(alignment: showSummary ? .top : .center, spacing: 12) {
                IconTile(symbol: Icons.symbol(op.icon), size: 40, danger: op.destructive, color: hue)
                    .rotationEffect(.degrees(hover ? -6 : 0))
                    .scaleEffect(hover ? 1.06 : 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(op.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(op.category).font(.system(size: 11, weight: .medium)).foregroundStyle(hue).lineLimit(1)
                    if showSummary {
                        Text(op.summary).font(.caption).foregroundStyle(Theme.dim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(hue).opacity(hover ? 1 : 0).offset(x: hover ? 0 : -8)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(radius: 14, lifted: hover)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(hue.opacity(hover ? 0.5 : 0), lineWidth: 1.2))
            .offset(y: hover ? -3 : 0)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 && Theme.hoverEffects }
        .animation(Theme.spring(0.32, 0.7), value: hover)
        .contextMenu { Button(app.isPinned(op.id) ? "Unpin from Quick access" : "Pin to Quick access") { app.togglePin(op.id) } }
    }
}

/// One task area on the home screen: what it's for, its tasks, and a link to the guide.
struct CategoryCard: View {
    @EnvironmentObject var app: AppState
    let category: String
    let ops: [OperationDef]

    var body: some View {
        let guide = Guides.categories[category]
        let hue = Theme.hue(category)
        let common = ops.filter { !$0.advanced }
        let advanced = ops.filter(\.advanced)
        Card {
            HStack(spacing: 12) {
                IconTile(symbol: Icons.category(category), size: 42, color: hue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(category).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(Theme.text)
                    if let g = guide { Text(g.tagline).font(.caption).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true) }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(common + (app.showAdvanced ? advanced : [])) { op in CategoryTaskRow(op: op, hue: hue) }
            }
            HStack {
                Button { app.selection = .category(category) } label: { Label("Guide", systemImage: "book") }
                    .buttonStyle(.neon(.secondary, compact: true))
                if !advanced.isEmpty && !app.showAdvanced {
                    Button("+\(advanced.count) advanced") { withAnimation(Theme.spring()) { app.showAdvanced = true } }
                        .buttonStyle(.neonGhost)
                }
            }
        }
        .overlay(alignment: .top) {
            Capsule().fill(LinearGradient(colors: [hue.opacity(0), hue, hue.opacity(0)], startPoint: .leading, endPoint: .trailing))
                .frame(height: 2).padding(.horizontal, 40)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct CategoryTaskRow: View {
    @EnvironmentObject var app: AppState
    let op: OperationDef
    let hue: Color
    @State private var hover = false

    var body: some View {
        Button { app.selection = .op(op.id) } label: {
            HStack(spacing: 9) {
                Image(systemName: Icons.symbol(op.icon)).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(op.destructive ? Theme.danger : hue).frame(width: 18)
                Text(op.title).font(.system(size: 13)).foregroundStyle(Theme.text)
                if app.isLocked(op) { ProTag() } else if op.advanced { Badge(text: "Advanced", color: Theme.secondary) }
                Spacer(minLength: 4)
                if app.isPinned(op.id) { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(hue.opacity(0.7)) }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.faint).opacity(hover ? 1 : 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(hue.opacity(hover ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .offset(x: hover ? 2 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 && Theme.hoverEffects }
        .animation(Theme.spring(0.25, 0.8), value: hover)
    }
}

@MainActor
func loadHistory(_ app: AppState) async -> [HistoryItem] {
    guard let data = try? await app.backend.request("history") else { return [] }
    return data.list.map(HistoryItem.init)
}

struct HistoryList: View {
    let items: [HistoryItem]
    var selected: String? = nil
    let onPick: (HistoryItem) -> Void
    @State private var hover: String?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { it in
                Button { onPick(it) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Text(it.time?.formatted(date: .abbreviated, time: .shortened) ?? "")
                            .font(Theme.mono(11.5)).foregroundStyle(Theme.dim)
                            .frame(width: 170, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(it.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                            if !it.category.isEmpty { Text(it.category).font(.caption).foregroundStyle(Theme.faint) }
                        }
                        .frame(width: 220, alignment: .leading)
                        Badge(text: it.mode, color: it.mode == "Apply" ? Theme.warning : it.mode == "Preview" ? Theme.secondary : Theme.dim)
                            .frame(width: 80, alignment: .leading)
                        Text(it.admin).font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(1).frame(width: 220, alignment: .leading)
                        FlowLayout(spacing: 4) { ForEach(it.counts, id: \.0) { StatusChip(status: $0.0, count: $0.1) } }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8).padding(.horizontal, 8)
                    .contentShape(Rectangle())
                    .background(selected == it.id ? Theme.primary.opacity(0.12) : hover == it.id ? Theme.text.opacity(0.03) : .clear,
                                in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 ? it.id : (hover == it.id ? nil : hover) }
                Divider().overlay(Theme.line)
            }
        }
    }
}

// MARK: Activity

struct ActivityView: View {
    @EnvironmentObject var app: AppState
    @State private var items: [HistoryItem] = []
    @State private var loaded = false
    @State private var selected: String?
    @State private var detail: RunModel?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageHero(symbol: "waveform.path.ecg", hue: Theme.secondary, crumb: "Audit trail", title: "Activity",
                             subtitle: "Every preview and change made from this app on this Mac, newest first. Click a row to see its results. Exchange also records changes in the Microsoft 365 unified audit log.") {
                        EmptyView()
                    } trailing: {
                        Button { app.revealReports() } label: { Label("Reports folder", systemImage: "folder") }.buttonStyle(.neon)
                    }
                    .appear()
                    Card {
                        if !loaded { NeonProgress(value: nil) }
                        else if items.isEmpty { Text("No activity yet.").foregroundStyle(Theme.dim) }
                        else { HistoryList(items: items, selected: selected) { it in Task { await open(it) } } }
                    }
                    .appear(delay: 0.05)
                    if let detail { ResultsView(run: detail).id(detail.id).transition(.opacity) }
                }
                .padding(28)
                .frame(maxWidth: 1140, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: detail?.id) { id in if let id { withAnimation { proxy.scrollTo(id, anchor: .top) } } }
        }
        .navigationTitle("Activity")
        .task(id: app.historyVersion) {
            items = await loadHistory(app)
            loaded = true
        }
    }

    private func open(_ it: HistoryItem) async {
        selected = it.id
        do {
            let full = try await app.backend.request("history", ["id": .string(it.id)])
            let when = it.time?.formatted(date: .abbreviated, time: .shortened) ?? ""
            withAnimation {
                detail = RunModel(op: app.byId[it.op], mode: it.mode, title: "\(it.title) · \(it.mode) · \(when)", live: false, rows: full["results"].list)
            }
        } catch {
            app.show(error.localizedDescription, error: true)
        }
    }
}
