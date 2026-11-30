// Portable builds (App/Native/portable.sh) seal PowerShell 7 and the ExchangeOnlineManagement
// and ImportExcel modules inside the app (Contents/Resources/Runtime), so the app runs on a
// Mac with nothing installed, straight from a flash drive or copied anywhere. Its data still
// goes to that Mac's ~/Documents/Exchange Admin and ~/Library/Application Support, so the
// drive itself never holds workbooks, logs or reports.
import Foundation

enum Portable {
    /// The sealed runtime, present only in portable builds.
    static let runtimeURL: URL? = {
        guard let r = Bundle.main.resourceURL?.appendingPathComponent("Runtime", isDirectory: true),
              FileManager.default.fileExists(atPath: r.appendingPathComponent("Modules").path) else { return nil }
        return r
    }()
    static var isPortable: Bool { runtimeURL != nil }

    /// The bundled PowerShell, when this Mac's processor can run it (the bundle carries the Apple silicon build).
    static var bundledPowerShell: String? {
        #if arch(arm64)
        guard let r = runtimeURL else { return nil }
        let p = r.appendingPathComponent("PowerShell/pwsh").path
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
        #else
        return nil
        #endif
    }
}
