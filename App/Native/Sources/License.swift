// Licensing: Free + Pro.
//
// A license key is   XA1.<payload>.<signature>   (both parts base64url, no padding).
// The payload is JSON (LicenseInfo) and the signature is Ed25519 over the payload bytes.
// Keys are made with App/Native/Licensing/license.sh, which signs with a private key kept
// in the issuer's macOS Keychain; it never enters this repository. The app holds only
// the public key, so it checks keys offline and never contacts a licensing server:
// the only network traffic stays Microsoft's sign-in and Exchange Online.
//
// This file uses only Foundation and CryptoKit, so the license tool compiles it too
// and both sides always agree on the format.
import Foundation
import CryptoKit

struct LicenseInfo: Codable, Equatable {
    var id: String          // unique key id, e.g. for refunds / support
    var name: String        // licensee (person or company)
    var email: String
    var plan: String        // "pro" or "team"
    var seats: Int          // admins covered
    var issued: String      // yyyy-MM-dd
    var expires: String     // yyyy-MM-dd; Pro features stop after this day

    var planName: String { plan == "team" ? "Pro Team" : "Pro" }
}

enum LicenseError: LocalizedError {
    case malformed, badSignature, wrongProduct
    var errorDescription: String? {
        switch self {
        case .malformed:     return "That doesn't look like a license key. Paste the whole key, starting with XA1."
        case .badSignature:  return "This license key isn't valid. Check it was copied completely, or contact support."
        case .wrongProduct:  return "This key is for a different product."
        }
    }
}

enum LicenseKey {
    static let prefix = "XA1"
    /// The public half of the issuer's signing key (Ed25519, raw, base64).
    static let publicKey = "SV7UrfQ2qzgI/fiEi0qwOdcqurorNRteSPhebYcMawc="

    static func decode(_ key: String, publicKey: String = publicKey) throws -> LicenseInfo {
        let parts = key.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: " ", with: "")
            .split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == prefix,
              let payload = Data(base64URL: String(parts[1])),
              let signature = Data(base64URL: String(parts[2])) else { throw LicenseError.malformed }
        guard let raw = Data(base64Encoded: publicKey),
              let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              pub.isValidSignature(signature, for: payload) else { throw LicenseError.badSignature }
        guard let info = try? JSONDecoder().decode(LicenseInfo.self, from: payload) else { throw LicenseError.malformed }
        guard ["pro", "team"].contains(info.plan) else { throw LicenseError.wrongProduct }
        return info
    }

    static func encode(_ info: LicenseInfo, privateKey: Curve25519.Signing.PrivateKey) throws -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        let payload = try enc.encode(info)
        let signature = try privateKey.signature(for: payload)
        return "\(prefix).\(payload.base64URL).\(signature.base64URL)"
    }

    static func day(_ s: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }

    static func dayString(_ d: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    /// True while the license covers `now` (through the end of its expiry day, UTC).
    static func isCurrent(_ info: LicenseInfo, now: Date = Date()) -> Bool {
        guard let end = day(info.expires) else { return false }
        return now < end.addingTimeInterval(86_400)
    }
}

/// What this copy of the app is entitled to.
enum Entitlement: Equatable {
    case free
    case trial(daysLeft: Int)
    case trialEnded
    case pro(LicenseInfo)
    case expired(LicenseInfo)

    var hasPro: Bool {
        switch self { case .trial, .pro: return true; default: return false }
    }
}

/// Where the key and trial live: the user's own Application Support folder (owner-only).
enum LicenseStore {
    static let trialDays = 14

    static var folder: URL {
        #if XA_TESTING
        if let dir = ProcessInfo.processInfo.environment["XA_DATA"] { return URL(fileURLWithPath: dir, isDirectory: true) }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Exchange Admin", isDirectory: true)
    }
    static var keyURL: URL { folder.appendingPathComponent("license.key") }
    static var trialURL: URL { folder.appendingPathComponent("trial-started") }

    static func savedKey() -> String? { try? String(contentsOf: keyURL, encoding: .utf8) }

    static func save(key: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try key.write(to: keyURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
    }

    static func removeKey() { try? FileManager.default.removeItem(at: keyURL) }

    /// The trial start is kept twice (preferences and a file) so deleting one doesn't reset it.
    /// Test builds pointed at a scratch folder (XA_DATA) leave the real preferences alone.
    private static var defaults: UserDefaults? {
        #if XA_TESTING
        if ProcessInfo.processInfo.environment["XA_DATA"] != nil { return nil }
        #endif
        return .standard
    }

    static var trialStarted: Date? {
        if let d = defaults?.object(forKey: "proTrialStarted") as? Date { return d }
        guard let s = try? String(contentsOf: trialURL, encoding: .utf8) else { return nil }
        return LicenseKey.day(s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func startTrial(now: Date = Date()) {
        defaults?.set(now, forKey: "proTrialStarted")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? LicenseKey.dayString(now).write(to: trialURL, atomically: true, encoding: .utf8)
    }

    static func current(now: Date = Date()) -> Entitlement {
        if let key = savedKey(), let info = try? LicenseKey.decode(key) {
            return LicenseKey.isCurrent(info, now: now) ? .pro(info) : .expired(info)
        }
        if let start = trialStarted {
            let used = Int(now.timeIntervalSince(start) / 86_400)
            return used < trialDays ? .trial(daysLeft: trialDays - used) : .trialEnded
        }
        return .free
    }
}

extension Data {
    init?(base64URL s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        self.init(base64Encoded: b)
    }
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
