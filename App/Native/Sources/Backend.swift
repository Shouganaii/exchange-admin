// Runs the PowerShell engine (App/Host.ps1, sealed inside the app bundle) as a
// child process and talks to it over its private stdin/stdout pipes.
// No network listener is involved; see App/SECURITY.md.
import Foundation
import Security

struct EngineError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

final class Backend: @unchecked Sendable {
    static let marker = "\u{1E}XA:"

    /// ~/Library/Application Support/Exchange Admin: activity log, reports, engine log (owner-only).
    var dataURL: URL {
        #if XA_TESTING
        if let dir = ProcessInfo.processInfo.environment["XA_DATA"] { return URL(fileURLWithPath: dir, isDirectory: true) }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Exchange Admin", isDirectory: true)
    }
    var reportsURL: URL { dataURL.appendingPathComponent("Results", isDirectory: true) }
    var logURL: URL { dataURL.appendingPathComponent("Logs/engine.log") }

    /// Called on the main queue for unsolicited engine notices (ready, automatic sign-out).
    var onNotice: ((JSON) -> Void)?
    /// Called on the main queue when the engine process exits unexpectedly.
    var onExit: ((String) -> Void)?

    private typealias Waiter = (continuation: CheckedContinuation<JSON, Error>, onEvent: ((JSON) -> Void)?)
    private let lock = NSLock()
    private var process: Process?
    private var input: FileHandle?
    private var nextId = 1
    private var waiters: [Int: Waiter] = [:]
    private var buffer = Data()
    private var log: FileHandle?
    private var stopping = false

    var isRunning: Bool { lock.sync { process?.isRunning == true } }

    // MARK: Start / stop

    func start() throws {
        let fm = FileManager.default
        guard let resources = Bundle.main.resourceURL else { throw EngineError("The app bundle is incomplete.") }
        let host = resources.appendingPathComponent("Engine/App/Host.ps1")
        guard fm.fileExists(atPath: host.path) else { throw EngineError("The engine is missing from the app bundle. Rebuild it with App/Native/build.sh.") }
        try Backend.verifyOwnSignature()
        guard let pwsh = Portable.bundledPowerShell ?? Backend.findPowerShell() else {
            throw EngineError(Portable.isPortable
                ? "This portable copy carries PowerShell for Apple silicon Macs. On this Intel Mac, install PowerShell 7 from https://aka.ms/powershell, then open Exchange Admin again."
                : "PowerShell 7 isn't installed. Install it from https://aka.ms/powershell (or run: brew install --cask powershell), then open Exchange Admin again.")
        }

        // Owner-only data folder and log
        for dir in [dataURL, dataURL.appendingPathComponent("Logs"), reportsURL] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        if !fm.fileExists(atPath: logURL.path) { fm.createFile(atPath: logURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        let logHandle = try FileHandle(forWritingTo: logURL)
        logHandle.seekToEndOfFile()
        logHandle.write(Data("──── \(Date()) ────\n".utf8))

        let workspace = Backend.workspaceURL.path
        var arguments = ["-NoLogo", "-NoProfile", "-File", host.path, "-DataPath", dataURL.path, "-WorkspaceRoot", workspace]
        #if XA_TESTING
        // Test builds only: load the fake tenant first (App/Tests/StubExchange.ps1). Never in release builds.
        if let stub = ProcessInfo.processInfo.environment["XA_STUB"] {
            let q = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }
            arguments = ["-NoLogo", "-NoProfile", "-Command",
                         ". \(q(stub)); & \(q(host.path)) -DataPath \(q(dataURL.path)) -WorkspaceRoot \(q(workspace))"]
        }
        #endif

        let p = Process()
        p.executableURL = URL(fileURLWithPath: pwsh)
        p.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/local/microsoft/powershell/7:/usr/bin:/bin:/usr/sbin:/sbin"
        env["POWERSHELL_TELEMETRY_OPTOUT"] = "1"
        if let runtime = Portable.runtimeURL {
            // The sealed modules come first, so nothing is downloaded or taken from the Mac
            let modules = runtime.appendingPathComponent("Modules").path
            env["PSModulePath"] = [modules, env["PSModulePath"]].compactMap { $0 }.joined(separator: ":")
            env["XA_MODULES"] = modules   // Initialize-ExchangeAdmin imports these exact copies
        }
        p.environment = env
        p.currentDirectoryURL = dataURL

        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = errPipe
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { self?.consume(d) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { self?.writeLog(d) }
        }
        p.terminationHandler = { [weak self] proc in self?.processEnded(proc) }

        lock.sync {
            log = logHandle
            buffer = Data()
            stopping = false
            process = p
            input = inPipe.fileHandleForWriting
        }
        try p.run()
    }

    /// Asks the engine to sign out and exit, waiting up to `timeout` seconds.
    func stop(timeout: TimeInterval = 10) {
        let (p, inp): (Process?, FileHandle?) = lock.sync {
            stopping = true
            return (process, input)
        }
        guard let p, p.isRunning else { return }
        if let inp {
            try? inp.write(contentsOf: Data("{\"id\":-1,\"cmd\":\"shutdown\",\"args\":{}}\n".utf8))
            try? inp.close()   // closing the pipe also makes the engine sign out and exit
        }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        if p.isRunning { p.terminate(); p.waitUntilExit() }
        detach(p, unexpected: false)
    }

    /// Stops the current engine (if any) and starts a fresh one. Used to cancel a stuck sign-in.
    func restart() throws {
        stop(timeout: 3)
        try start()
    }

    // MARK: Requests

    /// Sends one command; `onEvent` receives run events on the main queue before the reply.
    func request(_ cmd: String, _ args: JSON = [:], onEvent: ((JSON) -> Void)? = nil) async throws -> JSON {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<JSON, Error>) in
            lock.lock()
            guard let input, process?.isRunning == true, !stopping else {
                lock.unlock()
                cont.resume(throwing: EngineError("The engine isn't running."))
                return
            }
            let id = nextId
            nextId += 1
            waiters[id] = (cont, onEvent)
            lock.unlock()
            do {
                var line = try JSON.object(["id": .number(Double(id)), "cmd": .string(cmd), "args": args]).encoded()
                line.append(0x0A)
                try input.write(contentsOf: line)
            } catch {
                if let w = lock.sync({ waiters.removeValue(forKey: id) }) {
                    w.continuation.resume(throwing: EngineError("Couldn't reach the engine: \(error.localizedDescription)"))
                }
            }
        }
    }

    // MARK: Output handling

    private func consume(_ data: Data) {
        var lines: [Data] = []
        lock.sync {
            buffer.append(data)
            while let nl = buffer.firstIndex(of: 0x0A) {
                lines.append(buffer.subdata(in: buffer.startIndex..<nl))
                buffer.removeSubrange(buffer.startIndex...nl)
            }
        }
        let marker = Data(Backend.marker.utf8)
        for line in lines {
            guard line.starts(with: marker) else { writeLog(line + Data([0x0A])); continue }
            guard let msg = try? JSON.parse(line.dropFirst(marker.count)) else { continue }
            dispatch(msg)
        }
    }

    private func dispatch(_ msg: JSON) {
        let id = msg["id"].int ?? 0
        if id == 0 {
            if !msg["event"].isNull { DispatchQueue.main.async { self.onNotice?(msg["event"]) } }
            return
        }
        if !msg["event"].isNull {
            let handler = lock.sync { waiters[id]?.onEvent }
            if let handler { DispatchQueue.main.async { handler(msg["event"]) } }
            return
        }
        guard let w = lock.sync({ waiters.removeValue(forKey: id) }) else { return }
        // Resume on the main queue so earlier events are delivered first
        DispatchQueue.main.async {
            if msg["ok"].bool == true { w.continuation.resume(returning: msg["data"]) }
            else { w.continuation.resume(throwing: EngineError(msg["error"].string ?? "The request failed.")) }
        }
    }

    private func writeLog(_ data: Data) {
        let handle = lock.sync { log }
        handle?.write(data)
    }

    private func processEnded(_ proc: Process) {
        detach(proc, unexpected: true)
    }

    /// Fails outstanding requests and forgets `proc`, unless a newer engine has replaced it.
    private func detach(_ proc: Process, unexpected: Bool) {
        let result: ([Waiter], Bool)? = lock.sync {
            guard process === proc else { return nil }
            let w = Array(waiters.values)
            waiters.removeAll()
            process = nil
            input = nil
            try? log?.close()
            log = nil
            return (w, unexpected && !stopping)
        }
        guard let (orphans, report) = result else { return }
        let status = proc.terminationStatus
        DispatchQueue.main.async {
            for w in orphans { w.continuation.resume(throwing: EngineError("The engine stopped.")) }
            if report { self.onExit?("The engine stopped unexpectedly (exit code \(status)). Details are in \(self.logURL.path).") }
        }
    }

    // MARK: Environment checks

    /// Where the Excel workbooks live (DistributionList/, SharedCalendar/): the project folder
    /// when the app sits inside it, otherwise ~/Documents/Exchange Admin (the installed app).
    static var workspaceURL: URL {
        let fm = FileManager.default
        let beside = Bundle.main.bundleURL.deletingLastPathComponent()
        if fm.fileExists(atPath: beside.appendingPathComponent("DistributionList").path) { return beside }
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Exchange Admin", isDirectory: true)
        for sub in ["DistributionList", "SharedCalendar"] {
            try? fm.createDirectory(at: docs.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
        return docs
    }

    static func findPowerShell() -> String? {
        let candidates = ["/opt/homebrew/bin/pwsh", "/usr/local/bin/pwsh", "/usr/local/microsoft/powershell/7/pwsh"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Refuses to start if the bundle (including the sealed engine scripts) was modified after signing.
    /// Checked once per launch (it hashes the whole bundle, which takes a moment from a flash drive).
    private static var signatureChecked = false

    static func verifyOwnSignature() throws {
        if signatureChecked { return }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess, let code else { return }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        let status = SecStaticCodeCheckValidity(code, flags, nil)
        if status == errSecCSUnsigned { return }   // unsigned developer build
        if status != errSecSuccess {
            throw EngineError("This copy of Exchange Admin has been modified since it was signed (code \(status)), so it won't run. Reinstall it or rebuild it with App/Native/build.sh.")
        }
        signatureChecked = true
    }
}

extension NSLock {
    func sync<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
