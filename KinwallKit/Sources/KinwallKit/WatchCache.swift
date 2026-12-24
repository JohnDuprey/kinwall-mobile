import Foundation

/// What a Watch page last loaded, kept so it opens with that list and then refreshes, instead of a
/// blank page while the server answers. Kept in the Watch's own UserDefaults (no health data goes here),
/// for the sign-in that loaded it only (LastRead: the server and key), and cleared on sign-out, so
/// an offline Watch never shows another family's chores, board or lists.
public enum WatchCache {
    public static func load<T: Codable>(_ key: String, for client: KinwallClient, _ defaults: UserDefaults = .standard) -> T? {
        dropUnowned(defaults)
        return LastRead(defaults).value("watch." + key, for: client.connection, nil as T?)
    }
    public static func save<T: Codable>(_ value: T, _ key: String, for client: KinwallClient, _ defaults: UserDefaults = .standard) {
        _ = LastRead(defaults).value("watch." + key, for: client.connection, value)
    }
    /// Signed out: nothing kept.
    public static func clear(_ defaults: UserDefaults = .standard) {
        dropUnowned(defaults); LastRead(defaults).clear()
    }
    /// Earlier builds kept pages under "cache:" with no owner, so whose they are can't be checked.
    private static func dropUnowned(_ defaults: UserDefaults) {
        for key in ["today", "members", "chores", "lists"] { defaults.removeObject(forKey: "cache:" + key) }
    }
}
