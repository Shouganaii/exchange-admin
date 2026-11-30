// Visual theme. Colors and motion come from theme.json in the app bundle
// (App/Native/theme.json, sealed in at build time), so the look can be changed
// without touching code. Animations are skipped when macOS "Reduce motion" is on.
import SwiftUI

struct ThemeConfig: Codable {
    struct Colors: Codable {
        var background, panel, panelRaised, field, border: String
        var text, textDim, textFaint: String
        var accent, accent2, onAccent: String
        var success, warning, danger: String
    }
    struct Motion: Codable {
        var backdropGlow, grid, scanLine, pulse, hoverEffects, pageTransitions: Bool
        var glow: Double     // 0–100: strength of glows and gradients
        var speed: Double    // 50–200: animation speed, percent
    }
    struct Style: Codable {
        var layout: String   // "portal" (breadcrumbs, sentence-case labels) or "console" (code-style labels)
        var radius: Double   // card corner radius, points
        var shadow: Double   // 0–100: card shadow depth
        var glass: Bool?     // frosted, translucent cards over the backdrop (default on)
    }
    var name: String?
    var mode: String         // "dark" or "light"
    var style: Style?
    var colors: Colors
    var motion: Motion

    /// Used when theme.json is missing or unreadable.
    static let calmSlate = ThemeConfig(
        name: "Calm slate", mode: "dark", style: Style(layout: "console", radius: 12, shadow: 30),
        colors: Colors(background: "#171B22", panel: "#1F242D", panelRaised: "#262C37", field: "#14181E", border: "#2E3541",
                       text: "#D8DEE7", textDim: "#9AA4B2", textFaint: "#6B7482",
                       accent: "#6FA8DC", accent2: "#9C93D8", onAccent: "#0E1620",
                       success: "#7FBF8E", warning: "#D9B16A", danger: "#D9787C"),
        motion: Motion(backdropGlow: false, grid: false, scanLine: false, pulse: true, hoverEffects: true, pageTransitions: true, glow: 0, speed: 100))

    static func load() -> ThemeConfig {
        guard let url = Bundle.main.url(forResource: "theme", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let cfg = try? JSONDecoder().decode(ThemeConfig.self, from: data) else { return calmSlate }
        return cfg
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
    /// "#RRGGBB"; anything unparsable becomes gray.
    init(hexString s: String) {
        self.init(hex: UInt32(s.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) ?? 0x808080)
    }
}

enum Theme {
    static let config = ThemeConfig.load()
    static var isLight: Bool { config.mode == "light" }
    private static let c = config.colors

    static let base      = Color(hexString: c.background)
    static let panel     = Color(hexString: c.panel)
    static let panelHi   = Color(hexString: c.panelRaised)
    static let field     = Color(hexString: c.field)
    static let line      = Color(hexString: c.border)

    static let text      = Color(hexString: c.text)
    static let dim       = Color(hexString: c.textDim)
    static let faint     = Color(hexString: c.textFaint)

    static let primary   = Color(hexString: c.accent)
    static let secondary = Color(hexString: c.accent2)
    static let onPrimary = Color(hexString: c.onAccent)
    static let success   = Color(hexString: c.success)
    static let warning   = Color(hexString: c.warning)
    static let danger    = Color(hexString: c.danger)

    // Motion
    static let glowStrength    = min(max(config.motion.glow, 0), 100) / 100
    static let speed           = min(max(config.motion.speed, 25), 400) / 100
    static let backdropGlow    = config.motion.backdropGlow
    static let grid            = config.motion.grid
    static let scanLine        = config.motion.scanLine
    static let pulse           = config.motion.pulse
    static let hoverEffects    = config.motion.hoverEffects
    static let pageTransitions = config.motion.pageTransitions
    static func duration(_ d: Double) -> Double { d / speed }

    /// Button / badge fills: a two-color gradient only when glow is turned up, otherwise flat.
    static let primaryFill = LinearGradient(colors: glowStrength >= 0.3 ? [primary, secondary] : [primary, primary], startPoint: .leading, endPoint: .trailing)
    static let dangerFill  = LinearGradient(colors: [danger, danger], startPoint: .leading, endPoint: .trailing)
    /// Card borders: a soft accent edge with glow, a plain hairline without.
    static let edge = glowStrength > 0
        ? LinearGradient(colors: [primary.opacity(0.15 + 0.3 * glowStrength), secondary.opacity(0.18 * glowStrength), line, line], startPoint: .topLeading, endPoint: .bottomTrailing)
        : LinearGradient(colors: [line, line], startPoint: .top, endPoint: .bottom)
    // Layout style
    static let portal = config.style?.layout == "portal"
    static let radius = CGFloat(min(max(config.style?.radius ?? 12, 2), 24))
    static let cardShadow = min(max(config.style?.shadow ?? 30, 0), 100) / 100
    static var shadowOpacity: Double { (isLight ? 0.14 : 0.55) * cardShadow }
    static var shadowRadius: CGFloat { 4 + 14 * cardShadow }

    /// Small labels: sentence case in portal layout, uppercase monospaced in console layout.
    static func label(_ s: String) -> String { portal ? s : s.uppercased() }
    static func labelFont(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        portal ? .system(size: size + 1.5, weight: weight) : mono(size, weight)
    }
    static var labelTracking: CGFloat { portal ? 0 : 1 }

    static let glass = config.style?.glass ?? true

    /// The standard spring for movement (cards lifting, steps advancing, pages arriving).
    static func spring(_ response: Double = 0.45, _ damping: Double = 0.82) -> Animation {
        .spring(response: duration(response), dampingFraction: damping)
    }

    /// Each task area has its own hue for icons and page headers, like System Settings.
    static func hue(_ category: String) -> Color {
        switch category {
        case "Distribution groups": return Color(hex: 0x2F6FB0)
        case "Microsoft 365 groups": return Color(hex: 0x5B5FC7)
        case "Mailbox access": return Color(hex: 0xC27C0E)
        case "Calendars": return Color(hex: 0xD14B3D)
        case "Mailboxes": return Color(hex: 0x1F8A8A)
        case "Mail troubleshooting": return Color(hex: 0xE06A2C)
        case "Contacts": return Color(hex: 0x3E9B5F)
        case "People & offboarding": return Color(hex: 0x8A55B8)
        case "Advanced management": return Color(hex: 0x4A5568)
        default: return primary
        }
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .system(size: size, weight: weight, design: .monospaced) }
}

extension View {
    /// A colored glow scaled by the theme's glow strength (none at 0).
    func glowShadow(color: Color, radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some View {
        shadow(color: Theme.glowStrength > 0 ? color.opacity(Theme.glowStrength) : .clear, radius: radius, x: x, y: y)
    }
}

// MARK: Typography helpers

/// Small uppercase monospaced label above headings ("// DISTRIBUTION GROUPS").
/// In portal layout it reads as a plain label, or a "Home › Area" breadcrumb when `crumb` is set.
struct Eyebrow: View {
    let text: String
    var color: Color = Theme.primary
    var crumb = false
    var body: some View {
        if Theme.portal {
            HStack(spacing: 5) {
                if crumb {
                    Text("Home").foregroundStyle(Theme.dim)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.faint)
                }
                Text(text).foregroundStyle(crumb ? Theme.dim : color)
            }
            .font(.system(size: 12.5, weight: crumb ? .regular : .semibold))
        } else {
            Text("// " + text.uppercased())
                .font(Theme.mono(11, .semibold))
                .tracking(1.4)
                .foregroundStyle(color)
        }
    }
}

/// Large page title; a light accent gradient only when glow is turned up.
struct GradientTitle: View {
    let text: String
    var size: CGFloat = 30
    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(LinearGradient(colors: Theme.glowStrength >= 0.3 ? [Theme.text, Theme.primary.opacity(0.85)] : [Theme.text, Theme.text],
                                            startPoint: .leading, endPoint: .trailing))
    }
}

struct Badge: View {
    let text: String
    var color: Color = Theme.dim
    var body: some View {
        let r: CGFloat = Theme.portal ? 99 : 4
        Text(Theme.portal ? text.prefix(1).uppercased() + text.dropFirst().lowercased() : text.uppercased())
            .font(Theme.portal ? .system(size: 11, weight: .semibold) : Theme.mono(10, .bold))
            .tracking(Theme.portal ? 0 : 0.8)
            .foregroundStyle(color)
            .padding(.horizontal, Theme.portal ? 8 : 7).padding(.vertical, 3)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: r))
            .overlay(RoundedRectangle(cornerRadius: r).strokeBorder(color.opacity(Theme.portal ? 0.2 : 0.35), lineWidth: 0.5))
    }
}

// MARK: Buttons

struct NeonButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger, ghost }
    var kind: Kind = .secondary
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        NeonButton(configuration: configuration, kind: kind, compact: compact)
    }

    private struct NeonButton: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: compact ? 7 : 9, style: .continuous)
            let solid = kind == .primary || kind == .danger
            let lift = enabled && hover && Theme.hoverEffects && kind != .ghost
            configuration.label
                .font(.system(size: compact ? 12 : 13, weight: .semibold))
                .padding(.horizontal, compact ? 10 : 15)
                .padding(.vertical, compact ? 5 : 8.5)
                .foregroundStyle(foreground)
                .background(background)
                .overlay { if solid { shape.fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)) } }
                .overlay { if solid && Theme.hoverEffects { ShineSweep(trigger: hover) } }
                .overlay(shape.strokeBorder(border, lineWidth: 1))
                .clipShape(shape)
                .shadow(color: (solid ? glow : Color.black).opacity(lift ? (solid ? 0.35 : 0.10) : (solid ? 0.18 : 0)), radius: lift ? 10 : 4, y: lift ? 4 : 2)
                .offset(y: lift && !configuration.isPressed ? -1 : 0)
                .scaleEffect(configuration.isPressed ? 0.965 : 1)
                .opacity(enabled ? 1 : 0.4)
                .animation(Theme.spring(0.3, 0.7), value: hover)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .onHover { hover = $0 }
                .contentShape(Rectangle())
        }

        private var foreground: Color {
            switch kind {
            case .primary: return Theme.onPrimary
            case .danger: return .white
            case .secondary: return Theme.text
            case .ghost: return Theme.primary
            }
        }
        @ViewBuilder private var background: some View {
            switch kind {
            case .primary:
                LinearGradient(colors: [Theme.primary, Theme.primary, Theme.secondary.opacity(0.9)], startPoint: .leading, endPoint: .trailing)
                    .opacity(hover ? 1 : 0.94)
            case .danger:
                LinearGradient(colors: [Theme.danger, Theme.danger.opacity(0.85)], startPoint: .leading, endPoint: .trailing)
                    .opacity(hover ? 1 : 0.94)
            case .secondary: (hover ? Theme.panel : Theme.panel.opacity(0.85))
            case .ghost: Color.clear
            }
        }
        private var border: Color {
            switch kind {
            case .primary, .danger: return Theme.text.opacity(0.1)
            case .secondary: return hover ? Theme.primary.opacity(0.5) : Theme.line
            case .ghost: return .clear
            }
        }
        private var glow: Color { kind == .danger ? Theme.danger : Theme.primary }
    }
}

extension ButtonStyle where Self == NeonButtonStyle {
    static var neon: NeonButtonStyle { NeonButtonStyle() }
    static var neonPrimary: NeonButtonStyle { NeonButtonStyle(kind: .primary) }
    static var neonDanger: NeonButtonStyle { NeonButtonStyle(kind: .danger) }
    static var neonGhost: NeonButtonStyle { NeonButtonStyle(kind: .ghost, compact: true) }
    static func neon(_ kind: NeonButtonStyle.Kind, compact: Bool = false) -> NeonButtonStyle { NeonButtonStyle(kind: kind, compact: compact) }
}

// MARK: Fields

/// Inset text field with an accent focus ring.
struct NeonField: ViewModifier {
    var focused: Bool
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(focused ? Theme.primary.opacity(0.8) : Theme.line, lineWidth: 1))
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.primary.opacity(focused ? 0.14 : 0)).padding(-3))
            .animation(.easeOut(duration: Theme.duration(0.15)), value: focused)
    }
}

/// A text field styled with NeonField that tracks its own focus.
struct NeonTextField: View {
    let placeholder: String
    @Binding var text: String
    var mono = false
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    var body: some View {
        TextField(placeholder, text: $text)
            .font(mono ? Theme.mono(13) : .system(size: 13))
            .focused($focused)
            .onSubmit(onSubmit)
            .modifier(NeonField(focused: focused))
    }
}

// MARK: Surfaces

/// The window backdrop: the theme background, plus an optional faint grid and drifting glows.
struct CyberBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        ZStack {
            Theme.base
            if Theme.backdropGlow {
                ZStack {
                    blob(Theme.primary, 0.16, 600, drift ? CGSize(width: 300, height: -230) : CGSize(width: 90, height: -330))
                    blob(Theme.secondary, 0.13, 520, drift ? CGSize(width: -170, height: 300) : CGSize(width: -360, height: 170))
                    blob(Color(hex: 0x2BB3A3), 0.09, 440, drift ? CGSize(width: 460, height: 260) : CGSize(width: 280, height: 400))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)   // render across the whole window, not just the blobs' box
                .drawingGroup()
            }
            if Theme.grid {
                Canvas { ctx, size in
                    let step: CGFloat = 26
                    let dot = Theme.primary.opacity(Theme.isLight ? 0.11 : 0.08)
                    for x in stride(from: step / 2, through: size.width, by: step) {
                        for y in stride(from: step / 2, through: size.height, by: step) {
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)), with: .color(dot))
                        }
                    }
                }
                .mask(LinearGradient(colors: [.black, .black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
            }
        }
        .ignoresSafeArea()
        .onAppear {
            guard Theme.backdropGlow, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: Theme.duration(20)).repeatForever(autoreverses: true)) { drift = true }
        }
    }

    private func blob(_ color: Color, _ opacity: Double, _ size: CGFloat, _ offset: CGSize) -> some View {
        Circle().fill(color.opacity(opacity)).frame(width: size, height: size).blur(radius: size * 0.27).offset(offset)
    }
}

/// A hairline under page headers; with "scanLine" on, a highlight sweeps across it.
struct ScanLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -0.3
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.scanLine ? Theme.primary.opacity(0.35) : Theme.line)
                if Theme.scanLine {
                    Rectangle()
                        .fill(LinearGradient(colors: [.clear, Theme.primary, .clear], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * 0.25)
                        .offset(x: geo.size.width * phase)
                }
            }
        }
        .frame(height: 1)
        .clipped()
        .onAppear {
            guard Theme.scanLine, !reduceMotion else { return }
            withAnimation(.linear(duration: Theme.duration(3.5)).repeatForever(autoreverses: false)) { phase = 1.1 }
        }
    }
}

/// The signed-in status dot; it gently pulses when "pulse" is on.
struct PulseDot: View {
    var color: Color = Theme.success
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false
    var body: some View {
        ZStack {
            if Theme.pulse {
                Circle().fill(color.opacity(0.35)).frame(width: 14, height: 14).scaleEffect(on ? 1.3 : 0.7).opacity(on ? 0 : 0.8)
            }
            Circle().fill(color).frame(width: 7, height: 7).glowShadow(color: color, radius: 4)
        }
        .frame(width: 14, height: 14)
        .onAppear {
            guard Theme.pulse, !reduceMotion else { return }
            withAnimation(.easeOut(duration: Theme.duration(1.6)).repeatForever(autoreverses: false)) { on = true }
        }
    }
}

/// Progress bar with a moving shimmer while it runs.
struct NeonProgress: View {
    var value: Double?      // 0...1, nil = indeterminate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -0.4

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.field)
                Capsule().fill(Theme.primaryFill)
                    .frame(width: value.map { max(6, w * CGFloat($0)) } ?? w * 0.3)
                    .offset(x: value == nil ? w * phase : 0)
                    .glowShadow(color: Theme.primary.opacity(0.6), radius: 6)
                    .animation(.easeOut(duration: 0.3), value: value)
                Capsule()
                    .fill(LinearGradient(colors: [.clear, .white.opacity(0.3), .clear], startPoint: .leading, endPoint: .trailing))
                    .frame(width: w * 0.18)
                    .offset(x: w * phase)
                    .blendMode(.plusLighter)
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: Theme.duration(1.4)).repeatForever(autoreverses: false)) { phase = 1.1 }
        }
    }
}

/// Fades and lifts content in when "pageTransitions" is on, optionally staggered by `delay`.
struct Appear: ViewModifier {
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    private var skip: Bool { reduceMotion || !Theme.pageTransitions }
    func body(content: Content) -> some View {
        content
            .opacity(shown || skip ? 1 : 0)
            .offset(y: shown || skip ? 0 : 14)
            .scaleEffect(shown || skip ? 1 : 0.985, anchor: .top)
            .blur(radius: shown || skip ? 0 : 3)
            .onAppear {
                guard !skip else { return }
                withAnimation(Theme.spring(0.55, 0.86).delay(Theme.duration(delay))) { shown = true }
            }
    }
}

extension View {
    func appear(delay: Double = 0) -> some View { modifier(Appear(delay: delay)) }

    /// Animated number changes where available (macOS 14+).
    @ViewBuilder func numericTransition() -> some View {
        if #available(macOS 14.0, *) { self.contentTransition(.numericText()) } else { self }
    }
}

// MARK: Glass and motion helpers

/// Frosted card surface: translucent panel over the backdrop, a light top sheen,
/// a hairline edge and a two-layer soft shadow. `lifted` deepens the shadow (hover).
struct GlassSurface: ViewModifier {
    var radius: CGFloat = Theme.radius
    var lifted = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                ZStack {
                    if Theme.glass { shape.fill(.ultraThinMaterial) }
                    shape.fill(Theme.panel.opacity(Theme.glass ? 0.74 : 1))
                    shape.fill(LinearGradient(colors: [.white.opacity(Theme.isLight ? 0.55 : 0.05), .clear], startPoint: .top, endPoint: .center))
                }
            }
            .overlay(shape.strokeBorder(Theme.edge, lineWidth: 1))
            .shadow(color: .black.opacity(Theme.shadowOpacity * 0.45), radius: 1.5, y: 1)
            .shadow(color: .black.opacity(Theme.shadowOpacity * (lifted ? 1.5 : 0.85)), radius: Theme.shadowRadius * (lifted ? 1.7 : 1.1), y: Theme.shadowRadius * (lifted ? 0.75 : 0.45))
    }
}

extension View {
    func glassSurface(radius: CGFloat = Theme.radius, lifted: Bool = false) -> some View { modifier(GlassSurface(radius: radius, lifted: lifted)) }
    /// A highlight that sweeps across the view once when it appears and whenever `trigger` turns on.
    func shine(trigger: Bool = false) -> some View { overlay(ShineSweep(trigger: trigger, onAppear: true).mask(self)) }
}

/// A diagonal band of light that sweeps left to right.
struct ShineSweep: View {
    var trigger: Bool
    var onAppear = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var x: CGFloat = -1.2

    var body: some View {
        GeometryReader { g in
            LinearGradient(colors: [.clear, .white.opacity(0.45), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: max(g.size.width * 0.45, 24))
                .rotationEffect(.degrees(18))
                .offset(x: g.size.width * x)
                .frame(maxHeight: .infinity)
        }
        .allowsHitTesting(false)
        .onAppear { if onAppear { sweep(delay: 0.35) } }
        .onChange(of: trigger) { on in if on { sweep() } }
    }

    private func sweep(delay: Double = 0) {
        guard !reduceMotion, Theme.hoverEffects else { return }
        x = -1.2
        withAnimation(.easeInOut(duration: Theme.duration(0.9)).delay(Theme.duration(delay))) { x = 1.6 }
    }
}

/// A number that counts up to its value when it appears, and rolls to new values.
struct CountUpText: View {
    let value: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        RollingNumber(value: shown)
            .onAppear {
                if reduceMotion || !Theme.pageTransitions { shown = Double(value) }
                else { withAnimation(.easeOut(duration: Theme.duration(0.9))) { shown = Double(value) } }
            }
            .onChange(of: value) { v in withAnimation(.easeOut(duration: Theme.duration(0.4))) { shown = Double(v) } }
    }

    private struct RollingNumber: View, Animatable {
        var value: Double
        var animatableData: Double { get { value } set { value = newValue } }
        var body: some View { Text("\(Int(value.rounded()))").monospacedDigit() }
    }
}

/// Page change: the new page fades in from a slight blur and scale.
struct BlurFade: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content.opacity(active ? 0 : 1).blur(radius: active ? 6 : 0).scaleEffect(active ? 0.99 : 1)
    }
}

extension AnyTransition {
    static var blurFade: AnyTransition { .modifier(active: BlurFade(active: true), identity: BlurFade(active: false)) }
}
