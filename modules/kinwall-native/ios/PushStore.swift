import Foundation
import Security

// The host is the only key writer. Extension readers see one atomic Keychain item per ring.
enum PushStore {
    static let liveEnabled = true
    private static let lock = NSLock()
    private static func query(_ name: String) throws -> [String: Any] {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String, !prefix.isEmpty, !prefix.hasPrefix("$(") else { throw PushError.keychain(0) }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "family.kinwall.sealed",
                kSecAttrAccount as String: name, kSecAttrAccessGroup as String: prefix + "family.kinwall.shared"]
    }
    static func load<T: Decodable>(_ name: String) throws -> T? {
        var q = try query(name)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else { throw PushError.keychain(status) }
        return try JSONDecoder().decode(T.self, from: bytes)
    }
    static func save<T: Encodable>(_ value: T, _ name: String) throws {
        var q = try query(name)
        let changes = [kSecValueData as String: try JSONEncoder().encode(value)]
        var status = SecItemUpdate(q as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            q[kSecValueData as String] = changes[kSecValueData as String]
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw PushError.storage }
    }
    private static func delete(_ name: String) throws {
        let q = try query(name)
        let status = SecItemDelete(q as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw PushError.storage }
    }
    static func clear() {
        lock.lock(); defer { lock.unlock() }
        for name in ["alert", "live", "seen", "starts"] { try? delete(name) }
        for name in ["alert", "live"] { UserDefaults.standard.removeObject(forKey: "push." + name) }
    }

    static func key(_ box: PushBox, live: Bool) throws -> PushKey {
        guard !live || liveEnabled, let ring: PushRing = try load(live ? "live" : "alert") else { throw PushError.storage }
        return try ring.key(box.k)
    }
    static func open(_ box: PushBox) throws -> PushMessage {
        try key(box, live: false).message(box)
    }
    static func announcement(live: Bool) -> [String: Any]? {
        guard !live || liveEnabled else { return nil }
        lock.lock(); defer { lock.unlock() }
        let name = live ? "live" : "alert", marker = "push." + name
        let defaults = UserDefaults.standard
        do {
            // A new install must never revive a previous install's Keychain item.
            if !defaults.bool(forKey: marker) { try delete(name) }
            let stored: PushRing? = try load(name)
            if stored == nil && defaults.bool(forKey: marker) { throw PushError.storage }
            var ring = stored ?? PushRing(current: .make())
            if ring.rotate() || stored == nil { try save(ring, name) }
            let sample = try ring.current.challenge(live: live)
            if live {
                let message = try key(sample, live: true).message(sample)
                guard message.type == "liveactivity", message.aps?.state.title == "Test" else { throw PushError.invalid }
            } else {
                let message = try open(sample)
                guard message.type == "alert", message.title == "Test", message.urgent else { throw PushError.invalid }
            }
            defaults.set(true, forKey: marker)
            return try ring.current.registration()
        } catch {
            try? delete(name)
            defaults.removeObject(forKey: marker)
            return nil
        }
    }

    static func repeated(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        var ids: [String] = (try? load("seen")) ?? []
        if ids.contains(id) { return true }
        ids.append(id)
        try? save(Array(ids.suffix(256)), "seen")
        return false
    }
}
