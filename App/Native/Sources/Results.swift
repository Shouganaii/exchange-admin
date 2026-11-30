// Live and historical run results: progress, status tiles, a filterable table,
// the run log, and exports (CSV, Excel report, or straight into another task).
import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ResultRow: Identifiable {
    let id: Int
    let values: [String: JSON]
    subscript(key: String) -> String { values[key]?.text ?? "" }
    var status: String { self["Status"] }
}

struct LogLine: Identifiable {
    let id = UUID()
    let time: String
    let level: String
    let text: String
}

@MainActor
final class RunModel: ObservableObject, Identifiable {
    let id = UUID()
    let op: OperationDef?
    let mode: String          // Preview, Apply, Run (or a past run's mode)
    let title: String
    let live: Bool

    @Published private(set) var rows: [ResultRow] = []
    @Published private(set) var logs: [LogLine] = []
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var progressLabel = ""
    @Published private(set) var finished: Bool
    @Published private(set) var errorMessage: String?
    @Published private(set) var seconds: Double?
    let startedAt = Date()

    private var pending: [ResultRow] = []
    private var flushScheduled = false

    init(op: OperationDef?, mode: String, title: String, live: Bool, rows: [JSON] = []) {
        self.op = op
        self.mode = mode
        self.title = title
        self.live = live
        self.finished = !live
        self.rows = rows.enumerated().map { ResultRow(id: $0.offset, values: $0.element.object ?? [:]) }
    }

    var ok: Bool { errorMessage == nil }

    var counts: [String: Int] {
        var c: [String: Int] = [:]
        for r in rows { c[r.status, default: 0] += 1 }
        return c
    }

    var headline: String {
        if errorMessage != nil { return "Stopped" }
        if !finished { return "\(mode) in progress…" }
        if !live { return title }
        switch mode {
        case "Preview": return "Preview: nothing has been changed yet"
        case "Run": return "Results"
        default: return "Changes applied"
        }
    }

    func handle(_ e: JSON) {
        switch e["type"].string {
        case "log":
            logs.append(LogLine(time: e["time"].string ?? "", level: e["level"].string ?? "info", text: e["text"].string ?? ""))
        case "progress":
            done = e["done"].int ?? 0
            total = e["total"].int ?? 0
            progressLabel = e["label"].string ?? ""
        case "result":
            pending.append(ResultRow(id: rows.count + pending.count, values: e["row"].object ?? [:]))
            if !flushScheduled {
                flushScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.flush() }
            }
        case "done":
            flush()
            seconds = e["seconds"].double
            finished = true
            done = total
        case "error":
            flush()
            errorMessage = e["message"].string ?? "The run stopped."
            finished = true
        default:
            break
        }
    }

    func fail(_ message: String) {
        flush()
        if errorMessage == nil { errorMessage = message }
        finished = true
    }

    private func flush() {
        flushScheduled = false
        guard !pending.isEmpty else { return }
        rows.append(contentsOf: pending)
        pending.removeAll()
    }
}

struct ResultColumn: Identifiable {
    let id: String
    let title: String
    var width: CGFloat {
        switch id {
        case "Time": return 74
        case "Status": return 150
        case "Message": return 360
        case "Size", "PercentFull", "Items", "Used", "Quota", "Enabled", "DelayHold", "DaysLeft", "Members", "Access",
             "Copied", "PercentComplete", "Hidden", "GroupType", "Type", "POP", "IMAP", "SMTP sending":
            return 104
        case "Received", "LastSync", "FirstSync", "Deleted", "Expires", "FromIP", "DeviceId", "Policy", "Outlook on the web",
             "Outlook desktop", "Mobile phone sync", "RecoverableItems", "OtherHolds", "DeletedItemsKept":
            return 156
        default: return 230
        }
    }
}

struct ResultsView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var run: RunModel
    var onApply: (() -> Void)? = nil

    @State private var filter = ""
    @State private var statusFilter = ""
    @State private var showLog = false

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(text: run.live ? run.mode : "History", color: modeColor)
                    Text(run.headline).font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
                    Text(subtitle).font(Theme.mono(11.5)).foregroundStyle(Theme.dim)
                }
                Spacer()
                if !run.finished { ProgressView().controlSize(.small) }
            }

            if !run.finished {
                VStack(alignment: .leading, spacing: 4) {
                    if run.total > 0 {
                        NeonProgress(value: Double(run.done) / Double(max(run.total, 1)))
                        Text("\(run.done) of \(run.total)\(run.progressLabel.isEmpty || run.progressLabel == "Done" ? "" : " · \(run.progressLabel)")")
                            .font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(1)
                    } else {
                        NeonProgress(value: nil)
                    }
                }
            }

            if let err = run.errorMessage { Banner(kind: .error, text: "Error: \(err)") }

            tiles

            if run.finished && run.live && run.mode == "Preview" && run.ok {
                let would = run.rows.filter { $0.status.hasPrefix("Would") }.count
                HStack {
                    if would > 0, let onApply {
                        Button { onApply() } label: { Label("Apply these \(would) change(s)…", systemImage: "checkmark.shield") }
                            .buttonStyle(NeonButtonStyle(kind: run.op?.destructive == true ? .danger : .primary))
                        Text("Rows marked Would… are what will change.").font(.callout).foregroundStyle(Theme.dim)
                    } else {
                        Label("Nothing needs to change.", systemImage: "checkmark.circle").font(.callout).foregroundStyle(Theme.success)
                    }
                }
            }

            HStack(spacing: 8) {
                if run.live {
                    Picker("", selection: $showLog) {
                        Text("Results").tag(false)
                        Text("Log (\(run.logs.count))").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if !showLog {
                    NeonTextField(placeholder: "Filter rows", text: $filter).frame(maxWidth: 240)
                    Picker("Status", selection: $statusFilter) {
                        Text("All statuses").tag("")
                        ForEach(run.counts.keys.sorted(), id: \.self) { Text(pretty($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    Spacer()
                    exportMenu
                }
            }

            if showLog { logView } else { table }
        }
    }

    private var modeColor: Color {
        switch run.mode {
        case "Preview": return Theme.secondary
        case "Apply": return Theme.warning
        default: return Theme.primary
        }
    }

    private var subtitle: String {
        if run.finished, let s = run.seconds { return "\(run.rows.count) row(s) · \(String(format: "%.1f", s))s · saved to Activity" }
        if run.finished { return "\(run.rows.count) row(s)" }
        return "\(run.op?.title ?? run.title) · started \(run.startedAt.formatted(date: .omitted, time: .shortened))"
    }

    // MARK: Tiles

    private var tiles: some View {
        let sorted = run.counts.sorted {
            let fa = StatusFamily.of($0.key).rawValue, fb = StatusFamily.of($1.key).rawValue
            return fa != fb ? fa < fb : $0.value > $1.value
        }
        return FlowLayout(spacing: 12) {
            ForEach(Array(sorted.enumerated()), id: \.element.key) { i, entry in
                StatusTile(status: entry.key, count: entry.value, selected: statusFilter == entry.key) {
                    withAnimation(Theme.spring(0.3, 0.8)) { statusFilter = statusFilter == entry.key ? "" : entry.key }
                }
                .appear(delay: 0.04 * Double(i))
            }
        }
    }

    // MARK: Table

    private var visible: [ResultRow] {
        let f = filter.lowercased()
        return run.rows.filter { r in
            (statusFilter.isEmpty || r.status == statusFilter) &&
            (f.isEmpty || r.values.values.contains { $0.text.lowercased().contains(f) })
        }
    }

    private var columns: [ResultColumn] {
        var keys = Set<String>()
        for r in run.rows { for (k, v) in r.values where !v.text.isEmpty { keys.insert(k) } }
        let fixed = ["Time", "User", "Target", "Status", "Message"]
        let middle = keys.subtracting(fixed).sorted()
        return (["Time", "User", "Target", "Status"] + middle + ["Message"]).filter(keys.contains).map {
            ResultColumn(id: $0, title: header($0))
        }
    }

    private func header(_ key: String) -> String {
        switch key {
        case "User": return run.op?.columns["User"] ?? run.op?.users?.label ?? "Who"
        case "Target": return run.op?.columns["Target"] ?? run.op?.targets?.label ?? "Target"
        case "Message": return run.op?.columns["Message"] ?? "Message"
        default: return pretty(key)
        }
    }

    @ViewBuilder private var table: some View {
        let list = visible
        if list.isEmpty {
            Text(run.rows.isEmpty ? (run.finished ? "No results." : "Waiting for results…") : "No rows match the filter.")
                .font(Theme.mono(12)).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, minHeight: 60)
        } else {
            let cols = columns
            let shown = Array(list.prefix(3000))
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(shown) { r in
                            HStack(spacing: 0) {
                                ForEach(cols) { c in
                                    Group {
                                        if c.id == "Status" { StatusChip(status: r.status) }
                                        else { Text(r[c.id]).foregroundStyle(c.id == "Time" || c.id == "Message" ? Theme.dim : Theme.text).lineLimit(1).truncationMode(.tail).help(r[c.id]) }
                                    }
                                    .font(c.id == "Time" || c.id == "User" ? Theme.mono(12) : .system(size: 12.5))
                                    .frame(width: c.width, alignment: .leading)
                                    .padding(.horizontal, 6)
                                }
                            }
                            .frame(height: 26)
                            .background(r.id % 2 == 1 ? Theme.text.opacity(0.025) : .clear)
                            .textSelection(.enabled)
                        }
                    } header: {
                        HStack(spacing: 0) {
                            ForEach(cols) { c in
                                Text(Theme.label(c.title)).font(Theme.labelFont(10)).tracking(Theme.labelTracking * 0.8).foregroundStyle(Theme.portal ? Theme.dim : Theme.primary.opacity(0.8))
                                    .frame(width: c.width, alignment: .leading).padding(.horizontal, 6)
                            }
                        }
                        .frame(height: 26)
                        .background(Theme.panelHi)
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.primary.opacity(0.25)).frame(height: 1) }
                    }
                }
            }
            .frame(height: min(460, 34 + CGFloat(shown.count) * 26))
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 8))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line))
            if list.count > shown.count {
                Text("Showing the first \(shown.count) of \(list.count) rows. Export for everything.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(run.logs) { l in
                        HStack(alignment: .top, spacing: 8) {
                            Text(l.time).foregroundStyle(Theme.faint)
                            Text(l.text).foregroundStyle(color(l.level))
                        }
                        .font(Theme.mono(12))
                        .id(l.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(8)
            }
            .frame(height: 300)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line))
            .onChange(of: run.logs.count) { _ in if let last = run.logs.last { proxy.scrollTo(last.id, anchor: .bottom) } }
        }
    }

    private func color(_ level: String) -> Color {
        switch level {
        case "ok": return Theme.success
        case "warn": return Theme.warning
        case "error": return Theme.danger
        case "muted": return Theme.faint
        default: return Theme.text
        }
    }

    // MARK: Export

    private var exportMenu: some View {
        Menu {
            Button("Export CSV…") { exportCsv() }
            Button(app.hasPro ? "Save Excel report" : "Save Excel report (Pro)") { app.requirePro { Task { await saveReport() } } }
            Button("Copy rows") { copyRows() }
            let pairOps = app.ops.filter(\.isPairs)
            if !pairOps.isEmpty {
                Divider()
                Menu("Send rows to") {
                    ForEach(pairOps) { o in Button("\(o.category): \(o.title)") { send(to: o) } }
                }
            }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Theme.panelHi, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.primary.opacity(0.35)))
        .disabled(visible.isEmpty || !run.finished)
    }

    private func delimited(_ rows: [ResultRow], separator: String, guardFormulas: Bool) -> String {
        let cols = columns
        func cell(_ s: String) -> String {
            var s = s
            // Spreadsheet formula-injection guard: cells starting = + - @ are prefixed with '
            if guardFormulas, let first = s.first, "=+-@\t\r".contains(first) { s = "'" + s }
            if separator == "," && s.rangeOfCharacter(from: CharacterSet(charactersIn: "\",\r\n")) != nil {
                s = "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            if separator == "\t" { s = s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
            return s
        }
        let lines = [cols.map { cell($0.title) }.joined(separator: separator)] +
            rows.map { r in cols.map { cell(r[$0.id]) }.joined(separator: separator) }
        return lines.joined(separator: "\r\n")
    }

    private var fileStem: String {
        let base = (run.op?.title ?? run.title).replacingOccurrences(of: #"[^\w-]+"#, with: "_", options: .regularExpression)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return "\(base)_\(f.string(from: Date()))"
    }

    private func exportCsv() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(fileStem).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(("\u{FEFF}" + delimited(visible, separator: ",", guardFormulas: true)).utf8).write(to: url)
            app.show("Saved \(url.lastPathComponent)", actionLabel: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } catch {
            app.show("Couldn't save: \(error.localizedDescription)", error: true)
        }
    }

    private func copyRows() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(delimited(visible, separator: "\t", guardFormulas: false), forType: .string)
        app.show("Copied \(visible.count) row(s). Paste them into Excel.")
    }

    private func saveReport() async {
        let cols = columns.map { JSON.string($0.id) }
        let rows = visible.map { r in JSON.object(r.values) }
        let title = "\(run.op?.title ?? run.title)\(run.mode == "Preview" ? " (preview)" : "")"
        do {
            let res = try await app.backend.request("report", ["title": .string(title), "columns": .array(cols), "results": .array(rows)])
            let path = res["path"].string ?? ""
            app.show("Report saved: \((path as NSString).lastPathComponent)", actionLabel: "Show in Finder") { app.revealReports(file: path) }
        } catch {
            app.show(error.localizedDescription, error: true)
        }
    }

    private func send(to target: OperationDef) {
        let pairs = visible.compactMap { r -> [String]? in
            let user = r["User"], t = r["Target"]
            guard !user.isEmpty, !t.isEmpty, !t.hasPrefix("(") else { return nil }
            // "Name <email>" → email
            let email = t.range(of: #"<([^>]+)>$"#, options: .regularExpression).map { String(t[$0].dropFirst().dropLast()) } ?? t
            return [user, email]
        }
        guard !pairs.isEmpty else { app.show("These rows don't have both a person and a target to send.", error: true); return }
        app.pendingRows = pairs
        app.selection = .op(target.id)
        app.show("\(pairs.count) row(s) loaded. Review, then preview.")
    }
}

/// A result count: icon, a number that counts up, and the status. Click to filter by it.
private struct StatusTile: View {
    let status: String
    let count: Int
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let family = StatusFamily.of(status)
        let c = family.color
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            HStack(alignment: .center, spacing: 11) {
                Image(systemName: icon(family)).font(.system(size: 15, weight: .semibold)).foregroundStyle(c)
                    .frame(width: 30, height: 30).background(c.opacity(0.13), in: Circle())
                    .scaleEffect(hover ? 1.08 : 1)
                VStack(alignment: .leading, spacing: 0) {
                    CountUpText(value: count).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(Theme.text)
                    Text(pretty(status)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.dim)
                }
            }
            .frame(minWidth: 120, alignment: .leading)
            .padding(.leading, 12).padding(.trailing, 16).padding(.vertical, 10)
            .background(c.opacity(selected ? 0.16 : 0.05), in: shape)
            .glassSurface(radius: 12, lifted: hover)
            .overlay(shape.strokeBorder(c.opacity(selected ? 0.85 : hover ? 0.45 : 0.2), lineWidth: selected ? 1.5 : 1))
            .offset(y: hover ? -2 : 0)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 && Theme.hoverEffects }
        .animation(Theme.spring(0.3, 0.7), value: hover)
        .help(selected ? "Show every status" : "Show only \(pretty(status))")
    }

    private func icon(_ f: StatusFamily) -> String {
        switch f {
        case .green: return "checkmark.circle.fill"
        case .blue: return "info.circle.fill"
        case .amber: return "exclamationmark.triangle.fill"
        case .red: return "xmark.octagon.fill"
        case .violet: return "sparkles"
        case .gray: return "minus.circle.fill"
        }
    }
}
