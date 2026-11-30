// Test builds only (build.sh --test): XA_SCRIPT=<steps.json> drives the UI
// against the fake tenant and saves PNG snapshots of the app's own windows.
// Release builds compile none of this.
#if XA_TESTING
import SwiftUI
import AppKit

@MainActor
enum TestDriver {
    static weak var model: OpModel?
    static var execute: ((Bool) -> Void)?
    static var confirm: (() -> Void)?
    static var importFile: ((String) -> Void)?
    static weak var importModel: ImportModel?
    static var toggleAbout: (() -> Void)?

    static func runIfRequested(_ app: AppState) {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["XA_SCRIPT"], let data = FileManager.default.contents(atPath: path),
              let steps = try? JSON.parse(data).list else { return }
        let outDir = env["XA_SNAPS"] ?? NSTemporaryDirectory()
        Task {
            for step in steps {
                guard let o = step.object, let (cmd, arg) = o.first else { continue }
                trace("\(Date()) \(cmd)", to: outDir)
                switch cmd {
                case "wait": try? await Task.sleep(nanoseconds: UInt64((arg.double ?? 1) * 1e9))
                case "select":
                    let s = arg.string ?? "home"
                    app.selection = s == "home" ? .home : s == "activity" ? .activity
                        : s.hasPrefix("category:") ? .category(String(s.dropFirst(9))) : .op(s)
                case "signIn": await app.signIn(upn: "")
                case "users": model?.users = arg.list.compactMap(\.string)
                case "pasteUsers": model?.users = Array(NSOrderedSet(array: extractEmails(arg.string ?? "")).array as! [String])
                case "mode": if let m = PairMode(rawValue: arg.string ?? "") { model?.mode = m }
                case "advanced": app.showAdvanced = arg.bool ?? false
                case "targets": model?.targets = arg.list.compactMap(\.string)
                case "set": for (k, v) in arg.object ?? [:] { model?.values[k] = v }
                case "preview": execute?(true)
                case "apply": execute?(false)
                case "confirm": confirm?()
                case "import": importFile?(arg.string ?? "")
                case "importStep": if let s = ImportStep(rawValue: arg.int ?? 0) { importModel?.step = s }
                case "importGroups": importModel?.defaultGroups = arg.list.compactMap(\.string)
                case "importReplace": importModel?.replace = arg.bool ?? false
                case "confirmText": model?.confirmText = arg.string ?? ""
                case "about": toggleAbout?()
                case "upgrade": app.showUpgrade = arg.bool ?? true
                case "trial": app.startTrial()
                case "license": do { try app.activate(key: arg.string ?? "") } catch { trace("license: \(error.localizedDescription)", to: outDir) }
                case "snap": snap(arg.string ?? "snap", to: outDir)
                case "quit": NSApp.terminate(nil)
                default: break
                }
            }
        }
    }

    static func trace(_ line: String, to dir: String) {
        let url = URL(fileURLWithPath: dir).appendingPathComponent("driver.log")
        let data = Data((line + "\n").utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() } else { try? data.write(to: url) }
    }

    static func snap(_ name: String, to dir: String) {
        trace("windows: \(NSApp.windows.map { "\($0.className) visible=\($0.isVisible) \($0.frame)" })", to: dir)
        for (i, w) in NSApp.windows.enumerated() where w.isVisible {
            guard let view = w.contentView?.superview ?? w.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { trace("no bitmap for window \(i)", to: dir); continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            let file = URL(fileURLWithPath: dir).appendingPathComponent(i == 0 ? "\(name).png" : "\(name)-\(i).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: file)
        }
    }
}
#endif
