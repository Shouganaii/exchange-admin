// Import into users_distro.xlsx, as a short guided flow:
//   1. Add data        drop / choose a .xlsx or .csv file, or paste rows from Excel
//   2. Check columns   the engine's guesses for email, names and groups; change any
//   3. Choose groups   which group(s) people without one should go into
//   4. Review and save add new people or replace the workbook, with a preview
//   5. Done            preview the changes in the task straight away
import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum ImportStep: Int, CaseIterable {
    case source, columns, groups, review, done
    var title: String { ["Add data", "Check columns", "Choose groups", "Review and save", "Saved"][rawValue] }
}

@MainActor
final class ImportModel: ObservableObject, Identifiable {
    let id = UUID()
    @Published var step: ImportStep = .source
    @Published private(set) var source: [String: JSON]?
    @Published var pasteText = ""
    @Published var label = ""
    @Published var headers: [String] = []
    @Published var sample: [[String]] = []
    @Published var mapping: [String: Int] = [:]
    @Published var rows: [JSON] = []
    @Published var stats: [String: Int] = [:]
    @Published var invalidSamples: [String] = []
    @Published var workbook: JSON = .null
    @Published var defaultGroups: [String] = []
    @Published var replace = false
    @Published var loading = false
    @Published var error: String?
    @Published var saved: JSON?
    private var mappingTouched = false

    static let targets: [(key: String, label: String)] = [
        ("UserEmail", "Email address"), ("DisplayName", "Display name"), ("FirstName", "First name"), ("LastName", "Last name"),
        ("DistributionGroup1", "Group 1"), ("DistributionGroup2", "Group 2"), ("DistributionGroup3", "Group 3"),
    ]

    init() {}
    init(path: String) { source = ["path": .string(path)]; step = .columns }
    init(text: String) { pasteText = text; source = ["text": .string(text)]; step = .columns }

    func use(path: String) { source = ["path": .string(path)]; pasteText = ""; mappingTouched = false }
    func use(text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        source = t.isEmpty ? nil : ["text": .string(text)]
        mappingTouched = false
    }

    var hasData: Bool { source != nil && error == nil && !headers.isEmpty }
    var emailMapped: Bool { mapping["UserEmail", default: -1] >= 0 }
    var people: Int { stats["people"] ?? 0 }
    var toWrite: Int { stats["rows"] ?? 0 }
    var noGroup: Int { stats["noGroup"] ?? 0 }
    var workbookOpen: Bool { workbook["open"].bool ?? false }

    var request: JSON {
        var a = source ?? [:]
        if mappingTouched { a["mapping"] = .object(mapping.mapValues { .number(Double($0)) }) }
        a["defaultGroups"] = .array(defaultGroups.map(JSON.string))
        a["mode"] = .string(replace ? "replace" : "append")
        return .object(a)
    }

    func setMapping(_ key: String, _ column: Int) {
        mapping[key] = column
        mappingTouched = true
    }

    func refresh(_ app: AppState) async {
        guard source != nil else {
            headers = []; rows = []; stats = [:]; label = ""; error = nil
            return
        }
        loading = true
        defer { loading = false }
        do {
            let d = try await app.backend.request("import-preview", request)
            label = d["source"].string ?? ""
            headers = d["headers"].list.map(\.text)
            sample = d["sample"].list.map { $0.list.map(\.text) }
            mapping = (d["mapping"].object ?? [:]).mapValues { $0.int ?? -1 }
            rows = d["rows"].list
            stats = (d["stats"].object ?? [:]).mapValues { $0.int ?? 0 }
            invalidSamples = d["invalidSamples"].list.map(\.text)
            workbook = d["workbook"]
            error = nil
        } catch {
            self.error = error.localizedDescription
            headers = []
        }
    }

    /// First non-empty sample value in a column, shown next to the column picker.
    func example(_ column: Int) -> String? {
        sample.lazy.compactMap { column < $0.count && !$0[column].isEmpty ? $0[column] : nil }.first
    }
}

struct ImportSheet: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: ImportModel
    /// Called after saving; `true` asks the task to preview the changes right away.
    let onFinished: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var dropTargeted = false
    @State private var pasteTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Theme.line)
            ScrollView {
                Group {
                    switch model.step {
                    case .source: sourceStep
                    case .columns: columnsStep
                    case .groups: groupsStep
                    case .review: reviewStep
                    case .done: doneStep
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(model.step)
                .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .trailing)), removal: .opacity))
            }
            .frame(height: 440)
            Divider().overlay(Theme.line)
            footer
        }
        .frame(width: 780)
        .background(Theme.panel)
        .animation(.easeOut(duration: Theme.duration(0.22)), value: model.step)
        .task { if model.source != nil { await model.refresh(app) } }
    }

    // MARK: Header and footer

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(symbol: "square.and.arrow.down.on.square", size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Import people into users_distro.xlsx").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text)
                    Text(model.label.isEmpty ? "From a spreadsheet, a CSV file, or rows copied from Excel" : "\(model.label) · \(model.people) people found")
                        .font(.callout).foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer()
                if model.loading { ProgressView().controlSize(.small) }
            }
            HStack(spacing: 6) {
                ForEach(ImportStep.allCases.filter { $0 != .done }, id: \.self) { s in
                    stepChip(s)
                    if s != .review { Rectangle().fill(s.rawValue < model.step.rawValue ? Theme.primary : Theme.line).frame(height: 1).frame(maxWidth: 40) }
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
    }

    private func stepChip(_ s: ImportStep) -> some View {
        let done = s.rawValue < model.step.rawValue
        let current = s == model.step
        return HStack(spacing: 6) {
            ZStack {
                Circle().fill(done || current ? Theme.primary : Theme.field).frame(width: 20, height: 20)
                    .overlay(Circle().strokeBorder(done || current ? .clear : Theme.line))
                if done { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.onPrimary) }
                else { Text("\(s.rawValue + 1)").font(.system(size: 10.5, weight: .bold)).foregroundStyle(current ? Theme.onPrimary : Theme.dim) }
            }
            Text(s.title).font(.system(size: 12, weight: current ? .semibold : .regular)).foregroundStyle(current ? Theme.text : Theme.dim)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.step != .done {
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.neon(.secondary)).keyboardShortcut(.cancelAction)
            }
            Spacer()
            if let hint = footerHint { Text(hint).font(.caption).foregroundStyle(Theme.dim) }
            switch model.step {
            case .source:
                Button("Next") { go(.columns) }.buttonStyle(.neonPrimary).disabled(!model.hasData).keyboardShortcut(.defaultAction)
            case .columns:
                Button("Back") { go(.source) }.buttonStyle(.neon(.secondary))
                Button("Next") { go(.groups) }.buttonStyle(.neonPrimary).disabled(!model.emailMapped || model.loading).keyboardShortcut(.defaultAction)
            case .groups:
                Button("Back") { go(.columns) }.buttonStyle(.neon(.secondary))
                Button("Next") { go(.review) }.buttonStyle(.neonPrimary).disabled(model.loading).keyboardShortcut(.defaultAction)
            case .review:
                Button("Back") { go(.groups) }.buttonStyle(.neon(.secondary))
                Button { Task { await save() } } label: {
                    if saving { ProgressView().controlSize(.small) } else { Text("Save \(model.toWrite) \(model.toWrite == 1 ? "person" : "people")") }
                }
                .buttonStyle(.neonPrimary)
                .disabled(saving || model.loading || model.toWrite == 0 || model.workbookOpen || app.status.readOnlyMode)
                .keyboardShortcut(.defaultAction)
            case .done:
                Button("Open in Excel") {
                    Task { _ = try? await app.backend.request("open", ["what": "distro"]) }
                }.buttonStyle(.neon(.secondary))
                Button("Done") { dismiss(); onFinished(false) }.buttonStyle(.neon(.secondary))
                Button { dismiss(); onFinished(true) } label: { Label("Preview changes", systemImage: "eye") }
                    .buttonStyle(.neonPrimary).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
    }

    private var footerHint: String? {
        switch model.step {
        case .source: return model.hasData ? nil : "Add a file or paste rows to continue."
        case .columns: return model.emailMapped ? nil : "Pick the email column to continue."
        case .review where model.workbookOpen: return "Close users_distro.xlsx in Excel first."
        default: return nil
        }
    }

    private func go(_ s: ImportStep) {
        withAnimation { model.step = s }
        // Review always reflects the latest groups, mode and workbook state (e.g. Excel just closed)
        if s == .review { Task { await model.refresh(app) } }
    }

    // MARK: 1. Add data

    private var sourceStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 10) {
                Image(systemName: dropTargeted ? "arrow.down.doc.fill" : "arrow.down.doc").font(.system(size: 30)).foregroundStyle(Theme.primary)
                    .scaleEffect(dropTargeted ? 1.15 : 1)
                Text(dropTargeted ? "Drop to import" : "Drop an Excel or CSV file here").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                Text("Any layout works: the email, name and group columns are found for you, even under a title row.")
                    .font(.caption).foregroundStyle(Theme.dim)
                Button { if let url = chooseImportFile() { pick(path: url.path) } } label: { Label("Choose file…", systemImage: "folder") }
                    .buttonStyle(.neon(.secondary))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 22)
            .background(dropTargeted ? Theme.primary.opacity(0.08) : Theme.field, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(dropTargeted ? Theme.primary : Theme.line, style: StrokeStyle(lineWidth: 1.2, dash: [6, 4])))
            .animation(.easeOut(duration: Theme.duration(0.15)), value: dropTargeted)
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                guard let p = providers.first else { return false }
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { pick(path: url.path) } }
                }
                return true
            }

            HStack(spacing: 10) {
                Rectangle().fill(Theme.line).frame(height: 1)
                Text("or paste rows copied from Excel").font(.caption).foregroundStyle(Theme.dim).fixedSize()
                Rectangle().fill(Theme.line).frame(height: 1)
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: Binding(get: { model.pasteText }, set: { t in model.pasteText = t; schedulePaste(t) }))
                    .font(Theme.mono(12))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                if model.pasteText.isEmpty {
                    Text("Click here and press ⌘V. Include the header row (Email, Name, Group…), or just a column of email addresses.")
                        .font(.callout).foregroundStyle(Theme.faint).padding(.horizontal, 13).padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 120)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: Theme.radius * 0.8))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius * 0.8).strokeBorder(Theme.line))

            if let err = model.error { Banner(kind: .error, text: err) }
            else if model.hasData {
                Label("Read \(model.people) \(model.people == 1 ? "person" : "people") from \(model.label). Click Next to check the columns.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success).font(.callout)
                    .transition(.opacity)
            }
        }
    }

    private func pick(path: String) {
        model.use(path: path)
        Task {
            await model.refresh(app)
            if model.hasData { go(.columns) }
        }
    }

    private func schedulePaste(_ text: String) {
        pasteTask?.cancel()
        pasteTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            model.use(text: text)
            await model.refresh(app)
        }
    }

    // MARK: 2. Check columns

    private var columnsStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("These columns were matched automatically. Change any that look wrong; everything else in the data is ignored.")
                .foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            if let err = model.error { Banner(kind: .error, text: err) }
            columnGroup("Who", keys: ["UserEmail"])
            columnGroup("Names (used only when an outside address needs a mail contact)", keys: ["DisplayName", "FirstName", "LastName"])
            columnGroup("Groups", keys: ["DistributionGroup1", "DistributionGroup2", "DistributionGroup3"])
            if !model.emailMapped {
                Banner(kind: .warn, text: "No email column was found. Pick the column that holds the email addresses.")
            }
        }
    }

    private func columnGroup(_ title: String, keys: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Theme.label(title)).font(Theme.labelFont(10.5)).tracking(Theme.labelTracking).foregroundStyle(Theme.dim)
            VStack(spacing: 0) {
                ForEach(keys, id: \.self) { key in
                    let label = ImportModel.targets.first { $0.key == key }?.label ?? key
                    let col = model.mapping[key] ?? -1
                    HStack(spacing: 12) {
                        HStack(spacing: 3) {
                            Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                            if key == "UserEmail" { Text("*").foregroundStyle(Theme.danger) }
                        }
                        .frame(width: 110, alignment: .leading)
                        Picker("", selection: Binding(get: { col }, set: { v in
                            model.setMapping(key, v)
                            Task { await model.refresh(app) }
                        })) {
                            Text("Not in this data").tag(-1)
                            ForEach(Array(model.headers.enumerated()), id: \.offset) { i, h in Text(h).tag(i) }
                        }
                        .labelsHidden().frame(width: 240)
                        Group {
                            if col >= 0 { Text(model.example(col).map { "e.g. \($0)" } ?? "empty in the first rows") }
                            else { Text("—") }
                        }
                        .font(Theme.mono(11.5)).foregroundStyle(Theme.dim).lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: col >= 0 ? "checkmark.circle.fill" : "circle").foregroundStyle(col >= 0 ? Theme.success : Theme.faint)
                    }
                    .padding(.horizontal, 12).frame(height: 40)
                    if key != keys.last { Divider().overlay(Theme.line) }
                }
            }
            .background(Theme.field, in: RoundedRectangle(cornerRadius: Theme.radius * 0.8))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius * 0.8).strokeBorder(Theme.line))
        }
    }

    // MARK: 3. Choose groups

    private var groupsStep: some View {
        let allHaveGroups = model.noGroup == 0 && model.defaultGroups.isEmpty
        return VStack(alignment: .leading, spacing: 16) {
            if allHaveGroups {
                Label("Every person already has a group from your data.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success).font(.system(size: 14, weight: .medium))
                Text("You can still add groups below for anyone without one, or go straight to Next.").foregroundStyle(Theme.dim)
            } else {
                Text(model.defaultGroups.isEmpty
                     ? "Which distribution group(s) should these \(model.noGroup) \(model.noGroup == 1 ? "person" : "people") go into?"
                     : "Everyone without a group in your data goes into:")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                Text("People whose rows already name a group keep theirs. Up to 3 groups per row; more continue on another row.")
                    .font(.callout).foregroundStyle(Theme.dim)
            }
            ListInput(values: $model.defaultGroups, lookup: "dls", emails: false, placeholder: "Type a group's email or name…")
                .onChange(of: model.defaultGroups) { _ in Task { await model.refresh(app) } }
            if model.noGroup > 0 && model.defaultGroups.isEmpty {
                Banner(kind: .warn, text: "\(model.noGroup) \(model.noGroup == 1 ? "person has" : "people have") no group yet. You can still save; the workbook flags them so you can fill the group in later.")
            }
        }
    }

    // MARK: 4. Review and save

    private var reviewStep: some View {
        let rows = model.workbook["rows"].int ?? 0
        let wbPeople = model.workbook["people"].int ?? 0
        let dupes = model.workbook["duplicates"].int ?? 0
        let already = model.stats["alreadyInWorkbook"] ?? 0
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "tablecells").foregroundStyle(Theme.primary)
                Text(rows == 0 ? "users_distro.xlsx is empty." : "users_distro.xlsx has \(rows) row(s) for \(wbPeople) \(wbPeople == 1 ? "person" : "people")\(dupes > 0 ? ", including \(dupes) duplicate row(s)" : "").")
                    .foregroundStyle(Theme.text)
            }
            if rows > 0 {
                HStack(spacing: 12) {
                    choice(selected: !model.replace, icon: "plus.rectangle.on.rectangle", title: "Add new people",
                           detail: "Adds only people who aren't in the workbook yet; existing rows stay as they are.") {
                        model.replace = false; Task { await model.refresh(app) }
                    }
                    choice(selected: model.replace, icon: "arrow.triangle.2.circlepath", title: "Replace everything",
                           detail: "The workbook will hold exactly these people\(dupes > 0 ? " (and the duplicates are gone)" : ""). A backup is saved first.") {
                        model.replace = true; Task { await model.refresh(app) }
                    }
                }
            }
            if model.workbookOpen {
                Banner(kind: .warn, text: "users_distro.xlsx is open in Excel. Save and close it there, then click Back and Next to check again.")
            }
            FlowLayout(spacing: 8) {
                StatPill(n: model.toWrite, label: model.toWrite == 1 ? "row to save" : "rows to save", color: Theme.primary)
                if model.noGroup > 0 { StatPill(n: model.noGroup, label: "without a group", color: Theme.warning) }
                if !model.replace && already > 0 { StatPill(n: already, label: "already in the workbook", color: Theme.dim) }
                if (model.stats["noEmail"] ?? 0) > 0 { StatPill(n: model.stats["noEmail"] ?? 0, label: "skipped: no email", color: Theme.dim) }
                if (model.stats["invalidEmail"] ?? 0) > 0 { StatPill(n: model.stats["invalidEmail"] ?? 0, label: "skipped: not an email", color: Theme.danger) }
            }
            if !model.invalidSamples.isEmpty {
                Text("Not an email: " + model.invalidSamples.prefix(5).joined(separator: ", ")).font(.caption).foregroundStyle(Theme.danger).lineLimit(2)
            }
            if model.toWrite == 0 && already > 0 {
                Banner(kind: .info, text: "Everyone in this data is already in the workbook with those groups, so there's nothing new to add. Choose Replace everything to rewrite the workbook with just this data.")
            } else {
                previewTable
            }
        }
    }

    private func choice(selected: Bool, icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle").foregroundStyle(selected ? Theme.primary : Theme.faint)
                VStack(alignment: .leading, spacing: 3) {
                    Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(detail).font(.caption).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Theme.primary.opacity(0.08) : Theme.field, in: RoundedRectangle(cornerRadius: Theme.radius * 0.8))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius * 0.8).strokeBorder(selected ? Theme.primary : Theme.line, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: Theme.duration(0.15)), value: selected)
    }

    private var previewTable: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Email").frame(width: 250, alignment: .leading)
                Text("Groups").frame(maxWidth: .infinity, alignment: .leading)
                Text("Name").frame(width: 150, alignment: .leading)
                Text("Status").frame(width: 90, alignment: .leading)
            }
            .font(Theme.labelFont(10.5)).foregroundStyle(Theme.dim)
            .padding(.horizontal, 10).frame(height: 26)
            Divider().overlay(Theme.line)
            ForEach(Array(model.rows.prefix(40).enumerated()), id: \.offset) { i, r in
                let groups = ["DistributionGroup1", "DistributionGroup2", "DistributionGroup3"].map { r[$0].text }.filter { !$0.isEmpty }
                HStack(spacing: 0) {
                    Text(r["UserEmail"].text).font(Theme.mono(12)).foregroundStyle(Theme.text).frame(width: 250, alignment: .leading)
                    Text(groups.isEmpty ? "—" : groups.joined(separator: ", ")).foregroundStyle(groups.isEmpty ? Theme.faint : Theme.text).frame(maxWidth: .infinity, alignment: .leading)
                    Text(r["DisplayName"].text).foregroundStyle(Theme.dim).frame(width: 150, alignment: .leading)
                    Group {
                        if r["Status"].text == "Ready" { Badge(text: "Ready", color: Theme.success) } else { Badge(text: "No group", color: Theme.warning) }
                    }
                    .frame(width: 90, alignment: .leading)
                }
                .font(.system(size: 12.5)).lineLimit(1)
                .padding(.horizontal, 10).frame(height: 28)
                .background(i % 2 == 1 ? Theme.text.opacity(0.025) : .clear)
            }
            if model.rows.count > 40 {
                Text("…and \(model.rows.count - 40) more").font(.caption).foregroundStyle(Theme.dim).padding(8)
            }
        }
        .background(Theme.field, in: RoundedRectangle(cornerRadius: Theme.radius * 0.8))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius * 0.8).strokeBorder(Theme.line))
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            let res = try await app.backend.request("import-workbook", model.request)
            app.historyVersion += 1
            model.saved = res
            go(.done)
        } catch {
            model.error = error.localizedDescription
            app.show(error.localizedDescription, error: true)
        }
    }

    // MARK: 5. Done

    private var doneStep: some View {
        let n = model.saved?["imported"].int ?? 0
        let backup = model.saved?["backup"].string ?? ""
        return VStack(spacing: 14) {
            Spacer(minLength: 20)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 54)).foregroundStyle(Theme.success)
                .appear()
            Text("Saved \(n) \(n == 1 ? "person" : "people") to users_distro.xlsx").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
            Text(model.replace ? "The workbook now holds exactly this data." : "They were added below the existing rows.")
                .foregroundStyle(Theme.dim)
            if !backup.isEmpty {
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: backup)]) } label: {
                    Label("Backup of the previous version saved", systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(.neonGhost)
            }
            Text("Next: Preview changes loads these rows into the task and shows exactly what will happen in Exchange. Nothing changes until you apply.")
                .font(.callout).foregroundStyle(Theme.dim).multilineTextAlignment(.center).frame(maxWidth: 460)
            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity)
    }
}

struct StatPill: View {
    let n: Int
    let label: String
    let color: Color
    var body: some View {
        HStack(spacing: 5) {
            Text("\(n)").font(.system(size: 13, weight: .bold)).foregroundStyle(color).numericTransition()
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(color.opacity(0.1), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.3), lineWidth: 0.6))
    }
}

/// Picks a spreadsheet or text file to import.
@MainActor
func chooseImportFile() -> URL? {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    var types: [UTType] = [.commaSeparatedText, .tabSeparatedText, .plainText]
    if let xlsx = UTType(filenameExtension: "xlsx") { types.insert(xlsx, at: 0) }
    panel.allowedContentTypes = types
    panel.message = "Choose an Excel (.xlsx) or CSV file with people to add."
    return panel.runModal() == .OK ? panel.url : nil
}
