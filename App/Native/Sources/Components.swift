// Reusable controls: cards, banners, a wrapping layout, and the tidy list input
// used for people / groups. Paste anything (an Excel column, an Outlook "To"
// line) and it becomes a clean, de-duplicated list of addresses.
import SwiftUI
import AppKit

struct Card<Content: View>: View {
    var title: String? = nil
    var subtitle: String? = nil
    @ViewBuilder var content: Content
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    if let subtitle { Text(subtitle).font(.callout).foregroundStyle(Theme.dim) }
                }
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(lifted: hover)
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.primary.opacity(hover ? 0.28 : 0), lineWidth: 1))
        .offset(y: hover ? -1.5 : 0)
        .onHover { hover = $0 && Theme.hoverEffects }
        .animation(Theme.spring(0.35, 0.8), value: hover)
    }
}

/// The banner at the top of every page: a hue-tinted glass card with the page's icon,
/// breadcrumb, title and summary, and a large watermark icon that slowly floats.
struct PageHero<Badges: View, Trailing: View>: View {
    let symbol: String
    let hue: Color
    var crumb: String? = nil
    var crumbAction: (() -> Void)? = nil
    let title: String
    var subtitle: String? = nil
    var danger = false
    @ViewBuilder var badges: Badges
    @ViewBuilder var trailing: Trailing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var float = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radius + 4, style: .continuous)
        let tint = danger ? Theme.danger : hue
        HStack(alignment: .center, spacing: 18) {
            IconTile(symbol: symbol, size: 64, danger: danger, color: hue).shine()
            VStack(alignment: .leading, spacing: 6) {
                if let crumb {
                    Button { crumbAction?() } label: { Eyebrow(text: crumb, crumb: true) }
                        .buttonStyle(.plain)
                        .help(crumbAction == nil ? "" : "Open the \(crumb) guide")
                }
                HStack(spacing: 10) {
                    GradientTitle(text: title, size: 30)
                    badges
                }
                if let subtitle {
                    Text(subtitle).font(.system(size: 14)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 24).padding(.vertical, 22)
        .background {
            // The overlay can't grow the background, so the clip matches the card exactly
            LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.05), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(alignment: .trailing) {
                    Image(systemName: symbol)
                        .font(.system(size: 170, weight: .ultraLight))
                        .foregroundStyle(tint.opacity(0.07))
                        .rotationEffect(.degrees(float ? -8 : -14))
                        .offset(x: float ? 18 : 34, y: float ? -10 : 12)
                }
                .clipShape(shape)
        }
        .glassSurface(radius: Theme.radius + 4)
        .onAppear {
            guard !reduceMotion, Theme.pageTransitions else { return }
            withAnimation(.easeInOut(duration: Theme.duration(7)).repeatForever(autoreverses: true)) { float = true }
        }
    }
}

/// "1 Fill in → 2 Preview → 3 Apply" with the active step highlighted; the highlight
/// glides between steps and finished steps turn into checkmarks.
struct StepTracker: View {
    let steps: [String]
    let current: Int          // index of the active step; steps.count = all done
    var hue: Color = Theme.primary
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, title in
                let done = i < current, active = i == current
                HStack(spacing: 7) {
                    ZStack {
                        Circle().fill(done || active ? hue : Theme.line.opacity(0.8)).frame(width: 20, height: 20)
                        if done {
                            Image(systemName: "checkmark").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(.white)
                                .transition(.scale(scale: 0.3).combined(with: .opacity))
                        } else {
                            Text("\(i + 1)").font(.system(size: 10.5, weight: .bold)).foregroundStyle(active ? .white : Theme.dim)
                        }
                    }
                    Text(title).font(.system(size: 12.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active || done ? Theme.text : Theme.dim)
                }
                .padding(.leading, 5).padding(.trailing, 11).padding(.vertical, 5)
                .background {
                    if active { Capsule().fill(hue.opacity(0.13)).matchedGeometryEffect(id: "active", in: ns) }
                }
                if i < steps.count - 1 {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.line)
                        Capsule().fill(hue).frame(width: i < current ? 26 : 0)
                    }
                    .frame(width: 26, height: 2)
                }
            }
        }
        .animation(Theme.spring(0.5, 0.78), value: current)
    }
}

/// A small System Settings–style icon: white glyph on a rounded square of the area's hue.
struct SidebarIcon: View {
    let symbol: String
    var color: Color = Theme.primary
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 21, height: 21)
            .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                .fill(LinearGradient(colors: [color.opacity(0.82), color], startPoint: .top, endPoint: .bottom)))
    }
}

struct Banner: View {
    enum Kind { case info, warn, error }
    let kind: Kind
    let text: String
    var body: some View {
        let color: Color = kind == .info ? Theme.primary : kind == .warn ? Theme.warning : Theme.danger
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: kind == .info ? "info.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(color)
            Text(text).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 3).glowShadow(color: color, radius: 4) }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct SignInBanner: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        if !app.status.connected {
            HStack(spacing: 14) {
                IconTile(symbol: "lock.shield", size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sign in to Exchange Online to start").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Microsoft's own sign-in page (with MFA) opens in your browser. This app never sees or stores your password.")
                        .font(.callout).foregroundStyle(Theme.dim)
                }
                Spacer()
                if app.signingIn {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Sign in") { Task { await app.signIn(upn: "") } }
                        .buttonStyle(.neonPrimary)
                        .disabled(app.engine != .ready)
                }
            }
            .padding(16)
            .background(LinearGradient(colors: [Theme.primary.opacity(0.10), Theme.secondary.opacity(0.05)], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .glassSurface()
            .appear()
        }
    }
}

/// Lays children out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += s.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, s.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
    }
}

func looksLikeEmail(_ s: String) -> Bool {
    s.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil
}

/// Splits pasted text into values on lines / commas / semicolons / tabs (group names can contain spaces).
func splitValues(_ text: String) -> [String] {
    text.replacingOccurrences(of: #"[\r\n,;\t]+"#, with: "\u{0}", options: .regularExpression)
        .split(separator: "\u{0}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// Pulls every email address out of messy text ("Doe, Jane <Jane.Doe@x.com>; bob@y.com"), lower-cased.
/// Text with no addresses at all comes back as-is so it can be shown as invalid.
func extractEmails(_ text: String) -> [String] {
    let pattern = #"[A-Za-z0-9._%+'\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#
    guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
    let ns = text as NSString
    let found = re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range).lowercased() }
    if !found.isEmpty { return found }
    return text.split(whereSeparator: { " ,;\t\r\n<>\"'".contains($0) }).map(String.init).filter { !$0.isEmpty }
}

/// Address-book matches for a typed fragment.
struct SuggestionList: View {
    let items: [LookupItem]
    let onPick: (LookupItem) -> Void
    @State private var hover: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items, id: \.self) { item in
                Button { onPick(item) } label: {
                    HStack(spacing: 10) {
                        Avatar(text: item.label.isEmpty ? item.value : item.label, size: 20)
                        Text(item.label.isEmpty ? item.value : item.label).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        if !item.label.isEmpty { Text(item.value).font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(1) }
                    }
                    .contentShape(Rectangle())
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(hover == item.value ? Theme.primary.opacity(0.12) : .clear)
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 ? item.value : (hover == item.value ? nil : hover) }
            }
        }
        .padding(.vertical, 4)
        .background(Theme.panelHi, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.primary.opacity(0.3)))
        .shadow(color: .black.opacity(Theme.shadowOpacity), radius: 10, y: 4)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

func matches(_ items: [LookupItem]?, _ text: String, excluding: [String] = []) -> [LookupItem] {
    let t = text.trimmingCharacters(in: .whitespaces).lowercased()
    guard t.count >= 2, let items else { return [] }
    let skip = Set(excluding.map { $0.lowercased() })
    return Array(items.lazy.filter {
        !skip.contains($0.value.lowercased()) && ($0.value.lowercased().contains(t) || $0.label.lowercased().contains(t))
    }.prefix(8))
}

/// Round initials badge.
struct Avatar: View {
    let text: String
    var size: CGFloat = 24
    var invalid = false
    var body: some View {
        let parts = text.split(whereSeparator: { " ._@-".contains($0) }).prefix(2)
        let initials = parts.compactMap(\.first).map { String($0).uppercased() }.joined()
        Text(initials.isEmpty ? "?" : initials)
            .font(.system(size: size * 0.4, weight: .bold))
            .foregroundStyle(invalid ? Theme.danger : Theme.onPrimary)
            .frame(width: size, height: size)
            .background(invalid ? AnyShapeStyle(Theme.danger.opacity(0.15)) : AnyShapeStyle(Theme.primaryFill), in: Circle())
    }
}

/// A tidy list of values: one row per address with its directory name, invalid
/// entries flagged, duplicates dropped. Type, press Return, or paste anything.
struct ListInput: View {
    @EnvironmentObject var app: AppState
    @Binding var values: [String]
    var lookup: String?
    var emails = true
    var placeholder = "Type or paste, then press Return"

    @State private var text = ""
    @State private var summary: String?
    @State private var summaryTask: Task<Void, Never>?
    @State private var hoverRow: String?
    @FocusState private var focused: Bool

    private var invalid: [String] { emails ? values.filter { !looksLikeEmail($0) } : [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            box
            let found = lookup.map { matches(app.lookups[$0], text, excluding: values) } ?? []
            if focused && !found.isEmpty {
                SuggestionList(items: found) { item in add(item.value) }.frame(maxWidth: 520)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: values)
    }

    private var box: some View {
        let names = lookup.flatMap { app.lookupNames[$0] } ?? [:]
        return VStack(alignment: .leading, spacing: 0) {
            toolbar
            if !values.isEmpty {
                Divider().overlay(Theme.line)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(values.enumerated()), id: \.element) { i, v in row(i, v, name: names[v.lowercased()]) }
                    }
                }
                .frame(height: min(CGFloat(values.count) * 34, 238))
            }
            Divider().overlay(Theme.line)
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(focused ? Theme.primary : Theme.faint)
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focused)
                    .onSubmit { add(text) }
                    .onChange(of: text) { new in
                        if new.rangeOfCharacter(from: CharacterSet(charactersIn: "\n\r\t,;")) != nil { add(new) }
                    }
                    .onChange(of: focused) { f in
                        if f { app.ensureLookup(lookup); return }
                        // Keep what was typed when focus leaves, unless a suggestion was just picked
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            if !focused && !text.trimmingCharacters(in: .whitespaces).isEmpty { add(text) }
                        }
                    }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
        }
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? Theme.primary.opacity(0.75) : Theme.line, lineWidth: 1))
        .glowShadow(color: Theme.primary.opacity(focused ? 0.18 : 0), radius: 8)
        .animation(.easeOut(duration: 0.15), value: focused)
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Text(Theme.label(values.isEmpty ? "Empty" : "\(values.count) \(values.count == 1 ? "entry" : "entries")"))
                .font(Theme.labelFont(11)).foregroundStyle(values.isEmpty ? Theme.faint : Theme.primary)
                .numericTransition()
            if !invalid.isEmpty { Badge(text: "\(invalid.count) invalid", color: Theme.danger) }
            if let summary {
                Text(summary).font(.caption).foregroundStyle(Theme.success).lineLimit(1)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
            Spacer()
            Button { if let s = NSPasteboard.general.string(forType: .string) { add(s) } } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                .help("Adds every address on the clipboard: an Excel column, an Outlook To: line, anything")
            if values.count > 1 {
                Button { values.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }
            }
            if !invalid.isEmpty {
                Button { let bad = Set(invalid); values.removeAll { bad.contains($0) } } label: { Label("Remove invalid", systemImage: "xmark.circle") }
            }
            if !values.isEmpty {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(values.joined(separator: "\n"), forType: .string)
                    flash("Copied \(values.count)")
                } label: { Label("Copy", systemImage: "doc.on.doc") }
                Button { values = [] } label: { Label("Clear", systemImage: "trash") }
            }
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.neonGhost)
        .padding(.horizontal, 8).padding(.vertical, 6)
    }

    private func row(_ i: Int, _ v: String, name: String?) -> some View {
        let bad = emails && !looksLikeEmail(v)
        return HStack(spacing: 10) {
            Text(String(format: "%02d", i + 1)).font(Theme.mono(10)).foregroundStyle(Theme.faint).frame(width: 20, alignment: .trailing)
            Avatar(text: name ?? v, size: 22, invalid: bad)
            Text(v).font(Theme.mono(12.5)).foregroundStyle(bad ? Theme.danger : Theme.text).lineLimit(1)
            if let name, !name.isEmpty { Text(name).font(.callout).foregroundStyle(Theme.dim).lineLimit(1) }
            if bad { Text("not an email address").font(.caption).foregroundStyle(Theme.danger.opacity(0.8)) }
            Spacer()
            Button { values.removeAll { $0 == v } } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(.plain)
                .foregroundStyle(hoverRow == v ? Theme.danger : Theme.faint)
                .help("Remove \(v)")
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(hoverRow == v ? Theme.primary.opacity(0.06) : (i % 2 == 1 ? Theme.text.opacity(0.015) : .clear))
        .onHover { hoverRow = $0 ? v : (hoverRow == v ? nil : hoverRow) }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func add(_ raw: String) {
        let items = emails ? extractEmails(raw) : splitValues(raw)
        var added = 0, dupes = 0
        for v in items {
            if values.contains(where: { $0.caseInsensitiveCompare(v) == .orderedSame }) { dupes += 1 } else { values.append(v); added += 1 }
        }
        text = ""
        if items.count > 1 || dupes > 0 {
            flash("+\(added) added" + (dupes > 0 ? " · \(dupes) duplicate\(dupes == 1 ? "" : "s") skipped" : ""))
        }
    }

    private func flash(_ message: String) {
        withAnimation { summary = message }
        summaryTask?.cancel()
        summaryTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { withAnimation { summary = nil } }
        }
    }
}

/// A single-line text field with address-book suggestions.
struct SuggestField: View {
    @EnvironmentObject var app: AppState
    let placeholder: String
    @Binding var text: String
    var lookup: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(placeholder, text: $text)
                .font(.system(size: 13))
                .focused($focused)
                .modifier(NeonField(focused: focused))
                .onChange(of: focused) { f in if f { app.ensureLookup(lookup) } }
            let found = lookup.map { matches(app.lookups[$0], text) }?.filter { $0.value != text } ?? []
            if focused && !found.isEmpty {
                SuggestionList(items: found) { item in text = item.value }
            }
        }
    }
}
