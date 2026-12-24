import CryptoKit
import Foundation

/// The widgets' last answers, shown when Kinwall can't be reached (the default list, a list, a
/// day's chores). They belong to one sign-in: the server and the widgets' key, which a new sign-in,
/// household or server replaces. Kept only for that sign-in, and all gone on sign-out (no key), so
/// another family's or server's rows never show.
public struct LastRead {
    let defaults: UserDefaults
    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// `fresh` when Kinwall answered (and kept), else the last answer for `key` under this sign-in.
    public func value<T: Codable>(_ key: String, for connection: Connection?, _ fresh: T?) -> T? {
        guard let connection else { clear(); return nil }
        let owner = Self.owner(connection)
        if defaults.string(forKey: Self.ownerKey) != owner { clear(); defaults.set(owner, forKey: Self.ownerKey) }
        let key = Self.prefix + key
        if let fresh { defaults.set(try? JSONEncoder().encode(fresh), forKey: key); return fresh }
        return defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    /// The same, reading the sign-in from `store`. A Keychain that can't be read just now (before
    /// the first unlock after a restart) isn't a sign-out, so nothing is cleared; but whose rows
    /// they are can't be checked then, so none are shown. Any other failed read is no sign-in.
    public func value<T: Codable>(_ key: String, from store: ConnectionStore, _ fresh: T?) -> T? {
        if store.isUnreadable { return nil }
        return value(key, for: try? store.load(), fresh)
    }

    /// Signed out: nothing kept.
    public func clear() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.prefix) || key == Self.ownerKey {
            defaults.removeObject(forKey: key)
        }
    }

    static let prefix = "kinwall.lastRead."
    static let ownerKey = "kinwall.lastReadFor"
    /// A digest, so the key itself isn't written to the defaults.
    static func owner(_ c: Connection) -> String {
        SHA256.hash(data: Data("\(c.baseURL.absoluteString) \(c.key)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
