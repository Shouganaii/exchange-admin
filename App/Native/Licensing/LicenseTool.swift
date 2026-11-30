// Command-line license tool, compiled together with Sources/License.swift by license.sh.
// The private key arrives on stdin (license.sh reads it from the Keychain), never as an argument.
import Foundation
import CryptoKit

@main
struct LicenseTool {
    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }

    static func readPrivateKey() -> Curve25519.Signing.PrivateKey {
        let input = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let raw = Data(base64Encoded: input), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
            fail("No signing key. Run: license.sh keygen")
        }
        return key
    }

    static func main() {
        var args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else { fail("usage: keygen | public | issue … | verify KEY") }
        args.removeFirst()
        var opts: [String: String] = [:]
        var i = 0
        while i < args.count {
            if args[i].hasPrefix("--"), i + 1 < args.count { opts[String(args[i].dropFirst(2))] = args[i + 1]; i += 2 }
            else { opts["_\(i)"] = args[i]; i += 1 }
        }

        switch cmd {
        case "keygen":
            let key = Curve25519.Signing.PrivateKey()
            print(key.rawRepresentation.base64EncodedString())

        case "public":
            print(readPrivateKey().publicKey.rawRepresentation.base64EncodedString())

        case "issue":
            let key = readPrivateKey()
            guard let name = opts["name"], let email = opts["email"] else {
                fail("issue needs --name \"Licensee\" --email buyer@example.com [--plan pro|team] [--seats 1] [--months 12]")
            }
            let plan = opts["plan"] ?? "pro"
            guard ["pro", "team"].contains(plan) else { fail("--plan must be pro or team") }
            let seats = Int(opts["seats"] ?? "1") ?? 1
            let months = Int(opts["months"] ?? "12") ?? 12
            let now = Date()
            let end = Calendar(identifier: .gregorian).date(byAdding: .month, value: months, to: now) ?? now
            let info = LicenseInfo(id: String(UUID().uuidString.prefix(8)).lowercased(), name: name, email: email, plan: plan,
                                   seats: max(1, seats), issued: LicenseKey.dayString(now), expires: LicenseKey.dayString(end))
            guard let out = try? LicenseKey.encode(info, privateKey: key) else { fail("Couldn't sign the license.") }
            // Self-check against the public key the app ships with.
            guard (try? LicenseKey.decode(out)) == info else {
                fail("The app's public key (Sources/License.swift) doesn't match this signing key. Run: license.sh public")
            }
            print(out)

        case "verify":
            guard let k = opts["_0"] else { fail("verify KEY") }
            do {
                let info = try LicenseKey.decode(k)
                let state = LicenseKey.isCurrent(info) ? "current" : "EXPIRED"
                print("✅ valid · \(info.planName) · \(info.seats) seat(s) · \(info.name) <\(info.email)> · \(info.issued) → \(info.expires) (\(state)) · id \(info.id)")
            } catch {
                fail("❌ \(error.localizedDescription)")
            }

        default:
            fail("Unknown command \(cmd)")
        }
    }
}
