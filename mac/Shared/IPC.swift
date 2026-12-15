import Foundation
import Security
import Darwin

let macService = "family.kinwall.mac.daemon"
let macAgent = "family.kinwall.mac.agent"
let macUninstaller = "/Library/PrivilegedHelperTools/family.kinwall.mac.uninstall"
let helperPath = "/Applications/Kinwall Helper.app/Contents/MacOS/Kinwall Helper"

@objc protocol HelperService {
    func request(_ data: Data, reply: @escaping (Data) -> Void)
}
struct Command: Codable {
    let operation: String
    var uid: UInt32?
    var server: String?
    var allowlist: [String]?
}
struct Response: Codable {
    var error: String?
    var state: SessionState?
    var accounts: [LocalAccount]?
    var mappings: [AccountMapping]?
    var code: String?
    var message: String?
}
enum HelperError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
}
enum Monotonic {
    static func now() -> TimeInterval {
        var info = mach_timebase_info_data_t(); mach_timebase_info(&info)
        return Double(mach_continuous_time()) * Double(info.numer) / Double(info.denom) / 1_000_000_000
    }
    /// Identifies this boot, so a saved continuous-clock reading is never reused after a restart of the Mac.
    static func boot() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &value, &size, nil, 0) == 0 else { return nil }
        return String(cString: value)
    }
}
enum Signing {
    /// Require the installed app and daemon to share the existing Developer ID team.
    /// XPC evaluates each message's identity, avoiding a PID lookup/reuse race.
    static func requirement(identifier: String) throws -> String {
        let team = try ownTeam()
        return "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
    static func ownTeam() throws -> String {
        var code: SecCode?; var staticCode: SecStaticCode?; var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
              team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else {
            throw HelperError.message("Install the Developer ID signed helper before connecting to the service.")
        }
        return team
    }
}
final class ServiceClient {
    private var connection: NSXPCConnection?
    func call(_ command: Command, completion: @escaping (Response) -> Void) {
        if connection == nil {
            let c = NSXPCConnection(machServiceName: macService, options: .privileged)
            do { c.setCodeSigningRequirement(try Signing.requirement(identifier: macService)) }
            catch { completion(.init(error: error.localizedDescription)); return }
            c.remoteObjectInterface = NSXPCInterface(with: HelperService.self)
            c.invalidationHandler = { [weak self] in DispatchQueue.main.async { self?.connection = nil } }
            c.resume(); connection = c
        }
        guard let data = try? JSONEncoder().encode(command) else { return }
        let proxy = connection?.remoteObjectProxyWithErrorHandler { error in
            DispatchQueue.main.async { completion(.init(error: "Kinwall Helper service is unavailable. Ask a grown-up to check its installation. (\(error.localizedDescription))")) }
        } as? HelperService
        proxy?.request(data) { data in
            let response = (try? JSONDecoder().decode(Response.self, from: data)) ?? .init(error: "Could not read the helper's reply.")
            DispatchQueue.main.async { completion(response) }
        }
    }
}
