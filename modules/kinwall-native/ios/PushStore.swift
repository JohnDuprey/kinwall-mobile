import Foundation
import Security

// The app is the only key writer. The alert key is a Keychain item. The Live Activity key is a file in
// an app group only the app and the widget extension have: iOS doesn't let the code that draws a Live
// Activity reach the Keychain (errSecNotAvailable), and it may not be able to write anything.
enum PushStore {
    static let liveEnabled = true
    private static let lock = NSLock()
    private static func query(_ name: String) throws -> [String: Any] {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String, !prefix.isEmpty, !prefix.hasPrefix("$(") else { throw PushError.storage }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "family.kinwall.sealed",
                kSecAttrAccount as String: name, kSecAttrAccessGroup as String: prefix + "family.kinwall.shared"]
    }
    private static func liveFile() throws -> URL {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.family.kinwall.push") else { throw PushError.noGroup }
        return group.appendingPathComponent("sealed", isDirectory: true).appendingPathComponent("live-key.json")
    }
    /// Reading only: the drawing code calls this. Nil when there's no file.
    static func liveRing() throws -> PushRing? {
        let data: Data
        do { data = try Data(contentsOf: try liveFile()) }
        catch let error as CocoaError {
            if error.code == .fileReadNoSuchFile { return nil }
            throw PushError.unreadable(error.code.rawValue)
        }
        do { return try JSONDecoder().decode(PushRing.self, from: data) }
        catch { throw PushError.undecodable }
    }
    private static func excludeFromBackup(_ url: URL) throws {
        var url = url, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
    private static func saveLive(_ ring: PushRing) throws {
        var file = try liveFile()
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try excludeFromBackup(folder)
        try JSONEncoder().encode(ring).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        file.removeAllCachedResourceValues()
        try excludeFromBackup(file) // an atomic write is a new file
    }
    private static func deleteLive() throws {
        do { try FileManager.default.removeItem(at: try liveFile()) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }
    static func load<T: Decodable>(_ name: String) throws -> T? {
        var q = try query(name)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else { throw PushError.storage }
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
        try? deleteLive()
        // "live" and "starts": Keychain items earlier builds kept.
        for name in ["alert", "live", "seen", "starts"] { try? delete(name) }
        for name in ["push.alert", "push.live", "push.live.file"] { UserDefaults.standard.removeObject(forKey: name) }
    }

    static func key(_ box: PushBox, live: Bool) throws -> PushKey {
        let stored: PushRing? = try live ? (liveEnabled ? liveRing() : nil) : load("alert")
        guard let ring = stored else { throw PushError.storage }
        return try ring.key(box.k)
    }
    static func open(_ box: PushBox) throws -> PushMessage {
        try key(box, live: false).message(box)
    }
    static func announcement(live: Bool) -> [String: Any]? {
        guard !live || liveEnabled else { return nil }
        lock.lock(); defer { lock.unlock() }
        // The file has its own marker, so an install that had a Keychain key makes a new one at once.
        let marker = live ? "push.live.file" : "push.alert"
        let defaults = UserDefaults.standard
        if live { for name in ["live", "starts"] { try? delete(name) } }
        func remove() throws { if live { try deleteLive() } else { try delete("alert") } }
        do {
            // A new install must never revive a previous install's Keychain item.
            if !defaults.bool(forKey: marker) { try remove() }
            let stored: PushRing? = try live ? liveRing() : load("alert")
            if stored == nil && defaults.bool(forKey: marker) { throw PushError.storage }
            var ring = stored ?? PushRing(current: .make())
            if ring.rotate() || stored == nil { if live { try saveLive(ring) } else { try save(ring, "alert") } }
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
            try? remove()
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
