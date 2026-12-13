import Foundation
import Security

final class RootStore {
    static let directory = URL(fileURLWithPath: "/Library/Application Support/Kinwall", isDirectory: true)
    private let file = directory.appendingPathComponent("mac-accounts.json")
    var mappings: [AccountMapping]
    init() throws {
        guard getuid() == 0 else { throw HelperError.message("The service must run as root.") }
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Self.directory.path)
        mappings = FileManager.default.fileExists(atPath: file.path)
            ? try JSONDecoder().decode([AccountMapping].self, from: Data(contentsOf: file)) : []
    }
    func decision(_ uuid: String) -> MacDecision? {
        guard let data = try? Data(contentsOf: Self.directory.appendingPathComponent("decision-\(uuid).json")) else { return nil }
        return try? JSONDecoder().decode(MacDecision.self, from: data)
    }
    func removeDecision(_ uuid: String) throws {
        let url = Self.directory.appendingPathComponent("decision-\(uuid).json")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    func saveDecision(_ decision: MacDecision, uuid: String) throws {
        let url = Self.directory.appendingPathComponent("decision-\(uuid).json")
        try JSONEncoder().encode(decision).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    func save() throws {
        try JSONEncoder().encode(mappings).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    private func query(_ account: String) throws -> [String: Any] {
        var keychain: SecKeychain?
        guard SecKeychainOpen("/Library/Keychains/System.keychain", &keychain) == errSecSuccess, let keychain else {
            throw HelperError.message("Could not open the system keychain.")
        }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: macService,
                kSecAttrAccount as String: account, kSecUseKeychain as String: keychain]
    }
    func credential(_ uuid: String) throws -> String {
        var q = try query(uuid); q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw HelperError.message("Pair this account again. Its credential could not be read.")
        }
        return value
    }
    func saveCredential(_ key: String, uuid: String) throws {
        var trusted: SecTrustedApplication?; var access: SecAccess?
        guard SecTrustedApplicationCreateFromPath(nil, &trusted) == errSecSuccess, let trusted,
              SecAccessCreate("Kinwall paired child device" as CFString, [trusted] as CFArray, &access) == errSecSuccess else {
            throw HelperError.message("Could not protect the paired credential.")
        }
        var q = try query(uuid)
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = Data(key.utf8); q[kSecAttrAccess as String] = access
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw HelperError.message("Could not save the paired credential in the system keychain.") }
    }
    func removeCredential(_ uuid: String) throws {
        let status = SecItemDelete(try query(uuid) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw HelperError.message("Could not remove the paired credential.") }
    }
}
