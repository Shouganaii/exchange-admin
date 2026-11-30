// One admin task: who/where input (pick lists, a workbook, or rows sent from
// another task's results), the task's options, Preview / Apply with
// confirmation, and the live results.
import SwiftUI

enum PairMode: String, CaseIterable, Identifiable {
    case combine = "Pick lists"
    case workbook = "From workbook"
    case rows = "Sent rows"
    var id: String { rawValue }
}

@MainActor
final class OpModel: ObservableObject {
    let op: OperationDef
    @Published var mode: PairMode = .combine
    @Published var users: [String] = []
    @Published var targets: [String] = []
    @Published var workbookPairs: [JSON] = []
    @Published var sentRows: [JSON] = []
    @Published var values: [String: JSON] = [:]
    @Published var run: RunModel?
    @Published var confirming = false
    @Published var confirmText = ""

    var lastPreviewKey: Data?
    var lastPreviewCounts: [String: Int] = [:]

    init(op: OperationDef) {
        self.op = op
        for f in op.fields {
            switch f.type {
            case "list", "checks": values[f.name] = .array(f.defaultValue.list.map { .string($0.text) })
            case "toggle": values[f.name] = .bool(f.defaultValue.bool == true)
            case "select": values[f.name] = .string(f.defaultValue.string ?? f.options.first ?? "")
            default: values[f.name] = .string(f.defaultValue.string ?? "")
            }
        }
    }

    var options: [String: JSON] { values }
    var isDestructive: Bool { op.isDestructive(values) }

    var pairs: [JSON] {
        guard op.isPairs else { return [] }
        switch mode {
        case .combine:
            return users.flatMap { u in targets.map { t in JSON.object(["user": .string(u), "target": .string(t)]) } }
        case .workbook: return workbookPairs
        case .rows: return sentRows
        }
    }

    /// Identifies "these exact changes" so Apply can tell whether they were previewed.
    var requestKey: Data? {
        try? JSON.object(["options": .object(values), "pairs": .array(pairs)]).encoded(sorted: true)
    }

    // Bindings for the field controls
    func text(_ name: String) -> Binding<String> {
        Binding(get: { self.values[name]?.string ?? "" }, set: { self.values[name] = .string($0) })
    }
    func list(_ name: String) -> Binding<[String]> {
        Binding(get: { (self.values[name] ?? .null).list.compactMap(\.string) }, set: { self.values[name] = .array($0.map(JSON.string)) })
    }
    func flag(_ name: String) -> Binding<Bool> {
        Binding(get: { self.values[name]?.bool ?? false }, set: { self.values[name] = .bool($0) })
    }
    func check(_ name: String, _ option: String) -> Binding<Bool> {
        Binding(get: { self.list(name).wrappedValue.contains(option) }, set: { on in
            var l = self.list(name).wrappedValue.filter { $0 != option }
            if on { l.append(option) }
            self.list(name).wrappedValue = l
        })
    }
}

struct OperationView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var model: OpModel
    @State private var showAbout = false
    @State private var confirmClear = false
    @State private var clearing = false
    @State private var importModel: ImportModel?
    @State private var dropTargeted = false
    @State private var workbookLoaded = false
    @State private var workbookDuplicates = 0
    private let op: OperationDef

    init(op: OperationDef) {
        self.op = op
        _model = StateObject(wrappedValue: OpModel(op: op))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header.appear()
                    if app.isLocked(op) {
                        ProLockCard(op: op).appear(delay: 0.05)
                    } else {
                    SignInBanner()
                    if op.isPairs { pairsCard.appear(delay: 0.05) }
                    if !op.fields.isEmpty {
                        Card(title: op.isPairs ? "Options" : "Details") {
                            ForEach(op.fields) { f in FieldView(field: f, model: model) }
                        }
                        .appear(delay: 0.1)
                    }
                    if let run = model.run {
                        ResultsView(run: run, onApply: { start(dryRun: false) })
                            .id("results")
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    }
                }
                .padding(28)
                .frame(maxWidth: 1040, alignment: .leading)
                .frame(maxWidth: .infinity)
                .animation(.easeOut(duration: 0.3), value: model.run?.id)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { if !app.isLocked(op) { actionBar } }
            .onChange(of: model.run?.id) { _ in withAnimation { proxy.scrollTo("results", anchor: .top) } }
            .onChange(of: model.mode) { m in
                // Switching to the workbook reads it straight away
                if m == .workbook { Task { await loadWorkbook(quiet: true) } }
            }
        }
        .navigationTitle(op.title)
        .sheet(isPresented: $model.confirming) { ConfirmSheet(model: model, onConfirm: { Task { await execute(dryRun: false) } }) }
        .onAppear {
            #if XA_TESTING
            TestDriver.model = model
            TestDriver.execute = { dry in start(dryRun: dry) }
            TestDriver.confirm = { model.confirming = false; Task { await execute(dryRun: false) } }
            TestDriver.importFile = { path in
                let m = path.isEmpty ? ImportModel() : ImportModel(path: path)
                TestDriver.importModel = m
                importModel = m
            }
            TestDriver.toggleAbout = { showAbout.toggle() }
            #endif
            if let rows = app.pendingRows, op.isPairs {
                model.sentRows = rows.map { JSON.object(["user": .string($0[0]), "target": .string($0[1])]) }
                model.mode = .rows
                app.pendingRows = nil
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHero(symbol: Icons.symbol(op.icon), hue: Theme.hue(op.category), crumb: op.category,
                     crumbAction: { app.selection = .category(op.category) },
                     title: op.title, subtitle: op.summary, danger: op.destructive) {
                if op.readOnly { Badge(text: "Read-only", color: Theme.success) }
                if op.isPairs { Badge(text: "Bulk", color: Theme.primary) }
                if op.destructive { Badge(text: "Removes access", color: Theme.danger) }
                if op.advanced { Badge(text: "Advanced", color: Theme.secondary) }
                if op.pro { Badge(text: "Pro", color: Theme.pro) }
            } trailing: {
                PinButton(opId: op.id)
            }

            HStack(spacing: 12) {
                if let run = model.run { RunSteps(op: op, run: run) } else { StepTracker(steps: OperationView.steps(op), current: 0, hue: Theme.hue(op.category)) }
                Spacer()
                Button {
                    withAnimation(Theme.spring(0.4, 0.85)) { showAbout.toggle() }
                } label: {
                    Label(showAbout ? "Hide details" : (op.guide != nil ? "How this tool works" : "About this task"), systemImage: showAbout ? "chevron.up" : "info.circle")
                }
                .buttonStyle(.neonGhost)
            }
            .padding(.horizontal, 4)

            if showAbout {
                VStack(alignment: .leading, spacing: 12) {
                    if let guide = op.guide {
                        TaskGuideView(guide: guide)
                        Divider().overlay(Theme.line)
                    } else if let g = Guides.categories[op.category] {
                        Text(g.overview).font(.callout).foregroundStyle(Theme.text.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                    }
                    TaskFacts(op: op)
                }
                .padding(18)
                .glassSurface()
                .transition(.opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
    }

    static func steps(_ op: OperationDef) -> [String] {
        op.readOnly ? ["Fill in details", "Run", "Review results"] : ["Fill in details", "Preview", "Apply"]
    }

    /// The action buttons, pinned to the bottom of the window on frosted glass.
    private var actionBar: some View {
        actions
            .padding(.horizontal, 28).padding(.vertical, 12)
            .frame(maxWidth: 1040, alignment: .leading)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial)
            .background(Theme.panel.opacity(0.5))
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
            .overlay(alignment: .top) { if app.running { NeonProgress(value: nil).frame(height: 2).offset(y: -1) } }
    }

    // MARK: Who and where

    private var pairsCard: some View {
        let users = op.users!, targets = op.targets!
        let modes = PairMode.allCases.filter {
            switch $0 {
            case .combine: return true
            case .workbook: return op.workbook != nil
            case .rows: return !model.sentRows.isEmpty
            }
        }
        return Card(title: "Who and where", subtitle: "Every person in the left list is paired with every target on the right.") {
            if modes.count > 1 {
                Picker("", selection: $model.mode) {
                    ForEach(modes) { m in Text(m == .rows ? "Sent rows (\(model.sentRows.count))" : m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }

            Group {
                switch model.mode {
                case .combine:
                    HStack(alignment: .top, spacing: 16) {
                        party(users, values: $model.users)
                        party(targets, values: $model.targets)
                    }
                case .workbook:
                    workbookPane
                case .rows:
                    rowsPane
                }
            }
            .transition(.opacity)
            .animation(.easeOut(duration: 0.2), value: model.mode)

            let n = model.pairs.count
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill").foregroundStyle(n > 0 ? Theme.primary : Theme.faint)
                if model.mode == .combine {
                    Text("\(model.users.count)").foregroundStyle(Theme.text).numericTransition()
                    Text("\(users.label.lowercased()) ×").foregroundStyle(Theme.dim)
                    Text("\(model.targets.count)").foregroundStyle(Theme.text).numericTransition()
                    Text("\(targets.label.lowercased()) =").foregroundStyle(Theme.dim)
                }
                Text("\(n)").foregroundStyle(n > app.status.maxPairs ? Theme.danger : Theme.primary).numericTransition()
                Text("change(s)").foregroundStyle(Theme.dim)
            }
            .font(Theme.mono(12.5, .semibold))
            .animation(.easeOut(duration: 0.2), value: n)
        }
    }

    private func party(_ p: PartyDef, values: Binding<[String]>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(p.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
            ListInput(values: values, lookup: p.lookup, emails: p.email, placeholder: p.email ? "Type, paste emails, or pick from the directory…" : "Type or paste \(p.label.lowercased())…")
            if let help = p.help { Text(help).font(.caption).foregroundStyle(Theme.dim) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rowsPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Exact pairs sent from another task's results. Remove any you don't want, then preview.")
                    .font(.callout).foregroundStyle(Theme.dim)
                Spacer()
                Button("Discard rows") { model.sentRows = []; model.mode = .combine }.buttonStyle(.neon(.secondary, compact: true))
            }
            pairTable(model.sentRows, removable: true)
        }
    }

    private func pairTable(_ rows: [JSON], removable: Bool, limit: Int = 500) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(op.users?.label ?? "Who").frame(maxWidth: .infinity, alignment: .leading)
                Text(op.targets?.label ?? "Target").frame(maxWidth: .infinity, alignment: .leading)
                if op.workbook == "calendar" && model.mode == .workbook { Text("Access").frame(width: 140, alignment: .leading) }
                if removable { Spacer().frame(width: 24) }
            }
            .font(Theme.labelFont(10.5)).foregroundStyle(Theme.dim)
            .padding(.horizontal, 12).frame(height: 28)
            Divider().overlay(Theme.line)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.prefix(limit).enumerated()), id: \.offset) { i, p in
                        HStack(spacing: 0) {
                            Text(p["user"].text).font(Theme.mono(12)).foregroundStyle(Theme.text).frame(maxWidth: .infinity, alignment: .leading)
                            Text(p["target"].text).font(Theme.mono(12)).foregroundStyle(Theme.text).frame(maxWidth: .infinity, alignment: .leading)
                            if op.workbook == "calendar" && model.mode == .workbook { Text(p["rights"].text).foregroundStyle(Theme.dim).frame(width: 140, alignment: .leading) }
                            if removable {
                                Button { model.sentRows.remove(at: i) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                                    .buttonStyle(.plain).foregroundStyle(Theme.faint).frame(width: 24)
                            }
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(i % 2 == 1 ? Theme.text.opacity(0.02) : .clear)
                    }
                }
            }
            .frame(height: min(CGFloat(min(rows.count, limit)) * 30, 300))
            if rows.count > limit {
                Text("…and \(rows.count - limit) more").font(.caption).foregroundStyle(Theme.dim).padding(8)
            }
        }
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line))
    }

    private var workbookFile: String { op.workbook == "distro" ? "users_distro.xlsx" : "users_calendar.xlsx" }

    private var workbookPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if op.workbook == "distro" {
                    Button { app.requirePro { importModel = ImportModel() } } label: {
                        Label("Import people…", systemImage: app.hasPro ? "square.and.arrow.down.on.square" : "lock.fill")
                    }
                        .buttonStyle(.neonPrimary)
                        .help("Bring in people from any spreadsheet, CSV or rows copied from Excel; the columns are matched for you")
                        .disabled(app.status.readOnlyMode)
                }
                Button { Task { await loadWorkbook() } } label: { Label("Reload", systemImage: "arrow.clockwise") }
                    .buttonStyle(.neon(.secondary))
                    .help("Read the workbook again, e.g. after editing it in Excel")
                Button {
                    Task {
                        do { _ = try await app.backend.request("open", ["what": .string(op.workbook ?? "")]) }
                        catch { app.show(error.localizedDescription, error: true) }
                    }
                } label: { Label("Open in Excel", systemImage: "tablecells") }
                    .buttonStyle(.neon(.secondary))
                Spacer()
                Button { confirmClear = true } label: {
                    if clearing { ProgressView().controlSize(.small) } else { Label("Clear workbook…", systemImage: "eraser") }
                }
                .buttonStyle(.neon(.secondary))
                .disabled(clearing || app.status.readOnlyMode)
                .help("Empties the rows in \(workbookFile) so it's ready for the next batch. A backup is saved first.")
            }
            HStack(spacing: 6) {
                Image(systemName: "doc.text").foregroundStyle(Theme.primary)
                Text(workbookFile).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.text)
                Text(workbookLoaded ? "· \(model.workbookPairs.count) change(s) loaded" : "· loading…").font(.caption).foregroundStyle(Theme.dim)
                if workbookDuplicates > 0 {
                    Text("· \(workbookDuplicates) duplicate row(s) ignored").font(.caption).foregroundStyle(Theme.warning)
                        .help("The same person and group appear on more than one row. Import with Replace everything to tidy the workbook.")
                }
                Spacer()
                Text("Edited it in Excel? Save there, then Reload.").font(.caption).foregroundStyle(Theme.faint)
            }
            if op.workbook == "distro" {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc").foregroundStyle(dropTargeted ? Theme.primary : Theme.faint)
                    Text(dropTargeted ? "Drop to import" : "Drop a spreadsheet or CSV here to import people. Any column layout works." + (app.hasPro ? "" : " (Pro)"))
                        .font(.caption).foregroundStyle(dropTargeted ? Theme.primary : Theme.dim)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(dropTargeted ? Theme.primary.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: Theme.radius * 0.75))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius * 0.75).strokeBorder(dropTargeted ? Theme.primary : Theme.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                .animation(.easeOut(duration: Theme.duration(0.15)), value: dropTargeted)
            }
            if !model.workbookPairs.isEmpty {
                pairTable(model.workbookPairs, removable: false, limit: 200)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: op.workbook == "distro" ? $dropTargeted : .constant(false)) { providers in
            guard op.workbook == "distro", let provider = providers.first else { return false }
            guard app.hasPro else { app.showUpgrade = true; return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { importModel = ImportModel(path: url.path) }
            }
            return true
        }
        .sheet(item: $importModel) { m in
            ImportSheet(model: m) { previewNow in
                Task {
                    await loadWorkbook(quiet: true)
                    if previewNow && !model.workbookPairs.isEmpty { start(dryRun: true) }
                }
            }
        }
        .alert("Clear \(workbookFile)?", isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) { }
            Button("Clear rows", role: .destructive) { Task { await clearWorkbook() } }
        } message: {
            Text("Every row on the Users sheet is removed; the layout, dropdowns and help panel stay. A backup copy is saved in the workbook's Backups folder first. Close the workbook in Excel before continuing.")
        }
    }

    private func loadWorkbook(quiet: Bool = false) async {
        do {
            let data = try await app.backend.request("workbook", ["source": .string(op.workbook ?? "")])
            withAnimation { model.workbookPairs = data["pairs"].list }
            workbookDuplicates = data["duplicates"].int ?? 0
            workbookLoaded = true
            if !quiet { app.show("Loaded \(model.workbookPairs.count) change(s) from \(workbookFile)") }
        } catch {
            app.show(error.localizedDescription, error: true)
        }
    }

    private func clearWorkbook() async {
        clearing = true
        defer { clearing = false }
        do {
            let res = try await app.backend.request("clear-workbook", ["source": .string(op.workbook ?? "")])
            withAnimation { model.workbookPairs = [] }
            app.historyVersion += 1
            let backup = res["backup"].string ?? ""
            app.show("Cleared \(res["cleared"].int ?? 0) row(s) from \(workbookFile). Backup saved.", actionLabel: backup.isEmpty ? nil : "Show backup") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: backup)])
            }
        } catch {
            app.show(error.localizedDescription, error: true)
        }
    }

    // MARK: Actions

    private var actions: some View {
        let danger = model.isDestructive
        let blocked = app.running || !app.status.connected
        let policyBlocked = app.status.readOnlyMode && !op.readOnly
        return HStack(spacing: 10) {
            if !op.readOnly {
                Button { start(dryRun: true) } label: { Label("Preview changes", systemImage: "eye") }
                    .buttonStyle(.neon(.secondary))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(blocked)
            }
            Button { start(dryRun: false) } label: {
                if op.readOnly { Label("Run", systemImage: "play.fill") }
                else { Label(danger ? "Apply removals…" : "Apply changes…", systemImage: danger ? "trash" : "checkmark.shield") }
            }
            .buttonStyle(danger ? .neonDanger : .neonPrimary)
            .keyboardShortcut(op.readOnly ? KeyboardShortcut(.return, modifiers: .command) : nil)
            .disabled(blocked || policyBlocked)

            if app.running { ProgressView().controlSize(.small).padding(.leading, 4) }
            Text(!app.status.connected ? "Sign in to run tasks."
                 : app.running ? "Working…"
                 : policyBlocked ? "Read-only mode is on (settings.json): you can preview, but not apply."
                 : op.readOnly ? "Read-only: nothing is changed."
                 : "Preview (⌘↩) shows exactly what will change. Nothing changes until you apply.")
                .font(.callout).foregroundStyle(Theme.dim)
        }
    }

    private func start(dryRun: Bool) {
        guard app.status.connected else { app.show("Sign in to Exchange Online first.", error: true); return }
        for f in op.fields where f.required {
            let v = model.values[f.name] ?? .null
            let empty = v.list.isEmpty || (v.string?.trimmingCharacters(in: .whitespaces).isEmpty ?? false)
            if empty { app.show("“\(f.label)” is required.", error: true); return }
        }
        if op.isPairs {
            let n = model.pairs.count
            if n == 0 { app.show("Add at least one \(op.users!.label.lowercased()) and one \(op.targets!.label.lowercased()).", error: true); return }
            if n > app.status.maxPairs { app.show("That's \(n) changes; the limit per run is \(app.status.maxPairs). Split it into smaller batches.", error: true); return }
        }
        if !dryRun && !op.readOnly {
            model.confirmText = ""
            model.confirming = true
            return
        }
        Task { await execute(dryRun: dryRun) }
    }

    private func execute(dryRun: Bool) async {
        let isPreview = dryRun && !op.readOnly
        let key = model.requestKey
        var payload: [String: JSON] = ["op": .string(op.id), "dryRun": .bool(isPreview), "options": .object(model.options)]
        if op.isPairs { payload["pairs"] = .array(model.pairs) }

        let run = RunModel(op: op, mode: isPreview ? "Preview" : op.readOnly ? "Run" : "Apply", title: op.title, live: true)
        model.run = run
        app.running = true
        defer {
            app.running = false
            app.historyVersion += 1
        }
        do {
            _ = try await app.backend.request("run", .object(payload)) { event in run.handle(event) }
            if isPreview && run.ok { model.lastPreviewKey = key; model.lastPreviewCounts = run.counts }
        } catch {
            run.fail(error.localizedDescription)
        }
        await app.refreshStatus()
    }
}

// MARK: Field controls

struct FieldView: View {
    let field: FieldDef
    @ObservedObject var model: OpModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if field.type != "toggle" {
                HStack(spacing: 3) {
                    Text(field.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    if field.required { Text("*").foregroundStyle(Theme.warning) }
                }
            }
            control
            if let help = field.help { Text(help).font(.caption).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true) }
        }
    }

    @ViewBuilder private var control: some View {
        switch field.type {
        case "list":
            ListInput(values: model.list(field.name), lookup: field.lookup, emails: field.lookup == "people")
        case "textarea":
            TextEditor(text: model.text(field.name))
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 90)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line))
        case "select":
            Picker("", selection: model.text(field.name)) {
                ForEach(field.options, id: \.self) { Text(pretty($0)).tag($0) }
            }
            .labelsHidden().fixedSize()
        case "checks":
            FlowLayout(spacing: 8) {
                ForEach(field.options, id: \.self) { o in CheckPill(label: pretty(o), isOn: model.check(field.name, o)) }
            }
        case "toggle":
            Toggle(isOn: model.flag(field.name)) { Text(field.label).foregroundStyle(Theme.text) }
                .toggleStyle(.switch).tint(Theme.primary)
        case "datetime":
            DateTimeField(value: model.text(field.name))
        default:
            if field.lookup != nil {
                SuggestField(placeholder: field.type == "email" ? "name@company.com" : "", text: model.text(field.name), lookup: field.lookup)
                    .frame(maxWidth: 440)
            } else {
                NeonTextField(placeholder: field.type == "email" ? "name@company.com" : "", text: model.text(field.name))
                    .frame(maxWidth: 440)
            }
        }
    }
}

/// A toggleable chip for multi-choice options.
struct CheckPill: View {
    let label: String
    @Binding var isOn: Bool
    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() } } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square").foregroundStyle(isOn ? Theme.primary : Theme.faint)
                Text(label).foregroundStyle(isOn ? Theme.text : Theme.dim)
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(isOn ? Theme.primary.opacity(0.12) : Theme.field, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isOn ? Theme.primary.opacity(0.6) : Theme.line))
            .glowShadow(color: Theme.primary.opacity(isOn ? 0.25 : 0), radius: 6)
        }
        .buttonStyle(.plain)
    }
}

/// Optional date and time, sent as "yyyy-MM-ddTHH:mm" (empty when not set).
struct DateTimeField: View {
    @Binding var value: String
    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f
    }()

    var body: some View {
        HStack {
            Toggle(isOn: Binding(get: { !value.isEmpty }, set: { on in
                value = on ? DateTimeField.format.string(from: Date()) : ""
            })) { Text("Set").foregroundStyle(Theme.text) }
                .toggleStyle(.switch).tint(Theme.primary)
            if !value.isEmpty {
                DatePicker("", selection: Binding(get: { DateTimeField.format.date(from: value) ?? Date() },
                                                  set: { value = DateTimeField.format.string(from: $0) }))
                    .labelsHidden()
            }
        }
    }
}

// MARK: Confirmation

struct ConfirmSheet: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: OpModel
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let danger = model.isDestructive
        let previewed = model.lastPreviewKey != nil && model.lastPreviewKey == model.requestKey
        let n = model.op.isPairs ? model.pairs.count : nil
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                IconTile(symbol: danger ? "exclamationmark.triangle.fill" : "checkmark.shield", size: 40, danger: danger)
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow(text: "Live change", color: danger ? Theme.danger : Theme.primary)
                    Text(danger ? "Apply removals?" : "Apply changes?").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                }
            }
            Text("This makes live changes in Exchange Online as **\(app.status.upn ?? "you")**.").foregroundStyle(Theme.text)
            HStack(spacing: 6) {
                Text(model.op.title).fontWeight(.semibold).foregroundStyle(Theme.text)
                if let n { Text("· \(n) change(s)").font(Theme.mono(12)).foregroundStyle(Theme.primary) }
            }
            if previewed {
                FlowLayout {
                    ForEach(model.lastPreviewCounts.sorted { $0.value > $1.value }, id: \.key) { StatusChip(status: $0.key, count: $0.value) }
                }
            } else {
                Banner(kind: .warn, text: "You haven't previewed these exact changes. Preview first to see what will happen.")
            }
            if danger {
                Text("Type **CONFIRM** to continue.").foregroundStyle(Theme.text)
                NeonTextField(placeholder: "CONFIRM", text: $model.confirmText, mono: true) { if canApply { apply() } }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(.neon(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button(danger ? "Apply removals" : "Apply changes") { apply() }
                    .buttonStyle(danger ? .neonDanger : .neonPrimary)
                    .disabled(!canApply)
                    .keyboardShortcut(danger ? nil : .defaultAction)
            }
        }
        .padding(26)
        .frame(width: 480)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(danger ? Theme.dangerFill : Theme.primaryFill).frame(height: 2) }
    }

    private var canApply: Bool { !model.isDestructive || model.confirmText.trimmingCharacters(in: .whitespaces) == "CONFIRM" }

    private func apply() {
        dismiss()
        onConfirm()
    }
}

/// The step tracker while a run exists: follows the run as it starts and finishes.
private struct RunSteps: View {
    let op: OperationDef
    @ObservedObject var run: RunModel

    var body: some View {
        StepTracker(steps: OperationView.steps(op), current: current, hue: Theme.hue(op.category))
    }

    private var current: Int {
        if op.readOnly { return run.finished ? 2 : 1 }
        if run.mode == "Preview" { return run.finished && run.ok ? 2 : 1 }
        return run.finished ? 3 : 2
    }
}
