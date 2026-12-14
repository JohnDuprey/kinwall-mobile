import AppKit
import Security

/// A renamed app keeps its signing identifier. An unsigned bundle cannot impersonate Finder.
enum AppIdentity {
    static func allowed(_ app: NSRunningApplication, local: [String]) -> Bool {
        if app.processIdentifier == getpid() { return true }
        var signedRequirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple generic" as CFString, [], &signedRequirement) == errSecSuccess else { return false }
        var code: SecCode?; var staticCode: SecStaticCode?; var info: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: app.processIdentifier] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecCodeCheckValidity(code, [], signedRequirement) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let details = info as? [String: Any], let id = details[kSecCodeInfoIdentifier as String] as? String,
              AppPermission.allowed(id, local: local) else { return false }
        if id.hasPrefix("com.apple.") && AppPermission.always.contains(id) {
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess else { return false }
            return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        }
        if id == "family.kinwall.app" {
            return AppPermission.kinwallTeamAllowed(details[kSecCodeInfoTeamIdentifier as String] as? String,
                                                   helperTeam: try? Signing.ownTeam())
        }
        if id == "family.kinwall.mac.helper" {
            guard let req = try? Signing.requirement(identifier: id) else { return false }
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString(req as CFString, [], &requirement) == errSecSuccess else { return false }
            return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        }
        return true
    }
}
