// Renders a 30-second 1080p promo video (H.264 .mp4) from app screenshots taken with the
// test build against the demo tenant. Silent: add a royalty-free music track in any editor.
//   video SHOTS_DIR OUT.mp4 [POSTER.png]
// Run through App/Native/Showcase/make-video.sh.
import AppKit
import AVFoundation

let argv = CommandLine.arguments
let shotsDir = URL(fileURLWithPath: argv[1])
let outURL = URL(fileURLWithPath: argv[2])
let posterURL = argv.count > 3 ? URL(fileURLWithPath: argv[3]) : nil

let W = 1920, H = 1080, FPS: Int32 = 30
let size = CGSize(width: W, height: H)

// MARK: Helpers

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
func clamp(_ x: CGFloat, _ lo: CGFloat = 0, _ hi: CGFloat = 1) -> CGFloat { min(max(x, lo), hi) }
func ease(_ t: CGFloat) -> CGFloat { let t = clamp(t); return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
func easeOut(_ t: CGFloat) -> CGFloat { let t = clamp(t); return 1 - pow(1 - t, 3) }
func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

func loadShot(_ name: String) -> NSImage {
    guard let i = NSImage(contentsOf: shotsDir.appendingPathComponent(name)) else { fatalError("missing \(name)") }
    return i
}

/// Animated backdrop: deep gradient, drifting glows and a faint dot grid.
func backdrop(_ r: CGRect, _ time: CGFloat) {
    NSGradient(colors: [rgb(0x0B1220), rgb(0x1E1B4B), rgb(0x0C4A6E)])!.draw(in: r, angle: -28)
    let glows: [(CGFloat, CGFloat, CGFloat, NSColor, CGFloat)] = [
        (0.18, 0.85, 0.55, rgb(0x6366F1, 0.38), 0.0), (0.9, 0.15, 0.6, rgb(0x06B6D4, 0.3), 2.1), (0.7, 0.95, 0.4, rgb(0xF59E0B, 0.13), 4.2)]
    for (x, y, rad, c, ph) in glows {
        let cx = r.width * (x + 0.05 * sin(time * 0.35 + ph)), cy = r.height * (y + 0.05 * cos(time * 0.3 + ph))
        let p = CGPoint(x: cx, y: cy)
        NSGradient(colors: [c, c.withAlphaComponent(0)])!.draw(fromCenter: p, radius: 0, toCenter: p, radius: r.width * rad, options: [])
    }
    rgb(0xFFFFFF, 0.05).setFill()
    let step = r.width / 64
    var yy = step / 2
    while yy < r.height { var xx = step / 2; while xx < r.width { NSBezierPath(ovalIn: CGRect(x: xx, y: yy, width: 2.4, height: 2.4)).fill(); xx += step }; yy += step }
}

func drawText(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, in rect: CGRect, align: NSTextAlignment = .left, kern: CGFloat = 0, alpha: CGFloat = 1) {
    let style = NSMutableParagraphStyle(); style.alignment = align; style.lineSpacing = size * 0.08
    let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                        .foregroundColor: color.withAlphaComponent(color.alphaComponent * alpha),
                                                        .paragraphStyle: style, .kern: kern])
    a.draw(with: rect, options: [.usesLineFragmentOrigin])
}

func textHeight(_ s: String, size: CGFloat, weight: NSFont.Weight, width: CGFloat) -> CGFloat {
    NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)])
        .boundingRect(with: CGSize(width: width, height: 4000), options: [.usesLineFragmentOrigin]).height
}

func appIcon(in r: CGRect, alpha: CGFloat = 1) {
    NSGraphicsContext.current?.cgContext.setAlpha(alpha)
    NSGradient(colors: [rgb(0x60A5FA), rgb(0x2563EB)])!.draw(in: NSBezierPath(roundedRect: r, xRadius: r.width * 0.24, yRadius: r.width * 0.24), angle: -90)
    if let sym = NSImage(systemSymbolName: "envelope.badge.shield.half.filled", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: r.width * 0.5, weight: .semibold)) {
        let tinted = NSImage(size: sym.size, flipped: false) { rect in sym.draw(in: rect); NSColor.white.set(); rect.fill(using: .sourceAtop); return true }
        let s = tinted.size
        tinted.draw(in: CGRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
    }
    NSGraphicsContext.current?.cgContext.setAlpha(1)
}

/// Renders into an offscreen bitmap and returns it as a CGImage.
func offscreen(_ w: Int, _ h: Int, _ draw: (CGRect) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.interpolationQuality = .high
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    draw(CGRect(x: 0, y: 0, width: w, height: h))
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

/// A screenshot as a floating window on a still backdrop, at 2× so the camera can push in sharply.
/// Returns the image and where the window sits in it (for aiming the camera).
func stage(_ shot: NSImage) -> (CGImage, CGRect) {
    let w = W * 2, h = H * 2
    let winW = CGFloat(w) * 0.84
    let winH = winW * shot.size.height / shot.size.width
    let win = CGRect(x: (CGFloat(w) - winW) / 2, y: (CGFloat(h) - winH) / 2 - CGFloat(h) * 0.02, width: winW, height: winH)
    let img = offscreen(w, h) { r in
        backdrop(r, 0)
        let path = NSBezierPath(roundedRect: win, xRadius: 30, yRadius: 30)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = NSColor.black.withAlphaComponent(0.6); sh.shadowBlurRadius = 90; sh.shadowOffset = CGSize(width: 0, height: -40); sh.set()
        NSColor.white.setFill(); path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState(); path.addClip()
        shot.draw(in: win, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        rgb(0xFFFFFF, 0.25).setStroke(); path.lineWidth = 3; path.stroke()
    }
    return (img, win)
}

// MARK: Scenes

protocol Scene { var duration: Double { get }; func draw(_ ctx: CGContext, _ t: CGFloat) }   // t = seconds into the scene

/// Full-screen title card(s).
struct TitleCard: Scene {
    let duration: Double
    let render: (CGRect, CGFloat) -> Void
    func draw(_ ctx: CGContext, _ t: CGFloat) {
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let r = CGRect(origin: .zero, size: size)
        backdrop(r, t + 3)
        render(r, t)
    }
}

/// The camera pushes in from the whole window toward `focus` (0…1 within the screenshot, top-left origin),
/// with a lower-third caption.
struct ShotScene: Scene {
    let duration: Double
    let image: CGImage
    let window: CGRect
    let focus: CGPoint
    let zoom: CGFloat
    let kicker: String
    let title: String
    let detail: String

    init(_ file: String, duration: Double, focus: CGPoint, zoom: CGFloat, kicker: String, title: String, detail: String) {
        (image, window) = stage(loadShot(file))
        self.duration = duration; self.focus = focus; self.zoom = zoom; self.kicker = kicker; self.title = title; self.detail = detail
    }

    func draw(_ ctx: CGContext, _ t: CGFloat) {
        let p = ease(t / CGFloat(duration))
        let fw = CGFloat(image.width), fh = CGFloat(image.height)
        let s = lerp(1.0, zoom, p)
        let target = CGPoint(x: window.minX + focus.x * window.width, y: window.maxY - focus.y * window.height)
        // Keep the focus a little above centre so the caption doesn't cover it
        let cx = lerp(fw / 2, target.x, p), cy = lerp(fh / 2, target.y - fh * 0.06 / s, p)
        let cw = fw / s, ch = fh / s
        let crop = CGRect(x: clamp(cx - cw / 2, 0, fw - cw), y: clamp(cy - ch / 2, 0, fh - ch), width: cw, height: ch)
        // CGImage cropping uses a top-left origin
        let flipped = CGRect(x: crop.minX, y: fh - crop.maxY, width: crop.width, height: crop.height).integral
        if let part = image.cropping(to: flipped) { ctx.draw(part, in: CGRect(origin: .zero, size: size)) }

        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        // Soft bottom shade, then the caption on a dark glass card
        NSGradient(colors: [rgb(0x050816, 0.7), rgb(0x050816, 0)])!
            .draw(in: CGRect(x: 0, y: 0, width: size.width, height: 380), angle: 90)
        let inT = easeOut((t - 0.35) / 0.6), out = 1 - easeOut((t - CGFloat(duration) + 0.45) / 0.4)
        let a = inT * out, dy = (1 - inT) * 36
        let left: CGFloat = 110
        func width(_ s: String, _ size: CGFloat, _ w: NSFont.Weight, _ k: CGFloat = 0) -> CGFloat {
            NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .kern: k]).size().width
        }
        let cardW = max(width(title, 68, .bold, -1), width(detail, 30, .regular), width(kicker.uppercased(), 24, .bold, 3)) + 100
        let card = CGRect(x: left - 50, y: 44 - dy, width: cardW, height: 236)
        ctx.saveGState(); ctx.setAlpha(a)
        let cardPath = NSBezierPath(roundedRect: card, xRadius: 30, yRadius: 30)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = NSColor.black.withAlphaComponent(0.45); sh.shadowBlurRadius = 40; sh.shadowOffset = CGSize(width: 0, height: -12); sh.set()
        rgb(0x0B1220, 0.86).setFill(); cardPath.fill()
        NSGraphicsContext.restoreGraphicsState()
        rgb(0xFFFFFF, 0.14).setStroke(); cardPath.lineWidth = 1.5; cardPath.stroke()
        NSGradient(colors: [rgb(0x60A5FA), rgb(0x818CF8)])!.draw(in: NSBezierPath(roundedRect: CGRect(x: card.minX + 22, y: card.minY + 40, width: 6, height: card.height - 80), xRadius: 3, yRadius: 3), angle: 90)
        ctx.restoreGState()
        drawText(kicker.uppercased(), size: 24, weight: .bold, color: rgb(0x93C5FD), in: CGRect(x: left, y: 228 - dy, width: 1400, height: 34), kern: 3, alpha: a)
        drawText(title, size: 68, weight: .bold, color: .white, in: CGRect(x: left, y: 130 - dy, width: 1700, height: 90), kern: -1, alpha: a)
        let inD = easeOut((t - 0.6) / 0.6) * out
        drawText(detail, size: 30, weight: .regular, color: rgb(0xCBD5E1), in: CGRect(x: left, y: 78 - dy, width: 1700, height: 44), alpha: inD)
    }
}

// MARK: Storyboard (~30 s)

let open = TitleCard(duration: 3.6) { r, t in
    let a = easeOut(t / 0.8)
    let iconSize: CGFloat = 150 * lerp(0.85, 1, a)
    appIcon(in: CGRect(x: r.midX - iconSize / 2, y: r.midY + 90, width: iconSize, height: iconSize), alpha: a)
    drawText("Exchange Admin", size: 96, weight: .bold, color: .white, in: CGRect(x: 0, y: r.midY - 50 - (1 - a) * 20, width: r.width, height: 120), align: .center, kern: -2, alpha: a)
    let b = easeOut((t - 0.7) / 0.8)
    drawText("Exchange Online admin, without the PowerShell.", size: 40, weight: .medium, color: rgb(0xC7D2FE),
             in: CGRect(x: 0, y: r.midY - 125, width: r.width, height: 56), align: .center, alpha: b)
}

let problem = TitleCard(duration: 3.6) { r, t in
    let lines = ["Bulk changes.", "Lost emails.", "Hacked mailboxes."]
    for (i, line) in lines.enumerated() {
        let a = easeOut((t - 0.15 - CGFloat(i) * 0.45) / 0.5)
        drawText(line, size: 84, weight: .heavy, color: .white, in: CGRect(x: 0, y: r.midY + 120 - CGFloat(i) * 110 - (1 - a) * 24, width: r.width, height: 110), align: .center, kern: -1.5, alpha: a)
    }
    let b = easeOut((t - 1.7) / 0.6)
    drawText("Usually, that means a PowerShell window and a lot of hope.", size: 36, weight: .medium, color: rgb(0xFCA5A5),
             in: CGRect(x: 0, y: r.midY - 260, width: r.width, height: 50), align: .center, alpha: b)
}

let scenes: [Scene] = [
    open,
    problem,
    ShotScene("01-home.png", duration: 4.0, focus: CGPoint(x: 0.6, y: 0.3), zoom: 1.25,
              kicker: "One app", title: "Every Exchange task. One window.", detail: "38 guided tasks for groups, mailboxes, calendars, contacts and offboarding."),
    ShotScene("02-bulk-form.png", duration: 4.0, focus: CGPoint(x: 0.42, y: 0.58), zoom: 1.6,
              kicker: "Bulk changes", title: "Paste anything.", detail: "An Outlook To: line or an Excel column becomes a clean list."),
    ShotScene("03-preview.png", duration: 4.2, focus: CGPoint(x: 0.5, y: 0.5), zoom: 1.45,
              kicker: "Safe by design", title: "Preview every change first.", detail: "Nothing happens in Exchange until you apply."),
    ShotScene("07-compromise-check.png", duration: 4.2, focus: CGPoint(x: 0.6, y: 0.68), zoom: 1.5,
              kicker: "Security", title: "Spot a compromised account in seconds.", detail: "Forwarding, hidden rules, new devices and the audit log, with fixes."),
    ShotScene("06-message-trace.png", duration: 3.6, focus: CGPoint(x: 0.62, y: 0.8), zoom: 1.55,
              kicker: "Troubleshooting", title: "Where did that email go?", detail: "Delivered, quarantined or failed, with the reason."),
    TitleCard(duration: 4.4) { r, t in
        let a = easeOut(t / 0.7)
        appIcon(in: CGRect(x: r.midX - 60, y: r.midY + 200, width: 120, height: 120), alpha: a)
        drawText("Exchange Admin", size: 80, weight: .bold, color: .white, in: CGRect(x: 0, y: r.midY + 60, width: r.width, height: 100), align: .center, kern: -2, alpha: a)
        let b = easeOut((t - 0.5) / 0.6)
        drawText("Free for everyday tasks  ·  Pro from $49/year", size: 40, weight: .semibold, color: rgb(0xFCD34D),
                 in: CGRect(x: 0, y: r.midY - 20, width: r.width, height: 56), align: .center, alpha: b)
        let c = easeOut((t - 1.0) / 0.6)
        drawText("Runs only on your Mac  ·  No ports  ·  No telemetry", size: 30, weight: .medium, color: rgb(0xCBD5E1),
                 in: CGRect(x: 0, y: r.midY - 80, width: r.width, height: 44), align: .center, alpha: c)
        // Call to action pill
        let d = easeOut((t - 1.4) / 0.6)
        let pill = CGRect(x: r.midX - 330, y: r.midY - 230 - (1 - d) * 16, width: 660, height: 92)
        NSGraphicsContext.current?.cgContext.setAlpha(d)
        NSGradient(colors: [rgb(0x3B82F6), rgb(0x6366F1)])!.draw(in: NSBezierPath(roundedRect: pill, xRadius: 46, yRadius: 46), angle: 0)
        NSGraphicsContext.current?.cgContext.setAlpha(1)
        drawText("Download for Mac", size: 40, weight: .bold, color: .white, in: pill.insetBy(dx: 0, dy: 20), align: .center, alpha: d)
        drawText("github.com/Shouganaii/exchange-admin", size: 28, weight: .medium, color: rgb(0x93C5FD),
                 in: CGRect(x: 0, y: r.midY - 300, width: r.width, height: 40), align: .center, alpha: d)
    },
]

// MARK: Timeline with crossfades

let fade = 0.5
var starts: [Double] = []
var cursor = 0.0
for s in scenes { starts.append(cursor); cursor += s.duration - fade }
let total = cursor + fade
let frameCount = Int(total * Double(FPS))
print(String(format: "%.1f s, %d frames", total, frameCount))

func renderFrame(_ ctx: CGContext, time: Double) {
    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(origin: .zero, size: size))
    for (i, s) in scenes.enumerated() {
        let local = time - starts[i]
        guard local >= 0, local < s.duration else { continue }
        // Cross-dissolve: fade in at the start and out at the end, so text never overlaps
        let alpha = local < fade ? CGFloat(local / fade) : 1
        let tail = i == scenes.count - 1 ? clamp(CGFloat((s.duration - local) / 0.6)) : clamp(CGFloat((s.duration - local) / fade))
        ctx.saveGState(); ctx.setAlpha(alpha * tail); ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        NSGraphicsContext.saveGraphicsState()
        s.draw(ctx, CGFloat(local))
        NSGraphicsContext.restoreGraphicsState()
        ctx.endTransparencyLayer(); ctx.restoreGState()
    }
}

// MARK: Encode

try? FileManager.default.removeItem(at: outURL)
let writer = try! AVAssetWriter(outputURL: outURL, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H,
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 9_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                                      AVVideoMaxKeyFrameIntervalKey: 60],
    AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
])
input.expectsMediaDataInRealTime = false
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H])
writer.add(input)
writer.startWriting()
writer.startSession(atSourceTime: .zero)

for f in 0..<frameCount {
    while !input.isReadyForMoreMediaData { usleep(2000) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    let buf = pb!
    CVPixelBufferLockBaseAddress(buf, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buf), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buf),
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.interpolationQuality = .high
    let time = Double(f) / Double(FPS)
    renderFrame(ctx, time: time)
    if let posterURL, abs(time - (starts[scenes.count - 1] + 2.4)) < 0.5 / Double(FPS), let img = ctx.makeImage() {
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: posterURL)
    }
    CVPixelBufferUnlockBaseAddress(buf, [])
    adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: FPS))
    if f % 150 == 0 { print("frame \(f)/\(frameCount)") }
}
input.markAsFinished()
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
if writer.status != .completed { print("failed: \(String(describing: writer.error))"); exit(1) }
print("wrote \(outURL.path)")
