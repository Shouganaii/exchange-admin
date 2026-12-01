// Builds the marketing images in docs/ from app screenshots (taken with the test build
// against the fake tenant, so they hold no real data):
//   hero.png    wide banner: product name, tagline and the app window
//   tour.gif    animated tour, one captioned scene per screenshot
// Run through App/Native/Showcase/make-showcase.sh.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let shots = URL(fileURLWithPath: args[1])        // folder of screenshots
let out = URL(fileURLWithPath: args[2])          // docs/ folder

func load(_ name: String) -> NSImage {
    guard let img = NSImage(contentsOf: shots.appendingPathComponent(name)) else { fatalError("missing \(name)") }
    return img
}

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

/// Draws into a bitmap of `size` points (1 point = 1 pixel).
func render(_ size: NSSize, _ draw: (NSRect) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    draw(NSRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func backdrop(_ r: NSRect) {
    NSGradient(colors: [color(0x0B1220), color(0x1E1B4B), color(0x0C4A6E)])!.draw(in: r, angle: -28)
    // Soft glows
    for (x, y, rad, c) in [(0.18, 0.85, 0.55, color(0x6366F1, 0.35)), (0.92, 0.15, 0.6, color(0x06B6D4, 0.28)), (0.75, 0.95, 0.4, color(0xF59E0B, 0.12))] {
        let center = NSPoint(x: r.width * x, y: r.height * y)
        NSGradient(colors: [c, c.withAlphaComponent(0)])!.draw(fromCenter: center, radius: 0, toCenter: center, radius: r.width * rad, options: [])
    }
    // Faint dot grid
    color(0xFFFFFF, 0.05).setFill()
    let step = r.width / 60
    var y: CGFloat = step / 2
    while y < r.height { var x: CGFloat = step / 2; while x < r.width { NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 2, height: 2)).fill(); x += step }; y += step }
}

/// The screenshot as a floating window: rounded corners, hairline border, deep shadow.
func window(_ img: NSImage, in rect: NSRect, radius: CGFloat) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
    shadow.shadowBlurRadius = rect.width * 0.045
    shadow.shadowOffset = NSSize(width: 0, height: -rect.width * 0.018)
    shadow.set()
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    NSColor.white.setFill(); path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    color(0xFFFFFF, 0.25).setStroke(); path.lineWidth = 1.5; path.stroke()
}

func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ c: NSColor, at p: NSPoint, width: CGFloat, kern: CGFloat = 0) -> CGFloat {
    let style = NSMutableParagraphStyle(); style.lineBreakMode = .byWordWrapping; style.lineSpacing = size * 0.12
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: c, .paragraphStyle: style, .kern: kern]
    let a = NSAttributedString(string: s, attributes: attrs)
    let h = a.boundingRect(with: NSSize(width: width, height: 2000), options: [.usesLineFragmentOrigin]).height
    a.draw(with: NSRect(x: p.x, y: p.y - h, width: width, height: h), options: [.usesLineFragmentOrigin])
    return h
}

func pill(_ s: String, at p: NSPoint, size: CGFloat, fill: NSColor, ink: NSColor) -> CGFloat {
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: ink]
    let a = NSAttributedString(string: s, attributes: attrs)
    let sz = a.size()
    let r = NSRect(x: p.x, y: p.y - sz.height - size * 0.9, width: sz.width + size * 1.6, height: sz.height + size * 0.9)
    fill.setFill(); NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
    a.draw(at: NSPoint(x: r.minX + size * 0.8, y: r.minY + size * 0.45))
    return r.width
}

func icon(at p: NSPoint, size: CGFloat) {
    let r = NSRect(x: p.x, y: p.y - size, width: size, height: size)
    NSGradient(colors: [color(0x60A5FA), color(0x2563EB)])!.draw(in: NSBezierPath(roundedRect: r, xRadius: size * 0.24, yRadius: size * 0.24), angle: -90)
    if let sym = NSImage(systemSymbolName: "envelope.badge.shield.half.filled", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size * 0.5, weight: .semibold)) {
        let tinted = NSImage(size: sym.size, flipped: false) { rect in
            sym.draw(in: rect); NSColor.white.set(); rect.fill(using: .sourceAtop); return true }
        let s = tinted.size
        tinted.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
    }
}

func png(_ rep: NSBitmapImageRep, _ name: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    print("wrote \(name)")
}

// MARK: Hero banner

let heroSize = NSSize(width: 2400, height: 1260)
let hero = render(heroSize) { r in
    backdrop(r)
    let left: CGFloat = 130
    var y = r.height - 200
    icon(at: NSPoint(x: left, y: y), size: 96)
    _ = text("Exchange Admin", 40, .semibold, color(0xC7D2FE), at: NSPoint(x: left + 122, y: y - 24), width: 600)
    y -= 150
    y -= text("Exchange Online admin,\nwithout the PowerShell.", 76, .bold, .white, at: NSPoint(x: left, y: y), width: 960, kern: -1.2)
    y -= 36
    y -= text("A native Mac app with 38 guided tasks. Preview exactly what will change, then apply. Bulk changes from any spreadsheet, mail troubleshooting and compromised-account checks, all running only on your Mac.",
              31, .regular, color(0xCBD5E1), at: NSPoint(x: left, y: y), width: 820)
    y -= 46
    var x = left
    for (label, fill, ink) in [("Preview before apply", color(0x22C55E, 0.18), color(0x86EFAC)),
                                ("No ports · no telemetry", color(0x6366F1, 0.22), color(0xC7D2FE)),
                                ("Free + Pro", color(0xF59E0B, 0.2), color(0xFCD34D))] {
        x += pill(label, at: NSPoint(x: x, y: y), size: 24, fill: fill, ink: ink) + 14
    }
    // App window, bleeding off the right edge
    let img = load("03-preview.png")
    let w: CGFloat = 1400
    let h = w * img.size.height / img.size.width
    window(img, in: NSRect(x: 1080, y: (r.height - h) / 2 - 20, width: w, height: h), radius: 22)
}
png(hero, "hero.png")

// MARK: Animated tour

struct Scene { let file: String; let title: String; let caption: String; let sheet: Bool }
let scenes = [
    Scene(file: "01-home.png", title: "Every Exchange task, one window", caption: "38 guided tasks, grouped by area, with a ⌘K jump bar.", sheet: false),
    Scene(file: "02-bulk-form.png", title: "Paste anything", caption: "An Outlook To: line or an Excel column becomes a clean list of addresses.", sheet: false),
    Scene(file: "03-preview.png", title: "Preview before you apply", caption: "See exactly what will change. Nothing happens until you say so.", sheet: false),
    Scene(file: "09-import-2.png", title: "Import from any spreadsheet", caption: "Columns are matched for you, even under a title row.", sheet: true),
    Scene(file: "06-message-trace.png", title: "Where did that email go?", caption: "Message trace with the reason: delivered, quarantined or failed.", sheet: false),
    Scene(file: "07-compromise-check.png", title: "Compromised account? Find out fast", caption: "Forwarding, hidden rules, new devices and the audit log, with one-click fixes.", sheet: false),
    Scene(file: "05-upgrade-2.png", title: "Free to start. Pro when you need it", caption: "Everyday tasks are free. Pro adds troubleshooting and power tools.", sheet: true),
]

let frameSize = NSSize(width: 1200, height: 750)
let gifURL = out.appendingPathComponent("tour.gif")
let dest = CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, scenes.count, nil)!
CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for (i, s) in scenes.enumerated() {
    let frame = render(frameSize) { r in
        backdrop(r)
        var y = r.height - 44
        _ = text("\(i + 1) / \(scenes.count)", 15, .semibold, color(0x93C5FD), at: NSPoint(x: 56, y: y), width: 200, kern: 1)
        y -= 26
        y -= text(s.title, 38, .bold, .white, at: NSPoint(x: 56, y: y), width: r.width - 112, kern: -0.5)
        y -= 8
        _ = text(s.caption, 19, .regular, color(0xCBD5E1), at: NSPoint(x: 56, y: y), width: r.width - 112)
        let img = load(s.file)
        let top = r.height - 168
        if s.sheet {
            let h: CGFloat = top - 30
            let w = h * img.size.width / img.size.height
            window(img, in: NSRect(x: (r.width - w) / 2, y: 30, width: w, height: h), radius: 14)
        } else {
            let w: CGFloat = r.width - 150
            let h = w * img.size.height / img.size.width
            window(img, in: NSRect(x: 75, y: top - h, width: w, height: h), radius: 14)   // runs off the bottom edge
        }
    }
    CGImageDestinationAddImage(dest, frame.cgImage!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 3.2]] as CFDictionary)
    if i == 0 { png(frame, "tour-cover.png") }
}
CGImageDestinationFinalize(dest)
print("wrote tour.gif")
