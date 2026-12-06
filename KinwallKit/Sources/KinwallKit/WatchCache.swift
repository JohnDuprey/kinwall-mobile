import Foundation

/// What a Watch page last loaded, kept so it opens with that list and then refreshes, instead of a
/// blank page while the server answers. Kept in the Watch's own UserDefaults (no health data goes here).
public enum WatchCache {
    public static func load<T: Decodable>(_ key: String, _ defaults: UserDefaults = .standard) -> T? {
        defaults.data(forKey: "cache:" + key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    public static func save<T: Encodable>(_ value: T, _ key: String, _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(value), forKey: "cache:" + key)
    }
}
